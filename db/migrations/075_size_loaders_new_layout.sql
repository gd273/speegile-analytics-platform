-- 075: size handling in the loaders after DimSize became unique on (SizeName, SizeRange).
-- DimSize layout: SizeName = the size (e.g. '36'), SizeRange = the range group (e.g. '31 TO 46 KIDS').
--   * Fn_Validate_Size(size, range, sku): ON CONFLICT and the key lookup use both columns.
--   * sp_load_sales_set: insert one row per (Size, SizeRange); key lookup on both.
--   * sp_process_stock_load, sp_process_sales_rowwise: now pass (size, range) to Fn_Validate_Size
--     (they passed (range, size) before). sp_process_purchase_load already passed (size, range).
-- Rollback: 075_size_loaders_new_layout_rollback.sql (only useful together with restoring the old DimSize rule).
BEGIN;
CREATE OR REPLACE FUNCTION shinde_shoes."Fn_Validate_Size"(sizename character varying, sizerange character varying, v_sku character varying)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare
	v_sku_exits int;
	v_Sizekey int;
begin

-- Check If Sku existing In Stagging Table
-- 	select count(*) into v_sku_exits
-- 	from "Stagging_Tables"."source_table"
-- 	where "SKU" = V_SKU;

-- -- if sku is existing , retrun 1
-- 	if v_sku_exits > 0 then
-- 		return 1;
-- 	end if;

-- 	Validate SizeName
	if SizeName is null
	or trim(SizeName) = ''
	or SizeName = '0'
	then
		return 0;
-- Validate SizeRange
	elsif SizeRange is Null
	or trim(SizeRange) = ''
	or SizeRange = '0'
	then 
		return 0;
	end if;
		
-- Insert into DimSize
	insert into "shinde_shoes"."DimSize"("SizeName","SizeRange")
	values (trim(SizeName),trim(SizeRange))
	ON CONFLICT ("SizeName", "SizeRange") DO UPDATE SET "SizeName" = EXCLUDED."SizeName";
	--Raise Notice 'Size Inserted successfully';
	
-- Fetch The SizeKey
	select "SizeKey" INTO v_Sizekey
	from "shinde_shoes"."DimSize"
	where "SizeName" = trim(SizeName) and "SizeRange" = trim(SizeRange);
	
return coalesce(v_Sizekey,0);
end;
$function$
;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_load_sales_set()
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id bigint;   -- shinde_shoes.proc_run_log
    v_max_rowno  integer;
    v_bad        text;
    v_grp        record;
    v_new_billno integer;
