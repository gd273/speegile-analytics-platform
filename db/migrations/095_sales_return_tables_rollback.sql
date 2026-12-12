-- 095_sales_return_tables_rollback.sql
-- Undoes 095_sales_return_tables.sql: removes the sales return tables, the staging and backup tables
-- and the public.tenants row. Nothing else is touched (sales, stock and purchase are not affected).
-- WARNING: this deletes every sales return row that was loaded. Back them up first if needed.
BEGIN;

DELETE FROM public.tenants
WHERE  schema_name = 'shinde_shoes' AND fileprefix = 'shindeshoes_salesreturn';

DROP TABLE IF EXISTS shinde_shoes."FactSalesReturnDetail";
DROP TABLE IF EXISTS shinde_shoes."FactSalesReturnMaster";
DROP TABLE IF EXISTS shinde_shoes.backup_stg_2_sales_return;
DROP TABLE IF EXISTS shinde_shoes."stg-return-2";
DROP TABLE IF EXISTS shinde_shoes."stg-return-1";
DROP SEQUENCE IF EXISTS shinde_shoes.sales_return_data_row_no_seq;

COMMIT;
