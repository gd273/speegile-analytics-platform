-- 069: rewrite mv_product_sales_stock_window (same output, less work). Run as the owner of the views.
BEGIN;
DROP VIEW IF EXISTS shinde_shoes.v_product_sales_stock_long;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_sales_stock_long;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_sales_stock_window;
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_window AS
WITH cur AS (
    SELECT date_trunc('month', max("Fulldate"))::date AS cur_month
    FROM shinde_shoes.mv_sales_detail_enriched
), pmode AS (
    SELECT dp."ProductCodeKey",
           mode() WITHIN GROUP (ORDER BY b."BrandName")    AS brand_name,
           mode() WITHIN GROUP (ORDER BY s."SupplierName") AS supplier_name
    FROM shinde_shoes."DimProduct" dp
    LEFT JOIN shinde_shoes."DimBrand"    b ON b."BrandKey"    = dp."BrandKey"
    LEFT JOIN shinde_shoes."DimSupplier" s ON s."SupplierKey" = dp."SupplierKey"
    GROUP BY dp."ProductCodeKey"
), prod AS (
    SELECT pc."ProductCodeName" AS product_code,
           pc."ProdDescription" AS product_description,
           sc."SubCategoryName" AS sub_category,
           cat."CategoryName"   AS category,
           pm.brand_name, pm.supplier_name
    FROM shinde_shoes."DimProductCode" pc
    JOIN pmode pm ON pm."ProductCodeKey" = pc."ProductCodeKey"
    LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
    LEFT JOIN shinde_shoes."DimCategory"   cat ON cat."CategoryKey"   = sc."CategoryKey"
), monthly AS (
    SELECT "ProductCodeName" AS product_code,
           date_trunc('month', "Fulldate")::date AS sale_month,
           sum("SaleQty") AS qty
    FROM shinde_shoes.mv_sales_detail_enriched
    WHERE "ProductCodeName" IS NOT NULL
    GROUP BY "ProductCodeName", date_trunc('month', "Fulldate")::date
), stock AS (
    SELECT "ProductCode" AS product_code, sum(current_qty) AS stock_qty
    FROM shinde_shoes.v_stock_current
    WHERE "ProductCode" IS NOT NULL
    GROUP BY "ProductCode"
), offs AS (
    SELECT o.m_off,
           (cur.cur_month - make_interval(months => o.m_off))::date        AS month_start,
           (cur.cur_month - make_interval(months => o.m_off + 12))::date   AS py_month
    FROM cur, generate_series(-1, 11) o(m_off)
), rows_all AS (
    SELECT p.product_code, p.product_description, p.brand_name, p.category,
           p.sub_category, p.supplier_name,
           o.m_off, o.month_start,
           COALESCE(cy.qty, 0::bigint) AS cy_qty,
           COALESCE(py.qty, 0::bigint) AS py_qty,
           CASE WHEN o.m_off = 0 THEN COALESCE(st.stock_qty, 0::numeric) ELSE 0::numeric END AS stock_qty
    FROM prod p
    CROSS JOIN offs o
    LEFT JOIN monthly cy ON cy.product_code::text = p.product_code::text AND cy.sale_month = o.month_start
    LEFT JOIN monthly py ON py.product_code::text = p.product_code::text AND py.sale_month = o.py_month
    LEFT JOIN stock   st ON st.product_code::text = p.product_code::text
)
SELECT w.months_selected,
       r.product_code, r.product_description, r.brand_name, r.category,
       r.sub_category, r.supplier_name,
       r.m_off, r.month_start, r.cy_qty, r.py_qty, r.stock_qty
FROM rows_all r
JOIN (VALUES (3),(6),(9),(12)) w(months_selected) ON r.m_off <= w.months_selected - 1
WHERE r.cy_qty <> 0 OR r.py_qty <> 0 OR r.stock_qty <> 0
;
CREATE UNIQUE INDEX ux_mv_product_sales_stock_window ON shinde_shoes.mv_product_sales_stock_window (months_selected, product_code, m_off);
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_long AS
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '1. Previous Year'::text AS period_type,
    to_char((((mv_product_sales_stock_window.month_start - '1 year'::interval))::date)::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.py_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE (mv_product_sales_stock_window.py_qty <> 0)
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '2. Current Year'::text AS period_type,
    to_char((mv_product_sales_stock_window.month_start)::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.cy_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE (mv_product_sales_stock_window.cy_qty <> 0)
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '3. Current Stock'::text AS period_type,
    'Stock'::text AS month_label,
    mv_product_sales_stock_window.stock_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE ((mv_product_sales_stock_window.m_off = 0) AND (mv_product_sales_stock_window.stock_qty <> (0)::numeric))
;
CREATE INDEX ix_mv_product_sales_stock_long_months ON shinde_shoes.mv_product_sales_stock_long (months_selected);
CREATE UNIQUE INDEX ux_mv_product_sales_stock_long ON shinde_shoes.mv_product_sales_stock_long (months_selected, product_code, period_type, month_label);
CREATE VIEW shinde_shoes.v_product_sales_stock_long AS  SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '1. Previous Year'::text AS period_type,
    to_char((((mv_product_sales_stock_window.month_start - '1 year'::interval))::date)::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.py_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE (mv_product_sales_stock_window.py_qty <> 0)
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '2. Current Year'::text AS period_type,
    to_char((mv_product_sales_stock_window.month_start)::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.cy_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE (mv_product_sales_stock_window.cy_qty <> 0)
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '3. Current Stock'::text AS period_type,
    'Stock'::text AS month_label,
    mv_product_sales_stock_window.stock_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE ((mv_product_sales_stock_window.m_off = 0) AND (mv_product_sales_stock_window.stock_qty <> (0)::numeric));
COMMIT;
