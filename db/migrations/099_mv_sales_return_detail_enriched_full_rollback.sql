-- Rollback of 099_mv_sales_return_detail_enriched_full.sql
-- Drops the sales return enriched view (its indexes go with it). Run 100's rollback first if it exists.
BEGIN;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_sales_return_detail_enriched_full;
COMMIT;
