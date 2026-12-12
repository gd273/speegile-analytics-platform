-- 076: stock_fact_by_sku (the raw stock file, one row per file row, with latest_flag) and mv_stock_detail_enriched.
-- sp_process_stock_load fills the table after the by_size step; sp_reset_fact_and_transaction_tables clears it;
-- refresh_all_mvs refreshes the new view (scope 'all' and 'stock'). stock_fact_master / stock_fact_by_size are unchanged.
-- Backfill: only the loads still in stg_stock_2. Previous procedure texts: db/backups/before_076/.
-- Rollback: 076_stock_fact_by_sku_rollback.sql
BEGIN;
DO $$
BEGIN
    IF to_regclass('shinde_shoes.stock_fact_by_sku') IS NOT NULL OR to_regclass('shinde_shoes.mv_stock_detail_enriched') IS NOT NULL THEN
        RAISE EXCEPTION '076: stock_fact_by_sku or mv_stock_detail_enriched already exists -- stopping.';
    END IF;
END $$;

CREATE TABLE shinde_shoes.stock_fact_by_sku
(
    LIKE shinde_shoes.stg_stock_2,
    "SKUKey"         integer     REFERENCES shinde_shoes."DimProduct"     ("SKUKey"),
    "ProductCodeKey" integer     NOT NULL REFERENCES shinde_shoes."DimProductCode" ("ProductCodeKey"),
    "ColourKey"      integer     NOT NULL REFERENCES shinde_shoes."DimColour"      ("ColourKey"),
    "LocationKey"    integer     NOT NULL REFERENCES shinde_shoes."DimLocation"    ("LocationKey"),
    "BrandKey"       integer     REFERENCES shinde_shoes."DimBrand"       ("BrandKey"),
    "SupplierKey"    integer     REFERENCES shinde_shoes."DimSupplier"    ("SupplierKey"),
    "DateKey"        integer     NOT NULL REFERENCES shinde_shoes."DimDate"        ("DateKey"),
    stock_as_of      date        NOT NULL,
    latest_flag      boolean     NOT NULL DEFAULT true,
    CONSTRAINT stock_fact_by_sku_pkey PRIMARY KEY (load_id, row_no)
);
-- LIKE copies row_no, load_id, the 42 raw file columns, created_at and created_by (same names and types).
ALTER TABLE shinde_shoes.stock_fact_by_sku ALTER COLUMN created_at SET DEFAULT CURRENT_TIMESTAMP;
CREATE INDEX ix_stock_fact_by_sku_latest ON shinde_shoes.stock_fact_by_sku ("SKU", "LocationKey") WHERE latest_flag;
CREATE INDEX ix_stock_fact_by_sku_stock_as_of ON shinde_shoes.stock_fact_by_sku (stock_as_of);
CREATE INDEX ix_stock_fact_by_sku_keys ON shinde_shoes.stock_fact_by_sku ("ProductCodeKey", "ColourKey", "LocationKey");
CREATE INDEX ix_stock_fact_by_sku_skukey ON shinde_shoes.stock_fact_by_sku ("SKUKey");
COMMENT ON TABLE shinde_shoes.stock_fact_by_sku IS
 'The raw stock file as loaded: one row per file row (all 42 file columns, same names) plus the dimension keys. latest_flag = true only for the newest stock file. Filled by sp_process_stock_load.';

-- One-time copy of the stock files still in stg_stock_2 (keys found by name, as in migration 071).
INSERT INTO shinde_shoes.stock_fact_by_sku
    (row_no, load_id, created_by, "SKU", "Source", "AlternateCode", "Expiry", "SalesManPoints", "CostChar", "ProductGroup", "CollectionName", "FitName", "WashName", "MRP", "SellPrice", "PurchaseNo", "BillNo", "BillDate", "PeriodDays", "StockDays", "ExpiryDays", "Qty", "Product", "ProductDesc", "Composite", "ColorCode", "ColorDesc", "SizeCode", "SizeDesc", "Size", "OptionalCategory", "Category", "CategoryDesc", "Subcategory", "SubcategoryDesc", "Supplier", "Brand", "Unit", "Cost", "CostAmount", "BaseCost", "BaseCostAmount", "StockType", "HSN", "BranchName",
     "SKUKey", "ProductCodeKey", "ColourKey", "LocationKey", "BrandKey", "SupplierKey", "DateKey", stock_as_of, latest_flag)
