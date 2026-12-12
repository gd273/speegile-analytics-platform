-- 083: mv_stock_sales_summary - new status 'New Arrival - Not Sold Yet'.
-- A row that would be 'Dead Stock' (never sold, or last sale > 180 days ago) but whose stock ALL arrived
-- within the last 60 days (stock_fact_by_sku."StockDays" <= 60 for every pair in stock) shows
-- 'New Arrival - Not Sold Yet' instead: the season has not started, so it is not dead.
-- Rows with any older pair stay Dead Stock. All other bands are unchanged.
-- Also: stock_age_days now reads the permanent stock_fact_by_sku (was staging stg_stock_2; same weighted average),
-- and two columns are added at the end: stock_days_newest, stock_days_oldest (days since arrival, latest stock).
-- Nothing depends on this view, so it is dropped and rebuilt. Rollback: 083_mv_stock_sales_summary_new_arrival_rollback.sql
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
            l."locationName" AS location,
            round(sum(f."StockDays"::numeric * f."Qty") / NULLIF(sum(f."Qty"), 0::numeric), 1) AS stock_age_days,
            min(f."StockDays") AS stock_days_newest,
            max(f."StockDays") AS stock_days_oldest
           FROM shinde_shoes.stock_fact_by_sku f
             JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = f."ProductCodeKey"
             JOIN shinde_shoes."DimLocation" l ON l."LocationKey" = f."LocationKey"
          WHERE f.latest_flag AND f."Qty" > 0::numeric AND f."StockDays" IS NOT NULL
          GROUP BY pc."ProductCodeName", l."locationName"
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
         SELECT TRIM(BOTH FROM s2."Product") AS product_code,
            max(s2."ProductDesc"::text) AS product_description,
            mode() WITHIN GROUP (ORDER BY s2."Brand") AS brand_name,
            mode() WITHIN GROUP (ORDER BY s2."Supplier") AS supplier_name
           FROM shinde_shoes.stg_stock_2 s2
          WHERE s2.load_id = (( SELECT max(stg_stock_2.load_id) AS max
                   FROM shinde_shoes.stg_stock_2)) AND s2."Product" IS NOT NULL
          GROUP BY (TRIM(BOTH FROM s2."Product"))
        )
 SELECT s.product_code,
    COALESCE(p.product_description, fa.product_description::character varying) AS product_description,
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
            WHEN (so.last_sale_date IS NULL OR (a.anchor_date - so.last_sale_date) > 180) AND sa.stock_days_oldest <= 60 THEN 'New Arrival - Not Sold Yet'::text
            WHEN so.last_sale_date IS NULL THEN 'Dead Stock'::text
            WHEN (a.anchor_date - so.last_sale_date) <= 30 THEN 'Super Active (0-30 days)'::text
            WHEN (a.anchor_date - so.last_sale_date) <= 60 THEN 'Active (31-60 days)'::text
            WHEN (a.anchor_date - so.last_sale_date) <= 90 THEN 'Slow Moving (61-90 days)'::text
            WHEN (a.anchor_date - so.last_sale_date) <= 120 THEN 'To Liquidate Stock (91-120 days)'::text
            WHEN (a.anchor_date - so.last_sale_date) <= 180 THEN 'Stagnant (121-180 days)'::text
            ELSE 'Dead Stock'::text
        END AS stock_status_detail,
    sa.stock_days_newest,
    sa.stock_days_oldest
   FROM stock s
     LEFT JOIN prod p ON p.product_code::text = s.product_code::text
     LEFT JOIN file_attrs fa ON fa.product_code = s.product_code::text
     LEFT JOIN stock_age sa ON sa.product_code::text = s.product_code::text AND sa.location::text = s.location::text
     LEFT JOIN sold so ON so.product_code::text = s.product_code::text
     CROSS JOIN anchor a
WITH DATA;
CREATE UNIQUE INDEX ux_mv_stock_sales_summary ON shinde_shoes.mv_stock_sales_summary USING btree (product_code, location);

COMMIT;
