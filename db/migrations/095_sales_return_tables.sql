-- 095_sales_return_tables.sql
-- Sales return storage for Shinde Shoes (new upload type, file prefix 'shindeshoes_salesreturn').
-- Tables only; the match check and load procedures come in the next migrations (096, 097).
--
--   Final tables (keys come from the EXISTING dimensions, no new dimension tables):
--     shinde_shoes."FactSalesReturnMaster"  one row per return bill
--     shinde_shoes."FactSalesReturnDetail"  one row per product line
--   Staging / backup (all 72 columns of the file are kept as received):
--     shinde_shoes."stg-return-1"            raw file rows (truncated at every upload)
--     shinde_shoes."stg-return-2"            matched rows, with the sale bill key
--     shinde_shoes.backup_stg_2_sales_return copy of "stg-return-2" per load_id
--   public.tenants: one new row so the upload endpoint recognises the file name prefix.
--
-- Where each of the 72 file columns goes:
--   20 -> existing dimensions (BillDate, Time, Customer, GSTIN, MobileNo, SalesMan1Name, LocationName,
--         SKU, ProductCode, ProductDesc, CategoryCode, CategoryDesc, SubCategoryCode, SubCategoryDesc,
--         ColorCode, ColorDesc, Brand, Size, SizeRange, Supplier); the return rows hold only the keys
--   16 -> FactSalesReturnMaster      36 -> FactSalesReturnDetail
--
-- The link to the original sale is FactSalesReturnMaster."SaleBillNoKey" -> FactSalesMaster."BillNoKey".
-- It is found with SaleBillNo1 + SaleBillDate1 + store (the sales Og_BillNo alone is NOT unique:
-- bill numbers repeat across dates within a store).
--
-- Safe to run more than once. Run on the local database (port 5433) first.
-- Rollback: 095_sales_return_tables_rollback.sql
BEGIN;

-- ── Staging: raw file, all 72 columns ────────────────────────────────────────
-- Types follow "stg-1" for the columns the sales file already has. Dates stay text (parsed by the load).
CREATE SEQUENCE IF NOT EXISTS shinde_shoes.sales_return_data_row_no_seq;

CREATE TABLE IF NOT EXISTS shinde_shoes."stg-return-1" (
    "BillNo"                 integer,
    "BillDate"               varchar(50),
    "SKU"                    varchar(50),
    "SourceCode"             varchar(100),
    "AlternateCode"          varchar(100),
    "ProductCode"            varchar(50),
    "ProductDesc"            varchar(150),
    "Composite"              numeric(10,2),
    "CategoryCode"           varchar(50),
    "CategoryDesc"           varchar(100),
    "SubCategoryCode"        varchar(50),
    "SubCategoryDesc"        varchar(150),
    "OptionalCategory"       varchar(100),
    "ProductGroup"           varchar(100),
    "ColorCode"              varchar(50),
    "ColorDesc"              varchar(100),
    "Brand"                  varchar(100),
    "Size"                   varchar(50),
    "Qty"                    integer,
    "PackQty"                integer,
    "TotalQty"               integer,
    "MRP"                    numeric(10,2),
    "SaleRate"               numeric(10,2),
    "ProductDiscountPer"     numeric(9,4),
    "ProductDiscountAmount"  numeric(12,2),
    "Rate"                   numeric(12,2),
    "Amount"                 numeric(12,2),
    "BillDiscount"           numeric(10,2),
    "RateAfterDiscount"      numeric(12,2),
    "TotalDiscountAmount"    numeric(10,2),
    "TaxableAmount"          numeric(12,2),
    "HSNCode"                varchar(20),
    "HSNDesc"                varchar(150),
    "TaxDesc"                varchar(100),
    "TaxRate"                numeric(6,2),
    "TaxAmount"              numeric(12,2),
    "NetAmount"              numeric(14,2),
    "CPCode"                 varchar(50),
    "Customer"               varchar(150),
    "GSTIN"                  varchar(20),
    "MobileNo"               bigint,
    "RetailGroup"            varchar(100),
    "SalesMan1Name"          varchar(100),
    "Salesman2Name"          varchar(100),
    "SalesMan1Points"        numeric(10,2),
    "SalesMan2Points"        numeric(10,2),
    "SubCategoryCommission1" numeric(10,2),
    "SubCategoryCommission2" numeric(10,2),
    "Supplier"               varchar(150),
    "StockType"              varchar(50),
    "BillComment"            varchar(255),
    "ProductComment"         varchar(255),
    "Time"                   time without time zone,
    "Counter"                varchar(50),
    "CreatedUser"            varchar(100),
    "ModifiedUser"           varchar(100),
    "LocationName"           varchar(150),
    "VoucherType"            varchar(50),
    "SaleBillNo"             varchar(50),
    "SaleBillDate"           varchar(50),
    "ChargeProductType"      varchar(50),
    "SizeRange"              varchar(50),
    "CessAmount"             numeric(12,2),
    "DisplayStockDays"       integer,
    "CollectionName"         varchar(100),
    "FitName"                varchar(100),
    "WashName"               varchar(100),
    "IsSkipScheme"           varchar(20),
    "LastPurDate"            varchar(50),
    "BillAmount"             numeric(14,2),
    "SaleBillNo1"            integer,
    "SaleBillDate1"          varchar(50),
    row_no                   integer NOT NULL DEFAULT nextval('shinde_shoes.sales_return_data_row_no_seq')
);

