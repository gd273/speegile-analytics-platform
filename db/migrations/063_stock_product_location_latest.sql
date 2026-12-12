-- 063_stock_product_location_latest.sql
-- Stock upload changes:
--   1. The stock date is typed by the user in a popup at upload time (stock_as_of); the file name is no longer read for stock files.
--   2. One Product = one Brand + one Supplier. The upload rejects a file where a product has more than one (app layer, before any
--      procedure runs); sp_process_stock_load repeats the check as a safety net.
--   3. stock_fact_master is now ONE ROW PER PRODUCT CODE + STORE + STOCK DATE (qty = sum of all SKUs), no SKU level.
--      Removed columns : SKUKey, ColorKey, SizeKey, last_transaction_id, as_of_inventory, as_of_purchases, as_of_sales, last_date
--      New columns     : stock_as_of (date typed at upload), latest_flag (true = latest stock)
--      A new stock file sets latest_flag = false on ALL earlier rows and inserts its rows as latest.
--      v_stock_current = the latest rows only (latest_flag = true), at product code + store level.
--   4. stock_count_history and upload_file_date are retired: moved to schema shinde_shoes_backup_063 (data kept).
--      The purchase file date check now compares with the latest bill date in purchase_bill_register.
--   5. The MVs that read v_stock_current are dropped and recreated (11 objects). Only mv_active_suppliers and
--      mv_stock_by_store_supplier change: they used SKUKey, so they are now at product code level
--      (MRP = average MRP of the product code's SKUs, purchase rate = latest purchase rate of the product code).
--      The others are recreated unchanged. refresh_all_mvs is unchanged (same MV names, same order).
-- Requires stock_fact_master to be EMPTY (it is truncated by hand before this runs); the new rows are product-code level.
-- Rollback: 063_stock_product_location_latest_rollback.sql
-- Previous definitions: db/backups/before_063/
-- Run on localhost:5433 only.

BEGIN;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM shinde_shoes.stock_fact_master) THEN
        RAISE EXCEPTION '063: stock_fact_master must be empty (TRUNCATE it first and reload the stock file afterwards).';
    END IF;
END $$;

-- 1. Backups (kept)
CREATE SCHEMA IF NOT EXISTS shinde_shoes_backup_063;
CREATE TABLE shinde_shoes_backup_063.stock_fact_master_063 AS SELECT * FROM shinde_shoes.stock_fact_master;
ALTER TABLE shinde_shoes.stock_count_history SET SCHEMA shinde_shoes_backup_063;
ALTER TABLE shinde_shoes.upload_file_date    SET SCHEMA shinde_shoes_backup_063;

-- 2. Drop everything built on v_stock_current (leaves first)
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_by_store_supplier;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_sales_summary;
DROP VIEW IF EXISTS shinde_shoes.v_product_sales_stock_long;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_sales_stock_long;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_sales_stock_window;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_unsold_stock_by_window;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_not_sold_daily;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_supplier_sales_detail;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_supplier_purchase_monthly;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_active_suppliers;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_top_sales_vs_stock;
DROP VIEW IF EXISTS shinde_shoes.v_stock_current;

-- 3. stock_fact_master: product code + store + stock date
ALTER TABLE shinde_shoes.stock_fact_master DROP CONSTRAINT IF EXISTS stock_fact_master_pkey;
ALTER TABLE shinde_shoes.stock_fact_master
    DROP COLUMN "SKUKey",
    DROP COLUMN "ColorKey",
    DROP COLUMN "SizeKey",
    DROP COLUMN last_transaction_id,
    DROP COLUMN as_of_inventory,
    DROP COLUMN as_of_purchases,
    DROP COLUMN as_of_sales,
    DROP COLUMN last_date;
ALTER TABLE shinde_shoes.stock_fact_master
    ADD COLUMN stock_as_of date    NOT NULL,
    ADD COLUMN latest_flag boolean NOT NULL DEFAULT true;
ALTER TABLE shinde_shoes.stock_fact_master ALTER COLUMN "ProductCodeKey" SET NOT NULL;
ALTER TABLE shinde_shoes.stock_fact_master ADD PRIMARY KEY ("ProductCodeKey", "LocationKey", stock_as_of);
-- exactly one latest row per product code + store
CREATE UNIQUE INDEX ux_stock_fact_master_latest
    ON shinde_shoes.stock_fact_master ("ProductCodeKey", "LocationKey") WHERE latest_flag;
CREATE INDEX ix_stock_fact_master_stock_as_of ON shinde_shoes.stock_fact_master (stock_as_of);

-- 4. Procedures
DROP PROCEDURE IF EXISTS shinde_shoes.sp_process_stock_load(integer);
DROP PROCEDURE IF EXISTS shinde_shoes.sp_process_upload(integer, text);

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
        SELECT NULLIF(shinde_shoes."Fn_Validate_Size"(TRIM(i."SizeDesc"), TRIM(i."Size"), i."SKU"), 0) AS "SizeKey"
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
        "CategoryKey", "SubCategoryKey", "DateKey",
        current_qty, stock_as_of, latest_flag, created_by, last_updated_by
    )
    SELECT
        c."ProductCodeKey", c."LocationKey", c."BrandKey", c."SupplierKey",
        sc."CategoryKey", pc."SubCategoryKey",
        shinde_shoes."Fn_Load_DimDate"(p_stock_as_of),
        c.counted_qty, p_stock_as_of, true,
        'load_' || p_load_id, 'load_' || p_load_id
    FROM _stock_count c
    JOIN shinde_shoes."DimProductCode" pc      ON pc."ProductCodeKey" = c."ProductCodeKey"
    LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey";

    RAISE NOTICE
        'Stock file posted. Load ID: %, stock as of: %, file rows: %, product code + store rows: %, earlier rows set to not-latest: %, new SKUs created: %, rows skipped (unknown store or product code): %',
        p_load_id, p_stock_as_of, v_total_rows, v_counted, v_flipped, v_new_skus_created, v_unresolvable;
    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('stock_as_of', p_stock_as_of, 'file_rows', v_total_rows, 'rows_loaded', v_counted, 'earlier_rows_not_latest', v_flipped, 'new_skus', v_new_skus_created, 'skipped', v_unresolvable));
