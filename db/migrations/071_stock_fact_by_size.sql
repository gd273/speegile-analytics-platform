-- 071_stock_fact_by_size.sql
-- Keeps the stock split by COLOUR and SIZE as a permanent table, next to stock_fact_master.
--
-- Why: stock_fact_master / v_stock_current hold stock per product code + store only (no colour, no size).
-- The exact size and colour of each stock item were only in the staging table stg_stock_2, which is a
-- working table. The new stock-by-size dashboard dataset (072) must not depend on a staging table.
--
-- What this does:
--   1. Creates shinde_shoes.stock_fact_by_size: one row per product code + colour + size + store + stock date,
--      with the same latest_flag / history behaviour as stock_fact_master. stock_fact_master stays the master.
--   2. Copies the two stock files already loaded (stg_stock_2 of loads 379 and 417) into it once, and stops
--      unless the size rows add up to stock_fact_master for every product + store of every stock date.
--   3. Re-issues sp_process_stock_load: a stock upload now also writes stock_fact_by_size in the same
--      transaction (step 6) and fails, with everything rolled back, if the size rows do not add up to
--      stock_fact_master for any product + store.
--   4. sp_reset_fact_and_transaction_tables also empties the new table (it already empties stock_fact_master).
--
-- Nothing existing changes shape: stock_fact_master, v_stock_current and the views that read them are untouched.
-- A blank colour is stored under the existing colour key 0 (UNKNOWN_Colour), a blank size as 'UNKNOWN'.
-- Previous procedure definitions: db/backups/before_071/.
-- Rollback: 071_stock_fact_by_size_rollback.sql (roll 072 back first).
-- Run on localhost:5433 only.

BEGIN;

DO $$
BEGIN
    IF to_regclass('shinde_shoes.stock_fact_by_size') IS NOT NULL THEN
        RAISE EXCEPTION '071: shinde_shoes.stock_fact_by_size already exists -- stopping.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM shinde_shoes.stock_fact_master WHERE latest_flag) THEN
        RAISE EXCEPTION '071: stock_fact_master has no latest stock -- stopping.';
    END IF;
END $$;

-- 1. The table ---------------------------------------------------------------------------------------------
CREATE TABLE shinde_shoes.stock_fact_by_size
(
    "ProductCodeKey" integer       NOT NULL REFERENCES shinde_shoes."DimProductCode" ("ProductCodeKey"),
    "ColourKey"      integer       NOT NULL REFERENCES shinde_shoes."DimColour"      ("ColourKey"),
    "Size"           varchar(50)   NOT NULL,                       -- as in the stock file, trimmed
    "LocationKey"    integer       NOT NULL REFERENCES shinde_shoes."DimLocation"    ("LocationKey"),
    "DateKey"        integer       NOT NULL REFERENCES shinde_shoes."DimDate"        ("DateKey"),
    current_qty      numeric(18,3) NOT NULL,
    stock_as_of      date          NOT NULL,
    latest_flag      boolean       NOT NULL DEFAULT true,
    load_id          integer       NOT NULL,
    created_at       timestamp     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by       text,
    CONSTRAINT stock_fact_by_size_pkey
        PRIMARY KEY ("ProductCodeKey", "ColourKey", "Size", "LocationKey", stock_as_of)
);

-- Only one latest row per product code + colour + size + store
CREATE UNIQUE INDEX ux_stock_fact_by_size_latest
    ON shinde_shoes.stock_fact_by_size ("ProductCodeKey", "ColourKey", "Size", "LocationKey")
    WHERE latest_flag;
CREATE INDEX ix_stock_fact_by_size_location    ON shinde_shoes.stock_fact_by_size ("LocationKey");
CREATE INDEX ix_stock_fact_by_size_stock_as_of ON shinde_shoes.stock_fact_by_size (stock_as_of);
CREATE INDEX ix_stock_fact_by_size_load        ON shinde_shoes.stock_fact_by_size (load_id);

COMMENT ON TABLE shinde_shoes.stock_fact_by_size IS
    'Stock by product code + colour + size + store per stock date. Filled by sp_process_stock_load; adds up to stock_fact_master per product code + store.';

-- 2. One-time copy of the stock files already loaded --------------------------------------------------------
-- Every load that is in stock_fact_master (created_by = load_<id>) and still in stg_stock_2.
-- Keys are found by name: ProductCodeName and ColourName and locationName are unique in their tables.
INSERT INTO shinde_shoes.stock_fact_by_size
    ("ProductCodeKey", "ColourKey", "Size", "LocationKey", "DateKey",
     current_qty, stock_as_of, latest_flag, load_id, created_by)
