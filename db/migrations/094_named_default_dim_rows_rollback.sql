-- Rollback 094
BEGIN;

UPDATE manek_impex_new.dim_city SET city_name = 'UNKNOWN' WHERE city_key = 0;
UPDATE manek_impex_new.dim_customer SET customer_name = 'UNKNOWN' WHERE customer_key = 0;
UPDATE manek_impex_new.dim_category SET category_name = 'UNKNOWN' WHERE category_key = 0;
UPDATE manek_impex_new.dim_product SET product_name = 'UNKNOWN' WHERE product_key = 0;
UPDATE manek_impex_new.dim_unit SET unit_name = 'UNKNOWN' WHERE unit_key = 0;
UPDATE manek_impex_new.dim_relationship_stage SET stagename = 'Unknown' WHERE relationshipstagekey = 0;
DELETE FROM manek_impex_new.dim_customer_movement WHERE customermovementkey = 0;
DELETE FROM manek_impex_new.dim_customer_status WHERE customer_status_key = 0;

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_reset_dims_and_facts()
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_table  TEXT;
    v_tables TEXT[] := ARRAY[
        'manek_impex_new.dim_customer',
        'manek_impex_new.dim_city',
        'manek_impex_new.dim_category',
        'manek_impex_new.dim_product',
        'manek_impex_new.dim_unit',
        'manek_impex_new.fact_saleschallan_master',
        'manek_impex_new.fact_saleschallan_detail'
        -- dim_date deliberately excluded — never touched by this procedure
    ];
    v_rows INT;
