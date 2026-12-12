-- 098_sales_return_sale_link_per_line_rollback.sql
-- Puts the sale link back on the return bill (the master gets the link of its first line), removes it from the
-- lines, then re-run 097_sales_return_load.sql to restore the old sp_load_sales_return_set.
-- Only valid while every return bill points to ONE sale; bills with several sales keep the first line's sale.
BEGIN;

ALTER TABLE shinde_shoes."FactSalesReturnMaster"
    ADD COLUMN IF NOT EXISTS "SaleBillNoKey" integer,
    ADD COLUMN IF NOT EXISTS "Og_SaleBillNo" integer,
    ADD COLUMN IF NOT EXISTS "SaleBillDate"  date;

UPDATE shinde_shoes."FactSalesReturnMaster" m
SET    "SaleBillNoKey" = f."SaleBillNoKey", "Og_SaleBillNo" = f."Og_SaleBillNo", "SaleBillDate" = f."SaleBillDate"
FROM  (SELECT DISTINCT ON ("ReturnBillKey") "ReturnBillKey", "SaleBillNoKey", "Og_SaleBillNo", "SaleBillDate"
       FROM   shinde_shoes."FactSalesReturnDetail"
       ORDER  BY "ReturnBillKey", "BillLineNo") f
WHERE  f."ReturnBillKey" = m."ReturnBillKey";

ALTER TABLE shinde_shoes."FactSalesReturnMaster"
    ALTER COLUMN "SaleBillNoKey" SET NOT NULL,
    ALTER COLUMN "Og_SaleBillNo" SET NOT NULL,
    ALTER COLUMN "SaleBillDate"  SET NOT NULL;
ALTER TABLE shinde_shoes."FactSalesReturnMaster" DROP CONSTRAINT IF EXISTS "fk_fsrm_sale_bill";
ALTER TABLE shinde_shoes."FactSalesReturnMaster"
    ADD CONSTRAINT "fk_fsrm_sale_bill" FOREIGN KEY ("SaleBillNoKey") REFERENCES shinde_shoes."FactSalesMaster"("BillNoKey");
CREATE INDEX IF NOT EXISTS ix_fsrm_sale_bill ON shinde_shoes."FactSalesReturnMaster" ("SaleBillNoKey");

ALTER TABLE shinde_shoes."FactSalesReturnDetail"
    DROP COLUMN IF EXISTS "SaleBillNoKey",
    DROP COLUMN IF EXISTS "Og_SaleBillNo",
    DROP COLUMN IF EXISTS "SaleBillDate";

COMMIT;
-- Now run 097_sales_return_load.sql again (it recreates the old procedure).
