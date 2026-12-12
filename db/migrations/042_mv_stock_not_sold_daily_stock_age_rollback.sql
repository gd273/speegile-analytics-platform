-- 042 rollback: back to the 029 definition (no stock_age_days column).
-- Run on localhost:5433 only:
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_not_sold_daily;
-- then run db/migrations/029_mv_stock_not_sold_daily.sql
