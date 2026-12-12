-- Check mv_stock_sold_by_size (SOLD rows) against the RAW sales tables for ONE date.
-- Raw side reads FactSalesDetail / FactSalesMaster / DimDate / DimProduct / DimSize / DimLocation / ... directly,
-- NOT mv_sales_detail_enriched_full, so it is an independent check. Run on localhost:5433.
-- Change the date in each of the 3 queries (search for DATE '2026-12-01').

-- 1) TOTALS per store: raw vs MV for the date. diff must be 0 on every line.
WITH raw AS (
    SELECT dl."locationName" AS location, SUM(d."SaleQty") AS raw_sold, COUNT(*) AS raw_lines
    FROM   shinde_shoes."FactSalesDetail" d
    JOIN   shinde_shoes."FactSalesMaster" m  ON m."BillNoKey" = d."BillNoKey"
    JOIN   shinde_shoes."DimDate"         dd ON dd."DateKey"  = m."DateFrKey"
    JOIN   shinde_shoes."DimProduct"      p  ON p."SKUKey"    = d."SKUKey"
    LEFT JOIN shinde_shoes."DimLocation"  dl ON dl."LocationKey" = m."LocationFrKey"
    JOIN   shinde_shoes."DimProductCode"  pc ON pc."ProductCodeKey" = p."ProductCodeKey"
    JOIN   shinde_shoes."DimColour"       c  ON c."ColourKey" = p."ColorKey"
    WHERE  dd."Fulldate" = DATE '2026-12-01' AND d."SaleQty" > 0
    GROUP  BY dl."locationName"
),
mv AS (
    SELECT location, SUM(sold_qty) AS mv_sold
    FROM   shinde_shoes.mv_stock_sold_by_size
    WHERE  row_kind = 'SOLD' AND sale_date = DATE '2026-12-01'
    GROUP  BY location
)
SELECT COALESCE(r.location, v.location) AS location,
       r.raw_lines, COALESCE(r.raw_sold, 0) AS raw_sold, COALESCE(v.mv_sold, 0) AS mv_sold,
       COALESCE(v.mv_sold, 0) - COALESCE(r.raw_sold, 0) AS diff
FROM   raw r FULL JOIN mv v ON v.location = r.location
ORDER  BY 1;