WITH loads AS (
    SELECT SUBSTRING(created_by FROM 6)::integer AS load_id,
           MAX(stock_as_of)  AS stock_as_of,
           MAX("DateKey")    AS date_key,
           BOOL_AND(latest_flag) AS is_latest
    FROM   shinde_shoes.stock_fact_master
    WHERE  created_by ~ '^load_[0-9]+$'
    GROUP  BY 1
),
resolved AS (
    SELECT pc."ProductCodeKey",
           COALESCE(col."ColourKey", 0)                           AS "ColourKey",
           COALESCE(NULLIF(TRIM(i."Size"), ''), 'UNKNOWN')        AS "Size",
           loc."LocationKey",
           l.date_key, l.stock_as_of, l.is_latest, i.load_id,
           COALESCE(i."Qty", 0)                                   AS qty
    FROM   shinde_shoes.stg_stock_2 i
    JOIN   loads l                           ON l.load_id = i.load_id
    JOIN   shinde_shoes."DimProductCode" pc  ON UPPER(TRIM(pc."ProductCodeName")) = UPPER(TRIM(i."Product"))
    JOIN   shinde_shoes."DimLocation"    loc ON UPPER(TRIM(loc."locationName"))   = UPPER(TRIM(i."BranchName"))
    LEFT JOIN shinde_shoes."DimColour"   col ON UPPER(TRIM(col."ColourName"))     = UPPER(TRIM(i."ColorDesc"))
                                            AND NULLIF(TRIM(i."ColorDesc"), '') IS NOT NULL
                                            AND NULLIF(TRIM(i."ColorCode"), '') IS NOT NULL
)
SELECT "ProductCodeKey", "ColourKey", "Size", "LocationKey", date_key,
       SUM(qty), stock_as_of, is_latest, load_id, 'load_' || load_id
FROM   resolved
GROUP  BY "ProductCodeKey", "ColourKey", "Size", "LocationKey", date_key, stock_as_of, is_latest, load_id;

-- Stop unless it adds up to stock_fact_master, per product code + store, for every stock date copied
DO $$
DECLARE
    v_bad     integer;
    v_latest  date;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM shinde_shoes.stock_fact_by_size) THEN
        RAISE EXCEPTION '071: nothing was copied into stock_fact_by_size -- stopping.';
    END IF;

    SELECT MAX(stock_as_of) INTO v_latest FROM shinde_shoes.stock_fact_master;
    IF NOT EXISTS (SELECT 1 FROM shinde_shoes.stock_fact_by_size WHERE latest_flag AND stock_as_of = v_latest) THEN
        RAISE EXCEPTION '071: the latest stock (%) is not in stg_stock_2, so it cannot be copied -- stopping.', v_latest;
    END IF;

    SELECT COUNT(*) INTO v_bad
    FROM (
        SELECT 1
        FROM  (SELECT "ProductCodeKey", "LocationKey", stock_as_of, current_qty AS q
               FROM   shinde_shoes.stock_fact_master
               WHERE  created_by IN (SELECT DISTINCT created_by FROM shinde_shoes.stock_fact_by_size)) m
        FULL JOIN
              (SELECT "ProductCodeKey", "LocationKey", stock_as_of, SUM(current_qty) AS q
               FROM   shinde_shoes.stock_fact_by_size
               GROUP  BY 1, 2, 3) s
              USING ("ProductCodeKey", "LocationKey", stock_as_of)
        WHERE COALESCE(m.q, 0) <> COALESCE(s.q, 0)
    ) x;

    IF v_bad > 0 THEN
        RAISE EXCEPTION '071: % product code + store combination(s) do not add up to stock_fact_master -- stopping.', v_bad;
    END IF;
END $$;

-- 3. sp_process_stock_load: the same procedure as before plus step 6 (stock by colour and size) ----------------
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
        SELECT NULLIF(shinde_shoes."Fn_Validate_Size"(TRIM(i."SizeDesc"), TRIM(i."Size"), i."SKU"), 0) AS "SizeKey"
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
        "CategoryKey", "SubCategoryKey", "DateKey",
        current_qty, stock_as_of, latest_flag, created_by, last_updated_by
    )
    SELECT
        c."ProductCodeKey", c."LocationKey", c."BrandKey", c."SupplierKey",
        sc."CategoryKey", pc."SubCategoryKey",
        shinde_shoes."Fn_Load_DimDate"(p_stock_as_of),
        c.counted_qty, p_stock_as_of, true,
        'load_' || p_load_id, 'load_' || p_load_id
    FROM _stock_count c
    JOIN shinde_shoes."DimProductCode" pc      ON pc."ProductCodeKey" = c."ProductCodeKey"
    LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey";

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
$procedure$;

-- 4. The reset procedure also empties the new table ----------------------------------------------------------
CREATE OR REPLACE PROCEDURE shinde_shoes.sp_reset_fact_and_transaction_tables(IN p_confirm text)
 LANGUAGE plpgsql
AS $procedure$
BEGIN
    IF p_confirm IS DISTINCT FROM 'RESET' THEN
        RAISE EXCEPTION
            'Refusing to run: this TRUNCATEs stock_fact_master, stock_fact_by_size and purchase_bill_register -- every stock position and purchase bill record will be lost. To proceed, call with the exact confirmation text: CALL shinde_shoes.sp_reset_fact_and_transaction_tables(''RESET'');';
    END IF;
    TRUNCATE TABLE
        shinde_shoes.stock_fact_master,
        shinde_shoes.stock_fact_by_size,
        shinde_shoes.purchase_bill_register
    RESTART IDENTITY;
    RAISE NOTICE 'stock_fact_master, stock_fact_by_size and purchase_bill_register are now empty. Dim tables and staging tables were left untouched.';
END;
$procedure$;

COMMIT;
