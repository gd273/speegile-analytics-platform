-- 072_mv_location_stock_sales.sql
-- The ONE dataset for the "Stock vs Sold by Location" dashboard: for every product code + colour + store,
-- the available stock (by exact size) and the pieces sold on each sales day, plus flags that show where stock
-- should move (selling fast and low on stock here, slow stock sitting in another store).
--
-- Grain: product code x colour x size x store (x sales day for sold). Three kinds of rows (column row_kind),
-- so a plain SUM() is right at any level:
--   SIZE       one per product code + colour + exact size + store with stock (from stock_fact_by_size, latest
--              stock; names and the product + store total from v_stock_current):
--              stock_qty = pieces of that size, sold_qty = 0, sale_date = NULL.
--   SUMMARY    exactly one per product code + colour + store that has stock or sales in the last 180 days
--              (incl. a store that sold it but now has none), size = 'ALL SIZES', stock_qty = 0, sold_qty = 0,
--              sale_date = NULL. Carries the product + colour + store as a whole (colour_stock_qty, status ...).
--   SALES DAY  one per product code + colour + store + sales day (last 180 days), size = 'ALL SIZES',
--              stock_qty = 0, sold_qty = pieces sold that day, sale_date = the day.
-- Sold is NOT split by size: the sales data has no exact size.
-- The dashboard date filter works on sale_date. The app keeps the rows with sale_date NULL (stock and summary)
-- when a date range is chosen, so available stock stays visible. Sold = SUM(sold_qty) inside the chosen dates.
--
-- Columns that describe the product + colour + store as a whole (colour_stock_qty, product_store_stock_qty,
-- sold_last_30d, days_of_stock_30d, stock_other_locations, sold_30d_other_locations, movable_stock_elsewhere,
-- status_30d) repeat on every row of that product + colour + store: they are NOT additive, use MAX() in charts.
-- sold_last_30d is a FIXED 30-day total (the base of status_30d), it does not follow the dashboard date filter.
--
-- Dates count back from the last sales date (sales_up_to), not from today: sales can be older than stock.
-- status_30d (limits in the 'params' CTE below), evaluated in this order:
--   No sales data for store            the store has no sales at all in the last 30 days
--   Out of stock, selling              no stock, sold in the last 30 days
--   Out of stock, not selling recently no stock, sold only 31-180 days ago
--   Fast selling, low stock            sold >= fast_min_sold in 30 days and stock covers <= low_days days
--   Slow selling, high stock           stock >= slow_min_stock and (no sales in 30 days or covers >= high_days days)
--   Balanced                           everything else
-- movable_stock_elsewhere = stock held in the OTHER stores whose status is 'Slow selling, high stock'.
--
-- row_rank: the same number for every store and day of one product code + colour + size, in the order product
-- code, colour, ALL SIZES, then sizes ascending. Use MIN(row_rank) as the "Sort by" metric of a Superset table
-- so the rows come in that order.
--
-- Refresh: reads stock_fact_by_size / v_stock_current (stock upload) and mv_sales_detail_enriched (sales upload),
-- so it is in refresh_all_mvs scope 'stock' (now 5 views) and 'all' (now 18 views, level 2). The procedure
-- below is the 067 version plus this view. Previous definition: db/backups/before_072/refresh_all_mvs.sql.
-- Needs 071_stock_fact_by_size.sql.
-- Rollback: 072_mv_location_stock_sales_rollback.sql
-- Run on localhost:5433 only.

BEGIN;

DO $$
BEGIN
    IF to_regclass('shinde_shoes.stock_fact_by_size') IS NULL THEN
        RAISE EXCEPTION '072: shinde_shoes.stock_fact_by_size does not exist -- run 071 first.';
    END IF;
    IF to_regclass('shinde_shoes.mv_location_stock_sales') IS NOT NULL THEN
        RAISE EXCEPTION '072: shinde_shoes.mv_location_stock_sales already exists -- stopping.';
    END IF;
END $$;

