-- 037_mv_active_suppliers.sql
-- One row per supplier, with an is_active flag. The Supplier 360 / Inventory Health MVs (038-040) keep only active suppliers.
-- A supplier is ACTIVE when, in the last 12 months (ending at the latest sale date):
--   1. it was bought in at least 3 different months  (FactSalesDetail.LastPurDate = when the sold item was last purchased;
--      purchase_fact_detail only holds Sep 2026, so it cannot show how regularly we order), AND
--   2. it sold at least 200 units.
-- Change the two numbers in "rule" below to change the rule, then re-create the view (038-040 follow it on their next refresh).
-- LastPurDate has dates after the last sale date (up to Dec 2026): those are ignored (window ends at the latest sale date).
--   units_12m, products_sold_12m : positive sales in the last 12 months
--   purchase_months_12m          : distinct months of LastPurDate inside the 12 months
--   last_purchase_date           : latest LastPurDate that is not after the latest sale date
--   stock_units                  : current stock (v_stock_current, all stores)
-- Reads mv_sales_detail_enriched: refresh after it (see 041).
-- Rollback: 037_mv_active_suppliers_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_active_suppliers AS
WITH rule AS (
    SELECT 3   AS min_purchase_months,
           200 AS min_units_12m,
           max("Fulldate")                         AS last_day,
           (max("Fulldate") - interval '12 months')::date + 1 AS first_day
    FROM   shinde_shoes.mv_sales_detail_enriched
),
sales AS (
    SELECT COALESCE(e."SupplierName", 'Unknown') AS supplier_name,
           sum(e."SaleQty")                      AS units_12m,
           count(DISTINCT e."ProductCodeName")   AS products_sold_12m,
           max(e."Fulldate")                     AS last_sale_date
    FROM   shinde_shoes.mv_sales_detail_enriched e, rule r
    WHERE  e."SaleQty" > 0 AND e."Fulldate" BETWEEN r.first_day AND r.last_day
    GROUP  BY 1
),
purch AS (
    SELECT COALESCE(su."SupplierName", 'Unknown')            AS supplier_name,
           count(DISTINCT date_trunc('month', f."LastPurDate")) FILTER (WHERE f."LastPurDate" BETWEEN r.first_day AND r.last_day)
                                                             AS purchase_months_12m,
           max(f."LastPurDate") FILTER (WHERE f."LastPurDate" <= r.last_day) AS last_purchase_date
    FROM   shinde_shoes."FactSalesDetail" f
    JOIN   shinde_shoes."DimProduct" dp      ON dp."SKUKey" = f."SKUKey"
    LEFT JOIN shinde_shoes."DimSupplier" su  ON su."SupplierKey" = dp."SupplierKey"
    CROSS  JOIN rule r
    GROUP  BY 1
),
stock AS (
    SELECT COALESCE(su."SupplierName", 'Unknown') AS supplier_name, sum(v.current_qty) AS stock_units
    FROM   shinde_shoes.v_stock_current v
    JOIN   shinde_shoes."DimProduct" dp      ON dp."SKUKey" = v."SKUKey"
    LEFT JOIN shinde_shoes."DimSupplier" su  ON su."SupplierKey" = dp."SupplierKey"
    WHERE  v.current_qty > 0
    GROUP  BY 1
),
names AS (
    SELECT supplier_name FROM sales
    UNION SELECT supplier_name FROM purch
    UNION SELECT supplier_name FROM stock
)
SELECT n.supplier_name,
       COALESCE(s.units_12m, 0)             AS units_12m,
       COALESCE(s.products_sold_12m, 0)     AS products_sold_12m,
       COALESCE(p.purchase_months_12m, 0)   AS purchase_months_12m,
       p.last_purchase_date,
       s.last_sale_date,
       COALESCE(k.stock_units, 0)           AS stock_units,
       (COALESCE(p.purchase_months_12m, 0) >= r.min_purchase_months
        AND COALESCE(s.units_12m, 0)       >= r.min_units_12m)   AS is_active
FROM   names n
CROSS  JOIN rule r
LEFT   JOIN sales s ON s.supplier_name = n.supplier_name
LEFT   JOIN purch p ON p.supplier_name = n.supplier_name
LEFT   JOIN stock k ON k.supplier_name = n.supplier_name;

CREATE UNIQUE INDEX ux_mv_active_suppliers
    ON shinde_shoes.mv_active_suppliers (supplier_name);
