-- 093: manek_impex_new functions/procedures referenced the old schema manek_impex; point them (and tenant 5) at manek_impex_new
BEGIN;

CREATE OR REPLACE FUNCTION manek_impex_new.fn_get_or_create_category_key(p_category_name text)
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_clean TEXT;
    v_key   BIGINT;
BEGIN
    v_clean := NULLIF(TRIM(p_category_name), '');
    IF v_clean IS NULL THEN
        RETURN 0;   -- no value given -> fall back to the default "UNKNOWN" row (key 0)
    END IF;

    -- 1. Already exists? Return its key.
    SELECT category_key INTO v_key
    FROM manek_impex_new.dim_category
    WHERE category_name = v_clean;

    IF v_key IS NOT NULL THEN
        RETURN v_key;
    END IF;

    -- 2. Doesn't exist: insert it. ON CONFLICT DO NOTHING covers the case
    --    where another session inserted the same name in between our SELECT
    --    above and this INSERT (a race condition otherwise).
    INSERT INTO manek_impex_new.dim_category (category_name)
    VALUES (v_clean)
    ON CONFLICT (category_name) DO NOTHING
    RETURNING category_key INTO v_key;

    -- 3. If the insert above was skipped (the race condition happened),
    --    v_key is still NULL here — go fetch the key the other session created.
    IF v_key IS NULL THEN
        SELECT category_key INTO v_key
        FROM manek_impex_new.dim_category
        WHERE category_name = v_clean;
    END IF;

    RETURN v_key;
END;
$function$;

CREATE OR REPLACE FUNCTION manek_impex_new.fn_get_or_create_city_key(p_city_name text)
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_clean TEXT;
    v_key   BIGINT;
BEGIN
    v_clean := NULLIF(TRIM(p_city_name), '');
    IF v_clean IS NULL THEN
        RETURN 0;   -- no value given -> fall back to the default "UNKNOWN" row (key 0)
    END IF;

    -- 1. Already exists? Return its key.
    SELECT city_key INTO v_key
    FROM manek_impex_new.dim_city
    WHERE city_name = v_clean;

    IF v_key IS NOT NULL THEN
        RETURN v_key;
    END IF;

    -- 2. Doesn't exist: insert it. ON CONFLICT DO NOTHING covers the case
    --    where another session inserted the same name in between our SELECT
    --    above and this INSERT (a race condition otherwise).
    INSERT INTO manek_impex_new.dim_city (city_name)
    VALUES (v_clean)
    ON CONFLICT (city_name) DO NOTHING
    RETURNING city_key INTO v_key;

    -- 3. If the insert above was skipped (the race condition happened),
    --    v_key is still NULL here — go fetch the key the other session created.
    IF v_key IS NULL THEN
        SELECT city_key INTO v_key
        FROM manek_impex_new.dim_city
        WHERE city_name = v_clean;
    END IF;

    RETURN v_key;
END;
$function$;

CREATE OR REPLACE FUNCTION manek_impex_new.fn_get_or_create_customer_key(p_customer_name text)
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_clean TEXT;
    v_key   BIGINT;
BEGIN
    v_clean := NULLIF(TRIM(p_customer_name), '');
    IF v_clean IS NULL THEN
        RETURN 0;   -- no value given -> fall back to the default "UNKNOWN" row (key 0)
    END IF;

    -- 1. Already exists? Return its key.
    SELECT customer_key INTO v_key
    FROM manek_impex_new.dim_customer
    WHERE customer_name = v_clean;

    IF v_key IS NOT NULL THEN
        RETURN v_key;
    END IF;

    -- 2. Doesn't exist: insert it. ON CONFLICT DO NOTHING covers the case
    --    where another session inserted the same name in between our SELECT
    --    above and this INSERT (a race condition otherwise).
    INSERT INTO manek_impex_new.dim_customer (customer_name)
    VALUES (v_clean)
    ON CONFLICT (customer_name) DO NOTHING
    RETURNING customer_key INTO v_key;

    -- 3. If the insert above was skipped (the race condition happened),
    --    v_key is still NULL here — go fetch the key the other session created.
    IF v_key IS NULL THEN
        SELECT customer_key INTO v_key
        FROM manek_impex_new.dim_customer
        WHERE customer_name = v_clean;
    END IF;

    RETURN v_key;
END;
$function$;

CREATE OR REPLACE FUNCTION manek_impex_new.fn_get_or_create_product_key(p_product_name text, p_category_name text)
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_product_clean TEXT;
    v_category_key  BIGINT;
    v_key           BIGINT;
BEGIN
    v_product_clean := NULLIF(TRIM(p_product_name), '');
    IF v_product_clean IS NULL THEN
        RETURN 0;   -- no value given -> fall back to the default "UNKNOWN" row (key 0)
    END IF;

    -- Resolve (or create) the category first — a product can't exist
    -- without one, since category_key is NOT NULL on this table.
    v_category_key := manek_impex_new.fn_get_or_create_category_key(p_category_name);
    IF v_category_key IS NULL THEN
        -- with fn_get_or_create_category_key now always returning at least 0,
        -- this branch shouldn't trigger anymore — kept as a safety net
        RETURN 0;
    END IF;

    -- 1. Already exists under this exact category? Return its key.
    SELECT product_key INTO v_key
    FROM manek_impex_new.dim_product
    WHERE product_name = v_product_clean
      AND category_key = v_category_key;

    IF v_key IS NOT NULL THEN
        RETURN v_key;
    END IF;

    -- 2. Doesn't exist: insert it. ON CONFLICT DO NOTHING covers the case
    --    where another session inserted the same (name, category) pair in
    --    between our SELECT above and this INSERT (a race condition otherwise).
    INSERT INTO manek_impex_new.dim_product (product_name, category_key)
    VALUES (v_product_clean, v_category_key)
    ON CONFLICT (product_name, category_key) DO NOTHING
    RETURNING product_key INTO v_key;

    -- 3. If the insert above was skipped (the race condition happened),
    --    v_key is still NULL here — go fetch the key the other session created.
    IF v_key IS NULL THEN
        SELECT product_key INTO v_key
        FROM manek_impex_new.dim_product
        WHERE product_name = v_product_clean
          AND category_key = v_category_key;
    END IF;

    RETURN v_key;
END;
$function$;

CREATE OR REPLACE FUNCTION manek_impex_new.fn_get_or_create_unit_key(p_unit_name text)
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_clean TEXT;
    v_key   BIGINT;
BEGIN
    v_clean := NULLIF(TRIM(p_unit_name), '');
    IF v_clean IS NULL THEN
        RETURN 0;   -- no value given -> fall back to the default "UNKNOWN" row (key 0)
    END IF;

    -- 1. Already exists? Return its key.
    SELECT unit_key INTO v_key
    FROM manek_impex_new.dim_unit
    WHERE unit_name = v_clean;

    IF v_key IS NOT NULL THEN
        RETURN v_key;
    END IF;

    -- 2. Doesn't exist: insert it. ON CONFLICT DO NOTHING covers the case
    --    where another session inserted the same name in between our SELECT
    --    above and this INSERT (a race condition otherwise).
    INSERT INTO manek_impex_new.dim_unit (unit_name)
    VALUES (v_clean)
    ON CONFLICT (unit_name) DO NOTHING
    RETURNING unit_key INTO v_key;

    -- 3. If the insert above was skipped (the race condition happened),
    --    v_key is still NULL here — go fetch the key the other session created.
    IF v_key IS NULL THEN
        SELECT unit_key INTO v_key
        FROM manek_impex_new.dim_unit
        WHERE unit_name = v_clean;
    END IF;

    RETURN v_key;
END;
$function$;

CREATE OR REPLACE FUNCTION manek_impex_new."Fn_Populate_DimDate"(p_start_date date DEFAULT '2024-01-01'::date, p_end_date date DEFAULT '2024-12-31'::date)
 RETURNS TABLE(records_inserted bigint, date_range_start date, date_range_end date)
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_current_date DATE;
    v_count BIGINT := 0;
	print_notice boolean;
BEGIN
	 print_notice := false;

	if print_notice then
    	RAISE NOTICE 'Starting DimDate population from % to %', p_start_date, p_end_date;
	end if;

    /* Loop through each date in the range */
    v_current_date := p_start_date;

    WHILE v_current_date <= p_end_date LOOP

        /* Insert date with all calculated attributes */
        INSERT INTO "manek_impex_new"."DimDate" (
            "Fulldate",
            "CalendarYear",
            "CalendarQuarter",
            "CalendarQuarterName",
            "CalendarMonth",
            "CalendarMonthName",
            "CalendarDay",
            "CalendarDayName",
            "isWeekend",
            "WeekNumber"
        )
        VALUES (
            v_current_date,
            EXTRACT(YEAR FROM v_current_date)::INT,
            EXTRACT(QUARTER FROM v_current_date)::INT,
            'Q' || EXTRACT(QUARTER FROM v_current_date),
            EXTRACT(MONTH FROM v_current_date)::INT,
            TRIM(TO_CHAR(v_current_date, 'Month')),
            EXTRACT(DAY FROM v_current_date)::INT,
            TRIM(TO_CHAR(v_current_date, 'Day')),
            CASE WHEN EXTRACT(DOW FROM v_current_date) IN (0, 6) THEN TRUE ELSE FALSE END,
            TO_CHAR(v_current_date, 'IW')
        )
        ON CONFLICT ("Fulldate") DO NOTHING;

        /* Check if row was inserted */
        IF FOUND THEN
            v_count := v_count + 1;
        END IF;

        /* Move to next date */
        v_current_date := v_current_date + INTERVAL '1 day';

    END LOOP;
	if print_notice then
    	RAISE NOTICE 'DimDate population complete. % records inserted.', v_count;
	end if;

    /* Return summary */
    RETURN QUERY SELECT v_count, p_start_date, p_end_date;

EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Error populating DimDate: %', SQLERRM;
    RETURN QUERY SELECT 0::BIGINT, p_start_date, p_end_date;
END;
$function$;

CREATE OR REPLACE FUNCTION manek_impex_new.fn_validate_stg_facts_etl(p_from_month integer, p_to_month integer)
 RETURNS TABLE(kpi_order integer, month_key integer, "Mth" text, "KPI" text, "STG_Value" numeric, "Fact_Value" numeric, "Difference" numeric, "Verification" text)
 LANGUAGE sql
AS $function$
WITH
months AS
(
    SELECT
        (EXTRACT(YEAR FROM d)::INT * 100 + EXTRACT(MONTH FROM d)::INT) AS month_key,
        TO_CHAR(d, 'Mon-YYYY') AS "Mth"
    FROM generate_series(
             TO_DATE(p_from_month::TEXT, 'YYYYMM'),
             TO_DATE(p_to_month::TEXT, 'YYYYMM'),
             INTERVAL '1 month'
         ) AS d
)

