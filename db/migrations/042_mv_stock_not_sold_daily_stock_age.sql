-- 042_mv_stock_not_sold_daily_stock_age.sql
-- Adds stock_age_days to mv_stock_not_sold_daily (the "Unsold Stock" dashboard dataset, see 029).
--   stock_age_days : average age in days of the product's current stock, weighted by qty:
--                    SUM(StockDays * Qty) / SUM(Qty) over the product's rows in stg_stock_2 (latest load,
--                    Qty > 0). Same on every day row of a product, so use MAX() in a product-level chart.
-- Supplier summary chart (Superset): first group by product (HAVING SUM(sold_qty) = 0), then by supplier:
--   qty           = SUM(stock_qty)
--   weighted days = SUM(stock_age_days * stock_qty) / NULLIF(SUM(stock_qty), 0)
-- All other columns, the grain and the indexes are the same as 029. A materialized view cannot be altered,
-- so it is dropped and rebuilt. refresh_all_mvs already lists it (030); it now also reads stg_stock_2.
-- Rollback: 042_mv_stock_not_sold_daily_stock_age_rollback.sql
-- Run on localhost:5433 only.

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_not_sold_daily;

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
stock_age AS (
    SELECT pc."ProductCodeName" AS product_code,
           round(sum(s."StockDays" * s."Qty") / NULLIF(sum(s."Qty"), 0), 1) AS stock_age_days
    FROM   shinde_shoes.stg_stock_2 s
    JOIN   shinde_shoes."DimProduct" dp      ON dp."SKU" = s."SKU"
    JOIN   shinde_shoes."DimProductCode" pc  ON pc."ProductCodeKey" = dp."ProductCodeKey"
    WHERE  s.load_id = (SELECT max(load_id) FROM shinde_shoes.stg_stock_2)
      AND  s."Qty" > 0 AND s."StockDays" IS NOT NULL
    GROUP  BY 1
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
       ls.last_sale_date,
       sa.stock_age_days
FROM   stock s
CROSS  JOIN days d
JOIN   prod p            ON p.product_code  = s.product_code
LEFT   JOIN sold so      ON so.product_code = s.product_code AND so.sale_date = d.sale_date
LEFT   JOIN last_sale ls ON ls.product_code = s.product_code
LEFT   JOIN stock_age sa ON sa.product_code = s.product_code;

CREATE UNIQUE INDEX ux_mv_stock_not_sold_daily
    ON shinde_shoes.mv_stock_not_sold_daily (product_code, sale_date);

CREATE INDEX ix_mv_stock_not_sold_daily_date
    ON shinde_shoes.mv_stock_not_sold_daily (sale_date);
