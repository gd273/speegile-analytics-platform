-- 066 rollback: put the 27 SKUs back on the product code they had before 066 (26-431), from the backup table.
BEGIN;
UPDATE shinde_shoes."DimProduct" dp
SET    "ProductCodeKey" = b."ProductCodeKey"
FROM   shinde_shoes.dimproduct_backup_066 b
WHERE  b."SKUKey" = dp."SKUKey";
-- keep shinde_shoes.dimproduct_backup_066 until you are sure; drop it by hand when done.
COMMIT;
