-- 047_mask_supplier_names.sql
-- Replace every real SupplierName in shinde_shoes."DimSupplier" with a dummy name ("Supplier 001", "Supplier 002", ...)
-- numbered by SupplierKey. SupplierKey 0 ('UNKNOWN_Supplier') is the placeholder and is left as is.
-- The original names are saved first in shinde_shoes_backup_047."DimSupplier".
-- Supplier names are copied into materialized views: run CALL shinde_shoes.refresh_all_mvs() afterwards
-- (and clear the app chart cache) so dashboards show the new names.
-- Rollback: 047_mask_supplier_names_rollback.sql
-- Run on localhost:5433 only.

BEGIN;

CREATE SCHEMA IF NOT EXISTS shinde_shoes_backup_047;
CREATE TABLE shinde_shoes_backup_047."DimSupplier" AS
    SELECT * FROM shinde_shoes."DimSupplier";

UPDATE shinde_shoes."DimSupplier" d
SET    "SupplierName" = 'Supplier ' || lpad(n.rn::text, 3, '0')
FROM  (SELECT "SupplierKey", row_number() OVER (ORDER BY "SupplierKey") AS rn
       FROM   shinde_shoes."DimSupplier"
       WHERE  "SupplierKey" <> 0) n
WHERE  d."SupplierKey" = n."SupplierKey";

COMMIT;
