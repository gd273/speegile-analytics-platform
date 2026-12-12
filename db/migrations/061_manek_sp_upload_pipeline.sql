-- 061: one visible, ordered upload pipeline for Manek Impex.
--  1. sp_process_data() goes back to its original form (the hidden CALL sp_post_load_refresh added by 060 is removed);
--  2. new sp_upload_pipeline() = sp_validate_data() (stg_1 -> stg_2 -> dims + facts) then sp_post_load_refresh(false)
--     (full customer rebuild, validation, refresh of all MVs), in the upload's single transaction;
--  3. public.tenants.procedure_name for manek_impex now points to sp_upload_pipeline (the backend runs that name).
BEGIN;

CREATE OR REPLACE PROCEDURE manek_impex.sp_process_data()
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
	-- DROP TABLE IF EXISTS manek_impex.tmp_resolved;
	-- CREATE TABLE manek_impex.tmp_resolved AS
	

	CREATE TEMP TABLE tmp_resolved
	ON COMMIT DROP AS
	SELECT
        s.stg_2_id,
        s.new_challan_no,
        s.sale_date,

        d."DateKey"                                                     AS date_key,

        manek_impex.fn_get_or_create_customer_key(s.customer_name)      AS customer_key,
        manek_impex.fn_get_or_create_city_key(s.city_name)              AS city_key,
        manek_impex.fn_get_or_create_category_key(s.category)           AS prd_category_key,
        manek_impex.fn_get_or_create_product_key(s.product, s.category) AS product_key,
        manek_impex.fn_get_or_create_unit_key(s.unit)                   AS unit_key,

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

    FROM manek_impex.stg_2 s
    LEFT JOIN manek_impex.dim_date d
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
    INSERT INTO manek_impex.fact_saleschallan_master (new_challan_number, date_key, customer_key, city_key)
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
    INSERT INTO manek_impex.fact_saleschallan_detail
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
    INNER JOIN manek_impex.fact_saleschallan_master m ON m.new_challan_number = t.new_challan_no
    WHERE t.date_key IS NOT NULL AND t.new_challan_no IS NOT NULL
    ON CONFLICT (stg_2_id) DO NOTHING;

    GET DIAGNOSTICS v_detail_rows = ROW_COUNT;

    -- STEP 4: roll totals from detail back onto master (unchanged)
    UPDATE manek_impex.fact_saleschallan_master m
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
        FROM manek_impex.fact_saleschallan_detail
        GROUP BY saleschallan_master_key
    ) agg
    WHERE m.saleschallan_master_key = agg.saleschallan_master_key;

    RAISE NOTICE 'sp_process_data: % master row(s), % detail row(s) inserted; % row(s) skipped (no date/challan match).',
        v_master_rows, v_detail_rows, v_skipped_no_date;
END;
$procedure$

;

CREATE OR REPLACE PROCEDURE manek_impex.sp_upload_pipeline()
 LANGUAGE plpgsql
AS $procedure$
BEGIN
    -- 1. stg_1 -> stg_2 -> dimensions and sales facts (sp_validate_data calls sp_process_data)
    CALL manek_impex.sp_validate_data();

    -- 2. customer analytics rebuild (sp_customer_etl inside), validation, refresh of every MV, run log
    CALL manek_impex.sp_post_load_refresh(false);
END;
$procedure$;

UPDATE public.tenants SET procedure_name = 'sp_upload_pipeline' WHERE schema_name = 'manek_impex';

COMMIT;