SELECT i.row_no, i.load_id, 'load_' || i.load_id, i."SKU", i."Source", i."AlternateCode", i."Expiry", i."SalesManPoints", i."CostChar", i."ProductGroup", i."CollectionName", i."FitName", i."WashName", i."MRP", i."SellPrice", i."PurchaseNo", i."BillNo", i."BillDate", i."PeriodDays", i."StockDays", i."ExpiryDays", i."Qty", i."Product", i."ProductDesc", i."Composite", i."ColorCode", i."ColorDesc", i."SizeCode", i."SizeDesc", i."Size", i."OptionalCategory", i."Category", i."CategoryDesc", i."Subcategory", i."SubcategoryDesc", i."Supplier", i."Brand", i."Unit", i."Cost", i."CostAmount", i."BaseCost", i."BaseCostAmount", i."StockType", i."HSN", i."BranchName",
       dp."SKUKey", pc."ProductCodeKey", COALESCE(col."ColourKey", 0), loc."LocationKey", br."BrandKey", sup."SupplierKey",
       ld."DateKey", ld.stock_as_of, (ld.load_id = (SELECT MAX(load_id) FROM shinde_shoes.stock_fact_by_size))
FROM   shinde_shoes.stg_stock_2 i
JOIN  (SELECT DISTINCT load_id, "DateKey", stock_as_of FROM shinde_shoes.stock_fact_by_size) ld ON ld.load_id = i.load_id
JOIN   shinde_shoes."DimProductCode" pc ON pc."ProductCodeName" = TRIM(i."Product")
JOIN   shinde_shoes."DimLocation"   loc ON loc."locationName"   = TRIM(i."BranchName")
LEFT JOIN shinde_shoes."DimColour"   col ON col."ColourName"    = i."ColorDesc"
LEFT JOIN shinde_shoes."DimBrand"    br  ON br."BrandName"      = TRIM(i."Brand")
LEFT JOIN shinde_shoes."DimSupplier" sup ON sup."SupplierName"  = TRIM(i."Supplier")
LEFT JOIN shinde_shoes."DimProduct"  dp  ON dp."SKU"            = TRIM(i."SKU");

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
    v_sku_rows         integer := 0;
    v_sku_qty          numeric;
    v_master_qty       numeric;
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


    -- 7. The raw stock file as it came, one row per file row (stock_fact_by_sku). Same latest rule as step 5:
    --    every earlier row becomes not-latest, this file's rows are latest. Rows with an unknown store or
    --    product code are skipped, as in stock_fact_master.
    UPDATE shinde_shoes.stock_fact_by_sku
    SET    latest_flag = false
    WHERE  latest_flag;

    INSERT INTO shinde_shoes.stock_fact_by_sku
        (row_no, load_id, created_by,
         "SKU", "Source", "AlternateCode", "Expiry", "SalesManPoints", "CostChar", "ProductGroup", "CollectionName", "FitName", "WashName", "MRP", "SellPrice", "PurchaseNo", "BillNo", "BillDate", "PeriodDays", "StockDays", "ExpiryDays", "Qty", "Product", "ProductDesc", "Composite", "ColorCode", "ColorDesc", "SizeCode", "SizeDesc", "Size", "OptionalCategory", "Category", "CategoryDesc", "Subcategory", "SubcategoryDesc", "Supplier", "Brand", "Unit", "Cost", "CostAmount", "BaseCost", "BaseCostAmount", "StockType", "HSN", "BranchName",
         "SKUKey", "ProductCodeKey", "ColourKey", "LocationKey", "BrandKey", "SupplierKey", "DateKey",
         stock_as_of, latest_flag)
    SELECT i.row_no, i.load_id, 'load_' || p_load_id,
           i."SKU", i."Source", i."AlternateCode", i."Expiry", i."SalesManPoints", i."CostChar", i."ProductGroup", i."CollectionName", i."FitName", i."WashName", i."MRP", i."SellPrice", i."PurchaseNo", i."BillNo", i."BillDate", i."PeriodDays", i."StockDays", i."ExpiryDays", i."Qty", i."Product", i."ProductDesc", i."Composite", i."ColorCode", i."ColorDesc", i."SizeCode", i."SizeDesc", i."Size", i."OptionalCategory", i."Category", i."CategoryDesc", i."Subcategory", i."SubcategoryDesc", i."Supplier", i."Brand", i."Unit", i."Cost", i."CostAmount", i."BaseCost", i."BaseCostAmount", i."StockType", i."HSN", i."BranchName",
           dp."SKUKey", a."ProductCodeKey", COALESCE(a."ColorKey", 0), a."LocationKey", a."BrandKey", a."SupplierKey", v_date_key,
           p_stock_as_of, true
    FROM   _stock_attrs a
    JOIN   shinde_shoes.stg_stock_2 i ON i.load_id = p_load_id AND i.row_no = a.row_no
    LEFT JOIN shinde_shoes."DimProduct" dp ON dp."SKU" = a."SKU"
    WHERE  a."LocationKey" IS NOT NULL
      AND  a."ProductCodeKey" IS NOT NULL;

    GET DIAGNOSTICS v_sku_rows = ROW_COUNT;

    SELECT COALESCE(SUM("Qty"), 0) INTO v_sku_qty
    FROM   shinde_shoes.stock_fact_by_sku WHERE load_id = p_load_id AND stock_as_of = p_stock_as_of;
    SELECT COALESCE(SUM(current_qty), 0) INTO v_master_qty
    FROM   shinde_shoes.stock_fact_master WHERE created_by = 'load_' || p_load_id AND stock_as_of = p_stock_as_of;

    IF v_sku_qty <> v_master_qty THEN
        RAISE EXCEPTION 'Stock load %: the SKU rows add up to % but stock_fact_master has %', p_load_id, v_sku_qty, v_master_qty;
    END IF;

    RAISE NOTICE
        'Stock file posted. Load ID: %, stock as of: %, file rows: %, product code + store rows: %, colour/size rows: %, earlier rows set to not-latest: %, new SKUs created: %, rows skipped (unknown store or product code): %',
        p_load_id, p_stock_as_of, v_total_rows, v_counted, v_size_rows, v_flipped, v_new_skus_created, v_unresolvable;
    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('stock_as_of', p_stock_as_of, 'file_rows', v_total_rows, 'rows_loaded', v_counted, 'size_rows', v_size_rows, 'sku_rows', v_sku_rows, 'earlier_rows_not_latest', v_flipped, 'new_skus', v_new_skus_created, 'skipped', v_unresolvable));
