-- 068_mv_remove_final_order_by.sql
-- Three materialized views end with a final ORDER BY that sorts the rows once and brings nothing: a materialized view
-- has no guaranteed row order, and Superset sorts in its own query. Removing it saves one sort of every row per refresh:
--   mv_daily_qty_netamount_full (ORDER BY Fulldate, about 125K rows)
--   mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty (ORDER BY CalendarMonth)
--   mv_monthly_product_sales_trend (ORDER BY month start)
-- Columns, rows and unique indexes are unchanged. mv_product_kpi_daily_agg reads mv_daily_qty_netamount_full, so it is
-- dropped and recreated with it (same definition, same index).
-- Rollback: 068_mv_remove_final_order_by_rollback.sql    Previous definitions: db/backups/before_067/shinde_shoes_schema.sql
-- Run on localhost:5433 only (then on live, as the owner of the shinde_shoes views).

BEGIN;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_kpi_daily_agg;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_daily_qty_netamount_full;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_monthly_product_sales_trend;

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

CREATE MATERIALIZED VIEW shinde_shoes.mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty AS
 WITH currentmonth AS (
         SELECT max(mv_sales_detail_enriched."CalendarMonth") AS current_month
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE (mv_sales_detail_enriched."YearOffset" = 0)
        )
 SELECT v."CalendarMonth" AS monthno,
    v."CalendarMonthName" AS monthname,
    make_date((EXTRACT(year FROM CURRENT_DATE))::integer, v."CalendarMonth", 1) AS monthdate,
    v."locationName",
    v."CategoryName",
    v."BrandName",
    v."SupplierName",
    v."SalesPersonName",
    sum(
        CASE
            WHEN (v."YearOffset" = '-1'::integer) THEN v."NetAmount"
            ELSE NULL::numeric
        END) AS prev_yr_net,
    sum(
        CASE
            WHEN ((v."YearOffset" = 0) AND (v."CalendarMonth" <= cm.current_month)) THEN v."NetAmount"
            ELSE NULL::numeric
        END) AS current_yr_net,
    sum(
        CASE
            WHEN (v."YearOffset" = '-1'::integer) THEN v."SaleQty"
            ELSE NULL::integer
        END) AS prev_yr_qty,
    sum(
        CASE
            WHEN ((v."YearOffset" = 0) AND (v."CalendarMonth" <= cm.current_month)) THEN v."SaleQty"
            ELSE NULL::integer
        END) AS current_yr_qty
   FROM (shinde_shoes.mv_sales_detail_enriched v
     CROSS JOIN currentmonth cm)
  WHERE (v."YearOffset" = ANY (ARRAY[0, '-1'::integer]))
  GROUP BY v."CalendarMonth", v."CalendarMonthName", v."locationName", v."CategoryName", v."BrandName", v."SupplierName", v."SalesPersonName", cm.current_month
WITH DATA;
CREATE UNIQUE INDEX ux_mv_cy_py_month ON shinde_shoes.mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty USING btree (monthno, monthname, "locationName", "CategoryName", "BrandName", "SupplierName", "SalesPersonName");

CREATE MATERIALIZED VIEW shinde_shoes.mv_monthly_product_sales_trend AS
 SELECT (date_trunc('month'::text, (mv_sales_detail_enriched."Fulldate")::timestamp with time zone))::date AS month_start_date,
    (((date_trunc('month'::text, (mv_sales_detail_enriched."Fulldate")::timestamp with time zone) + '1 mon'::interval) - '1 day'::interval))::date AS month_end_date,
    max(mv_sales_detail_enriched."Fulldate") AS actual_last_sale_date,
    mv_sales_detail_enriched."CalendarYear" AS calendar_year,
    mv_sales_detail_enriched."CalendarMonth" AS calendar_month,
    mv_sales_detail_enriched."CalendarMonthName" AS calendar_month_name,
    mv_sales_detail_enriched."MonthOffset" AS month_offset,
    mv_sales_detail_enriched."locationName" AS location_name,
    mv_sales_detail_enriched."BrandName" AS brand_name,
    mv_sales_detail_enriched."SubCategoryName" AS subcategory_name,
    mv_sales_detail_enriched."CategoryName" AS category_name,
    mv_sales_detail_enriched."ProductCodeName" AS product_code,
    mv_sales_detail_enriched."ProdDescription" AS prod_description,
    sum(mv_sales_detail_enriched."SaleQty") AS qty,
    sum(mv_sales_detail_enriched."NetAmount") AS revenue
   FROM shinde_shoes.mv_sales_detail_enriched
  GROUP BY (date_trunc('month'::text, (mv_sales_detail_enriched."Fulldate")::timestamp with time zone)), mv_sales_detail_enriched."CalendarYear", mv_sales_detail_enriched."CalendarMonth", mv_sales_detail_enriched."CalendarMonthName", mv_sales_detail_enriched."MonthOffset", mv_sales_detail_enriched."locationName", mv_sales_detail_enriched."BrandName", mv_sales_detail_enriched."SubCategoryName", mv_sales_detail_enriched."CategoryName", mv_sales_detail_enriched."ProductCodeName", mv_sales_detail_enriched."ProdDescription"
WITH DATA;
CREATE UNIQUE INDEX ux_mv_monthly_product_sales_trend ON shinde_shoes.mv_monthly_product_sales_trend USING btree (month_start_date, location_name, brand_name, subcategory_name, category_name, product_code, prod_description);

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
