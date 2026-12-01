-- Rollback of 084: restores mv_daily_qty_netamount_full without the two type columns
-- (and rebuilds mv_product_kpi_daily_agg unchanged).

BEGIN;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_kpi_daily_agg;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_daily_qty_netamount_full;

CREATE MATERIALIZED VIEW shinde_shoes.mv_daily_qty_netamount_full AS
 SELECT v."Fulldate" AS sales_date,
    v."locationName",
    v."ProductCodeName",
    v."ProdDescription",
    v."SubCategoryName",
    v."CategoryName",
    v."BrandName",
    v."SupplierName",
    v."SalesPersonName",
    v."isWeekend",
    sum(v."SaleQty") AS daily_qty,
    sum(v."NetAmount") AS daily_netamount
   FROM shinde_shoes.mv_sales_detail_enriched v
  GROUP BY v."Fulldate", v."locationName", v."ProductCodeName", v."ProdDescription", v."SubCategoryName", v."CategoryName", v."BrandName", v."SupplierName", v."SalesPersonName", v."isWeekend"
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
