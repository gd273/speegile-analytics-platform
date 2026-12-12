-- 026_v_product_sales_stock_long.sql
-- Long (one row per month) form of mv_product_sales_stock_window (024) for a Superset Pivot Table,
-- so each month becomes its own column: Previous Year months (N + the following month), Current Year months (N), then Current Stock.
--   period_type : '1. Previous Year' / '2. Current Year' / '3. Current Stock'  (numbered so the columns sort in that order)
--   month_label : 'YYYY-MM Mon' (sorts chronologically); 'Stock' for the stock column
--   qty         : sold qty of that month, or current stock for the stock column
-- Plain view on the materialized view: nothing extra to refresh.
-- Rollback: 026_v_product_sales_stock_long_rollback.sql

CREATE OR REPLACE VIEW shinde_shoes.v_product_sales_stock_long AS
SELECT months_selected, product_code, product_description, brand_name, category, sub_category, supplier_name,
       '1. Previous Year'::text                                                        AS period_type,
       to_char((month_start - interval '12 months')::date, 'YYYY-MM Mon')              AS month_label,
       py_qty                                                                          AS qty
FROM   shinde_shoes.mv_product_sales_stock_window
WHERE  py_qty <> 0
UNION ALL
SELECT months_selected, product_code, product_description, brand_name, category, sub_category, supplier_name,
       '2. Current Year',
       to_char(month_start, 'YYYY-MM Mon'),
       cy_qty
FROM   shinde_shoes.mv_product_sales_stock_window
WHERE  cy_qty <> 0
UNION ALL
SELECT months_selected, product_code, product_description, brand_name, category, sub_category, supplier_name,
       '3. Current Stock',
       'Stock',
       stock_qty
FROM   shinde_shoes.mv_product_sales_stock_window
WHERE  m_off = 0 AND stock_qty <> 0;