END;
$procedure$;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_check_file_date(IN p_load_id integer, IN p_file_type text)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_filename   text;
    v_label      text;
    v_example    text;
    v_parts      text[];
    v_date       date;
    v_last_date  date;
    v_last_load  integer;
    v_last_file  text;
BEGIN
    CASE lower(p_file_type)
        WHEN 'inventory' THEN
            -- The stock date is typed by the user at upload time (stock_as_of) and checked by the upload and by
            -- sp_process_stock_load, so the file name is not read for stock files.
            RETURN;
        WHEN 'purchase' THEN
            v_label   := 'Purchase';
            v_example := 'shindeshoes_purchase_Mis_Purchase_Summary07_09_2026_-_14_09_2026.csv';
        ELSE
            RAISE EXCEPTION 'sp_check_file_date: unknown file type ''%'' (use inventory or purchase)', p_file_type;
    END CASE;

    SELECT filename INTO v_filename FROM public.load_master WHERE id = p_load_id;

    -- 1. The date in the file name (last one wins, so a "from - to" range uses the "to" date)
    SELECT r.m INTO v_parts
    FROM   regexp_matches(COALESCE(v_filename, ''), '(\d{1,2})[-_.](\d{1,2})[-_.](\d{4})', 'g')
           WITH ORDINALITY AS r(m, n)
    ORDER  BY r.n DESC
    LIMIT  1;

    IF v_parts IS NULL THEN
        RAISE EXCEPTION
            'File rejected: the % file name "%" has no date. Add the date to the file name as DD_MM_YYYY, for example %.',
            v_label, COALESCE(v_filename, ''), v_example;
    END IF;

    BEGIN
        v_date := make_date(v_parts[3]::int, v_parts[2]::int, v_parts[1]::int);
    EXCEPTION WHEN others THEN
        RAISE EXCEPTION
            'File rejected: the % file name "%" has an invalid date (%-%-%). Use DD_MM_YYYY, for example %.',
            v_label, v_filename, v_parts[1], v_parts[2], v_parts[3], v_example;
    END;

    IF v_date > CURRENT_DATE THEN
        RAISE EXCEPTION
            'File rejected: the % file name "%" has the date %, which is after today (%).',
            v_label, v_filename, to_char(v_date, 'DD-MM-YYYY'), to_char(CURRENT_DATE, 'DD-MM-YYYY');
    END IF;

    -- 2. Must be newer than the last purchase loaded (a repeat or an older file is rejected)
    SELECT r.bill_date, r.load_id INTO v_last_date, v_last_load
    FROM   shinde_shoes.purchase_bill_register r
    WHERE  r.load_id <> p_load_id AND r.bill_date IS NOT NULL
    ORDER  BY r.bill_date DESC, r.load_id DESC
    LIMIT  1;

    IF v_last_date IS NOT NULL AND v_date <= v_last_date THEN
        SELECT filename INTO v_last_file FROM public.load_master WHERE id = v_last_load;
        RAISE EXCEPTION
            'File rejected: the % file "%" is dated %, but the last loaded % file ("%") has bills up to %. The file date must be after %. This looks like an old or already uploaded file.',
            v_label, v_filename, to_char(v_date, 'DD-MM-YYYY'),
            lower(v_label), COALESCE(v_last_file, 'unknown'), to_char(v_last_date, 'DD-MM-YYYY'),
            to_char(v_last_date, 'DD-MM-YYYY');
    END IF;
