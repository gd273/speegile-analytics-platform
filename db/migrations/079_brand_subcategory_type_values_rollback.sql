-- Rollback of 079: clears the values (the columns from 078 stay).
BEGIN;
UPDATE shinde_shoes."DimBrand"       SET "BrandType"       = NULL;
UPDATE shinde_shoes."DimSubCategory" SET "SubCategoryType" = NULL;
COMMIT;
