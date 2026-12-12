-- 034_sp_process_upload_independent.sql
-- The three upload types no longer depend on each other:
--   inventory (stock file) : file date check -> SKU check -> validate -> overwrite stock (sp_process_stock_load, 032)
--   purchase               : file date check -> SKU check -> duplicate bills -> validate -> store by date (033)
--   sales                  : does nothing here. Sales loads dimensions and facts in sp_load_sales_set(); it no longer
--                            touches stock. (The branch is kept so an old caller does not fail.)
-- sp_rebuild_stock_fact_master is no longer called: stock is a snapshot, not a rebuilt running balance.
-- Rollback: 034_sp_process_upload_independent_rollback.sql (restores the previous dispatcher)

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_process_upload(IN p_load_id integer, IN p_file_type text)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id bigint;   -- shinde_shoes.proc_run_log
BEGIN
    v_run_id := shinde_shoes.fn_proc_run_start('sp_process_upload', p_load_id, jsonb_build_object('file_type', p_file_type));

    IF p_file_type IS NULL THEN
        RAISE EXCEPTION
            'p_file_type is required -- pass one of ''inventory'', ''purchase'', ''sales''.';
    END IF;

    CASE lower(p_file_type)

        WHEN 'inventory' THEN
            IF p_load_id IS NULL THEN
                RAISE EXCEPTION 'p_load_id is required for file_type = ''inventory''.';
            END IF;
            RAISE NOTICE 'sp_process_upload: running INVENTORY (stock file) chain for load_id %', p_load_id;
            CALL shinde_shoes.sp_check_file_date(p_load_id, 'inventory');
            CALL shinde_shoes.sp_check_sku_format('inventory', p_load_id);
            CALL shinde_shoes.sp_validate_stock_load(p_load_id);
            CALL shinde_shoes.sp_process_stock_load(p_load_id);

        WHEN 'purchase' THEN
            IF p_load_id IS NULL THEN
                RAISE EXCEPTION 'p_load_id is required for file_type = ''purchase''.';
            END IF;
            RAISE NOTICE 'sp_process_upload: running PURCHASE chain for load_id %', p_load_id;
            CALL shinde_shoes.sp_check_file_date(p_load_id, 'purchase');
            CALL shinde_shoes.sp_check_sku_format('purchase', p_load_id);
            CALL shinde_shoes.sp_check_purchase_duplicates(p_load_id);
            CALL shinde_shoes.sp_validate_purchase_load(p_load_id);
            CALL shinde_shoes.sp_process_purchase_load(p_load_id);

            -- Remember the bills that were loaded (rows that passed validation)
            INSERT INTO shinde_shoes.purchase_bill_register
                ("Supplier", "BillNo", "LocationName", bill_date, line_count, total_qty, load_id)
            SELECT MIN(s."Supplier"), MIN(s."BillNo"), MIN(s."LocationName"), MIN(s."BillDate"),
                   COUNT(*), SUM(s."Qty"), p_load_id
            FROM   shinde_shoes.stg_purchase_2 s
            WHERE  s.load_id = p_load_id
            GROUP  BY upper(btrim(COALESCE(s."Supplier", ''))), upper(btrim(s."BillNo")), upper(btrim(s."LocationName"));

        WHEN 'sales' THEN
            RAISE NOTICE 'sp_process_upload: sales does not update stock any more -- nothing to do here.';

        ELSE
            RAISE EXCEPTION
                'Unknown p_file_type ''%'' -- must be one of ''inventory'', ''purchase'', ''sales''.',
                p_file_type;

    END CASE;

    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, NULL);
END;
$procedure$;