END;
$procedure$;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_process_upload(IN p_load_id integer, IN p_file_type text, IN p_stock_as_of date DEFAULT NULL)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id bigint;   -- shinde_shoes.proc_run_log
BEGIN
    v_run_id := shinde_shoes.fn_proc_run_start('sp_process_upload', p_load_id, jsonb_build_object('file_type', p_file_type));

    IF p_file_type IS NULL THEN
        RAISE EXCEPTION
            'p_file_type is required -- pass one of ''inventory'', ''purchase'', ''sales''.';
    END IF;

    CASE lower(p_file_type)

        WHEN 'inventory' THEN
            IF p_load_id IS NULL THEN
                RAISE EXCEPTION 'p_load_id is required for file_type = ''inventory''.';
            END IF;
            IF p_stock_as_of IS NULL THEN
                RAISE EXCEPTION 'p_stock_as_of (the stock date) is required for file_type = ''inventory''.';
            END IF;
            RAISE NOTICE 'sp_process_upload: running INVENTORY (stock file) chain for load_id %, stock as of %', p_load_id, p_stock_as_of;
            CALL shinde_shoes.sp_check_sku_format('inventory', p_load_id);
            CALL shinde_shoes.sp_validate_stock_load(p_load_id);
            CALL shinde_shoes.sp_process_stock_load(p_load_id, p_stock_as_of);

        WHEN 'purchase' THEN
            IF p_load_id IS NULL THEN
                RAISE EXCEPTION 'p_load_id is required for file_type = ''purchase''.';
            END IF;
            RAISE NOTICE 'sp_process_upload: running PURCHASE chain for load_id %', p_load_id;
            CALL shinde_shoes.sp_check_file_date(p_load_id, 'purchase');
            CALL shinde_shoes.sp_check_sku_format('purchase', p_load_id);
            CALL shinde_shoes.sp_check_purchase_duplicates(p_load_id);
            CALL shinde_shoes.sp_validate_purchase_load(p_load_id);
            CALL shinde_shoes.sp_process_purchase_load(p_load_id);

            -- Remember the bills that were loaded (rows that passed validation)
            INSERT INTO shinde_shoes.purchase_bill_register
                ("Supplier", "BillNo", "LocationName", bill_date, line_count, total_qty, load_id)
            SELECT MIN(s."Supplier"), MIN(s."BillNo"), MIN(s."LocationName"), MIN(s."BillDate"),
                   COUNT(*), SUM(s."Qty"), p_load_id
            FROM   shinde_shoes.stg_purchase_2 s
            WHERE  s.load_id = p_load_id
            GROUP  BY upper(btrim(COALESCE(s."Supplier", ''))), upper(btrim(s."BillNo")), upper(btrim(s."LocationName"));

        WHEN 'sales' THEN
            RAISE NOTICE 'sp_process_upload: sales does not update stock any more -- nothing to do here.';

        ELSE
            RAISE EXCEPTION
                'Unknown p_file_type ''%'' -- must be one of ''inventory'', ''purchase'', ''sales''.',
                p_file_type;

    END CASE;

    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, NULL);
END;
$procedure$;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_reset_fact_and_transaction_tables(IN p_confirm text)
 LANGUAGE plpgsql
AS $procedure$
BEGIN
    IF p_confirm IS DISTINCT FROM 'RESET' THEN
        RAISE EXCEPTION
            'Refusing to run: this TRUNCATEs stock_fact_master and purchase_bill_register -- every stock position and purchase bill record will be lost. To proceed, call with the exact confirmation text: CALL shinde_shoes.sp_reset_fact_and_transaction_tables(''RESET'');';
    END IF;
    TRUNCATE TABLE
        shinde_shoes.stock_fact_master,
        shinde_shoes.purchase_bill_register
    RESTART IDENTITY;
    RAISE NOTICE 'stock_fact_master and purchase_bill_register are now empty. Dim tables and staging tables were left untouched.';
END;
$procedure$;

-- 5. Current stock view (latest rows, product code + store) and the objects built on it
CREATE VIEW shinde_shoes.v_stock_current AS
 SELECT pc."ProductCodeName" AS "ProductCode",
    l."locationName" AS "Location",
    f.current_qty,
    f.stock_as_of,
    f."ProductCodeKey",
    f."LocationKey",
    f."BrandKey",
    f."SupplierKey"
   FROM shinde_shoes.stock_fact_master f
     JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = f."ProductCodeKey"
     JOIN shinde_shoes."DimLocation" l ON l."LocationKey" = f."LocationKey"
  WHERE f.latest_flag;

-- mv_top_sales_vs_stock (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_top_sales_vs_stock AS
WITH cur AS (
         SELECT max(mv_sales_detail_enriched."Fulldate") AS anchor_date
           FROM shinde_shoes.mv_sales_detail_enriched
        ), sales AS (
         SELECT e."ProductCodeName" AS product_code,
            sum(e."SaleQty") FILTER (WHERE e."Fulldate" = c_1.anchor_date) AS yesterday_qty,
            sum(e."SaleQty") FILTER (WHERE e."Fulldate" >= date_trunc('week'::text, c_1.anchor_date::timestamp with time zone)::date) AS week_qty,
            sum(e."SaleQty") FILTER (WHERE e."Fulldate" >= date_trunc('month'::text, c_1.anchor_date::timestamp with time zone)::date) AS month_qty
           FROM shinde_shoes.mv_sales_detail_enriched e
             CROSS JOIN cur c_1
          WHERE e."ProductCodeName" IS NOT NULL AND e."Fulldate" >= LEAST(date_trunc('week'::text, c_1.anchor_date::timestamp with time zone), date_trunc('month'::text, c_1.anchor_date::timestamp with time zone))::date AND e."Fulldate" <= c_1.anchor_date
          GROUP BY e."ProductCodeName"
        ), stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            sum(v_stock_current.current_qty) AS available_qty
           FROM shinde_shoes.v_stock_current
          WHERE v_stock_current."ProductCode" IS NOT NULL
          GROUP BY v_stock_current."ProductCode"
         HAVING sum(v_stock_current.current_qty) > 0::numeric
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
        )
 SELECT p.product_code,
    p.product_description,
    p.brand_name,
    p.supplier_name,
    p.category,
    c.anchor_date,
    COALESCE(s.yesterday_qty, 0::bigint) AS yesterday_qty,
    COALESCE(s.week_qty, 0::bigint) AS week_qty,
    COALESCE(s.month_qty, 0::bigint) AS month_qty,
    COALESCE(st.available_qty, 0::numeric) AS available_qty
   FROM prod p
     CROSS JOIN cur c
     LEFT JOIN sales s ON s.product_code::text = p.product_code::text
     LEFT JOIN stock st ON st.product_code::text = p.product_code::text
  WHERE s.product_code IS NOT NULL OR st.product_code IS NOT NULL
