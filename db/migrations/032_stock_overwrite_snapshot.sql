-- 032_stock_overwrite_snapshot.sql
-- Stock is no longer a running balance. stock_fact_master becomes the CURRENT STOCK SNAPSHOT:
--   one row per (SKUKey, LocationKey). A stock file overwrites the qty of every product + store that is in
--   the file; products that are not in the file keep their qty. Sales and purchases no longer change it.
-- Steps:
--   1. back up stock_fact_master and stock_count_history (stock_fact_master_backup_031, stock_count_history_backup_031)
--   2. rebuild stock_fact_master from the latest stock file count (the OPENING rows of the latest count date)
--   3. primary key (SKUKey, LocationKey); the last_transaction_id foreign key is dropped (column kept, NULL)
--   4. new sp_process_stock_load: overwrite instead of ledger + rebuild. The stock date is the date in the file
--      name, checked by sp_check_file_date (031), which must have run for the load.
-- stock_transaction is kept as history and is not written any more. v_stock_current is unchanged.
-- Rollback: 032_stock_overwrite_snapshot_rollback.sql (restores the tables from the backups and the old procedure)

-- 1. Backups (kept; never overwritten)
CREATE TABLE shinde_shoes.stock_fact_master_backup_031   AS SELECT * FROM shinde_shoes.stock_fact_master;
CREATE TABLE shinde_shoes.stock_count_history_backup_031 AS SELECT * FROM shinde_shoes.stock_count_history;

-- 2 + 3. Snapshot
ALTER TABLE shinde_shoes.stock_fact_master DROP CONSTRAINT IF EXISTS stock_fact_master_pkey;
ALTER TABLE shinde_shoes.stock_fact_master DROP CONSTRAINT IF EXISTS stock_fact_master_last_transaction_id_fkey;

DELETE FROM shinde_shoes.stock_fact_master;

INSERT INTO shinde_shoes.stock_fact_master
(
    "SKUKey", "LocationKey", "BrandKey", "ProductCodeKey", "ColorKey", "SizeKey", "SupplierKey",
    "CategoryKey", "SubCategoryKey", "DateKey",
    current_qty, as_of_inventory, as_of_purchases, as_of_sales,
    last_date, last_transaction_id, created_by, last_updated_by
)
SELECT t."SKUKey", t."LocationKey",
       dp."BrandKey", dp."ProductCodeKey", dp."ColorKey", dp."SizeKey", dp."SupplierKey",
       sc."CategoryKey", pc."SubCategoryKey",
       COALESCE(dd."DateKey", 0),
       t.quantity, t.quantity, 0, 0,
       t.transaction_date, NULL, 'snapshot_031', 'snapshot_031'
FROM   shinde_shoes.stock_transaction t
JOIN   shinde_shoes."DimProduct" dp               ON dp."SKUKey" = t."SKUKey"
LEFT   JOIN shinde_shoes."DimProductCode" pc      ON pc."ProductCodeKey" = dp."ProductCodeKey"
LEFT   JOIN shinde_shoes."DimSubCategory" sc      ON sc."SubCategoryKey" = pc."SubCategoryKey"
LEFT   JOIN shinde_shoes."DimDate" dd             ON dd."Fulldate" = t.transaction_date
WHERE  t.movement_type = 'OPENING'
  AND  t.transaction_date = (SELECT MAX(t2.transaction_date)
                             FROM   shinde_shoes.stock_transaction t2
                             WHERE  t2."SKUKey" = t."SKUKey" AND t2."LocationKey" = t."LocationKey"
                               AND  t2.movement_type = 'OPENING');

ALTER TABLE shinde_shoes.stock_fact_master ADD PRIMARY KEY ("SKUKey", "LocationKey");

-- 4. Stock file = overwrite
CREATE OR REPLACE PROCEDURE shinde_shoes.sp_process_stock_load(IN p_load_id integer)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id           bigint;   -- shinde_shoes.proc_run_log
    v_total_rows       integer := 0;
    v_stock_date       date;
    v_new_skus_created integer := 0;
    v_unresolvable     integer := 0;
    v_counted          integer := 0;
    v_changed          integer := 0;
    v_added            integer := 0;
