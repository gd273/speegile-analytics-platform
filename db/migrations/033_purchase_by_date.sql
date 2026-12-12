-- 033_purchase_by_date.sql
-- Purchases are stored by bill date so we know which date, which product, how many were bought:
--   * shinde_shoes.purchase_fact_detail : one row per purchase bill line (validated rows of a purchase file)
--   * shinde_shoes.v_purchase_daily     : date x product code x store x supplier summary for analysis
--   * sp_process_purchase_load          : resolves keys / creates new SKUs (as before) and stores the lines.
--     It does NOT write stock_transaction, stock_fact_master or purchase_fact_master any more:
--     purchases no longer change stock. Duplicate-bill check and purchase_bill_register are unchanged.
-- Existing purchase data (stg_purchase_2) is backfilled at the end.
-- Rollback: 033_purchase_by_date_rollback.sql

CREATE TABLE IF NOT EXISTS shinde_shoes.purchase_fact_detail (
    purchase_id       bigserial PRIMARY KEY,
    load_id           integer       NOT NULL,
    row_no            bigint        NOT NULL,
    bill_no           varchar(255),
    bill_date         date          NOT NULL,
    "DateKey"         integer       REFERENCES shinde_shoes."DimDate"("DateKey"),
    "SKUKey"          integer       NOT NULL REFERENCES shinde_shoes."DimProduct"("SKUKey"),
    "LocationKey"     integer       NOT NULL REFERENCES shinde_shoes."DimLocation"("LocationKey"),
    "BrandKey"        integer       REFERENCES shinde_shoes."DimBrand"("BrandKey"),
    "ProductCodeKey"  integer       REFERENCES shinde_shoes."DimProductCode"("ProductCodeKey"),
    "ColorKey"        integer       REFERENCES shinde_shoes."DimColour"("ColourKey"),
    "SizeKey"         integer       REFERENCES shinde_shoes."DimSize"("SizeKey"),
    "SupplierKey"     integer       REFERENCES shinde_shoes."DimSupplier"("SupplierKey"),
    "CategoryKey"     integer       REFERENCES shinde_shoes."DimCategory"("CategoryKey"),
    "SubCategoryKey"  integer       REFERENCES shinde_shoes."DimSubCategory"("SubCategoryKey"),
    qty               numeric(18,3) NOT NULL,
    mrp               numeric(18,2),
    sale_rate         numeric(18,2),
    purchase_rate     numeric(18,2),
    amount            numeric(18,2),
    taxable_amount    numeric(18,2),
    net_amount        numeric(18,2),
    created_at        timestamp     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by        text,
    CONSTRAINT ux_purchase_fact_detail_line UNIQUE (load_id, row_no)
);

CREATE INDEX IF NOT EXISTS ix_purchase_fact_detail_date     ON shinde_shoes.purchase_fact_detail (bill_date);
CREATE INDEX IF NOT EXISTS ix_purchase_fact_detail_sku      ON shinde_shoes.purchase_fact_detail ("SKUKey");
CREATE INDEX IF NOT EXISTS ix_purchase_fact_detail_pcode    ON shinde_shoes.purchase_fact_detail ("ProductCodeKey");
CREATE INDEX IF NOT EXISTS ix_purchase_fact_detail_supplier ON shinde_shoes.purchase_fact_detail ("SupplierKey");
CREATE INDEX IF NOT EXISTS ix_purchase_fact_detail_location ON shinde_shoes.purchase_fact_detail ("LocationKey");

CREATE OR REPLACE VIEW shinde_shoes.v_purchase_daily AS
SELECT p.bill_date,
       pc."ProductCodeName"       AS product_code,
       pc."ProdDescription"       AS product_description,
       b."BrandName"              AS brand_name,
       su."SupplierName"          AS supplier_name,
       l."locationName"           AS location_name,
       SUM(p.qty)                 AS purchased_qty,
       SUM(p.amount)              AS amount,
       SUM(p.net_amount)          AS net_amount,
       COUNT(DISTINCT p.bill_no)  AS bills
FROM   shinde_shoes.purchase_fact_detail p
LEFT   JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = p."ProductCodeKey"
LEFT   JOIN shinde_shoes."DimBrand"       b  ON b."BrandKey"        = p."BrandKey"
LEFT   JOIN shinde_shoes."DimSupplier"    su ON su."SupplierKey"    = p."SupplierKey"
LEFT   JOIN shinde_shoes."DimLocation"    l  ON l."LocationKey"     = p."LocationKey"
GROUP  BY p.bill_date, pc."ProductCodeName", pc."ProdDescription", b."BrandName", su."SupplierName", l."locationName";


