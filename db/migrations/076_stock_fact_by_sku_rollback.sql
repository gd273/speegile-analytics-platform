-- Rollback of 076: drop the view and the table, restore the previous procedures.
BEGIN;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_detail_enriched;
CREATE OR REPLACE PROCEDURE shinde_shoes.refresh_all_mvs(IN p_scope text DEFAULT 'all'::text)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id      bigint;
    v_views       text[];
    v_view        text;
    v_refresh_id  bigint;
    v_started_at  timestamp := clock_timestamp()::timestamp;
    v_view_start  timestamp;
    v_completed   timestamp;
    v_concurrent  boolean;
    v_done        text[] := ARRAY[]::text[];
    v_durations   jsonb  := '{}'::jsonb;
    v_error       text;
BEGIN
    -- Order rule: a view always comes after every view it reads from.
    IF p_scope = 'all' THEN
        v_views := ARRAY[
            -- level 1: built from tables
            'mv_sales_detail_enriched',
            'mv_sales_detail_enriched_full',   -- same sources as the one above, with every key and value
            -- level 2: read mv_sales_detail_enriched (some also v_stock_current)
            'mv_customer_bill_level_v2',
            'mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty',
            'mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta',
            'mv_daily_qty_netamount_full',
            'mv_monthly_product_sales_trend',
            'mv_product_bucket_full_store',
            'mv_store_top_products_full_trend',
            'mv_age_vendors_detail',
            'mv_supplier_full_performance',
            'mv_product_sales_stock_window',
            'mv_top_sales_vs_stock',
            'mv_stock_sales_summary',
            'mv_location_stock_sales',         -- reads mv_sales_detail_enriched + stock_fact_by_size
            -- level 3: read a level-2 view
            'mv_customer_summary_v2',          -- reads mv_customer_bill_level_v2
            'mv_product_kpi_daily_agg',        -- reads mv_daily_qty_netamount_full
            'mv_supplier_monthly_trend_full',  -- reads mv_supplier_full_performance
            'mv_product_sales_stock_long'      -- reads mv_product_sales_stock_window
        ];
    ELSIF p_scope = 'stock' THEN
        -- Only these read v_stock_current / stg_stock_2 / stock_fact_by_size.
        v_views := ARRAY[
            'mv_product_sales_stock_window',
            'mv_top_sales_vs_stock',
            'mv_stock_sales_summary',
            'mv_location_stock_sales',
            'mv_product_sales_stock_long'      -- reads mv_product_sales_stock_window
        ];
    ELSE
        RAISE EXCEPTION 'refresh_all_mvs: unknown scope "%" (use ''all'' or ''stock'')', p_scope;
    END IF;

    v_run_id := shinde_shoes.fn_proc_run_start('refresh_all_mvs', NULL,
                                               jsonb_build_object('scope', p_scope));

    INSERT INTO shinde_shoes.log_refresh (started_at, debug_mode, status)
    VALUES (v_started_at, false, 'RUNNING')
    RETURNING refresh_id INTO v_refresh_id;

    COMMIT;   -- the RUNNING rows are visible from now on

    FOREACH v_view IN ARRAY v_views LOOP
        -- Settings last until the next COMMIT, so they are set again for every view.
        PERFORM set_config('work_mem', '32MB', true);
        PERFORM set_config('lock_timeout', '120s', true);

        v_view_start := clock_timestamp()::timestamp;

        -- CONCURRENTLY keeps the view readable while it refreshes. It needs a populated
        -- view with a valid, non-partial unique index on plain columns.
        SELECT m.ispopulated
               AND EXISTS (
                   SELECT 1
                   FROM   pg_index x
                   WHERE  x.indrelid = format('shinde_shoes.%I', v_view)::regclass
                     AND  x.indisunique AND x.indisvalid
                     AND  x.indpred IS NULL AND x.indexprs IS NULL
               )
        INTO   v_concurrent
        FROM   pg_matviews m
        WHERE  m.schemaname = 'shinde_shoes' AND m.matviewname = v_view;

        BEGIN
            IF v_concurrent THEN
                EXECUTE format('REFRESH MATERIALIZED VIEW CONCURRENTLY shinde_shoes.%I', v_view);
            ELSE
                EXECUTE format('REFRESH MATERIALIZED VIEW shinde_shoes.%I', v_view);
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_error := SQLERRM;
        END;

        IF v_error IS NOT NULL THEN
            UPDATE shinde_shoes.log_refresh
            SET    completed_at       = clock_timestamp()::timestamp,
                   duration           = clock_timestamp()::timestamp - v_started_at,
                   mv_refreshed_count = cardinality(v_done),
                   mv_names           = v_done,
                   mv_durations       = v_durations,
                   status             = 'FAILED',
                   error_message      = v_view || ': ' || v_error
            WHERE  refresh_id = v_refresh_id;
            COMMIT;
            RAISE EXCEPTION 'refresh_all_mvs: % failed: % (% of % views were refreshed and kept)',
                v_view, v_error, cardinality(v_done), cardinality(v_views);
        END IF;

        v_done      := array_append(v_done, v_view);
        v_durations := v_durations || jsonb_build_object(
                           v_view,
                           round(extract(epoch FROM clock_timestamp()::timestamp - v_view_start)::numeric, 3));

        UPDATE shinde_shoes.log_refresh
        SET    mv_refreshed_count = cardinality(v_done),
               mv_names           = v_done,
               mv_durations       = v_durations
        WHERE  refresh_id = v_refresh_id;

        COMMIT;   -- this view is done: its locks and memory are released
    END LOOP;

    v_completed := clock_timestamp()::timestamp;

    UPDATE shinde_shoes.log_refresh
    SET    completed_at       = v_completed,
           duration           = v_completed - v_started_at,
           mv_refreshed_count = cardinality(v_done),
           mv_names           = v_done,
           mv_durations       = v_durations,
           status             = 'SUCCESS'
    WHERE  refresh_id = v_refresh_id;

    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('views', cardinality(v_done)));
