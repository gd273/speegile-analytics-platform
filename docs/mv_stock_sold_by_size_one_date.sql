-- Sold for ONE date from mv_stock_sold_by_size, to compare with your Excel. Change the date in both queries.

-- 1) One row per product code + colour + size + store (sorted like the chart)
SELECT sale_date, location, product_code, colour, size, size_range, SUM(sold_qty) AS sold_qty
FROM   shinde_shoes.mv_stock_sold_by_size
WHERE  row_kind = 'SOLD'
  AND  sale_date = DATE '2026-12-01'
GROUP  BY sale_date, location, product_code, colour, size, size_range, size_order
ORDER  BY location, product_code, colour, size_order, size;

-- 2) Same date, one column per store (like the chart's Sold block), with a total column
SELECT product_code, colour, size, size_range,
       SUM(sold_qty) FILTER (WHERE location = 'GORAI BRANCH')          AS "Gorai",
       SUM(sold_qty) FILTER (WHERE location = 'LT ROAD BRANCH')        AS "LT Rd",
       SUM(sold_qty) FILTER (WHERE location = 'SHINDE SHOES (WOMENS)') AS "Womens",
       SUM(sold_qty) FILTER (WHERE location = 'MAHARASTRA NAGAR')      AS "MH",
       SUM(sold_qty) FILTER (WHERE location = 'SHINDE LEGACY')         AS "Legacy",
       SUM(sold_qty)                                                   AS "Total"
FROM   shinde_shoes.mv_stock_sold_by_size
WHERE  row_kind = 'SOLD'
  AND  sale_date = DATE '2026-12-01'
GROUP  BY product_code, colour, size, size_range, size_order
ORDER  BY product_code, colour, size_order, size;