END;
$procedure$
;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_reset_fact_and_transaction_tables(IN p_confirm text)
 LANGUAGE plpgsql
AS $procedure$
BEGIN
    IF p_confirm IS DISTINCT FROM 'RESET' THEN
        RAISE EXCEPTION
            'Refusing to run: this TRUNCATEs stock_fact_master, stock_fact_by_size, stock_fact_by_sku and purchase_bill_register -- every stock position and purchase bill record will be lost. To proceed, call with the exact confirmation text: CALL shinde_shoes.sp_reset_fact_and_transaction_tables(''RESET'');';
    END IF;
    TRUNCATE TABLE
        shinde_shoes.stock_fact_master,
        shinde_shoes.stock_fact_by_size,
        shinde_shoes.stock_fact_by_sku,
        shinde_shoes.purchase_bill_register
    RESTART IDENTITY;
    RAISE NOTICE 'stock_fact_master, stock_fact_by_size, stock_fact_by_sku and purchase_bill_register are now empty. Dim tables and staging tables were left untouched.';
END;
$procedure$
;


CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_detail_enriched AS
SELECT
    f.load_id,
    f.row_no,
    f.stock_as_of,
    f.latest_flag,
    -- the raw stock file columns, as in the file
    f."SKU",
    f."Source",
    f."AlternateCode",
    f."Expiry",
    f."SalesManPoints",
    f."CostChar",
    f."ProductGroup",
    f."CollectionName",
    f."FitName",
    f."WashName",
    f."MRP",
    f."SellPrice",
    f."PurchaseNo",
    f."BillNo",
    f."BillDate",
    f."PeriodDays",
    f."StockDays",
    f."ExpiryDays",
    f."Qty",
    f."Product",
    f."ProductDesc",
    f."Composite",
    f."ColorCode",
    f."ColorDesc",
    f."SizeCode",
    f."SizeDesc",
    f."Size",
    f."OptionalCategory",
    f."Category",
    f."CategoryDesc",
    f."Subcategory",
    f."SubcategoryDesc",
    f."Supplier",
    f."Brand",
    f."Unit",
    f."Cost",
    f."CostAmount",
    f."BaseCost",
    f."BaseCostAmount",
    f."StockType",
    f."HSN",
    f."BranchName",
    -- keys
    f."SKUKey", f."ProductCodeKey", f."ColourKey", f."LocationKey", f."BrandKey", f."SupplierKey", f."DateKey",
    dpc."SubCategoryKey", dsc."CategoryKey",
    sz."SizeKey",
    -- values from the dimension tables
    dd."Fulldate", dd."CalendarYear", dd."CalendarQuarter", dd."CalendarQuarterName", dd."CalendarMonth", dd."CalendarMonthName",
    dd."CalendarDay", dd."CalendarDayName", dd."isWeekend", dd."WeekNumber",
    dd."DayOffset", dd."MonthOffset", dd."QuarterOffset", dd."YearOffset",
    dl."locationName",
    dpc."ProductCodeName", dpc."ProdDescription",
    dsc."SubCategoryName", dsc."SubCategoryCode",
    dc."CategoryName", dc."CategoryCode",
    db."BrandName", dsup."SupplierName",
    dcol."ColourName", dcol."ColourCode",
    sz."SizeName", sz."SizeRange",
    dp."ProductDesc" AS "dp_ProductDesc", dp."CategoryDesc" AS "dp_CategoryDesc",
    dp."MRP" AS "dp_MRP", dp."SaleRate" AS "dp_SaleRate", dp."PurchaseDate",
    b.bucket_name AS stock_age_bucket, b.bucket_code AS stock_age_bucket_code,
    -- the stock of the whole product code at this store (from stock_fact_master); it repeats on every SKU row of that
    -- product code, so never add it up across SKU rows. Use "Qty" for totals.
    m.current_qty AS master_qty
