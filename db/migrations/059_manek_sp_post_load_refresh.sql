-- 059: etl_run_log + sp_post_load_refresh(): rebuild the customer analytics from the sales facts and refresh every MV.
-- Runs as ONE transaction controlled by the caller (no COMMIT here). Any failed check raises an exception, which rolls
-- back the rebuild (and the run-log row), and, when called at the end of the upload chain, the upload with it.
CREATE TABLE IF NOT EXISTS manek_impex.etl_run_log (
    run_id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    started_at        timestamp NOT NULL DEFAULT clock_timestamp(),
    finished_at       timestamp,
    from_month        integer,
    to_month          integer,
    status            varchar(20) NOT NULL DEFAULT 'RUNNING',
    customers         integer,
    lifetime_challans bigint,
    lifetime_revenue  numeric(18,2),
    lost_customers    integer,
    at_risk_customers integer,
    error_message     text
);

CREATE OR REPLACE PROCEDURE manek_impex.sp_post_load_refresh(p_debug boolean DEFAULT false)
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
    PERFORM pg_advisory_xact_lock(hashtext('manek_impex.post_load_refresh'));

    -- 2. month range of the sales facts
    SELECT min(dm.monthkey), max(dm.monthkey)
    INTO   v_from_month, v_to_month
    FROM   manek_impex.fact_saleschallan_detail fsd
    JOIN   manek_impex.dim_date  dd ON dd."DateKey" = fsd.date_key
    JOIN   manek_impex.dim_month dm ON dd."Fulldate" BETWEEN dm.monthstartdate AND dm.monthenddate;

    IF v_from_month IS NULL THEN
        RAISE EXCEPTION 'sp_post_load_refresh: no sales found in fact_saleschallan_detail';
    END IF;

    -- 3. run log
    INSERT INTO manek_impex.etl_run_log (from_month, to_month)
    VALUES (v_from_month, v_to_month)
    RETURNING run_id INTO v_run_id;

    -- 4. full rebuild (the per-month customer procedures are not safe to re-run for a month)
    TRUNCATE manek_impex.fact_customer_month,
             manek_impex.fact_customer_summary,
             manek_impex.etl_month_control;
    CALL manek_impex.sp_customer_etl(v_from_month, v_to_month, p_debug);

    -- 5. validate
    SELECT COALESCE(sum(lifetime_challan_count), 0), COALESCE(sum(lifetime_revenue), 0), count(*)
    INTO   v_challans, v_revenue, v_customers
    FROM   manek_impex.fact_customer_summary;

    SELECT count(*), COALESCE(sum(total_sale_amount), 0)
    INTO   v_fact_challan, v_fact_revenue
    FROM   manek_impex.fact_saleschallan_master;

    IF v_challans <> v_fact_challan THEN
        RAISE EXCEPTION 'sp_post_load_refresh (% - %): lifetime challans % <> challans in sales facts %',
            v_from_month, v_to_month, v_challans, v_fact_challan;
    END IF;
    IF abs(v_revenue - v_fact_revenue) > 0.01 THEN
        RAISE EXCEPTION 'sp_post_load_refresh (% - %): lifetime revenue % <> sales facts revenue %',
            v_from_month, v_to_month, v_revenue, v_fact_revenue;
    END IF;

    SELECT count(DISTINCT m.customer_key) INTO v_missing
    FROM   manek_impex.fact_saleschallan_master m
    WHERE  NOT EXISTS (SELECT 1 FROM manek_impex.fact_customer_summary s WHERE s.customer_key = m.customer_key);
    IF v_missing > 0 THEN
        RAISE EXCEPTION 'sp_post_load_refresh (% - %): % customer(s) in the sales facts have no fact_customer_summary row',
            v_from_month, v_to_month, v_missing;
    END IF;

    SELECT max(snapshotmonthkey) INTO v_max_snapshot FROM manek_impex.fact_customer_month;
    IF v_max_snapshot IS DISTINCT FROM v_to_month THEN
        RAISE EXCEPTION 'sp_post_load_refresh (% - %): last customer snapshot month is % (expected %)',
            v_from_month, v_to_month, v_max_snapshot, v_to_month;
    END IF;

    -- 6. refresh every MV
    CALL manek_impex.sp_refresh_advanced_kpi_mvs();

    -- 7. finish the log row
    SELECT count(*) FILTER (WHERE customer_status_key = 4), count(*) FILTER (WHERE customer_status_key = 3)
    INTO   v_lost, v_at_risk
    FROM   manek_impex.fact_customer_summary;

    UPDATE manek_impex.etl_run_log
    SET    finished_at = clock_timestamp(), status = 'SUCCESS', customers = v_customers,
           lifetime_challans = v_challans, lifetime_revenue = v_revenue,
           lost_customers = v_lost, at_risk_customers = v_at_risk
    WHERE  run_id = v_run_id;
END;
$procedure$;
