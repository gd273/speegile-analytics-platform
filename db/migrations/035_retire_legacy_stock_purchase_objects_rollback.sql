-- 035 rollback. Run with psql from the repository root (the \i lines read the saved definitions).
-- Only works while schema shinde_shoes_backup_035 still exists.

BEGIN;

ALTER TABLE shinde_shoes_backup_035.stock_transaction              SET SCHEMA shinde_shoes;
ALTER TABLE shinde_shoes_backup_035.purchase_fact_master           SET SCHEMA shinde_shoes;
ALTER TABLE shinde_shoes_backup_035.stock_fact_master_backup_031   SET SCHEMA shinde_shoes;
ALTER TABLE shinde_shoes_backup_035.stock_count_history_backup_031 SET SCHEMA shinde_shoes;

\i db/backups/before_035/fn_stock_expected_qty.sql
\i db/backups/before_035/fn_get_load_stock_impact.sql
\i db/backups/before_035/fn_check_stock_fact_master_reconciliation.sql
\i db/backups/before_035/fn_check_purchase_fact_master_reconciliation.sql
\i db/backups/before_035/sp_process_sales_stock_impact.sql
\i db/backups/before_035/sp_rebuild_stock_fact_master.sql
\i db/backups/before_035/sp_reset_fact_and_transaction_tables.sql

\i db/backups/before_035/v_stock_effective_transaction.sql
\i db/backups/before_035/vw_top20_current_month.sql
\i db/backups/before_035/vw_top20_previous_month.sql
\i db/backups/before_035/vw_top20_current_week.sql
\i db/backups/before_035/vw_top20_previous_week.sql

COMMIT;

DROP SCHEMA shinde_shoes_backup_035;
