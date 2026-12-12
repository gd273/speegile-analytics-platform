-- 101_mv_sales_return_cy_py_rollback.sql
-- Rollback of 101: drops mv_sales_return_cy_py. Run 102 rollback first if 102 was applied.
-- Safe to run more than once.
BEGIN;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_sales_return_cy_py;
COMMIT;
