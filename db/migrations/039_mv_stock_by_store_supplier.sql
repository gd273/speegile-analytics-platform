-- 039_mv_stock_by_store_supplier.sql
-- Dataset "B" for the Inventory Health dashboard. ACTIVE suppliers only (mv_active_suppliers.is_active, see 037).
-- Grain: store x supplier x product code. A row exists when the product has stock in that store OR sold in the last 90 days
-- (so a product that sold out, the most urgent reorder, still shows with stock_qty = 0).
--   stock_qty            : current stock in that store (v_stock_current)
--   stock_value_mrp      : SUM(stock x DimProduct.MRP)
--   stock_value_purchase : SUM(stock x latest purchase_rate of the SKU); counts only SKUs that HAVE a purchase_rate
--   stock_qty_with_rate  : stock qty of the SKUs that have a purchase_rate (coverage = stock_qty_with_rate / stock_qty)
--                          Today only about 1% of stocked SKUs have a purchase_rate (purchases are loaded from Sep 2026 only).
--   sold_30d / sold_90d  : positive sales in the last 30 / 90 days, ending at the latest sale date
--   last_sale_date       : latest sale of the product in that store (NULL = never sold there)
--   days_since_last_sale : latest sale date in the data minus last_sale_date (never sold = days of data + 1)
--   dead_bucket          : label for charts: '0) sold in last 30 days', '1) 30-59 days', '2) 60-89 days', '3) 90+ days'
--   last_purchase_date   : latest DimProduct.PurchaseDate of the SKUs, not after the latest sale date
-- Brand / category / description = most frequent value among the SKUs in the row.
-- Cover (days) in a chart = SUM(stock_qty) / (SUM(sold_90d) / 90.0).
-- Built on mv_sales_detail_enriched and mv_active_suppliers: refresh after both (see 041).
-- Rollback: 039_mv_stock_by_store_supplier_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_by_store_supplier AS
WITH cur AS (
    SELECT min("Fulldate") AS first_day, max("Fulldate") AS last_day
    FROM   shinde_shoes.mv_sales_detail_enriched
),
stk AS (
    SELECT "SKUKey", "LocationKey", sum(current_qty) AS stock_qty
    FROM   shinde_shoes.v_stock_current
    WHERE  current_qty > 0
    GROUP  BY 1, 2
),
sls AS (
    SELECT e."SKUKey", e."LocationKey",
           sum(e."SaleQty") FILTER (WHERE e."Fulldate" > c.last_day - 30) AS sold_30d,
           sum(e."SaleQty") FILTER (WHERE e."Fulldate" > c.last_day - 90) AS sold_90d,
           max(e."Fulldate")                                              AS last_sale_date
    FROM   shinde_shoes.mv_sales_detail_enriched e
    CROSS  JOIN cur c
    WHERE  e."SaleQty" > 0
    GROUP  BY 1, 2
),
rate AS (
    SELECT DISTINCT ON ("SKUKey") "SKUKey", purchase_rate
    FROM   shinde_shoes.purchase_fact_detail
    WHERE  purchase_rate > 0
    ORDER  BY "SKUKey", bill_date DESC, purchase_id DESC
),
base AS (
    SELECT COALESCE(k."SKUKey", s."SKUKey")             AS sku_key,
           COALESCE(k."LocationKey", s."LocationKey")   AS location_key,
           COALESCE(k.stock_qty, 0)                     AS stock_qty,
           COALESCE(s.sold_30d, 0)                      AS sold_30d,
           COALESCE(s.sold_90d, 0)                      AS sold_90d,
           s.last_sale_date
    FROM   stk k
    FULL   JOIN sls s ON s."SKUKey" = k."SKUKey" AND s."LocationKey" = k."LocationKey"
    WHERE  COALESCE(k.stock_qty, 0) > 0 OR COALESCE(s.sold_90d, 0) > 0
),
agg AS (
    SELECT l."locationName"                                         AS location_name,
           su."SupplierName"                                        AS supplier_name,
           COALESCE(pc."ProductCodeName", 'Unknown')                AS product_code,
           mode() WITHIN GROUP (ORDER BY pc."ProdDescription")      AS product_description,
           mode() WITHIN GROUP (ORDER BY b."BrandName")             AS brand_name,
           mode() WITHIN GROUP (ORDER BY cat."CategoryName")        AS category_name,
           sum(x.stock_qty)                                         AS stock_qty,
           sum(x.stock_qty * dp."MRP")                              AS stock_value_mrp,
           sum(x.stock_qty * r.purchase_rate)                       AS stock_value_purchase,
           sum(x.stock_qty) FILTER (WHERE r.purchase_rate IS NOT NULL) AS stock_qty_with_rate,
           sum(x.sold_30d)                                          AS sold_30d,
           sum(x.sold_90d)                                          AS sold_90d,
           max(x.last_sale_date)                                    AS last_sale_date,
           max(dp."PurchaseDate")::date                             AS last_purchase_raw
    FROM   base x
    JOIN   shinde_shoes."DimProduct" dp         ON dp."SKUKey" = x.sku_key
    JOIN   shinde_shoes."DimLocation" l         ON l."LocationKey" = x.location_key
    JOIN   shinde_shoes."DimSupplier" su        ON su."SupplierKey" = dp."SupplierKey"
    JOIN   shinde_shoes.mv_active_suppliers a   ON a.supplier_name = su."SupplierName" AND a.is_active
    LEFT   JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = dp."ProductCodeKey"
    LEFT   JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
    LEFT   JOIN shinde_shoes."DimCategory" cat   ON cat."CategoryKey"   = sc."CategoryKey"
    LEFT   JOIN shinde_shoes."DimBrand" b        ON b."BrandKey"        = dp."BrandKey"
    LEFT   JOIN rate r                           ON r."SKUKey" = x.sku_key
    GROUP  BY 1, 2, 3
)
SELECT g.location_name,
       g.supplier_name,
       g.product_code,
       g.product_description,
       COALESCE(g.brand_name,    'Unknown')                                   AS brand_name,
       COALESCE(g.category_name, 'Unknown')                                   AS category_name,
       g.stock_qty,
       COALESCE(g.stock_value_mrp, 0)                                         AS stock_value_mrp,
       COALESCE(g.stock_value_purchase, 0)                                    AS stock_value_purchase,
       COALESCE(g.stock_qty_with_rate, 0)                                     AS stock_qty_with_rate,
       g.sold_30d,
       g.sold_90d,
       g.last_sale_date,
       d.days_since_last_sale,
       CASE WHEN d.days_since_last_sale >= 90 THEN '3) 90+ days'
            WHEN d.days_since_last_sale >= 60 THEN '2) 60-89 days'
            WHEN d.days_since_last_sale >= 30 THEN '1) 30-59 days'
            ELSE '0) sold in last 30 days' END                                AS dead_bucket,
       LEAST(g.last_purchase_raw, c.last_day)                                 AS last_purchase_date
FROM   agg g
CROSS  JOIN cur c
CROSS  JOIN LATERAL (SELECT (c.last_day - COALESCE(g.last_sale_date, c.first_day - 1)) AS days_since_last_sale) d;

CREATE UNIQUE INDEX ux_mv_stock_by_store_supplier
    ON shinde_shoes.mv_stock_by_store_supplier (location_name, supplier_name, product_code);

CREATE INDEX ix_mv_stock_by_store_supplier_supplier
    ON shinde_shoes.mv_stock_by_store_supplier (supplier_name);
