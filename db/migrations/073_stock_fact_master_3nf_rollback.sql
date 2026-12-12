-- Rollback of 073: restore the two columns (re-derived from the dimension tables), indexes, FKs and the old procedure.
BEGIN;
ALTER TABLE shinde_shoes.stock_fact_master ADD COLUMN "CategoryKey" integer, ADD COLUMN "SubCategoryKey" integer;
UPDATE shinde_shoes.stock_fact_master f SET "SubCategoryKey" = p."SubCategoryKey", "CategoryKey" = s."CategoryKey"
FROM shinde_shoes."DimProductCode" p JOIN shinde_shoes."DimSubCategory" s ON s."SubCategoryKey" = p."SubCategoryKey"
WHERE p."ProductCodeKey" = f."ProductCodeKey";
ALTER TABLE shinde_shoes.stock_fact_master
  ADD CONSTRAINT "stock_fact_master_CategoryKey_fkey" FOREIGN KEY ("CategoryKey") REFERENCES shinde_shoes."DimCategory"("CategoryKey"),
  ADD CONSTRAINT "stock_fact_master_SubCategoryKey_fkey" FOREIGN KEY ("SubCategoryKey") REFERENCES shinde_shoes."DimSubCategory"("SubCategoryKey");
CREATE INDEX ix_stock_fact_master_category ON shinde_shoes.stock_fact_master ("CategoryKey");
CREATE INDEX ix_stock_fact_master_subcategory ON shinde_shoes.stock_fact_master ("SubCategoryKey");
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
COMMIT;
