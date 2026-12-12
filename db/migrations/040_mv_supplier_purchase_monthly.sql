-- 040_mv_supplier_purchase_monthly.sql
-- Dataset "C" for the Supplier 360 "Purchases and Margin" tab. ACTIVE suppliers only (mv_active_suppliers.is_active, see 037).
-- Grain: month x store x supplier. Bought and sold sit side by side, so "bought vs sold" needs no join in Superset.
--   purchase_qty        : qty on purchase bill lines (purchase_fact_detail)
--   purchase_value      : SUM(qty x purchase_rate)
--   purchase_sale_value : SUM(qty x sale_rate) of the same lines (planned selling value)  -> margin = sale_value - purchase_value
--   sold_qty / sold_amount : positive sales / net amount of the same month and store (mv_sales_detail_enriched)
-- Purchases are loaded from Sep 2026 only, so purchase columns are 0 for earlier months; sold columns cover all months.
-- Built on mv_sales_detail_enriched and mv_active_suppliers: refresh after both (see 041).
-- Rollback: 040_mv_supplier_purchase_monthly_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_purchase_monthly AS
WITH pur AS (
    SELECT date_trunc('month', f.bill_date)::date  AS month_start,
           l."locationName"                        AS location_name,
           su."SupplierName"                       AS supplier_name,
           sum(f.qty)                              AS purchase_qty,
           sum(f.qty * f.purchase_rate)            AS purchase_value,
           sum(f.qty * f.sale_rate)                AS purchase_sale_value
    FROM   shinde_shoes.purchase_fact_detail f
    JOIN   shinde_shoes."DimLocation" l  ON l."LocationKey" = f."LocationKey"
    JOIN   shinde_shoes."DimSupplier" su ON su."SupplierKey" = f."SupplierKey"
    GROUP  BY 1, 2, 3
),
sold AS (
    SELECT date_trunc('month', e."Fulldate")::date  AS month_start,
           COALESCE(e."locationName", 'Unknown')    AS location_name,
           e."SupplierName"                         AS supplier_name,
           sum(e."SaleQty")   FILTER (WHERE e."SaleQty" > 0) AS sold_qty,
           sum(e."NetAmount")                                AS sold_amount
    FROM   shinde_shoes.mv_sales_detail_enriched e
    GROUP  BY 1, 2, 3
)
SELECT COALESCE(p.month_start,   s.month_start)    AS month_start,
       COALESCE(p.location_name, s.location_name)  AS location_name,
       COALESCE(p.supplier_name, s.supplier_name)  AS supplier_name,
       COALESCE(p.purchase_qty, 0)         AS purchase_qty,
       COALESCE(p.purchase_value, 0)       AS purchase_value,
       COALESCE(p.purchase_sale_value, 0)  AS purchase_sale_value,
       COALESCE(s.sold_qty, 0)             AS sold_qty,
       COALESCE(s.sold_amount, 0)          AS sold_amount
FROM   pur p
FULL   JOIN sold s ON s.month_start = p.month_start AND s.location_name = p.location_name AND s.supplier_name = p.supplier_name
JOIN   shinde_shoes.mv_active_suppliers a
       ON a.supplier_name = COALESCE(p.supplier_name, s.supplier_name) AND a.is_active;

CREATE UNIQUE INDEX ux_mv_supplier_purchase_monthly
    ON shinde_shoes.mv_supplier_purchase_monthly (month_start, location_name, supplier_name);
