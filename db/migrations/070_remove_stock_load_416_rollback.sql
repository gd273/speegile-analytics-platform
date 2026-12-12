-- 070_remove_stock_load_416_rollback.sql
-- Puts stock load 416 back exactly as it was before 070_remove_stock_load_416.sql, from the
-- shinde_shoes.backup_*_070 tables. Only run it before another stock file is uploaded.
-- Afterwards:  CALL shinde_shoes.refresh_all_mvs('stock');
-- Run on localhost:5433 only.

BEGIN;

DO $$
BEGIN
    IF to_regclass('shinde_shoes.backup_stock_fact_master_070') IS NULL THEN
        RAISE EXCEPTION '070 rollback: the backup_*_070 tables do not exist -- stopping.';
    END IF;
    IF EXISTS (SELECT 1 FROM shinde_shoes.stock_fact_master WHERE created_by NOT IN ('load_379')) THEN
        RAISE EXCEPTION '070 rollback: stock_fact_master has rows from a later load -- stopping.';
    END IF;
END $$;

-- Master data first (rows that others point to)
INSERT INTO shinde_shoes."DimSubCategory" SELECT * FROM shinde_shoes."backup_DimSubCategory_070";
INSERT INTO shinde_shoes."DimBrand"       SELECT * FROM shinde_shoes."backup_DimBrand_070";
INSERT INTO shinde_shoes."DimSupplier"    SELECT * FROM shinde_shoes."backup_DimSupplier_070";
INSERT INTO shinde_shoes."DimProductCode" SELECT * FROM shinde_shoes."backup_DimProductCode_070";
INSERT INTO shinde_shoes."DimProduct"     SELECT * FROM shinde_shoes."backup_DimProduct_070";

-- Staging rows
INSERT INTO shinde_shoes.stg_stock_1        SELECT * FROM shinde_shoes.backup_stg_stock_1_070;
INSERT INTO shinde_shoes.stg_stock_2        SELECT * FROM shinde_shoes.backup_stg_stock_2_070;
INSERT INTO shinde_shoes.backup_stg_stock_2 SELECT * FROM shinde_shoes.backup_backup_stg_stock_2_070;

-- Stock: restore the rows exactly as they were (both loads), with their original timestamps
ALTER TABLE shinde_shoes.stock_fact_master DISABLE TRIGGER trg_stock_fact_master_updated_at;
DELETE FROM shinde_shoes.stock_fact_master;
INSERT INTO shinde_shoes.stock_fact_master SELECT * FROM shinde_shoes.backup_stock_fact_master_070;
ALTER TABLE shinde_shoes.stock_fact_master ENABLE TRIGGER trg_stock_fact_master_updated_at;

-- Load history
UPDATE public.load_master m
SET    status = b.status, stage_times = b.stage_times, finished_at = b.finished_at
FROM   shinde_shoes.backup_load_master_070 b
WHERE  m.id = b.id;
DELETE FROM public.load_errors WHERE load_id = 416 AND error_message LIKE 'Removed on 2026-11-21%';

COMMIT;
