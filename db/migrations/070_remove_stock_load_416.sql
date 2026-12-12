-- 070_remove_stock_load_416.sql
-- Removes stock load 416 (shindeshoes_inventory_16-11-26_corrected.xlsx, 40,574 rows, stock date 16-11-2026).
-- That file was the wrong file, so the right one can be uploaded for the same date again.
--
-- Puts the database back to how it was after stock load 379 (stock date 28-10-2026):
--   * stock_fact_master : the 6,629 rows of load 416 are deleted; the 6,546 rows of load 379 become the
--                         latest stock again (latest_flag = true, last_updated_by / last_updated_at as before).
--   * staging           : stg_stock_1, stg_stock_2 and backup_stg_stock_2 rows of load 416 are deleted.
--   * master data created ONLY by load 416 is deleted:
--         5,606 DimProduct SKUs, 203 DimProductCode, 1 DimSubCategory (LD KOLHAPURI),
--         1 DimBrand (PETER ENGLAND), 3 DimSupplier (PETER ENGLAND, H M MARKETING, JEETS ENTERPRISES).
--     Master rows the file only mentioned (they already existed) are NOT touched.
--   * public.load_master : load 416 is kept in the history, marked Fail ("removed").
--   * proc_run_log / log_refresh : kept as history.
--
-- Everything removed is saved first in shinde_shoes.backup_*_070 tables.
-- Refresh the dashboards afterwards:  CALL shinde_shoes.refresh_all_mvs('stock');
-- Rollback: 070_remove_stock_load_416_rollback.sql (only before another stock file is uploaded).
-- Run on localhost:5433 only.

BEGIN;

-- Stop unless the data is exactly as expected.
DO $$
DECLARE
    v_status text;
BEGIN
    SELECT status INTO v_status FROM public.load_master WHERE id = 416;
    IF v_status IS DISTINCT FROM 'Pass' THEN
        RAISE EXCEPTION '070: load 416 is not a Pass load (status = %) -- stopping.', v_status;
    END IF;

    IF EXISTS (SELECT 1 FROM shinde_shoes.stock_fact_master WHERE created_by NOT IN ('load_379', 'load_416')) THEN
        RAISE EXCEPTION '070: stock_fact_master has rows from another load -- stopping.';
    END IF;

    IF (SELECT MAX(stock_as_of) FROM shinde_shoes.stock_fact_master) IS DISTINCT FROM DATE '2026-11-16'
       OR (SELECT COUNT(*) FROM shinde_shoes.stock_fact_master WHERE created_by = 'load_416' AND latest_flag) <> 6629
       OR (SELECT COUNT(*) FROM shinde_shoes.stock_fact_master
           WHERE created_by = 'load_379' AND NOT latest_flag AND last_updated_by = 'load_416') <> 6546 THEN
        RAISE EXCEPTION '070: stock_fact_master is not in the state load 416 left it -- stopping.';
    END IF;

    IF (SELECT COUNT(*) FROM shinde_shoes."DimProduct"
        WHERE "SKUKey" > 288993
          AND "SKU" IN (SELECT DISTINCT TRIM("SKU") FROM shinde_shoes.stg_stock_2 WHERE load_id = 416)) <> 5606 THEN
        RAISE EXCEPTION '070: expected 5606 new DimProduct SKUs from load 416 -- stopping.';
    END IF;

    IF (SELECT COUNT(*) FROM shinde_shoes."DimProductCode"
        WHERE "ProductCodeKey" > 447483
          AND UPPER(TRIM("ProductCodeName")) IN
              (SELECT DISTINCT UPPER(TRIM("Product")) FROM shinde_shoes.stg_stock_2 WHERE load_id = 416)) <> 203 THEN
        RAISE EXCEPTION '070: expected 203 new DimProductCode rows from load 416 -- stopping.';
    END IF;

    IF (SELECT COUNT(*) FROM shinde_shoes."DimBrand"       WHERE "BrandKey" = 499760 AND "BrandName" = 'PETER ENGLAND') <> 1
       OR (SELECT COUNT(*) FROM shinde_shoes."DimSupplier" WHERE ("SupplierKey", "SupplierName") IN
              ((500645, 'PETER ENGLAND'), (506962, 'H M MARKETING'), (519294, 'JEETS ENTERPRISES'))) <> 3
       OR (SELECT COUNT(*) FROM shinde_shoes."DimSubCategory" WHERE "SubCategoryKey" = 518635 AND "SubCategoryName" = 'LD KOLHAPURI') <> 1 THEN
        RAISE EXCEPTION '070: the brand / supplier / sub-category created by load 416 were not found as expected -- stopping.';
    END IF;
END $$;

-- Save everything that will be removed or changed
CREATE TABLE shinde_shoes.backup_stock_fact_master_070 AS SELECT * FROM shinde_shoes.stock_fact_master;
CREATE TABLE shinde_shoes."backup_DimProduct_070" AS
    SELECT * FROM shinde_shoes."DimProduct"
    WHERE "SKUKey" > 288993
      AND "SKU" IN (SELECT DISTINCT TRIM("SKU") FROM shinde_shoes.stg_stock_2 WHERE load_id = 416);
