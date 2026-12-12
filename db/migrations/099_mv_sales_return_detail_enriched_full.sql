-- 099_mv_sales_return_detail_enriched_full.sql
-- New materialized view for sales returns, the same idea as mv_sales_detail_enriched_full for sales:
-- ONE ROW PER RETURN LINE, with every key and every readable value (dates, store, product, brand,
-- supplier, size, colour, category, customer, salesperson, time) next to the amounts, so a dashboard
-- needs no joins. It carries every column of the sales return file (see the map below).
--
-- Source of each column of the raw file (stg-return-1 / stg-return-2):
--   BillNo                                  -> "Og_ReturnBillNo"
--   BillDate                                -> "Fulldate" + the DimDate columns (year, month, offsets ...)
--   SKU, ProductDesc, CategoryDesc, MRP, SaleRate -> DimProduct ("SKU", "ProductDesc", "CategoryDesc", "MRP", "SaleRate")
--   Brand, Supplier, Size, SizeRange, ColorCode, ColorDesc -> DimBrand, DimSupplier, DimSize, DimColour
--   ProductCode, CategoryCode, SubCategoryCode, SubCategoryDesc -> DimProductCode, DimCategory, DimSubCategory
--   Customer, MobileNo, GSTIN               -> DimCustomer
--   SalesMan1Name                           -> DimSalesPerson ("SalesPersonName")
--   LocationName                            -> DimLocation ("locationName")
--   Time                                    -> DimTime ("Time") and "BillTime"
--   Qty, PackQty, TotalQty                  -> "Qty", "PackQty", "ReturnQty" (TotalQty)
--   MRP / SaleRate of the line              -> "SKUMRP" / "SKUSELLPRICE"
--   SourceCode ... LastPurDate (line fields) -> the same names from FactSalesReturnDetail
--   CPCode, RetailGroup, VoucherType, Salesman2Name, SalesMan1Points, SalesMan2Points, BillComment, BillAmount
--                                           -> FactSalesReturnMaster
--   Counter, CreatedUser, ModifiedUser      -> "BillCounter", "BillCreatedBy", "BillModifiedBy"
--   SaleBillNo1, SaleBillDate1 (matched sale) -> "Og_SaleBillNo", "SaleBillDate"   (on the line)
--   SaleBillNo, SaleBillDate (as typed in file) -> "SaleBillNo_Orig", "SaleBillDate_Orig"
--   row_no                                  -> "row_no"
-- Extra: the matched sale bill's own date and store ("sale_bill_fulldate", "sale_location_name") and "load_id".
--
-- Unique index ("ReturnBillKey", "BillLineNo") lets refresh_all_mvs refresh it CONCURRENTLY.
-- This script only creates the view. Wiring it into refresh_all_mvs and the upload is a separate script.
-- Safe to run more than once. Run on the local database (port 5433) first.
-- Rollback: 099_mv_sales_return_detail_enriched_full_rollback.sql
BEGIN;

DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_sales_return_detail_enriched_full;

CREATE MATERIALIZED VIEW shinde_shoes.mv_sales_return_detail_enriched_full AS
SELECT
    -- return bill + line
    rd."ReturnBillKey",
    rd."BillLineNo",
    rm."Og_ReturnBillNo",
    rd.row_no,
    rm.load_id,
    -- amounts of the line
    rd."SKUKey",
    rd."Qty",
    rd."PackQty",
    rd."ReturnQty",
    rd."SKUMRP",
    rd."SKUSELLPRICE",
    rd."ProductDiscountPer",
    rd."ProductDiscountAmount",
    rd."Rate",
    rd."Amount",
    rd."BillDiscount",
    rd."RateAfterDiscount",
    rd."TotalDiscountAmount",
    rd."TaxableAmount",
    rd."HSNCode",
    rd."HSNDesc",
    rd."TaxDesc",
    rd."TaxRate",
    rd."TaxAmount",
    rd."NetAmount",
    rd."CessAmount",
    rd."SubCategoryCommission1",
    rd."SubCategoryCommission2",
    -- other fields of the line
    rd."SourceCode",
    rd."AlternateCode",
    rd."Composite",
    rd."OptionalCategory",
    rd."ProductGroup",
    rd."StockType",
    rd."ProductComment",
    rd."ChargeProductType",
    rd."DisplayStockDays",
    b.bucket_name  AS stock_age_bucket,
    b.bucket_code  AS stock_age_bucket_code,
    rd."CollectionName",
    rd."FitName",
    rd."WashName",
    rd."IsSkipScheme",
    rd."LastPurDate",
    -- the sale this line was returned against (matched sale bill)
    rd."SaleBillNoKey",
    rd."Og_SaleBillNo",
    rd."SaleBillDate",
    sdd."Fulldate"       AS sale_bill_fulldate,
    sdl."locationName"   AS sale_location_name,
    -- as typed in the file
    rm."SaleBillNo_Orig",
    rm."SaleBillDate_Orig",
    -- return bill header
    rm."BillAmount",
    rm."ReturnNetAmount",
    rm."BillTime",
    rm."BillComment",
    rm."BillCounter",
    rm."BillCreatedBy",
    rm."BillModifiedBy",
    rm."VoucherType",
    rm."RetailGroup",
    rm."CPCode",
    rm."Salesman2Name",
    rm."SalesMan1Points",
    rm."SalesMan2Points",
    -- date of the return
    dd."DateKey",
    dd."Fulldate",
    dd."CalendarYear",
    dd."CalendarQuarter",
    dd."CalendarQuarterName",
    dd."CalendarMonth",
    dd."CalendarMonthName",
    dd."CalendarDay",
    dd."CalendarDayName",
    dd."isWeekend",
    dd."WeekNumber",
    dd."DayOffset",
    dd."MonthOffset",
    dd."QuarterOffset",
    dd."YearOffset",
    -- time
    rm."TimeFrKey"       AS "TimeKey",
    dt."Time",
    -- store
    dl."LocationKey",
    dl."locationName",
    -- product
    dp."SKU",
    dp."ProductDesc",
    dp."CategoryDesc",
    dp."MRP",
    dp."SaleRate",
    dp."PurchaseDate",
    dp."BrandKey",
    dp."SupplierKey",
    dp."SizeKey",
    dp."ColorKey"        AS "ColourKey",
    dp."ProductCodeKey",
    dpc."SubCategoryKey",
    dsc."CategoryKey",
    db."BrandName",
    db."BrandType",
    dsup."SupplierName",
    dsz."SizeName",
    dsz."SizeRange",
    dcol."ColourName",
    dcol."ColourCode",
    dpc."ProductCodeName",
    dpc."ProdDescription",
    dsc."SubCategoryName",
    dsc."SubCategoryCode",
    dsc."SubCategoryType",
    dc."CategoryName",
    dc."CategoryCode",
    -- customer + salesperson
    dcu."CustomerKey",
    dcu."MobileNo",
    dcu."Customer",
    dcu."GSTIN",
    rm."SalesPersonFrKey" AS "SalesPersonKey",
    dsp."SalesPersonName"
