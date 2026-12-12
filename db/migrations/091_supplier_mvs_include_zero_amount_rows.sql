-- 091_supplier_mvs_include_zero_amount_rows.sql
-- Removes the NetAmount > 0 filter from mv_supplier_full_performance and mv_supplier_daily_performance_full.
-- Why: with it, rows that have a quantity but a zero (or tiny negative) NetAmount -- free items, 100% discounts,
-- rounding -- were left out, so the supplier quantity was lower than the raw sales file (Excel pivot). Now only
-- SaleQty > 0 (and DateKey > 0, SupplierName not null) is kept; returns (negative quantity) are still left out.
-- Effect: total_qty_all_time / daily_qty rise by the zero-amount pieces; amounts change by a few rupees at most;
-- ranks, ratios and the ABC categories are recalculated from the new totals.
-- A materialized view's query cannot be changed in place, so they are dropped and rebuilt with the same columns, indexes
-- and owner. mv_supplier_monthly_trend_full reads mv_supplier_full_performance, so it is dropped first and rebuilt
-- unchanged (same definition, same index). Nothing else depends on these three views. Superset datasets keep working
-- (same names and columns); clear the Superset data cache afterwards so cached results are not shown.
-- refresh_all_mvs is not changed (the order already refreshes the performance views before the trend view).
-- Previous definitions: db/backups/before_091/. Rollback: 091_supplier_mvs_include_zero_amount_rows_rollback.sql
-- Run on localhost:5433 only.

BEGIN;

DO $$
BEGIN
    IF to_regclass('shinde_shoes.mv_sales_detail_enriched_full') IS NULL THEN
        RAISE EXCEPTION '091: shinde_shoes.mv_sales_detail_enriched_full does not exist.';
    END IF;
    IF to_regclass('shinde_shoes.mv_supplier_full_performance') IS NULL
       OR to_regclass('shinde_shoes.mv_supplier_monthly_trend_full') IS NULL
       OR to_regclass('shinde_shoes.mv_supplier_daily_performance_full') IS NULL THEN
        RAISE EXCEPTION '091: expected the three supplier views (run 090 first) -- stopping.';
    END IF;
END $$;

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_supplier_monthly_trend_full;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_supplier_daily_performance_full;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_supplier_full_performance;

CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_full_performance AS
WITH supplier_agg AS (
         SELECT e."SupplierName" AS supplier_name,
            sum(e."SaleQty") AS total_qty_all_time,
            sum(e."NetAmount") AS total_amount_all_time
           FROM shinde_shoes.mv_sales_detail_enriched_full e
          WHERE ((e."DateKey" > 0) AND (e."SaleQty" > 0) AND (e."SupplierName" IS NOT NULL))
          GROUP BY e."SupplierName"
        ), final AS (
         SELECT supplier_agg.supplier_name,
            supplier_agg.total_qty_all_time,
            supplier_agg.total_amount_all_time,
                CASE
                    WHEN (supplier_agg.total_qty_all_time > 0) THEN (supplier_agg.total_amount_all_time / (supplier_agg.total_qty_all_time)::numeric)
                    ELSE (0)::numeric
                END AS avg_selling_price,
            ((supplier_agg.total_qty_all_time)::numeric / NULLIF(sum(supplier_agg.total_qty_all_time) OVER (), (0)::numeric)) AS qty_contribution_ratio,
            (supplier_agg.total_amount_all_time / NULLIF(sum(supplier_agg.total_amount_all_time) OVER (), (0)::numeric)) AS amount_contribution_ratio,
            rank() OVER (ORDER BY supplier_agg.total_qty_all_time DESC) AS supplier_rank_qty,
            rank() OVER (ORDER BY supplier_agg.total_amount_all_time DESC) AS supplier_rank_amount,
            (sum(supplier_agg.total_qty_all_time) OVER (ORDER BY supplier_agg.total_qty_all_time DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) / NULLIF(sum(supplier_agg.total_qty_all_time) OVER (), (0)::numeric)) AS cumulative_qty_ratio,
            (sum(supplier_agg.total_amount_all_time) OVER (ORDER BY supplier_agg.total_amount_all_time DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) / NULLIF(sum(supplier_agg.total_amount_all_time) OVER (), (0)::numeric)) AS cumulative_amount_ratio
           FROM supplier_agg
        )
 SELECT final.supplier_name,
    final.total_qty_all_time,
    final.total_amount_all_time,
    final.avg_selling_price,
    final.qty_contribution_ratio,
    final.amount_contribution_ratio,
    final.supplier_rank_qty,
    final.supplier_rank_amount,
    final.cumulative_qty_ratio,
    final.cumulative_amount_ratio,
        CASE
            WHEN (final.cumulative_qty_ratio <= 0.80) THEN 'A'::text
            WHEN (final.cumulative_qty_ratio <= 0.95) THEN 'B'::text
            ELSE 'C'::text
        END AS abc_category_qty,
        CASE
            WHEN (final.cumulative_amount_ratio <= 0.80) THEN 'A'::text
            WHEN (final.cumulative_amount_ratio <= 0.95) THEN 'B'::text
            ELSE 'C'::text
        END AS abc_category_amount,
        CASE
            WHEN (final.cumulative_qty_ratio <= 0.80) THEN 1
            WHEN (final.cumulative_qty_ratio <= 0.95) THEN 2
            ELSE 3
        END AS abc_category_qty_order,
        CASE
            WHEN (final.cumulative_amount_ratio <= 0.80) THEN 1
            WHEN (final.cumulative_amount_ratio <= 0.95) THEN 2
            ELSE 3
        END AS abc_category_amount_order
   FROM final
