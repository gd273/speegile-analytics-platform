-- 097_sales_return_load.sql
-- Step 3 of the sales return upload: the procedures that save the file.
--
--   shinde_shoes.sp_load_sales_return_set(p_load_id)
--     Reads "stg-return-1" (the uploaded file, 72 columns) and writes
--       - the dimensions it needs (only NEW rows are added; existing dimension rows are never changed),
--       - FactSalesReturnMaster (one row per return bill) and FactSalesReturnDetail (one row per line),
--       - "stg-return-2" (the rows that were loaded, with the key of the sale each one was matched to).
--     Rules:
--       1. A bad file stops the whole load with a clear message and saves nothing: invalid BillDate or
--          SaleBillDate1, empty BillNo / SaleBillNo1 / SKU / LocationName, a SKU that is not 12 digits,
--          a BillDate that is not in DimDate, a return bill that points to more than one sale.
--       2. Each return is matched to its original sale with fn_match_sales_return_bills (migration 096):
--          SaleBillNo1 + SaleBillDate1 + store. Rows whose sale is not found are SKIPPED (the upload asks
--          the user to Proceed or Reject before this procedure is called). If no row matches, it stops.
--       3. A return bill (store + date + BillNo) that is already loaded stops the whole load.
--       4. Same layout rules as sp_load_sales_set (DimSize = size + range, unknown = key 0), but customers
--          that already exist are left as they are (a return file must not overwrite sales data).
--       5. Quantities are stored as in the file (positive). The sign is a reporting decision for later.
--
--   shinde_shoes.sp_backup_sales_return_load(p_load_id)
--     Copies "stg-return-2" into backup_stg_2_sales_return, tagged with the load_id (same idea as
--     sp_backup_sales_load, migration 089). It refuses to run twice for the same load_id and refuses an
--     empty "stg-return-2".
--
-- The backend calls both in the same transaction (tenants_handler.py, step 5).
-- Safe to run more than once. Run on the local database (port 5433) first.
-- Rollback: 097_sales_return_load_rollback.sql
BEGIN;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_load_sales_return_set(IN p_load_id integer DEFAULT NULL)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id     bigint;
    v_max_rowno  integer;
    v_bad        text;
    v_rows_total integer;
    v_rows_load  integer;
    v_bills      integer;
