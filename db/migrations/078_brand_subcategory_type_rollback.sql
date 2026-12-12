-- Rollback of 078: drops the two type columns (their values are lost).
BEGIN;

ALTER TABLE shinde_shoes."DimBrand"       DROP COLUMN IF EXISTS "BrandType";
ALTER TABLE shinde_shoes."DimSubCategory" DROP COLUMN IF EXISTS "SubCategoryType";

COMMIT;
