-- Rollback of 052: removes the rows 052 added (all have product_key above the highest key that existed before).
-- Local DB: highest key before 052 was 3674. On another database use the "max product_key" value that the 052 run
-- printed (NOTICE), and only run this while no fact row uses the new keys. The pre-052 table is also saved in
-- db/backups/before_052/manek_impex_dim_product.sql.
BEGIN;
DELETE FROM manek_impex.dim_product
WHERE  product_key > 3674
  AND  NOT EXISTS (SELECT 1 FROM manek_impex.fact_saleschallan_detail f WHERE f.product_key = manek_impex.dim_product.product_key);
COMMIT;
