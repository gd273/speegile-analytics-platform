-- 064 rollback: put back mv_stock_sales_summary as it was before 064 (one row per product).
BEGIN;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_sales_summary;
-- mv_stock_sales_summary (unchanged)
CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_sales_summary AS
WITH stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            sum(v_stock_current.current_qty) AS stock_qty
           FROM shinde_shoes.v_stock_current
          WHERE v_stock_current."ProductCode" IS NOT NULL
          GROUP BY v_stock_current."ProductCode"
         HAVING sum(v_stock_current.current_qty) > 0::numeric
        ), stock_age AS (
         SELECT pc."ProductCodeName" AS product_code,
            round(sum(s_1."StockDays"::numeric * s_1."Qty") / NULLIF(sum(s_1."Qty"), 0::numeric), 1) AS stock_age_days
           FROM shinde_shoes.stg_stock_2 s_1
             JOIN shinde_shoes."DimProduct" dp ON dp."SKU"::text = s_1."SKU"::text
             JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = dp."ProductCodeKey"
          WHERE s_1.load_id = (( SELECT max(stg_stock_2.load_id) AS max
                   FROM shinde_shoes.stg_stock_2)) AND s_1."Qty" > 0::numeric AND s_1."StockDays" IS NOT NULL
          GROUP BY pc."ProductCodeName"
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
        )
 SELECT s.product_code,
    p.product_description,
    p.brand_name,
    p.supplier_name,
    p.category,
    s.stock_qty,
    sa.stock_age_days,
    COALESCE(so.sold_qty, 0::bigint) AS sold_qty,
    so.last_sale_date,
    a.anchor_date,
    a.anchor_date - so.last_sale_date AS days_since_last_sale
   FROM stock s
     JOIN prod p ON p.product_code::text = s.product_code::text
     LEFT JOIN stock_age sa ON sa.product_code::text = s.product_code::text
     LEFT JOIN sold so ON so.product_code::text = s.product_code::text
     CROSS JOIN anchor a
WITH DATA;
CREATE UNIQUE INDEX ux_mv_stock_sales_summary ON shinde_shoes.mv_stock_sales_summary USING btree (product_code);
COMMIT;