FROM shinde_shoes."FactSalesReturnDetail" rd
JOIN shinde_shoes."FactSalesReturnMaster" rm  ON rd."ReturnBillKey"   = rm."ReturnBillKey"
JOIN shinde_shoes."DimDate"               dd  ON rm."DateFrKey"       = dd."DateKey"
JOIN shinde_shoes."DimProduct"            dp  ON rd."SKUKey"          = dp."SKUKey"
LEFT JOIN shinde_shoes.dim_stock_age_bucket b ON rd."DisplayStockDays" >= b.min_days
                                             AND (rd."DisplayStockDays" <= b.max_days OR b.max_days IS NULL)
LEFT JOIN shinde_shoes."DimLocation"      dl  ON rm."LocationFrKey"   = dl."LocationKey"
LEFT JOIN shinde_shoes."DimProductCode"   dpc ON dp."ProductCodeKey"  = dpc."ProductCodeKey"
LEFT JOIN shinde_shoes."DimSubCategory"   dsc ON dpc."SubCategoryKey" = dsc."SubCategoryKey"
LEFT JOIN shinde_shoes."DimCategory"      dc  ON dsc."CategoryKey"    = dc."CategoryKey"
LEFT JOIN shinde_shoes."DimBrand"         db  ON dp."BrandKey"        = db."BrandKey"
LEFT JOIN shinde_shoes."DimSupplier"      dsup ON dp."SupplierKey"    = dsup."SupplierKey"
LEFT JOIN shinde_shoes."DimSize"          dsz ON dp."SizeKey"         = dsz."SizeKey"
LEFT JOIN shinde_shoes."DimColour"        dcol ON dp."ColorKey"       = dcol."ColourKey"
LEFT JOIN shinde_shoes."DimCustomer"      dcu ON rm."CustomerFrKey"   = dcu."CustomerKey"
LEFT JOIN shinde_shoes."DimSalesPerson"   dsp ON rm."SalesPersonFrKey" = dsp."SalesPersonKey"
LEFT JOIN shinde_shoes."DimTime"          dt  ON rm."TimeFrKey"       = dt."TimeKey"
LEFT JOIN shinde_shoes."FactSalesMaster"  sm  ON rd."SaleBillNoKey"   = sm."BillNoKey"
LEFT JOIN shinde_shoes."DimDate"          sdd ON sm."DateFrKey"       = sdd."DateKey"
LEFT JOIN shinde_shoes."DimLocation"      sdl ON sm."LocationFrKey"   = sdl."LocationKey";

CREATE UNIQUE INDEX ux_mv_sales_return_detail_enriched_full
    ON shinde_shoes.mv_sales_return_detail_enriched_full ("ReturnBillKey", "BillLineNo");
CREATE INDEX ix_mvsrdef_fulldate
    ON shinde_shoes.mv_sales_return_detail_enriched_full ("Fulldate");
CREATE INDEX ix_mvsrdef_location_fulldate
    ON shinde_shoes.mv_sales_return_detail_enriched_full ("LocationKey", "Fulldate");
CREATE INDEX ix_mvsrdef_productcode
    ON shinde_shoes.mv_sales_return_detail_enriched_full ("ProductCodeKey");
CREATE INDEX ix_mvsrdef_sale_bill
    ON shinde_shoes.mv_sales_return_detail_enriched_full ("SaleBillNoKey");

COMMIT;

-- Checks (after COMMIT)
-- SELECT count(*) FROM shinde_shoes.mv_sales_return_detail_enriched_full;   -- = rows in FactSalesReturnDetail (3,924 on 10-Dec-2026)
-- SELECT sum("NetAmount") FROM shinde_shoes.mv_sales_return_detail_enriched_full;
-- SELECT sum("NetAmount") FROM shinde_shoes."FactSalesReturnDetail";         -- must match the line above
