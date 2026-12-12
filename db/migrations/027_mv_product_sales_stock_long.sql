-- 027_mv_product_sales_stock_long.sql
-- Materialized copy of v_product_sales_stock_long (026): the pivot table reads stored rows instead of
-- re-running the UNION on every dashboard load. Same columns, same rows.
--   period_type : '1. Previous Year' / '2. Current Year' / '3. Current Stock'
--   month_label : 'YYYY-MM Mon' (sorts chronologically); 'Stock' for the stock column
--   qty         : sold qty of that month, or current stock for the stock column
-- Built on mv_product_sales_stock_window (024): refresh after it (see 028).
-- v_product_sales_stock_long stays until the Superset dataset is pointed at this view.
-- Rollback: 027_mv_product_sales_stock_long_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_long AS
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

CREATE UNIQUE INDEX ux_mv_product_sales_stock_long
    ON shinde_shoes.mv_product_sales_stock_long (months_selected, product_code, period_type, month_label);

-- Superset filters on months_selected and then reads by product.
CREATE INDEX ix_mv_product_sales_stock_long_months
    ON shinde_shoes.mv_product_sales_stock_long (months_selected);
