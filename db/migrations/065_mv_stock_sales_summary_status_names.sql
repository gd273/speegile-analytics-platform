-- 065_mv_stock_sales_summary_status_names.sql
-- mv_stock_sales_summary:
--   1. stock_status uses the new names (same as the live database):
--        'Dead Stock'                never sold
--        'Active (0-30 days)'        last sale 0-30 days before anchor_date
--        'Slow Moving (31-90 days)'  31-90 days
--        'Stagnant (90+ days)'       more than 90 days
--   2. A stock product that has no row in DimProduct stays in the view (LEFT JOIN instead of JOIN): brand,
--      supplier and description fall back to the latest stock file (stg_stock_2), category stays NULL.
--      Before this, such a product (e.g. RW26-040SL, 27 pcs) was dropped and the view total was lower than the file.
-- Columns, grain (product x location) and unique index are unchanged, so refresh_all_mvs needs no change.
-- Rollback: 065_mv_stock_sales_summary_status_names_rollback.sql
-- Previous definition: db/backups/before_065/mv_stock_sales_summary.sql
-- Run on localhost:5433 only.

BEGIN;

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_sales_summary;

CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_sales_summary AS
WITH stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            v_stock_current."Location" AS location,
            max(v_stock_current.stock_as_of) AS stock_as_of,
            sum(v_stock_current.current_qty) AS stock_qty
           FROM shinde_shoes.v_stock_current
          WHERE v_stock_current."ProductCode" IS NOT NULL
          GROUP BY v_stock_current."ProductCode", v_stock_current."Location"
         HAVING sum(v_stock_current.current_qty) > 0::numeric
        ), stock_age AS (
         SELECT pc."ProductCodeName" AS product_code,
            s_1."BranchName" AS location,
            round(sum(s_1."StockDays"::numeric * s_1."Qty") / NULLIF(sum(s_1."Qty"), 0::numeric), 1) AS stock_age_days
           FROM shinde_shoes.stg_stock_2 s_1
             JOIN shinde_shoes."DimProduct" dp ON dp."SKU"::text = s_1."SKU"::text
             JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = dp."ProductCodeKey"
          WHERE s_1.load_id = (( SELECT max(stg_stock_2.load_id) AS max
                   FROM shinde_shoes.stg_stock_2)) AND s_1."Qty" > 0::numeric AND s_1."StockDays" IS NOT NULL
          GROUP BY pc."ProductCodeName", s_1."BranchName"
        ), prod AS (
         SELECT pc."ProductCodeName" AS product_code,
            pc."ProdDescription" AS product_description,
            mode() WITHIN GROUP (ORDER BY b."BrandName") AS brand_name,
            mode() WITHIN GROUP (ORDER BY su."SupplierName") AS supplier_name,
            cat."CategoryName" AS category
           FROM shinde_shoes."DimProductCode" pc
             JOIN shinde_shoes."DimProduct" dp ON dp."ProductCodeKey" = pc."ProductCodeKey"
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
             LEFT JOIN shinde_shoes."DimCategory" cat ON cat."CategoryKey" = sc."CategoryKey"
             LEFT JOIN shinde_shoes."DimBrand" b ON b."BrandKey" = dp."BrandKey"
             LEFT JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = dp."SupplierKey"
          GROUP BY pc."ProductCodeName", pc."ProdDescription", cat."CategoryName"
        ), sold AS (
         SELECT mv_sales_detail_enriched."ProductCodeName" AS product_code,
            sum(mv_sales_detail_enriched."SaleQty") AS sold_qty,
            max(mv_sales_detail_enriched."Fulldate") AS last_sale_date
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE mv_sales_detail_enriched."SaleQty" > 0 AND mv_sales_detail_enriched."ProductCodeName" IS NOT NULL
          GROUP BY mv_sales_detail_enriched."ProductCodeName"
        ), anchor AS (
         SELECT max(mv_sales_detail_enriched."Fulldate") AS anchor_date
           FROM shinde_shoes.mv_sales_detail_enriched
        ), file_attrs AS (
         SELECT trim(s2."Product") AS product_code,
            max(s2."ProductDesc") AS product_description,
            mode() WITHIN GROUP (ORDER BY s2."Brand") AS brand_name,
            mode() WITHIN GROUP (ORDER BY s2."Supplier") AS supplier_name
           FROM shinde_shoes.stg_stock_2 s2
          WHERE s2.load_id = (( SELECT max(stg_stock_2.load_id) AS max
                   FROM shinde_shoes.stg_stock_2)) AND s2."Product" IS NOT NULL
          GROUP BY trim(s2."Product")
        )
 SELECT s.product_code,
    COALESCE(p.product_description, fa.product_description) AS product_description,
    COALESCE(p.brand_name, fa.brand_name) AS brand_name,
    COALESCE(p.supplier_name, fa.supplier_name) AS supplier_name,
    p.category,
    s.stock_qty,
    sa.stock_age_days,
    COALESCE(so.sold_qty, 0::bigint) AS sold_qty,
    so.last_sale_date,
    a.anchor_date,
    a.anchor_date - so.last_sale_date AS days_since_last_sale,
    s.location,
    s.stock_as_of,
    CASE
        WHEN so.last_sale_date IS NULL THEN 'Dead Stock'
        WHEN a.anchor_date - so.last_sale_date <= 30 THEN 'Active (0-30 days)'
        WHEN a.anchor_date - so.last_sale_date <= 90 THEN 'Slow Moving (31-90 days)'
        ELSE 'Stagnant (90+ days)'
    END AS stock_status
   FROM stock s
     LEFT JOIN prod p ON p.product_code::text = s.product_code::text
     LEFT JOIN file_attrs fa ON fa.product_code::text = s.product_code::text
     LEFT JOIN stock_age sa ON sa.product_code::text = s.product_code::text AND sa.location::text = s.location::text
     LEFT JOIN sold so ON so.product_code::text = s.product_code::text
     CROSS JOIN anchor a
WITH DATA;

-- one row per product + location; needed for REFRESH ... CONCURRENTLY
CREATE UNIQUE INDEX ux_mv_stock_sales_summary
    ON shinde_shoes.mv_stock_sales_summary USING btree (product_code, location);

COMMIT;
