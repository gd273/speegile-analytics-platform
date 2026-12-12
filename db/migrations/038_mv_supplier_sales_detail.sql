-- 038_mv_supplier_sales_detail.sql
-- Dataset "A" for the Supplier 360 dashboard. ACTIVE suppliers only (mv_active_suppliers.is_active, see 037).
-- Grain: sale date x store x supplier x brand x category x product code x stock-age bucket.
-- Every measure is a plain sum, so any filter combination stays correct:
--   Units    = SUM(items_sold)                                   (positive sales only)
--   Revenue  = SUM(net_amount)
--   AvgDays  = SUM(age_days_x_qty) / SUM(items_sold)             (quantity-weighted DisplayStockDays; low = sold fast)
--   Disc%    = SUM(discount_amount) / SUM(mrp_amount)
--   Return%  = SUM(return_qty) / SUM(items_sold)                 (the data holds no returns today, so this is 0)
-- age_bucket_label = '1) 0-60', '2) 61-160', ... (sorts in age order in charts).
-- age_bucket / age_bucket_code come from mv_sales_detail_enriched (0-60, 61-160, 161-300, 301-450, 450+ days).
-- product_description = the most frequent description of the product code (one value per code).
-- Does not change 021 (mv_age_vendors_detail), which stays as is.
-- Built on mv_sales_detail_enriched and mv_active_suppliers: refresh after both (see 041).
-- Rollback: 038_mv_supplier_sales_detail_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_sales_detail AS
WITH descr AS (
    SELECT "ProductCodeName" AS product_code,
           mode() WITHIN GROUP (ORDER BY "ProdDescription") AS product_description
    FROM   shinde_shoes.mv_sales_detail_enriched
    GROUP  BY 1
)
SELECT e."Fulldate"                                       AS sale_date,
       COALESCE(e."locationName",    'Unknown')           AS location_name,
       e."SupplierName"                                   AS supplier_name,
       COALESCE(e."BrandName",       'Unknown')           AS brand_name,
       COALESCE(e."CategoryName",    'Unknown')           AS category_name,
       COALESCE(e."ProductCodeName", 'Unknown')           AS product_code,
       d.product_description,
       e.stock_age_bucket_code                            AS age_bucket_code,
       e.stock_age_bucket                                 AS age_bucket,
       e.stock_age_bucket_code::text || ') ' || e.stock_age_bucket AS age_bucket_label,
       sum(e."SaleQty")  FILTER (WHERE e."SaleQty" > 0)                              AS items_sold,
       sum(-e."SaleQty") FILTER (WHERE e."SaleQty" < 0)                              AS return_qty,
       sum(e."NetAmount")                                                            AS net_amount,
       sum(e."SKUMRP" * e."SaleQty")           FILTER (WHERE e."SaleQty" > 0)        AS mrp_amount,
       sum(e."TotalDiscountAmount")            FILTER (WHERE e."SaleQty" > 0)        AS discount_amount,
       sum(e."DisplayStockDays" * e."SaleQty") FILTER (WHERE e."SaleQty" > 0)        AS age_days_x_qty
FROM   shinde_shoes.mv_sales_detail_enriched e
JOIN   shinde_shoes.mv_active_suppliers a ON a.supplier_name = e."SupplierName" AND a.is_active
LEFT   JOIN descr d                        ON d.product_code  = e."ProductCodeName"
GROUP  BY e."Fulldate", COALESCE(e."locationName", 'Unknown'), e."SupplierName", COALESCE(e."BrandName", 'Unknown'),
          COALESCE(e."CategoryName", 'Unknown'), COALESCE(e."ProductCodeName", 'Unknown'), d.product_description,
          e.stock_age_bucket_code, e.stock_age_bucket,
          e.stock_age_bucket_code::text || ') ' || e.stock_age_bucket;

CREATE UNIQUE INDEX ux_mv_supplier_sales_detail
    ON shinde_shoes.mv_supplier_sales_detail
       (sale_date, location_name, supplier_name, brand_name, category_name, product_code, age_bucket_code);

-- Superset filters on the date range first, then on supplier.
CREATE INDEX ix_mv_supplier_sales_detail_date
    ON shinde_shoes.mv_supplier_sales_detail (sale_date);
CREATE INDEX ix_mv_supplier_sales_detail_supplier
    ON shinde_shoes.mv_supplier_sales_detail (supplier_name, sale_date);
