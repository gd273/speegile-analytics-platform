-- Rollback of 085: removes brand_type ("BrandType") and subcategory_type ("SubCategoryType") from mv_store_top_products_full_trend,
-- Restores the previous definition (without brand_type / subcategory_type).
BEGIN;

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_store_top_products_full_trend;

CREATE MATERIALIZED VIEW shinde_shoes.mv_store_top_products_full_trend AS
 WITH product_alltime AS (
         SELECT e."locationName" AS location_name,
            e."ProductCodeName" AS product_code,
            e."BrandName" AS brand_name,
            e."CategoryName" AS category_name,
            e."SubCategoryName" AS subcategory_name,
            sum(e."SaleQty") AS qty_total_all_time,
            sum(e."NetAmount") AS netamount_total_all_time
           FROM shinde_shoes.mv_sales_detail_enriched e
          GROUP BY e."locationName", e."ProductCodeName", e."BrandName", e."CategoryName", e."SubCategoryName"
        ), ranked_alltime AS (
         SELECT product_alltime.location_name,
            product_alltime.product_code,
            product_alltime.brand_name,
            product_alltime.category_name,
            product_alltime.subcategory_name,
            product_alltime.qty_total_all_time,
            product_alltime.netamount_total_all_time,
            row_number() OVER (PARTITION BY product_alltime.location_name ORDER BY product_alltime.qty_total_all_time DESC) AS rn
           FROM product_alltime
        ), top_products AS (
         SELECT DISTINCT ranked_alltime.location_name,
            ranked_alltime.product_code
           FROM ranked_alltime
          WHERE ranked_alltime.rn <= 10
        ), quarterly_base AS (
         SELECT e."locationName" AS location_name,
            e."CalendarYear" AS calendar_year,
            e."CalendarQuarter" AS calendar_quarter,
            e."QuarterOffset" AS quarter_offset,
            e."ProductCodeName" AS product_code,
            sum(e."SaleQty") AS qty,
            sum(e."NetAmount") AS netamount
           FROM shinde_shoes.mv_sales_detail_enriched e
          GROUP BY e."locationName", e."CalendarYear", e."CalendarQuarter", e."QuarterOffset", e."ProductCodeName"
        )
 SELECT qb.location_name,
    qb.calendar_year,
    qb.calendar_quarter,
    qb.quarter_offset,
    make_date(qb.calendar_year, (qb.calendar_quarter - 1) * 3 + 1, 1) AS quarter_start_date,
    concat('Q', qb.calendar_quarter, ' ', qb.calendar_year) AS quarter_label,
    qb.product_code,
    pa.brand_name,
    pa.category_name,
    pa.subcategory_name,
    qb.qty,
    qb.netamount,
    pa.qty_total_all_time,
    pa.netamount_total_all_time
   FROM quarterly_base qb
     JOIN top_products tp ON qb.location_name::text = tp.location_name::text AND qb.product_code::text = tp.product_code::text
     JOIN product_alltime pa ON qb.location_name::text = pa.location_name::text AND qb.product_code::text = pa.product_code::text
  ORDER BY qb.location_name, qb.quarter_offset, qb.qty DESC
WITH DATA;
CREATE UNIQUE INDEX ux_mv_store_top_products_full_trend ON shinde_shoes.mv_store_top_products_full_trend USING btree (location_name, calendar_year, calendar_quarter, product_code, brand_name, category_name, subcategory_name);

COMMIT;