BEGIN
    -- ------------------------------------------------------------------
    -- 1. TRUNCATE — skips any table that doesn't exist yet
    -- ------------------------------------------------------------------
    FOREACH v_table IN ARRAY v_tables LOOP
        IF to_regclass(v_table) IS NOT NULL THEN
            EXECUTE format('TRUNCATE TABLE %s RESTART IDENTITY CASCADE;', v_table);
            RAISE NOTICE 'Truncated %', v_table;
        ELSE
            RAISE NOTICE 'Skipped % (does not exist yet)', v_table;
        END IF;
    END LOOP;

    -- ------------------------------------------------------------------
    -- 2. REBUILD DEFAULT "UNKNOWN" ROWS AT KEY = 0
    --    Order matters: dim_category's default row must exist before
    --    dim_product's, since dim_product.category_key is NOT NULL and
    --    has a foreign key back to dim_category.
    -- ------------------------------------------------------------------

    -- dim_category
    IF to_regclass('manek_impex_new.dim_category') IS NULL THEN
        RAISE NOTICE 'SKIPPED dim_category default row — table does not exist. Run dim_category.sql first.';
    ELSE
        INSERT INTO manek_impex_new.dim_category (category_key, category_name)
        VALUES (0, 'UNKNOWN')
        ON CONFLICT (category_key) DO NOTHING;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        IF v_rows = 1 THEN
            RAISE NOTICE 'dim_category: default row (key 0) inserted.';
        ELSE
            RAISE NOTICE 'dim_category: default row (key 0) already existed — no insert needed.';
        END IF;
    END IF;

    -- dim_customer
    IF to_regclass('manek_impex_new.dim_customer') IS NULL THEN
        RAISE NOTICE 'SKIPPED dim_customer default row — table does not exist. Run dim_customer.sql first.';
    ELSE
        INSERT INTO manek_impex_new.dim_customer (customer_key, customer_name)
        VALUES (0, 'UNKNOWN')
        ON CONFLICT (customer_key) DO NOTHING;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        IF v_rows = 1 THEN
            RAISE NOTICE 'dim_customer: default row (key 0) inserted.';
        ELSE
            RAISE NOTICE 'dim_customer: default row (key 0) already existed — no insert needed.';
        END IF;
    END IF;

    -- dim_city
    IF to_regclass('manek_impex_new.dim_city') IS NULL THEN
        RAISE NOTICE 'SKIPPED dim_city default row — table does not exist. Run dim_city.sql first.';
    ELSE
        INSERT INTO manek_impex_new.dim_city (city_key, city_name)
        VALUES (0, 'UNKNOWN')
        ON CONFLICT (city_key) DO NOTHING;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        IF v_rows = 1 THEN
            RAISE NOTICE 'dim_city: default row (key 0) inserted.';
        ELSE
            RAISE NOTICE 'dim_city: default row (key 0) already existed — no insert needed.';
        END IF;
    END IF;

    -- dim_product (needs dim_category's key-0 row to already exist, handled above)
    IF to_regclass('manek_impex_new.dim_product') IS NULL THEN
        RAISE NOTICE 'SKIPPED dim_product default row — table does not exist. Run dim_product.sql first.';
    ELSE
        INSERT INTO manek_impex_new.dim_product (product_key, product_name, category_key)
        VALUES (0, 'UNKNOWN', 0)
        ON CONFLICT (product_key) DO NOTHING;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        IF v_rows = 1 THEN
            RAISE NOTICE 'dim_product: default row (key 0) inserted.';
        ELSE
            RAISE NOTICE 'dim_product: default row (key 0) already existed — no insert needed.';
        END IF;
    END IF;

    -- dim_unit
    IF to_regclass('manek_impex_new.dim_unit') IS NULL THEN
        RAISE NOTICE 'SKIPPED dim_unit default row — table does not exist. Run dim_unit.sql first.';
    ELSE
        INSERT INTO manek_impex_new.dim_unit (unit_key, unit_name)
        VALUES (0, 'UNKNOWN')
        ON CONFLICT (unit_key) DO NOTHING;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        IF v_rows = 1 THEN
            RAISE NOTICE 'dim_unit: default row (key 0) inserted.';
        ELSE
            RAISE NOTICE 'dim_unit: default row (key 0) already existed — no insert needed.';
        END IF;
    END IF;

    RAISE NOTICE 'sp_reset_dims_and_facts complete.';
END;
$procedure$;

DROP MATERIALIZED VIEW IF EXISTS manek_impex_new.mv_profitability_monthly;
CREATE MATERIALIZED VIEW manek_impex_new.mv_profitability_monthly AS
 SELECT dm.monthkey,
    dm.yearmonth,
    sum(fsd.sale_amount) AS total_revenue,
    sum(fsd.net_profit) FILTER (WHERE (fsd.net_profit IS NOT NULL)) AS total_net_profit,
    sum(fsd.sale_amount) FILTER (WHERE (fsd.net_profit IS NOT NULL)) AS revenue_with_cost_data,
    count(*) AS total_lines,
    count(*) FILTER (WHERE (fsd.net_profit IS NULL)) AS lines_missing_cost_data,
    round(((sum(fsd.net_profit) FILTER (WHERE (fsd.net_profit IS NOT NULL)) / NULLIF(sum(fsd.sale_amount) FILTER (WHERE (fsd.net_profit IS NOT NULL)), (0)::numeric)) * (100)::numeric), 2) AS gross_margin_pct,
    sum(fsd.sale_amount) FILTER (WHERE ((dc.category_name)::text = 'UNKNOWN'::text)) AS unknown_revenue,
    round(((sum(fsd.sale_amount) FILTER (WHERE ((dc.category_name)::text = 'UNKNOWN'::text)) / NULLIF(sum(fsd.sale_amount), (0)::numeric)) * (100)::numeric), 2) AS unknown_revenue_pct
   FROM (((manek_impex_new.fact_saleschallan_detail fsd
     JOIN manek_impex_new.dim_category dc ON ((dc.category_key = fsd.prd_category_key)))
     JOIN manek_impex_new.dim_date dd ON ((dd."DateKey" = fsd.date_key)))
     JOIN manek_impex_new.dim_month dm ON (((dm.monthstartdate <= dd."Fulldate") AND (dm.monthenddate >= dd."Fulldate"))))
  GROUP BY dm.monthkey, dm.yearmonth;
CREATE UNIQUE INDEX ux_mv_profitability_monthly ON manek_impex_new.mv_profitability_monthly USING btree (monthkey);

COMMIT;
