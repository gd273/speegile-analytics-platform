-- 102_refresh_all_mvs_sales_return_cy_py.sql
-- Adds mv_sales_return_cy_py (migration 101) to refresh_all_mvs:
--   scope 'all'          refreshes it at level 2, right after mv_sales_return_detail_enriched_full (which it reads)
--   scope 'sales_return' refreshes mv_sales_return_detail_enriched_full, then mv_sales_return_cy_py
--   scope 'stock'        unchanged
-- app.py: the progress bar count of the 'sales_return' scope has 1 view; it now says 2 (SALES_RETURN_SCOPE_VIEW_COUNT).
-- Rollback: 102_refresh_all_mvs_sales_return_cy_py_rollback.sql (= migration 100's procedure)
-- Safe to run more than once. Run on the local database (port 5433) first.
BEGIN;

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
            'mv_sales_return_detail_enriched_full', -- every sales return line + every key and value (reads the return tables + DimDate)
            -- level 2: read mv_sales_detail_enriched_full (some also v_stock_current)
            'mv_sales_return_cy_py',           -- reads mv_sales_return_detail_enriched_full + mv_sales_detail_enriched_full
            'mv_customer_bill_level_v2',
            'mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty',
            'mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta',
            'mv_daily_qty_netamount_full',
            'mv_monthly_product_sales_trend',
            'mv_product_bucket_full_store',
            'mv_store_top_products_full_trend',
            'mv_age_vendors_detail',
            'mv_supplier_full_performance',
            'mv_supplier_daily_performance_full', -- reads mv_sales_detail_enriched_full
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
    ELSIF p_scope = 'sales_return' THEN
        -- A sales return upload changes only the return tables, so only these two views need a refresh.
        v_views := ARRAY[
            'mv_sales_return_detail_enriched_full',
            'mv_sales_return_cy_py'            -- reads the view above, so it comes after it
        ];
    ELSE
        RAISE EXCEPTION 'refresh_all_mvs: unknown scope "%" (use ''all'', ''stock'' or ''sales_return'')', p_scope;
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
