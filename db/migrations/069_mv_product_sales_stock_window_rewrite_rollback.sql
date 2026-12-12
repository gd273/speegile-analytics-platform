-- 069 rollback: restore the previous definition
BEGIN;
DROP VIEW IF EXISTS shinde_shoes.v_product_sales_stock_long;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_sales_stock_long;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_sales_stock_window;
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_window AS
 WITH cur AS (
         SELECT (date_trunc('month'::text, (max(mv_sales_detail_enriched."Fulldate"))::timestamp with time zone))::date AS cur_month
           FROM shinde_shoes.mv_sales_detail_enriched
        ), prod AS (
         SELECT pc."ProductCodeKey",
            pc."ProductCodeName" AS product_code,
            pc."ProdDescription" AS product_description,
            sc."SubCategoryName" AS sub_category,
            cat."CategoryName" AS category,
            mode() WITHIN GROUP (ORDER BY b."BrandName") AS brand_name,
            mode() WITHIN GROUP (ORDER BY s."SupplierName") AS supplier_name
           FROM (((((shinde_shoes."DimProductCode" pc
             JOIN shinde_shoes."DimProduct" dp ON ((dp."ProductCodeKey" = pc."ProductCodeKey")))
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON ((sc."SubCategoryKey" = pc."SubCategoryKey")))
             LEFT JOIN shinde_shoes."DimCategory" cat ON ((cat."CategoryKey" = sc."CategoryKey")))
             LEFT JOIN shinde_shoes."DimBrand" b ON ((b."BrandKey" = dp."BrandKey")))
             LEFT JOIN shinde_shoes."DimSupplier" s ON ((s."SupplierKey" = dp."SupplierKey")))
          GROUP BY pc."ProductCodeKey", pc."ProductCodeName", pc."ProdDescription", sc."SubCategoryName", cat."CategoryName"
        ), monthly AS (
         SELECT mv_sales_detail_enriched."ProductCodeName" AS product_code,
            (date_trunc('month'::text, (mv_sales_detail_enriched."Fulldate")::timestamp with time zone))::date AS sale_month,
            sum(mv_sales_detail_enriched."SaleQty") AS qty
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE (mv_sales_detail_enriched."ProductCodeName" IS NOT NULL)
          GROUP BY mv_sales_detail_enriched."ProductCodeName", ((date_trunc('month'::text, (mv_sales_detail_enriched."Fulldate")::timestamp with time zone))::date)
        ), stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            sum(v_stock_current.current_qty) AS stock_qty
           FROM shinde_shoes.v_stock_current
          WHERE (v_stock_current."ProductCode" IS NOT NULL)
          GROUP BY v_stock_current."ProductCode"
        ), offs AS (
         SELECT cur.cur_month,
            o.m_off
           FROM cur,
            generate_series('-1'::integer, 11) o(m_off)
        ), windows AS (
         SELECT w_1.months_selected
           FROM ( VALUES (3), (6), (9), (12)) w_1(months_selected)
        ), rows_all AS (
         SELECT p_1.product_code,
            o.m_off,
            COALESCE(cy.qty, (0)::bigint) AS cy_qty,
            COALESCE(py.qty, (0)::bigint) AS py_qty,
                CASE
                    WHEN (o.m_off = 0) THEN COALESCE(st.stock_qty, (0)::numeric)
                    ELSE (0)::numeric
                END AS stock_qty
           FROM ((((prod p_1
             CROSS JOIN offs o)
             LEFT JOIN monthly cy ON ((((cy.product_code)::text = (p_1.product_code)::text) AND (cy.sale_month = ((o.cur_month - make_interval(months => o.m_off)))::date))))
             LEFT JOIN monthly py ON ((((py.product_code)::text = (p_1.product_code)::text) AND (py.sale_month = ((o.cur_month - make_interval(months => (o.m_off + 12))))::date))))
             LEFT JOIN stock st ON (((st.product_code)::text = (p_1.product_code)::text)))
        )
 SELECT w.months_selected,
    p.product_code,
    p.product_description,
    p.brand_name,
    p.category,
    p.sub_category,
    p.supplier_name,
    r.m_off,
    (( SELECT (cur.cur_month - make_interval(months => r.m_off))
           FROM cur))::date AS month_start,
    r.cy_qty,
    r.py_qty,
    r.stock_qty
   FROM ((rows_all r
     JOIN prod p ON (((p.product_code)::text = (r.product_code)::text)))
     JOIN windows w ON ((r.m_off <= (w.months_selected - 1))))
  WHERE ((r.cy_qty <> 0) OR (r.py_qty <> 0) OR (r.stock_qty <> (0)::numeric))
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
