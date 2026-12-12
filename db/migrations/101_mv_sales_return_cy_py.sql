-- 101_mv_sales_return_cy_py.sql
-- ONE materialized view for the "Sales Return + Sales Analysis" dashboard (return side).
-- It reads mv_sales_return_detail_enriched_full (099) and keeps ONE ROW PER RETURN LINE for the
-- current year (CY) and the previous year (PY) only, so it answers every return KPI:
--   1. Big numbers  YTD PY / YTD CY / % change for Net Amount and Qty
--        -> filter is_ytd = true, then SUM("NetAmount") / SUM("ReturnQty") grouped by year_type
--   2. "Fulldate" is on every row (date filter, time axis)
--   3. Bar chart CY vs PY of return amount and qty
--        -> x = "CalendarMonthName" (sort by "CalendarMonth"), series = year_type, SUM("NetAmount") / SUM("ReturnQty")
--   4. Flat table per salesperson
--        -> raw columns "SalesPersonName", "SaleBillDate", "BillAmount", "SaleBillNo", "ReturnBillNo",
--           "locationName", "ProductCodeName", "SKU"  (no aggregation)
--   5. Cumulative line chart per salesperson
--        -> x = "Fulldate", series = "SalesPersonName", SUM("ReturnQty") / SUM("NetAmount"),
--           Advanced Analytics > Rolling function = cumsum
--   6. Filters: "Fulldate" (date), "locationName", "SalesPersonName"
--   7. Sales details of the sale each return was made against (joined by the return line's SaleBillNoKey,
--      so the dashboard needs no second dataset):
--        "sale_bill_fulldate", "sale_location_name"   date and store of the original sale bill
--        "days_since_sale"                            return date minus sale date
--        "sale_sku_qty", "sale_sku_net_amount"        what that bill sold of THIS SKU (summed if the SKU is on several lines)
--        "sale_bill_qty", "sale_bill_net_amount"      the whole sale bill (repeat on every line of the bill: do not SUM)
--      Sale rows are pre-summed per bill+SKU and per bill, so the join never adds or drops return lines.
--
-- year_type : 'CY' = this calendar year, 'PY' = last calendar year (same rule as the sales YTD view: YearOffset 0 / -1)
-- is_ytd    : true for CY rows up to today and for PY rows up to the same day last year
--             (DayOffset <= 0 for CY, <= -365 for PY, exactly like mv_ytd_samedayspy_...), so CY and PY are comparable.
--             Leave is_ytd out of the filter to compare full months/years.
-- WARNING: "BillAmount" is the amount of the whole return bill and repeats on every line of that bill.
--          Show it only in the flat table; never SUM it. Use "NetAmount" for money totals.
--
-- Reads mv_sales_detail_enriched_full too, so it refreshes after it (see 102).
-- Unique index ("ReturnBillKey", "BillLineNo") lets refresh_all_mvs refresh it CONCURRENTLY.
-- Wiring into refresh_all_mvs is migration 102. Safe to run more than once. Run on the local database (port 5433) first.
-- Rollback: 101_mv_sales_return_cy_py_rollback.sql
BEGIN;

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_sales_return_cy_py;

CREATE MATERIALIZED VIEW shinde_shoes.mv_sales_return_cy_py AS
SELECT
    CASE WHEN r."YearOffset" = 0 THEN 'CY' ELSE 'PY' END::text AS year_type,
    CASE WHEN r."YearOffset" = 0 THEN r."DayOffset" <= 0
         ELSE r."DayOffset" <= -365 END                        AS is_ytd,
    -- date
    r."Fulldate",
    r."CalendarYear",
    r."CalendarMonth",
    r."CalendarMonthName",
    r."CalendarQuarterName",
    -- bill + line
    r."ReturnBillKey",
    r."BillLineNo",
    r."Og_ReturnBillNo"  AS "ReturnBillNo",
    r."Og_SaleBillNo"    AS "SaleBillNo",
    r."SaleBillDate",
    r."BillAmount",                 -- whole bill, repeats per line: do not SUM
    -- measures of the line
    r."NetAmount",
    r."ReturnQty",
    -- store, salesperson, product
    r."LocationKey",
    r."locationName",
    r."SalesPersonKey",
    r."SalesPersonName",
    r."ProductCodeName",
    r."SKU",
    r."BrandName",
    r."CategoryName",
    r."SubCategoryName",
    -- the sale this line was returned against
    r."SaleBillNoKey",
    r.sale_bill_fulldate,
    r.sale_location_name,
    (r."Fulldate" - r.sale_bill_fulldate)  AS days_since_sale,
    ss.sale_sku_qty,
    ss.sale_sku_net_amount,
    sb.sale_bill_qty,
    sb.sale_bill_net_amount
FROM shinde_shoes.mv_sales_return_detail_enriched_full r
LEFT JOIN (SELECT "BillNoKey", "SKUKey",
                  sum("SaleQty")   AS sale_sku_qty,
                  sum("NetAmount") AS sale_sku_net_amount
           FROM shinde_shoes.mv_sales_detail_enriched_full
           GROUP BY "BillNoKey", "SKUKey") ss
       ON ss."BillNoKey" = r."SaleBillNoKey" AND ss."SKUKey" = r."SKUKey"
LEFT JOIN (SELECT "BillNoKey",
                  sum("SaleQty")   AS sale_bill_qty,
                  sum("NetAmount") AS sale_bill_net_amount
           FROM shinde_shoes.mv_sales_detail_enriched_full
           GROUP BY "BillNoKey") sb
       ON sb."BillNoKey" = r."SaleBillNoKey"
WHERE r."YearOffset" IN (0, -1);

CREATE UNIQUE INDEX ux_mv_sales_return_cy_py
    ON shinde_shoes.mv_sales_return_cy_py ("ReturnBillKey", "BillLineNo");
CREATE INDEX ix_mvsrcp_fulldate
    ON shinde_shoes.mv_sales_return_cy_py ("Fulldate");
CREATE INDEX ix_mvsrcp_year_ytd
    ON shinde_shoes.mv_sales_return_cy_py (year_type, is_ytd);
CREATE INDEX ix_mvsrcp_location_salesperson
    ON shinde_shoes.mv_sales_return_cy_py ("LocationKey", "SalesPersonKey");

COMMIT;

-- Checks (after COMMIT)
-- SELECT year_type, is_ytd, count(*), sum("NetAmount"), sum("ReturnQty") FROM shinde_shoes.mv_sales_return_cy_py GROUP BY 1,2 ORDER BY 1,2;
-- SELECT count(*) FROM shinde_shoes.mv_sales_return_cy_py;   -- = lines of 099 with YearOffset 0 or -1
