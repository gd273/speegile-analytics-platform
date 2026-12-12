-- 023 rollback: back to the 021 definition (no avg_item_age_days column).

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_age_vendors_detail;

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
