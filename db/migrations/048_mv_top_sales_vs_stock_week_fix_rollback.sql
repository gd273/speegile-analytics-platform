-- 048 rollback: back to the 043 definition (week_qty is cut at the 1st of the month).
-- Run on localhost:5433 only:
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_top_sales_vs_stock;
-- then run db/migrations/043_mv_top_sales_vs_stock.sql
