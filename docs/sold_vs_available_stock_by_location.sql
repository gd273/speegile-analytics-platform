-- Sold vs Available Stock by location: product code x colour x size (matches the Excel sheet).
-- Source: shinde_shoes.mv_location_stock_sales (migration 072). Run on localhost:5433.
-- Change the number in "days" to change the period (7 / 15 / 30 ...). Days count back from the last sales date.
-- Sold is per product code + colour on the 'ALL SIZES' line (sales data has no exact size);
-- Available stock is per exact size. Optional filter: uncomment the product_code line.

WITH p AS (SELECT 15 AS days),
d AS (
    SELECT m.*,
           (SELECT MAX(sales_up_to) FROM shinde_shoes.mv_location_stock_sales) AS up_to
    FROM   shinde_shoes.mv_location_stock_sales m
)
SELECT d.product_code                                  AS "Prod code",
       d.size                                          AS "Size",
       d.colour                                        AS "Color",
       -- SOLD (last N days)
       COALESCE(SUM(d.sold_qty) FILTER (WHERE d.location = 'GORAI BRANCH'),          0) AS "Sold Gorai",
       COALESCE(SUM(d.sold_qty) FILTER (WHERE d.location = 'LT ROAD BRANCH'),        0) AS "Sold LT Rd",
       COALESCE(SUM(d.sold_qty) FILTER (WHERE d.location = 'SHINDE SHOES (WOMENS)'), 0) AS "Sold Womens",
       COALESCE(SUM(d.sold_qty) FILTER (WHERE d.location = 'MAHARASTRA NAGAR'),      0) AS "Sold MH",
       COALESCE(SUM(d.sold_qty) FILTER (WHERE d.location = 'SHINDE LEGACY'),         0) AS "Sold Legacy",
       -- AVAILABLE STOCK (latest stock)
       COALESCE(SUM(d.stock_qty) FILTER (WHERE d.location = 'GORAI BRANCH'),          0) AS "Stock Gorai",
       COALESCE(SUM(d.stock_qty) FILTER (WHERE d.location = 'LT ROAD BRANCH'),        0) AS "Stock LT Rd",
       COALESCE(SUM(d.stock_qty) FILTER (WHERE d.location = 'SHINDE SHOES (WOMENS)'), 0) AS "Stock Womens",
       COALESCE(SUM(d.stock_qty) FILTER (WHERE d.location = 'MAHARASTRA NAGAR'),      0) AS "Stock MH",
       COALESCE(SUM(d.stock_qty) FILTER (WHERE d.location = 'SHINDE LEGACY'),         0) AS "Stock Legacy"
FROM   d
CROSS JOIN p
WHERE  (   d.row_kind = 'SIZE'                                                    -- stock rows
        OR d.row_kind = 'SALES DAY' AND d.sale_date > d.up_to - p.days)           -- sold rows inside the period
  -- AND d.product_code = '26-03'
GROUP  BY d.product_code, d.colour, d.size, d.size_order
HAVING SUM(d.sold_qty) > 0 OR SUM(d.stock_qty) > 0
ORDER  BY d.product_code, d.colour, d.size_order, d.size;