END;
$procedure$
;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_process_stock_load(IN p_load_id integer, IN p_stock_as_of date)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id           bigint;   -- shinde_shoes.proc_run_log
    v_total_rows       integer := 0;
    v_last_as_of       date;
    v_new_skus_created integer := 0;
    v_unresolvable     integer := 0;
    v_counted          integer := 0;
    v_flipped          integer := 0;
    v_conflicts        text;
    v_date_key         integer;
    v_size_rows        integer := 0;
    v_size_mismatch    text;
BEGIN
    v_run_id := shinde_shoes.fn_proc_run_start('shinde_shoes.sp_process_stock_load', p_load_id,
                                               jsonb_build_object('stock_as_of', p_stock_as_of));

    IF p_stock_as_of IS NULL THEN
        RAISE EXCEPTION 'Stock load %: the stock date (stock_as_of) is required.', p_load_id;
    END IF;

    SELECT COUNT(*) INTO v_total_rows
    FROM   shinde_shoes.stg_stock_2
    WHERE  load_id = p_load_id;

    IF v_total_rows = 0 THEN
        RAISE EXCEPTION 'No validated stock records found for load_id % in stg_stock_2', p_load_id;
    END IF;

    -- 1. The stock date must be later than the latest stock already loaded
    SELECT MAX(stock_as_of) INTO v_last_as_of FROM shinde_shoes.stock_fact_master;

    IF v_last_as_of IS NOT NULL AND p_stock_as_of <= v_last_as_of THEN
        RAISE EXCEPTION 'File rejected: stock date % must be later than the latest stock date already loaded (%).',
            to_char(p_stock_as_of, 'DD-MM-YYYY'), to_char(v_last_as_of, 'DD-MM-YYYY');
    END IF;

    -- 2. Resolve each row's store and product attributes
    DROP TABLE IF EXISTS _stock_attrs;
    CREATE TEMP TABLE _stock_attrs ON COMMIT DROP AS
    SELECT
        i.row_no,
        i.created_by,
        TRIM(i."SKU")              AS "SKU",
        loc."LocationKey",
        brand_lookup."BrandKey",
        productcode_lookup."ProductCodeKey",
        color_lookup."ColorKey",
        size_lookup."SizeKey",
        supplier_lookup."SupplierKey",
        COALESCE(i."Qty", 0)       AS "Qty",
        i."ProductDesc",
        i."CategoryDesc",
        COALESCE(i."MRP", 0)       AS "MRP",
        COALESCE(i."SellPrice", 0) AS "SaleRate"
    FROM shinde_shoes.stg_stock_2 i
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Location"(TRIM(i."BranchName"), i."SKU", NULL::integer), 0) AS "LocationKey"
    ) loc
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Brand"(TRIM(i."Brand"), i."SKU"), 0) AS "BrandKey"
    ) brand_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Category"(TRIM(i."CategoryDesc"), TRIM(i."Category"), i."SKU"), 0) AS "CategoryKey"
    ) category_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_SubCategory"(
            category_lookup."CategoryKey", TRIM(i."Subcategory"), TRIM(i."SubcategoryDesc"), i."SKU"), 0) AS "SubCategoryKey"
    ) subcategory_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_ProductCode"(
            subcategory_lookup."SubCategoryKey", TRIM(i."Product"), TRIM(i."ProductDesc"), i."SKU"), 0) AS "ProductCodeKey"
    ) productcode_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Color"(TRIM(i."ColorDesc"), TRIM(i."ColorCode"), i."SKU"), 0) AS "ColorKey"
    ) color_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Size"(TRIM(i."Size"), TRIM(i."SizeDesc"), i."SKU"), 0) AS "SizeKey"
    ) size_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Supplier"(TRIM(i."Supplier"), i."SKU"), 0) AS "SupplierKey"
    ) supplier_lookup
    WHERE i.load_id = p_load_id;

    -- 3. One product = one brand + one supplier (the upload already checks the file; this is the safety net)
    SELECT string_agg(x.product_code, ', ' ORDER BY x.product_code) INTO v_conflicts
    FROM (
        SELECT pc."ProductCodeName" AS product_code
        FROM   _stock_attrs a
        JOIN   shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = a."ProductCodeKey"
        GROUP  BY pc."ProductCodeName"
        HAVING COUNT(DISTINCT a."BrandKey") > 1 OR COUNT(DISTINCT a."SupplierKey") > 1
        ORDER  BY pc."ProductCodeName"
        LIMIT  50
    ) x;

    IF v_conflicts IS NOT NULL THEN
        RAISE EXCEPTION 'File rejected: each Product must have only one Brand and one Supplier. Products with several: %', v_conflicts;
    END IF;

    -- New SKUs go into DimProduct when all their attributes were found.
    INSERT INTO shinde_shoes."DimProduct"
    (
        "BrandKey", "ProductCodeKey", "ColorKey", "SizeKey", "SupplierKey",
        "SKU", "ProductDesc", "CategoryDesc", "MRP", "SaleRate"
    )
    SELECT DISTINCT ON (a."SKU")
        a."BrandKey", a."ProductCodeKey", a."ColorKey", a."SizeKey", a."SupplierKey",
        a."SKU", a."ProductDesc", a."CategoryDesc", a."MRP", a."SaleRate"
    FROM _stock_attrs a
    WHERE NOT EXISTS (SELECT 1 FROM shinde_shoes."DimProduct" dp WHERE dp."SKU" = a."SKU")
      AND a."BrandKey" IS NOT NULL
      AND a."ProductCodeKey" IS NOT NULL
      AND a."ColorKey" IS NOT NULL
      AND a."SizeKey" IS NOT NULL
      AND a."SupplierKey" IS NOT NULL
    ORDER BY a."SKU", a.row_no DESC
    ON CONFLICT ("SKU") DO NOTHING;

    GET DIAGNOSTICS v_new_skus_created = ROW_COUNT;

    SELECT COUNT(*) INTO v_unresolvable
    FROM _stock_attrs a
    WHERE a."LocationKey" IS NULL
       OR a."ProductCodeKey" IS NULL;

    -- 4. Counted qty per product code + store (all SKUs of a product code are added up)
    DROP TABLE IF EXISTS _stock_count;
    CREATE TEMP TABLE _stock_count ON COMMIT DROP AS
    SELECT
        a."ProductCodeKey",
        a."LocationKey",
        SUM(a."Qty")        AS counted_qty,
        MAX(a."BrandKey")   AS "BrandKey",
        MAX(a."SupplierKey") AS "SupplierKey"
    FROM _stock_attrs a
    WHERE a."LocationKey" IS NOT NULL
      AND a."ProductCodeKey" IS NOT NULL
    GROUP BY a."ProductCodeKey", a."LocationKey";

    SELECT COUNT(*) INTO v_counted FROM _stock_count;

    IF v_counted = 0 THEN
        RAISE EXCEPTION 'Stock file for load_id % has no rows with a known store and product code.', p_load_id;
    END IF;

    -- 5. This file is the new latest stock: every earlier row becomes not-latest, the file's rows are latest
    UPDATE shinde_shoes.stock_fact_master
    SET    latest_flag     = false,
           last_updated_by = 'load_' || p_load_id
    WHERE  latest_flag;

    GET DIAGNOSTICS v_flipped = ROW_COUNT;

    INSERT INTO shinde_shoes.stock_fact_master
    (
        "ProductCodeKey", "LocationKey", "BrandKey", "SupplierKey",
        "DateKey",
        current_qty, stock_as_of, latest_flag, created_by, last_updated_by
    )
    SELECT
        c."ProductCodeKey", c."LocationKey", c."BrandKey", c."SupplierKey",
        shinde_shoes."Fn_Load_DimDate"(p_stock_as_of),
        c.counted_qty, p_stock_as_of, true,
        'load_' || p_load_id, 'load_' || p_load_id
    FROM _stock_count c
    JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = c."ProductCodeKey";

    -- 6. The same stock split by colour and size (stock_fact_by_size): one row per product code + colour +
    --    size + store. Same latest rule as step 5; it must add up to stock_fact_master.
    SELECT "DateKey" INTO v_date_key
    FROM   shinde_shoes.stock_fact_master
    WHERE  stock_as_of = p_stock_as_of AND created_by = 'load_' || p_load_id
    LIMIT  1;

    UPDATE shinde_shoes.stock_fact_by_size
    SET    latest_flag = false
    WHERE  latest_flag;

    INSERT INTO shinde_shoes.stock_fact_by_size
        ("ProductCodeKey", "ColourKey", "Size", "LocationKey", "DateKey",
         current_qty, stock_as_of, latest_flag, load_id, created_by)
    SELECT a."ProductCodeKey",
           COALESCE(a."ColorKey", 0),
           COALESCE(NULLIF(TRIM(i."Size"), ''), 'UNKNOWN'),
           a."LocationKey",
           v_date_key, SUM(a."Qty"), p_stock_as_of, true, p_load_id, 'load_' || p_load_id
    FROM   _stock_attrs a
    JOIN   shinde_shoes.stg_stock_2 i ON i.load_id = p_load_id AND i.row_no = a.row_no
    WHERE  a."LocationKey" IS NOT NULL
      AND  a."ProductCodeKey" IS NOT NULL
    GROUP  BY a."ProductCodeKey", COALESCE(a."ColorKey", 0), COALESCE(NULLIF(TRIM(i."Size"), ''), 'UNKNOWN'), a."LocationKey";

    GET DIAGNOSTICS v_size_rows = ROW_COUNT;

    SELECT string_agg(x.k, ', ' ORDER BY x.k) INTO v_size_mismatch
    FROM (
        SELECT pc."ProductCodeName" || ' @ ' || l."locationName" AS k
        FROM  (SELECT "ProductCodeKey", "LocationKey", current_qty AS q
               FROM   shinde_shoes.stock_fact_master
               WHERE  created_by = 'load_' || p_load_id AND stock_as_of = p_stock_as_of) m
        FULL JOIN
              (SELECT "ProductCodeKey", "LocationKey", SUM(current_qty) AS q
               FROM   shinde_shoes.stock_fact_by_size
               WHERE  load_id = p_load_id AND stock_as_of = p_stock_as_of
               GROUP  BY 1, 2) s
              USING ("ProductCodeKey", "LocationKey")
        JOIN   shinde_shoes."DimProductCode" pc USING ("ProductCodeKey")
        JOIN   shinde_shoes."DimLocation"    l  USING ("LocationKey")
        WHERE  COALESCE(m.q, 0) <> COALESCE(s.q, 0)
        ORDER  BY 1
        LIMIT  50
    ) x;

    IF v_size_mismatch IS NOT NULL THEN
        RAISE EXCEPTION 'Stock load %: the colour/size split does not add up to the stock for: %', p_load_id, v_size_mismatch;
    END IF;

    RAISE NOTICE
        'Stock file posted. Load ID: %, stock as of: %, file rows: %, product code + store rows: %, colour/size rows: %, earlier rows set to not-latest: %, new SKUs created: %, rows skipped (unknown store or product code): %',
        p_load_id, p_stock_as_of, v_total_rows, v_counted, v_size_rows, v_flipped, v_new_skus_created, v_unresolvable;
    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('stock_as_of', p_stock_as_of, 'file_rows', v_total_rows, 'rows_loaded', v_counted, 'size_rows', v_size_rows, 'earlier_rows_not_latest', v_flipped, 'new_skus', v_new_skus_created, 'skipped', v_unresolvable));
END;
$procedure$
;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_reset_fact_and_transaction_tables(IN p_confirm text)
 LANGUAGE plpgsql
AS $procedure$
BEGIN
    IF p_confirm IS DISTINCT FROM 'RESET' THEN
        RAISE EXCEPTION
            'Refusing to run: this TRUNCATEs stock_fact_master, stock_fact_by_size and purchase_bill_register -- every stock position and purchase bill record will be lost. To proceed, call with the exact confirmation text: CALL shinde_shoes.sp_reset_fact_and_transaction_tables(''RESET'');';
    END IF;
    TRUNCATE TABLE
        shinde_shoes.stock_fact_master,
        shinde_shoes.stock_fact_by_size,
        shinde_shoes.purchase_bill_register
    RESTART IDENTITY;
    RAISE NOTICE 'stock_fact_master, stock_fact_by_size and purchase_bill_register are now empty. Dim tables and staging tables were left untouched.';
END;
$procedure$
;

DROP TABLE IF EXISTS shinde_shoes.stock_fact_by_sku;
COMMIT;
