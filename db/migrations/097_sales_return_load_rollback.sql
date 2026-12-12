-- 097_sales_return_load_rollback.sql
-- Undoes 097_sales_return_load.sql: drops the two sales return procedures. Nothing else is touched
-- (loaded return rows stay in the tables; use 095_sales_return_tables_rollback.sql to remove those).
BEGIN;

DROP PROCEDURE IF EXISTS shinde_shoes.sp_backup_sales_return_load(integer);
DROP PROCEDURE IF EXISTS shinde_shoes.sp_load_sales_return_set(integer);

COMMIT;
