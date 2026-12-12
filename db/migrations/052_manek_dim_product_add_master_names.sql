-- 052: add the product names that are in manek_impex.dim_product_master (051, from dim_products.pdf)
-- but not yet in manek_impex.dim_product. Needs 051 to have been run first.
-- "Already present" = same name ignoring upper/lower case and extra spaces. Names are stored UPPER(TRIM())
-- like the rest of dim_product (the upload procedures look products up that way). category_key comes from the
-- master (0 = UNKNOWN for names that were not in dim_product). Existing rows are not touched.
BEGIN;

DO $$
BEGIN
    RAISE NOTICE 'dim_product before 052: % rows, max product_key %',
        (SELECT count(*) FROM manek_impex.dim_product), (SELECT max(product_key) FROM manek_impex.dim_product);
END $$;

INSERT INTO manek_impex.dim_product (product_name, category_key)
SELECT upper(trim(m.product_name)), m.category_key
FROM   manek_impex.dim_product_master m
WHERE  NOT EXISTS (
           SELECT 1
           FROM   manek_impex.dim_product d
           WHERE  regexp_replace(upper(trim(d.product_name)), '\s+', ' ', 'g')
                = regexp_replace(upper(trim(m.product_name)), '\s+', ' ', 'g'))
ORDER  BY m.product_key;

COMMIT;
