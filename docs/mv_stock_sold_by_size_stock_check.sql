-- STOCK check for mv_stock_sold_by_size. Run on localhost:5433. Read-only.
-- Stock is one snapshot (the latest stock upload), not per date: see stock_as_of in the MV.
-- Raw side = shinde_shoes.stg_stock_2 (the raw stock upload rows, column "Product" = product code, "BranchName" = store)
-- for the SAME load_id as the stock the MV shows.

-- 1) The stock the MV shows: which upload, as of when
SELECT MAX(stock_as_of) AS stock_as_of, COUNT(*) AS stock_rows, SUM(stock_qty) AS stock_pieces
FROM   shinde_shoes.mv_stock_sold_by_size
WHERE  row_kind = 'STOCK';

-- 2) TOTALS per store: raw upload vs MV. diff must be 0 on every line.
WITH lid AS (SELECT DISTINCT load_id FROM shinde_shoes.stock_fact_by_size WHERE latest_flag),
raw AS (
    SELECT UPPER(TRIM(s."BranchName")) AS store, SUM(s."Qty") AS raw_qty, COUNT(*) AS raw_lines
    FROM   shinde_shoes.stg_stock_2 s JOIN lid ON lid.load_id = s.load_id
    GROUP  BY 1
),
mv AS (
    SELECT UPPER(TRIM(location)) AS store, SUM(stock_qty) AS mv_qty
    FROM   shinde_shoes.mv_stock_sold_by_size WHERE row_kind = 'STOCK' GROUP BY 1
)
SELECT COALESCE(r.store, m.store) AS store, r.raw_lines, r.raw_qty, m.mv_qty,
       COALESCE(m.mv_qty, 0) - COALESCE(r.raw_qty, 0) AS diff
FROM   raw r FULL JOIN mv m ON m.store = r.store
ORDER  BY 1;

-- 3) DETAIL: product code + colour + size + store, raw vs MV. Only the lines that DIFFER come back
--    (no rows = the MV stock is right). Remove the last WHERE to see every line.
WITH lid AS (SELECT DISTINCT load_id FROM shinde_shoes.stock_fact_by_size WHERE latest_flag),
raw AS (
    SELECT UPPER(TRIM(s."Product")) AS pk, UPPER(TRIM(s."ColorDesc")) AS ck, UPPER(TRIM(s."Size")) AS sz,
           UPPER(TRIM(s."BranchName")) AS lk,
           MAX(s."Product") AS product_code, MAX(s."ColorDesc") AS colour, MAX(s."BranchName") AS store,
           SUM(s."Qty") AS raw_qty
    FROM   shinde_shoes.stg_stock_2 s JOIN lid ON lid.load_id = s.load_id
    GROUP  BY 1, 2, 3, 4
),
mv AS (
    SELECT UPPER(TRIM(product_code)) AS pk, UPPER(TRIM(colour)) AS ck, UPPER(TRIM(size)) AS sz,
           UPPER(TRIM(location)) AS lk,
           MAX(product_code) AS product_code, MAX(colour) AS colour, MAX(location) AS store,
           SUM(stock_qty) AS mv_qty
    FROM   shinde_shoes.mv_stock_sold_by_size WHERE row_kind = 'STOCK'
    GROUP  BY 1, 2, 3, 4
)
SELECT COALESCE(r.product_code, m.product_code) AS product_code,
       COALESCE(r.colour, m.colour)              AS colour,
       COALESCE(r.sz, m.sz)                      AS size,
       COALESCE(r.store, m.store)                AS store,
       COALESCE(r.raw_qty, 0) AS raw_qty, COALESCE(m.mv_qty, 0) AS mv_qty,
       CASE WHEN r.pk IS NULL THEN 'ONLY IN MV' WHEN m.pk IS NULL THEN 'ONLY IN RAW' ELSE 'QTY DIFFERENT' END AS problem
FROM   raw r
FULL JOIN mv m ON m.pk = r.pk AND m.ck = r.ck AND m.sz = r.sz AND m.lk = r.lk
WHERE  COALESCE(r.raw_qty, 0) <> COALESCE(m.mv_qty, 0)
ORDER  BY 1, 2, 3, 4;

-- 4) The MV stock as a list to compare with your Excel stock file: one column per store
SELECT product_code, colour, size, size_range,
       SUM(stock_qty) FILTER (WHERE location = 'GORAI BRANCH')          AS "Gorai",
       SUM(stock_qty) FILTER (WHERE location = 'LT ROAD BRANCH')        AS "LT Rd",
       SUM(stock_qty) FILTER (WHERE location = 'SHINDE SHOES (WOMENS)') AS "Womens",
       SUM(stock_qty) FILTER (WHERE location = 'MAHARASTRA NAGAR')      AS "MH",
       SUM(stock_qty) FILTER (WHERE location = 'SHINDE LEGACY')         AS "Legacy",
       SUM(stock_qty)                                                   AS "Total"
FROM   shinde_shoes.mv_stock_sold_by_size
WHERE  row_kind = 'STOCK'
GROUP  BY product_code, colour, size, size_range, size_order
ORDER  BY product_code, colour, size_order, size;
