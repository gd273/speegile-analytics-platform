-- 062 rollback: drop mv_stock_sales_summary and put back the refresh_all_mvs saved before 062.
-- Run the backup first so the procedure no longer refers to the view, then the DROP:
--   psql -f db/backups/before_062/refresh_all_mvs.sql   (on localhost:5433 only)
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_sales_summary;