BEGIN
    v_run_id := shinde_shoes.fn_proc_run_start('sp_load_sales_set', NULL, NULL);
    SELECT COALESCE(MAX(row_no), 0) INTO v_max_rowno FROM shinde_shoes."FactSalesDetail";

    -- ── 1. Parse every staging row once ────────────────────────────────────
    DROP TABLE IF EXISTS pg_temp._sales_rows;
    CREATE TEMP TABLE _sales_rows ON COMMIT DROP AS
    SELECT s.*,
           shinde_shoes."ParseDate_dd_mm_yyyy"(s."BillDate")    AS map_date,       -- used for bill numbering
           shinde_shoes.parse_date_dd_mm_yyyy(s."BillDate")     AS bill_date,      -- used for DateFrKey
           shinde_shoes.parse_date_dd_mm_yyyy(s."LastPurDate")  AS last_pur_date
    FROM   shinde_shoes."stg-1" s;

    -- Bad rows stop the load (row numbers are the data rows of the uploaded file).
    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM   (SELECT row_no FROM _sales_rows WHERE map_date IS NULL OR bill_date IS NULL ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales file has an invalid BillDate in row(s): %', v_bad;
    END IF;

    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM   (SELECT row_no FROM _sales_rows WHERE "BillNo" IS NULL ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales file has an empty BillNo in row(s): %', v_bad;
    END IF;

    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM   (SELECT row_no FROM _sales_rows WHERE "SKU" IS NULL OR trim("SKU") = '' ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales file has an empty SKU in row(s): %', v_bad;
    END IF;

    -- SKU must be 12 digits (catches Excel's "1.01E+11")
    CALL shinde_shoes.sp_check_sku_format('sales', NULL);

    SELECT string_agg(row_no::text, ', ' ORDER BY row_no) INTO v_bad
    FROM   (SELECT row_no FROM _sales_rows
            WHERE  NULLIF("Counter", '') IS NOT NULL AND "Counter" !~ '^\s*-?\d+(\.\d+)?\s*$'
            ORDER BY row_no LIMIT 20) b;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Sales file has a non-numeric Counter in row(s): %', v_bad;
    END IF;

    -- ── 2. Bill numbers (same rules as sp_batch_insert_dummy_to_stagging_to_dim) ──
    ALTER TABLE _sales_rows
        ADD COLUMN map_date_key integer,
        ADD COLUMN map_loc_key  integer,
        ADD COLUMN new_billno   integer;

    UPDATE _sales_rows r
    SET    map_date_key = COALESCE((SELECT dd."DateKey" FROM shinde_shoes."DimDate" dd
                                    WHERE dd."Fulldate" = r.map_date LIMIT 1), 0),
           map_loc_key  = COALESCE((SELECT dl."LocationKey" FROM shinde_shoes."DimLocation" dl
                                    WHERE dl."locationName" = r."LocationName" LIMIT 1), 0);

    -- A bill already loaded for the same original bill no + date + store keeps its number.
    UPDATE _sales_rows r
    SET    new_billno = (SELECT MIN(m."BillNo") FROM shinde_shoes."FactSalesMaster" m
                         WHERE  m."Og_BillNo"     = r."BillNo"
                           AND  m."DateFrKey"     = r.map_date_key
                           AND  m."LocationFrKey" = r.map_loc_key);

    -- New bills: one number per (original bill no, store), in file order, never reusing a
    -- number already in FactSalesMaster or already given out in this load.
    DROP TABLE IF EXISTS pg_temp._used_billnos;
    CREATE TEMP TABLE _used_billnos (billno integer PRIMARY KEY) ON COMMIT DROP;
    INSERT INTO _used_billnos SELECT DISTINCT new_billno FROM _sales_rows WHERE new_billno IS NOT NULL;

    DROP TABLE IF EXISTS pg_temp._bill_groups;
    CREATE TEMP TABLE _bill_groups (og_billno integer, map_loc_key integer, new_billno integer) ON COMMIT DROP;

    -- Groups are numbered in the order their first row appears in the file (the old
    -- row-by-row order), which decides who gets the "+1" when numbers clash.
    FOR v_grp IN
        SELECT "BillNo", map_loc_key,
               (array_agg("LocationName" ORDER BY row_no))[1] AS "LocationName",
               MIN(row_no) AS first_row
        FROM   _sales_rows
        WHERE  new_billno IS NULL
        GROUP  BY "BillNo", map_loc_key
        ORDER  BY first_row
    LOOP
        v_new_billno := v_grp."BillNo" + CASE
            WHEN v_grp."LocationName" = 'LT ROAD BRANCH'        THEN 990000
            WHEN v_grp."LocationName" = 'GORAI BRANCH'          THEN 790000
            WHEN v_grp."LocationName" = 'SHINDE SHOES (WOMENS)' THEN 590000
            WHEN v_grp."LocationName" = 'MAHARASTRA NAGAR'      THEN 390000
            ELSE 5000
        END;
        -- Smallest free number >= the candidate (same result as the old "+1 until free" loop).
        -- If the candidate is taken, jump straight past the run of taken numbers that starts
        -- at it, instead of testing one number at a time.
        IF EXISTS (SELECT 1 FROM shinde_shoes."FactSalesMaster" WHERE "BillNo" = v_new_billno)
           OR EXISTS (SELECT 1 FROM _used_billnos WHERE billno = v_new_billno)
        THEN
            SELECT t.n + 1 INTO v_new_billno
            FROM  (SELECT u.n, lead(u.n) OVER (ORDER BY u.n) AS next_n
                   FROM  (SELECT "BillNo" AS n FROM shinde_shoes."FactSalesMaster" WHERE "BillNo" >= v_new_billno
                          UNION ALL
                          SELECT billno FROM _used_billnos WHERE billno >= v_new_billno) u
                  ) t
            WHERE  t.next_n IS NULL OR t.next_n > t.n + 1
            ORDER  BY t.n
            LIMIT  1;
        END IF;
        INSERT INTO _used_billnos VALUES (v_new_billno);
        INSERT INTO _bill_groups  VALUES (v_grp."BillNo", v_grp.map_loc_key, v_new_billno);
    END LOOP;

    UPDATE _sales_rows r
    SET    new_billno = g.new_billno
    FROM   _bill_groups g
    WHERE  r.new_billno IS NULL
      AND  r."BillNo"    = g.og_billno
      AND  r.map_loc_key = g.map_loc_key;

    -- The old path groups by bill no + store only (not date); keep that, but process
    -- rows in the old order: new bill no, then file row.
    ALTER TABLE _sales_rows ADD COLUMN proc_order bigint;
    UPDATE _sales_rows r SET proc_order = o.n
    FROM  (SELECT row_no, row_number() OVER (ORDER BY new_billno, row_no) AS n FROM _sales_rows) o
    WHERE  o.row_no = r.row_no;

    -- Staging copy, as before (stg-2 is read by the reconciliation scripts).
    TRUNCATE shinde_shoes."stg-2";
    INSERT INTO shinde_shoes."stg-2" (
        "Og_BillNO", "BillNo", "BillDate", "Brand", "CategoryDesc", "ProductDesc", "ColorCode",
        "Size", "SKU", "TotalQty", "MRP", "SaleRate", "NetAmount", "MobileNo", "SalesMan1Name",
        "Supplier", "Time", "LocationName", "CreatedUser", "CategoryCode", "SubCategoryCode",
        "SubCategoryDesc", "ProductCode", "ColorDesc", "SizeRange", "BillDiscount",
        "TotalDiscountAmount", "TaxableAmount", "HSNCode", "HSNDesc", "TaxDesc", "TaxRate",
        "TaxAmount", "BillAmount", "Customer", "GSTIN", "BillComment", "Counter", "ModifiedUser",
        "DisplayStockDays", "LastPurDate", "row_no")
    SELECT "BillNo", new_billno, "BillDate", "Brand", "CategoryDesc", "ProductDesc", "ColorCode",
           "Size", "SKU", "TotalQty", "MRP", "SaleRate", "NetAmount", "MobileNo", "SalesMan1Name",
           "Supplier", "Time", "LocationName", "CreatedUser", "CategoryCode", "SubCategoryCode",
           "SubCategoryDesc", "ProductCode", "ColorDesc", "SizeRange", "BillDiscount",
           "TotalDiscountAmount", "TaxableAmount", "HSNCode", "HSNDesc", "TaxDesc", "TaxRate",
           "TaxAmount", "BillAmount", "Customer", "GSTIN", "BillComment", "Counter", "ModifiedUser",
           "DisplayStockDays", "LastPurDate", row_no + v_max_rowno
    FROM   _sales_rows
    ORDER  BY row_no;

    -- ── 3. Product dimensions (first value seen wins, like ON CONFLICT DO NOTHING) ──
    INSERT INTO shinde_shoes."DimBrand" ("BrandName")
    SELECT DISTINCT trim("Brand") FROM _sales_rows
    WHERE  "Brand" IS NOT NULL AND trim("Brand") <> '' AND "Brand" <> '0'
    ON CONFLICT ("BrandName") DO NOTHING;

    INSERT INTO shinde_shoes."DimCategory" ("CategoryName", "CategoryCode")
    SELECT DISTINCT ON (trim("CategoryDesc")) trim("CategoryDesc"), COALESCE(NULLIF(trim("CategoryCode"), ''), '0')
    FROM   _sales_rows
    WHERE  "CategoryDesc" IS NOT NULL AND trim("CategoryDesc") <> '' AND "CategoryDesc" <> '0'
      AND  "CategoryCode" IS NOT NULL AND trim("CategoryCode") <> '' AND "CategoryCode" <> '0'
    ORDER  BY trim("CategoryDesc"), proc_order
    ON CONFLICT ("CategoryName") DO NOTHING;

    ALTER TABLE _sales_rows
        ADD COLUMN brand_key integer, ADD COLUMN category_key integer, ADD COLUMN subcategory_key integer,
        ADD COLUMN productcode_key integer, ADD COLUMN colour_key integer, ADD COLUMN size_key integer,
        ADD COLUMN supplier_key integer, ADD COLUMN sku_key integer, ADD COLUMN customer_key integer,
        ADD COLUMN location_key integer, ADD COLUMN salesperson_key integer, ADD COLUMN date_key integer,
        ADD COLUMN time_key integer;

    UPDATE _sales_rows r SET
        brand_key = CASE WHEN r."Brand" IS NULL OR trim(r."Brand") = '' OR r."Brand" = '0' THEN 0
                         ELSE COALESCE((SELECT b."BrandKey" FROM shinde_shoes."DimBrand" b
                                        WHERE b."BrandName" = trim(r."Brand")), 0) END,
        category_key = CASE WHEN r."CategoryDesc" IS NULL OR trim(r."CategoryDesc") = '' OR r."CategoryDesc" = '0'
                              OR r."CategoryCode" IS NULL OR trim(r."CategoryCode") = '' OR r."CategoryCode" = '0' THEN 0
                         ELSE COALESCE((SELECT c."CategoryKey" FROM shinde_shoes."DimCategory" c
                                        WHERE c."CategoryName" = trim(r."CategoryDesc")), 0) END;

    INSERT INTO shinde_shoes."DimSubCategory" ("SubCategoryName", "SubCategoryCode", "CategoryKey")
    SELECT DISTINCT ON (trim("SubCategoryDesc")) trim("SubCategoryDesc"), COALESCE(NULLIF(trim("SubCategoryCode"), ''), '0'), category_key
    FROM   _sales_rows
    WHERE  "SubCategoryDesc" IS NOT NULL AND trim("SubCategoryDesc") <> '' AND "SubCategoryDesc" <> '0'
      AND  "SubCategoryCode" IS NOT NULL AND trim("SubCategoryCode") <> '' AND "SubCategoryCode" <> '0'
    ORDER  BY trim("SubCategoryDesc"), proc_order
    ON CONFLICT ("SubCategoryName") DO NOTHING;

    UPDATE _sales_rows r SET
        subcategory_key = CASE WHEN r."SubCategoryDesc" IS NULL OR trim(r."SubCategoryDesc") = '' OR r."SubCategoryDesc" = '0'
                                 OR r."SubCategoryCode" IS NULL OR trim(r."SubCategoryCode") = '' OR r."SubCategoryCode" = '0' THEN 0
                            ELSE COALESCE((SELECT s."SubCategoryKey" FROM shinde_shoes."DimSubCategory" s
                                           WHERE s."SubCategoryName" = trim(r."SubCategoryDesc")), 0) END;

    INSERT INTO shinde_shoes."DimProductCode" ("ProductCodeName", "ProdDescription", "SubCategoryKey")
    SELECT DISTINCT ON (trim("ProductCode")) trim("ProductCode"), COALESCE(NULLIF(trim("ProductDesc"), ''), '0'), subcategory_key
    FROM   _sales_rows
    WHERE  "ProductCode" IS NOT NULL AND trim("ProductCode") <> '' AND "ProductCode" <> '0'
      AND  "ProductDesc" IS NOT NULL AND trim("ProductDesc") <> '' AND "ProductDesc" <> '0'
    ORDER  BY trim("ProductCode"), proc_order
    ON CONFLICT DO NOTHING;

    INSERT INTO shinde_shoes."DimColour" ("ColourName", "ColourCode")
    SELECT DISTINCT ON (trim("ColorDesc")) trim("ColorDesc"), trim("ColorCode")
    FROM   _sales_rows
    WHERE  "ColorDesc" IS NOT NULL AND trim("ColorDesc") <> '' AND "ColorDesc" <> '0'
      AND  "ColorCode" IS NOT NULL AND trim("ColorCode") <> '' AND "ColorCode" <> '0'
    ORDER  BY trim("ColorDesc"), proc_order
    ON CONFLICT ("ColourName") DO NOTHING;

    -- DimSize layout (migration 075): SizeName = the size, SizeRange = the range group; unique on both together.
    INSERT INTO shinde_shoes."DimSize" ("SizeName", "SizeRange")
    SELECT DISTINCT trim("Size"), trim("SizeRange")
    FROM   _sales_rows
    WHERE  "SizeRange" IS NOT NULL AND trim("SizeRange") <> '' AND "SizeRange" <> '0'
      AND  "Size" IS NOT NULL AND trim("Size") <> '' AND "Size" <> '0'
    ON CONFLICT ("SizeName", "SizeRange") DO NOTHING;

    INSERT INTO shinde_shoes."DimSupplier" ("SupplierName")
    SELECT DISTINCT trim("Supplier") FROM _sales_rows
    WHERE  "Supplier" IS NOT NULL AND trim("Supplier") <> '' AND "Supplier" <> '0'
    ON CONFLICT ("SupplierName") DO NOTHING;

    UPDATE _sales_rows r SET
        productcode_key = CASE WHEN r."ProductCode" IS NULL OR trim(r."ProductCode") = '' OR r."ProductCode" = '0'
                                 OR r."ProductDesc" IS NULL OR trim(r."ProductDesc") = '' OR r."ProductDesc" = '0' THEN 0
                            ELSE COALESCE((SELECT p."ProductCodeKey" FROM shinde_shoes."DimProductCode" p
                                           WHERE p."ProductCodeName" = trim(r."ProductCode")), 0) END,
        -- Colour / Size / Supplier: looked up by the untrimmed value, as before.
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
           "SKU", "ProductDesc", "CategoryDesc", "MRP", "SaleRate", last_pur_date
    FROM   _sales_rows
    ORDER  BY "SKU", proc_order
    ON CONFLICT ("SKU") DO NOTHING;

    -- ── 4. Customer / store / salesperson (customer: last value seen wins) ──
    INSERT INTO shinde_shoes."DimCustomer" ("MobileNo", "Customer", "GSTIN")
    SELECT DISTINCT ON ("MobileNo")
           "MobileNo",
           COALESCE(NULLIF(trim("Customer"), ''), "MobileNo"::varchar),
           COALESCE(NULLIF(trim("GSTIN"), ''), '0')
    FROM   _sales_rows
    WHERE  "MobileNo" IS NOT NULL AND "MobileNo" <> 0
    ORDER  BY "MobileNo", proc_order DESC
    ON CONFLICT ("MobileNo") DO UPDATE
    SET    "Customer" = EXCLUDED."Customer",
           "GSTIN"    = EXCLUDED."GSTIN";

    INSERT INTO shinde_shoes."DimLocation" ("locationName")
    SELECT DISTINCT trim("LocationName") FROM _sales_rows
    WHERE  trim("LocationName") IS NOT NULL AND trim("LocationName") <> '' AND trim("LocationName") <> '0'
    ON CONFLICT ("locationName") DO NOTHING;

    INSERT INTO shinde_shoes."DimSalesPerson" ("SalesPersonName")
    SELECT DISTINCT trim("SalesMan1Name") FROM _sales_rows
    WHERE  trim("SalesMan1Name") IS NOT NULL AND trim("SalesMan1Name") <> '' AND trim("SalesMan1Name") <> '0'
    ON CONFLICT ("SalesPersonName") DO NOTHING;

    UPDATE _sales_rows r SET
        sku_key         = (SELECT p."SKUKey" FROM shinde_shoes."DimProduct" p WHERE p."SKU" = r."SKU"),
        customer_key    = CASE WHEN r."MobileNo" IS NULL OR r."MobileNo" = 0 THEN 0
                               ELSE COALESCE((SELECT c."CustomerKey" FROM shinde_shoes."DimCustomer" c
                                              WHERE c."MobileNo" = r."MobileNo"), 0) END,
        location_key    = CASE WHEN trim(r."LocationName") IS NULL OR trim(r."LocationName") IN ('', '0') THEN 0
                               ELSE COALESCE((SELECT l."LocationKey" FROM shinde_shoes."DimLocation" l
                                              WHERE l."locationName" = trim(r."LocationName")), 0) END,
        salesperson_key = CASE WHEN trim(r."SalesMan1Name") IS NULL OR trim(r."SalesMan1Name") IN ('', '0') THEN 0
                               ELSE COALESCE((SELECT s."SalesPersonKey" FROM shinde_shoes."DimSalesPerson" s
                                              WHERE s."SalesPersonName" = trim(r."SalesMan1Name")), 0) END,
        date_key        = COALESCE((SELECT d."DateKey" FROM shinde_shoes."DimDate" d
                                    WHERE d."Fulldate" = r.bill_date), 0),
        time_key        = CASE WHEN r."Time" IS NULL THEN 0
                               ELSE COALESCE((SELECT t."TimeKey" FROM shinde_shoes."DimTime" t
                                              WHERE t."Time" = make_time(extract(hour FROM r."Time")::int, 0, 0)), 0) END;

    -- ── 5. Bills: one row per new bill, taken from its first line ──────────
    INSERT INTO shinde_shoes."FactSalesMaster"
        ("DateFrKey", "TimeFrKey", "CustomerFrKey", "SalesPersonFrKey", "LocationFrKey",
         "BillNo", "BILLNetAmount", "BillTime", "BillComment", "BillCounter",
         "BillCreatedBy", "BillModifiedBy", "BILLNetAmountAsIs", "NewBillNo", "Og_BillNo")
    SELECT DISTINCT ON (new_billno)
           date_key, time_key, COALESCE(customer_key, 0), COALESCE(salesperson_key, 0), COALESCE(location_key, 0),
           new_billno,
           0,                                   -- set to the sum of the lines in step 7
           COALESCE("Time", '00:00:00'::time),
           COALESCE("BillComment", '0'),
           COALESCE(ROUND(NULLIF("Counter", '')::numeric)::int, 0),
           COALESCE("CreatedUser", '0'),
           COALESCE("ModifiedUser", '0'),
           COALESCE("BillAmount", 0),
           new_billno,
           COALESCE("BillNo", 0)
    FROM   _sales_rows
    ORDER  BY new_billno, proc_order
    ON CONFLICT ("BillNo") DO NOTHING;

    -- ── 6. Bill lines ──────────────────────────────────────────────────────
    -- Line numbers restart at 1 per bill, in file order. A bill that was already loaded
    -- would clash with its existing lines: stop with a clear message instead of skipping.
    SELECT string_agg(DISTINCT r."BillNo"::text, ', ') INTO v_bad
    FROM   _sales_rows r
    JOIN   shinde_shoes."FactSalesMaster" m ON m."BillNo" = r.new_billno
    WHERE  EXISTS (SELECT 1 FROM shinde_shoes."FactSalesDetail" d WHERE d."BillNoKey" = m."BillNoKey");
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'These bills were already loaded for the same date and store: %', v_bad;
    END IF;

    INSERT INTO shinde_shoes."FactSalesDetail"
        ("BillNoKey", "BillLineNo", "SKUKey", "SaleQty", "SKUMRP", "SKUSELLPRICE",
         "BillDiscount", "TotalDiscountAmount", "TaxableAmount", "TaxRate", "TaxAmount",
         "NetAmount", "DisplayStockDays", "LastPurDate", "BSaleStatus", "row_no", "Og_BillNo")
    SELECT m."BillNoKey",
           row_number() OVER (PARTITION BY r.new_billno ORDER BY r.row_no)::int,
           r.sku_key,
           COALESCE(r."TotalQty", 0),
           COALESCE(r."MRP", 0),
           COALESCE(r."SaleRate", 0),
           COALESCE(r."BillDiscount", 0),
           COALESCE(r."TotalDiscountAmount", 0),
           COALESCE(r."TaxableAmount", 0),
           COALESCE(r."TaxRate", 0),
           COALESCE(r."TaxAmount", 0),
           COALESCE(r."NetAmount", COALESCE(r."SaleRate", 0) * COALESCE(r."TotalQty", 0)),
           COALESCE(r."DisplayStockDays", 0),
           r.last_pur_date,
           TRUE,
           r.row_no + v_max_rowno,
           COALESCE(r."BillNo", 0)
    FROM   _sales_rows r
    JOIN   shinde_shoes."FactSalesMaster" m ON m."BillNo" = r.new_billno;

    -- ── 7. Bill amount = sum of its lines (fixes the old running-total bug) ──
    UPDATE shinde_shoes."FactSalesMaster" m
    SET    "BILLNetAmount" = d.total
    FROM  (SELECT "BillNoKey", SUM("NetAmount") AS total
           FROM   shinde_shoes."FactSalesDetail"
           WHERE  "BillNoKey" IN (SELECT m2."BillNoKey" FROM shinde_shoes."FactSalesMaster" m2
                                  WHERE m2."BillNo" IN (SELECT DISTINCT new_billno FROM _sales_rows))
           GROUP  BY "BillNoKey") d
    WHERE  m."BillNoKey" = d."BillNoKey"
      AND  m."BILLNetAmount" IS DISTINCT FROM d.total;
    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('rows', (SELECT count(*) FROM _sales_rows)));
END;
$procedure$
;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_process_stock_load(IN p_load_id integer, IN p_stock_as_of date)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_run_id           bigint;   -- shinde_shoes.proc_run_log
    v_total_rows       integer := 0;
    v_last_as_of       date;
    v_new_skus_created integer := 0;
    v_unresolvable     integer := 0;
    v_counted          integer := 0;
    v_flipped          integer := 0;
    v_conflicts        text;
    v_date_key         integer;
    v_size_rows        integer := 0;
    v_size_mismatch    text;
BEGIN
    v_run_id := shinde_shoes.fn_proc_run_start('shinde_shoes.sp_process_stock_load', p_load_id,
                                               jsonb_build_object('stock_as_of', p_stock_as_of));

    IF p_stock_as_of IS NULL THEN
        RAISE EXCEPTION 'Stock load %: the stock date (stock_as_of) is required.', p_load_id;
    END IF;

    SELECT COUNT(*) INTO v_total_rows
    FROM   shinde_shoes.stg_stock_2
    WHERE  load_id = p_load_id;

    IF v_total_rows = 0 THEN
        RAISE EXCEPTION 'No validated stock records found for load_id % in stg_stock_2', p_load_id;
    END IF;

    -- 1. The stock date must be later than the latest stock already loaded
    SELECT MAX(stock_as_of) INTO v_last_as_of FROM shinde_shoes.stock_fact_master;

    IF v_last_as_of IS NOT NULL AND p_stock_as_of <= v_last_as_of THEN
        RAISE EXCEPTION 'File rejected: stock date % must be later than the latest stock date already loaded (%).',
            to_char(p_stock_as_of, 'DD-MM-YYYY'), to_char(v_last_as_of, 'DD-MM-YYYY');
    END IF;

    -- 2. Resolve each row's store and product attributes
    DROP TABLE IF EXISTS _stock_attrs;
    CREATE TEMP TABLE _stock_attrs ON COMMIT DROP AS
    SELECT
        i.row_no,
        i.created_by,
        TRIM(i."SKU")              AS "SKU",
        loc."LocationKey",
        brand_lookup."BrandKey",
        productcode_lookup."ProductCodeKey",
        color_lookup."ColorKey",
        size_lookup."SizeKey",
        supplier_lookup."SupplierKey",
        COALESCE(i."Qty", 0)       AS "Qty",
        i."ProductDesc",
        i."CategoryDesc",
        COALESCE(i."MRP", 0)       AS "MRP",
        COALESCE(i."SellPrice", 0) AS "SaleRate"
    FROM shinde_shoes.stg_stock_2 i
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Location"(TRIM(i."BranchName"), i."SKU", NULL::integer), 0) AS "LocationKey"
    ) loc
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Brand"(TRIM(i."Brand"), i."SKU"), 0) AS "BrandKey"
    ) brand_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Category"(TRIM(i."CategoryDesc"), TRIM(i."Category"), i."SKU"), 0) AS "CategoryKey"
    ) category_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_SubCategory"(
            category_lookup."CategoryKey", TRIM(i."Subcategory"), TRIM(i."SubcategoryDesc"), i."SKU"), 0) AS "SubCategoryKey"
    ) subcategory_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_ProductCode"(
            subcategory_lookup."SubCategoryKey", TRIM(i."Product"), TRIM(i."ProductDesc"), i."SKU"), 0) AS "ProductCodeKey"
    ) productcode_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Color"(TRIM(i."ColorDesc"), TRIM(i."ColorCode"), i."SKU"), 0) AS "ColorKey"
    ) color_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Size"(TRIM(i."Size"), TRIM(i."SizeDesc"), i."SKU"), 0) AS "SizeKey"
    ) size_lookup
    CROSS JOIN LATERAL (
        SELECT NULLIF(shinde_shoes."Fn_Validate_Supplier"(TRIM(i."Supplier"), i."SKU"), 0) AS "SupplierKey"
    ) supplier_lookup
    WHERE i.load_id = p_load_id;

    -- 3. One product = one brand + one supplier (the upload already checks the file; this is the safety net)
    SELECT string_agg(x.product_code, ', ' ORDER BY x.product_code) INTO v_conflicts
    FROM (
        SELECT pc."ProductCodeName" AS product_code
        FROM   _stock_attrs a
        JOIN   shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = a."ProductCodeKey"
        GROUP  BY pc."ProductCodeName"
        HAVING COUNT(DISTINCT a."BrandKey") > 1 OR COUNT(DISTINCT a."SupplierKey") > 1
        ORDER  BY pc."ProductCodeName"
        LIMIT  50
    ) x;

    IF v_conflicts IS NOT NULL THEN
        RAISE EXCEPTION 'File rejected: each Product must have only one Brand and one Supplier. Products with several: %', v_conflicts;
    END IF;

    -- New SKUs go into DimProduct when all their attributes were found.
    INSERT INTO shinde_shoes."DimProduct"
    (
        "BrandKey", "ProductCodeKey", "ColorKey", "SizeKey", "SupplierKey",
        "SKU", "ProductDesc", "CategoryDesc", "MRP", "SaleRate"
    )
    SELECT DISTINCT ON (a."SKU")
        a."BrandKey", a."ProductCodeKey", a."ColorKey", a."SizeKey", a."SupplierKey",
        a."SKU", a."ProductDesc", a."CategoryDesc", a."MRP", a."SaleRate"
    FROM _stock_attrs a
    WHERE NOT EXISTS (SELECT 1 FROM shinde_shoes."DimProduct" dp WHERE dp."SKU" = a."SKU")
      AND a."BrandKey" IS NOT NULL
      AND a."ProductCodeKey" IS NOT NULL
      AND a."ColorKey" IS NOT NULL
      AND a."SizeKey" IS NOT NULL
      AND a."SupplierKey" IS NOT NULL
    ORDER BY a."SKU", a.row_no DESC
    ON CONFLICT ("SKU") DO NOTHING;

    GET DIAGNOSTICS v_new_skus_created = ROW_COUNT;

    SELECT COUNT(*) INTO v_unresolvable
    FROM _stock_attrs a
    WHERE a."LocationKey" IS NULL
       OR a."ProductCodeKey" IS NULL;

    -- 4. Counted qty per product code + store (all SKUs of a product code are added up)
    DROP TABLE IF EXISTS _stock_count;
    CREATE TEMP TABLE _stock_count ON COMMIT DROP AS
    SELECT
        a."ProductCodeKey",
        a."LocationKey",
        SUM(a."Qty")        AS counted_qty,
        MAX(a."BrandKey")   AS "BrandKey",
        MAX(a."SupplierKey") AS "SupplierKey"
    FROM _stock_attrs a
    WHERE a."LocationKey" IS NOT NULL
      AND a."ProductCodeKey" IS NOT NULL
    GROUP BY a."ProductCodeKey", a."LocationKey";

    SELECT COUNT(*) INTO v_counted FROM _stock_count;

    IF v_counted = 0 THEN
        RAISE EXCEPTION 'Stock file for load_id % has no rows with a known store and product code.', p_load_id;
    END IF;

    -- 5. This file is the new latest stock: every earlier row becomes not-latest, the file's rows are latest
    UPDATE shinde_shoes.stock_fact_master
    SET    latest_flag     = false,
           last_updated_by = 'load_' || p_load_id
    WHERE  latest_flag;

    GET DIAGNOSTICS v_flipped = ROW_COUNT;

    INSERT INTO shinde_shoes.stock_fact_master
    (
        "ProductCodeKey", "LocationKey", "BrandKey", "SupplierKey",
        "DateKey",
        current_qty, stock_as_of, latest_flag, created_by, last_updated_by
    )
    SELECT
        c."ProductCodeKey", c."LocationKey", c."BrandKey", c."SupplierKey",
        shinde_shoes."Fn_Load_DimDate"(p_stock_as_of),
        c.counted_qty, p_stock_as_of, true,
        'load_' || p_load_id, 'load_' || p_load_id
    FROM _stock_count c
    JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = c."ProductCodeKey";

    -- 6. The same stock split by colour and size (stock_fact_by_size): one row per product code + colour +
    --    size + store. Same latest rule as step 5; it must add up to stock_fact_master.
    SELECT "DateKey" INTO v_date_key
    FROM   shinde_shoes.stock_fact_master
    WHERE  stock_as_of = p_stock_as_of AND created_by = 'load_' || p_load_id
    LIMIT  1;

    UPDATE shinde_shoes.stock_fact_by_size
    SET    latest_flag = false
    WHERE  latest_flag;

    INSERT INTO shinde_shoes.stock_fact_by_size
        ("ProductCodeKey", "ColourKey", "Size", "LocationKey", "DateKey",
         current_qty, stock_as_of, latest_flag, load_id, created_by)
    SELECT a."ProductCodeKey",
           COALESCE(a."ColorKey", 0),
           COALESCE(NULLIF(TRIM(i."Size"), ''), 'UNKNOWN'),
           a."LocationKey",
           v_date_key, SUM(a."Qty"), p_stock_as_of, true, p_load_id, 'load_' || p_load_id
    FROM   _stock_attrs a
    JOIN   shinde_shoes.stg_stock_2 i ON i.load_id = p_load_id AND i.row_no = a.row_no
    WHERE  a."LocationKey" IS NOT NULL
      AND  a."ProductCodeKey" IS NOT NULL
    GROUP  BY a."ProductCodeKey", COALESCE(a."ColorKey", 0), COALESCE(NULLIF(TRIM(i."Size"), ''), 'UNKNOWN'), a."LocationKey";

    GET DIAGNOSTICS v_size_rows = ROW_COUNT;

    SELECT string_agg(x.k, ', ' ORDER BY x.k) INTO v_size_mismatch
    FROM (
        SELECT pc."ProductCodeName" || ' @ ' || l."locationName" AS k
        FROM  (SELECT "ProductCodeKey", "LocationKey", current_qty AS q
               FROM   shinde_shoes.stock_fact_master
               WHERE  created_by = 'load_' || p_load_id AND stock_as_of = p_stock_as_of) m
        FULL JOIN
              (SELECT "ProductCodeKey", "LocationKey", SUM(current_qty) AS q
               FROM   shinde_shoes.stock_fact_by_size
               WHERE  load_id = p_load_id AND stock_as_of = p_stock_as_of
               GROUP  BY 1, 2) s
              USING ("ProductCodeKey", "LocationKey")
        JOIN   shinde_shoes."DimProductCode" pc USING ("ProductCodeKey")
        JOIN   shinde_shoes."DimLocation"    l  USING ("LocationKey")
        WHERE  COALESCE(m.q, 0) <> COALESCE(s.q, 0)
        ORDER  BY 1
        LIMIT  50
    ) x;

    IF v_size_mismatch IS NOT NULL THEN
        RAISE EXCEPTION 'Stock load %: the colour/size split does not add up to the stock for: %', p_load_id, v_size_mismatch;
    END IF;

    RAISE NOTICE
        'Stock file posted. Load ID: %, stock as of: %, file rows: %, product code + store rows: %, colour/size rows: %, earlier rows set to not-latest: %, new SKUs created: %, rows skipped (unknown store or product code): %',
        p_load_id, p_stock_as_of, v_total_rows, v_counted, v_size_rows, v_flipped, v_new_skus_created, v_unresolvable;
    PERFORM shinde_shoes.fn_proc_run_end(v_run_id, jsonb_build_object('stock_as_of', p_stock_as_of, 'file_rows', v_total_rows, 'rows_loaded', v_counted, 'size_rows', v_size_rows, 'earlier_rows_not_latest', v_flipped, 'new_skus', v_new_skus_created, 'skipped', v_unresolvable));
