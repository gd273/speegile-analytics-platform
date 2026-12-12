-- 094: named default rows (key 0) in each dim table: UNKNOWN_CITY, UNKNOWN_CUSTOMER, ...
BEGIN;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM manek_impex_new.dim_city WHERE city_name = 'UNKNOWN_CITY' AND city_key <> 0) THEN RAISE EXCEPTION 'dim_city: a real row already uses the name UNKNOWN_CITY'; END IF;
  IF EXISTS (SELECT 1 FROM manek_impex_new.dim_customer WHERE customer_name = 'UNKNOWN_CUSTOMER' AND customer_key <> 0) THEN RAISE EXCEPTION 'dim_customer: a real row already uses the name UNKNOWN_CUSTOMER'; END IF;
  IF EXISTS (SELECT 1 FROM manek_impex_new.dim_category WHERE category_name = 'UNKNOWN_CATEGORY' AND category_key <> 0) THEN RAISE EXCEPTION 'dim_category: a real row already uses the name UNKNOWN_CATEGORY'; END IF;
  IF EXISTS (SELECT 1 FROM manek_impex_new.dim_product WHERE product_name = 'UNKNOWN_PRODUCT' AND product_key <> 0) THEN RAISE EXCEPTION 'dim_product: a real row already uses the name UNKNOWN_PRODUCT'; END IF;
  IF EXISTS (SELECT 1 FROM manek_impex_new.dim_unit WHERE unit_name = 'UNKNOWN_UNIT' AND unit_key <> 0) THEN RAISE EXCEPTION 'dim_unit: a real row already uses the name UNKNOWN_UNIT'; END IF;
  IF EXISTS (SELECT 1 FROM manek_impex_new.dim_relationship_stage WHERE stagename = 'UNKNOWN_STAGE' AND relationshipstagekey <> 0) THEN RAISE EXCEPTION 'dim_relationship_stage: a real row already uses the name UNKNOWN_STAGE'; END IF;
END $$;

UPDATE manek_impex_new.dim_city SET city_name = 'UNKNOWN_CITY' WHERE city_key = 0;
UPDATE manek_impex_new.dim_customer SET customer_name = 'UNKNOWN_CUSTOMER' WHERE customer_key = 0;
UPDATE manek_impex_new.dim_category SET category_name = 'UNKNOWN_CATEGORY' WHERE category_key = 0;
UPDATE manek_impex_new.dim_product SET product_name = 'UNKNOWN_PRODUCT' WHERE product_key = 0;
UPDATE manek_impex_new.dim_unit SET unit_name = 'UNKNOWN_UNIT' WHERE unit_key = 0;
UPDATE manek_impex_new.dim_relationship_stage SET stagename = 'UNKNOWN_STAGE' WHERE relationshipstagekey = 0;
INSERT INTO manek_impex_new.dim_customer_movement (customermovementkey, movementname, displayorder) VALUES (0, 'UNKNOWN_MOVEMENT', 0) ON CONFLICT DO NOTHING;
-- from/to_month -2 can never match months_since_last_purchase, so sp_process_customer STEP 5 never assigns this row
INSERT INTO manek_impex_new.dim_customer_status (customer_status_key, status_code, from_month, to_month, display_order) VALUES (0, 'UNKNOWN_STATUS', -2, -2, 0) ON CONFLICT DO NOTHING;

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
        VALUES (0, 'UNKNOWN_CATEGORY')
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
        VALUES (0, 'UNKNOWN_CUSTOMER')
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
        VALUES (0, 'UNKNOWN_CITY')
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
        VALUES (0, 'UNKNOWN_PRODUCT', 0)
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
        VALUES (0, 'UNKNOWN_UNIT')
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
    sum(fsd.sale_amount) FILTER (WHERE ((dc.category_name)::text = 'UNKNOWN_CATEGORY'::text)) AS unknown_revenue,
    round(((sum(fsd.sale_amount) FILTER (WHERE ((dc.category_name)::text = 'UNKNOWN_CATEGORY'::text)) / NULLIF(sum(fsd.sale_amount), (0)::numeric)) * (100)::numeric), 2) AS unknown_revenue_pct
   FROM (((manek_impex_new.fact_saleschallan_detail fsd
     JOIN manek_impex_new.dim_category dc ON ((dc.category_key = fsd.prd_category_key)))
     JOIN manek_impex_new.dim_date dd ON ((dd."DateKey" = fsd.date_key)))
     JOIN manek_impex_new.dim_month dm ON (((dm.monthstartdate <= dd."Fulldate") AND (dm.monthenddate >= dd."Fulldate"))))
  GROUP BY dm.monthkey, dm.yearmonth;
CREATE UNIQUE INDEX ux_mv_profitability_monthly ON manek_impex_new.mv_profitability_monthly USING btree (monthkey);

COMMIT;
