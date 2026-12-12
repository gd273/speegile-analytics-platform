-- 047 rollback: put the original supplier names back from shinde_shoes_backup_047."DimSupplier".
-- Run on localhost:5433 only, then refresh_all_mvs() and clear the app cache.
UPDATE shinde_shoes."DimSupplier" d
SET    "SupplierName" = b."SupplierName"
FROM   shinde_shoes_backup_047."DimSupplier" b
WHERE  b."SupplierKey" = d."SupplierKey";
-- Afterwards, when sure: DROP SCHEMA shinde_shoes_backup_047 CASCADE;
