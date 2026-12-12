-- 054: remove the manek_impex sales rows loaded by upload load_id 373 (file dates 2026-06-29 .. 2026-09-30,
-- date_key 911 and above; the highest date_key before that upload was 910) so a complete file can be re-uploaded.
-- Only the two sales fact tables change. No dimension table (dim_product, dim_category, dim_unit, customers,
-- cities...) is touched.
BEGIN;
DELETE FROM manek_impex.fact_saleschallan_detail WHERE date_key > 910;
DELETE FROM manek_impex.fact_saleschallan_master m
WHERE  m.date_key > 910
  AND  NOT EXISTS (SELECT 1 FROM manek_impex.fact_saleschallan_detail d WHERE d.saleschallan_master_key = m.saleschallan_master_key);
REFRESH MATERIALIZED VIEW manek_impex.mv_customer_monthly_business;
COMMIT;
