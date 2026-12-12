-- 062_mv_stock_sales_summary.sql
-- Physical dataset for the "Products in Stock" and "Supplier Summary" charts: ONE ROW PER PRODUCT THAT HAS STOCK,
-- sold or not. Replaces the need for mv_stock_not_sold_daily (product x day) + mv_unsold_stock_by_window
-- (product x window) in those charts; both old views are left in place.
--   stock_qty            : current stock (all stores)
--   stock_age_days       : qty-weighted age of the current stock (latest stg_stock_2 load)
--   sold_qty             : total qty sold over all sales history (0 = never sold)
--   last_sale_date       : NULL = never sold
--   anchor_date          : latest sale date in the data
--   days_since_last_sale : anchor_date - last_sale_date (NULL = never sold)
-- "Not sold in last N days" = last_sale_date IS NULL OR last_sale_date < anchor_date - (N - 1).
-- Supplier summary chart: group by supplier_name; qty = SUM(stock_qty);
--   weighted days = SUM(stock_age_days * stock_qty) / NULLIF(SUM(stock_qty), 0)
-- Reads mv_sales_detail_enriched: refresh after it (see the refresh_all_mvs change in this file).
-- Rollback: 062_mv_stock_sales_summary_rollback.sql
-- Previous refresh_all_mvs: db/backups/before_062/refresh_all_mvs.sql
-- Run on localhost:5433 only.

CREATE MATERIALIZED VIEW IF NOT EXISTS shinde_shoes.mv_stock_sales_summary
TABLESPACE pg_default
AS
 WITH stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            sum(v_stock_current.current_qty) AS stock_qty
           FROM shinde_shoes.v_stock_current
          WHERE v_stock_current."ProductCode" IS NOT NULL
          GROUP BY v_stock_current."ProductCode"
         HAVING sum(v_stock_current.current_qty) > 0::numeric
        ), stock_age AS (
         SELECT pc."ProductCodeName" AS product_code,
            round(sum(s_1."StockDays"::numeric * s_1."Qty") / NULLIF(sum(s_1."Qty"), 0::numeric), 1) AS stock_age_days
           FROM shinde_shoes.stg_stock_2 s_1
             JOIN shinde_shoes."DimProduct" dp ON dp."SKU"::text = s_1."SKU"::text
             JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = dp."ProductCodeKey"
          WHERE s_1.load_id = (( SELECT max(stg_stock_2.load_id) AS max
                   FROM shinde_shoes.stg_stock_2)) AND s_1."Qty" > 0::numeric AND s_1."StockDays" IS NOT NULL
          GROUP BY pc."ProductCodeName"
        ), prod AS (
         SELECT pc."ProductCodeName" AS product_code,
            pc."ProdDescription" AS product_description,
            mode() WITHIN GROUP (ORDER BY b."BrandName") AS brand_name,
            mode() WITHIN GROUP (ORDER BY su."SupplierName") AS supplier_name,
            cat."CategoryName" AS category
           FROM shinde_shoes."DimProductCode" pc
             JOIN shinde_shoes."DimProduct" dp ON dp."ProductCodeKey" = pc."ProductCodeKey"
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
             LEFT JOIN shinde_shoes."DimCategory" cat ON cat."CategoryKey" = sc."CategoryKey"
             LEFT JOIN shinde_shoes."DimBrand" b ON b."BrandKey" = dp."BrandKey"
             LEFT JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = dp."SupplierKey"
          GROUP BY pc."ProductCodeName", pc."ProdDescription", cat."CategoryName"
        ), sold AS (
         SELECT mv_sales_detail_enriched."ProductCodeName" AS product_code,
            sum(mv_sales_detail_enriched."SaleQty") AS sold_qty,
            max(mv_sales_detail_enriched."Fulldate")::date AS last_sale_date
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE mv_sales_detail_enriched."SaleQty" > 0 AND mv_sales_detail_enriched."ProductCodeName" IS NOT NULL
          GROUP BY mv_sales_detail_enriched."ProductCodeName"
        ), anchor AS (
         SELECT max(mv_sales_detail_enriched."Fulldate")::date AS anchor_date
           FROM shinde_shoes.mv_sales_detail_enriched
        )
 SELECT s.product_code,
    p.product_description,
    p.brand_name,
    p.supplier_name,
    p.category,
    s.stock_qty,
    sa.stock_age_days,
    COALESCE(so.sold_qty, 0) AS sold_qty,
    so.last_sale_date,
    a.anchor_date,
    a.anchor_date - so.last_sale_date AS days_since_last_sale
   FROM stock s
     JOIN prod p ON p.product_code::text = s.product_code::text
     LEFT JOIN stock_age sa ON sa.product_code::text = s.product_code::text
     LEFT JOIN sold so ON so.product_code::text = s.product_code::text
     CROSS JOIN anchor a
WITH DATA;

-- one row per product; needed for REFRESH ... CONCURRENTLY
CREATE UNIQUE INDEX IF NOT EXISTS ux_mv_stock_sales_summary
    ON shinde_shoes.mv_stock_sales_summary USING btree
    (product_code COLLATE pg_catalog."default")
    TABLESPACE pg_default;

-- refresh_all_mvs: same as before, plus mv_stock_sales_summary at the end (reads mv_sales_detail_enriched).

CREATE OR REPLACE PROCEDURE shinde_shoes.refresh_all_mvs()
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id bigint;   -- shinde_shoes.proc_run_log
    -- Same order as before: a view built on another view comes after it
    -- (customer_summary_v2 after customer_bill_level_v2, product_kpi_daily_agg after
    -- daily_qty_netamount_full, supplier_monthly_trend_full after supplier_full_performance,
    -- age_vendors_detail and product_sales_stock_window after sales_detail_enriched,
    -- product_sales_stock_long after product_sales_stock_window, stock_not_sold_daily after sales_detail_enriched,
    -- active_suppliers after sales_detail_enriched, and supplier_sales_detail / stock_by_store_supplier /
    -- supplier_purchase_monthly after active_suppliers).
    v_views       text[] := ARRAY[
        'mv_sales_detail_enriched',
        'mv_customer_bill_level_v2',
        'mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty',
        'mv_daily_qty_netamount_full',
        'mv_monthly_product_sales_trend',
        'mv_product_bucket_full_store',
        'mv_sales_reporting',
        'mv_store_top_products_full_trend',
        'mv_supplier_full_performance',
        'mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta',
        'mv_customer_summary_v2',
        'mv_product_kpi_daily_agg',
        'mv_supplier_monthly_trend_full',
        'mv_age_vendors_detail',
        'mv_product_sales_stock_window',
        'mv_product_sales_stock_long',
        'mv_stock_not_sold_daily',
        'mv_monthly_age_vendors_by_store',  -- built on mv_sales_detail_enriched, so it comes after it
        'mv_active_suppliers',              -- 037: reads mv_sales_detail_enriched
        'mv_supplier_sales_detail',         -- 038: reads mv_active_suppliers
        'mv_stock_by_store_supplier',       -- 039: reads mv_active_suppliers
        'mv_supplier_purchase_monthly',     -- 040: reads mv_active_suppliers
        'mv_top_sales_vs_stock',            -- 043: reads mv_sales_detail_enriched
        'mv_unsold_stock_by_window',        -- 045: reads mv_stock_not_sold_daily
        'mv_stock_sales_summary'            -- 062: reads mv_sales_detail_enriched
    ];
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
    v_run_id := shinde_shoes.fn_proc_run_start('refresh_all_mvs', NULL, NULL);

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
