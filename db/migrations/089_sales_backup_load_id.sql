-- 089: sales upload backup. After every successful sales load, a copy of "stg-2" is saved in
-- backup_stg_2_sales, tagged with the load_id, so a bad load can be found and the data recovered.
-- (Nothing filled backup_stg_2_sales before this.) Stock and purchase are not changed.
--   1. backup_stg_2_sales gets a load_id column, an index on it, and a unique index on (load_id, row_no).
--   2. New procedure sp_backup_sales_load(p_load_id): copies "stg-2" into the backup. It refuses to run
--      twice for the same load_id, and refuses an empty "stg-2".
-- The backend calls it right after sp_load_sales_set(), in the same transaction (tenants_handler.py).
-- Run on the local database (port 5433) first. Rollback: 089_sales_backup_load_id_rollback.sql
BEGIN;

ALTER TABLE shinde_shoes.backup_stg_2_sales ADD COLUMN IF NOT EXISTS load_id integer;

CREATE INDEX IF NOT EXISTS ix_backup_stg_2_sales_load_id
    ON shinde_shoes.backup_stg_2_sales (load_id);

-- One copy of a load only. Old rows (load_id NULL) are not affected: NULLs never clash.
CREATE UNIQUE INDEX IF NOT EXISTS ux_backup_stg_2_sales_load_row
    ON shinde_shoes.backup_stg_2_sales (load_id, row_no);

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_backup_sales_load(IN p_load_id integer)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id bigint;
    v_rows   integer;
BEGIN
    IF p_load_id IS NULL THEN
        RAISE EXCEPTION 'sp_backup_sales_load: load_id is required.';
    END IF;

    v_run_id := shinde_shoes.fn_proc_run_start('sp_backup_sales_load', p_load_id, NULL);

    IF EXISTS (SELECT 1 FROM shinde_shoes.backup_stg_2_sales WHERE load_id = p_load_id) THEN
        RAISE EXCEPTION 'Sales load % is already in backup_stg_2_sales. Not copying it again.', p_load_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM shinde_shoes."stg-2") THEN
        RAISE EXCEPTION 'Sales load %: "stg-2" is empty, nothing to back up.', p_load_id;
    END IF;

    INSERT INTO shinde_shoes.backup_stg_2_sales (
        "BillNo", "BillDate", "Brand", "CategoryDesc", "ProductDesc", "ColorCode", "Size", "SKU",
        "TotalQty", "MRP", "SaleRate", "NetAmount", "MobileNo", "SalesMan1Name", "Supplier", "Time",
        "LocationName", "CreatedUser", "CategoryCode", "SubCategoryCode", "SubCategoryDesc",
        "ProductCode", "ColorDesc", "SizeRange", "BillDiscount", "TotalDiscountAmount",
        "TaxableAmount", "HSNCode", "HSNDesc", "TaxDesc", "TaxRate", "TaxAmount", "BillAmount",
        "Customer", "GSTIN", "BillComment", "Counter", "ModifiedUser", "DisplayStockDays",
        "LastPurDate", row_no, "Og_BillNO", load_id)
    SELECT
        "BillNo", "BillDate", "Brand", "CategoryDesc", "ProductDesc", "ColorCode", "Size", "SKU",
        "TotalQty", "MRP", "SaleRate", "NetAmount", "MobileNo", "SalesMan1Name", "Supplier", "Time",
        "LocationName", "CreatedUser", "CategoryCode", "SubCategoryCode", "SubCategoryDesc",
        "ProductCode", "ColorDesc", "SizeRange", "BillDiscount", "TotalDiscountAmount",
        "TaxableAmount", "HSNCode", "HSNDesc", "TaxDesc", "TaxRate", "TaxAmount", "BillAmount",
        "Customer", "GSTIN", "BillComment", "Counter", "ModifiedUser", "DisplayStockDays",
        "LastPurDate", row_no, "Og_BillNO", p_load_id
    FROM shinde_shoes."stg-2"
    ORDER BY row_no;

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE 'sp_backup_sales_load: % rows of load % saved in backup_stg_2_sales.', v_rows, p_load_id;
    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('load_id', p_load_id, 'rows_backed_up', v_rows));
END;
$procedure$;

COMMIT;