CREATE TABLE shinde_shoes."backup_DimProductCode_070" AS
    SELECT * FROM shinde_shoes."DimProductCode"
    WHERE "ProductCodeKey" > 447483
      AND UPPER(TRIM("ProductCodeName")) IN
          (SELECT DISTINCT UPPER(TRIM("Product")) FROM shinde_shoes.stg_stock_2 WHERE load_id = 416);
CREATE TABLE shinde_shoes."backup_DimSubCategory_070" AS SELECT * FROM shinde_shoes."DimSubCategory" WHERE "SubCategoryKey" = 518635;
CREATE TABLE shinde_shoes."backup_DimBrand_070"       AS SELECT * FROM shinde_shoes."DimBrand"       WHERE "BrandKey" = 499760;
CREATE TABLE shinde_shoes."backup_DimSupplier_070"    AS SELECT * FROM shinde_shoes."DimSupplier"    WHERE "SupplierKey" IN (500645, 506962, 519294);
CREATE TABLE shinde_shoes.backup_stg_stock_1_070        AS SELECT * FROM shinde_shoes.stg_stock_1        WHERE load_id = 416;
CREATE TABLE shinde_shoes.backup_stg_stock_2_070        AS SELECT * FROM shinde_shoes.stg_stock_2        WHERE load_id = 416;
CREATE TABLE shinde_shoes.backup_backup_stg_stock_2_070 AS SELECT * FROM shinde_shoes.backup_stg_stock_2 WHERE load_id = 416;
CREATE TABLE shinde_shoes.backup_load_master_070        AS SELECT * FROM public.load_master              WHERE id = 416;

-- 1. Delete load 416's stock rows first (only one latest row is allowed per product code + store:
--    ux_stock_fact_master_latest), then make the 28-10-2026 stock the latest stock again.
--    The trigger would stamp last_updated_at = now, so it is switched off for this one update to give
--    the rows back their original timestamp.
DELETE FROM shinde_shoes.stock_fact_master WHERE created_by = 'load_416';

ALTER TABLE shinde_shoes.stock_fact_master DISABLE TRIGGER trg_stock_fact_master_updated_at;
UPDATE shinde_shoes.stock_fact_master
SET    latest_flag     = true,
       last_updated_by = 'load_379',
       last_updated_at = created_at
WHERE  created_by = 'load_379';
ALTER TABLE shinde_shoes.stock_fact_master ENABLE TRIGGER trg_stock_fact_master_updated_at;

-- 2. Delete the master data and staging rows of load 416, rows pointing at other rows first
DELETE FROM shinde_shoes."DimProduct" d
USING  shinde_shoes."backup_DimProduct_070" b
WHERE  d."SKUKey" = b."SKUKey";

DELETE FROM shinde_shoes."DimProductCode" d
USING  shinde_shoes."backup_DimProductCode_070" b
WHERE  d."ProductCodeKey" = b."ProductCodeKey";

DELETE FROM shinde_shoes."DimSubCategory" WHERE "SubCategoryKey" = 518635;
DELETE FROM shinde_shoes."DimBrand"       WHERE "BrandKey" = 499760;
DELETE FROM shinde_shoes."DimSupplier"    WHERE "SupplierKey" IN (500645, 506962, 519294);

DELETE FROM shinde_shoes.stg_stock_1        WHERE load_id = 416;
DELETE FROM shinde_shoes.stg_stock_2        WHERE load_id = 416;
DELETE FROM shinde_shoes.backup_stg_stock_2 WHERE load_id = 416;
DELETE FROM shinde_shoes.validation_error   WHERE load_id = 416;

-- 3. Keep the load in the history, marked as removed
UPDATE public.load_master
SET    status      = 'Fail',
       stage_times = stage_times || jsonb_build_object('Fail', clock_timestamp()::timestamp)
WHERE  id = 416;
INSERT INTO public.load_errors (load_id, error_message)
VALUES (416, 'Removed on 2026-11-21: this was the wrong stock file. The stock is back to the 28-10-2026 file (load 379). Upload the correct file again.');

-- Check the result before committing
DO $$
BEGIN
    IF (SELECT COUNT(*) FROM shinde_shoes.stock_fact_master) <> 6546
       OR (SELECT COUNT(*) FROM shinde_shoes.stock_fact_master WHERE latest_flag AND stock_as_of = DATE '2026-10-28') <> 6546
       OR (SELECT SUM(current_qty) FROM shinde_shoes.stock_fact_master WHERE latest_flag) <> 40875
       OR (SELECT COUNT(*) FROM shinde_shoes.stg_stock_1 WHERE load_id = 416) <> 0
       OR (SELECT COUNT(*) FROM shinde_shoes."DimProduct") <> 163304
       OR (SELECT COUNT(*) FROM shinde_shoes."DimProductCode") <> 8795 THEN
        RAISE EXCEPTION '070: the result is not what was expected -- rolling back.';
    END IF;
END $$;

COMMIT;
