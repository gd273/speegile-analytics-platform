-- 021_mv_age_vendors_detail.sql
-- One dataset for the whole "Item Age & Vendors" dashboard (all charts + native filters).
-- Grain: sale date x store x vendor x brand x category x product code (SaleQty > 0 only).
-- Measures are additive, so any filter combination stays correct:
--   Avg age of items sold  = SUM(age_days_x_qty) / SUM(items_sold)       (quantity-weighted DisplayStockDays)
--   Unique vendors         = COUNT(DISTINCT supplier_name)
-- Age comes from the sales data only (FactSalesDetail.DisplayStockDays).
-- Replaces the need for mv_monthly_age_vendors (019) and mv_monthly_age_vendors_by_store (020), which stay.
-- Built on mv_sales_detail_enriched: refresh after it.
-- Rollback: 021_mv_age_vendors_detail_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_age_vendors_detail AS
SELECT "Fulldate"                                    AS sale_date,
       COALESCE("locationName",    'Unknown')        AS location_name,
       COALESCE("SupplierName",    'Unknown')        AS supplier_name,
       COALESCE("BrandName",       'Unknown')        AS brand_name,
       COALESCE("CategoryName",    'Unknown')        AS category_name,
       COALESCE("ProductCodeName", 'Unknown')        AS product_code,
       sum("SaleQty")                                AS items_sold,
       sum("DisplayStockDays" * "SaleQty")           AS age_days_x_qty
FROM   shinde_shoes.mv_sales_detail_enriched
WHERE  "SaleQty" > 0
GROUP  BY 1, 2, 3, 4, 5, 6;

CREATE UNIQUE INDEX ux_mv_age_vendors_detail
    ON shinde_shoes.mv_age_vendors_detail (sale_date, location_name, supplier_name, brand_name, category_name, product_code);
