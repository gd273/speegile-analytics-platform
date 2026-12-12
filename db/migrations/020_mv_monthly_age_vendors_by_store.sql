-- 020_mv_monthly_age_vendors_by_store.sql
-- Same two KPIs as mv_monthly_age_vendors (019) but one row per month AND store, for the per-store charts.
--   avg_item_age_days = quantity-weighted average of DisplayStockDays
--   unique_vendors    = distinct SupplierName sold in that store that month
-- Do not sum or average these rows across stores: use mv_monthly_age_vendors for the all-store numbers.
-- Built on mv_sales_detail_enriched, so it refreshes after it (add it to refresh_all_mvs after
-- 'mv_monthly_age_vendors').
-- Rollback: 020_mv_monthly_age_vendors_by_store_rollback.sql

CREATE MATERIALIZED VIEW shinde_shoes.mv_monthly_age_vendors_by_store AS
SELECT make_date("CalendarYear"::int, "CalendarMonth"::int, 1)            AS month_start_date,
       "CalendarYear"                                                     AS calendar_year,
       "CalendarMonth"                                                    AS calendar_month,
       min("CalendarMonthName")                                           AS calendar_month_name,
       "locationName"                                                     AS location_name,
       sum("SaleQty")                                                     AS items_sold,
       round(sum("DisplayStockDays" * "SaleQty")::numeric / sum("SaleQty"), 1) AS avg_item_age_days,
       count(DISTINCT "SupplierName")                                     AS unique_vendors
FROM   shinde_shoes.mv_sales_detail_enriched
WHERE  "SaleQty" > 0
GROUP  BY "CalendarYear", "CalendarMonth", "locationName";

CREATE UNIQUE INDEX ux_mv_monthly_age_vendors_by_store
    ON shinde_shoes.mv_monthly_age_vendors_by_store (month_start_date, location_name);
