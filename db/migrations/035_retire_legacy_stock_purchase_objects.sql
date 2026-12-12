-- 035: retire the old stock-ledger / purchase-master objects and unused top-20 views.
--
-- Nothing is destroyed: the four tables are MOVED to schema shinde_shoes_backup_035 (data kept, rollback moves them back).
-- Definitions of dropped views / functions are saved in db/backups/before_035/.
-- When happy, delete the data for good with:  DROP SCHEMA shinde_shoes_backup_035 CASCADE;
--
-- Not touched on purpose: backup_stg_* (written by sp_validate_*), DimTime (sp_load_sales_set),
-- dim_stock_age_bucket (mv_sales_detail_enriched), purchase_bill_register (duplicate-bill check).
-- Plain DROP without CASCADE, so the migration fails (and rolls back) if anything else still depends on an object.
-- Run on localhost:5433 only.

BEGIN;

CREATE SCHEMA IF NOT EXISTS shinde_shoes_backup_035;

-- views
DROP VIEW shinde_shoes.v_stock_effective_transaction;
DROP VIEW shinde_shoes."vw_top20_current_month";
DROP VIEW shinde_shoes."vw_top20_previous_month";
DROP VIEW shinde_shoes."vw_top20_current_week";
DROP VIEW shinde_shoes."vw_top20_previous_week";

-- old ledger functions / procedures (nothing in the upload path calls them)
DROP FUNCTION  shinde_shoes.fn_check_purchase_fact_master_reconciliation();
DROP FUNCTION  shinde_shoes.fn_check_stock_fact_master_reconciliation();
DROP FUNCTION  shinde_shoes.fn_get_load_stock_impact(integer);
DROP FUNCTION  shinde_shoes.fn_stock_expected_qty();
DROP PROCEDURE shinde_shoes.sp_process_sales_stock_impact();
DROP PROCEDURE shinde_shoes.sp_rebuild_stock_fact_master(bigint);

-- reset procedure no longer touches the retired tables
CREATE OR REPLACE PROCEDURE shinde_shoes.sp_reset_fact_and_transaction_tables(IN p_confirm text)
 LANGUAGE plpgsql
AS $procedure$
BEGIN
    IF p_confirm IS DISTINCT FROM 'RESET' THEN
        RAISE EXCEPTION
            'Refusing to run: this TRUNCATEs stock_fact_master, stock_count_history and purchase_bill_register -- every current stock position, stock count and purchase bill record will be lost. To proceed, call with the exact confirmation text: CALL shinde_shoes.sp_reset_fact_and_transaction_tables(''RESET'');';
    END IF;
    TRUNCATE TABLE
        shinde_shoes.stock_fact_master,
        shinde_shoes.stock_count_history,
        shinde_shoes.purchase_bill_register
    RESTART IDENTITY;
    RAISE NOTICE 'stock_fact_master, stock_count_history and purchase_bill_register are now empty. Dim tables and staging tables were left untouched.';
END;
$procedure$;

-- tables (moved, not dropped)
ALTER TABLE shinde_shoes.purchase_fact_master          SET SCHEMA shinde_shoes_backup_035;
ALTER TABLE shinde_shoes.stock_transaction             SET SCHEMA shinde_shoes_backup_035;
ALTER TABLE shinde_shoes.stock_fact_master_backup_031  SET SCHEMA shinde_shoes_backup_035;
ALTER TABLE shinde_shoes.stock_count_history_backup_031 SET SCHEMA shinde_shoes_backup_035;

COMMIT;
