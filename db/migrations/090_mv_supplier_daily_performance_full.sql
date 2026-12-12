-- 090_mv_supplier_daily_performance_full.sql
-- New materialized view mv_supplier_daily_performance_full: the same supplier figures as mv_supplier_full_performance
-- plus a date. One row per supplier per sales day (sale_date).
--   daily_qty, daily_amount   that supplier's quantity / net amount on that day. Use SUM() in Superset; follows a sale_date filter.
--   everything else           the supplier's LIFETIME figures, repeated on every day row (same values as
--                             mv_supplier_full_performance): total_*_all_time, avg_selling_price, ratios, ranks, ABC.
--                             Use MAX() / AVG() on these, never SUM(). They do NOT follow a sale_date filter.
-- mv_supplier_full_performance and mv_supplier_monthly_trend_full are NOT changed (the trend view joins the
-- performance view by supplier_name, so adding a date there would multiply its rows).
-- Reads only mv_sales_detail_enriched_full, same filters as mv_supplier_full_performance.
-- Refresh: added to refresh_all_mvs scope 'all' (level 2), after mv_supplier_full_performance. The procedure at the end
-- is the current one plus this view. Previous procedure: db/backups/before_090/refresh_all_mvs.sql.
-- Rollback: 090_mv_supplier_daily_performance_full_rollback.sql. Run on localhost:5433 only.

BEGIN;

DO $$
BEGIN
    IF to_regclass('shinde_shoes.mv_sales_detail_enriched_full') IS NULL THEN
        RAISE EXCEPTION '090: shinde_shoes.mv_sales_detail_enriched_full does not exist.';
    END IF;
    IF to_regclass('shinde_shoes.mv_supplier_daily_performance_full') IS NOT NULL THEN
        RAISE EXCEPTION '090: shinde_shoes.mv_supplier_daily_performance_full already exists -- stopping.';
    END IF;
END $$;

CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_daily_performance_full
TABLESPACE pg_default
AS
 WITH supplier_agg AS (
         SELECT e."SupplierName" AS supplier_name,
            sum(e."SaleQty") AS total_qty_all_time,
            sum(e."NetAmount") AS total_amount_all_time
           FROM shinde_shoes.mv_sales_detail_enriched_full e
          WHERE e."DateKey" > 0 AND e."SaleQty" > 0 AND e."NetAmount" > 0::numeric AND e."SupplierName" IS NOT NULL
          GROUP BY e."SupplierName"
        ), final AS (
         SELECT supplier_agg.supplier_name,
            supplier_agg.total_qty_all_time,
            supplier_agg.total_amount_all_time,
                CASE
                    WHEN supplier_agg.total_qty_all_time > 0 THEN supplier_agg.total_amount_all_time / supplier_agg.total_qty_all_time::numeric
                    ELSE 0::numeric
                END AS avg_selling_price,
            supplier_agg.total_qty_all_time::numeric / NULLIF(sum(supplier_agg.total_qty_all_time) OVER (), 0::numeric) AS qty_contribution_ratio,
            supplier_agg.total_amount_all_time / NULLIF(sum(supplier_agg.total_amount_all_time) OVER (), 0::numeric) AS amount_contribution_ratio,
            rank() OVER (ORDER BY supplier_agg.total_qty_all_time DESC) AS supplier_rank_qty,
            rank() OVER (ORDER BY supplier_agg.total_amount_all_time DESC) AS supplier_rank_amount,
            sum(supplier_agg.total_qty_all_time) OVER (ORDER BY supplier_agg.total_qty_all_time DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) / NULLIF(sum(supplier_agg.total_qty_all_time) OVER (), 0::numeric) AS cumulative_qty_ratio,
            sum(supplier_agg.total_amount_all_time) OVER (ORDER BY supplier_agg.total_amount_all_time DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) / NULLIF(sum(supplier_agg.total_amount_all_time) OVER (), 0::numeric) AS cumulative_amount_ratio
           FROM supplier_agg
        ), daily AS (
         SELECT e."SupplierName" AS supplier_name,
            e."Fulldate"::date AS sale_date,
            sum(e."SaleQty") AS daily_qty,
            sum(e."NetAmount") AS daily_amount
           FROM shinde_shoes.mv_sales_detail_enriched_full e
          WHERE e."DateKey" > 0 AND e."SaleQty" > 0 AND e."NetAmount" > 0::numeric AND e."SupplierName" IS NOT NULL
          GROUP BY e."SupplierName", e."Fulldate"::date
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
            WHEN final.cumulative_qty_ratio <= 0.80 THEN 'A'::text
            WHEN final.cumulative_qty_ratio <= 0.95 THEN 'B'::text
            ELSE 'C'::text
        END AS abc_category_qty,
        CASE
            WHEN final.cumulative_amount_ratio <= 0.80 THEN 'A'::text
            WHEN final.cumulative_amount_ratio <= 0.95 THEN 'B'::text
            ELSE 'C'::text
        END AS abc_category_amount,
        CASE
            WHEN final.cumulative_qty_ratio <= 0.80 THEN 1
            WHEN final.cumulative_qty_ratio <= 0.95 THEN 2
            ELSE 3
        END AS abc_category_qty_order,
        CASE
            WHEN final.cumulative_amount_ratio <= 0.80 THEN 1
            WHEN final.cumulative_amount_ratio <= 0.95 THEN 2
            ELSE 3
        END AS abc_category_amount_order
   FROM final
   JOIN daily d ON d.supplier_name = final.supplier_name
WITH DATA;

ALTER TABLE shinde_shoes.mv_supplier_daily_performance_full OWNER TO postgres;

-- Needed for REFRESH ... CONCURRENTLY in refresh_all_mvs.
CREATE UNIQUE INDEX ux_mv_supplier_daily_performance_full
    ON shinde_shoes.mv_supplier_daily_performance_full (supplier_name, sale_date);
CREATE INDEX ix_mv_supplier_daily_performance_full_sale_date
    ON shinde_shoes.mv_supplier_daily_performance_full (sale_date);

COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_supplier_daily_performance_full IS
    'Supplier performance per sales day. daily_qty/daily_amount are per day (SUM); total_*_all_time, ratios, ranks and ABC are lifetime and repeat on every day row (use MAX/AVG). See db/migrations/090.';

-- refresh_all_mvs with mv_supplier_daily_performance_full in scope 'all' (level 2)
CREATE OR REPLACE PROCEDURE shinde_shoes.refresh_all_mvs(IN p_scope text DEFAULT 'all'::text)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id      bigint;
    v_views       text[];
    v_view        text;
    v_refresh_id  bigint;
    v_started_at  timestamp := clock_timestamp()::timestamp;
    v_view_start  timestamp;
    v_completed   timestamp;
    v_concurrent  boolean;
    v_done        text[] := ARRAY[]::text[];
    v_durations   jsonb  := '{}'::jsonb;
    v_error       text;
BEGIN
    -- Order rule: a view always comes after every view it reads from.
    IF p_scope = 'all' THEN
        v_views := ARRAY[
            -- level 1: built from tables
            -- (mv_sales_detail_enriched is no longer refreshed: nothing reads it since 087)
            'mv_sales_detail_enriched_full',   -- every key and value; the source of the level-2 views
            'mv_stock_detail_enriched',        -- raw stock file rows + every key and value
            -- level 2: read mv_sales_detail_enriched_full (some also v_stock_current)
            'mv_customer_bill_level_v2',
            'mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty',
            'mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta',
            'mv_daily_qty_netamount_full',
            'mv_monthly_product_sales_trend',
            'mv_product_bucket_full_store',
            'mv_store_top_products_full_trend',
            'mv_age_vendors_detail',
            'mv_supplier_full_performance',
            'mv_supplier_daily_performance_full', -- reads mv_sales_detail_enriched_full (090)
            'mv_product_sales_stock_window',
            'mv_top_sales_vs_stock',
            'mv_stock_sales_summary',
            'mv_location_stock_sales',         -- reads mv_sales_detail_enriched_full + stock_fact_by_size
            'mv_stock_sold_by_size',           -- reads mv_sales_detail_enriched_full + stock_fact_by_size + stock_fact_by_sku
            -- level 3: read a level-2 view
            'mv_customer_summary_v2',          -- reads mv_customer_bill_level_v2
            'mv_product_kpi_daily_agg',        -- reads mv_daily_qty_netamount_full
            'mv_supplier_monthly_trend_full',  -- reads mv_supplier_full_performance
            'mv_product_sales_stock_long'      -- reads mv_product_sales_stock_window
        ];
    ELSIF p_scope = 'stock' THEN
        -- Only these read v_stock_current / stg_stock_2 / stock_fact_by_size.
        v_views := ARRAY[
            'mv_stock_detail_enriched',        -- reads stock_fact_by_sku + stock_fact_master
            'mv_product_sales_stock_window',
            'mv_top_sales_vs_stock',
            'mv_stock_sales_summary',
            'mv_location_stock_sales',
            'mv_stock_sold_by_size',
            'mv_product_sales_stock_long'      -- reads mv_product_sales_stock_window
        ];
    ELSE
        RAISE EXCEPTION 'refresh_all_mvs: unknown scope "%" (use ''all'' or ''stock'')', p_scope;
    END IF;

    v_run_id := shinde_shoes.fn_proc_run_start('refresh_all_mvs', NULL,
                                               jsonb_build_object('scope', p_scope));

    INSERT INTO shinde_shoes.log_refresh (started_at, debug_mode, status)
    VALUES (v_started_at, false, 'RUNNING')
    RETURNING refresh_id INTO v_refresh_id;

    COMMIT;   -- the RUNNING rows are visible from now on

    FOREACH v_view IN ARRAY v_views LOOP
        -- Settings last until the next COMMIT, so they are set again for every view.
        PERFORM set_config('work_mem', '32MB', true);
        PERFORM set_config('lock_timeout', '120s', true);

        v_view_start := clock_timestamp()::timestamp;

        -- CONCURRENTLY keeps the view readable while it refreshes. It needs a populated
        -- view with a valid, non-partial unique index on plain columns.
        SELECT m.ispopulated
               AND EXISTS (
                   SELECT 1
                   FROM   pg_index x
                   WHERE  x.indrelid = format('shinde_shoes.%I', v_view)::regclass
                     AND  x.indisunique AND x.indisvalid
                     AND  x.indpred IS NULL AND x.indexprs IS NULL
               )
        INTO   v_concurrent
        FROM   pg_matviews m
        WHERE  m.schemaname = 'shinde_shoes' AND m.matviewname = v_view;

        BEGIN
            IF v_concurrent THEN
                EXECUTE format('REFRESH MATERIALIZED VIEW CONCURRENTLY shinde_shoes.%I', v_view);
            ELSE
                EXECUTE format('REFRESH MATERIALIZED VIEW shinde_shoes.%I', v_view);
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_error := SQLERRM;
        END;

        IF v_error IS NOT NULL THEN
            UPDATE shinde_shoes.log_refresh
            SET    completed_at       = clock_timestamp()::timestamp,
                   duration           = clock_timestamp()::timestamp - v_started_at,
                   mv_refreshed_count = cardinality(v_done),
                   mv_names           = v_done,
                   mv_durations       = v_durations,
                   status             = 'FAILED',
                   error_message      = v_view || ': ' || v_error
            WHERE  refresh_id = v_refresh_id;
            COMMIT;
            RAISE EXCEPTION 'refresh_all_mvs: % failed: % (% of % views were refreshed and kept)',
                v_view, v_error, cardinality(v_done), cardinality(v_views);
        END IF;

        v_done      := array_append(v_done, v_view);
        v_durations := v_durations || jsonb_build_object(
                           v_view,
                           round(extract(epoch FROM clock_timestamp()::timestamp - v_view_start)::numeric, 3));

        UPDATE shinde_shoes.log_refresh
        SET    mv_refreshed_count = cardinality(v_done),
               mv_names           = v_done,
               mv_durations       = v_durations
        WHERE  refresh_id = v_refresh_id;

        COMMIT;   -- this view is done: its locks and memory are released
    END LOOP;

    v_completed := clock_timestamp()::timestamp;

    UPDATE shinde_shoes.log_refresh
    SET    completed_at       = v_completed,
           duration           = v_completed - v_started_at,
           mv_refreshed_count = cardinality(v_done),
           mv_names           = v_done,
           mv_durations       = v_durations,
           status             = 'SUCCESS'
    WHERE  refresh_id = v_refresh_id;

    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('views', cardinality(v_done)));
END;
$procedure$;

COMMIT;
