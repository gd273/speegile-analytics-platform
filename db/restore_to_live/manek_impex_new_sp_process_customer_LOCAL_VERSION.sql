-- Local's sp_process_customer incl. the idempotency guard. Counts the UNKNOWN category in lifetime_unique_categories.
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

$procedure$
;
