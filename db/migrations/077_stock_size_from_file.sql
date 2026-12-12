-- 077: the stock MV showed the product's sample size (DimProduct.SizeKey points to one DimSize row per range group).
-- Now the size comes from the stock file row itself:
--   1. adds every (Size, SizeDesc) pair of the stock file to DimSize when it is missing (SizeName = size, SizeRange = range);
--   2. stock_fact_by_sku gets "SizeKey" (filled now, and by sp_process_stock_load from Fn_Validate_Size);
--   3. mv_stock_detail_enriched takes SizeKey/SizeName/SizeRange from that key (fallback: the product's key).
-- DimProduct and the sales views are NOT changed. Rollback: 077_stock_size_from_file_rollback.sql
BEGIN;

INSERT INTO shinde_shoes."DimSize" ("SizeName", "SizeRange")
SELECT DISTINCT TRIM("Size"), TRIM("SizeDesc")
FROM   shinde_shoes.stock_fact_by_sku
WHERE  "Size" IS NOT NULL AND TRIM("Size") <> '' AND "Size" <> '0'
  AND  "SizeDesc" IS NOT NULL AND TRIM("SizeDesc") <> '' AND "SizeDesc" <> '0'
ON CONFLICT ("SizeName", "SizeRange") DO NOTHING;

ALTER TABLE shinde_shoes.stock_fact_by_sku ADD COLUMN "SizeKey" integer REFERENCES shinde_shoes."DimSize" ("SizeKey");

UPDATE shinde_shoes.stock_fact_by_sku f
SET    "SizeKey" = z."SizeKey"
FROM   shinde_shoes."DimSize" z
WHERE  z."SizeName" = TRIM(f."Size") AND z."SizeRange" = TRIM(f."SizeDesc");

CREATE INDEX ix_stock_fact_by_sku_sizekey ON shinde_shoes.stock_fact_by_sku ("SizeKey");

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
         "SKUKey", "ProductCodeKey", "ColourKey", "LocationKey", "BrandKey", "SupplierKey", "DateKey", "SizeKey",
         stock_as_of, latest_flag)
    SELECT i.row_no, i.load_id, 'load_' || p_load_id,
           i."SKU", i."Source", i."AlternateCode", i."Expiry", i."SalesManPoints", i."CostChar", i."ProductGroup", i."CollectionName", i."FitName", i."WashName", i."MRP", i."SellPrice", i."PurchaseNo", i."BillNo", i."BillDate", i."PeriodDays", i."StockDays", i."ExpiryDays", i."Qty", i."Product", i."ProductDesc", i."Composite", i."ColorCode", i."ColorDesc", i."SizeCode", i."SizeDesc", i."Size", i."OptionalCategory", i."Category", i."CategoryDesc", i."Subcategory", i."SubcategoryDesc", i."Supplier", i."Brand", i."Unit", i."Cost", i."CostAmount", i."BaseCost", i."BaseCostAmount", i."StockType", i."HSN", i."BranchName",
           dp."SKUKey", a."ProductCodeKey", COALESCE(a."ColorKey", 0), a."LocationKey", a."BrandKey", a."SupplierKey", v_date_key, a."SizeKey",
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

DROP MATERIALIZED VIEW shinde_shoes.mv_stock_detail_enriched;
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
-- the size of the file row itself (f."SizeKey" = exact Size + SizeDesc); the product's key is only a fallback
LEFT JOIN shinde_shoes."DimSize"        sz   ON sz."SizeKey" = COALESCE(f."SizeKey", dp."SizeKey")
LEFT JOIN shinde_shoes.dim_stock_age_bucket b
       ON f."StockDays" >= b.min_days AND (f."StockDays" <= b.max_days OR b.max_days IS NULL)
WITH DATA;

CREATE UNIQUE INDEX ux_mv_stock_detail_enriched ON shinde_shoes.mv_stock_detail_enriched (load_id, row_no);
CREATE INDEX ix_mvstde_latest    ON shinde_shoes.mv_stock_detail_enriched ("LocationKey", "ProductCodeKey") WHERE latest_flag;
CREATE INDEX ix_mvstde_asof      ON shinde_shoes.mv_stock_detail_enriched (stock_as_of, "LocationKey");
CREATE INDEX ix_mvstde_stockkeys ON shinde_shoes.mv_stock_detail_enriched ("ProductCodeKey", "ColourKey", "SizeKey", "LocationKey");
COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_stock_detail_enriched IS
 'Stock enriched: every raw stock file row (stock_fact_by_sku) with all dimension keys and values. WHERE latest_flag gives the current stock.';

COMMIT;
