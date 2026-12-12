-- 024_mv_product_sales_stock_window.sql
-- Dataset for the "Product wise Sales & Stock" dashboard.
-- One row per: months_selected (3/6/9/12) x product code x m_off (month offset).
--   m_off = months between the month and the current month (current month = month of the latest sale date).
--   cy_qty  : qty sold in the current-year month  (current month - m_off)
--   py_qty  : qty sold in the same month one year earlier, shifted so it lines up on m_off
--             (so PY covers m_off -1 .. N-1 = the N months plus the following month; CY has no data at -1)
--   stock_qty: current stock (v_stock_current, all stores), carried on the m_off = 0 row only,
--              so SUM(stock_qty) is never double counted.
-- Window rule: a row belongs to months_selected = N when m_off <= N-1. Filter the dashboard on months_selected (default 3).
-- Qty is net of returns (SUM of SaleQty). Brand / supplier = the most frequent one among the product code's SKUs.
-- Built on mv_sales_detail_enriched: refresh after it. Stock refreshes with the same refresh (reads v_stock_current).
-- Rollback: 024_mv_product_sales_stock_window_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_window AS
WITH cur AS (
    SELECT date_trunc('month', max("Fulldate"))::date AS cur_month
    FROM   shinde_shoes.mv_sales_detail_enriched
),
prod AS (
    SELECT pc."ProductCodeKey",
           pc."ProductCodeName"                                           AS product_code,
           pc."ProdDescription"                                           AS product_description,
           sc."SubCategoryName"                                           AS sub_category,
           cat."CategoryName"                                             AS category,
           mode() WITHIN GROUP (ORDER BY b."BrandName")                   AS brand_name,
           mode() WITHIN GROUP (ORDER BY s."SupplierName")                AS supplier_name
    FROM   shinde_shoes."DimProductCode" pc
    JOIN   shinde_shoes."DimProduct" dp         ON dp."ProductCodeKey" = pc."ProductCodeKey"
    LEFT JOIN shinde_shoes."DimSubCategory" sc  ON sc."SubCategoryKey" = pc."SubCategoryKey"
    LEFT JOIN shinde_shoes."DimCategory" cat    ON cat."CategoryKey"   = sc."CategoryKey"
    LEFT JOIN shinde_shoes."DimBrand" b         ON b."BrandKey"        = dp."BrandKey"
    LEFT JOIN shinde_shoes."DimSupplier" s      ON s."SupplierKey"     = dp."SupplierKey"
    GROUP  BY pc."ProductCodeKey", pc."ProductCodeName", pc."ProdDescription", sc."SubCategoryName", cat."CategoryName"
),
monthly AS (
    SELECT "ProductCodeName"                      AS product_code,
           date_trunc('month', "Fulldate")::date  AS sale_month,
           sum("SaleQty")                         AS qty
    FROM   shinde_shoes.mv_sales_detail_enriched
    WHERE  "ProductCodeName" IS NOT NULL
    GROUP  BY 1, 2
),
stock AS (
    SELECT "ProductCode" AS product_code, sum(current_qty) AS stock_qty
    FROM   shinde_shoes.v_stock_current
    WHERE  "ProductCode" IS NOT NULL
    GROUP  BY 1
),
offs AS (
    SELECT cur.cur_month, o.m_off
    FROM   cur, generate_series(-1, 11) AS o(m_off)
),
windows AS (
    SELECT w.months_selected
    FROM   (VALUES (3), (6), (9), (12)) AS w(months_selected)
),
rows_all AS (
    SELECT p.product_code, o.m_off,
           COALESCE(cy.qty, 0) AS cy_qty,
           COALESCE(py.qty, 0) AS py_qty,
           CASE WHEN o.m_off = 0 THEN COALESCE(st.stock_qty, 0) ELSE 0 END AS stock_qty
    FROM   prod p
    CROSS  JOIN offs o
    LEFT   JOIN monthly cy ON cy.product_code = p.product_code
                          AND cy.sale_month = (o.cur_month - make_interval(months => o.m_off))::date
    LEFT   JOIN monthly py ON py.product_code = p.product_code
                          AND py.sale_month = (o.cur_month - make_interval(months => o.m_off + 12))::date
    LEFT   JOIN stock st   ON st.product_code = p.product_code
)
SELECT w.months_selected,
       p.product_code,
       p.product_description,
       p.brand_name,
       p.category,
       p.sub_category,
       p.supplier_name,
       r.m_off,
       (SELECT cur_month - make_interval(months => r.m_off) FROM cur)::date AS month_start,
       r.cy_qty,
       r.py_qty,
       r.stock_qty
FROM   rows_all r
JOIN   prod p    ON p.product_code = r.product_code
JOIN   windows w ON r.m_off <= w.months_selected - 1
WHERE  r.cy_qty <> 0 OR r.py_qty <> 0 OR r.stock_qty <> 0;

CREATE UNIQUE INDEX ux_mv_product_sales_stock_window
    ON shinde_shoes.mv_product_sales_stock_window (months_selected, product_code, m_off);
