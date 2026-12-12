-- 045 rollback (run on localhost:5433 only; run 046 rollback first if 046 was applied)
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_unsold_stock_by_window;