-- 2) DETAIL: product code + colour + size + store, raw vs MV. Only the lines that DIFFER come back
--    (no rows = the MV is right for that date). Remove the last WHERE to see every line.
WITH raw0 AS (
    SELECT UPPER(TRIM(pc."ProductCodeName")) AS pk, UPPER(TRIM(c."ColourName")) AS ck,
           UPPER(TRIM(dl."locationName")) AS lk,
           pc."ProductCodeName" AS product_code, c."ColourName" AS colour, dl."locationName" AS location,
           UPPER(TRIM(z."SizeRange")) AS r, UPPER(TRIM(z."SizeName")) AS n, d."SaleQty"
    FROM   shinde_shoes."FactSalesDetail" d
    JOIN   shinde_shoes."FactSalesMaster" m  ON m."BillNoKey" = d."BillNoKey"
    JOIN   shinde_shoes."DimDate"         dd ON dd."DateKey"  = m."DateFrKey"
    JOIN   shinde_shoes."DimProduct"      p  ON p."SKUKey"    = d."SKUKey"
    JOIN   shinde_shoes."DimSize"         z  ON z."SizeKey"   = p."SizeKey"
    LEFT JOIN shinde_shoes."DimLocation"  dl ON dl."LocationKey" = m."LocationFrKey"
    JOIN   shinde_shoes."DimProductCode"  pc ON pc."ProductCodeKey" = p."ProductCodeKey"
    JOIN   shinde_shoes."DimColour"       c  ON c."ColourKey" = p."ColorKey"
    WHERE  dd."Fulldate" = DATE '2026-12-01' AND d."SaleQty" > 0
),
raw1 AS (   -- actual size = whichever of SizeRange / SizeName holds a real size (SizeRange first)
    SELECT x.*,
           (x.r ~ '^[0-9]+(\.[0-9]+)?$' OR x.r ~ '^[0-9]+K$' OR x.r ~ '^[0-9]+/[0-9]+$'
            OR x.r IN ('XXS','XS','S','M','L','XL','XXL','2XL','F/S','FS')) AS r_ok,
           (x.n ~ '^[0-9]+(\.[0-9]+)?$' OR x.n ~ '^[0-9]+K$' OR x.n ~ '^[0-9]+/[0-9]+$'
            OR x.n IN ('XXS','XS','S','M','L','XL','XXL','2XL','F/S','FS')) AS n_ok
    FROM raw0 x
),
raw AS (
    SELECT MAX(product_code) AS product_code, MAX(colour) AS colour, MAX(location) AS location,
           CASE WHEN r_ok THEN r WHEN n_ok THEN n ELSE 'UNKNOWN SIZE' END AS size,
           SUM("SaleQty") AS raw_sold
    FROM   raw1
    GROUP  BY pk, ck, lk, CASE WHEN r_ok THEN r WHEN n_ok THEN n ELSE 'UNKNOWN SIZE' END
),
mv AS (
    SELECT product_code, colour, location, size, SUM(sold_qty) AS mv_sold
    FROM   shinde_shoes.mv_stock_sold_by_size
    WHERE  row_kind = 'SOLD' AND sale_date = DATE '2026-12-01'
    GROUP  BY product_code, colour, location, size
)
SELECT COALESCE(r.product_code, v.product_code) AS product_code,
       COALESCE(r.colour, v.colour)             AS colour,
       COALESCE(r.size, v.size)                 AS size,
       COALESCE(r.location, v.location)         AS location,
       COALESCE(r.raw_sold, 0) AS raw_sold, COALESCE(v.mv_sold, 0) AS mv_sold,
       CASE WHEN r.product_code IS NULL THEN 'ONLY IN MV'
            WHEN v.product_code IS NULL THEN 'ONLY IN RAW' ELSE 'QTY DIFFERENT' END AS problem
FROM   raw r
FULL JOIN mv v ON UPPER(TRIM(v.product_code)) = UPPER(TRIM(r.product_code))
              AND UPPER(TRIM(v.colour))       = UPPER(TRIM(r.colour))
              AND UPPER(TRIM(v.location))     = UPPER(TRIM(r.location))
              AND v.size = r.size
WHERE  COALESCE(r.raw_sold, 0) <> COALESCE(v.mv_sold, 0)
ORDER  BY 1, 2, 3, 4;

-- 3) RAW BILL LINES of the date, to compare by eye with your own sales report / POS (one row per bill line).
SELECT dl."locationName" AS location, m."BillNo", pc."ProductCodeName" AS product_code, c."ColourName" AS colour,
       z."SizeRange" AS size_range_col, z."SizeName" AS size_name_col, d."SaleQty", d."NetAmount"
FROM   shinde_shoes."FactSalesDetail" d
JOIN   shinde_shoes."FactSalesMaster" m  ON m."BillNoKey" = d."BillNoKey"
JOIN   shinde_shoes."DimDate"         dd ON dd."DateKey"  = m."DateFrKey"
JOIN   shinde_shoes."DimProduct"      p  ON p."SKUKey"    = d."SKUKey"
JOIN   shinde_shoes."DimSize"         z  ON z."SizeKey"   = p."SizeKey"
LEFT JOIN shinde_shoes."DimLocation"  dl ON dl."LocationKey" = m."LocationFrKey"
JOIN   shinde_shoes."DimProductCode"  pc ON pc."ProductCodeKey" = p."ProductCodeKey"
JOIN   shinde_shoes."DimColour"       c  ON c."ColourKey" = p."ColorKey"
WHERE  dd."Fulldate" = DATE '2026-12-01' AND d."SaleQty" > 0
ORDER  BY dl."locationName", pc."ProductCodeName", c."ColourName", z."SizeRange";
