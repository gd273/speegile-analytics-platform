-- 066_dimproduct_relink_rw26_040sl.sql
-- The stock file (load 379) lists these 27 SKUs under product code RW26-040SL, but DimProduct links them to
-- 26-431 (they were first loaded when that was their code; sp_process_stock_load never updates an existing SKU).
-- mv_stock_sales_summary joins DimProduct by product code, so RW26-040SL (27 pcs) was missing from it.
-- This moves exactly these 27 SKUs to RW26-040SL. The 26 SKUs of 26-431 in the file are untouched.
-- The old links are saved in shinde_shoes.dimproduct_backup_066 first.
-- Rollback: 066_dimproduct_relink_rw26_040sl_rollback.sql
-- Run on localhost:5433 only.

BEGIN;

CREATE TABLE IF NOT EXISTS shinde_shoes.dimproduct_backup_066 AS
SELECT dp."SKUKey", dp."SKU", dp."ProductCodeKey"
FROM   shinde_shoes."DimProduct" dp
WHERE  false;

DO $$
DECLARE
    v_new_key integer;
    v_rows    integer;
BEGIN
    SELECT "ProductCodeKey" INTO v_new_key
    FROM   shinde_shoes."DimProductCode"
    WHERE  "ProductCodeName" = 'RW26-040SL';

    IF v_new_key IS NULL THEN
        RAISE EXCEPTION '066: product code RW26-040SL not found in DimProductCode';
    END IF;

    CREATE TEMP TABLE _relink_skus (sku varchar) ON COMMIT DROP;
    INSERT INTO _relink_skus (sku) VALUES
    ('101280427292'),
    ('101280427293'),
    ('101280427294'),
    ('101280427295'),
    ('101280427296'),
    ('101280427297'),
    ('101280427298'),
    ('101280427299'),
    ('101280427300'),
    ('101280427301'),
    ('101280427302'),
    ('101280427303'),
    ('101280427304'),
    ('101280427305'),
    ('101280427306'),
    ('101280427307'),
    ('101280427308'),
    ('101280427309'),
    ('101280427310'),
    ('101280427311'),
    ('101280427312'),
    ('101280427313'),
    ('101280427314'),
    ('101280427315'),
    ('101280427316'),
    ('101280427317'),
    ('101280427318');

    INSERT INTO shinde_shoes.dimproduct_backup_066 ("SKUKey", "SKU", "ProductCodeKey")
    SELECT dp."SKUKey", dp."SKU", dp."ProductCodeKey"
    FROM   shinde_shoes."DimProduct" dp
    JOIN   _relink_skus r ON r.sku = dp."SKU"::text
    WHERE  NOT EXISTS (SELECT 1 FROM shinde_shoes.dimproduct_backup_066 b WHERE b."SKUKey" = dp."SKUKey");

    UPDATE shinde_shoes."DimProduct" dp
    SET    "ProductCodeKey" = v_new_key
    FROM   _relink_skus r
    WHERE  r.sku = dp."SKU"::text
      AND  dp."ProductCodeKey" <> v_new_key;

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows <> 27 THEN
        RAISE EXCEPTION '066: expected to re-link 27 SKUs, but % rows changed; nothing was changed', v_rows;
    END IF;
    RAISE NOTICE '066: % SKUs re-linked to RW26-040SL (key %)', v_rows, v_new_key;
END
$$;

COMMIT;
