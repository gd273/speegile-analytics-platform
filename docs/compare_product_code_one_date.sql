-- Product code in the DATABASE vs the product code in your RAW file, for ONE date. Read-only. Run on localhost:5433.
-- One row per bill line. Match it to your Excel by BillNo + SKU. The SKU never changes, so it is the safe key.
-- file_* columns come from the last sales upload still held in shinde_shoes."stg-2" (only the latest upload is kept,
-- so they are filled only while this date is the latest upload; older dates show the database values only).
-- Change the date (2 places not needed: one place below).
WITH p AS (SELECT DATE '2026-12-01' AS d)
SELECT dl."locationName"        AS store,
       m."BillNo",
       dp."SKU",
       pc."ProductCodeName"     AS db_product_code,
       s."ProductCode"          AS file_product_code,
       CASE WHEN s."ProductCode" IS NULL THEN 'no raw row'
            WHEN UPPER(TRIM(s."ProductCode")) = UPPER(TRIM(pc."ProductCodeName")) THEN 'same'
            ELSE 'DIFFERENT' END AS code_check,
       c."ColourName"           AS db_colour,
       s."ColorDesc"            AS file_colour,
       d."SaleQty"              AS qty,
       z."SizeName"             AS db_size_name,
       z."SizeRange"            AS db_size_range,
       s."Size"                 AS file_size,
       s."SizeRange"            AS file_size_range
FROM   p
JOIN   shinde_shoes."DimDate"         dd ON dd."Fulldate" = p.d
JOIN   shinde_shoes."FactSalesMaster" m  ON m."DateFrKey" = dd."DateKey"
JOIN   shinde_shoes."FactSalesDetail" d  ON d."BillNoKey" = m."BillNoKey" AND d."SaleQty" > 0
JOIN   shinde_shoes."DimProduct"      dp ON dp."SKUKey"   = d."SKUKey"
JOIN   shinde_shoes."DimProductCode"  pc ON pc."ProductCodeKey" = dp."ProductCodeKey"
JOIN   shinde_shoes."DimColour"       c  ON c."ColourKey" = dp."ColorKey"
JOIN   shinde_shoes."DimSize"         z  ON z."SizeKey"   = dp."SizeKey"
LEFT JOIN shinde_shoes."DimLocation"  dl ON dl."LocationKey" = m."LocationFrKey"
LEFT JOIN shinde_shoes."stg-2"        s  ON s."SKU"::text = dp."SKU"::text AND s."BillNo"::text = m."BillNo"::text
ORDER  BY (CASE WHEN s."ProductCode" IS NOT NULL
                 AND UPPER(TRIM(s."ProductCode")) <> UPPER(TRIM(pc."ProductCodeName")) THEN 0 ELSE 1 END),
          dl."locationName", m."BillNo", pc."ProductCodeName";
