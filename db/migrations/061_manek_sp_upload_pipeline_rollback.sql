-- Rollback of 061: point the tenant back to sp_validate_data and drop the pipeline procedure.
-- (sp_process_data stays in its original form; the customer rebuild is then manual: CALL manek_impex.sp_post_load_refresh(false);)
BEGIN;
UPDATE public.tenants SET procedure_name = 'sp_validate_data' WHERE schema_name = 'manek_impex';
DROP PROCEDURE IF EXISTS manek_impex.sp_upload_pipeline();
COMMIT;
