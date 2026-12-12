# Upload Flow (Shinde Shoes)

_Updated 29 Oct 2026 (stock date popup, one brand + supplier per product, `stock_fact_master` at product code level; migration 063). Applies to Sales, Inventory (stock) and Purchase files. Other tenants use the generic branch: staging insert plus their configured procedure._

The four file types are **independent**:

| File | What it changes | Does it change stock? |
|---|---|---|
| Sales | Dimensions, `FactSalesMaster`, `FactSalesDetail` | No |
| Sales return | New dimension rows only, `FactSalesReturnMaster`, `FactSalesReturnDetail` (see [Sales return file](#sales-return-file)) | No |
| Purchase | `purchase_fact_detail` (one row per bill line, by bill date) and `purchase_bill_register` | No |
| Stock (inventory) | `stock_fact_master`: adds the file as the new latest stock (product code + store) and marks all earlier rows not-latest | Yes, the only one that does |

```mermaid
sequenceDiagram
    participant U as User
    participant F as Frontend
    participant B as Backend API
    participant W as Background thread
    participant R as Redis
    participant DB as shared-postgres
    participant S as Superset cache

    U->>F: 1. Choose a .xlsx / .csv file<br/>(stock file: a popup asks for the stock date, stock_as_of)
    F->>B: 2. POST /api/upload-excel (+ stock_as_of for a stock file)
    B->>B: 3. Checks: logged in, xlsx/csv, max 100 MB<br/>stock file: date valid, not in the future, later than the latest stock_as_of
    B->>R: 4. Upload lock per tenant (10 min)
    B->>DB: 5. Find file type by name prefix in public.tenants<br/>shindeshoes_sale / _inventory / _purchase
    B->>DB: 6. INSERT load_master (status Queued) → load_id
    B->>W: 7. Start background thread
    B-->>F: 8. 202 Accepted + load_id

    loop Every 3 s until Pass or Fail
        F->>B: GET /api/upload-status/load_id
        B-->>F: percent + message for the current step
    end

    W->>DB: 9. Read file (pandas), keep known columns
    Note over W,DB: One transaction from here to COMMIT
    alt Sales file
        W->>DB: 10a. Check bill dates are newer than each store's last date
        W->>DB: 11a. stg-1 ← file rows
        W->>DB: 12a. CALL sp_load_sales_set() (SKU check, duplicate bill check)
        W->>DB: 12b. CALL sp_backup_sales_load(load_id) (copy stg-2 to backup_stg_2_sales, tagged with load_id)
        W->>DB: 13a. CALL refresh_dimdate_offsets(max date)
    else Inventory (stock) file
        W->>W: 10b. Reject the file if a Product has more than one Brand or Supplier
        W->>DB: 11b. stg_stock_1 ← file rows
        W->>DB: 12b. CALL sp_process_upload(load_id, 'inventory', stock_as_of)<br/>SKU check, validation, new latest stock<br/>(per product + store, and per colour + size)
    else Purchase file
        W->>DB: 10c. stg_purchase_1 ← file rows
        W->>DB: 11c. CALL sp_process_upload(load_id, 'purchase')<br/>file date check, SKU check, duplicate bills, validation,<br/>store lines by bill date, bill register
    end
    W->>DB: 12. COMMIT, status Refreshing (successful Sales or Stock upload).<br/>A Purchase upload goes straight to Pass: no view reads purchase data

    W->>DB: 13. CALL refresh_all_mvs() (Sales: all 18 views) or<br/>refresh_all_mvs('stock') (Stock: the 5 stock views),<br/>on an autocommit, keepalive connection: commit after each view
    W->>S: 14. Clear Superset and chart data cache
    W->>DB: 15. Status Pass
    W->>R: 16. Release upload lock

    alt Any error before COMMIT
        W->>DB: Roll back everything
        W->>DB: load_errors + FAILED row in proc_run_log, status Fail
        F-->>U: Error message (e.g. file name has no date, invalid SKU rows, duplicate bills)
    end
```

## Stock file: step by step

```mermaid
flowchart TD
    A["User picks shindeshoes_inventory_*.xlsx<br/>popup asks the stock date"] --> B["POST /api/upload-excel<br/>app.py upload_excel"]
    B --> C{"API checks<br/>logged in, xlsx/csv, 100 MB,<br/>stock date valid, not future,<br/>later than MAX stock_as_of"}
    C -- fail --> X1["400 error shown to user<br/>nothing written"]
    C -- ok --> D["INSERT public.load_master<br/>status Queued, returns load_id"]
    D --> E["Background thread<br/>_process_upload_background<br/>read file, keep columns of stg_stock_1"]
    E --> F{"handle_shinde_shoes_stock<br/>one Brand + one Supplier<br/>per Product?"}
    F -- no --> X2["Whole file rejected<br/>error lists the product names"]
    F -- yes --> G["to_sql into stg_stock_1<br/>raw text rows + load_id"]
    G --> H["CALL sp_process_upload<br/>load_id, inventory, stock_as_of"]
    H --> I{"sp_check_sku_format<br/>every SKU = 12 digits?"}
    I -- no --> X3["Whole file rejected<br/>rows listed in the error"]
    I -- yes --> J["sp_validate_stock_load<br/>row by row: SKU, BranchName exists in DimLocation,<br/>Qty numeric >= 0, MRP, SellPrice, Cost, days"]
    J -- "bad rows" --> V[("validation_error<br/>bad rows only, skipped")]
    J -- "good rows" --> K[("stg_stock_2 + backup_stg_stock_2")]
    K --> L["sp_process_stock_load<br/>load_id, stock_as_of"]
    L --> M{"stock_as_of later than<br/>MAX stock_as_of?<br/>one brand + supplier per product?"}
    M -- no --> X4["Error, whole upload rolled back"]
    M -- yes --> N["Fn_Validate_* find or create<br/>DimLocation DimBrand DimSupplier DimCategory<br/>DimSubCategory DimProductCode DimColour DimSize<br/>new SKUs into DimProduct"]
    N --> O["Sum Qty per product code + store"]
    O --> P["UPDATE stock_fact_master<br/>latest_flag = false on ALL old rows"]
    P --> Q[("INSERT stock_fact_master<br/>product code + store<br/>stock_as_of, latest_flag = true")]
    Q --> Q2[("INSERT stock_fact_by_size<br/>product code + colour + size + store<br/>must add up to stock_fact_master,<br/>else error, whole upload rolled back")]
    Q2 --> R["COMMIT, status Refreshing"]
    R --> S["refresh_all_mvs('stock')<br/>only the 5 views that read the stock tables"]
    S --> T["Clear Superset cache, status Pass"]
    X2 --> Z["Rollback, load_errors, status Fail"]
    X3 --> Z
    X4 --> Z
```

| Step | Who does it | Reads | Writes |
|---|---|---|---|
| Date and API checks | `upload_excel()` in `app.py` | `stock_fact_master` (MAX `stock_as_of`), `public.tenants` | `public.load_master` (Queued) |
| Brand + supplier per product | `find_brand_supplier_conflicts` in `tenants_handler.py`, called from `upload_excel()` | the uploaded file (Product, Brand, Supplier, BillDate columns) | nothing; answers 409 `needs_confirmation` so the page asks Proceed / Reject |
| Staging | `handle_shinde_shoes_stock` (skips the rows of conflicting products, fills blank BillDate with 01-01-2025) | the uploaded file | `stg_stock_1` |
| SKU format | `sp_check_sku_format('inventory', load_id)` | `stg_stock_1` | nothing (rejects the file) |
| Row validation | `sp_validate_stock_load(load_id)` | `stg_stock_1`, `DimLocation` | `validation_error` (bad rows), `stg_stock_2` and `backup_stg_stock_2` (good rows) |
| Posting | `sp_process_stock_load(load_id, stock_as_of)` | `stg_stock_2` | Dim tables (new values only), `DimProduct` (new SKUs), `stock_fact_master`, `stock_fact_by_size` |
| Run log | `fn_proc_run_start / fn_proc_run_end` | | `proc_run_log` (details include `size_rows`) |
| Refresh | `refresh_all_mvs('stock')` | `v_stock_current`, `stg_stock_2`, `stock_fact_by_size`, `mv_sales_detail_enriched` | `mv_product_sales_stock_window`, `mv_top_sales_vs_stock`, `mv_stock_sales_summary`, `mv_location_stock_sales`, `mv_product_sales_stock_long` |

Invalid **rows** (bad store, bad quantity, and so on) are skipped and listed in `validation_error`; the other rows still load. An invalid SKU format, a stock date problem, or a product with several brands/suppliers rejects the **whole file**. All steps run in one transaction, so a rejected file leaves no data behind.

## How stock works now

`stock_fact_master` holds **one row per product code + store + stock date** (`current_qty` = the sum of all SKUs of the product code in that store). There is no SKU, colour or size on it.

`stock_fact_by_size` (migration 071) holds the **same stock split by colour and exact size**: one row per product code + colour + size + store + stock date, with the same `latest_flag` / history behaviour. It is written by `sp_process_stock_load` in the same transaction and must add up to `stock_fact_master` for every product + store, otherwise the upload fails and rolls back. `stock_fact_master` stays the master (and `v_stock_current` its latest view); the "Stock vs Sold by Location" dataset `mv_location_stock_sales` (migration 072) reads `stock_fact_by_size` for sizes and `v_stock_current` for the product + store totals, never the staging tables.

- The user types the **stock date** in a popup when a stock file is chosen. It is saved as `stock_as_of` on every row of that file.
- `latest_flag`: a new stock file sets `latest_flag = false` on **all** earlier rows and inserts its own rows with `latest_flag = true`. A product that is not in the new file therefore drops out of the latest stock. Older rows stay as history.
- `v_stock_current` shows the latest rows only (`latest_flag = true`), by product code and store. Total by product: `SELECT "ProductCode", SUM(current_qty) FROM shinde_shoes.v_stock_current GROUP BY 1`.
- **One product = one brand + one supplier.** Before the upload is queued, `upload_excel()` checks the file. If a Product has more than one Brand or Supplier it answers 409 with the product names, and the page shows a **Proceed / Reject** popup. **Reject** drops the upload (nothing was saved). **Proceed** re-sends the file with `confirm_product_issues=true`; `handle_shinde_shoes_stock` then leaves out the rows of those products and loads the rest. `sp_process_stock_load` repeats the check as a safety net, which never fires because those rows are already removed.
- **BillDate.** A blank BillDate in a stock file is filled with `2025-01-01` (01-01-2025) before staging; a file with no BillDate column gets that date on every row. The popup shows how many rows this affects when it appears.
- Sales and purchases do not change stock. Current stock is the last stock file, until the next one.
- `stock_count_history` and `upload_file_date` were retired (moved to schema `shinde_shoes_backup_063`).

Purchases are stored by bill date in `purchase_fact_detail`; the view `v_purchase_daily` summarises them by date, product code, store and supplier.

**Dashboards:** after a **successful** upload the data is committed first, then only the views that read the changed data are refreshed (`REFRESH_SCOPE_BY_FILE_TYPE` in `app.py`), and the caches are cleared:

| Upload | Refresh | Why |
|---|---|---|
| Sales | `refresh_all_mvs()`: all 18 views | every view reads sales data |
| Stock | `refresh_all_mvs('stock')`: `mv_product_sales_stock_window`, `mv_top_sales_vs_stock`, `mv_stock_sales_summary`, `mv_location_stock_sales`, `mv_product_sales_stock_long` | only these read the stock tables |
| Purchase | none | no materialized view reads purchase data; `v_purchase_daily` is a plain view, so it is always current |

A failed upload is rolled back and does not refresh anything. If the refresh itself fails, the upload data stays saved and the load is marked with the refresh error.

Old objects kept but no longer used: `stock_transaction`, `purchase_fact_master`, `sp_rebuild_stock_fact_master`, `sp_process_sales_stock_impact`, `fn_stock_expected_qty`, `v_stock_effective_transaction`.

## Stock date rule (Stock)

The stock date is typed in the popup, not read from the file name. The upload (and `sp_process_stock_load`) rejects the file when the date is missing or invalid, is after today, or is not later than the latest `stock_as_of` already in `stock_fact_master`.

## File date rule (Purchase)

The file name must contain a date as `DD_MM_YYYY` (`-` or `.` also work). If there are several dates (for example a range), the **last** one is used.

The file is rejected, with the reason shown to the user, when:

| Problem | Message starts with |
|---|---|
| No date in the file name | File rejected: the … file name "…" has no date |
| Impossible date (for example 31-02-2026) | File rejected: … has an invalid date |
| Date after today | File rejected: … is after today |
| Date is the same as or older than the latest bill date already loaded (`purchase_bill_register`) | File rejected: … The file date must be after … |

## Sales return file

_Added Dec 2026 (migrations 095 to 097). Storage only: no materialized view or dashboard reads returns yet, so a return upload does no refresh and goes straight to Pass. Built and tested on the local database; live rollout is separate._

The file (`Mis Sale Return Summary(DD_MM_YYYY).csv`, 72 columns) has the same columns as the sales file plus `SaleBillNo1` / `SaleBillDate1`: the **original sale** the return belongs to. `BillNo` is the return's own number.

**Tables** (all 72 columns are kept: 20 as keys of the existing dimensions, 16 on the master, 36 on the detail):

| Table | Holds |
|---|---|
| `FactSalesReturnMaster` | one row per return bill. Unique on store + date + return bill no. The sale link is on the lines (migration 098), because one return bill can hold lines from different sales |
| `FactSalesReturnDetail` | one row per line (`BillLineNo` 1, 2, 3 ... per bill), `SKUKey` to `DimProduct`, and `SaleBillNoKey` to `FactSalesMaster.BillNoKey` (the sale that line was bought on) |
| `"stg-return-1"` / `"stg-return-2"` | the raw file / the rows that were loaded, with the sale key |
| `backup_stg_2_sales_return` | a copy of `"stg-return-2"` per `load_id` |

**What is checked, in this order.** Nothing is saved until all three pass (`preflight_shinde_shoes_sales_return` in `tenants_handler.py`, called from `upload_excel` before the load is queued):

```mermaid
flowchart TD
    A[File uploaded, prefix shindeshoes_salesreturn] --> B{Rows valid?<br/>required columns, no blank keys,<br/>valid dates and numbers, 12-digit SKU}
    B -- no --> X1[Rejected: 400 + list of problems on screen<br/>whole file, nothing saved. Export button]
    B -- yes --> C{Per store: every date after the<br/>last loaded return date, and sales<br/>loaded up to the latest return date?}
    C -- no --> X2[Rejected: 400 Upload blocked, nothing saved]
    C -- yes --> D{Sale bill found in sales?<br/>SaleBillNo1 + SaleBillDate1 + store}
    D -- none found --> X3[Rejected: 400, upload the sales first]
    D -- all found --> L[Queued, loaded]
    D -- some missing --> P[409 popup: list of unmatched bills.<br/>Export button, Proceed or Reject]
    P -- Reject --> X4[Cancelled, nothing saved]
    P -- Proceed --> L
    L --> M[sp_load_sales_return_set: loads the matched rows,<br/>skips the unmatched ones, then sp_backup_sales_return_load.<br/>One transaction: any error rolls everything back]
```

- **Sale match** (`fn_match_sales_return_bills`, migration 096): the sale is found by original bill no (`FactSalesMaster."Og_BillNo"`) + bill date + store. The bill no alone is not enough: bill numbers repeat across dates within a store. Skipped (unmatched) rows are not stored anywhere; the popup is the only record.
- **Two date rules, per store** (`check_sales_return_date_order`, `check_sales_return_sales_loaded`). Both run, and every failing store is reported at once:
  1. **Newer than the last return:** returns up to the 6th loaded means only the 7th and later are accepted (the file's earliest date must be after the store's last loaded return date). A store with no returns yet accepts any date.
  2. **Sales must already be loaded:** the store's sales must be loaded up to at least the file's latest return date. A file with returns of the 5th needs that store's sales up to the 5th or later, otherwise: "the file has returns dated up to 05-11-2026, but sales are loaded only up to 04-11-2026. Upload the sales up to 05-11-2026 first." A store with no sales at all is rejected too. It checks "loaded up to", not "has a sale on that exact day", because a store can have a day without any sale (SHINDE LEGACY has sales on only some days).
- **Export:** every list of problem rows on screen has an **Export** button that downloads all of its rows as a CSV (the screen shows the first 50, the server sends all): the file problems (one line per row, column and problem), the unmatched return bills, and, for stock files, the products with more than one brand or supplier.
- **A return bill whose lines point to more than one sale bill** stops the load (the master holds one sale link per bill), and so does a `BillDate` outside `DimDate` (it ends 31-12-2026).
- **Dimensions:** new products, customers, stores, salespeople and so on are added; existing ones are never changed by a return file.
- **Quantities and amounts are stored as in the file** (positive). How returns net against sales is a reporting decision for later.
- There is no `VoucherType` check; the column is stored on the master.

## Progress shown to the user

| % | Message |
|---|---|
| 5–20 | File received · Reading the file · Checking the file columns · Processing the data |
| 25–62 | Processing the data · Loading the file rows · Updating report dates |
| 50 | Matching returns to sales and saving them (sales return file) |
| 55 | Checking the file date and stock rows, and updating stock (stock file) / checking the file date and bills, and saving purchases (purchase file) |
| 78 | Saving everything to the database |
| 80 → 99 | Data saved. Refreshing dashboards... (moves as views finish) |
| 100 | Upload complete. Please refresh the page to see the updated dashboards |

## File naming

| File type | Name must start with | Example |
|---|---|---|
| Sales | `shindeshoes_sale` | `shindeshoes_sales_Mis_Sale_Summary01_10_2026.csv` |
| Sales return | `shindeshoes_salesreturn` | `shindeshoes_salesreturn_Mis_Sale_Return_Summary05_12_2026.csv` |
| Purchase | `shindeshoes_purchase` + date | `shindeshoes_purchase_Mis_Purchase_Summary07_09_2026_-_14_09_2026.csv` |
| Stock | `shindeshoes_inventory` + count date | `shindeshoes_inventory_16_09_2026.xlsx` |

Sales files must be uploaded in date order per store. Stock and purchase files must be dated after the previous file of the same type. Format the SKU column as Text in Excel before saving.
