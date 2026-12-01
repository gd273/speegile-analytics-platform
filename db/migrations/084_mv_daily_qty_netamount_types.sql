-- 084: adds "SubCategoryType" and "BrandType" to mv_daily_qty_netamount_full.
-- Rollback: 084_mv_daily_qty_netamount_types_rollback.sql
-- Postgres cannot add a column to a materialized view, so it is dropped and rebuilt.
-- mv_product_kpi_daily_agg is built on it, so it is dropped and rebuilt too, unchanged
-- (same name, definition and index), so Superset datasets keep working.
-- Needs 078 + 079 + 080 (the type columns in mv_sales_detail_enriched) first.
-- The new columns follow SubCategoryName / BrandName, so the row count does not change
-- and the unique index stays the same.

BEGIN;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_kpi_daily_agg;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_daily_qty_netamount_full;

CREATE MATERIALIZED VIEW shinde_shoes.mv_daily_qty_netamount_full AS
 SELECT v."Fulldate" AS sales_date,
    v."locationName",
    v."ProductCodeName",
    v."ProdDescription",
    v."SubCategoryName",
    v."SubCategoryType",
    v."CategoryName",
    v."BrandName",
    v."BrandType",
    v."SupplierName",
    v."SalesPersonName",
    v."isWeekend",
    sum(v."SaleQty") AS daily_qty,
    sum(v."NetAmount") AS daily_netamount
   FROM shinde_shoes.mv_sales_detail_enriched v
  GROUP BY v."Fulldate", v."locationName", v."ProductCodeName", v."ProdDescription", v."SubCategoryName", v."SubCategoryType", v."CategoryName", v."BrandName", v."BrandType", v."SupplierName", v."SalesPersonName", v."isWeekend"
WITH DATA;
CREATE UNIQUE INDEX ux_mv_daily_qty_netamount_full ON shinde_shoes.mv_daily_qty_netamount_full USING btree (sales_date, "locationName", "ProductCodeName", "ProdDescription", "SubCategoryName", "CategoryName", "BrandName", "SupplierName", "SalesPersonName", "isWeekend");

CREATE MATERIALIZED VIEW shinde_shoes.mv_product_kpi_daily_agg AS
 SELECT m.sales_date,
    m."ProductCodeName",
    m."ProdDescription",
    m."SubCategoryName",
    m."CategoryName",
    m."BrandName",
    m."SupplierName",
    sum(m.daily_qty) AS total_qty,
    sum(m.daily_netamount) AS total_netamount
   FROM shinde_shoes.mv_daily_qty_netamount_full m
  GROUP BY m.sales_date, m."ProductCodeName", m."ProdDescription", m."SubCategoryName", m."CategoryName", m."BrandName", m."SupplierName"
WITH DATA;
CREATE UNIQUE INDEX ux_mv_product_kpi_daily_agg ON shinde_shoes.mv_product_kpi_daily_agg USING btree (sales_date, "ProductCodeName", "ProdDescription", "SubCategoryName", "CategoryName", "BrandName", "SupplierName");

COMMIT;