WITH DATA;
ALTER TABLE shinde_shoes.mv_supplier_full_performance OWNER TO postgres;
CREATE UNIQUE INDEX ux_mv_supplier_full_performance ON shinde_shoes.mv_supplier_full_performance USING btree (supplier_name);

CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_daily_performance_full AS
WITH supplier_agg AS (
         SELECT e."SupplierName" AS supplier_name,
            sum(e."SaleQty") AS total_qty_all_time,
            sum(e."NetAmount") AS total_amount_all_time
           FROM shinde_shoes.mv_sales_detail_enriched_full e
          WHERE ((e."DateKey" > 0) AND (e."SaleQty" > 0) AND (e."SupplierName" IS NOT NULL))
          GROUP BY e."SupplierName"
        ), final AS (
         SELECT supplier_agg.supplier_name,
            supplier_agg.total_qty_all_time,
            supplier_agg.total_amount_all_time,
                CASE
                    WHEN (supplier_agg.total_qty_all_time > 0) THEN (supplier_agg.total_amount_all_time / (supplier_agg.total_qty_all_time)::numeric)
                    ELSE (0)::numeric
                END AS avg_selling_price,
            ((supplier_agg.total_qty_all_time)::numeric / NULLIF(sum(supplier_agg.total_qty_all_time) OVER (), (0)::numeric)) AS qty_contribution_ratio,
            (supplier_agg.total_amount_all_time / NULLIF(sum(supplier_agg.total_amount_all_time) OVER (), (0)::numeric)) AS amount_contribution_ratio,
            rank() OVER (ORDER BY supplier_agg.total_qty_all_time DESC) AS supplier_rank_qty,
            rank() OVER (ORDER BY supplier_agg.total_amount_all_time DESC) AS supplier_rank_amount,
            (sum(supplier_agg.total_qty_all_time) OVER (ORDER BY supplier_agg.total_qty_all_time DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) / NULLIF(sum(supplier_agg.total_qty_all_time) OVER (), (0)::numeric)) AS cumulative_qty_ratio,
            (sum(supplier_agg.total_amount_all_time) OVER (ORDER BY supplier_agg.total_amount_all_time DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) / NULLIF(sum(supplier_agg.total_amount_all_time) OVER (), (0)::numeric)) AS cumulative_amount_ratio
           FROM supplier_agg
        ), daily AS (
         SELECT e."SupplierName" AS supplier_name,
            e."Fulldate" AS sale_date,
            sum(e."SaleQty") AS daily_qty,
            sum(e."NetAmount") AS daily_amount
           FROM shinde_shoes.mv_sales_detail_enriched_full e
          WHERE ((e."DateKey" > 0) AND (e."SaleQty" > 0) AND (e."SupplierName" IS NOT NULL))
          GROUP BY e."SupplierName", e."Fulldate"
        )
 SELECT final.supplier_name,
    d.sale_date,
    d.daily_qty,
    d.daily_amount,
    final.total_qty_all_time,
    final.total_amount_all_time,
    final.avg_selling_price,
    final.qty_contribution_ratio,
    final.amount_contribution_ratio,
    final.supplier_rank_qty,
    final.supplier_rank_amount,
    final.cumulative_qty_ratio,
    final.cumulative_amount_ratio,
        CASE
            WHEN (final.cumulative_qty_ratio <= 0.80) THEN 'A'::text
            WHEN (final.cumulative_qty_ratio <= 0.95) THEN 'B'::text
            ELSE 'C'::text
        END AS abc_category_qty,
        CASE
            WHEN (final.cumulative_amount_ratio <= 0.80) THEN 'A'::text
            WHEN (final.cumulative_amount_ratio <= 0.95) THEN 'B'::text
            ELSE 'C'::text
        END AS abc_category_amount,
        CASE
            WHEN (final.cumulative_qty_ratio <= 0.80) THEN 1
            WHEN (final.cumulative_qty_ratio <= 0.95) THEN 2
            ELSE 3
        END AS abc_category_qty_order,
        CASE
            WHEN (final.cumulative_amount_ratio <= 0.80) THEN 1
            WHEN (final.cumulative_amount_ratio <= 0.95) THEN 2
            ELSE 3
        END AS abc_category_amount_order
   FROM (final
     JOIN daily d ON (((d.supplier_name)::text = (final.supplier_name)::text)))