CREATE OR REPLACE PROCEDURE shinde_shoes.sp_process_purchase_load(IN p_load_id integer)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id              bigint;   -- shinde_shoes.proc_run_log
    v_total_rows          integer := 0;
    v_existing_sku_rows   integer := 0;
    v_new_sku_rows        integer := 0;
    v_new_skus_created    integer := 0;
    v_unresolvable_rows   integer := 0;
    v_lines_stored        integer := 0;
BEGIN
    v_run_id := shinde_shoes.fn_proc_run_start('sp_process_purchase_load', p_load_id, NULL);

    -- STEP 1: something to process?
    SELECT COUNT(*) INTO v_total_rows
    FROM   shinde_shoes.stg_purchase_2
    WHERE  load_id = p_load_id;

    IF v_total_rows = 0 THEN
        RAISE EXCEPTION 'No validated purchase records found for load_id % in stg_purchase_2', p_load_id;
    END IF;

    -- STEP 2: resolve every dimension key, create missing SKUs, store the bill lines by date
    WITH

    attrs AS (
        SELECT
            i.load_id,
            i.row_no,
            i.created_by,
            TRIM(i."SKU")              AS "SKU",
            i."BillNo",
            loc."LocationKey",
            brand_lookup."BrandKey",
            category_lookup."CategoryKey",
            subcategory_lookup."SubCategoryKey",
            productcode_lookup."ProductCodeKey",
            color_lookup."ColorKey",
            size_lookup."SizeKey",
            supplier_lookup."SupplierKey",
            date_lookup."DateKey",
            COALESCE(i."Qty", 0)       AS "Qty",
            COALESCE(i."BillDate", CURRENT_DATE) AS "BillDate",
            i."ProductDesc"            AS "ProductDesc",
            i."CategoryDesc"           AS "CategoryDesc",
            COALESCE(i."MRP", 0)       AS "MRP",
            COALESCE(i."SaleRate", 0)  AS "SaleRate",
            i."PurchaseRate", i."Amount", i."TaxableAmount", i."NetAmount"

        FROM shinde_shoes.stg_purchase_2 i

        CROSS JOIN LATERAL (
            SELECT NULLIF(shinde_shoes."Fn_Validate_Location"(TRIM(i."LocationName"), i."SKU", NULL::integer), 0) AS "LocationKey"
        ) loc
        CROSS JOIN LATERAL (
            SELECT NULLIF(shinde_shoes."Fn_Validate_Brand"(TRIM(i."Brand"), i."SKU"), 0) AS "BrandKey"
        ) brand_lookup
        CROSS JOIN LATERAL (
            SELECT NULLIF(shinde_shoes."Fn_Validate_Category"(TRIM(i."CategoryDesc"), TRIM(i."CategoryCode"), i."SKU"), 0) AS "CategoryKey"
        ) category_lookup
        CROSS JOIN LATERAL (
            SELECT NULLIF(shinde_shoes."Fn_Validate_SubCategory"(
                category_lookup."CategoryKey", TRIM(i."SubCategoryCode"), TRIM(i."SubCategoryDesc"), i."SKU"), 0) AS "SubCategoryKey"
        ) subcategory_lookup
        CROSS JOIN LATERAL (
            SELECT NULLIF(shinde_shoes."Fn_Validate_ProductCode"(
                subcategory_lookup."SubCategoryKey", TRIM(i."ProductCode"), TRIM(i."ProductDesc"), i."SKU"), 0) AS "ProductCodeKey"
        ) productcode_lookup
        CROSS JOIN LATERAL (
            SELECT NULLIF(shinde_shoes."Fn_Validate_Color"(TRIM(i."ColorDesc"), TRIM(i."ColorCode"), i."SKU"), 0) AS "ColorKey"
        ) color_lookup
        CROSS JOIN LATERAL (
            SELECT NULLIF(shinde_shoes."Fn_Validate_Size"(TRIM(i."Size"), TRIM(i."SizeRange"), i."SKU"), 0) AS "SizeKey"
        ) size_lookup
        CROSS JOIN LATERAL (
            SELECT NULLIF(shinde_shoes."Fn_Validate_Supplier"(TRIM(i."Supplier"), i."SKU"), 0) AS "SupplierKey"
        ) supplier_lookup
        CROSS JOIN LATERAL (
            SELECT shinde_shoes."Fn_Load_DimDate"(COALESCE(i."BillDate", CURRENT_DATE)) AS "DateKey"
        ) date_lookup

        WHERE i.load_id = p_load_id
    ),

    new_sku_candidates AS (
        SELECT DISTINCT ON (a."SKU")
            a."SKU", a."BrandKey", a."ProductCodeKey", a."ColorKey",
            a."SizeKey", a."SupplierKey", a."ProductDesc", a."CategoryDesc",
            a."MRP", a."SaleRate", a."BillDate"
        FROM attrs a
        WHERE NOT EXISTS (SELECT 1 FROM shinde_shoes."DimProduct" dp WHERE dp."SKU" = a."SKU")
          AND a."BrandKey" IS NOT NULL
          AND a."ProductCodeKey" IS NOT NULL
          AND a."ColorKey" IS NOT NULL
          AND a."SizeKey" IS NOT NULL
          AND a."SupplierKey" IS NOT NULL
        ORDER BY a."SKU", a.row_no DESC
    ),

    new_products AS (
        INSERT INTO shinde_shoes."DimProduct"
        (
            "BrandKey", "ProductCodeKey", "ColorKey", "SizeKey", "SupplierKey",
            "SKU", "ProductDesc", "CategoryDesc", "MRP", "SaleRate", "PurchaseDate"
        )
        SELECT
            "BrandKey", "ProductCodeKey", "ColorKey", "SizeKey", "SupplierKey",
            "SKU", "ProductDesc", "CategoryDesc", "MRP", "SaleRate", "BillDate"
        FROM new_sku_candidates
        ON CONFLICT ("SKU") DO NOTHING
        RETURNING "SKUKey", "SKU"
    ),

    resolved AS (
        SELECT
            a.load_id, a.row_no, a.created_by, a."BillNo",
            COALESCE(dp."SKUKey", np."SKUKey") AS "SKUKey",
            a."LocationKey", a."BrandKey", a."CategoryKey", a."SubCategoryKey",
            a."ProductCodeKey", a."ColorKey", a."SizeKey", a."SupplierKey",
            a."Qty", a."BillDate", a."DateKey",
            a."MRP", a."SaleRate", a."PurchaseRate", a."Amount", a."TaxableAmount", a."NetAmount"
        FROM attrs a
        LEFT JOIN shinde_shoes."DimProduct" dp ON dp."SKU" = a."SKU"
        LEFT JOIN new_products np ON np."SKU" = a."SKU"
        WHERE COALESCE(dp."SKUKey", np."SKUKey") IS NOT NULL
    ),

    stored AS (
        INSERT INTO shinde_shoes.purchase_fact_detail
        (
            load_id, row_no, bill_no, bill_date, "DateKey",
            "SKUKey", "LocationKey", "BrandKey", "ProductCodeKey", "ColorKey", "SizeKey", "SupplierKey",
            "CategoryKey", "SubCategoryKey",
            qty, mrp, sale_rate, purchase_rate, amount, taxable_amount, net_amount, created_by
        )
        SELECT
            r.load_id, r.row_no, r."BillNo", r."BillDate", r."DateKey",
            r."SKUKey", r."LocationKey", r."BrandKey", r."ProductCodeKey", r."ColorKey", r."SizeKey", r."SupplierKey",
            r."CategoryKey", r."SubCategoryKey",
            r."Qty", r."MRP", r."SaleRate", r."PurchaseRate", r."Amount", r."TaxableAmount", r."NetAmount", r.created_by
        FROM resolved r
        WHERE r."LocationKey" IS NOT NULL
        ON CONFLICT (load_id, row_no) DO NOTHING
        RETURNING 1
    )

    SELECT
        (SELECT COUNT(*) FROM attrs a
           WHERE EXISTS (SELECT 1 FROM shinde_shoes."DimProduct" dp WHERE dp."SKU" = a."SKU")),
        (SELECT COUNT(*) FROM attrs a
           WHERE EXISTS (SELECT 1 FROM new_products np WHERE np."SKU" = a."SKU")),
        (SELECT COUNT(*) FROM new_products),
        (SELECT COUNT(*) FROM attrs a
           WHERE NOT EXISTS (SELECT 1 FROM shinde_shoes."DimProduct" dp WHERE dp."SKU" = a."SKU")
             AND NOT EXISTS (SELECT 1 FROM new_products np WHERE np."SKU" = a."SKU")),
        (SELECT COUNT(*) FROM stored)
    INTO v_existing_sku_rows, v_new_sku_rows, v_new_skus_created, v_unresolvable_rows, v_lines_stored;

    RAISE NOTICE
        'Purchase file stored by date. Load ID: %, rows: %, already in DimProduct: %, new-SKU rows (auto-created): % (% distinct new SKUs), skipped (new SKU with a missing attribute): %, bill lines stored in purchase_fact_detail: %. Stock is not changed by purchases.',
        p_load_id, v_total_rows, v_existing_sku_rows, v_new_sku_rows, v_new_skus_created, v_unresolvable_rows, v_lines_stored;

    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('total_rows', v_total_rows, 'new_skus', v_new_skus_created, 'skipped', v_unresolvable_rows, 'lines_stored', v_lines_stored));
END;
$procedure$;


-- Backfill: purchase loads already in stg_purchase_2 (idempotent: lines already stored are skipped)
DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT DISTINCT load_id FROM shinde_shoes.stg_purchase_2 ORDER BY load_id LOOP
        CALL shinde_shoes.sp_process_purchase_load(r.load_id);
    END LOOP;
END $$;