-------------------------------------------------------------------------------
-- CUSTOMER COUNT
-------------------------------------------------------------------------------
SELECT
    1 AS kpi_order,
    mo.month_key,
    mo."Mth",
    'Customers' AS "KPI",

    (
        SELECT COUNT(DISTINCT s.customer_name)
        FROM manek_impex_new.stg_2 s
        WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key
    )::NUMERIC(18,3) AS "STG_Value",

    (
        SELECT COUNT(DISTINCT m.customer_key)
        FROM manek_impex_new.fact_saleschallan_master m
        JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
        WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key
    )::NUMERIC(18,3) AS "Fact_Value",

    (
        (SELECT COUNT(DISTINCT m.customer_key)
         FROM manek_impex_new.fact_saleschallan_master m
         JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
         WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        -
        (SELECT COUNT(DISTINCT s.customer_name)
         FROM manek_impex_new.stg_2 s
         WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
    )::NUMERIC(18,3) AS "Difference",

    CASE
        WHEN
            (SELECT COUNT(DISTINCT s.customer_name)
             FROM manek_impex_new.stg_2 s
             WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
            =
            (SELECT COUNT(DISTINCT m.customer_key)
             FROM manek_impex_new.fact_saleschallan_master m
             JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
             WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        THEN 'MATCH'
        ELSE 'MISMATCH'
    END AS "Verification"
FROM months mo

UNION ALL

-------------------------------------------------------------------------------
-- REVENUE  (sale_amount)
-------------------------------------------------------------------------------
SELECT
    2, mo.month_key, mo."Mth", 'Revenue',

    (
        SELECT COALESCE(SUM(s.sale_amount), 0)
        FROM manek_impex_new.stg_2 s
        WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key
    )::NUMERIC(18,3),

    (
        SELECT COALESCE(SUM(m.total_sale_amount), 0)
        FROM manek_impex_new.fact_saleschallan_master m
        JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
        WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key
    )::NUMERIC(18,3),

    (
        (SELECT COALESCE(SUM(m.total_sale_amount), 0)
         FROM manek_impex_new.fact_saleschallan_master m
         JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
         WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        -
        (SELECT COALESCE(SUM(s.sale_amount), 0)
         FROM manek_impex_new.stg_2 s
         WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
    )::NUMERIC(18,3) AS "Difference",

    CASE
        WHEN
            (SELECT COALESCE(SUM(s.sale_amount), 0)
             FROM manek_impex_new.stg_2 s
             WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
            =
            (SELECT COALESCE(SUM(m.total_sale_amount), 0)
             FROM manek_impex_new.fact_saleschallan_master m
             JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
             WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        THEN 'MATCH'
        ELSE 'MISMATCH'
    END
FROM months mo

UNION ALL

-------------------------------------------------------------------------------
-- ORDERS  (distinct challans)
-------------------------------------------------------------------------------
SELECT
    3, mo.month_key, mo."Mth", 'Orders',

    (
        SELECT COUNT(DISTINCT s.new_challan_no)
        FROM manek_impex_new.stg_2 s
        WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key
    )::NUMERIC(18,3),

    (
        -- fact_saleschallan_master is already one row per challan,
        -- so a plain COUNT(*) is the equivalent here
        SELECT COUNT(*)
        FROM manek_impex_new.fact_saleschallan_master m
        JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
        WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key
    )::NUMERIC(18,3),

    (
        (SELECT COUNT(*)
         FROM manek_impex_new.fact_saleschallan_master m
         JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
         WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        -
        (SELECT COUNT(DISTINCT s.new_challan_no)
         FROM manek_impex_new.stg_2 s
         WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
    )::NUMERIC(18,3) AS "Difference",

    CASE
        WHEN
            (SELECT COUNT(DISTINCT s.new_challan_no)
             FROM manek_impex_new.stg_2 s
             WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
            =
            (SELECT COUNT(*)
             FROM manek_impex_new.fact_saleschallan_master m
             JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
             WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        THEN 'MATCH'
        ELSE 'MISMATCH'
    END
FROM months mo

UNION ALL

-------------------------------------------------------------------------------
-- QUANTITY  (sale_qty)
-------------------------------------------------------------------------------
SELECT
    4, mo.month_key, mo."Mth", 'Qty',

    (
        SELECT COALESCE(SUM(s.sale_qty), 0)
        FROM manek_impex_new.stg_2 s
        WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key
    )::NUMERIC(18,3),

    (
        SELECT COALESCE(SUM(d.sale_qty), 0)
        FROM manek_impex_new.fact_saleschallan_detail d
        JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
        JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
        WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key
    )::NUMERIC(18,3),

    (
        (SELECT COALESCE(SUM(d.sale_qty), 0)
         FROM manek_impex_new.fact_saleschallan_detail d
         JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
         JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
         WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        -
        (SELECT COALESCE(SUM(s.sale_qty), 0)
         FROM manek_impex_new.stg_2 s
         WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
    )::NUMERIC(18,3) AS "Difference",

    CASE
        WHEN
            (SELECT COALESCE(SUM(s.sale_qty), 0)
             FROM manek_impex_new.stg_2 s
             WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
            =
            (SELECT COALESCE(SUM(d.sale_qty), 0)
             FROM manek_impex_new.fact_saleschallan_detail d
             JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
             JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
             WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        THEN 'MATCH'
        ELSE 'MISMATCH'
    END
FROM months mo

UNION ALL

-------------------------------------------------------------------------------
-- PIECES  (sale_pieces)
-------------------------------------------------------------------------------
SELECT
    5, mo.month_key, mo."Mth", 'Pieces',

    (
        SELECT COALESCE(SUM(s.sale_pieces), 0)
        FROM manek_impex_new.stg_2 s
        WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key
    )::NUMERIC(18,3),

    (
        SELECT COALESCE(SUM(d.sale_pieces), 0)
        FROM manek_impex_new.fact_saleschallan_detail d
        JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
        JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
        WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key
    )::NUMERIC(18,3),

    (
        (SELECT COALESCE(SUM(d.sale_pieces), 0)
         FROM manek_impex_new.fact_saleschallan_detail d
         JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
         JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
         WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        -
        (SELECT COALESCE(SUM(s.sale_pieces), 0)
         FROM manek_impex_new.stg_2 s
         WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
    )::NUMERIC(18,3) AS "Difference",

    CASE
        WHEN
            (SELECT COALESCE(SUM(s.sale_pieces), 0)
             FROM manek_impex_new.stg_2 s
             WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
            =
            (SELECT COALESCE(SUM(d.sale_pieces), 0)
             FROM manek_impex_new.fact_saleschallan_detail d
             JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
             JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
             WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        THEN 'MATCH'
        ELSE 'MISMATCH'
    END
FROM months mo

UNION ALL

-------------------------------------------------------------------------------
-- NET PROFIT  (fact-only calculation — recomputed from stg_2 raw columns
-- as the "expected" value, since there's no source column to compare
-- against; formula matches sp_process_data() exactly)
-------------------------------------------------------------------------------
SELECT
    6, mo.month_key, mo."Mth", 'Net Profit',

    (
        SELECT COALESCE(SUM(
            ((s.sale_rate - s.purchase_rate) * s.sale_qty)
                - COALESCE(s.gst_exp, 0)
                - COALESCE(s.tempo, 0)
                + COALESCE(s.delivery_chrgs_paid_by_party, 0)
        ), 0)
        FROM manek_impex_new.stg_2 s
        WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key
    )::NUMERIC(18,3) AS "STG_Value",

    (
        SELECT COALESCE(SUM(d.net_profit), 0)
        FROM manek_impex_new.fact_saleschallan_detail d
        JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
        JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
        WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key
    )::NUMERIC(18,3) AS "Fact_Value",

    (
        (SELECT COALESCE(SUM(d.net_profit), 0)
         FROM manek_impex_new.fact_saleschallan_detail d
         JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
         JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
         WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        -
        (SELECT COALESCE(SUM(
            ((s.sale_rate - s.purchase_rate) * s.sale_qty)
                - COALESCE(s.gst_exp, 0)
                - COALESCE(s.tempo, 0)
                + COALESCE(s.delivery_chrgs_paid_by_party, 0)
         ), 0)
         FROM manek_impex_new.stg_2 s
         WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
    )::NUMERIC(18,3) AS "Difference",

    CASE
        WHEN
            (SELECT COALESCE(SUM(
                ((s.sale_rate - s.purchase_rate) * s.sale_qty)
                    - COALESCE(s.gst_exp, 0)
                    - COALESCE(s.tempo, 0)
                    + COALESCE(s.delivery_chrgs_paid_by_party, 0)
             ), 0)
             FROM manek_impex_new.stg_2 s
             WHERE (EXTRACT(YEAR FROM s.sale_date)::INT * 100 + EXTRACT(MONTH FROM s.sale_date)::INT) = mo.month_key)
            =
            (SELECT COALESCE(SUM(d.net_profit), 0)
             FROM manek_impex_new.fact_saleschallan_detail d
             JOIN manek_impex_new.fact_saleschallan_master m ON m.saleschallan_master_key = d.saleschallan_master_key
             JOIN manek_impex_new.dim_date dd ON dd."DateKey" = m.date_key
             WHERE (EXTRACT(YEAR FROM dd."Fulldate")::INT * 100 + EXTRACT(MONTH FROM dd."Fulldate")::INT) = mo.month_key)
        THEN 'MATCH'
        ELSE 'MISMATCH'
    END
FROM months mo

ORDER BY
    month_key,
    kpi_order;

$function$;

CREATE OR REPLACE FUNCTION manek_impex_new.fn_verify_totals()
 RETURNS TABLE(metric text, stg_2_total numeric, fact_total numeric)
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_min_id BIGINT;
    v_max_id BIGINT;
BEGIN
    SELECT MIN(stg_2_id), MAX(stg_2_id) INTO v_min_id, v_max_id FROM manek_impex_new.stg_2;

    RETURN QUERY
    -- columns that exist as-is in both stg_2 and fact_saleschallan_detail
    SELECT 'sale_pieces'::TEXT,
           (SELECT SUM(sale_pieces) FROM manek_impex_new.stg_2),
           (SELECT SUM(sale_pieces) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'sale_qty',
           (SELECT SUM(sale_qty) FROM manek_impex_new.stg_2),
           (SELECT SUM(sale_qty) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'purchase_rate',
           (SELECT SUM(purchase_rate) FROM manek_impex_new.stg_2),
           (SELECT SUM(purchase_rate) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'sale_rate',
           (SELECT SUM(sale_rate) FROM manek_impex_new.stg_2),
           (SELECT SUM(sale_rate) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'gst_exp',
           (SELECT SUM(gst_exp) FROM manek_impex_new.stg_2),
           (SELECT SUM(gst_exp) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'tempo',
           (SELECT SUM(tempo) FROM manek_impex_new.stg_2),
           (SELECT SUM(tempo) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'delivery_chrgs_paid_by_party',
           (SELECT SUM(delivery_chrgs_paid_by_party) FROM manek_impex_new.stg_2),
           (SELECT SUM(delivery_chrgs_paid_by_party) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'sale_amount',
           (SELECT SUM(sale_amount) FROM manek_impex_new.stg_2),
           (SELECT SUM(sale_amount) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    -- these three only exist in the fact table — calculated during
    -- Procedure 2, not present in stg_2 or the source file at all
    SELECT 'diff_amt (fact-only, calculated)',
           NULL,
           (SELECT SUM(diff_amt) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'net_profit (fact-only, calculated)',
           NULL,
           (SELECT SUM(net_profit) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id)
    UNION ALL
    SELECT 'row_count',
           (SELECT COUNT(*) FROM manek_impex_new.stg_2),
           (SELECT COUNT(*) FROM manek_impex_new.fact_saleschallan_detail WHERE stg_2_id BETWEEN v_min_id AND v_max_id);
END;
$function$;

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_customer_etl(IN p_from_month integer DEFAULT NULL::integer, IN p_to_month integer DEFAULT NULL::integer, IN p_debug boolean DEFAULT false)
 LANGUAGE plpgsql
AS $procedure$
/******************************************************************************
Procedure Name : sp_customer_etl

Module         : Customer Analytics

Purpose
-------
Wrapper procedure for Customer Analytics ETL.

This is the ONLY public procedure to be executed by
developers, scheduler or production jobs.

Processing Flow
---------------
Determine Month(s)
        ↓
Prepare Monthly Dataset
        ↓
Process Customer Analytics
        ↓
Commit

Parameters
----------
p_from_month

    NULL = Process pending months from ETL Control

    YYYYMM = Starting Month

p_to_month

    NULL = Same as From Month

    YYYYMM = Ending Month

p_debug

    TRUE  = Print debug information

    FALSE = Silent execution

Examples
--------

CALL sp_customer_etl(NULL,NULL,TRUE);

CALL sp_customer_etl(202401,NULL,TRUE);

CALL sp_customer_etl(202401,202403,TRUE);

Modification History
--------------------
Version     Date        Author      Remarks
----------  ----------  ----------  ------------------------------------------
1.0         02-Aug-26   SAF         Initial Version
1.1         04-Aug-26   SAF         Added Month Range Processing

******************************************************************************/

DECLARE

    v_month_key     INTEGER;

BEGIN

    SET LOCAL search_path TO manek_impex_new;

    --------------------------------------------------------------------------
    -- SAF-CUST-ETL-000
    -- Validate Parameters
    --------------------------------------------------------------------------

    IF p_from_month IS NOT NULL
       AND p_to_month IS NOT NULL
       AND p_from_month > p_to_month
    THEN

        RAISE EXCEPTION
            'From Month (%) cannot be greater than To Month (%)',
            p_from_month,
            p_to_month;

    END IF;

    --------------------------------------------------------------------------
    -- Default To Month
    --------------------------------------------------------------------------

    IF p_from_month IS NOT NULL
       AND p_to_month IS NULL
    THEN

        p_to_month := p_from_month;

    END IF;

    --------------------------------------------------------------------------
    -- Debug
    --------------------------------------------------------------------------

    IF p_debug THEN

        RAISE NOTICE '';
        RAISE NOTICE '======================================================';
        RAISE NOTICE 'SAF : CUSTOMER ETL';
        RAISE NOTICE '======================================================';
        RAISE NOTICE 'From Month : %', p_from_month;
        RAISE NOTICE 'To Month   : %', p_to_month;
        RAISE NOTICE '======================================================';
        RAISE NOTICE '';

    END IF;

    --------------------------------------------------------------------------
    -- CASE 1
    -- Process User Supplied Month / Month Range
    --------------------------------------------------------------------------

    IF p_from_month IS NOT NULL THEN

        FOR v_month_key IN

			SELECT monthkey
			
			FROM manek_impex_new.dim_month
			
			WHERE monthkey BETWEEN p_from_month
			                  AND p_to_month
			
			ORDER BY monthkey

        LOOP

            IF p_debug THEN

                RAISE NOTICE '';
                RAISE NOTICE '----------------------------------------';
                RAISE NOTICE 'Processing Month : %', v_month_key;
                RAISE NOTICE '----------------------------------------';

            END IF;

            CALL manek_impex_new.sp_prepare_customer_month
            (
                v_month_key,
                p_debug
            );

            CALL manek_impex_new.sp_process_customer
            (
                v_month_key,
                p_debug
            );

			INSERT INTO manek_impex_new.etl_month_control
			(
			    month_key,
			    month_status,
			    first_loaded_at,
			    last_loaded_at,
			    load_count,
			    records_loaded,
			    updated_at
			)
			VALUES
			(
			    v_month_key,
			    'SUCCESS',
			    clock_timestamp(),
			    clock_timestamp(),
			    1,
			    (
					SELECT COUNT(*)
					FROM manek_impex_new.fact_customer_month
					WHERE snapshotmonthkey = v_month_key
			    ),
			    clock_timestamp()
			)
			ON CONFLICT (month_key)
			DO UPDATE
			SET
			    month_status    = 'SUCCESS',
			    last_loaded_at  = clock_timestamp(),
			    load_count      = manek_impex_new.etl_month_control.load_count + 1,
			    records_loaded  =
			    (
				    SELECT COUNT(*)
				    FROM manek_impex_new.fact_customer_month
				    WHERE snapshotmonthkey = v_month_key
			    ),
			    updated_at      = clock_timestamp();

        END LOOP;

        RETURN;

    END IF;

	    --------------------------------------------------------------------------
    -- CASE 2
    -- Process New Months
    --
    -- Business Rule
    -- -------------
    -- Process all months available in Fact Detail that are
    -- greater than the last successfully processed month.
	
	-- Design Note
	-- -------------
	-- Customer Analytics is rebuilt from Fact Detail.
	--
	-- Staging tables are intentionally NOT used because they are transient
	-- and may not contain historical data.
	--
	-- To rebuild Customer Analytics:
	--
	-- 1. TRUNCATE fact_customer_month
	-- 2. TRUNCATE fact_customer_summary
	-- 3. TRUNCATE etl_month_control
	-- 4. CALL sp_customer_etl();
    --------------------------------------------------------------------------

    FOR v_month_key IN

        SELECT DISTINCT d.monthkey

        FROM manek_impex_new.fact_saleschallan_detail d

        WHERE d.monthkey >
        (
            SELECT COALESCE(MAX(month_key),0)

            FROM manek_impex_new.etl_month_control

            WHERE month_status = 'SUCCESS'
        )

        ORDER BY d.monthkey

    LOOP

        IF p_debug THEN

            RAISE NOTICE '';
            RAISE NOTICE '----------------------------------------';
            RAISE NOTICE 'Processing Month : %', v_month_key;
            RAISE NOTICE '----------------------------------------';

        END IF;

        CALL manek_impex_new.sp_prepare_customer_month
        (
            v_month_key,
            p_debug
        );

        CALL manek_impex_new.sp_process_customer
        (
            v_month_key,
            p_debug
        );

        ----------------------------------------------------------------------
        -- SAF-CUST-ETL-100
        -- Update ETL Control
        ----------------------------------------------------------------------

        INSERT INTO manek_impex_new.etl_month_control
        (
            month_key,
            month_status,
            first_loaded_at,
            last_loaded_at,
            load_count,
            records_loaded,
            created_at,
            updated_at
        )

        VALUES
        (
            v_month_key,

            'SUCCESS',

            clock_timestamp(),
            clock_timestamp(),

            1,

            (
                SELECT COUNT(*)
                FROM manek_impex_new.fact_saleschallan_detail
                WHERE monthkey = v_month_key
            ),

            clock_timestamp(),
            clock_timestamp()
        )

        ON CONFLICT (month_key)

        DO UPDATE

        SET

            month_status = 'SUCCESS',

            last_loaded_at = clock_timestamp(),

            load_count = manek_impex_new.etl_month_control.load_count + 1,

            records_loaded = EXCLUDED.records_loaded,

            remarks = NULL,

            updated_at = clock_timestamp();

    END LOOP;

END;
$procedure$;

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_post_load_refresh(IN p_debug boolean DEFAULT false)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_from_month   integer;
    v_to_month     integer;
    v_run_id       bigint;
    v_challans     bigint;
    v_revenue      numeric(18,2);
    v_fact_challan bigint;
    v_fact_revenue numeric(18,2);
    v_missing      bigint;
    v_max_snapshot integer;
    v_customers    integer;
    v_lost         integer;
    v_at_risk      integer;
BEGIN
    -- 1. one rebuild at a time
    PERFORM pg_advisory_xact_lock(hashtext('manek_impex_new.post_load_refresh'));

    -- 2. month range of the sales facts
    SELECT min(dm.monthkey), max(dm.monthkey)
    INTO   v_from_month, v_to_month
    FROM   manek_impex_new.fact_saleschallan_detail fsd
    JOIN   manek_impex_new.dim_date  dd ON dd."DateKey" = fsd.date_key
    JOIN   manek_impex_new.dim_month dm ON dd."Fulldate" BETWEEN dm.monthstartdate AND dm.monthenddate;

    IF v_from_month IS NULL THEN
        RAISE EXCEPTION 'sp_post_load_refresh: no sales found in fact_saleschallan_detail';
    END IF;

    -- 3. run log
    INSERT INTO manek_impex_new.etl_run_log (from_month, to_month)
    VALUES (v_from_month, v_to_month)
    RETURNING run_id INTO v_run_id;

    -- 4. full rebuild (the per-month customer procedures are not safe to re-run for a month)
    TRUNCATE manek_impex_new.fact_customer_month,
             manek_impex_new.fact_customer_summary,
             manek_impex_new.etl_month_control;
    CALL manek_impex_new.sp_customer_etl(v_from_month, v_to_month, p_debug);

    -- 5. validate
    SELECT COALESCE(sum(lifetime_challan_count), 0), COALESCE(sum(lifetime_revenue), 0), count(*)
    INTO   v_challans, v_revenue, v_customers
    FROM   manek_impex_new.fact_customer_summary;

    SELECT count(*), COALESCE(sum(total_sale_amount), 0)
    INTO   v_fact_challan, v_fact_revenue
    FROM   manek_impex_new.fact_saleschallan_master;

    IF v_challans <> v_fact_challan THEN
        RAISE EXCEPTION 'sp_post_load_refresh (% - %): lifetime challans % <> challans in sales facts %',
            v_from_month, v_to_month, v_challans, v_fact_challan;
    END IF;
    IF abs(v_revenue - v_fact_revenue) > 0.01 THEN
        RAISE EXCEPTION 'sp_post_load_refresh (% - %): lifetime revenue % <> sales facts revenue %',
            v_from_month, v_to_month, v_revenue, v_fact_revenue;
    END IF;

    SELECT count(DISTINCT m.customer_key) INTO v_missing
    FROM   manek_impex_new.fact_saleschallan_master m
    WHERE  NOT EXISTS (SELECT 1 FROM manek_impex_new.fact_customer_summary s WHERE s.customer_key = m.customer_key);
    IF v_missing > 0 THEN
        RAISE EXCEPTION 'sp_post_load_refresh (% - %): % customer(s) in the sales facts have no fact_customer_summary row',
            v_from_month, v_to_month, v_missing;
    END IF;

    SELECT max(snapshotmonthkey) INTO v_max_snapshot FROM manek_impex_new.fact_customer_month;
    IF v_max_snapshot IS DISTINCT FROM v_to_month THEN
        RAISE EXCEPTION 'sp_post_load_refresh (% - %): last customer snapshot month is % (expected %)',
            v_from_month, v_to_month, v_max_snapshot, v_to_month;
    END IF;

    -- 6. refresh every MV
    CALL manek_impex_new.sp_refresh_advanced_kpi_mvs();

    -- 7. finish the log row
    SELECT count(*) FILTER (WHERE customer_status_key = 4), count(*) FILTER (WHERE customer_status_key = 3)
    INTO   v_lost, v_at_risk
    FROM   manek_impex_new.fact_customer_summary;

    UPDATE manek_impex_new.etl_run_log
    SET    finished_at = clock_timestamp(), status = 'SUCCESS', customers = v_customers,
           lifetime_challans = v_challans, lifetime_revenue = v_revenue,
           lost_customers = v_lost, at_risk_customers = v_at_risk
    WHERE  run_id = v_run_id;
END;
$procedure$;

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_process_customer(IN p_month_key integer, IN p_debug boolean DEFAULT false)
 LANGUAGE plpgsql
AS $procedure$

/******************************************************************************
Procedure Name : sp_process_customer

Module         : Customer Analytics

Purpose
-------
Processes Customer Analytics for one Snapshot Month.

This procedure consumes WRK_CUSTOMER_MONTH created by
SP_PREPARE_CUSTOMER_MONTH and prepares the customer level
working dataset used to populate:

    • FACT_CUSTOMER_MONTH
    • FACT_CUSTOMER_SUMMARY

Current Version
---------------
Step 1
    Create WRK_CUSTOMER_PROCESS

Step 2
    Populate WRK_CUSTOMER_PROCESS

Future Versions
---------------
Step 3
    Calculate Customer Status

Step 4
    Calculate Cumulative Metrics

Step 5
    Populate FACT_CUSTOMER_MONTH

Step 6
    Determine Relationship Stage

Step 7
    Determine Customer Movement

Step 8
    Update FACT_CUSTOMER_SUMMARY

Parameters
----------
p_month_key
    Snapshot Month (YYYYMM)

p_debug
    TRUE  = Print processing information
    FALSE = Silent execution

******************************************************************************/

DECLARE

    --------------------------------------------------------------------------
    -- Debug Variables
    --------------------------------------------------------------------------

    v_rows_inserted     		  	INTEGER;
	
	v_total_customers             	INTEGER;

    v_purchasing_customers        	INTEGER;

    v_non_purchasing_customers    	INTEGER;

    v_revenue                     	NUMERIC(18,2);

    v_challan_count                      	INTEGER;

    v_qty                         	NUMERIC(18,3);

    v_pieces                      	INTEGER;

    v_bundles                     	NUMERIC(18,3);

	v_existing_customers    		INTEGER;

	v_new_customers         		INTEGER;
	
	v_duplicate_customers 			INTEGER;
	
	v_lifetime_revenue      		NUMERIC(18,2);

	v_lifetime_challan_count       		INTEGER;

	v_transaction_rows 				INTEGER;

	v_rows_deleted 					INTEGER;

v_active_customers      			INTEGER;
v_atrisk_customers      			INTEGER;
v_lost_customers        			INTEGER;

v_movement 							RECORD;
	--------------------------------------------------------------------------
-- Step 6 Variables
--------------------------------------------------------------------------

v_rows_new_customers        INTEGER;

v_rows_updated_customers    INTEGER;

v_summary_customers         INTEGER;

v_summary_revenue           NUMERIC(18,2);

v_summary_challans            INTEGER;

BEGIN

    -- Idempotency guard: a month already applied to fact_customer_summary must not be processed again
    -- (it would add +1 to months_since_last_purchase and double-add the month's revenue and challans).
    IF EXISTS (SELECT 1 FROM manek_impex_new.fact_customer_summary
               WHERE last_updated_month_key >= p_month_key) THEN
        RAISE EXCEPTION 'Month % already applied to fact_customer_summary. Re-processing requires a full rebuild (CALL manek_impex_new.sp_post_load_refresh()).', p_month_key;
    END IF;


    --------------------------------------------------------------------------
    -- SAF-CUST-PRC-001
    --------------------------------------------------------------------------

    SET LOCAL search_path TO manek_impex_new;

    IF p_debug THEN

        RAISE INFO '';
        RAISE INFO '========================================================';
        RAISE INFO 'SAF : CUSTOMER PROCESS';
        RAISE INFO 'Procedure        : sp_process_customer';
        RAISE INFO 'Processing Month : %', p_month_key;
        RAISE INFO '========================================================';
        RAISE INFO '';

    END IF;

    --------------------------------------------------------------------------
    -- STEP 1
    -- Create Working Table
    --------------------------------------------------------------------------

    DROP TABLE IF EXISTS wrk_customer_process;

    CREATE TEMP TABLE wrk_customer_process
    (
        ------------------------------------------------------------
        -- Snapshot
        ------------------------------------------------------------

        snapshotmonthkey             INTEGER         NOT NULL,

        customerkey                  BIGINT          NOT NULL,

		first_purchase_date_key      INTEGER,
		last_purchase_date_key       INTEGER,

        ------------------------------------------------------------
        -- Monthly Metrics
        ------------------------------------------------------------

        monthrevenue                 NUMERIC(18,2)  NOT NULL DEFAULT 0,

        month_challan_count                  INTEGER         NOT NULL DEFAULT 0,

        monthqty                     NUMERIC(18,2)  NOT NULL DEFAULT 0,

        monthpieces                  INTEGER         NOT NULL DEFAULT 0,

        monthbundles                 NUMERIC(18,2)  NOT NULL DEFAULT 0,

		monthtransaction_rows INTEGER DEFAULT 0,
		
        ------------------------------------------------------------
        -- Cumulative Metrics
        ------------------------------------------------------------

   		lifetime_transaction_rows      INTEGER,
		   
		average_challan_value          NUMERIC(18,2) DEFAULT 0,

        engagement_months            SMALLINT DEFAULT 0,
   
   		lifetimerevenue              NUMERIC(18,2),

        lifetime_challan_count               INTEGER,

        lifetimeqty                  NUMERIC(18,3),

        lifetimepieces               INTEGER,

        lifetimebundles              NUMERIC(18,3),

		lifetime_unique_categories        INTEGER DEFAULT 0,
		lifetime_unique_skus              INTEGER DEFAULT 0,
		average_days_between_purchases    NUMERIC(10,2) DEFAULT 0,

        ------------------------------------------------------------
        -- Customer State
        ------------------------------------------------------------

        months_since_last_purchase   SMALLINT,

        customer_status_key          SMALLINT,
		customer_movement_key        SMALLINT

    ) ON COMMIT DROP;

    --------------------------------------------------------------------------
    -- STEP 2
    -- Populate Working Table
    --
    -- One row per Customer.
    --
    -- Customers having transactions receive monthly metrics from
    -- WRK_CUSTOMER_MONTH.
    --
    -- Customers without transactions receive zero monthly metrics.
    --------------------------------------------------------------------------

 INSERT INTO wrk_customer_process
(
    snapshotmonthkey,
    customerkey,
	
	first_purchase_date_key,
	last_purchase_date_key,

    monthrevenue,
    month_challan_count,
    monthqty,
    monthpieces,
    monthbundles,
	average_challan_value,
	engagement_months,
	monthtransaction_rows,
	lifetime_unique_categories,
	lifetime_unique_skus,
	average_days_between_purchases
)

SELECT

    p_month_key,
    c.customerkey,

	w.first_purchase_date_key,
	w.last_purchase_date_key,

    COALESCE(w.monthrevenue,0),
    COALESCE(w.month_challan_count,0),
    COALESCE(w.monthqty,0),
    COALESCE(w.monthpieces,0),
    COALESCE(w.monthbundles,0),
	0,
	0,
	COALESCE(w.monthtransaction_rows,0),
	0 AS lifetime_unique_categories,
0 AS lifetime_unique_skus,
0 AS average_days_between_purchases

FROM
(
    ----------------------------------------------------------------------
    -- Existing customers
    ----------------------------------------------------------------------
	SELECT customerkey
	FROM manek_impex_new.fact_customer_month
	WHERE snapshotmonthkey =
	(
	    SELECT MAX(snapshotmonthkey)
	    FROM manek_impex_new.fact_customer_month
	    WHERE snapshotmonthkey < p_month_key
	)

    UNION

    ----------------------------------------------------------------------
    -- New customers in current month
    ----------------------------------------------------------------------
    SELECT customerkey
    FROM wrk_customer_month

) c

LEFT JOIN wrk_customer_month w

ON w.customerkey = c.customerkey;

    GET DIAGNOSTICS v_rows_inserted = ROW_COUNT;

	--------------------------------------------------------------------------
	-- STEP 3
	-- Calculate Numeric Measures
	--------------------------------------------------------------------------
	UPDATE wrk_customer_process p
	
	SET
	
	    ----------------------------------------------------------------------
	    -- Lifetime Metrics
	    ----------------------------------------------------------------------
	
		lifetime_transaction_rows =  COALESCE(s.lifetime_transaction_rows,0)
	        + p.monthtransaction_rows,
		
		lifetimerevenue =
	        COALESCE(s.lifetime_revenue,0)
	        + p.monthrevenue,
	
	    lifetime_challan_count =
	        COALESCE(s.lifetime_challan_count,0)
	        + p.month_challan_count,
	
	    lifetimeqty =
	        COALESCE(s.lifetime_qty,0)
	        + p.monthqty,
	
	    lifetimepieces =
	        COALESCE(s.lifetime_pieces,0)
	        + p.monthpieces,
	
	    lifetimebundles =
	        COALESCE(s.lifetime_bundles,0)
	        + p.monthbundles,
		
		lifetime_unique_categories =
		(
		    SELECT COUNT(DISTINCT dp.category_key)
		
		    FROM manek_impex_new.fact_saleschallan_detail fsd
		
		    JOIN manek_impex_new.fact_saleschallan_master fsm
		      ON fsm.saleschallan_master_key = fsd.saleschallan_master_key
		
		    JOIN manek_impex_new.dim_product dp
		      ON dp.product_key = fsd.product_key
		
		    WHERE fsm.customer_key = p.customerkey
		),
		lifetime_unique_skus =
		(
		    SELECT COUNT(DISTINCT fsd.product_key)
		
		    FROM manek_impex_new.fact_saleschallan_detail fsd
		
		    JOIN manek_impex_new.fact_saleschallan_master fsm
		      ON fsm.saleschallan_master_key = fsd.saleschallan_master_key
		
		    WHERE fsm.customer_key = p.customerkey
		),

		---
		--definition
		--Average Days Between Purchases = (last purchase date − first purchase date) / (lifetime challans − 1)
		---
		average_days_between_purchases =
		CASE
		    WHEN (COALESCE(s.lifetime_challan_count,0) + p.month_challan_count) <= 1
		        THEN 0
		
		    ELSE
		    (
		        SELECT
		            ROUND
		            (
		                (
		                    d2."Fulldate"
		                    -
		                    d1."Fulldate"
		                )::NUMERIC
		                /
		                (COALESCE(s.lifetime_challan_count,0) + p.month_challan_count - 1),
		                2
		            )
		
		        FROM manek_impex_new.dim_date d1,
		             manek_impex_new.dim_date d2
		
		        WHERE d1."DateKey" = p.first_purchase_date_key
		          AND d2."DateKey" = p.last_purchase_date_key
		    )
		
		END,

		----------------------------------------------------------------------
	    -- Derived Metrics
	    ----------------------------------------------------------------------
	
	    average_challan_value =
	        COALESCE
	        (
	            ROUND
	            (
	                (COALESCE(s.lifetime_revenue,0) + p.monthrevenue)
	                /
	                NULLIF(COALESCE(s.lifetime_challan_count,0) + p.month_challan_count,0),
	                2
	            ),
	            0
	        ),
	
	    engagement_months =
	        COALESCE(s.engagement_months,0)
	        +
	        CASE
	            WHEN p.month_challan_count > 0 THEN 1
	            ELSE 0
	        END,
			
	    ----------------------------------------------------------------------
	    -- Months Since Last Purchase
	    ----------------------------------------------------------------------
	
	    months_since_last_purchase =
	        CASE
	
	            WHEN p.month_challan_count > 0
	
	                THEN 0
	
	            ELSE
	
	                COALESCE
	                (
	                    s.months_since_last_purchase,
	                    0
	                ) + 1
	
	        END
	
	FROM manek_impex_new.fact_customer_summary s
		
	WHERE s.customer_key = p.customerkey;

	--------------------------------------------------------------------------
	-- STEP 3.2
	-- Initialize New Customers
	--------------------------------------------------------------------------
UPDATE wrk_customer_process p

SET

	lifetime_transaction_rows 	= monthtransaction_rows,
	
	lifetimerevenue            = monthrevenue,

    lifetime_challan_count             = month_challan_count,

    lifetimeqty                = monthqty,

    lifetimepieces             = monthpieces,

    lifetimebundles            = monthbundles,

		lifetime_unique_categories =
	(
	    SELECT COUNT(DISTINCT dp.category_key)
	    FROM manek_impex_new.fact_saleschallan_detail fsd
	    JOIN manek_impex_new.fact_saleschallan_master fsm
	      ON fsm.saleschallan_master_key = fsd.saleschallan_master_key
	    JOIN manek_impex_new.dim_product dp
	      ON dp.product_key = fsd.product_key
	    WHERE fsm.customer_key = p.customerkey
	),
	
	lifetime_unique_skus =
	(
	    SELECT COUNT(DISTINCT fsd.product_key)
	    FROM manek_impex_new.fact_saleschallan_detail fsd
	    JOIN manek_impex_new.fact_saleschallan_master fsm
	      ON fsm.saleschallan_master_key = fsd.saleschallan_master_key
	    WHERE fsm.customer_key = p.customerkey
	),
	
	average_days_between_purchases = 0,

	average_challan_value =
	COALESCE
	(
		ROUND(monthrevenue / NULLIF(month_challan_count,0),2),
		0
	),

	engagement_months =
	CASE
		WHEN month_challan_count > 0 THEN 1
		ELSE 0
	END,

    months_since_last_purchase = 0

WHERE NOT EXISTS
(
    SELECT 1

    FROM manek_impex_new.fact_customer_summary s

    WHERE s.customer_key = p.customerkey
);
	--------------------------------------------------------------------------
	-- Debug Validation
	--------------------------------------------------------------------------
	IF p_debug THEN
	
	    RAISE INFO '';
	    RAISE INFO 'VALIDATION : STEP 2';
	    RAISE INFO '--------------------------------------------------------';
	
	    SELECT COUNT(*)
		INTO v_duplicate_customers
		FROM
		(
		    SELECT customerkey
		    FROM wrk_customer_process
		    GROUP BY customerkey
		    HAVING COUNT(*) > 1
		) x;
		
		RAISE INFO 'Duplicate Customers : %', v_duplicate_customers;
	
		SELECT COUNT(*)
	    INTO v_total_customers
	    FROM wrk_customer_process;
	
	    SELECT COUNT(*)
	    INTO v_purchasing_customers
	    FROM wrk_customer_process
	    WHERE month_challan_count > 0;
	
	    SELECT COUNT(*)
	    INTO v_non_purchasing_customers
	    FROM wrk_customer_process
	    WHERE month_challan_count = 0;
	
	    ----------------------------------------------------------------------
	    -- Existing vs New Customers
	    ----------------------------------------------------------------------
	
	    SELECT COUNT(*)
	    INTO v_existing_customers
	    FROM wrk_customer_process p
	    JOIN manek_impex_new.fact_customer_summary s
	      ON s.customer_key = p.customerkey;
	
	    v_new_customers := v_total_customers - v_existing_customers;
	
	    ----------------------------------------------------------------------
	    -- Business Totals
	    ----------------------------------------------------------------------
	
	    SELECT
			SUM(monthtransaction_rows ),
	        SUM(monthrevenue),
	        SUM(month_challan_count),
	        SUM(monthqty),
	        SUM(monthpieces),
	        SUM(monthbundles)
	    INTO
	        v_transaction_rows,
			v_revenue,
	        v_challan_count,
	        v_qty,
	        v_pieces,
	        v_bundles
	    FROM wrk_customer_process;
	
	    RAISE INFO 'Total Customers      : %', v_total_customers;
	    RAISE INFO 'Existing Customers   : %', v_existing_customers;
	    RAISE INFO 'New Customers        : %', v_new_customers;
	    RAISE INFO 'Customers Purchased  : %', v_purchasing_customers;
	    RAISE INFO 'No Purchase          : %', v_non_purchasing_customers;
	
	    RAISE INFO '';
	
	    RAISE INFO 'Revenue : %', v_revenue;
	    RAISE INFO 'Challans  : %', v_challan_count;
	    RAISE INFO 'Qty     : %', v_qty;
	    RAISE INFO 'Pieces  : %', v_pieces;
	    RAISE INFO 'Bundles : %', v_bundles;
	
	    RAISE INFO '--------------------------------------------------------';
	
	END IF;

    IF p_debug THEN

        RAISE INFO '--------------------------------------------------------';
        RAISE INFO 'WRK_CUSTOMER_PROCESS CREATED';
        RAISE INFO '--------------------------------------------------------';

        RAISE INFO 'Customers : %',
                     v_rows_inserted;

        RAISE INFO '--------------------------------------------------------';

    END IF;

	IF p_debug THEN
	
	    SELECT
	
	        SUM(lifetimerevenue),
	
	        SUM(lifetime_challan_count)
	
	    INTO
	
	        v_lifetime_revenue,
	
	        v_lifetime_challan_count
	
	    FROM wrk_customer_process;
	
	    RAISE INFO '';
	    RAISE INFO 'VALIDATION : STEP 3';
	    RAISE INFO '--------------------------------------------';
	
	    RAISE INFO 'Lifetime Revenue : %', v_lifetime_revenue;
	
	    RAISE INFO 'Lifetime challans  : %', v_lifetime_challan_count;
	
	    RAISE INFO '--------------------------------------------';
	
	END IF;
--------------------------------------------------------------------------
-- STEP 5
-- Determine Customer Status
--------------------------------------------------------------------------

UPDATE wrk_customer_process p

SET customer_status_key = s.customer_status_key

FROM manek_impex_new.dim_customer_status s

WHERE
      p.months_since_last_purchase BETWEEN s.from_month
                                      AND s.to_month

  AND s.customer_status_key <> 1;      -- Ignore PreCustomer
--------------------------------------------------------------------------
-- Debug Validation - Step 5
--------------------------------------------------------------------------
IF p_debug THEN

    SELECT COUNT(*)
    INTO v_active_customers
    FROM wrk_customer_process
    WHERE customer_status_key = 2;

    SELECT COUNT(*)
    INTO v_atrisk_customers
    FROM wrk_customer_process
    WHERE customer_status_key = 3;

    SELECT COUNT(*)
    INTO v_lost_customers
    FROM wrk_customer_process
    WHERE customer_status_key = 4;

    RAISE INFO '';
    RAISE INFO 'VALIDATION : STEP 5';
    RAISE INFO '----------------------------------------';

    RAISE INFO 'Active Customers : %', v_active_customers;
    RAISE INFO 'At Risk Customers: %', v_atrisk_customers;
    RAISE INFO 'Lost Customers   : %', v_lost_customers;

    RAISE INFO '----------------------------------------';

END IF;

--------------------------------------------------------------------------
-- STEP 5.1
-- Determine Customer Movement
--------------------------------------------------------------------------

UPDATE wrk_customer_process p

--12Aug updated
SET customer_movement_key =

CASE

	------------------------------------------------------------------
	-- New Customer
	------------------------------------------------------------------

	WHEN NOT EXISTS
	(
		SELECT 1
		FROM fact_customer_summary s
		WHERE s.customer_key = p.customerkey
	)
	THEN 2

	------------------------------------------------------------------
	-- No Change
	------------------------------------------------------------------

	WHEN
	(
		SELECT s.customer_status_key
		FROM fact_customer_summary s
		WHERE s.customer_key = p.customerkey
	)
	=
	p.customer_status_key
	THEN 3

	------------------------------------------------------------------
	-- Active -> At Risk
	------------------------------------------------------------------

	WHEN
	(
		SELECT s.customer_status_key
		FROM fact_customer_summary s
		WHERE s.customer_key = p.customerkey
	) = 2
	AND p.customer_status_key = 3
	THEN 4

	------------------------------------------------------------------
	-- At Risk -> Lost
	------------------------------------------------------------------

	WHEN
	(
		SELECT s.customer_status_key
		FROM fact_customer_summary s
		WHERE s.customer_key = p.customerkey
	) = 3
	AND p.customer_status_key = 4
	THEN 5

	------------------------------------------------------------------
	-- At Risk -> Active
	------------------------------------------------------------------

	WHEN
	(
		SELECT s.customer_status_key
		FROM fact_customer_summary s
		WHERE s.customer_key = p.customerkey
	) = 3
	AND p.customer_status_key = 2
	THEN 6

	------------------------------------------------------------------
	-- Lost -> Active
	------------------------------------------------------------------

	WHEN
	(
		SELECT s.customer_status_key
		FROM fact_customer_summary s
		WHERE s.customer_key = p.customerkey
	) = 4
	AND p.customer_status_key = 2
	THEN 7

	------------------------------------------------------------------
	-- Everything else
	------------------------------------------------------------------

	ELSE 3

END;

-- -- 12Aug commented. added the above ;
-- FROM fact_customer_summary s

-- WHERE s.customer_key = p.customerkey;
-- --

	--------------------------------------------------------------------------
	-- STEP 4
	-- Refresh FACT_CUSTOMER_MONTH
	--------------------------------------------------------------------------
	
	DELETE
	FROM manek_impex_new.fact_customer_month
	WHERE snapshotmonthkey = p_month_key;
	
	GET DIAGNOSTICS v_rows_deleted = ROW_COUNT;

	IF p_debug THEN

    RAISE INFO 'Customer Status NULLs : %',

    (
        SELECT COUNT(*)
        FROM wrk_customer_process
        WHERE customer_status_key IS NULL
    );

	END IF;

	INSERT INTO manek_impex_new.fact_customer_month
	(
	    snapshotmonthkey,
	    customerkey,
	
	    monthrevenue,
	    month_challan_count,
	    monthqty,
	    monthpieces,
		monthbundles,

		transaction_rows,
		average_challan_value,
		engagement_months,
		
		lifetimerevenue,
	    lifetime_challan_count,
	    lifetimeqty,
	    lifetimepieces,
	    lifetimebundles,
	
	    months_since_last_purchase,
	
	    customer_status_key,
		customer_movement_key,
	
	    createdon
	)
	
	SELECT
	
	    snapshotmonthkey,
	    customerkey,
	
	    monthrevenue,
	    month_challan_count,
	    monthqty,
	    monthpieces,
		monthbundles,

		monthtransaction_rows,
		average_challan_value,
		engagement_months,
		
		lifetimerevenue,
	    lifetime_challan_count,
	    lifetimeqty,
	    lifetimepieces,
	    lifetimebundles,
	
	    months_since_last_purchase,
	
	    customer_status_key,
		customer_movement_key,
		
	    clock_timestamp()
	
	FROM wrk_customer_process;

	GET DIAGNOSTICS v_rows_inserted = ROW_COUNT;

--------------------------------------------------------------------------
-- Debug Validation step 4
--------------------------------------------------------------------------
IF p_debug THEN

    RAISE INFO '';
    RAISE INFO 'Movement Distribution';
    RAISE INFO '--------------------------------';

-- 12Aug
	FOR v_movement IN
	(
	    SELECT
	        m.movementname,
	        COUNT(*) AS customer_count
	    FROM wrk_customer_process p
	    JOIN dim_customer_movement m
	      ON m.customermovementkey = p.customer_movement_key
	    GROUP BY
	        m.movementname
	    ORDER BY
	        MIN(m.displayorder)
	)
	LOOP
	
	    RAISE INFO 'Movement : % | Customers : %',
	        v_movement.movementname,
	        v_movement.customer_count;
	
	END LOOP;
	-- SELECT movementname, COUNT(*)
    -- FROM wrk_customer_process p
    -- JOIN dim_customer_movement m
    --   ON m.customermovementkey = p.customer_movement_key
    -- GROUP BY movementname
    -- ORDER BY MIN(m.displayorder);
-- 12Aug

END IF;

IF p_debug THEN

    RAISE INFO '';
    RAISE INFO 'VALIDATION : STEP 4';
    RAISE INFO '----------------------------------------';

    RAISE INFO 'Rows Deleted : %', v_rows_deleted;

    RAISE INFO 'Rows Inserted: %', v_rows_inserted;

    ----------------------------------------------------------------------
    -- Verify Fact Table
    ----------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_total_customers
    FROM manek_impex_new.fact_customer_month
    WHERE snapshotmonthkey = p_month_key;

    RAISE INFO 'Fact Rows    : %', v_total_customers;

    ----------------------------------------------------------------------
    -- Verify Business Totals
    ----------------------------------------------------------------------

    SELECT

        SUM(monthrevenue),

        SUM(month_challan_count),

        SUM(lifetimerevenue),

        SUM(lifetime_challan_count)

    INTO

        v_revenue,

        v_challan_count,

        v_lifetime_revenue,

        v_lifetime_challan_count

    FROM manek_impex_new.fact_customer_month

    WHERE snapshotmonthkey = p_month_key;

    RAISE INFO '';

    RAISE INFO 'Revenue          : %', v_revenue;

    RAISE INFO 'challan count           : %', v_challan_count;

    RAISE INFO 'Lifetime Revenue : %', v_lifetime_revenue;

    RAISE INFO 'Lifetime challan count  : %', v_lifetime_challan_count;

    RAISE INFO '----------------------------------------';

END IF;

--------------------------------------------------------------------------
-- STEP 6.1
-- Insert New Customers into FACT_CUSTOMER_SUMMARY
--------------------------------------------------------------------------
INSERT INTO manek_impex_new.fact_customer_summary
(
    customer_key,

    first_purchase_date_key,
    last_purchase_date_key,

    first_purchase_month_key,
    last_purchase_month_key,

	lifetime_transaction_rows,
    lifetime_revenue,
    lifetime_challan_count,
    lifetime_qty,
    lifetime_pieces,
    lifetime_bundles,
	lifetime_unique_categories,
	lifetime_unique_skus,
	average_days_between_purchases,

    average_challan_value,
    engagement_months,

    months_since_last_purchase,

    customer_status_key,
	
	relationship_stage_key,
	
    last_updated_month_key,

    created_at,
    updated_at
)

SELECT

    p.customerkey,

    p.first_purchase_date_key,
    p.last_purchase_date_key,

    p.snapshotmonthkey,
    p.snapshotmonthkey,

    p.lifetime_transaction_rows,
	p.lifetimerevenue,
    p.lifetime_challan_count,
    p.lifetimeqty,
    p.lifetimepieces,
    p.lifetimebundles,

	p.lifetime_unique_categories,
	p.lifetime_unique_skus,
	p.average_days_between_purchases,

	COALESCE(
	    ROUND(p.lifetimerevenue / NULLIF(p.lifetime_challan_count,0),2),
	    0
	),

    p.engagement_months,
	
    p.months_since_last_purchase,

    p.customer_status_key,

	0,
	
    p.snapshotmonthkey,

    clock_timestamp(),
    clock_timestamp()

FROM wrk_customer_process p

LEFT JOIN manek_impex_new.fact_customer_summary s

       ON s.customer_key = p.customerkey

WHERE s.customer_key IS NULL;

GET DIAGNOSTICS v_rows_new_customers = ROW_COUNT;

--------------------------------------------------------------------------
-- Debug Validation - Step 6.1
--------------------------------------------------------------------------
IF p_debug THEN

    RAISE INFO '';
    RAISE INFO 'VALIDATION : STEP 6.1';
    RAISE INFO '----------------------------------------';

    RAISE INFO 'New Customers Inserted : %',
               v_rows_new_customers;

    RAISE INFO '----------------------------------------';

END IF;
--------------------------------------------------------------------------
-- STEP 6.2
-- Update Existing Customers
--------------------------------------------------------------------------
UPDATE manek_impex_new.fact_customer_summary s

SET

	last_purchase_date_key =
	
	CASE
	
	    WHEN p.month_challan_count > 0
	
	    THEN p.last_purchase_date_key
	
	    ELSE s.last_purchase_date_key
	
	END,

	last_purchase_month_key =
	
	CASE
	
	    WHEN p.month_challan_count > 0
	
	    THEN p.snapshotmonthkey
	
	    ELSE s.last_purchase_month_key
	
	END,

    lifetime_revenue =
        p.lifetimerevenue,

    lifetime_challan_count =
        p.lifetime_challan_count,

    lifetime_qty =
        p.lifetimeqty,

    lifetime_pieces =
        p.lifetimepieces,

    lifetime_bundles =
        p.lifetimebundles,

	lifetime_transaction_rows =
    p.lifetime_transaction_rows,

	lifetime_unique_categories      = p.lifetime_unique_categories,
	lifetime_unique_skus            = p.lifetime_unique_skus,
	average_days_between_purchases  = p.average_days_between_purchases,
	
	average_challan_value =
		p.average_challan_value,
	
	engagement_months =
		p.engagement_months,
		
    months_since_last_purchase =
        p.months_since_last_purchase,

    customer_status_key =
        p.customer_status_key,

    last_updated_month_key =
        p.snapshotmonthkey,

    updated_at =
        clock_timestamp()

FROM wrk_customer_process p

WHERE s.customer_key = p.customerkey;

GET DIAGNOSTICS v_rows_updated_customers = ROW_COUNT;

--------------------------------------------------------------------------
-- Debug Validation - Step 6.2
--------------------------------------------------------------------------
IF p_debug THEN

    SELECT
        COUNT(*),
        SUM(lifetime_revenue),
        SUM(lifetime_challan_count)

    INTO
        v_summary_customers,
        v_summary_revenue,
        v_summary_challans

    FROM manek_impex_new.fact_customer_summary;

    RAISE INFO '';
    RAISE INFO 'VALIDATION : STEP 6.2';
    RAISE INFO '----------------------------------------';

    RAISE INFO 'Existing Customers Updated : %',
               v_rows_updated_customers;

    RAISE INFO '';

    RAISE INFO 'Customers : %',
               v_summary_customers;

    RAISE INFO 'Revenue   : %',
               v_summary_revenue;

    RAISE INFO 'challans    : %',
               v_summary_challans;

    RAISE INFO '----------------------------------------';

END IF;

------
END;

$procedure$;

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_process_data()
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_master_rows      BIGINT;
    v_detail_rows      BIGINT;
    v_skipped_no_date  BIGINT;
BEGIN
    -- STEP 1: resolve every dimension key for every stg_2 row
 
	-- DEBUG OPTION
	-- If you want to inspect the resolved data, comment the CREATE TEMP TABLE
	-- statement below and uncomment the following two statements.
	--
	-- DROP TABLE IF EXISTS manek_impex_new.tmp_resolved;
	-- CREATE TABLE manek_impex_new.tmp_resolved AS
	

	CREATE TEMP TABLE tmp_resolved
	ON COMMIT DROP AS
	SELECT
        s.stg_2_id,
        s.new_challan_no,
        s.sale_date,

        d."DateKey"                                                     AS date_key,

        manek_impex_new.fn_get_or_create_customer_key(s.customer_name)      AS customer_key,
        manek_impex_new.fn_get_or_create_city_key(s.city_name)              AS city_key,
        manek_impex_new.fn_get_or_create_category_key(s.category)           AS prd_category_key,
        manek_impex_new.fn_get_or_create_product_key(s.product, s.category) AS product_key,
        manek_impex_new.fn_get_or_create_unit_key(s.unit)                   AS unit_key,

        s.sale_pieces,
        s.sale_qty,

        s.purchase_rate,
        s.sale_rate,

        (s.purchase_rate * s.sale_qty)                    AS purchase_amount,

        (s.sale_rate - s.purchase_rate)                   AS diff_rate,

        (s.sale_rate - s.purchase_rate) * s.sale_qty      AS diff_amt,

        s.sale_amount,

        s.gst_exp,

        s.tempo                                            AS delivery_charges,

        s.delivery_chrgs_paid_by_party                     AS cust_paid_delivery_charges,

        s.delivered_at,

        s.ref_no

    FROM manek_impex_new.stg_2 s
    LEFT JOIN manek_impex_new.dim_date d
           ON d."Fulldate" = s.sale_date;

    -- Rows with no matching date, or no challan number, can't be placed
    -- in the fact tables.
    SELECT COUNT(*) INTO v_skipped_no_date
    FROM pg_temp.tmp_resolved
    WHERE date_key IS NULL OR new_challan_no IS NULL;

    IF v_skipped_no_date > 0 THEN
        RAISE WARNING '% row(s) skipped from fact load — missing sale_date match in dim_date, or missing new_challan_no', v_skipped_no_date;
    END IF;

    -- STEP 2: build challan header rows first
    INSERT INTO manek_impex_new.fact_saleschallan_master (new_challan_number, date_key, customer_key, city_key)
    SELECT DISTINCT ON (t.new_challan_no)
        t.new_challan_no, t.date_key, t.customer_key, t.city_key
    FROM pg_temp.tmp_resolved t
    WHERE t.date_key IS NOT NULL AND t.new_challan_no IS NOT NULL
    ORDER BY t.new_challan_no, t.stg_2_id
    ON CONFLICT (new_challan_number) DO NOTHING;

    GET DIAGNOSTICS v_master_rows = ROW_COUNT;

    -- STEP 3: insert detail rows — NOW including date_key, customer_key,
    -- city_key on every line, so each line is self-contained and no
    -- longer dependent on the master's (first-line-wins) values.
    INSERT INTO manek_impex_new.fact_saleschallan_detail
    (
        saleschallan_master_key,
        line_no,
        product_key,
        prd_category_key,
        unit_key,
        date_key,
        customer_key,
        city_key,

        sale_pieces,
        sale_qty,

        purchase_rate,
        sale_rate,

        diff_rate,
        diff_amt,

        sale_amount,
        purchase_amount,

        gst_exp,

        delivery_charges,

        cust_paid_delivery_charges,

        net_profit,

        delivered_at,
        ref_no,

        stg_2_id
    )
    SELECT
        m.saleschallan_master_key,
        ROW_NUMBER() OVER (PARTITION BY t.new_challan_no ORDER BY t.stg_2_id) AS line_no,
        t.product_key,
        t.prd_category_key,
        t.unit_key,
        t.date_key,
        t.customer_key,
        t.city_key,

        t.sale_pieces,
        t.sale_qty,

        t.purchase_rate,
        t.sale_rate,

        t.diff_rate,
        t.diff_amt,

        t.sale_amount,
        t.purchase_amount,

        t.gst_exp,

        t.delivery_charges,

        t.cust_paid_delivery_charges,

        t.diff_amt
            - COALESCE(t.gst_exp, 0)
            - COALESCE(t.delivery_charges, 0)
            + COALESCE(t.cust_paid_delivery_charges, 0)      AS net_profit,

        t.delivered_at,
        t.ref_no,

        t.stg_2_id

    FROM pg_temp.tmp_resolved t
    INNER JOIN manek_impex_new.fact_saleschallan_master m ON m.new_challan_number = t.new_challan_no
    WHERE t.date_key IS NOT NULL AND t.new_challan_no IS NOT NULL
    ON CONFLICT (stg_2_id) DO NOTHING;

    GET DIAGNOSTICS v_detail_rows = ROW_COUNT;

    -- STEP 4: roll totals from detail back onto master (unchanged)
    UPDATE manek_impex_new.fact_saleschallan_master m
    SET total_sale_amount                = agg.total_sale_amount,
        total_purchase_amount            = agg.total_purchase_amount,
        total_delivery_charges           = agg.total_delivery_charges,
        total_cust_paid_delivery_charges = agg.total_cust_paid_delivery_charges,
        total_gst_exp                    = agg.total_gst_exp,
        total_diff_amt                   = agg.total_diff_amt,
        total_net_profit                 = agg.total_net_profit
    FROM (
        SELECT
            saleschallan_master_key,
            SUM(sale_amount)                 AS total_sale_amount,
            SUM(purchase_amount)             AS total_purchase_amount,
            SUM(delivery_charges)            AS total_delivery_charges,
            SUM(cust_paid_delivery_charges)  AS total_cust_paid_delivery_charges,
            SUM(gst_exp)                     AS total_gst_exp,
            SUM(diff_amt)                    AS total_diff_amt,
            SUM(net_profit)                  AS total_net_profit
        FROM manek_impex_new.fact_saleschallan_detail
        GROUP BY saleschallan_master_key
    ) agg
    WHERE m.saleschallan_master_key = agg.saleschallan_master_key;

    RAISE NOTICE 'sp_process_data: % master row(s), % detail row(s) inserted; % row(s) skipped (no date/challan match).',
        v_master_rows, v_detail_rows, v_skipped_no_date;
END;
$procedure$;

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_refresh_advanced_kpi_mvs()
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_mv      regclass;
    v_conc    boolean;
    v_left    integer;
    v_before  integer;
BEGIN
    -- every MV and the MVs it reads (through any chain of views)
    CREATE TEMP TABLE _mv_edges ON COMMIT DROP AS
    WITH RECURSIVE
    direct AS (
        SELECT dep.oid AS child, src.oid AS parent, src.relkind AS parent_kind
        FROM   pg_depend d
        JOIN   pg_rewrite r  ON r.oid  = d.objid
        JOIN   pg_class  dep ON dep.oid = r.ev_class AND dep.relkind IN ('m', 'v')
        JOIN   pg_class  src ON src.oid = d.refobjid AND src.relkind IN ('m', 'v')
        WHERE  dep.relnamespace = 'manek_impex_new'::regnamespace
          AND  src.relnamespace = 'manek_impex_new'::regnamespace
          AND  src.oid <> dep.oid
        GROUP  BY 1, 2, 3
    ),
    walk AS (
        SELECT child AS mv, parent, parent_kind FROM direct
        UNION
        SELECT w.mv, d.parent, d.parent_kind
        FROM   walk w JOIN direct d ON d.child = w.parent AND w.parent_kind = 'v'
    )
    SELECT mv, parent FROM walk WHERE parent_kind = 'm';

    CREATE TEMP TABLE _mv_todo ON COMMIT DROP AS
    SELECT c.oid AS mv FROM pg_class c
    WHERE  c.relkind = 'm' AND c.relnamespace = 'manek_impex_new'::regnamespace;

    SELECT count(*) INTO v_left FROM _mv_todo;
    WHILE v_left > 0 LOOP
        v_before := v_left;
        FOR v_mv IN
            SELECT t.mv::regclass
            FROM   _mv_todo t
            WHERE  NOT EXISTS (SELECT 1 FROM _mv_edges e JOIN _mv_todo p ON p.mv = e.parent WHERE e.mv = t.mv)
            ORDER  BY t.mv::regclass::text
        LOOP
            SELECT EXISTS (
                       SELECT 1
                       FROM   pg_index i
                       WHERE  i.indrelid = v_mv AND i.indisunique AND i.indisvalid
                         AND  i.indpred IS NULL AND i.indexprs IS NULL)
                   AND (SELECT relispopulated FROM pg_class WHERE oid = v_mv)
            INTO   v_conc;

            IF v_conc THEN
                EXECUTE format('REFRESH MATERIALIZED VIEW CONCURRENTLY %s', v_mv);
            ELSE
                EXECUTE format('REFRESH MATERIALIZED VIEW %s', v_mv);
            END IF;
            RAISE NOTICE 'refreshed % (%)', v_mv, CASE WHEN v_conc THEN 'concurrently' ELSE 'normal' END;
            DELETE FROM _mv_todo WHERE mv = v_mv::oid;
        END LOOP;
        SELECT count(*) INTO v_left FROM _mv_todo;
        IF v_left = v_before THEN
            RAISE EXCEPTION 'sp_refresh_advanced_kpi_mvs: circular dependency between materialized views';
        END IF;
    END LOOP;
END;
$procedure$;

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

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_upload_pipeline()
 LANGUAGE plpgsql
AS $procedure$
BEGIN
    -- 1. stg_1 -> stg_2 -> dimensions and sales facts (sp_validate_data calls sp_process_data)
    CALL manek_impex_new.sp_validate_data();

    -- 2. customer analytics rebuild (sp_customer_etl inside), validation, refresh of every MV, run log
    CALL manek_impex_new.sp_post_load_refresh(false);
END;
$procedure$;

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_validate_customer_risk_lost_mv()
 LANGUAGE plpgsql
AS $procedure$
DECLARE

    v_latest_snapshot      INTEGER;

    v_source_at_risk       INTEGER := 0;
    v_mv_at_risk           INTEGER := 0;

    v_source_lost          INTEGER := 0;
    v_mv_lost              INTEGER := 0;

    v_missing_in_mv        INTEGER := 0;
    v_extra_in_mv          INTEGER := 0;

    v_invalid_at_risk      INTEGER := 0;
    v_invalid_lost         INTEGER := 0;

    v_duplicate_mv         INTEGER := 0;

    v_metric_mismatches    INTEGER := 0;

    v_total_failures       INTEGER := 0;

BEGIN

    --------------------------------------------------------------------------
    -- 1. GET LATEST SNAPSHOT
    --------------------------------------------------------------------------

    SELECT MAX(snapshotmonthkey)
    INTO v_latest_snapshot
    FROM manek_impex_new.fact_customer_month;

    --------------------------------------------------------------------------
    -- 2. SOURCE AT-RISK COUNT
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_source_at_risk
    FROM manek_impex_new.fact_customer_month
    WHERE snapshotmonthkey = v_latest_snapshot
      AND customer_status_key = 3;

    --------------------------------------------------------------------------
    -- 3. MV AT-RISK COUNT
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_mv_at_risk
    FROM manek_impex_new.mv_customer_risk_lost
    WHERE snapshotmonthkey = v_latest_snapshot
      AND customer_status_key = 3;

    --------------------------------------------------------------------------
    -- 4. SOURCE LOST COUNT
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_source_lost
    FROM manek_impex_new.fact_customer_month
    WHERE snapshotmonthkey = v_latest_snapshot
      AND customer_status_key = 4;

    --------------------------------------------------------------------------
    -- 5. MV LOST COUNT
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_mv_lost
    FROM manek_impex_new.mv_customer_risk_lost
    WHERE snapshotmonthkey = v_latest_snapshot
      AND customer_status_key = 4;

    --------------------------------------------------------------------------
    -- 6. SOURCE CUSTOMERS MISSING FROM MV
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_missing_in_mv
    FROM
    (
        SELECT
            fcm.customerkey
        FROM manek_impex_new.fact_customer_month fcm

        LEFT JOIN manek_impex_new.mv_customer_risk_lost mv
            ON mv.customerkey = fcm.customerkey
           AND mv.snapshotmonthkey = fcm.snapshotmonthkey

        WHERE fcm.snapshotmonthkey = v_latest_snapshot
          AND fcm.customer_status_key IN (3,4)
          AND mv.customerkey IS NULL
    ) x;

    --------------------------------------------------------------------------
    -- 7. EXTRA CUSTOMERS IN MV
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_extra_in_mv
    FROM
    (
        SELECT
            mv.customerkey
        FROM manek_impex_new.mv_customer_risk_lost mv

        LEFT JOIN manek_impex_new.fact_customer_month fcm
            ON fcm.customerkey = mv.customerkey
           AND fcm.snapshotmonthkey = mv.snapshotmonthkey

        WHERE mv.snapshotmonthkey = v_latest_snapshot
          AND fcm.customerkey IS NULL
    ) x;

    --------------------------------------------------------------------------
    -- 8. INVALID AT-RISK MONTH RANGE
    -- At Risk MUST be 3 to 5 months
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_invalid_at_risk
    FROM manek_impex_new.fact_customer_month
    WHERE snapshotmonthkey = v_latest_snapshot
      AND customer_status_key = 3
      AND (
            months_since_last_purchase < 3
            OR months_since_last_purchase > 5
          );

    --------------------------------------------------------------------------
    -- 9. INVALID LOST MONTH RANGE
    -- Lost MUST be 6+ months
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_invalid_lost
    FROM manek_impex_new.fact_customer_month
    WHERE snapshotmonthkey = v_latest_snapshot
      AND customer_status_key = 4
      AND months_since_last_purchase < 6;

    --------------------------------------------------------------------------
    -- 10. DUPLICATE CUSTOMERS IN MV
    --------------------------------------------------------------------------

    SELECT COALESCE(SUM(cnt - 1), 0)
    INTO v_duplicate_mv
    FROM
    (
        SELECT
            customerkey,
            COUNT(*) AS cnt
        FROM manek_impex_new.mv_customer_risk_lost
        WHERE snapshotmonthkey = v_latest_snapshot
        GROUP BY customerkey
        HAVING COUNT(*) > 1
    ) x;

    --------------------------------------------------------------------------
    -- 11. CUSTOMER LEVEL METRIC MISMATCH
    --------------------------------------------------------------------------
    -- Compare important fields between source and MV.
    --------------------------------------------------------------------------

    SELECT COUNT(*)
    INTO v_metric_mismatches
    FROM
    (
        SELECT
            fcm.customerkey

        FROM manek_impex_new.fact_customer_month fcm

        INNER JOIN manek_impex_new.mv_customer_risk_lost mv
            ON mv.customerkey = fcm.customerkey
           AND mv.snapshotmonthkey = fcm.snapshotmonthkey

        WHERE fcm.snapshotmonthkey = v_latest_snapshot
          AND fcm.customer_status_key IN (3,4)

          AND
          (
                fcm.customer_status_key
                    IS DISTINCT FROM mv.customer_status_key

             OR fcm.months_since_last_purchase
                    IS DISTINCT FROM mv.months_since_last_purchase

             OR fcm.lifetimerevenue
                    IS DISTINCT FROM mv.lifetimerevenue

             OR fcm.lifetime_challan_count
                    IS DISTINCT FROM mv.lifetime_challan_count

             OR fcm.average_challan_value
                    IS DISTINCT FROM mv.average_challan_value

             OR fcm.engagement_months
                    IS DISTINCT FROM mv.engagement_months
          )

        GROUP BY fcm.customerkey
    ) x;

    --------------------------------------------------------------------------
    -- 12. CALCULATE TOTAL FAILURES
    --------------------------------------------------------------------------

    v_total_failures :=
          CASE WHEN v_source_at_risk <> v_mv_at_risk
               THEN 1 ELSE 0 END

        + CASE WHEN v_source_lost <> v_mv_lost
               THEN 1 ELSE 0 END

        + CASE WHEN v_missing_in_mv > 0
               THEN 1 ELSE 0 END

        + CASE WHEN v_extra_in_mv > 0
               THEN 1 ELSE 0 END

        + CASE WHEN v_invalid_at_risk > 0
               THEN 1 ELSE 0 END

        + CASE WHEN v_invalid_lost > 0
               THEN 1 ELSE 0 END

        + CASE WHEN v_duplicate_mv > 0
               THEN 1 ELSE 0 END

        + CASE WHEN v_metric_mismatches > 0
               THEN 1 ELSE 0 END;

    --------------------------------------------------------------------------
    -- 13. RETURN COMPLETE VALIDATION RESULT
    --------------------------------------------------------------------------

    RAISE NOTICE '';
    RAISE NOTICE '==============================================================';
    RAISE NOTICE ' CUSTOMER RISK / LOST MV VALIDATION';
    RAISE NOTICE '==============================================================';

    RAISE NOTICE 'Latest Snapshot              : %', v_latest_snapshot;

    RAISE NOTICE '';
    RAISE NOTICE '--- CUSTOMER COUNTS ---';

    RAISE NOTICE 'Source At Risk               : %', v_source_at_risk;
    RAISE NOTICE 'MV At Risk                   : %', v_mv_at_risk;

    RAISE NOTICE 'Source Lost                  : %', v_source_lost;
    RAISE NOTICE 'MV Lost                      : %', v_mv_lost;

    RAISE NOTICE '';
    RAISE NOTICE '--- CUSTOMER MATCH ---';

    RAISE NOTICE 'Missing Customers in MV      : %', v_missing_in_mv;
    RAISE NOTICE 'Extra Customers in MV        : %', v_extra_in_mv;

    RAISE NOTICE '';
    RAISE NOTICE '--- STATUS RULE VALIDATION ---';

    RAISE NOTICE 'Invalid At Risk Customers    : %', v_invalid_at_risk;
    RAISE NOTICE 'Invalid Lost Customers       : %', v_invalid_lost;

    RAISE NOTICE '';
    RAISE NOTICE '--- DUPLICATE VALIDATION ---';

    RAISE NOTICE 'Duplicate MV Customers       : %', v_duplicate_mv;

    RAISE NOTICE '';
    RAISE NOTICE '--- METRIC VALIDATION ---';

    RAISE NOTICE 'Metric Mismatches             : %', v_metric_mismatches;

    RAISE NOTICE '';
    RAISE NOTICE '==============================================================';

    IF v_total_failures = 0 THEN

        RAISE NOTICE 'OVERALL RESULT                : PASS';

    ELSE

        RAISE NOTICE 'OVERALL RESULT                : FAIL';
        RAISE NOTICE 'Total Failed Checks          : %', v_total_failures;

    END IF;

    RAISE NOTICE '==============================================================';
    RAISE NOTICE '';

END;
$procedure$;

CREATE OR REPLACE PROCEDURE manek_impex_new.sp_validate_data()
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_loaded   BIGINT;
BEGIN
    -- stg_1 was just truncated + reloaded by the Flask upload handler,
    -- so stg_2's ROWS are rebuilt from scratch every run — but stg_2_id
    -- itself must NOT restart. fact_saleschallan_detail.stg_2_id relies
    -- on stg_2_id being globally unique across EVERY upload, forever (it's
    -- the ON CONFLICT guard that stops sp_process_data() from double-
    -- inserting). RESTART IDENTITY would make upload #2's row 1 reuse
    -- upload #1's row 1's ID, silently colliding with it and causing
    -- upload #2's rows to be skipped instead of inserted.
    TRUNCATE TABLE manek_impex_new.stg_2;

    -- Validate every stg_1 row once, in a single pass.
    -- Left side (s.xxx) = real stg_1 headers (must stay double-quoted).
    -- Right side (v_xxx) = clean names used everywhere else in this procedure
    -- and matching stg_2's own column names.
    CREATE TEMP TABLE tmp_validated ON COMMIT DROP AS
    SELECT
        s.stg_1_id,
        manek_impex_new.parse_date_dd_mm_yyyy(s."DATE")                        AS v_sale_date,
        manek_impex_new.fn_standardize_text(s."Customer Name")                 AS v_customer_name,
        manek_impex_new.fn_standardize_text(s."City Name")                     AS v_city_name,
        NULLIF(TRIM(s."Delivered at"), '')                                 AS v_delivered_at,
        NULLIF(TRIM(s."CH.NO."), '') AS v_ch_no,
        manek_impex_new.fn_validate_challan(
            manek_impex_new.parse_date_dd_mm_yyyy(s."DATE"), s."CH.NO.")       AS v_new_challan_no,
        manek_impex_new.fn_standardize_text(s."Category")                      AS v_category,
        manek_impex_new.fn_standardize_text(s."PRODUCT")                       AS v_product,
        manek_impex_new.fn_standardize_text(s."New_Unit")                      AS v_unit,
        manek_impex_new.fn_validate_integer(s."sale_pieces")                   AS v_sale_pieces,
        manek_impex_new.fn_validate_numeric(s."sale_qty")                      AS v_sale_qty,
        manek_impex_new.fn_validate_numeric(s."purchase_rate")                 AS v_purchase_rate,
        manek_impex_new.fn_validate_numeric(s."sale_rate")                     AS v_sale_rate,
        manek_impex_new.fn_validate_numeric(s."GST/EXP.")                      AS v_gst_exp,
        manek_impex_new.fn_validate_numeric(s."TEMPO")                         AS v_tempo,
        manek_impex_new.fn_validate_numeric(s."Delivery Chrgs. Paid by Party") AS v_delivery_chrgs,
        NULLIF(TRIM(s."REF. No."), '')                                     AS v_ref_no,
        s."sale_pieces"                     AS raw_sale_pieces,
        s."sale_qty"                        AS raw_sale_qty,
        s."purchase_rate"                   AS raw_purchase_rate,
        s."sale_rate"                       AS raw_sale_rate,
        s."GST/EXP."                        AS raw_gst_exp,
        s."TEMPO"                           AS raw_tempo,
        s."Delivery Chrgs. Paid by Party"   AS raw_delivery_chrgs
    FROM manek_impex_new.stg_1 s;

    -- ---- Every row from stg_1 moves into stg_2, typed + standardized.
    -- Nothing is rejected here: whatever converts, converts; whatever
    -- doesn't (or was blank) just lands as NULL. Any cross-field or
    -- business-rule checks happen later, in Procedure 2.
    INSERT INTO manek_impex_new.stg_2 (
        sale_date, customer_name, city_name, delivered_at, ch_no,
        category, product, unit,
        sale_pieces, sale_qty, purchase_rate, sale_rate,
        gst_exp, tempo, delivery_chrgs_paid_by_party, ref_no,
        stg_1_id, sale_amount, new_challan_no, data_loading_date
    )
    SELECT
        t.v_sale_date,
        t.v_customer_name,
        t.v_city_name,
        t.v_delivered_at,
        t.v_ch_no,
        t.v_category,
        t.v_product,
        t.v_unit,
        t.v_sale_pieces,
        t.v_sale_qty,
        t.v_purchase_rate,
        t.v_sale_rate,
        t.v_gst_exp,
        t.v_tempo,
        t.v_delivery_chrgs,
        t.v_ref_no,
        t.stg_1_id,
        CASE WHEN t.v_sale_rate IS NOT NULL AND t.v_sale_qty IS NOT NULL
             THEN ROUND(t.v_sale_rate * t.v_sale_qty, 2)
             ELSE NULL END,
        t.v_new_challan_no,
        CURRENT_DATE
    FROM tmp_validated t;

    SELECT COUNT(*) INTO v_loaded FROM manek_impex_new.stg_2;

    RAISE NOTICE 'sp_validate_data: % row(s) loaded into stg_2 (stg_1 had % row(s))',
        v_loaded, (SELECT COUNT(*) FROM manek_impex_new.stg_1);

    -- ---- Chain straight into Procedure 2 — one call now runs the whole
    -- pipeline (stg_1 -> stg_2 -> both fact tables) instead of needing
    -- two separate CALL statements from Flask.
    CALL manek_impex_new.sp_process_data();
END;
$procedure$;

-- Manek tenant loads into manek_impex_new
UPDATE public.tenants SET schema_name = 'manek_impex_new' WHERE id = 5 AND schema_name = 'manek_impex';


COMMIT;
