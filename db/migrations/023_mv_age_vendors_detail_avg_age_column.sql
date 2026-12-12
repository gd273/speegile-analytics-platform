-- 023_mv_age_vendors_detail_avg_age_column.sql
-- Recreates mv_age_vendors_detail (021) with one extra column, avg_item_age_days = age_days_x_qty / items_sold
-- for that ROW (one day x store x vendor x brand x category x product code).
-- WARNING: this per-row value is only right at the row's own grain. Charting SUM/AVG/MAX of it across
-- months, stores or filters gives wrong numbers. For charts use SUM(age_days_x_qty) / NULLIF(SUM(items_sold), 0).
-- The view is dropped and recreated (a view cannot be altered); refresh_all_mvs() refers to it by name only.
-- Superset: Sync columns from source on the mv_age_vendors_detail dataset afterwards.
-- Rollback: 023_..._rollback.sql (back to the 021 definition)

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_age_vendors_detail;

CREATE MATERIALIZED VIEW shinde_shoes.mv_age_vendors_detail AS
SELECT "Fulldate"                                    AS sale_date,
       COALESCE("locationName",    'Unknown')        AS location_name,
       COALESCE("SupplierName",    'Unknown')        AS supplier_name,
       COALESCE("BrandName",       'Unknown')        AS brand_name,
       COALESCE("CategoryName",    'Unknown')        AS category_name,
       COALESCE("ProductCodeName", 'Unknown')        AS product_code,
       sum("SaleQty")                                AS items_sold,
       sum("DisplayStockDays" * "SaleQty")           AS age_days_x_qty,
       round(sum("DisplayStockDays" * "SaleQty")::numeric / sum("SaleQty"), 1) AS avg_item_age_days
FROM   shinde_shoes.mv_sales_detail_enriched
WHERE  "SaleQty" > 0
GROUP  BY 1, 2, 3, 4, 5, 6;

CREATE UNIQUE INDEX ux_mv_age_vendors_detail
    ON shinde_shoes.mv_age_vendors_detail (sale_date, location_name, supplier_name, brand_name, category_name, product_code);