END;
$procedure$
;

CREATE OR REPLACE PROCEDURE shinde_shoes.sp_process_sales_rowwise()
 LANGUAGE plpgsql
AS $procedure$
/*
═══════════════════════════════════════════════════════════════════════════
  SALES DATA ROWWISE PROCESSING PROCEDURE
  
  PURPOSE: 
    - Validate all dimension attributes from source staging table
    - Populate DimProduct with product attributes
    - Populate FactSalesMaster with bill-level information
    - Populate FactSalesDetail with product-level line items
  
  AMOUNT COLUMN MAPPING:
    ┌──────────────────────────────────────────────────────────────────┐
    │ BILLNetAmount ← Calculated from FactSalesDetail (SUM of items) │
    │ BILLNetAmountAsIs ← Original bill amount from source table      │
    └──────────────────────────────────────────────────────────────────┘
    
  VALIDATION WORKFLOW:
    1. Row is processed for each unique BillNo in source table
    2. Fn_Insert_FactSalesDetail() calculates SUM of all products in bill
    3. BILLNetAmount is populated with this calculated sum
    4. Local reconciliation check compares BILLNetAmount vs BILLNetAmountAsIs
    5. Use Data_Validation_Script() for complete cross-table validation
    
  ✅ The validation script will verify:
     - Source BillAmount = SalesDetail SUM = FactSalesMaster BILLNetAmount
     - FactSalesMaster BILLNetAmount = BILLNetAmountAsIs (for matching bills)
═══════════════════════════════════════════════════════════════════════════
*/
DECLARE
    r RECORD;

    -- ProductCodeKey Variable
    v_ProductCodeName varchar(255);
	v_ProdDescription varchar(255);
    v_ProductCodeKey INT;
	-- Category Variable 
	v_CategoryDesc varchar(255);
	v_CategoryCode varchar(255);
	v_categorykey INT;
	-- SubCategory Variable
	v_SubCategoryCode varchar(255);
	v_SubCategoryDesc varchar(255);
	v_subcategorykey INT;
	-- Brand Variable
	v_BrandName varchar(255);
	v_BrandKey int;
	-- Colour Vairable 
	v_ColorName varchar(255);
	v_ColorCode varchar(255);
	v_ColorKey int;
	-- Size Variable
	v_SizeRange varchar(255);
	v_SizeName varchar(255);
	v_SizeKey int;
	-- Supplier Variable
	v_SupplierName varchar(255);
	v_SupplierKey int;
	-- Customer Variable
	v_MobileNo BIGINT;  -- ✅ CHANGED: VARCHAR(10) → BIGINT (matches source table)
	v_Customer varchar(255);
	v_gstin varchar(100);
	v_CustomerKey int;
	-- Location Variable
	v_LocationKey int;
	v_LocationName varchar(255);
	-- SalesPerson Variable
	v_SalesPersonName varchar(255);
	v_SalesPersonKey int;
	-- Date Variable
	v_Date Varchar(50);
	v_DateKey Int;
	v_lastpurdate Varchar(50);
	v_Date_dd_mm_yy DATE;
	v_LastPurDate_dd_mm_yy DATE;
	-- Time Variable
	v_Time TIME;
	v_TimeKey int;
	-- Use In All Function
	V_SKU Varchar(50) := '101280079986';
	v_STG_SKU Varchar(50);
	v_New_BillNo BIGINT;
	-- Master Table Variable
	v_BillNo INT;  -- ✅ CHANGED: BIGINT → INT (matches source table)
	v_BillTime TIME;
	v_BillComment varchar(255);
	v_BillCounter VARCHAR(50);  -- ✅ CHANGED: INT → VARCHAR(50) (matches source table)
	v_BILLNetAmountAsIs NUMERIC(14,2);  -- ✅ CHANGED: NUMERIC(12,2) → NUMERIC(14,2) (matches source table)
	v_BillCreatedBy varchar(255);
	v_BillModifiedBy varchar(255);
	v_Og_BillNo INT;
	-- SalesDetail table Variable
	v_rows_inserted INT;
	v_func_message VARCHAR; 
	v_bill_net_amount NUMERIC(12,2);    -- ✅ ADD THIS LINE
	v_BillNoKey_D INT; -- This is For Passing into FactDetail Table
	v_BillLineNo_D INT;
	v_SkuKey INT;
	v_prev_BillNoKey INT := -1;
	-- Reconciliation Variable
	v_amount_variance NUMERIC(12,2);
	v_reconciliation_status VARCHAR(50);
	print_notice boolean;
	