CREATE MATERIALIZED VIEW shinde_shoes.mv_location_stock_sales AS
WITH
params AS (                      -- the limits behind status_30d, and how far back sales days are kept
    SELECT 3   AS fast_min_sold,  -- sold at least this many in 30 days to count as "fast selling"
           14  AS low_days,       -- ... and stock covers this many days of sales or less
           3   AS slow_min_stock, -- at least this many pieces to count as "high stock"
           90  AS high_days,      -- ... and stock covers this many days of sales or more (or no sales)
           180 AS history_days    -- sales days kept for the dashboard date filter
),
anchor AS (
    SELECT MAX("Fulldate") AS sales_up_to FROM shinde_shoes.mv_sales_detail_enriched
),
stock_date AS (
    SELECT MAX(stock_as_of) AS stock_as_of FROM shinde_shoes.stock_fact_master WHERE latest_flag
),
-- size rows: latest stock by colour and size
stock_rows AS (
    SELECT UPPER(TRIM(pc."ProductCodeName")) AS pk,
           UPPER(TRIM(col."ColourName"))     AS ck,
           UPPER(TRIM(v."Location"))         AS lk,
           pc."ProductCodeName"::text        AS product_code,
           pc."ProdDescription"::text        AS product_description,
           b."BrandName"::text               AS brand_name,
           su."SupplierName"::text           AS supplier_name,
           cat."CategoryName"::text          AS category,
           col."ColourName"::text            AS colour,
           f."Size"::text                    AS size,
           v."Location"::text                AS location,
           f.current_qty                     AS stock_qty,
           v.current_qty                     AS product_store_stock_qty
    FROM   shinde_shoes.stock_fact_by_size f
    JOIN   shinde_shoes.v_stock_current    v   ON v."ProductCodeKey" = f."ProductCodeKey"
                                              AND v."LocationKey"    = f."LocationKey"
    JOIN   shinde_shoes."DimProductCode"   pc  ON pc."ProductCodeKey" = f."ProductCodeKey"
    JOIN   shinde_shoes."DimColour"        col ON col."ColourKey"     = f."ColourKey"
    LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
    LEFT JOIN shinde_shoes."DimCategory"   cat ON cat."CategoryKey"   = sc."CategoryKey"
    LEFT JOIN shinde_shoes."DimBrand"      b   ON b."BrandKey"        = v."BrandKey"
    LEFT JOIN shinde_shoes."DimSupplier"   su  ON su."SupplierKey"    = v."SupplierKey"
    WHERE  f.latest_flag
),
stock_colour AS (                -- stock per product code + colour + store
    SELECT pk, ck, lk,
           MAX(product_code) AS product_code, MAX(product_description) AS product_description,
           MAX(brand_name) AS brand_name, MAX(supplier_name) AS supplier_name, MAX(category) AS category,
           MAX(colour) AS colour, MAX(location) AS location,
           SUM(stock_qty) AS colour_stock_qty,
           MAX(product_store_stock_qty) AS product_store_stock_qty
    FROM   stock_rows
    GROUP  BY pk, ck, lk
),
sales_daily AS (                 -- sold per product code + colour + store + day
    SELECT UPPER(TRIM(e."ProductCodeName")) AS pk,
           UPPER(TRIM(e."ColourName"))      AS ck,
           UPPER(TRIM(e."locationName"))    AS lk,
           e."Fulldate"::date               AS sale_date,
           MAX(e."ProductCodeName")::text   AS product_code,
           MAX(e."ProdDescription")::text   AS product_description,
           MAX(e."BrandName")::text         AS brand_name,
           MAX(e."SupplierName")::text      AS supplier_name,
           MAX(e."CategoryName")::text      AS category,
           MAX(e."ColourName")::text        AS colour,
           MAX(e."locationName")::text      AS location,
           SUM(e."SaleQty")::bigint         AS sold_qty
    FROM   shinde_shoes.mv_sales_detail_enriched e
    CROSS JOIN anchor a
    CROSS JOIN params p
    WHERE  e."SaleQty" > 0
      AND  e."Fulldate" >  a.sales_up_to - p.history_days
      AND  e."Fulldate" <= a.sales_up_to
      AND  e."ProductCodeName" IS NOT NULL AND e."ColourName" IS NOT NULL AND e."locationName" IS NOT NULL
    GROUP  BY 1, 2, 3, 4
),
sales_colour AS (                -- per product code + colour + store: names and the fixed 30-day total
    SELECT d.pk, d.ck, d.lk,
           MAX(d.product_code) AS product_code, MAX(d.product_description) AS product_description,
           MAX(d.brand_name) AS brand_name, MAX(d.supplier_name) AS supplier_name, MAX(d.category) AS category,
           MAX(d.colour) AS colour, MAX(d.location) AS location,
           COALESCE(SUM(d.sold_qty) FILTER (WHERE d.sale_date > a.sales_up_to - 30), 0)::bigint AS sold_last_30d
    FROM   sales_daily d
    CROSS JOIN anchor a
    GROUP  BY d.pk, d.ck, d.lk
),
combos AS (                      -- every product code + colour + store that has stock or sales
    SELECT pk, ck, lk FROM stock_colour
    UNION
    SELECT pk, ck, lk FROM sales_colour
),
cl AS (                          -- one row per combo with stock and sold side by side
    SELECT c.pk, c.ck, c.lk,
           COALESCE(st.product_code,        sa.product_code)        AS product_code,
           COALESCE(st.product_description, sa.product_description) AS product_description,
           COALESCE(st.brand_name,          sa.brand_name)          AS brand_name,
           COALESCE(st.supplier_name,       sa.supplier_name)       AS supplier_name,
           COALESCE(st.category,            sa.category)            AS category,
           COALESCE(st.colour,              sa.colour)              AS colour,
           COALESCE(st.location,            sa.location)            AS location,
           COALESCE(st.colour_stock_qty, 0)         AS colour_stock_qty,
           COALESCE(st.product_store_stock_qty, 0)  AS product_store_stock_qty,
           COALESCE(sa.sold_last_30d, 0)            AS sold_last_30d
    FROM   combos c
    LEFT JOIN stock_colour st USING (pk, ck, lk)
    LEFT JOIN sales_colour sa USING (pk, ck, lk)
),
cl2 AS (                         -- days of stock
    SELECT cl.*,
           SUM(cl.sold_last_30d) OVER (PARTITION BY cl.lk) AS store_sold_30d,
           CASE WHEN cl.sold_last_30d > 0
                THEN ROUND(cl.colour_stock_qty / (cl.sold_last_30d / 30.0), 1) END AS days_of_stock_30d
    FROM   cl
),
cl3 AS (                         -- the status
    SELECT cl2.*,
           CASE
               WHEN cl2.store_sold_30d = 0                                    THEN 'No sales data for store'
               WHEN cl2.colour_stock_qty = 0 AND cl2.sold_last_30d >= 1       THEN 'Out of stock, selling'
               WHEN cl2.colour_stock_qty = 0                                  THEN 'Out of stock, not selling recently'
               WHEN cl2.sold_last_30d >= p.fast_min_sold
                AND cl2.days_of_stock_30d <= p.low_days                       THEN 'Fast selling, low stock'
               WHEN cl2.colour_stock_qty >= p.slow_min_stock
                AND (cl2.sold_last_30d = 0 OR cl2.days_of_stock_30d >= p.high_days) THEN 'Slow selling, high stock'
               ELSE 'Balanced'
           END AS status_30d
    FROM   cl2 CROSS JOIN params p
),
cl4 AS (                         -- the same product + colour in the other stores
    SELECT cl3.*,
           SUM(cl3.colour_stock_qty) OVER w - cl3.colour_stock_qty AS stock_other_locations,
           SUM(cl3.sold_last_30d)    OVER w - cl3.sold_last_30d    AS sold_30d_other_locations,
           SUM(CASE WHEN cl3.status_30d = 'Slow selling, high stock' THEN cl3.colour_stock_qty ELSE 0 END) OVER w
             - CASE WHEN cl3.status_30d = 'Slow selling, high stock' THEN cl3.colour_stock_qty ELSE 0 END
                                                                    AS movable_stock_elsewhere
    FROM   cl3
    WINDOW w AS (PARTITION BY cl3.pk, cl3.ck)
),
size_rows AS (                   -- SIZE rows
    SELECT 'SIZE'::text AS row_kind,
           s.product_code, s.product_description, s.brand_name, s.supplier_name, s.category,
           s.colour, s.size, s.location,
           NULL::date AS sale_date,
           s.stock_qty::numeric(18,3) AS stock_qty,
           0::bigint AS sold_qty,
           c.colour_stock_qty, c.product_store_stock_qty, c.sold_last_30d, c.days_of_stock_30d,
           c.stock_other_locations, c.sold_30d_other_locations, c.movable_stock_elsewhere, c.status_30d
    FROM   stock_rows s
    JOIN   cl4 c USING (pk, ck, lk)
),
summary_rows AS (                -- SUMMARY rows
    SELECT 'SUMMARY'::text AS row_kind,
           c.product_code, c.product_description, c.brand_name, c.supplier_name, c.category,
           c.colour, 'ALL SIZES'::text AS size, c.location,
           NULL::date AS sale_date,
           0::numeric(18,3) AS stock_qty,
           0::bigint AS sold_qty,
           c.colour_stock_qty, c.product_store_stock_qty, c.sold_last_30d, c.days_of_stock_30d,
           c.stock_other_locations, c.sold_30d_other_locations, c.movable_stock_elsewhere, c.status_30d
    FROM   cl4 c
),
sales_day_rows AS (              -- SALES DAY rows
    SELECT 'SALES DAY'::text AS row_kind,
           c.product_code, c.product_description, c.brand_name, c.supplier_name, c.category,
           c.colour, 'ALL SIZES'::text AS size, c.location,
           d.sale_date,
           0::numeric(18,3) AS stock_qty,
           d.sold_qty,
           c.colour_stock_qty, c.product_store_stock_qty, c.sold_last_30d, c.days_of_stock_30d,
           c.stock_other_locations, c.sold_30d_other_locations, c.movable_stock_elsewhere, c.status_30d
    FROM   sales_daily d
    JOIN   cl4 c USING (pk, ck, lk)
),
all_rows AS (
    SELECT * FROM size_rows
    UNION ALL
    SELECT * FROM summary_rows
    UNION ALL
    SELECT * FROM sales_day_rows
),
ordered AS (                     -- number for sorting sizes (ALL SIZES first)
    SELECT r.*,
           CASE
               WHEN r.size = 'ALL SIZES'                         THEN 0
               WHEN r.size ~ '^[0-9]+(\.[0-9]+)?$'               THEN r.size::numeric
               WHEN r.size ~ '^[0-9]+K$'                         THEN 1000 + REPLACE(r.size, 'K', '')::numeric
               WHEN r.size ~ '^[0-9]+/[0-9]+$'                   THEN SPLIT_PART(r.size, '/', 1)::numeric + 0.5
               WHEN r.size IN ('XXS', 'XS')                      THEN 2000
               WHEN r.size = 'S'                                 THEN 2001
               WHEN r.size = 'M'                                 THEN 2002
               WHEN r.size = 'L'                                 THEN 2003
               WHEN r.size = 'XL'                                THEN 2004
               WHEN r.size IN ('XXL', '2XL')                     THEN 2005
               WHEN r.size IN ('F/S', 'FS')                      THEN 3000
               ELSE 9999
           END::numeric(10,1) AS size_order
    FROM   all_rows r
)
SELECT r.row_kind,
       r.product_code, r.product_description, r.brand_name, r.supplier_name, r.category,
       r.colour, r.size,
       r.size_order,
       DENSE_RANK() OVER (ORDER BY r.product_code, r.colour, r.size_order, r.size)::bigint AS row_rank,
       r.location,
       r.sale_date,
       r.stock_qty, r.sold_qty,
       r.colour_stock_qty::numeric(18,3)        AS colour_stock_qty,
       r.product_store_stock_qty::numeric(18,3) AS product_store_stock_qty,
       r.sold_last_30d,
       r.days_of_stock_30d,
       r.stock_other_locations::numeric(18,3)   AS stock_other_locations,
       r.sold_30d_other_locations::bigint       AS sold_30d_other_locations,
       r.movable_stock_elsewhere::numeric(18,3) AS movable_stock_elsewhere,
       r.status_30d::text                       AS status_30d,
       sd.stock_as_of,
       a.sales_up_to