WITH DATA;
ALTER TABLE shinde_shoes.mv_supplier_daily_performance_full OWNER TO postgres;
CREATE INDEX ix_mv_supplier_daily_performance_full_sale_date ON shinde_shoes.mv_supplier_daily_performance_full USING btree (sale_date);
CREATE UNIQUE INDEX ux_mv_supplier_daily_performance_full ON shinde_shoes.mv_supplier_daily_performance_full USING btree (supplier_name, sale_date);
COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_supplier_daily_performance_full IS 'Supplier performance per sales day. daily_qty/daily_amount are per day (SUM); total_*_all_time, ratios, ranks and ABC are lifetime and repeat on every day row (use MAX/AVG). See db/migrations/090.';

CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_monthly_trend_full AS
WITH monthly AS (
         SELECT e."SupplierName" AS supplier_name,
            (date_trunc('month'::text, (e."Fulldate")::timestamp with time zone))::date AS monthdate,
            e."CalendarYear",
            e."CalendarMonth",
            e."CalendarMonthName",
            sum(e."SaleQty") AS monthly_qty,
            sum(e."NetAmount") AS monthly_amount
           FROM shinde_shoes.mv_sales_detail_enriched_full e
          WHERE (e."DateKey" > 0)
          GROUP BY e."SupplierName", ((date_trunc('month'::text, (e."Fulldate")::timestamp with time zone))::date), e."CalendarYear", e."CalendarMonth", e."CalendarMonthName"
        ), with_totals AS (
         SELECT monthly.supplier_name,
            monthly.monthdate,
            monthly."CalendarYear",
            monthly."CalendarMonth",
            monthly."CalendarMonthName",
            monthly.monthly_qty,
            monthly.monthly_amount,
            sum(monthly.monthly_qty) OVER (PARTITION BY monthly.supplier_name) AS total_qty_all_time,
            sum(monthly.monthly_amount) OVER (PARTITION BY monthly.supplier_name) AS total_amount_all_time
           FROM monthly
        )
 SELECT w.supplier_name,
    w.monthdate,
    w."CalendarYear",
    w."CalendarMonth",
    w."CalendarMonthName",
    w.monthly_qty,
    w.monthly_amount,
    w.total_qty_all_time,
    w.total_amount_all_time,
    s.avg_selling_price,
    s.qty_contribution_ratio,
    s.amount_contribution_ratio,
    s.supplier_rank_qty,
    s.supplier_rank_amount,
    s.cumulative_qty_ratio,
    s.cumulative_amount_ratio,
    s.abc_category_qty,
    s.abc_category_amount,
    s.abc_category_qty_order,
    s.abc_category_amount_order
   FROM (with_totals w
     LEFT JOIN shinde_shoes.mv_supplier_full_performance s ON (((w.supplier_name)::text = (s.supplier_name)::text)))
WITH DATA;
ALTER TABLE shinde_shoes.mv_supplier_monthly_trend_full OWNER TO postgres;
CREATE UNIQUE INDEX ux_mv_supplier_monthly_trend_full ON shinde_shoes.mv_supplier_monthly_trend_full USING btree (supplier_name, monthdate);

COMMIT;