BEGIN

	print_notice := FALSE;   -- Set FALSE in production to reduce noise
	-- Raise Notice 'Procedure started';
    FOR r IN 
		SELECT * FROM "shinde_shoes"."stg-2"
		ORDER BY "BillNo", "row_no"
    LOOP
        BEGIN
		   -- Raise Notice 'Processing Location, Bill# % %', r."LocationName", r."BillNo";
		
            -- VALIDATE DIMENSIONS
			v_CategoryDesc := r."CategoryDesc";
			v_CategoryCode := r."CategoryCode";
			v_SubCategoryCode := r."SubCategoryCode";
			v_SubCategoryDesc := r."SubCategoryDesc";
			v_ProductCodeName := r."ProductCode";
			v_ProdDescription := r."ProductDesc";
			v_BrandName := r."Brand";
			v_ColorName := r."ColorDesc";
			v_ColorCode := r."ColorCode";
			v_STG_SKU := r."SKU";
			v_SizeRange := r."SizeRange";
			v_SizeName := r."Size";
			v_SupplierName := r."Supplier";
			v_MobileNo := r."MobileNo";  -- ✅ Now BIGINT (no casting needed)
			v_Customer := r."Customer";
			v_gstin := r."GSTIN";
			v_LocationName := r."LocationName";
			v_SalesPersonName := r."SalesMan1Name";
			v_Date := r."BillDate";  
			v_Time := r."Time";  -- ✅ Already TIME (no casting needed)
			v_BillNo := r."BillNo";  -- ✅ Already INTEGER (no casting needed)
			v_BillTime := r."Time";  -- ✅ Already TIME (no casting needed)
			v_BillComment := r."BillComment";
			v_BillCounter := r."Counter";  -- ✅ Keep as VARCHAR(50) from source
			v_BILLNetAmountAsIs := COALESCE(r."BillAmount", 0);  -- ✅ Already NUMERIC(14,2) (no casting needed)
			v_BillCreatedBy := r."CreatedUser";
			v_BillModifiedBy := r."ModifiedUser";
			v_LastPurDate := r."LastPurDate";
			v_Og_BillNo := r."Og_BillNO";

			-- Raise Notice '🔍 Debug - BillNo: %, Og_BillNo: %, NewBillNo: %', 
    	-- v_BillNo, v_Og_BillNo, v_New_BillNo;
		
				v_Date_dd_mm_yy	:= "shinde_shoes"."parse_date_dd_mm_yyyy"(v_Date);
				v_LastPurDate_dd_mm_yy := "shinde_shoes"."parse_date_dd_mm_yyyy"(v_LastPurDate);
			-- -- Raise Notice 'Assignments completed successfully';
			
			v_BrandKey := "shinde_shoes"."Fn_Validate_Brand"(v_BrandName, V_SKU);
			
            v_categorykey := "shinde_shoes"."Fn_Validate_Category"(v_CategoryDesc, v_CategoryCode, V_SKU);
			
			v_subcategorykey := "shinde_shoes"."Fn_Validate_SubCategory"(v_categorykey, v_SubCategoryCode, v_SubCategoryDesc, V_SKU);
			
			v_ProductCodeKey := "shinde_shoes"."Fn_Validate_ProductCode"(v_subcategorykey, v_ProductCodeName, v_ProdDescription, V_SKU);
			
			v_ColorKey := "shinde_shoes"."Fn_Validate_Color"(v_ColorName, v_ColorCode, V_SKU);
			
			v_SizeKey := "shinde_shoes"."Fn_Validate_Size"(v_SizeName, v_SizeRange, V_SKU);
			
			v_SupplierKey := "shinde_shoes"."Fn_Validate_Supplier"(v_SupplierName, V_SKU);