-- Tie the sequence to the column, so TRUNCATE ... RESTART IDENTITY (done by every upload) restarts the row
-- numbers at 1. Error messages quote these row numbers.
ALTER SEQUENCE shinde_shoes.sales_return_data_row_no_seq OWNED BY shinde_shoes."stg-return-1".row_no;

-- Matched rows (same columns), plus the key of the sale bill each row was matched to.
CREATE TABLE IF NOT EXISTS shinde_shoes."stg-return-2"
    (LIKE shinde_shoes."stg-return-1" EXCLUDING DEFAULTS EXCLUDING INDEXES);
ALTER TABLE shinde_shoes."stg-return-2" ADD COLUMN IF NOT EXISTS "SaleBillNoKey" integer;

-- Copy of "stg-return-2" for every load (same idea as backup_stg_2_sales, migration 089).
CREATE TABLE IF NOT EXISTS shinde_shoes.backup_stg_2_sales_return
    (LIKE shinde_shoes."stg-return-2" EXCLUDING DEFAULTS EXCLUDING INDEXES);
ALTER TABLE shinde_shoes.backup_stg_2_sales_return
    ADD COLUMN IF NOT EXISTS backup_id         bigint GENERATED ALWAYS AS IDENTITY,
    ADD COLUMN IF NOT EXISTS backup_created_at timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ADD COLUMN IF NOT EXISTS load_id           integer;

CREATE UNIQUE INDEX IF NOT EXISTS backup_sales_return_pkey
    ON shinde_shoes.backup_stg_2_sales_return (backup_id);
CREATE UNIQUE INDEX IF NOT EXISTS ux_backup_stg_2_sales_return_load_row
    ON shinde_shoes.backup_stg_2_sales_return (load_id, row_no);
CREATE INDEX IF NOT EXISTS ix_backup_stg_2_sales_return_load_id
    ON shinde_shoes.backup_stg_2_sales_return (load_id);

