-- supplier_daily_performance_live.sql  (one script = migrations 090 + 091 + 092, final state)
-- What it does, in one transaction:
--   1. NEW view mv_supplier_daily_performance_full: supplier performance per sales day (sale_date, daily_qty, daily_amount
--      + the supplier's lifetime totals / ranks / ABC repeated on every day row; use SUM on daily_*, MAX/AVG on the rest).
--   2. mv_supplier_full_performance is rebuilt: the "SaleQty > 0" and "NetAmount > 0" filters are removed. Only DateKey > 0
--      and SupplierName not null remain, so every sales row of a supplier is counted (qty-0 sales with an amount, free items, ...).
--      Rows with a negative quantity (returns), if any, are counted too.
--   3. mv_supplier_monthly_trend_full reads mv_supplier_full_performance, so it is dropped and created again with the SAME definition
--      and indexes it has in this database (read from the catalogue before the drop). Not changed.
--   4. refresh_all_mvs: the new view is added to the 'all' list right after mv_supplier_full_performance. The procedure is patched
--      from its CURRENT text in this database, so nothing else in it is touched.
-- Needs shinde_shoes.mv_sales_detail_enriched_full (columns DateKey, Fulldate, SaleQty, NetAmount, SupplierName). Stops with a message if missing.
-- Safe to run again. Ranks / ABC are recalculated. Afterwards: clear the Superset data cache, then in Superset add a dataset on
-- mv_supplier_daily_performance_full. Previous definitions are saved in db/backups/before_091 and db/backups/before_092 (local).
-- Rollback: db/migrations/090/091/092 rollbacks, or restore from your backup. Take a backup of the schema first.

BEGIN;

DO $$
BEGIN
    IF to_regclass('shinde_shoes.mv_sales_detail_enriched_full') IS NULL THEN
        RAISE EXCEPTION 'shinde_shoes.mv_sales_detail_enriched_full does not exist in this database -- stopping (nothing was changed).';
    END IF;
    IF to_regclass('shinde_shoes.mv_supplier_full_performance') IS NULL THEN
        RAISE EXCEPTION 'shinde_shoes.mv_supplier_full_performance does not exist -- stopping (nothing was changed).';
    END IF;
END $$;

-- keep the trend view's own definition, indexes and comment, exactly as they are in this database
CREATE TEMP TABLE _trend_keep ON COMMIT DROP AS
SELECT m.definition AS defn,
       (SELECT coalesce(array_agg(i.indexdef ORDER BY i.indexname), ARRAY[]::text[])
          FROM pg_indexes i WHERE i.schemaname = 'shinde_shoes' AND i.tablename = 'mv_supplier_monthly_trend_full') AS idx,
       obj_description('shinde_shoes.mv_supplier_monthly_trend_full'::regclass, 'pg_class') AS cmt
FROM pg_matviews m
WHERE m.schemaname = 'shinde_shoes' AND m.matviewname = 'mv_supplier_monthly_trend_full';

DO $$
DECLARE
    r record;
BEGIN
    -- any other view that reads these three would block the DROP: list it and stop instead of using CASCADE
    FOR r IN
        SELECT DISTINCT c.relname
        FROM pg_depend d
        JOIN pg_rewrite w ON w.oid = d.objid
        JOIN pg_class c ON c.oid = w.ev_class
        WHERE d.refobjid IN (to_regclass('shinde_shoes.mv_supplier_full_performance'),
                             to_regclass('shinde_shoes.mv_supplier_monthly_trend_full'),
                             to_regclass('shinde_shoes.mv_supplier_daily_performance_full'))
          AND c.relname NOT IN ('mv_supplier_full_performance','mv_supplier_monthly_trend_full','mv_supplier_daily_performance_full')
    LOOP
        RAISE EXCEPTION 'view % depends on the supplier views -- stopping (nothing was changed).', r.relname;
    END LOOP;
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
          WHERE ((e."DateKey" > 0) AND (e."SupplierName" IS NOT NULL))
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
          WHERE ((e."DateKey" > 0) AND (e."SupplierName" IS NOT NULL))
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
          WHERE ((e."DateKey" > 0) AND (e."SupplierName" IS NOT NULL))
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

-- trend view again, same as before
DO $$
DECLARE
    k record;
    i text;
BEGIN
    SELECT * INTO k FROM _trend_keep;
    IF FOUND THEN
        EXECUTE 'CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_monthly_trend_full AS '
                || rtrim(trim(k.defn), ';') || ' WITH DATA';
        EXECUTE 'ALTER TABLE shinde_shoes.mv_supplier_monthly_trend_full OWNER TO postgres';
        FOREACH i IN ARRAY k.idx LOOP
            EXECUTE i;
        END LOOP;
        IF k.cmt IS NOT NULL THEN
            EXECUTE format('COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_supplier_monthly_trend_full IS %L', k.cmt);
        END IF;
    ELSE
        RAISE NOTICE 'mv_supplier_monthly_trend_full does not exist in this database: nothing to rebuild.';
    END IF;
END $$;

-- refresh_all_mvs: add the new view after mv_supplier_full_performance (from the procedure's current text)
DO $$
DECLARE
    v_def  text := pg_get_functiondef('shinde_shoes.refresh_all_mvs(text)'::regprocedure);
    v_pat  text := E'            ''mv_supplier_full_performance'',
';
    v_new  text := v_pat || E'            ''mv_supplier_daily_performance_full'', -- reads mv_sales_detail_enriched_full
';
    v_hits int;
BEGIN
    IF position('mv_supplier_daily_performance_full' IN v_def) > 0 THEN
        RAISE NOTICE 'refresh_all_mvs already lists mv_supplier_daily_performance_full: not changed.';
        RETURN;
    END IF;
    v_hits := (length(v_def) - length(replace(v_def, v_pat, ''))) / length(v_pat);
    IF v_hits <> 1 THEN
        RAISE EXCEPTION 'refresh_all_mvs: expected the line for mv_supplier_full_performance once, found % -- add mv_supplier_daily_performance_full to the list by hand (after mv_supplier_full_performance).', v_hits;
    END IF;
    EXECUTE replace(v_def, v_pat, v_new);
END $$;

COMMIT;