FROM shinde_shoes.stock_fact_by_sku f
LEFT JOIN shinde_shoes.stock_fact_master m
       ON m."ProductCodeKey" = f."ProductCodeKey" AND m."LocationKey" = f."LocationKey" AND m.stock_as_of = f.stock_as_of
LEFT JOIN shinde_shoes."DimDate"        dd   ON dd."DateKey"           = f."DateKey"
LEFT JOIN shinde_shoes."DimLocation"    dl   ON dl."LocationKey"       = f."LocationKey"
LEFT JOIN shinde_shoes."DimProductCode" dpc  ON dpc."ProductCodeKey"   = f."ProductCodeKey"
LEFT JOIN shinde_shoes."DimSubCategory" dsc  ON dsc."SubCategoryKey"   = dpc."SubCategoryKey"
LEFT JOIN shinde_shoes."DimCategory"    dc   ON dc."CategoryKey"       = dsc."CategoryKey"
LEFT JOIN shinde_shoes."DimBrand"       db   ON db."BrandKey"          = f."BrandKey"
LEFT JOIN shinde_shoes."DimSupplier"    dsup ON dsup."SupplierKey"     = f."SupplierKey"
LEFT JOIN shinde_shoes."DimColour"      dcol ON dcol."ColourKey"       = f."ColourKey"
LEFT JOIN shinde_shoes."DimProduct"     dp   ON dp."SKUKey"            = f."SKUKey"
LEFT JOIN shinde_shoes."DimSize"        sz   ON sz."SizeKey" = COALESCE(
            dp."SizeKey",
            (SELECT z."SizeKey" FROM shinde_shoes."DimSize" z
             WHERE z."SizeName" = TRIM(f."Size") AND z."SizeRange" = TRIM(f."SizeDesc") LIMIT 1))
LEFT JOIN shinde_shoes.dim_stock_age_bucket b
       ON f."StockDays" >= b.min_days AND (f."StockDays" <= b.max_days OR b.max_days IS NULL)
WITH DATA;

CREATE UNIQUE INDEX ux_mv_stock_detail_enriched ON shinde_shoes.mv_stock_detail_enriched (load_id, row_no);
CREATE INDEX ix_mvstde_latest    ON shinde_shoes.mv_stock_detail_enriched ("LocationKey", "ProductCodeKey") WHERE latest_flag;
CREATE INDEX ix_mvstde_asof      ON shinde_shoes.mv_stock_detail_enriched (stock_as_of, "LocationKey");
CREATE INDEX ix_mvstde_stockkeys ON shinde_shoes.mv_stock_detail_enriched ("ProductCodeKey", "ColourKey", "SizeKey", "LocationKey");
COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_stock_detail_enriched IS
 'Stock enriched: every raw stock file row (stock_fact_by_sku) with all dimension keys and values. WHERE latest_flag gives the current stock.';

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
            'mv_stock_detail_enriched',        -- raw stock file rows + every key and value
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
            'mv_stock_detail_enriched',        -- reads stock_fact_by_sku + stock_fact_master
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

COMMIT;
