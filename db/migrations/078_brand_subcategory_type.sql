-- 078: adds a free-text type column to the brand and sub-category dimensions.
--   DimBrand."BrandType"              varchar (NULL until filled)
--   DimSubCategory."SubCategoryType"  varchar (NULL until filled)
-- No view reads these columns yet, so no materialized view needs a refresh.
-- Rollback: 078_brand_subcategory_type_rollback.sql
BEGIN;

ALTER TABLE shinde_shoes."DimBrand"       ADD COLUMN IF NOT EXISTS "BrandType"       varchar;
ALTER TABLE shinde_shoes."DimSubCategory" ADD COLUMN IF NOT EXISTS "SubCategoryType" varchar;

COMMIT;
