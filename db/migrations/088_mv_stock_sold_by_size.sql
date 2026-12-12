-- 088_mv_stock_sold_by_size.sql
-- New materialized view mv_stock_sold_by_size: the data behind the "Sold vs Available stock by size" sheet
-- (product code x size x colour, one column per store). It replaces the ad-hoc DO $$ ... $$ query. A materialized
-- view cannot have a column per store that changes with the stores, so it is long-form: Superset turns it into
-- the store columns (one metric per store, or a pivot with the store as a column).
-- Rows (column row_kind), so a plain SUM() is right at any level:
--   STOCK  one per product code + colour + exact size + store with stock (latest stock): stock_qty, no sale_date.
--   SOLD   one per product code + colour + ACTUAL size + store + sales day: sold_qty, sale_date = the day.
-- Two size columns:
--   size        the size of the piece. Stock rows: stock_fact_by_size."Size" (exact). Sold rows: the sales load does NOT
--               keep the exact size: DimSize is a (size, band) pair per SKU and for most SKUs it holds a placeholder
--               (e.g. band '35 TO 50 LADIES' with size '39' for every ladies SKU), so DimSize cannot be trusted. The
--               sold size is therefore taken, in this order, from:
--                 1. DimSize when it is a real pair (real size in "SizeName", band in "SizeRange"),
--                 2. the exact size of the same SKU in the stock history (stock_fact_by_sku, any stock load),
--                 3. F/S when DimSize says F/S (free size),
--               otherwise 'UNKNOWN SIZE'. Checked against the raw sales file of 2026-12-01: every resolved size matches.
--   size_range  the size BAND of the product, e.g. '35 TO 50 LADIES', '1 TO 10 GENTS' (always right, from DimSize).
--               Stock rows: the most common band of the product code (the stock file has no band).
-- All sales history is kept (the Superset Period filter works on sale_date). The Period buttons count back from
-- sales_up_to (the last sales date), not from today.
-- row_rank: the same number for every store and day of one product code + colour + size; use MIN(row_rank) as
-- the table's "Sort by" metric.
-- This is a separate view: mv_location_stock_sales (071/072) is not changed.
-- Refresh: added to refresh_all_mvs scope 'all' (level 2) and scope 'stock'. The procedure at the end is the
-- current one plus this view. Previous procedure: db/backups/before_088/refresh_all_mvs.sql.
-- Needs 071 (stock_fact_by_size) and stock_fact_by_sku. Rollback: 088_mv_stock_sold_by_size_rollback.sql. Run on localhost:5433 only.

BEGIN;

DO $$
BEGIN
    IF to_regclass('shinde_shoes.stock_fact_by_size') IS NULL THEN
        RAISE EXCEPTION '088: shinde_shoes.stock_fact_by_size does not exist -- run 071 first.';
    END IF;
    IF to_regclass('shinde_shoes.mv_sales_detail_enriched_full') IS NULL THEN
        RAISE EXCEPTION '088: shinde_shoes.mv_sales_detail_enriched_full does not exist.';
    END IF;
    IF to_regclass('shinde_shoes.mv_stock_sold_by_size') IS NOT NULL THEN
        RAISE EXCEPTION '088: shinde_shoes.mv_stock_sold_by_size already exists -- stopping.';
    END IF;
END $$;

CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_sold_by_size AS
WITH
anchor AS (SELECT MAX("Fulldate") AS sales_up_to FROM shinde_shoes.mv_sales_detail_enriched_full),
stock_date AS (SELECT MAX(stock_as_of) AS stock_as_of FROM shinde_shoes.stock_fact_master WHERE latest_flag),
-- DimSize of every SKU, with the actual size and the band told apart (the two columns are swapped on some rows)
dp_size AS (
    SELECT dp."ProductCodeKey", dp."BrandKey", dp."SupplierKey",
           UPPER(TRIM(z."SizeRange")) AS r,
           UPPER(TRIM(z."SizeName"))  AS n
    FROM   shinde_shoes."DimProduct" dp
    JOIN   shinde_shoes."DimSize"    z ON z."SizeKey" = dp."SizeKey"
),
dp_ok AS (
    SELECT s.*,
           (s.r ~ '^[0-9]+(\.[0-9]+)?$' OR s.r ~ '^[0-9]+K$' OR s.r ~ '^[0-9]+/[0-9]+$'
            OR s.r IN ('XXS', 'XS', 'S', 'M', 'L', 'XL', 'XXL', '2XL', 'F/S', 'FS')) AS r_ok,
           (s.n ~ '^[0-9]+(\.[0-9]+)?$' OR s.n ~ '^[0-9]+K$' OR s.n ~ '^[0-9]+/[0-9]+$'
            OR s.n IN ('XXS', 'XS', 'S', 'M', 'L', 'XL', 'XXL', '2XL', 'F/S', 'FS')) AS n_ok
    FROM   dp_size s
),
pmode AS (                       -- brand, supplier and size band of a product code (the most common one)
    SELECT o."ProductCodeKey",
           mode() WITHIN GROUP (ORDER BY b."BrandName")    AS brand_name,
           mode() WITHIN GROUP (ORDER BY su."SupplierName") AS supplier_name,
           mode() WITHIN GROUP (ORDER BY CASE WHEN o.r_ok THEN o.n WHEN o.n_ok THEN o.r ELSE o.n END) AS size_range
    FROM   dp_ok o
    LEFT JOIN shinde_shoes."DimBrand"    b  ON b."BrandKey"     = o."BrandKey"
    LEFT JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = o."SupplierKey"
    GROUP  BY o."ProductCodeKey"
),
sku_size AS (                   -- exact size of a SKU from the stock history (all stock loads)
    SELECT sf."SKUKey", mode() WITHIN GROUP (ORDER BY UPPER(TRIM(sf."Size"))) AS sz
    FROM   shinde_shoes.stock_fact_by_sku sf
    WHERE  sf."SKUKey" IS NOT NULL AND sf."Size" IS NOT NULL
    GROUP  BY sf."SKUKey"
),
stock_rows AS (                  -- STOCK rows: latest stock by exact size
    SELECT 'STOCK'::text                      AS row_kind,
           pc."ProductCodeName"::text         AS product_code,
           pc."ProdDescription"::text         AS product_description,
           pm.brand_name::text                AS brand_name,
           pm.supplier_name::text             AS supplier_name,
           cat."CategoryName"::text           AS category,
           col."ColourName"::text             AS colour,
           UPPER(TRIM(f."Size"))::text        AS size,
           pm.size_range::text                AS size_range,
           l."locationName"::text             AS location,
           NULL::date                         AS sale_date,
           SUM(f.current_qty)::numeric(18,3)  AS stock_qty,
           0::bigint                          AS sold_qty
    FROM   shinde_shoes.stock_fact_by_size f
    JOIN   shinde_shoes."DimProductCode" pc  ON pc."ProductCodeKey" = f."ProductCodeKey"
    JOIN   shinde_shoes."DimColour"      col ON col."ColourKey"     = f."ColourKey"
    JOIN   shinde_shoes."DimLocation"    l   ON l."LocationKey"     = f."LocationKey"
    LEFT JOIN pmode pm                        ON pm."ProductCodeKey" = pc."ProductCodeKey"
    LEFT JOIN shinde_shoes."DimSubCategory" sc  ON sc."SubCategoryKey" = pc."SubCategoryKey"
    LEFT JOIN shinde_shoes."DimCategory"    cat ON cat."CategoryKey"   = sc."CategoryKey"
    WHERE  f.latest_flag
    GROUP  BY pc."ProductCodeName", pc."ProdDescription", pm.brand_name, pm.supplier_name, cat."CategoryName",
              col."ColourName", UPPER(TRIM(f."Size")), pm.size_range, l."locationName"
),
sold_src AS (                    -- sales lines with the two size columns upper-cased
    SELECT e."SKUKey", e."ProductCodeName", e."ProdDescription", e."BrandName", e."SupplierName", e."CategoryName",
           e."ColourName", e."locationName", e."Fulldate", e."SaleQty",
           UPPER(TRIM(e."SizeRange")) AS r,
           UPPER(TRIM(e."SizeName"))  AS n
    FROM   shinde_shoes.mv_sales_detail_enriched_full e
    WHERE  e."SaleQty" > 0
      AND  e."ProductCodeName" IS NOT NULL AND e."ColourName" IS NOT NULL AND e."locationName" IS NOT NULL
),
sold_ok AS (
    SELECT s.*,
           (s.r ~ '^[0-9]+(\.[0-9]+)?$' OR s.r ~ '^[0-9]+K$' OR s.r ~ '^[0-9]+/[0-9]+$'
            OR s.r IN ('XXS', 'XS', 'S', 'M', 'L', 'XL', 'XXL', '2XL', 'F/S', 'FS')) AS r_ok,
           (s.n ~ '^[0-9]+(\.[0-9]+)?$' OR s.n ~ '^[0-9]+K$' OR s.n ~ '^[0-9]+/[0-9]+$'
            OR s.n IN ('XXS', 'XS', 'S', 'M', 'L', 'XL', 'XXL', '2XL', 'F/S', 'FS')) AS n_ok
    FROM   sold_src s
),
sold_sz AS (                     -- the size of each sales line (see the header) and its band
    SELECT o.*,
           CASE WHEN o.n_ok AND NOT o.r_ok THEN o.n            -- DimSize holds the real size
                WHEN ss.sz IS NOT NULL      THEN ss.sz         -- exact size of this SKU in the stock history
                WHEN o.r IN ('F/S', 'FS')   THEN o.r           -- free size
                ELSE 'UNKNOWN SIZE' END AS sz,
           CASE WHEN o.r_ok THEN o.n WHEN o.n_ok THEN o.r ELSE o.n END AS band
    FROM   sold_ok o
    LEFT JOIN sku_size ss ON ss."SKUKey" = o."SKUKey"
),
sold_rows AS (                   -- SOLD rows: one per product code + colour + actual size + store + day
    SELECT 'SOLD'::text                       AS row_kind,
           MAX(o."ProductCodeName")::text     AS product_code,
           MAX(o."ProdDescription")::text     AS product_description,
           MAX(o."BrandName")::text           AS brand_name,
           MAX(o."SupplierName")::text        AS supplier_name,
           MAX(o."CategoryName")::text        AS category,
           MAX(o."ColourName")::text          AS colour,
           o.sz                               AS size,
           MAX(o.band)::text                  AS size_range,
           MAX(o."locationName")::text        AS location,
           o."Fulldate"::date                 AS sale_date,
           0::numeric(18,3)                   AS stock_qty,
           SUM(o."SaleQty")::bigint           AS sold_qty
    FROM   sold_sz o
    GROUP  BY UPPER(TRIM(o."ProductCodeName")), UPPER(TRIM(o."ColourName")), UPPER(TRIM(o."locationName")),
              o.sz, o."Fulldate"::date
),
all_rows AS (
    SELECT * FROM stock_rows
    UNION ALL
    SELECT * FROM sold_rows
),
ordered AS (                     -- number for sorting sizes
    SELECT r.*,
           CASE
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
       r.colour, r.size, r.size_range, r.size_order,
       DENSE_RANK() OVER (ORDER BY r.product_code, r.colour, r.size_order, r.size)::bigint AS row_rank,
       r.location, r.sale_date, r.stock_qty, r.sold_qty,
       sd.stock_as_of, a.sales_up_to
FROM   ordered r
CROSS JOIN stock_date sd
CROSS JOIN anchor a
WITH DATA;

-- NULLS NOT DISTINCT: the STOCK rows have no sale_date and are unique too. Lets refresh_all_mvs refresh CONCURRENTLY.
-- size_range is not in the key: it is a property of the row, not part of its identity.
CREATE UNIQUE INDEX ux_mv_stock_sold_by_size
    ON shinde_shoes.mv_stock_sold_by_size (row_kind, product_code, colour, size, location, sale_date) NULLS NOT DISTINCT;
CREATE INDEX ix_mv_stock_sold_by_size_sale_date ON shinde_shoes.mv_stock_sold_by_size (sale_date);

COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_stock_sold_by_size IS
    'Available stock and sold pieces by product code + colour + actual size (+ size band size_range) + store. STOCK rows carry stock_qty, SOLD rows carry sold_qty per day. See db/migrations/088.';

-- refresh_all_mvs with mv_stock_sold_by_size in scope 'all' (level 2) and scope 'stock'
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