FROM   ordered r
CROSS JOIN stock_date sd
CROSS JOIN anchor a
WITH DATA;

-- unique index on plain columns: lets refresh_all_mvs refresh it CONCURRENTLY. NULLS NOT DISTINCT: the rows
-- without a sale_date (SIZE and SUMMARY) are unique too.
CREATE UNIQUE INDEX ux_mv_location_stock_sales
    ON shinde_shoes.mv_location_stock_sales (product_code, colour, size, location, sale_date) NULLS NOT DISTINCT;
CREATE INDEX ix_mv_location_stock_sales_status
    ON shinde_shoes.mv_location_stock_sales (status_30d);
CREATE INDEX ix_mv_location_stock_sales_sale_date
    ON shinde_shoes.mv_location_stock_sales (sale_date);

COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_location_stock_sales IS
    'Stock vs sold by product code + colour + size + store. SIZE rows carry stock_qty, SALES DAY rows carry sold_qty per day, SUMMARY rows carry the status. See db/migrations/072.';

-- refresh_all_mvs: the 067 version plus mv_location_stock_sales in scope 'all' (level 2) and scope 'stock'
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
            'mv_sales_detail_enriched',
            -- level 2: read mv_sales_detail_enriched (some also v_stock_current)
            'mv_customer_bill_level_v2',
            'mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty',
            'mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta',
            'mv_daily_qty_netamount_full',
            'mv_monthly_product_sales_trend',
            'mv_product_bucket_full_store',
            'mv_store_top_products_full_trend',
            'mv_age_vendors_detail',
            'mv_supplier_full_performance',
            'mv_product_sales_stock_window',
            'mv_top_sales_vs_stock',
            'mv_stock_sales_summary',
            'mv_location_stock_sales',         -- reads mv_sales_detail_enriched + stock_fact_by_size
            -- level 3: read a level-2 view
            'mv_customer_summary_v2',          -- reads mv_customer_bill_level_v2
            'mv_product_kpi_daily_agg',        -- reads mv_daily_qty_netamount_full
            'mv_supplier_monthly_trend_full',  -- reads mv_supplier_full_performance
            'mv_product_sales_stock_long'      -- reads mv_product_sales_stock_window
        ];
    ELSIF p_scope = 'stock' THEN
        -- Only these read v_stock_current / stg_stock_2 / stock_fact_by_size.
        v_views := ARRAY[
            'mv_product_sales_stock_window',
            'mv_top_sales_vs_stock',
            'mv_stock_sales_summary',
            'mv_location_stock_sales',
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
