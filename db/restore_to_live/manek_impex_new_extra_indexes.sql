-- The 10 indexes that exist on Live but not on Local (column choices follow the index names; compare with \d on Live before running).
-- Run AFTER the restore, because a restore/rebuild of the tables drops them.
CREATE INDEX IF NOT EXISTS idx_fcm_customerkey             ON manek_impex_new.fact_customer_month (customerkey);
CREATE INDEX IF NOT EXISTS idx_fcm_snapshotmonthkey        ON manek_impex_new.fact_customer_month (snapshotmonthkey);
CREATE INDEX IF NOT EXISTS idx_fsd_customer_key            ON manek_impex_new.fact_saleschallan_detail (customer_key);
CREATE INDEX IF NOT EXISTS idx_fsd_date_key                ON manek_impex_new.fact_saleschallan_detail (date_key);
CREATE INDEX IF NOT EXISTS idx_fsd_prd_category_key        ON manek_impex_new.fact_saleschallan_detail (prd_category_key);
CREATE INDEX IF NOT EXISTS idx_fsd_product_key             ON manek_impex_new.fact_saleschallan_detail (product_key);
CREATE INDEX IF NOT EXISTS idx_fsd_saleschallan_master_key ON manek_impex_new.fact_saleschallan_detail (saleschallan_master_key);
CREATE INDEX IF NOT EXISTS idx_fsm_city_key                ON manek_impex_new.fact_saleschallan_master (city_key);
CREATE INDEX IF NOT EXISTS idx_fsm_customer_key            ON manek_impex_new.fact_saleschallan_master (customer_key);
CREATE INDEX IF NOT EXISTS idx_fsm_date_key                ON manek_impex_new.fact_saleschallan_master (date_key);
