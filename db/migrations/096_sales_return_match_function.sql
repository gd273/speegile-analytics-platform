-- 096_sales_return_match_function.sql
-- Step 2 of the sales return upload: the check "is the original sale bill in the sales data?".
--
--   shinde_shoes.fn_match_sales_return_bills(p_bills jsonb)
--     p_bills: a JSON array, one item per distinct original sale bill in the return file:
--                [{"sale_bill_no": 7533, "sale_bill_date": "2026-11-21", "store": "GORAI BRANCH"}, ...]
--              (sale_bill_no = file SaleBillNo1, sale_bill_date = file SaleBillDate1, store = LocationName)
--     returns: one row per item (same bill no, date and store back, so the caller can join on them), with
--              the key of the matching sale in FactSalesMaster."BillNoKey", or NULL when the sale is not found.
--
-- A sale matches when its original bill no (FactSalesMaster."Og_BillNo"), its bill date and its store are
-- all the same. The bill no alone is NOT enough: bill numbers repeat across dates within a store
-- (e.g. GORAI BRANCH 7533 exists on 29-11-2025 and on 21-11-2026).
-- "Og_BillNo" + date + store is unique in FactSalesMaster (checked on the local data: 0 duplicates), because the
-- sales load gives a bill with the same original bill no + date + store the same bill number.
--
-- Read-only. It writes nothing, so the upload can run it before anything is saved and show the unmatched
-- bills to the user. The load procedure (097) calls it again, so both use the same rule.
-- Safe to run more than once. Run on the local database (port 5433) first.
-- Rollback: 096_sales_return_match_function_rollback.sql
BEGIN;

CREATE OR REPLACE FUNCTION shinde_shoes.fn_match_sales_return_bills(p_bills jsonb)
RETURNS TABLE (
    sale_bill_no   integer,
    sale_bill_date date,
    store          text,
    sale_bill_key  integer
)
LANGUAGE sql
STABLE
AS $function$
    SELECT b.sale_bill_no,
           b.sale_bill_date,
           b.store,
           (SELECT m."BillNoKey"
            FROM   shinde_shoes."FactSalesMaster" m
            JOIN   shinde_shoes."DimDate"     d ON d."DateKey"     = m."DateFrKey"
            JOIN   shinde_shoes."DimLocation" l ON l."LocationKey" = m."LocationFrKey"
            WHERE  m."Og_BillNo"      = b.sale_bill_no
              AND  d."Fulldate"       = b.sale_bill_date
              AND  trim(l."locationName") = trim(b.store)
            ORDER  BY m."BillNoKey"
            LIMIT  1) AS sale_bill_key
    FROM   jsonb_to_recordset(p_bills)
           AS b(sale_bill_no integer, sale_bill_date date, store text);
$function$;

COMMIT;