------------------------------------------------------------------------
-- 						Populate The DimProduct
------------------------------------------------------------------------

			INSERT INTO "shinde_shoes"."DimProduct"
					(
					  "BrandKey",
					  "ProductCodeKey",
					  "ColorKey",
					  "SizeKey",
					  "SupplierKey",
					  "SKU",
					  "ProductDesc",
					  "CategoryDesc",
					  "MRP",
					  "SaleRate",
					  "PurchaseDate"
					)
					VALUES 
					(
					  v_BrandKey,
					  v_ProductCodeKey,
					  v_ColorKey,
					  v_SizeKey,
					  v_SupplierKey,
					  v_STG_SKU,
					  r."ProductDesc",
					  r."CategoryDesc",
					  r."MRP",
					  r."SaleRate",
					  v_LastPurDate_dd_mm_yy
					)
					ON CONFLICT ("SKU") DO NOTHING;

			select "SKUKey" into v_SkuKey
			from "shinde_shoes"."DimProduct"
			where "SKU" = v_STG_SKU;
			
			if print_notice then
				Raise Notice 'DimProduct insert completed %', v_STG_SKU;
			end if;

			
			v_CustomerKey := "shinde_shoes"."Fn_Validate_Customer"(v_MobileNo, v_Customer, v_gstin,V_SKU);  

			v_LocationKey := "shinde_shoes"."Fn_Validate_Location"(v_LocationName, V_SKU, v_BillNo);
			
			v_SalesPersonKey := "shinde_shoes"."Fn_Validate_SalesPerson"(v_SalesPersonName, V_SKU);
			
			v_DateKey := "shinde_shoes"."Fn_Load_DimDate"(v_Date_dd_mm_yy);
			
			v_TimeKey := "shinde_shoes"."Fn_Load_DimTime"(v_Time);

			-- v_New_BillNo = (v_LocationKey::TEXT || v_BillNo::TEXT)::BIGINT;
			
			v_New_BillNo = v_BillNo;
			if print_notice then
				 Raise Notice 'New BillNo Recived from stg-1  :- %',v_New_BillNo;
				 Raise Notice 'All validations completed - DateKey: %, TimeKey: %, CustomerKey: %', v_DateKey, v_TimeKey, v_CustomerKey;
			end if;	 