-- ── FactSalesReturnMaster: one row per return bill ───────────────────────────
CREATE TABLE IF NOT EXISTS shinde_shoes."FactSalesReturnMaster" (
    "ReturnBillKey"     integer GENERATED ALWAYS AS IDENTITY,
    -- keys from the existing dimensions (0 = the UNKNOWN_ row, see migration 094)
    "DateFrKey"         integer NOT NULL,
    "TimeFrKey"         integer NOT NULL,
    "CustomerFrKey"     integer NOT NULL,
    "SalesPersonFrKey"  integer NOT NULL,
    "LocationFrKey"     integer NOT NULL,
    -- the return bill (file BillNo) and the sale it came from (file SaleBillNo1 / SaleBillDate1)
    "Og_ReturnBillNo"   integer NOT NULL,
    "SaleBillNoKey"     integer NOT NULL,
    "Og_SaleBillNo"     integer NOT NULL,
    "SaleBillDate"      date    NOT NULL,
    -- file SaleBillNo / SaleBillDate as received (blank in the sample files, kept anyway)
    "SaleBillNo_Orig"   varchar(50),
    "SaleBillDate_Orig" date,
    "BillAmount"        numeric(14,2) NOT NULL DEFAULT 0,   -- file BillAmount as given
    "ReturnNetAmount"   numeric(14,2) NOT NULL DEFAULT 0,   -- sum of the lines, set by the load
    "BillTime"          time without time zone,
    "BillComment"       varchar(255),
    "BillCounter"       varchar(50),
    "BillCreatedBy"     varchar(100),
    "BillModifiedBy"    varchar(100),
    "VoucherType"       varchar(50),
    "RetailGroup"       varchar(100),
    "CPCode"            varchar(50),
    "Salesman2Name"     varchar(100),
    "SalesMan1Points"   numeric(10,2) DEFAULT 0,
    "SalesMan2Points"   numeric(10,2) DEFAULT 0,
    "load_id"           integer,                            -- public.load_master id of the upload
    CONSTRAINT "FactSalesReturnMaster_pkey"     PRIMARY KEY ("ReturnBillKey"),
    -- the same return bill number can exist in another store or on another date
    CONSTRAINT "uq_fsrm_store_date_billno"      UNIQUE ("LocationFrKey", "DateFrKey", "Og_ReturnBillNo"),
    CONSTRAINT "fk_fsrm_date"        FOREIGN KEY ("DateFrKey")        REFERENCES shinde_shoes."DimDate"("DateKey"),
    CONSTRAINT "fk_fsrm_time"        FOREIGN KEY ("TimeFrKey")        REFERENCES shinde_shoes."DimTime"("TimeKey"),
    CONSTRAINT "fk_fsrm_customer"    FOREIGN KEY ("CustomerFrKey")    REFERENCES shinde_shoes."DimCustomer"("CustomerKey"),
    CONSTRAINT "fk_fsrm_salesperson" FOREIGN KEY ("SalesPersonFrKey") REFERENCES shinde_shoes."DimSalesPerson"("SalesPersonKey"),
    CONSTRAINT "fk_fsrm_location"    FOREIGN KEY ("LocationFrKey")    REFERENCES shinde_shoes."DimLocation"("LocationKey"),
    CONSTRAINT "fk_fsrm_sale_bill"   FOREIGN KEY ("SaleBillNoKey")    REFERENCES shinde_shoes."FactSalesMaster"("BillNoKey")
);

CREATE INDEX IF NOT EXISTS ix_fsrm_sale_bill     ON shinde_shoes."FactSalesReturnMaster" ("SaleBillNoKey");
CREATE INDEX IF NOT EXISTS ix_fsrm_location_date ON shinde_shoes."FactSalesReturnMaster" ("LocationFrKey", "DateFrKey");
CREATE INDEX IF NOT EXISTS ix_fsrm_load_id       ON shinde_shoes."FactSalesReturnMaster" ("load_id");

