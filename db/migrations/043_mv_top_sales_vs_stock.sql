-- 043_mv_top_sales_vs_stock.sql
-- Dataset for the "Top Sellers vs Available Stock" cross-tab: one row per product with qty sold
-- yesterday / this week / this month next to the stock available now.
-- "Today" is the latest sale date in the data (uploads lag the calendar), so:
--   anchor_date   : max sale date in mv_sales_detail_enriched
--   yesterday_qty : qty sold on anchor_date (the latest day with data)
--   week_qty      : qty sold from the Monday of anchor_date's week up to anchor_date
--   month_qty     : qty sold from the 1st of anchor_date's month up to anchor_date
--   available_qty : current stock (v_stock_current, all stores)
-- Sold qty is net of returns (as in 024). Products with stock but no sales are included (0s).
-- Brand / supplier / category / description = most frequent value among the product code's SKUs (as in 029).
-- Chart: table, sort by month_qty (or week_qty / yesterday_qty) desc, row limit 50.
-- Reads mv_sales_detail_enriched: refresh after it (see 044).
-- Rollback: 043_mv_top_sales_vs_stock_rollback.sql
-- Run on localhost:5433 only.

CREATE MATERIALIZED VIEW shinde_shoes.mv_top_sales_vs_stock AS
WITH cur AS (
    SELECT max("Fulldate") AS anchor_date
    FROM   shinde_shoes.mv_sales_detail_enriched
),
sales AS (
    SELECT e."ProductCodeName" AS product_code,
           sum(e."SaleQty") FILTER (WHERE e."Fulldate" = c.anchor_date)                              AS yesterday_qty,
           sum(e."SaleQty") FILTER (WHERE e."Fulldate" >= date_trunc('week', c.anchor_date)::date)   AS week_qty,
           sum(e."SaleQty") FILTER (WHERE e."Fulldate" >= date_trunc('month', c.anchor_date)::date)  AS month_qty
    FROM   shinde_shoes.mv_sales_detail_enriched e
    CROSS  JOIN cur c
    WHERE  e."ProductCodeName" IS NOT NULL
      AND  e."Fulldate" >= date_trunc('month', c.anchor_date)::date
      AND  e."Fulldate" <= c.anchor_date
    GROUP  BY 1
),
stock AS (
    SELECT "ProductCode" AS product_code, sum(current_qty) AS available_qty
    FROM   shinde_shoes.v_stock_current
    WHERE  "ProductCode" IS NOT NULL
    GROUP  BY 1
    HAVING sum(current_qty) > 0
),
prod AS (
    SELECT pc."ProductCodeName"                                      AS product_code,
           pc."ProdDescription"                                      AS product_description,
           mode() WITHIN GROUP (ORDER BY b."BrandName")              AS brand_name,
           mode() WITHIN GROUP (ORDER BY su."SupplierName")          AS supplier_name,
           cat."CategoryName"                                        AS category
    FROM   shinde_shoes."DimProductCode" pc
    JOIN   shinde_shoes."DimProduct" dp         ON dp."ProductCodeKey" = pc."ProductCodeKey"
    LEFT JOIN shinde_shoes."DimSubCategory" sc  ON sc."SubCategoryKey" = pc."SubCategoryKey"
    LEFT JOIN shinde_shoes."DimCategory" cat    ON cat."CategoryKey"   = sc."CategoryKey"
    LEFT JOIN shinde_shoes."DimBrand" b         ON b."BrandKey"        = dp."BrandKey"
    LEFT JOIN shinde_shoes."DimSupplier" su     ON su."SupplierKey"    = dp."SupplierKey"
    GROUP  BY pc."ProductCodeName", pc."ProdDescription", cat."CategoryName"
)
SELECT p.product_code,
       p.product_description,
       p.brand_name,
       p.supplier_name,
       p.category,
       c.anchor_date,
       COALESCE(s.yesterday_qty, 0) AS yesterday_qty,
       COALESCE(s.week_qty, 0)      AS week_qty,
       COALESCE(s.month_qty, 0)     AS month_qty,
       COALESCE(st.available_qty, 0) AS available_qty
FROM   prod p
CROSS  JOIN cur c
LEFT   JOIN sales s  ON s.product_code  = p.product_code
LEFT   JOIN stock st ON st.product_code = p.product_code
WHERE  s.product_code IS NOT NULL OR st.product_code IS NOT NULL;

CREATE UNIQUE INDEX ux_mv_top_sales_vs_stock
    ON shinde_shoes.mv_top_sales_vs_stock (product_code);