------------------------------------------------------------------------
-- 						Populate The FactSalesMaster
------------------------------------------------------------------------
			if print_notice then
				Raise Notice 'Insert Start Into FactSalesMaster';
			end if;
			
			INSERT INTO "shinde_shoes"."FactSalesMaster"
			(
			    "DateFrKey",
			    "TimeFrKey",
			    "CustomerFrKey",
			    "SalesPersonFrKey",
			    "LocationFrKey",
			    "BillNo",
			    "BILLNetAmount",
			    "BillTime",
			    "BillComment",
			    "BillCounter",
			    "BillCreatedBy",
			    "BillModifiedBy",
			    "BILLNetAmountAsIs",
				"NewBillNo",
				"Og_BillNo"
			)
			VALUES 
			(
				v_DateKey,
			    v_TimeKey,
			    COALESCE(v_CustomerKey, 0),
			    COALESCE(v_SalesPersonKey, 0),
			    COALESCE(v_LocationKey, 0),
			    COALESCE(v_BillNo, 0),
			    COALESCE(v_bill_net_amount, 0),    -- ✅ Calculated from FactSalesDetail (sum of all products)
			    COALESCE(v_BillTime, '00:00:00'::TIME),
			    COALESCE(v_BillComment, '0'),
				COALESCE(ROUND(NULLIF(v_BillCounter, '')::NUMERIC)::INT, 0), -- Handle The Float (3.0) Type Value
				-- COALESCE(NULLIF(v_BillCounter, '')::INT, 0),
			    COALESCE(v_BillCreatedBy, '0'),
			    COALESCE(v_BillModifiedBy, '0'),
			    COALESCE(v_BILLNetAmountAsIs, 0),    -- ✅ Original amount from source staging table
				COALESCE(v_New_BillNo, 0),
				COALESCE(v_Og_BillNo, 0)
			)
			ON CONFLICT ("BillNo") DO NOTHING  -- ✅ FIX: Handle duplicate BillNo
			RETURNING "BillNoKey" INTO v_BillNoKey_D;  

			IF v_BillNoKey_D IS NULL THEN
			    SELECT "BillNoKey" INTO v_BillNoKey_D
			    FROM "shinde_shoes"."FactSalesMaster"
			    WHERE "BillNo" = v_BillNo
			    LIMIT 1;

				if print_notice then
			    	Raise NOTICE 'Reusing BillNoKey=% for BillNo=% (multi-line bill)', v_BillNoKey_D, v_BillNo;
				end if;
				
			END IF;
			
			-- Hard safety check
			IF v_BillNoKey_D IS NULL THEN
			    -- Raise WARNING '⚠ Cannot determine BillNoKey for BillNo=% Og_BillNo=% — skipping.',
			        -- v_BillNo, v_Og_BillNo;
			    CONTINUE;
			END IF;
			-- GET DIAGNOSTICS v_rows_inserted = ROW_COUNT;
			-- 	IF v_rows_inserted = 0 THEN
			-- 	    -- Raise WARNING '⚠ ON CONFLICT fired for BillNo=% Og_BillNo=% — skipping detail insert.',
			-- 	        v_BillNo, v_Og_BillNo;
			-- 	    CONTINUE;
			-- 	END IF;
				
			-- SET
			--     "DateFrKey" = EXCLUDED."DateFrKey",
			--     "TimeFrKey" = EXCLUDED."TimeFrKey",
			--     "CustomerFrKey" = EXCLUDED."CustomerFrKey",
			--     "SalesPersonFrKey" = EXCLUDED."SalesPersonFrKey",
			--     "LocationFrKey" = EXCLUDED."LocationFrKey",
			--     "BILLNetAmount" = EXCLUDED."BILLNetAmount",
			--     "BillTime" = EXCLUDED."BillTime",
			--     "BillComment" = EXCLUDED."BillComment",
			--     "BillCounter" = EXCLUDED."BillCounter",
			--     "BillCreatedBy" = EXCLUDED."BillCreatedBy",
			--     "BillModifiedBy" = EXCLUDED."BillModifiedBy",
			--     "BILLNetAmountAsIs" = EXCLUDED."BILLNetAmountAsIs";
			if print_notice then
				Raise Notice 'Insert End Into FactSalesMaster - Row processed successfully LocationKey, Bill#,NewBill# % % %', v_LocationKey, v_BillNo, v_New_BillNo;
			end if;	

