-- 029_mv_stock_not_sold_daily.sql
-- Dataset for the "In stock but not sold" table chart (driven by the dashboard Time range filter).
-- A Time range filter only keeps rows inside the range, so it cannot find products that have NO rows there.
-- This view is a zero-filled grid: every product that has stock, for EVERY day from the first to the latest
-- sale date in the data, with the qty sold that day (0 when nothing sold). Any date range inside the data
-- therefore works (presets and custom dates).
-- Chart: group by product, HAVING SUM(sold_qty) = 0  -> products with stock and no sales in the chosen range.
-- It grows by one row per stocked product per day (about 4,400 rows/day).
--   sale_date      : the filter column (date)
--   stock_qty      : current stock (v_stock_current, all stores), same on every day row; use MAX() in the chart
--   sold_qty       : qty sold that day (positive sales only; returns ignored), 0 when none
--   last_sale_date : latest day the product sold at all (NULL = never sold); use MAX() in the chart
-- Brand / supplier / category / description = the most frequent value among the product code's SKUs (as in 024).
-- Reads mv_sales_detail_enriched: refresh after it (see 030). Stock is read from v_stock_current at refresh time.
-- Rollback: 029_mv_stock_not_sold_daily_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_not_sold_daily AS
WITH cur AS (
    SELECT min("Fulldate") AS first_day, max("Fulldate") AS last_day
    FROM   shinde_shoes.mv_sales_detail_enriched
),
days AS (
    SELECT g::date AS sale_date
    FROM   cur, generate_series(cur.first_day, cur.last_day, interval '1 day') AS g
),
stock AS (
    SELECT "ProductCode" AS product_code, sum(current_qty) AS stock_qty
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
),
sold AS (
    SELECT "ProductCodeName" AS product_code, "Fulldate" AS sale_date, sum("SaleQty") AS sold_qty
    FROM   shinde_shoes.mv_sales_detail_enriched
    WHERE  "SaleQty" > 0 AND "ProductCodeName" IS NOT NULL
    GROUP  BY 1, 2
),
last_sale AS (
    SELECT product_code, max(sale_date) AS last_sale_date
    FROM   sold
    GROUP  BY 1
)
SELECT d.sale_date,
       s.product_code,
       p.product_description,
       p.brand_name,
       p.supplier_name,
       p.category,
       s.stock_qty,
       COALESCE(so.sold_qty, 0)  AS sold_qty,
       ls.last_sale_date
FROM   stock s
CROSS  JOIN days d
JOIN   prod p            ON p.product_code  = s.product_code
LEFT   JOIN sold so      ON so.product_code = s.product_code AND so.sale_date = d.sale_date
LEFT   JOIN last_sale ls ON ls.product_code = s.product_code;

CREATE UNIQUE INDEX ux_mv_stock_not_sold_daily
    ON shinde_shoes.mv_stock_not_sold_daily (product_code, sale_date);

-- Superset filters on the date range first.
CREATE INDEX ix_mv_stock_not_sold_daily_date
    ON shinde_shoes.mv_stock_not_sold_daily (sale_date);