BEGIN
    v_run_id := shinde_shoes.fn_proc_run_start('shinde_shoes.sp_process_stock_load', p_load_id, NULL);

    SELECT COUNT(*) INTO v_total_rows
    FROM   shinde_shoes.stg_stock_2
    WHERE  load_id = p_load_id;

    IF v_total_rows = 0 THEN
        RAISE EXCEPTION 'No validated stock records found for load_id % in stg_stock_2', p_load_id;
    END IF;

    -- 1. Stock date = the date in the file name, accepted by sp_check_file_date (031)
    SELECT file_date INTO v_stock_date
    FROM   shinde_shoes.upload_file_date
    WHERE  load_id = p_load_id AND file_type = 'inventory';

    IF v_stock_date IS NULL THEN
        RAISE EXCEPTION 'Stock load % has no accepted file date: sp_check_file_date must run before sp_process_stock_load.', p_load_id;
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
       OR NOT EXISTS (SELECT 1 FROM shinde_shoes."DimProduct" dp WHERE dp."SKU" = a."SKU");

    -- 3. Counted qty per SKU + store (a SKU listed twice is added up)
    DROP TABLE IF EXISTS _stock_count;
    CREATE TEMP TABLE _stock_count ON COMMIT DROP AS
    SELECT
        dp."SKUKey",
        a."LocationKey",
        SUM(a."Qty")      AS counted_qty,
        MAX(a.created_by) AS created_by
    FROM _stock_attrs a
    JOIN shinde_shoes."DimProduct" dp ON dp."SKU" = a."SKU"
    WHERE a."LocationKey" IS NOT NULL
    GROUP BY dp."SKUKey", a."LocationKey";

    SELECT COUNT(*) INTO v_counted FROM _stock_count;

    IF v_counted = 0 THEN
        RAISE EXCEPTION 'Stock file for load_id % has no rows with a known store and SKU.', p_load_id;
    END IF;

    -- 4. History: the qty before this file vs the qty in the file (audit only)
    INSERT INTO shinde_shoes.stock_count_history
    (
        "SKUKey", "SKU", "ProductCode", "LocationKey", stock_date,
        counted_qty, system_qty_before, qty_difference, load_id, created_by
    )
    SELECT
        c."SKUKey", dp."SKU", pc."ProductCodeName", c."LocationKey", v_stock_date,
        c.counted_qty,
        COALESCE(f.current_qty, 0),
        c.counted_qty - COALESCE(f.current_qty, 0),
        p_load_id, c.created_by
    FROM _stock_count c
    JOIN shinde_shoes."DimProduct" dp          ON dp."SKUKey" = c."SKUKey"
    LEFT JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = dp."ProductCodeKey"
    LEFT JOIN shinde_shoes.stock_fact_master f ON f."SKUKey" = c."SKUKey" AND f."LocationKey" = c."LocationKey"
    ON CONFLICT ("SKUKey", "LocationKey", stock_date) DO UPDATE SET
        "SKU"             = EXCLUDED."SKU",
        "ProductCode"     = EXCLUDED."ProductCode",
        counted_qty       = EXCLUDED.counted_qty,
        system_qty_before = EXCLUDED.system_qty_before,
        qty_difference    = EXCLUDED.qty_difference,
        load_id           = EXCLUDED.load_id,
        created_by        = EXCLUDED.created_by,
        updated_at        = CURRENT_TIMESTAMP;

    SELECT COUNT(*) FILTER (WHERE f."SKUKey" IS NULL),
           COUNT(*) FILTER (WHERE f."SKUKey" IS NOT NULL AND f.current_qty IS DISTINCT FROM c.counted_qty)
    INTO   v_added, v_changed
    FROM   _stock_count c
    LEFT   JOIN shinde_shoes.stock_fact_master f ON f."SKUKey" = c."SKUKey" AND f."LocationKey" = c."LocationKey";

    -- 5. Overwrite: products in the file get the new qty, every other product stays as it is
    INSERT INTO shinde_shoes.stock_fact_master
    (
        "SKUKey", "LocationKey", "BrandKey", "ProductCodeKey", "ColorKey", "SizeKey", "SupplierKey",
        "CategoryKey", "SubCategoryKey", "DateKey",
        current_qty, as_of_inventory, as_of_purchases, as_of_sales,
        last_date, last_transaction_id, created_by, last_updated_by
    )
    SELECT
        c."SKUKey", c."LocationKey",
        dp."BrandKey", dp."ProductCodeKey", dp."ColorKey", dp."SizeKey", dp."SupplierKey",
        sc."CategoryKey", pc."SubCategoryKey",
        shinde_shoes."Fn_Load_DimDate"(v_stock_date),
        c.counted_qty, c.counted_qty, 0, 0,
        v_stock_date, NULL,
        'load_' || p_load_id, 'load_' || p_load_id
    FROM _stock_count c
    JOIN shinde_shoes."DimProduct" dp          ON dp."SKUKey" = c."SKUKey"
    LEFT JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = dp."ProductCodeKey"
    LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
    ON CONFLICT ("SKUKey", "LocationKey") DO UPDATE SET
        current_qty     = EXCLUDED.current_qty,
        as_of_inventory = EXCLUDED.current_qty,
        as_of_purchases = 0,
        as_of_sales     = 0,
        "BrandKey"       = EXCLUDED."BrandKey",
        "ProductCodeKey" = EXCLUDED."ProductCodeKey",
        "ColorKey"       = EXCLUDED."ColorKey",
        "SizeKey"        = EXCLUDED."SizeKey",
        "SupplierKey"    = EXCLUDED."SupplierKey",
        "CategoryKey"    = EXCLUDED."CategoryKey",
        "SubCategoryKey" = EXCLUDED."SubCategoryKey",
        "DateKey"        = EXCLUDED."DateKey",
        last_date        = EXCLUDED.last_date,
        last_updated_by  = EXCLUDED.last_updated_by;

    RAISE NOTICE
        'Stock file posted. Load ID: %, stock date: %, file rows: %, SKU+store overwritten: % (% with a different qty, % new), other products left as they were, new SKUs created: %, rows skipped (unknown store or SKU): %',
        p_load_id, v_stock_date, v_total_rows, v_counted, v_changed, v_added, v_new_skus_created, v_unresolvable;
    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('stock_date', v_stock_date, 'file_rows', v_total_rows, 'overwritten', v_counted, 'qty_changed', v_changed, 'added', v_added, 'new_skus', v_new_skus_created, 'skipped', v_unresolvable));
END;
$procedure$;