BEGIN
    v_run_id := shinde_shoes.fn_proc_run_start('sp_load_sales_return_set', p_load_id, NULL);

    SELECT COALESCE(MAX(row_no), 0) INTO v_max_rowno FROM shinde_shoes."FactSalesReturnDetail";

    -- ── 1. Parse every staging row once ────────────────────────────────────
    DROP TABLE IF EXISTS pg_temp._ret_rows;
    CREATE TEMP TABLE _ret_rows ON COMMIT DROP AS
    SELECT s.*,
           shinde_shoes.parse_date_dd_mm_yyyy(s."BillDate")      AS bill_date,
           shinde_shoes.parse_date_dd_mm_yyyy(s."SaleBillDate1") AS sale_date,
           shinde_shoes.parse_date_dd_mm_yyyy(s."SaleBillDate")  AS sale_date_orig,
           shinde_shoes.parse_date_dd_mm_yyyy(s."LastPurDate")   AS last_pur_date,
           trim(s."LocationName")                                AS loc_name
    FROM   shinde_shoes."stg-return-1" s;

    SELECT count(*) INTO v_rows_total FROM _ret_rows;
    IF v_rows_total = 0 THEN
        RAISE EXCEPTION 'Sales return file has no rows.';
    END IF;

    -- ── 2. Checks: a bad row stops the whole load (row numbers = data rows of the file) ──
    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM  (SELECT row_no FROM _ret_rows WHERE bill_date IS NULL ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales return file has an invalid BillDate in row(s): %', v_bad;
    END IF;

    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM  (SELECT row_no FROM _ret_rows WHERE sale_date IS NULL ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales return file has an invalid SaleBillDate1 in row(s): %', v_bad;
    END IF;

    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM  (SELECT row_no FROM _ret_rows WHERE "BillNo" IS NULL ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales return file has an empty BillNo in row(s): %', v_bad;
    END IF;

    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM  (SELECT row_no FROM _ret_rows WHERE "SaleBillNo1" IS NULL ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales return file has an empty SaleBillNo1 in row(s): %', v_bad;
    END IF;

    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM  (SELECT row_no FROM _ret_rows WHERE loc_name IS NULL OR loc_name = '' ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales return file has an empty LocationName in row(s): %', v_bad;
    END IF;

    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM  (SELECT row_no FROM _ret_rows WHERE "SKU" IS NULL OR trim("SKU") = '' ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales return file has an empty SKU in row(s): %', v_bad;
    END IF;

    -- SKU must be 12 digits (catches Excel's "1.01E+11"), same rule as sp_check_sku_format for sales.
    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM  (SELECT row_no FROM _ret_rows WHERE btrim("SKU") !~ '^[0-9]{12}$' ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales return file has an invalid SKU (must be 12 digits) in row(s): %. In Excel, format the SKU column as Text and upload again.', v_bad;
    END IF;

    -- One return bill points to one sale (the master holds one sale link per bill).
    SELECT string_agg(DISTINCT "BillNo"::text, ', ') INTO v_bad
    FROM  (SELECT "BillNo" FROM _ret_rows
           GROUP  BY loc_name, bill_date, "BillNo"
           HAVING count(DISTINCT "SaleBillNo1"::text || '|' || sale_date::text) > 1) t;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'These return bills point to more than one sale bill: %', v_bad;
    END IF;

    -- ── 3. Match to the original sale; rows with no sale found are skipped ──
    ALTER TABLE _ret_rows ADD COLUMN sale_bill_key integer;

    UPDATE _ret_rows r
    SET    sale_bill_key = m.sale_bill_key
    FROM   shinde_shoes.fn_match_sales_return_bills(
               (SELECT jsonb_agg(DISTINCT jsonb_build_object(
                           'sale_bill_no',   x."SaleBillNo1",
                           'sale_bill_date', x.sale_date::text,
                           'store',          x.loc_name))
                FROM   _ret_rows x)) m
    WHERE  m.sale_bill_no   = r."SaleBillNo1"
      AND  m.sale_bill_date = r.sale_date
      AND  m.store          = r.loc_name;

    DELETE FROM _ret_rows WHERE sale_bill_key IS NULL;
    SELECT count(*) INTO v_rows_load FROM _ret_rows;
    IF v_rows_load = 0 THEN
        RAISE EXCEPTION 'None of the % return rows matches a sale bill (SaleBillNo1 + SaleBillDate1 + store). Nothing was loaded.', v_rows_total;
    END IF;
    IF v_rows_load < v_rows_total THEN
        RAISE NOTICE 'sp_load_sales_return_set: % of % rows skipped, their sale bill was not found.', v_rows_total - v_rows_load, v_rows_total;
    END IF;

    -- ── 4. Dimensions: add only what is new (first value seen wins) ────────
    ALTER TABLE _ret_rows
        ADD COLUMN brand_key integer, ADD COLUMN category_key integer, ADD COLUMN subcategory_key integer,
        ADD COLUMN productcode_key integer, ADD COLUMN colour_key integer, ADD COLUMN size_key integer,
        ADD COLUMN supplier_key integer, ADD COLUMN sku_key integer, ADD COLUMN customer_key integer,
        ADD COLUMN location_key integer, ADD COLUMN salesperson_key integer, ADD COLUMN date_key integer,
        ADD COLUMN time_key integer;

    INSERT INTO shinde_shoes."DimBrand" ("BrandName")
    SELECT DISTINCT trim("Brand") FROM _ret_rows
    WHERE  "Brand" IS NOT NULL AND trim("Brand") <> '' AND "Brand" <> '0'
    ON CONFLICT ("BrandName") DO NOTHING;

    INSERT INTO shinde_shoes."DimCategory" ("CategoryName", "CategoryCode")
    SELECT DISTINCT ON (trim("CategoryDesc")) trim("CategoryDesc"), COALESCE(NULLIF(trim("CategoryCode"), ''), '0')
    FROM   _ret_rows
    WHERE  "CategoryDesc" IS NOT NULL AND trim("CategoryDesc") <> '' AND "CategoryDesc" <> '0'
      AND  "CategoryCode" IS NOT NULL AND trim("CategoryCode") <> '' AND "CategoryCode" <> '0'
    ORDER  BY trim("CategoryDesc"), row_no
    ON CONFLICT ("CategoryName") DO NOTHING;

    UPDATE _ret_rows r SET
        brand_key = CASE WHEN r."Brand" IS NULL OR trim(r."Brand") = '' OR r."Brand" = '0' THEN 0
                         ELSE COALESCE((SELECT b."BrandKey" FROM shinde_shoes."DimBrand" b
                                        WHERE b."BrandName" = trim(r."Brand")), 0) END,
        category_key = CASE WHEN r."CategoryDesc" IS NULL OR trim(r."CategoryDesc") = '' OR r."CategoryDesc" = '0'
                              OR r."CategoryCode" IS NULL OR trim(r."CategoryCode") = '' OR r."CategoryCode" = '0' THEN 0
                         ELSE COALESCE((SELECT c."CategoryKey" FROM shinde_shoes."DimCategory" c
                                        WHERE c."CategoryName" = trim(r."CategoryDesc")), 0) END;

    INSERT INTO shinde_shoes."DimSubCategory" ("SubCategoryName", "SubCategoryCode", "CategoryKey")
    SELECT DISTINCT ON (trim("SubCategoryDesc")) trim("SubCategoryDesc"), COALESCE(NULLIF(trim("SubCategoryCode"), ''), '0'), category_key
    FROM   _ret_rows
    WHERE  "SubCategoryDesc" IS NOT NULL AND trim("SubCategoryDesc") <> '' AND "SubCategoryDesc" <> '0'
      AND  "SubCategoryCode" IS NOT NULL AND trim("SubCategoryCode") <> '' AND "SubCategoryCode" <> '0'
    ORDER  BY trim("SubCategoryDesc"), row_no
    ON CONFLICT ("SubCategoryName") DO NOTHING;

    UPDATE _ret_rows r SET
        subcategory_key = CASE WHEN r."SubCategoryDesc" IS NULL OR trim(r."SubCategoryDesc") = '' OR r."SubCategoryDesc" = '0'
                                 OR r."SubCategoryCode" IS NULL OR trim(r."SubCategoryCode") = '' OR r."SubCategoryCode" = '0' THEN 0
                            ELSE COALESCE((SELECT s."SubCategoryKey" FROM shinde_shoes."DimSubCategory" s
                                           WHERE s."SubCategoryName" = trim(r."SubCategoryDesc")), 0) END;

    INSERT INTO shinde_shoes."DimProductCode" ("ProductCodeName", "ProdDescription", "SubCategoryKey")
    SELECT DISTINCT ON (trim("ProductCode")) trim("ProductCode"), COALESCE(NULLIF(trim("ProductDesc"), ''), '0'), subcategory_key
    FROM   _ret_rows
    WHERE  "ProductCode" IS NOT NULL AND trim("ProductCode") <> '' AND "ProductCode" <> '0'
      AND  "ProductDesc" IS NOT NULL AND trim("ProductDesc") <> '' AND "ProductDesc" <> '0'
    ORDER  BY trim("ProductCode"), row_no
    ON CONFLICT DO NOTHING;

    INSERT INTO shinde_shoes."DimColour" ("ColourName", "ColourCode")
    SELECT DISTINCT ON (trim("ColorDesc")) trim("ColorDesc"), trim("ColorCode")
    FROM   _ret_rows
    WHERE  "ColorDesc" IS NOT NULL AND trim("ColorDesc") <> '' AND "ColorDesc" <> '0'
      AND  "ColorCode" IS NOT NULL AND trim("ColorCode") <> '' AND "ColorCode" <> '0'
    ORDER  BY trim("ColorDesc"), row_no
    ON CONFLICT ("ColourName") DO NOTHING;

    -- DimSize layout (migration 075): SizeName = the size, SizeRange = the range group; unique on both together.
    INSERT INTO shinde_shoes."DimSize" ("SizeName", "SizeRange")
    SELECT DISTINCT trim("Size"), trim("SizeRange")
    FROM   _ret_rows
    WHERE  "SizeRange" IS NOT NULL AND trim("SizeRange") <> '' AND "SizeRange" <> '0'
      AND  "Size" IS NOT NULL AND trim("Size") <> '' AND "Size" <> '0'
    ON CONFLICT ("SizeName", "SizeRange") DO NOTHING;

    INSERT INTO shinde_shoes."DimSupplier" ("SupplierName")
    SELECT DISTINCT trim("Supplier") FROM _ret_rows
    WHERE  "Supplier" IS NOT NULL AND trim("Supplier") <> '' AND "Supplier" <> '0'
    ON CONFLICT ("SupplierName") DO NOTHING;

    UPDATE _ret_rows r SET
        productcode_key = CASE WHEN r."ProductCode" IS NULL OR trim(r."ProductCode") = '' OR r."ProductCode" = '0'
                                 OR r."ProductDesc" IS NULL OR trim(r."ProductDesc") = '' OR r."ProductDesc" = '0' THEN 0
                            ELSE COALESCE((SELECT p."ProductCodeKey" FROM shinde_shoes."DimProductCode" p
                                           WHERE p."ProductCodeName" = trim(r."ProductCode")), 0) END,
        -- Colour / Size / Supplier: looked up by the untrimmed value, as sales does.
        colour_key = CASE WHEN r."ColorDesc" IS NULL OR trim(r."ColorDesc") = '' OR r."ColorDesc" = '0'
                            OR r."ColorCode" IS NULL OR trim(r."ColorCode") = '' OR r."ColorCode" = '0' THEN 0
                       ELSE COALESCE((SELECT c."ColourKey" FROM shinde_shoes."DimColour" c
                                      WHERE c."ColourName" = r."ColorDesc"), 0) END,
        size_key = CASE WHEN r."SizeRange" IS NULL OR trim(r."SizeRange") = '' OR r."SizeRange" = '0'
                          OR r."Size" IS NULL OR trim(r."Size") = '' OR r."Size" = '0' THEN 0
                     ELSE COALESCE((SELECT z."SizeKey" FROM shinde_shoes."DimSize" z
                                    WHERE z."SizeName" = r."Size" AND z."SizeRange" = r."SizeRange"), 0) END,
        supplier_key = CASE WHEN r."Supplier" IS NULL OR trim(r."Supplier") = '' OR r."Supplier" = '0' THEN 0
                         ELSE COALESCE((SELECT s."SupplierKey" FROM shinde_shoes."DimSupplier" s
                                        WHERE s."SupplierName" = r."Supplier"), 0) END;

    INSERT INTO shinde_shoes."DimProduct"
        ("BrandKey", "ProductCodeKey", "ColorKey", "SizeKey", "SupplierKey",
         "SKU", "ProductDesc", "CategoryDesc", "MRP", "SaleRate", "PurchaseDate")
    SELECT DISTINCT ON ("SKU")
           brand_key, productcode_key, colour_key, size_key, supplier_key,
           "SKU", "ProductDesc", "CategoryDesc", COALESCE("MRP", 0), COALESCE("SaleRate", 0), last_pur_date
    FROM   _ret_rows
    ORDER  BY "SKU", row_no
    ON CONFLICT ("SKU") DO NOTHING;

    -- Customer / store / salesperson: new ones are added, existing ones are left as they are.
    INSERT INTO shinde_shoes."DimCustomer" ("MobileNo", "Customer", "GSTIN")
    SELECT DISTINCT ON ("MobileNo")
           "MobileNo",
           COALESCE(NULLIF(trim("Customer"), ''), "MobileNo"::varchar),
           COALESCE(NULLIF(trim("GSTIN"), ''), '0')
    FROM   _ret_rows
    WHERE  "MobileNo" IS NOT NULL AND "MobileNo" <> 0
    ORDER  BY "MobileNo", row_no DESC
    ON CONFLICT ("MobileNo") DO NOTHING;

    INSERT INTO shinde_shoes."DimLocation" ("locationName")
    SELECT DISTINCT loc_name FROM _ret_rows
    WHERE  loc_name <> '0'
    ON CONFLICT ("locationName") DO NOTHING;

    INSERT INTO shinde_shoes."DimSalesPerson" ("SalesPersonName")
    SELECT DISTINCT trim("SalesMan1Name") FROM _ret_rows
    WHERE  trim("SalesMan1Name") IS NOT NULL AND trim("SalesMan1Name") <> '' AND trim("SalesMan1Name") <> '0'
    ON CONFLICT ("SalesPersonName") DO NOTHING;

    UPDATE _ret_rows r SET
        sku_key         = (SELECT p."SKUKey" FROM shinde_shoes."DimProduct" p WHERE p."SKU" = r."SKU"),
        customer_key    = CASE WHEN r."MobileNo" IS NULL OR r."MobileNo" = 0 THEN 0
                               ELSE COALESCE((SELECT c."CustomerKey" FROM shinde_shoes."DimCustomer" c
                                              WHERE c."MobileNo" = r."MobileNo"), 0) END,
        location_key    = COALESCE((SELECT l."LocationKey" FROM shinde_shoes."DimLocation" l
                                    WHERE l."locationName" = r.loc_name), 0),
        salesperson_key = CASE WHEN trim(r."SalesMan1Name") IS NULL OR trim(r."SalesMan1Name") IN ('', '0') THEN 0
                               ELSE COALESCE((SELECT s."SalesPersonKey" FROM shinde_shoes."DimSalesPerson" s
                                              WHERE s."SalesPersonName" = trim(r."SalesMan1Name")), 0) END,
        date_key        = (SELECT d."DateKey" FROM shinde_shoes."DimDate" d WHERE d."Fulldate" = r.bill_date),
        time_key        = CASE WHEN r."Time" IS NULL THEN 0
                               ELSE COALESCE((SELECT t."TimeKey" FROM shinde_shoes."DimTime" t
                                              WHERE t."Time" = make_time(extract(hour FROM r."Time")::int, 0, 0)), 0) END;

    -- A return needs its real date: the "unknown" date key would break the per-store date check.
    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM  (SELECT row_no FROM _ret_rows WHERE date_key IS NULL ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales return file has a BillDate that is not in the date dimension (DimDate) in row(s): %', v_bad;
    END IF;

    -- ── 5. Already loaded? (same return bill, store and date) ───────────────
    SELECT string_agg(DISTINCT r."BillNo"::text, ', ') INTO v_bad
    FROM   _ret_rows r
    JOIN   shinde_shoes."FactSalesReturnMaster" m
           ON  m."Og_ReturnBillNo" = r."BillNo"
           AND m."LocationFrKey"   = r.location_key
           AND m."DateFrKey"       = r.date_key;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'These return bills were already loaded for the same date and store: %', v_bad;
    END IF;

    -- ── 6. Staging copy of what is loaded (the backup reads this) ───────────
    TRUNCATE shinde_shoes."stg-return-2";
    INSERT INTO shinde_shoes."stg-return-2" (
        "BillNo", "BillDate", "SKU", "SourceCode", "AlternateCode", "ProductCode", "ProductDesc",
        "Composite", "CategoryCode", "CategoryDesc", "SubCategoryCode", "SubCategoryDesc",
        "OptionalCategory", "ProductGroup", "ColorCode", "ColorDesc", "Brand", "Size", "Qty", "PackQty",
        "TotalQty", "MRP", "SaleRate", "ProductDiscountPer", "ProductDiscountAmount", "Rate", "Amount",
        "BillDiscount", "RateAfterDiscount", "TotalDiscountAmount", "TaxableAmount", "HSNCode", "HSNDesc",
        "TaxDesc", "TaxRate", "TaxAmount", "NetAmount", "CPCode", "Customer", "GSTIN", "MobileNo",
        "RetailGroup", "SalesMan1Name", "Salesman2Name", "SalesMan1Points", "SalesMan2Points",
        "SubCategoryCommission1", "SubCategoryCommission2", "Supplier", "StockType", "BillComment",
        "ProductComment", "Time", "Counter", "CreatedUser", "ModifiedUser", "LocationName", "VoucherType",
        "SaleBillNo", "SaleBillDate", "ChargeProductType", "SizeRange", "CessAmount", "DisplayStockDays",
        "CollectionName", "FitName", "WashName", "IsSkipScheme", "LastPurDate", "BillAmount",
        "SaleBillNo1", "SaleBillDate1",
        row_no, "SaleBillNoKey")
    SELECT "BillNo", "BillDate", "SKU", "SourceCode", "AlternateCode", "ProductCode", "ProductDesc",
        "Composite", "CategoryCode", "CategoryDesc", "SubCategoryCode", "SubCategoryDesc",
        "OptionalCategory", "ProductGroup", "ColorCode", "ColorDesc", "Brand", "Size", "Qty", "PackQty",
        "TotalQty", "MRP", "SaleRate", "ProductDiscountPer", "ProductDiscountAmount", "Rate", "Amount",
        "BillDiscount", "RateAfterDiscount", "TotalDiscountAmount", "TaxableAmount", "HSNCode", "HSNDesc",
        "TaxDesc", "TaxRate", "TaxAmount", "NetAmount", "CPCode", "Customer", "GSTIN", "MobileNo",
        "RetailGroup", "SalesMan1Name", "Salesman2Name", "SalesMan1Points", "SalesMan2Points",
        "SubCategoryCommission1", "SubCategoryCommission2", "Supplier", "StockType", "BillComment",
        "ProductComment", "Time", "Counter", "CreatedUser", "ModifiedUser", "LocationName", "VoucherType",
        "SaleBillNo", "SaleBillDate", "ChargeProductType", "SizeRange", "CessAmount", "DisplayStockDays",
        "CollectionName", "FitName", "WashName", "IsSkipScheme", "LastPurDate", "BillAmount",
        "SaleBillNo1", "SaleBillDate1",
           row_no + v_max_rowno, sale_bill_key
    FROM   _ret_rows
    ORDER  BY row_no;

    -- ── 7. Return bills: one row per bill, taken from its first line ────────
    INSERT INTO shinde_shoes."FactSalesReturnMaster"
        ("DateFrKey", "TimeFrKey", "CustomerFrKey", "SalesPersonFrKey", "LocationFrKey",
         "Og_ReturnBillNo", "SaleBillNoKey", "Og_SaleBillNo", "SaleBillDate",
         "SaleBillNo_Orig", "SaleBillDate_Orig", "BillAmount", "ReturnNetAmount",
         "BillTime", "BillComment", "BillCounter", "BillCreatedBy", "BillModifiedBy",
         "VoucherType", "RetailGroup", "CPCode", "Salesman2Name", "SalesMan1Points", "SalesMan2Points", "load_id")
    SELECT DISTINCT ON (location_key, date_key, "BillNo")
           date_key, time_key, COALESCE(customer_key, 0), COALESCE(salesperson_key, 0), location_key,
           "BillNo", sale_bill_key, "SaleBillNo1", sale_date,
           NULLIF(trim("SaleBillNo"), ''), sale_date_orig, COALESCE("BillAmount", 0), 0,   -- ReturnNetAmount: sum of the lines, step 9
           COALESCE("Time", '00:00:00'::time), COALESCE("BillComment", '0'),
           COALESCE("Counter", '0'), COALESCE("CreatedUser", '0'), COALESCE("ModifiedUser", '0'),
           "VoucherType", "RetailGroup", "CPCode", "Salesman2Name",
           COALESCE("SalesMan1Points", 0), COALESCE("SalesMan2Points", 0), p_load_id
    FROM   _ret_rows
    ORDER  BY location_key, date_key, "BillNo", row_no;

    -- ── 8. Bill lines: numbered 1, 2, 3 ... per bill in file order ──────────
    INSERT INTO shinde_shoes."FactSalesReturnDetail"
        ("ReturnBillKey", "BillLineNo", "SKUKey", "SourceCode", "AlternateCode", "Composite",
         "OptionalCategory", "ProductGroup", "Qty", "PackQty", "ReturnQty", "SKUMRP", "SKUSELLPRICE",
         "ProductDiscountPer", "ProductDiscountAmount", "Rate", "Amount", "BillDiscount",
         "RateAfterDiscount", "TotalDiscountAmount", "TaxableAmount", "HSNCode", "HSNDesc", "TaxDesc",
         "TaxRate", "TaxAmount", "NetAmount", "SubCategoryCommission1", "SubCategoryCommission2",
         "StockType", "ProductComment", "ChargeProductType", "CessAmount", "DisplayStockDays",
         "CollectionName", "FitName", "WashName", "IsSkipScheme", "LastPurDate", row_no)
    SELECT m."ReturnBillKey",
           row_number() OVER (PARTITION BY r.location_key, r.date_key, r."BillNo" ORDER BY r.row_no)::int,
           r.sku_key, r."SourceCode", r."AlternateCode", COALESCE(r."Composite", 0),
           r."OptionalCategory", r."ProductGroup", COALESCE(r."Qty", 0), COALESCE(r."PackQty", 0),
           COALESCE(r."TotalQty", 0), COALESCE(r."MRP", 0), COALESCE(r."SaleRate", 0),
           COALESCE(r."ProductDiscountPer", 0), COALESCE(r."ProductDiscountAmount", 0),
           COALESCE(r."Rate", 0), COALESCE(r."Amount", 0), COALESCE(r."BillDiscount", 0),
           COALESCE(r."RateAfterDiscount", 0), COALESCE(r."TotalDiscountAmount", 0),
           COALESCE(r."TaxableAmount", 0), r."HSNCode", r."HSNDesc", r."TaxDesc",
           COALESCE(r."TaxRate", 0), COALESCE(r."TaxAmount", 0),
           COALESCE(r."NetAmount", COALESCE(r."SaleRate", 0) * COALESCE(r."TotalQty", 0)),
           COALESCE(r."SubCategoryCommission1", 0), COALESCE(r."SubCategoryCommission2", 0),
           r."StockType", r."ProductComment", r."ChargeProductType", COALESCE(r."CessAmount", 0),
           COALESCE(r."DisplayStockDays", 0), r."CollectionName", r."FitName", r."WashName",
           r."IsSkipScheme", r.last_pur_date, r.row_no + v_max_rowno
    FROM   _ret_rows r
    JOIN   shinde_shoes."FactSalesReturnMaster" m
           ON  m."Og_ReturnBillNo" = r."BillNo"
           AND m."LocationFrKey"   = r.location_key
           AND m."DateFrKey"       = r.date_key;

    -- ── 9. Bill amount = sum of its lines ───────────────────────────────────
    UPDATE shinde_shoes."FactSalesReturnMaster" m
    SET    "ReturnNetAmount" = d.total
    FROM  (SELECT "ReturnBillKey", SUM("NetAmount") AS total
           FROM   shinde_shoes."FactSalesReturnDetail"
           WHERE  "ReturnBillKey" IN (SELECT "ReturnBillKey" FROM shinde_shoes."FactSalesReturnMaster"
                                      WHERE load_id IS NOT DISTINCT FROM p_load_id)
           GROUP  BY "ReturnBillKey") d
    WHERE  m."ReturnBillKey" = d."ReturnBillKey";

    SELECT count(*) INTO v_bills FROM shinde_shoes."FactSalesReturnMaster" WHERE load_id IS NOT DISTINCT FROM p_load_id;

    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object(
        'load_id', p_load_id, 'rows_in_file', v_rows_total, 'rows_loaded', v_rows_load,
        'rows_skipped_no_sale', v_rows_total - v_rows_load, 'bills_loaded', v_bills));
END;
$procedure$;


CREATE OR REPLACE PROCEDURE shinde_shoes.sp_backup_sales_return_load(IN p_load_id integer)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id bigint;
    v_rows   integer;
BEGIN
    IF p_load_id IS NULL THEN
        RAISE EXCEPTION 'sp_backup_sales_return_load: load_id is required.';
    END IF;

    v_run_id := shinde_shoes.fn_proc_run_start('sp_backup_sales_return_load', p_load_id, NULL);

    IF EXISTS (SELECT 1 FROM shinde_shoes.backup_stg_2_sales_return WHERE load_id = p_load_id) THEN
        RAISE EXCEPTION 'Sales return load % is already in backup_stg_2_sales_return. Not copying it again.', p_load_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM shinde_shoes."stg-return-2") THEN
        RAISE EXCEPTION 'Sales return load %: "stg-return-2" is empty, nothing to back up.', p_load_id;
    END IF;

    INSERT INTO shinde_shoes.backup_stg_2_sales_return (
        "BillNo", "BillDate", "SKU", "SourceCode", "AlternateCode", "ProductCode", "ProductDesc",
        "Composite", "CategoryCode", "CategoryDesc", "SubCategoryCode", "SubCategoryDesc",
        "OptionalCategory", "ProductGroup", "ColorCode", "ColorDesc", "Brand", "Size", "Qty", "PackQty",
        "TotalQty", "MRP", "SaleRate", "ProductDiscountPer", "ProductDiscountAmount", "Rate", "Amount",
        "BillDiscount", "RateAfterDiscount", "TotalDiscountAmount", "TaxableAmount", "HSNCode", "HSNDesc",
        "TaxDesc", "TaxRate", "TaxAmount", "NetAmount", "CPCode", "Customer", "GSTIN", "MobileNo",
        "RetailGroup", "SalesMan1Name", "Salesman2Name", "SalesMan1Points", "SalesMan2Points",
        "SubCategoryCommission1", "SubCategoryCommission2", "Supplier", "StockType", "BillComment",
        "ProductComment", "Time", "Counter", "CreatedUser", "ModifiedUser", "LocationName", "VoucherType",
        "SaleBillNo", "SaleBillDate", "ChargeProductType", "SizeRange", "CessAmount", "DisplayStockDays",
        "CollectionName", "FitName", "WashName", "IsSkipScheme", "LastPurDate", "BillAmount",
        "SaleBillNo1", "SaleBillDate1",
        row_no, "SaleBillNoKey", load_id)
    SELECT "BillNo", "BillDate", "SKU", "SourceCode", "AlternateCode", "ProductCode", "ProductDesc",
        "Composite", "CategoryCode", "CategoryDesc", "SubCategoryCode", "SubCategoryDesc",
        "OptionalCategory", "ProductGroup", "ColorCode", "ColorDesc", "Brand", "Size", "Qty", "PackQty",
        "TotalQty", "MRP", "SaleRate", "ProductDiscountPer", "ProductDiscountAmount", "Rate", "Amount",
        "BillDiscount", "RateAfterDiscount", "TotalDiscountAmount", "TaxableAmount", "HSNCode", "HSNDesc",
        "TaxDesc", "TaxRate", "TaxAmount", "NetAmount", "CPCode", "Customer", "GSTIN", "MobileNo",
        "RetailGroup", "SalesMan1Name", "Salesman2Name", "SalesMan1Points", "SalesMan2Points",
        "SubCategoryCommission1", "SubCategoryCommission2", "Supplier", "StockType", "BillComment",
        "ProductComment", "Time", "Counter", "CreatedUser", "ModifiedUser", "LocationName", "VoucherType",
        "SaleBillNo", "SaleBillDate", "ChargeProductType", "SizeRange", "CessAmount", "DisplayStockDays",
        "CollectionName", "FitName", "WashName", "IsSkipScheme", "LastPurDate", "BillAmount",
        "SaleBillNo1", "SaleBillDate1",
           row_no, "SaleBillNoKey", p_load_id
    FROM   shinde_shoes."stg-return-2"
    ORDER  BY row_no;

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE 'sp_backup_sales_return_load: % rows of load % saved in backup_stg_2_sales_return.', v_rows, p_load_id;
    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('load_id', p_load_id, 'rows_backed_up', v_rows));
END;
$procedure$;

COMMIT;
