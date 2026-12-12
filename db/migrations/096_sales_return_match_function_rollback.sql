-- 096_sales_return_match_function_rollback.sql
-- Undoes 096_sales_return_match_function.sql. Nothing else is touched.
BEGIN;

DROP FUNCTION IF EXISTS shinde_shoes.fn_match_sales_return_bills(jsonb);

COMMIT;
