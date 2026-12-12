-- Rollback of 089: removes sp_backup_sales_load and the load_id column and indexes on backup_stg_2_sales.
-- Dropping the load_id column loses the load tags (the copied rows stay). Run the backend change back first
-- (remove the sp_backup_sales_load call in tenants_handler.py), or sales uploads will fail.
BEGIN;
DROP PROCEDURE IF EXISTS shinde_shoes.sp_backup_sales_load(integer);
DROP INDEX IF EXISTS shinde_shoes.ux_backup_stg_2_sales_load_row;
DROP INDEX IF EXISTS shinde_shoes.ix_backup_stg_2_sales_load_id;
ALTER TABLE shinde_shoes.backup_stg_2_sales DROP COLUMN IF EXISTS load_id;
COMMIT;
