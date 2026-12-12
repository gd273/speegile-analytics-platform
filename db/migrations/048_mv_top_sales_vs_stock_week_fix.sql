-- 048_mv_top_sales_vs_stock_week_fix.sql
-- Fix for 043: the query only read sales from the 1st of the anchor month, so when the anchor week started in the
-- previous month (e.g. anchor Fri 2 Oct, week starts Mon 28 Sep) week_qty lost the days before the 1st.
-- It now reads from the earlier of the week start and the month start. month_qty / yesterday_qty are unchanged
-- (their FILTERs still start at the 1st / the anchor date). Same columns and index as 043.
-- A materialized view cannot be altered, so it is dropped and rebuilt.
-- Rollback: 048_mv_top_sales_vs_stock_week_fix_rollback.sql
-- Run on localhost:5433 only.

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_top_sales_vs_stock;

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
      AND  e."Fulldate" >= least(date_trunc('week', c.anchor_date), date_trunc('month', c.anchor_date))::date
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