WITH DATA;
CREATE UNIQUE INDEX ux_mv_top_sales_vs_stock ON shinde_shoes.mv_top_sales_vs_stock USING btree (product_code);

-- mv_active_suppliers (rewritten: product code level)
CREATE MATERIALIZED VIEW shinde_shoes.mv_active_suppliers AS
WITH rule AS (
         SELECT 3 AS min_purchase_months,
            200 AS min_units_12m,
            max(mv_sales_detail_enriched."Fulldate") AS last_day,
            (max(mv_sales_detail_enriched."Fulldate") - '1 year'::interval)::date + 1 AS first_day
           FROM shinde_shoes.mv_sales_detail_enriched
        ), sales AS (
         SELECT COALESCE(e."SupplierName", 'Unknown'::character varying) AS supplier_name,
            sum(e."SaleQty") AS units_12m,
            count(DISTINCT e."ProductCodeName") AS products_sold_12m,
            max(e."Fulldate") AS last_sale_date
           FROM shinde_shoes.mv_sales_detail_enriched e,
            rule r_1
          WHERE e."SaleQty" > 0 AND e."Fulldate" >= r_1.first_day AND e."Fulldate" <= r_1.last_day
          GROUP BY (COALESCE(e."SupplierName", 'Unknown'::character varying))
        ), purch AS (
         SELECT COALESCE(su."SupplierName", 'Unknown'::character varying) AS supplier_name,
            count(DISTINCT date_trunc('month'::text, f."LastPurDate"::timestamp with time zone)) FILTER (WHERE f."LastPurDate" >= r_1.first_day AND f."LastPurDate" <= r_1.last_day) AS purchase_months_12m,
            max(f."LastPurDate") FILTER (WHERE f."LastPurDate" <= r_1.last_day) AS last_purchase_date
           FROM shinde_shoes."FactSalesDetail" f
             JOIN shinde_shoes."DimProduct" dp ON dp."SKUKey" = f."SKUKey"
             LEFT JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = dp."SupplierKey"
             CROSS JOIN rule r_1
          GROUP BY (COALESCE(su."SupplierName", 'Unknown'::character varying))
        ), stock AS (
         SELECT COALESCE(su."SupplierName", 'Unknown'::character varying) AS supplier_name,
            sum(v.current_qty) AS stock_units
           FROM shinde_shoes.v_stock_current v
             LEFT JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = v."SupplierKey"
          WHERE v.current_qty > 0::numeric
          GROUP BY (COALESCE(su."SupplierName", 'Unknown'::character varying))
        ), names AS (
         SELECT sales.supplier_name
           FROM sales
        UNION
         SELECT purch.supplier_name
           FROM purch
        UNION
         SELECT stock.supplier_name
           FROM stock
        )
 SELECT n.supplier_name,
    COALESCE(s.units_12m, 0::bigint) AS units_12m,
    COALESCE(s.products_sold_12m, 0::bigint) AS products_sold_12m,
    COALESCE(p.purchase_months_12m, 0::bigint) AS purchase_months_12m,
    p.last_purchase_date,
    s.last_sale_date,
    COALESCE(k.stock_units, 0::numeric) AS stock_units,
    COALESCE(p.purchase_months_12m, 0::bigint) >= r.min_purchase_months AND COALESCE(s.units_12m, 0::bigint) >= r.min_units_12m AS is_active
   FROM names n
     CROSS JOIN rule r
     LEFT JOIN sales s ON s.supplier_name::text = n.supplier_name::text
     LEFT JOIN purch p ON p.supplier_name::text = n.supplier_name::text
     LEFT JOIN stock k ON k.supplier_name::text = n.supplier_name::text
WITH DATA;
CREATE UNIQUE INDEX ux_mv_active_suppliers ON shinde_shoes.mv_active_suppliers USING btree (supplier_name);