--- Take The BillNoKey From The Master Table 

-- select "BillNoKey" Into v_BillNoKey_D
-- from "shinde_shoes"."FactSalesMaster"
-- Where "NewBillNo" = v_New_BillNo;

-- Raise Notice 'New BillNo Generate : v_BillNoKey_D v_New_BillNo % %',v_BillNoKey_D, v_New_BillNo;

-- Take The BillLineNo 
-- select count(*) into v_BillLineNo_D
-- from "shinde_shoes"."FactSalesDetail"
-- where "BillNoKey" = v_BillNoKey_D;

-- v_BillLineNo_D = v_BillLineNo_D+1;

IF v_BillNoKey_D <> v_prev_BillNoKey THEN
    v_BillLineNo_D  := 1;
    v_prev_BillNoKey := v_BillNoKey_D;
ELSE
    v_BillLineNo_D := v_BillLineNo_D + 1;
END IF;

------------------------------------------------------------------------
--                            FactSalesDetail
------------------------------------------------------------------------
	if print_notice then
		Raise Notice 'Start FactSalesDetail';
	end if;

-- Capture the function return values BEFORE inserting into FactSalesMaster
		SELECT rows_inserted, message, bill_net_amount
		INTO v_rows_inserted, v_func_message, v_bill_net_amount
		FROM "shinde_shoes"."Fn_Insert_FactSalesDetail"(
			v_BillNoKey_D,
			v_BillLineNo_D,
			v_SkuKey,
			r."TotalQty",
			r."MRP",
			r."SaleRate",
			r."BillDiscount",
			r."TotalDiscountAmount",
			r."TaxableAmount",
			r."TaxRate",
			r."TaxAmount",
			r."NetAmount",
			r."DisplayStockDays",
			v_LastPurDate_dd_mm_yy,
			r."row_no",
			r."BillNo",
			COALESCE(v_Og_BillNo, 0)	
			);
		
		-- Log the results
		if print_notice then
			Raise Notice 'FactSalesDetail Status: %', v_func_message;
			Raise Notice 'Rows inserted: %', v_rows_inserted;
			Raise Notice 'Bill Net Amount from SalesDetail: %', v_bill_net_amount;
			Raise Notice 'Bill Amount from Source (AsIs): %', v_BILLNetAmountAsIs;
		end if;
		
		-- ✅ LOCAL RECONCILIATION CHECK: Compare both amounts for this bill
		v_amount_variance := ABS(v_bill_net_amount - v_BILLNetAmountAsIs);
		
		IF v_amount_variance = 0 THEN
		    v_reconciliation_status := 'MATCHED';
		    -- Raise NOTICE '✓ Bill Reconciliation PASSED | BillNo: % | SalesDetail: % | Source: % | Status: VERIFIED', 
		        -- v_BillNo, v_bill_net_amount, v_BILLNetAmountAsIs;
		ELSE
		    v_reconciliation_status := 'MISMATCH';
		    -- Raise WARNING '⚠ Bill Reconciliation MISMATCH | BillNo: % | SalesDetail: % | Source: % | Variance: %', 
		        -- v_BillNo, v_bill_net_amount, v_BILLNetAmountAsIs, v_amount_variance;
		END IF;

        EXCEPTION WHEN OTHERS THEN
            DECLARE v_context text;
            BEGIN
                GET STACKED DIAGNOSTICS v_context = PG_EXCEPTION_CONTEXT;
             	 Raise Notice 'Error occurred: %', SQLERRM;
                 Raise NOTICE 'CONTEXT → %', v_context;
            END;
        END;
    END LOOP;

	if print_notice then
    	Raise Notice 'Procedure completed successfully';
	end if;
    
END;
$procedure$
;

COMMIT;