-- ── FactSalesReturnDetail: one row per product line ──────────────────────────
CREATE TABLE IF NOT EXISTS shinde_shoes."FactSalesReturnDetail" (
    "ReturnBillKey"          integer NOT NULL,
    "BillLineNo"             integer NOT NULL,              -- 1, 2, 3 ... per bill, in file order
    "SKUKey"                 integer NOT NULL,              -- DimProduct (brand, colour, size, supplier ... come from there)
    "SourceCode"             varchar(100),
    "AlternateCode"          varchar(100),
    "Composite"              numeric(10,2) DEFAULT 0,
    "OptionalCategory"       varchar(100),
    "ProductGroup"           varchar(100),
    "Qty"                    integer DEFAULT 0,
    "PackQty"                integer DEFAULT 0,
    "ReturnQty"              integer NOT NULL DEFAULT 0,    -- file TotalQty (positive, as in the file)
    "SKUMRP"                 numeric(10,2) NOT NULL DEFAULT 0,      -- file MRP
    "SKUSELLPRICE"           numeric(10,2) NOT NULL DEFAULT 0,      -- file SaleRate
    "ProductDiscountPer"     numeric(9,4)  DEFAULT 0,
    "ProductDiscountAmount"  numeric(12,2) DEFAULT 0,
    "Rate"                   numeric(12,2) DEFAULT 0,
    "Amount"                 numeric(12,2) DEFAULT 0,
    "BillDiscount"           numeric(10,2) NOT NULL DEFAULT 0,
    "RateAfterDiscount"      numeric(12,2) DEFAULT 0,
    "TotalDiscountAmount"    numeric(10,2) NOT NULL DEFAULT 0,
    "TaxableAmount"          numeric(12,2) NOT NULL DEFAULT 0,
    "HSNCode"                varchar(20),
    "HSNDesc"                varchar(150),
    "TaxDesc"                varchar(100),
    "TaxRate"                numeric(6,2)  NOT NULL DEFAULT 0,
    "TaxAmount"              numeric(12,2) NOT NULL DEFAULT 0,
    "NetAmount"              numeric(12,2) NOT NULL DEFAULT 0,
    "SubCategoryCommission1" numeric(10,2) DEFAULT 0,
    "SubCategoryCommission2" numeric(10,2) DEFAULT 0,
    "StockType"              varchar(50),
    "ProductComment"         varchar(255),
    "ChargeProductType"      varchar(50),
    "CessAmount"             numeric(12,2) DEFAULT 0,
    "DisplayStockDays"       integer NOT NULL DEFAULT 0,
    "CollectionName"         varchar(100),
    "FitName"                varchar(100),
    "WashName"               varchar(100),
    "IsSkipScheme"           varchar(20),
    "LastPurDate"            date,
    row_no                   integer,                       -- position of the line in the uploaded file
    CONSTRAINT "pk_fsrd"         PRIMARY KEY ("ReturnBillKey", "BillLineNo"),
    CONSTRAINT "fk_fsrd_bill"    FOREIGN KEY ("ReturnBillKey") REFERENCES shinde_shoes."FactSalesReturnMaster"("ReturnBillKey"),
    CONSTRAINT "fk_fsrd_product" FOREIGN KEY ("SKUKey")        REFERENCES shinde_shoes."DimProduct"("SKUKey")
);

CREATE INDEX IF NOT EXISTS ix_fsrd_skukey ON shinde_shoes."FactSalesReturnDetail" ("SKUKey");

-- ── public.tenants: tell the upload endpoint about the new file prefix ───────
-- The endpoint takes the row whose fileprefix is the longest match of the file name, so
-- 'shindeshoes_salesreturn...' picks this row and 'shindeshoes_sales...' still picks the sales row.
-- DomainId is left empty, like the stock and purchase rows.
INSERT INTO public.tenants (id, tenant_name, schema_name, is_active, table_name, fileprefix, procedure_name)
SELECT (SELECT MAX(id) + 1 FROM public.tenants),
       'shinde_shoes', 'shinde_shoes', TRUE,
       'stg-return-1', 'shindeshoes_salesreturn', 'sp_load_sales_return_set'
WHERE  NOT EXISTS (SELECT 1 FROM public.tenants
                   WHERE schema_name = 'shinde_shoes' AND fileprefix = 'shindeshoes_salesreturn');

COMMIT;
