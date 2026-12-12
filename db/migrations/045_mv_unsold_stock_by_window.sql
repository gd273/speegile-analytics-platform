-- 045_mv_unsold_stock_by_window.sql
-- Physical dataset for the "Unsold Stock" dashboard (both tabs): products that have stock and did NOT sell
-- in the last N days. One row per (window_days, product), so the dashboard just filters window_days.
--   window_days       : 7, 15, 30, 60, 90, 180 or 365 (days counted back from anchor_date, inclusive)
--   anchor_date       : latest sale date in the data
--   stock_qty         : current stock (all stores)
--   stock_age_days    : qty-weighted age of the current stock (from mv_stock_not_sold_daily, see 042)
--   last_sale_date    : NULL = never sold
--   days_since_last_sale : anchor_date - last_sale_date (NULL = never sold)
-- Unsold in window N = never sold, or last_sale_date < anchor_date - (N - 1).
-- Supplier summary chart: group by supplier_name; qty = SUM(stock_qty);
--   weighted days = SUM(stock_age_days * stock_qty) / NULLIF(SUM(stock_qty), 0)
-- Reads mv_stock_not_sold_daily: refresh after it (see 046).
-- Rollback: 045_mv_unsold_stock_by_window_rollback.sql
-- Run on localhost:5433 only.

CREATE MATERIALIZED VIEW shinde_shoes.mv_unsold_stock_by_window AS
WITH base AS (
    SELECT product_code,
           max(product_description) AS product_description,
           max(brand_name)          AS brand_name,
           max(supplier_name)       AS supplier_name,
           max(category)            AS category,
           max(stock_qty)           AS stock_qty,
           max(stock_age_days)      AS stock_age_days,
           max(last_sale_date)      AS last_sale_date,
           max(sale_date)           AS anchor_date
    FROM   shinde_shoes.mv_stock_not_sold_daily
    GROUP  BY product_code
)
SELECT w.window_days,
       b.product_code,
       b.product_description,
       b.brand_name,
       b.supplier_name,
       b.category,
       b.stock_qty,
       b.stock_age_days,
       b.last_sale_date,
       b.anchor_date,
       (b.anchor_date - b.last_sale_date) AS days_since_last_sale
FROM   base b
CROSS  JOIN (VALUES (7), (15), (30), (60), (90), (180), (365)) AS w(window_days)
WHERE  b.last_sale_date IS NULL
   OR  b.last_sale_date < b.anchor_date - (w.window_days - 1);

CREATE UNIQUE INDEX ux_mv_unsold_stock_by_window
    ON shinde_shoes.mv_unsold_stock_by_window (window_days, product_code);
