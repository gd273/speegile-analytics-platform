-- 074_mv_sales_detail_enriched_full.sql
-- Second "enriched" sales view: everything mv_sales_detail_enriched has (same columns, same names)
-- PLUS every dimension key and the values the first one lacks (SizeKey/SizeRange, BrandKey, SupplierKey,
-- ColourKey/ColourCode, ProductCodeKey, SubCategoryKey/Code, CategoryKey/Code, SalesPersonKey, TimeKey/Time,
-- GSTIN, PurchaseDate and the bill-level columns). One row per bill line, same rows as the first view.
-- mv_sales_detail_enriched itself is NOT changed. Registered in refresh_all_mvs (scope 'all' only:
-- it reads sales tables, not stock). Rollback: 074_mv_sales_detail_enriched_full_rollback.sql
BEGIN;

DO $$
BEGIN
    IF to_regclass('shinde_shoes.mv_sales_detail_enriched_full') IS NOT NULL THEN
        RAISE EXCEPTION '074: shinde_shoes.mv_sales_detail_enriched_full already exists -- stopping.';
    END IF;
END $$;

CREATE MATERIALIZED VIEW shinde_shoes.mv_sales_detail_enriched_full AS
 SELECT fsd."BillNoKey",
    fsd."BillLineNo",
    fsm."Og_BillNo",
    fsd.row_no,
    fsd."SKUKey",
    fsd."SaleQty",
    fsd."NetAmount",
    fsd."SKUMRP",
    fsd."SKUSELLPRICE",
    fsd."BillDiscount",
    fsd."TotalDiscountAmount",
    fsd."TaxableAmount",
    fsd."TaxRate",
    fsd."TaxAmount",
    fsd."BSaleStatus",
    fsd."DisplayStockDays",
    b.bucket_name AS stock_age_bucket,
    b.bucket_code AS stock_age_bucket_code,
    dd."DateKey",
    dd."Fulldate",
    dd."CalendarYear",
    dd."CalendarQuarter",
    dd."CalendarQuarterName",
    dd."CalendarMonth",
    dd."CalendarMonthName",
    dd."CalendarDay",
    dd."CalendarDayName",
    dd."isWeekend",
    dd."WeekNumber",
    dd."DayOffset",
    dd."MonthOffset",
    dd."QuarterOffset",
    dd."YearOffset",
    dl."LocationKey",
    dl."locationName",
    dp."SKU",
    dp."ProductDesc",
    dp."CategoryDesc",
    dp."MRP",
    dp."SaleRate",
    db."BrandName",
    dsup."SupplierName",
    dsz."SizeName",
    dcol."ColourName",
    dpc."ProductCodeName",
    dpc."ProdDescription",
    dsc."SubCategoryName",
    dc."CategoryName",
    dcu."CustomerKey",
    dcu."MobileNo",
    dcu."Customer",
    dsp."SalesPersonName",
    -- ---- added in 074: every key, and the values the first view does not have ----
    dp."BrandKey",
    dp."SupplierKey",
    dp."SizeKey",
    dp."ColorKey" AS "ColourKey",
    dp."ProductCodeKey",
    dpc."SubCategoryKey",
    dsc."CategoryKey",
    fsm."SalesPersonFrKey" AS "SalesPersonKey",
    fsm."TimeFrKey"        AS "TimeKey",
    dt."Time",
    dsz."SizeRange",
    dcol."ColourCode",
    dsc."SubCategoryCode",
    dc."CategoryCode",
    dcu."GSTIN",
    dp."PurchaseDate",
    fsm."BillNo",
    fsm."BillTime",
    fsm."BILLNetAmount",
    fsm."BILLNetAmountAsIs",
    fsm."NewBillNo",
    fsm."BillComment",
    fsm."BillCounter",
    fsm."BillCreatedBy",
    fsm."BillModifiedBy",
    fsd."LastPurDate",
    fsd.posted_to_stock
   FROM shinde_shoes."FactSalesDetail" fsd
     JOIN shinde_shoes."FactSalesMaster" fsm ON fsd."BillNoKey" = fsm."BillNoKey"
     JOIN shinde_shoes."DimDate" dd ON fsm."DateFrKey" = dd."DateKey"
     JOIN shinde_shoes."DimProduct" dp ON fsd."SKUKey" = dp."SKUKey"
     LEFT JOIN shinde_shoes.dim_stock_age_bucket b ON fsd."DisplayStockDays" >= b.min_days AND (fsd."DisplayStockDays" <= b.max_days OR b.max_days IS NULL)
     LEFT JOIN shinde_shoes."DimLocation" dl ON fsm."LocationFrKey" = dl."LocationKey"
     LEFT JOIN shinde_shoes."DimProductCode" dpc ON dp."ProductCodeKey" = dpc."ProductCodeKey"
     LEFT JOIN shinde_shoes."DimSubCategory" dsc ON dpc."SubCategoryKey" = dsc."SubCategoryKey"
     LEFT JOIN shinde_shoes."DimCategory" dc ON dsc."CategoryKey" = dc."CategoryKey"
     LEFT JOIN shinde_shoes."DimBrand" db ON dp."BrandKey" = db."BrandKey"
     LEFT JOIN shinde_shoes."DimSupplier" dsup ON dp."SupplierKey" = dsup."SupplierKey"
     LEFT JOIN shinde_shoes."DimSize" dsz ON dp."SizeKey" = dsz."SizeKey"
     LEFT JOIN shinde_shoes."DimColour" dcol ON dp."ColorKey" = dcol."ColourKey"
     LEFT JOIN shinde_shoes."DimCustomer" dcu ON fsm."CustomerFrKey" = dcu."CustomerKey"
     LEFT JOIN shinde_shoes."DimSalesPerson" dsp ON fsm."SalesPersonFrKey" = dsp."SalesPersonKey"
     LEFT JOIN shinde_shoes."DimTime" dt ON fsm."TimeFrKey" = dt."TimeKey"
WITH DATA;

CREATE UNIQUE INDEX ux_mv_sales_detail_enriched_full ON shinde_shoes.mv_sales_detail_enriched_full ("BillNoKey", "BillLineNo");
CREATE INDEX ix_mvsdef_fulldate          ON shinde_shoes.mv_sales_detail_enriched_full ("Fulldate");
CREATE INDEX ix_mvsdef_location_fulldate ON shinde_shoes.mv_sales_detail_enriched_full ("LocationKey", "Fulldate");
CREATE INDEX ix_mvsdef_productcode       ON shinde_shoes.mv_sales_detail_enriched_full ("ProductCodeKey");
CREATE INDEX ix_mvsdef_stock_join        ON shinde_shoes.mv_sales_detail_enriched_full ("ProductCodeKey", "ColourKey", "SizeKey", "LocationKey");

COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_sales_detail_enriched_full IS
  'Sales detail with every dimension key and value (superset of mv_sales_detail_enriched). One row per bill line.';

-- refresh_all_mvs: the current version plus the new view in scope 'all', level 1.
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
            'mv_sales_detail_enriched_full',   -- same sources as the one above, with every key and value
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
$procedure$
;

COMMIT;