-- mv_supplier_purchase_monthly (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_purchase_monthly AS
WITH pur AS (
         SELECT date_trunc('month'::text, f.bill_date::timestamp with time zone)::date AS month_start,
            l."locationName" AS location_name,
            su."SupplierName" AS supplier_name,
            sum(f.qty) AS purchase_qty,
            sum(f.qty * f.purchase_rate) AS purchase_value,
            sum(f.qty * f.sale_rate) AS purchase_sale_value
           FROM shinde_shoes.purchase_fact_detail f
             JOIN shinde_shoes."DimLocation" l ON l."LocationKey" = f."LocationKey"
             JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = f."SupplierKey"
          GROUP BY (date_trunc('month'::text, f.bill_date::timestamp with time zone)::date), l."locationName", su."SupplierName"
        ), sold AS (
         SELECT date_trunc('month'::text, e."Fulldate"::timestamp with time zone)::date AS month_start,
            COALESCE(e."locationName", 'Unknown'::character varying) AS location_name,
            e."SupplierName" AS supplier_name,
            sum(e."SaleQty") FILTER (WHERE e."SaleQty" > 0) AS sold_qty,
            sum(e."NetAmount") AS sold_amount
           FROM shinde_shoes.mv_sales_detail_enriched e
          GROUP BY (date_trunc('month'::text, e."Fulldate"::timestamp with time zone)::date), (COALESCE(e."locationName", 'Unknown'::character varying)), e."SupplierName"
        )
 SELECT COALESCE(p.month_start, s.month_start) AS month_start,
    COALESCE(p.location_name, s.location_name) AS location_name,
    COALESCE(p.supplier_name, s.supplier_name) AS supplier_name,
    COALESCE(p.purchase_qty, 0::numeric) AS purchase_qty,
    COALESCE(p.purchase_value, 0::numeric) AS purchase_value,
    COALESCE(p.purchase_sale_value, 0::numeric) AS purchase_sale_value,
    COALESCE(s.sold_qty, 0::bigint) AS sold_qty,
    COALESCE(s.sold_amount, 0::numeric) AS sold_amount
   FROM pur p
     FULL JOIN sold s ON s.month_start = p.month_start AND s.location_name::text = p.location_name::text AND s.supplier_name::text = p.supplier_name::text
     JOIN shinde_shoes.mv_active_suppliers a ON a.supplier_name::text = COALESCE(p.supplier_name, s.supplier_name)::text AND a.is_active
WITH DATA;
CREATE UNIQUE INDEX ux_mv_supplier_purchase_monthly ON shinde_shoes.mv_supplier_purchase_monthly USING btree (month_start, location_name, supplier_name);

-- mv_supplier_sales_detail (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_sales_detail AS
WITH descr AS (
         SELECT mv_sales_detail_enriched."ProductCodeName" AS product_code,
            mode() WITHIN GROUP (ORDER BY mv_sales_detail_enriched."ProdDescription") AS product_description
           FROM shinde_shoes.mv_sales_detail_enriched
          GROUP BY mv_sales_detail_enriched."ProductCodeName"
        )
 SELECT e."Fulldate" AS sale_date,
    COALESCE(e."locationName", 'Unknown'::character varying) AS location_name,
    e."SupplierName" AS supplier_name,
    COALESCE(e."BrandName", 'Unknown'::character varying) AS brand_name,
    COALESCE(e."CategoryName", 'Unknown'::character varying) AS category_name,
    COALESCE(e."ProductCodeName", 'Unknown'::character varying) AS product_code,
    d.product_description,
    e.stock_age_bucket_code AS age_bucket_code,
    e.stock_age_bucket AS age_bucket,
    (e.stock_age_bucket_code::text || ') '::text) || e.stock_age_bucket AS age_bucket_label,
    sum(e."SaleQty") FILTER (WHERE e."SaleQty" > 0) AS items_sold,
    sum(- e."SaleQty") FILTER (WHERE e."SaleQty" < 0) AS return_qty,
    sum(e."NetAmount") AS net_amount,
    sum(e."SKUMRP" * e."SaleQty"::numeric) FILTER (WHERE e."SaleQty" > 0) AS mrp_amount,
    sum(e."TotalDiscountAmount") FILTER (WHERE e."SaleQty" > 0) AS discount_amount,
    sum(e."DisplayStockDays" * e."SaleQty") FILTER (WHERE e."SaleQty" > 0) AS age_days_x_qty
   FROM shinde_shoes.mv_sales_detail_enriched e
     JOIN shinde_shoes.mv_active_suppliers a ON a.supplier_name::text = e."SupplierName"::text AND a.is_active
     LEFT JOIN descr d ON d.product_code::text = e."ProductCodeName"::text
  GROUP BY e."Fulldate", (COALESCE(e."locationName", 'Unknown'::character varying)), e."SupplierName", (COALESCE(e."BrandName", 'Unknown'::character varying)), (COALESCE(e."CategoryName", 'Unknown'::character varying)), (COALESCE(e."ProductCodeName", 'Unknown'::character varying)), d.product_description, e.stock_age_bucket_code, e.stock_age_bucket, ((e.stock_age_bucket_code::text || ') '::text) || e.stock_age_bucket)
WITH DATA;
CREATE INDEX ix_mv_supplier_sales_detail_date ON shinde_shoes.mv_supplier_sales_detail USING btree (sale_date);
CREATE INDEX ix_mv_supplier_sales_detail_supplier ON shinde_shoes.mv_supplier_sales_detail USING btree (supplier_name, sale_date);
CREATE UNIQUE INDEX ux_mv_supplier_sales_detail ON shinde_shoes.mv_supplier_sales_detail USING btree (sale_date, location_name, supplier_name, brand_name, category_name, product_code, age_bucket_code);

-- mv_stock_not_sold_daily (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_not_sold_daily AS
WITH cur AS (
         SELECT min(mv_sales_detail_enriched."Fulldate") AS first_day,
            max(mv_sales_detail_enriched."Fulldate") AS last_day
           FROM shinde_shoes.mv_sales_detail_enriched
        ), days AS (
         SELECT g.g::date AS sale_date
           FROM cur,
            LATERAL generate_series(cur.first_day::timestamp with time zone, cur.last_day::timestamp with time zone, '1 day'::interval) g(g)
        ), stock AS (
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
            mv_sales_detail_enriched."Fulldate" AS sale_date,
            sum(mv_sales_detail_enriched."SaleQty") AS sold_qty
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE mv_sales_detail_enriched."SaleQty" > 0 AND mv_sales_detail_enriched."ProductCodeName" IS NOT NULL
          GROUP BY mv_sales_detail_enriched."ProductCodeName", mv_sales_detail_enriched."Fulldate"
        ), last_sale AS (
         SELECT sold.product_code,
            max(sold.sale_date) AS last_sale_date
           FROM sold
          GROUP BY sold.product_code
        )
 SELECT d.sale_date,
    s.product_code,
    p.product_description,
    p.brand_name,
    p.supplier_name,
    p.category,
    s.stock_qty,
    COALESCE(so.sold_qty, 0::bigint) AS sold_qty,
    ls.last_sale_date,
    sa.stock_age_days
   FROM stock s
     CROSS JOIN days d
     JOIN prod p ON p.product_code::text = s.product_code::text
     LEFT JOIN sold so ON so.product_code::text = s.product_code::text AND so.sale_date = d.sale_date
     LEFT JOIN last_sale ls ON ls.product_code::text = s.product_code::text
     LEFT JOIN stock_age sa ON sa.product_code::text = s.product_code::text
WITH DATA;
CREATE INDEX ix_mv_stock_not_sold_daily_date ON shinde_shoes.mv_stock_not_sold_daily USING btree (sale_date);
CREATE UNIQUE INDEX ux_mv_stock_not_sold_daily ON shinde_shoes.mv_stock_not_sold_daily USING btree (product_code, sale_date);

-- mv_unsold_stock_by_window (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_unsold_stock_by_window AS
WITH base AS (
         SELECT mv_stock_not_sold_daily.product_code,
            max(mv_stock_not_sold_daily.product_description::text) AS product_description,
            max(mv_stock_not_sold_daily.brand_name::text) AS brand_name,
            max(mv_stock_not_sold_daily.supplier_name::text) AS supplier_name,
            max(mv_stock_not_sold_daily.category::text) AS category,
            max(mv_stock_not_sold_daily.stock_qty) AS stock_qty,
            max(mv_stock_not_sold_daily.stock_age_days) AS stock_age_days,
            max(mv_stock_not_sold_daily.last_sale_date) AS last_sale_date,
            max(mv_stock_not_sold_daily.sale_date) AS anchor_date
           FROM shinde_shoes.mv_stock_not_sold_daily
          GROUP BY mv_stock_not_sold_daily.product_code
        )
 SELECT w.window_days,
    b.product_code,
    b.product_description,
    b.brand_name,
    b.supplier_name,
    b.category,
    b.stock_qty,
    b.stock_age_days,
    b.last_sale_date,
    b.anchor_date,
    b.anchor_date - b.last_sale_date AS days_since_last_sale
   FROM base b
     CROSS JOIN ( VALUES (7), (15), (30), (60), (90), (180), (365)) w(window_days)
  WHERE b.last_sale_date IS NULL OR b.last_sale_date < (b.anchor_date - (w.window_days - 1))
WITH DATA;
CREATE UNIQUE INDEX ux_mv_unsold_stock_by_window ON shinde_shoes.mv_unsold_stock_by_window USING btree (window_days, product_code);

-- mv_product_sales_stock_window (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_window AS
WITH cur AS (
         SELECT date_trunc('month'::text, max(mv_sales_detail_enriched."Fulldate")::timestamp with time zone)::date AS cur_month
           FROM shinde_shoes.mv_sales_detail_enriched
        ), prod AS (
         SELECT pc."ProductCodeKey",
            pc."ProductCodeName" AS product_code,
            pc."ProdDescription" AS product_description,
            sc."SubCategoryName" AS sub_category,
            cat."CategoryName" AS category,
            mode() WITHIN GROUP (ORDER BY b."BrandName") AS brand_name,
            mode() WITHIN GROUP (ORDER BY s."SupplierName") AS supplier_name
           FROM shinde_shoes."DimProductCode" pc
             JOIN shinde_shoes."DimProduct" dp ON dp."ProductCodeKey" = pc."ProductCodeKey"
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
             LEFT JOIN shinde_shoes."DimCategory" cat ON cat."CategoryKey" = sc."CategoryKey"
             LEFT JOIN shinde_shoes."DimBrand" b ON b."BrandKey" = dp."BrandKey"
             LEFT JOIN shinde_shoes."DimSupplier" s ON s."SupplierKey" = dp."SupplierKey"
          GROUP BY pc."ProductCodeKey", pc."ProductCodeName", pc."ProdDescription", sc."SubCategoryName", cat."CategoryName"
        ), monthly AS (
         SELECT mv_sales_detail_enriched."ProductCodeName" AS product_code,
            date_trunc('month'::text, mv_sales_detail_enriched."Fulldate"::timestamp with time zone)::date AS sale_month,
            sum(mv_sales_detail_enriched."SaleQty") AS qty
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE mv_sales_detail_enriched."ProductCodeName" IS NOT NULL
          GROUP BY mv_sales_detail_enriched."ProductCodeName", (date_trunc('month'::text, mv_sales_detail_enriched."Fulldate"::timestamp with time zone)::date)
        ), stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            sum(v_stock_current.current_qty) AS stock_qty
           FROM shinde_shoes.v_stock_current
          WHERE v_stock_current."ProductCode" IS NOT NULL
          GROUP BY v_stock_current."ProductCode"
        ), offs AS (
         SELECT cur.cur_month,
            o.m_off
           FROM cur,
            generate_series('-1'::integer, 11) o(m_off)
        ), windows AS (
         SELECT w_1.months_selected
           FROM ( VALUES (3), (6), (9), (12)) w_1(months_selected)
        ), rows_all AS (
         SELECT p_1.product_code,
            o.m_off,
            COALESCE(cy.qty, 0::bigint) AS cy_qty,
            COALESCE(py.qty, 0::bigint) AS py_qty,
                CASE
                    WHEN o.m_off = 0 THEN COALESCE(st.stock_qty, 0::numeric)
                    ELSE 0::numeric
                END AS stock_qty
           FROM prod p_1
             CROSS JOIN offs o
             LEFT JOIN monthly cy ON cy.product_code::text = p_1.product_code::text AND cy.sale_month = (o.cur_month - make_interval(months => o.m_off))::date
             LEFT JOIN monthly py ON py.product_code::text = p_1.product_code::text AND py.sale_month = (o.cur_month - make_interval(months => o.m_off + 12))::date
             LEFT JOIN stock st ON st.product_code::text = p_1.product_code::text
        )
 SELECT w.months_selected,
    p.product_code,
    p.product_description,
    p.brand_name,
    p.category,
    p.sub_category,
    p.supplier_name,
    r.m_off,
    (( SELECT cur.cur_month - make_interval(months => r.m_off)
           FROM cur))::date AS month_start,
    r.cy_qty,
    r.py_qty,
    r.stock_qty
   FROM rows_all r
     JOIN prod p ON p.product_code::text = r.product_code::text
     JOIN windows w ON r.m_off <= (w.months_selected - 1)
  WHERE r.cy_qty <> 0 OR r.py_qty <> 0 OR r.stock_qty <> 0::numeric
WITH DATA;
CREATE UNIQUE INDEX ux_mv_product_sales_stock_window ON shinde_shoes.mv_product_sales_stock_window USING btree (months_selected, product_code, m_off);

-- mv_product_sales_stock_long (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_long AS
SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '1. Previous Year'::text AS period_type,
    to_char((mv_product_sales_stock_window.month_start - '1 year'::interval)::date::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.py_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.py_qty <> 0
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '2. Current Year'::text AS period_type,
    to_char(mv_product_sales_stock_window.month_start::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.cy_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.cy_qty <> 0
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '3. Current Stock'::text AS period_type,
    'Stock'::text AS month_label,
    mv_product_sales_stock_window.stock_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.m_off = 0 AND mv_product_sales_stock_window.stock_qty <> 0::numeric
WITH DATA;
CREATE INDEX ix_mv_product_sales_stock_long_months ON shinde_shoes.mv_product_sales_stock_long USING btree (months_selected);
CREATE UNIQUE INDEX ux_mv_product_sales_stock_long ON shinde_shoes.mv_product_sales_stock_long USING btree (months_selected, product_code, period_type, month_label);

-- v_product_sales_stock_long (unchanged)
CREATE VIEW shinde_shoes.v_product_sales_stock_long AS
SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '1. Previous Year'::text AS period_type,
    to_char((mv_product_sales_stock_window.month_start - '1 year'::interval)::date::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.py_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.py_qty <> 0
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '2. Current Year'::text AS period_type,
    to_char(mv_product_sales_stock_window.month_start::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.cy_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.cy_qty <> 0
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '3. Current Stock'::text AS period_type,
    'Stock'::text AS month_label,
    mv_product_sales_stock_window.stock_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.m_off = 0 AND mv_product_sales_stock_window.stock_qty <> 0::numeric;

-- mv_stock_sales_summary (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_sales_summary AS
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
            max(mv_sales_detail_enriched."Fulldate") AS last_sale_date
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE mv_sales_detail_enriched."SaleQty" > 0 AND mv_sales_detail_enriched."ProductCodeName" IS NOT NULL
          GROUP BY mv_sales_detail_enriched."ProductCodeName"
        ), anchor AS (
         SELECT max(mv_sales_detail_enriched."Fulldate") AS anchor_date
           FROM shinde_shoes.mv_sales_detail_enriched
        )
 SELECT s.product_code,
    p.product_description,
    p.brand_name,
    p.supplier_name,
    p.category,
    s.stock_qty,
    sa.stock_age_days,
    COALESCE(so.sold_qty, 0::bigint) AS sold_qty,
    so.last_sale_date,
    a.anchor_date,
    a.anchor_date - so.last_sale_date AS days_since_last_sale
   FROM stock s
     JOIN prod p ON p.product_code::text = s.product_code::text
     LEFT JOIN stock_age sa ON sa.product_code::text = s.product_code::text
     LEFT JOIN sold so ON so.product_code::text = s.product_code::text
     CROSS JOIN anchor a
WITH DATA;
CREATE UNIQUE INDEX ux_mv_stock_sales_summary ON shinde_shoes.mv_stock_sales_summary USING btree (product_code);

-- mv_stock_by_store_supplier (rewritten: product code level)
CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_by_store_supplier AS
 WITH cur AS (
         SELECT min(e."Fulldate") AS first_day,
            max(e."Fulldate") AS last_day
           FROM shinde_shoes.mv_sales_detail_enriched e
        ), stk AS (
         SELECT v."ProductCodeKey",
            v."LocationKey",
            max(v."SupplierKey") AS supplier_key,
            sum(v.current_qty) AS stock_qty
           FROM shinde_shoes.v_stock_current v
          WHERE v.current_qty > 0::numeric
          GROUP BY v."ProductCodeKey", v."LocationKey"
        ), sls AS (
         SELECT dp."ProductCodeKey",
            e."LocationKey",
            sum(e."SaleQty") FILTER (WHERE e."Fulldate" > (c_1.last_day - 30)) AS sold_30d,
            sum(e."SaleQty") FILTER (WHERE e."Fulldate" > (c_1.last_day - 90)) AS sold_90d,
            max(e."Fulldate") AS last_sale_date
           FROM shinde_shoes.mv_sales_detail_enriched e
             JOIN shinde_shoes."DimProduct" dp ON dp."SKUKey" = e."SKUKey"
             CROSS JOIN cur c_1
          WHERE e."SaleQty" > 0
          GROUP BY dp."ProductCodeKey", e."LocationKey"
        ), prod AS (
         SELECT dp."ProductCodeKey",
            mode() WITHIN GROUP (ORDER BY dp."SupplierKey") AS supplier_key,
            mode() WITHIN GROUP (ORDER BY dp."BrandKey") AS brand_key,
            avg(NULLIF(dp."MRP", 0::numeric)) AS avg_mrp,
            max(dp."PurchaseDate") AS last_purchase_raw
           FROM shinde_shoes."DimProduct" dp
          GROUP BY dp."ProductCodeKey"
        ), rate AS (
         SELECT DISTINCT ON (f."ProductCodeKey") f."ProductCodeKey",
            f.purchase_rate
           FROM shinde_shoes.purchase_fact_detail f
          WHERE f.purchase_rate > 0::numeric
          ORDER BY f."ProductCodeKey", f.bill_date DESC, f.purchase_id DESC
        ), base AS (
         SELECT COALESCE(k."ProductCodeKey", s."ProductCodeKey") AS product_code_key,
            COALESCE(k."LocationKey", s."LocationKey") AS location_key,
            k.supplier_key AS stock_supplier_key,
            COALESCE(k.stock_qty, 0::numeric) AS stock_qty,
            COALESCE(s.sold_30d, 0::bigint) AS sold_30d,
            COALESCE(s.sold_90d, 0::bigint) AS sold_90d,
            s.last_sale_date
           FROM stk k
             FULL JOIN sls s ON s."ProductCodeKey" = k."ProductCodeKey" AND s."LocationKey" = k."LocationKey"
          WHERE COALESCE(k.stock_qty, 0::numeric) > 0::numeric OR COALESCE(s.sold_90d, 0::bigint) > 0
        ), agg AS (
         SELECT l."locationName" AS location_name,
            su."SupplierName" AS supplier_name,
            pc."ProductCodeName" AS product_code,
            mode() WITHIN GROUP (ORDER BY pc."ProdDescription") AS product_description,
            mode() WITHIN GROUP (ORDER BY b."BrandName") AS brand_name,
            mode() WITHIN GROUP (ORDER BY cat."CategoryName") AS category_name,
            sum(x.stock_qty) AS stock_qty,
            sum(x.stock_qty * p.avg_mrp) AS stock_value_mrp,
            sum(x.stock_qty * r.purchase_rate) AS stock_value_purchase,
            sum(x.stock_qty) FILTER (WHERE r.purchase_rate IS NOT NULL) AS stock_qty_with_rate,
            sum(x.sold_30d) AS sold_30d,
            sum(x.sold_90d) AS sold_90d,
            max(x.last_sale_date) AS last_sale_date,
            max(p.last_purchase_raw) AS last_purchase_raw
           FROM base x
             JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = x.product_code_key
             JOIN prod p ON p."ProductCodeKey" = x.product_code_key
             JOIN shinde_shoes."DimLocation" l ON l."LocationKey" = x.location_key
             JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = COALESCE(x.stock_supplier_key, p.supplier_key)
             JOIN shinde_shoes.mv_active_suppliers a ON a.supplier_name::text = su."SupplierName"::text AND a.is_active
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
             LEFT JOIN shinde_shoes."DimCategory" cat ON cat."CategoryKey" = sc."CategoryKey"
             LEFT JOIN shinde_shoes."DimBrand" b ON b."BrandKey" = p.brand_key
             LEFT JOIN rate r ON r."ProductCodeKey" = x.product_code_key
          GROUP BY l."locationName", su."SupplierName", pc."ProductCodeName"
        )
 SELECT g.location_name,
    g.supplier_name,
    g.product_code,
    g.product_description,
    COALESCE(g.brand_name, 'Unknown'::character varying) AS brand_name,
    COALESCE(g.category_name, 'Unknown'::character varying) AS category_name,
    g.stock_qty,
    COALESCE(g.stock_value_mrp, 0::numeric) AS stock_value_mrp,
    COALESCE(g.stock_value_purchase, 0::numeric) AS stock_value_purchase,
    COALESCE(g.stock_qty_with_rate, 0::numeric) AS stock_qty_with_rate,
    g.sold_30d,
    g.sold_90d,
    g.last_sale_date,
    d.days_since_last_sale,
        CASE
            WHEN d.days_since_last_sale >= 90 THEN '3) 90+ days'::text
            WHEN d.days_since_last_sale >= 60 THEN '2) 60-89 days'::text
            WHEN d.days_since_last_sale >= 30 THEN '1) 30-59 days'::text
            ELSE '0) sold in last 30 days'::text
        END AS dead_bucket,
    LEAST(g.last_purchase_raw, c.last_day) AS last_purchase_date
   FROM agg g
     CROSS JOIN cur c
     CROSS JOIN LATERAL ( SELECT c.last_day - COALESCE(g.last_sale_date, c.first_day - 1) AS days_since_last_sale) d
WITH DATA;
CREATE INDEX ix_mv_stock_by_store_supplier_supplier ON shinde_shoes.mv_stock_by_store_supplier USING btree (supplier_name);
CREATE UNIQUE INDEX ux_mv_stock_by_store_supplier ON shinde_shoes.mv_stock_by_store_supplier USING btree (location_name, supplier_name, product_code);

COMMIT;
