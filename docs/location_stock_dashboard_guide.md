# Stock vs Sold by Location: how to build the dashboard in Superset

For the Shinde Shoes user who needs to decide **which store should send stock to which store**.
The data is ready (migrations 071 and 072, local database). This guide is the Superset part: **one dataset**, one main table that looks like the Excel sheet, a **Period filter (Last 7 / 15 / 30 days or custom dates)** and a few optional extras.
A shareable page version of this guide exists as an artifact; this file is the copy that lives with the code.

## 1. What you get

One table: for every **product code, size and colour**, **SOLD** per store, then **AVAILABLE STOCK** per store, like the sheet. Real data, last 15 days:

| Prod code | size | colour | SOLD Gorai | SOLD LT Rd | SOLD Womens | AVAIL Gorai | AVAIL LT Rd | AVAIL Womens |
|---|---|---|---|---|---|---|---|---|
| AZ42-009 | **ALL SIZES** | BEIGE | 3 | 1 | 2 | 1 | 4 | 1 |
| AZ42-009 | 4 | BEIGE | | | | | 1 | |
| AZ42-009 | 5 | BEIGE | | | | | 1 | |
| AZ42-009 | 6 | BEIGE | | | | 1 | 1 | |
| AZ42-009 | 7 | BEIGE | | | | | | 1 |
| AZ42-009 | 8 | BEIGE | | | | | 1 | |

Read it like this: AZ42-009 BEIGE sold 3 at Gorai but only 1 is left there (size 6), while LT Rd sold 1 and holds 4 (sizes 4, 5, 6, 8). Move stock from LT Rd to Gorai; the size lines say which sizes exist.

**The Period filter.** A filter at the top changes the period of the SOLD columns: quick buttons **Last 7 days**, **Last 15 days**, **Last 30 days**, and two date boxes for a **custom** From and To. Available stock never changes with the period.

**Two differences from the sheet:**

1. **Sold is shown on the `ALL SIZES` line, not on each size line.** The sales data never recorded the exact size of a sold item, so "sold in size 38" cannot be known (and cannot be recovered for past sales). The `ALL SIZES` line gives sold per store and the available total per store; the size lines give available per size.
2. The columns are labelled **SOLD Gorai**, **AVAIL Gorai** and so on. A grey band "SOLD / AVAILABLE STOCK" above them is not possible in this app's table.

## 2. The dataset: `shinde_shoes.mv_location_stock_sales` (only one)

It refreshes by itself after every stock upload and every sales upload. Its rows come in three kinds (column `row_kind`):

| `row_kind` | What it is | Holds |
|---|---|---|
| `SIZE` | one line per product + colour + size + store with stock | `stock_qty` = pieces. No date. |
| `SUMMARY` | one line per product + colour + store, size `ALL SIZES` | the totals and flags (`colour_stock_qty`, `status_30d` ...). No date. |
| `SALES DAY` | one line per product + colour + store + day, size `ALL SIZES` | `sold_qty` = pieces sold that day, `sale_date` = the day. |

The Period filter works on `sale_date`. The app keeps the lines without a date, so available stock stays visible whatever dates are chosen, and sold is the sum of the days inside the period. Sales days are kept for the last **180 days**, so custom dates must lie inside that. Periods count back from the last sales date (`sales_up_to`, today 04-11-2026), not from today.

| Column | Meaning |
|---|---|
| `product_code`, `colour`, `size`, `location` | product, colour, exact size (`ALL SIZES` on the totals line), store |
| `stock_qty`, `sold_qty` | available pieces (SIZE lines), sold pieces (SALES DAY lines). Safe to **add up** at any level. |
| `sale_date` | the sales day; empty on SIZE and SUMMARY lines |
| `row_rank` | order number: product code, colour, `ALL SIZES` first, then sizes ascending |
| `colour_stock_qty`, `product_store_stock_qty` | all sizes of this colour in this store; all colours of this product in this store |
| `sold_last_30d`, `days_of_stock_30d` | a **fixed** 30-day sold total and the days the stock lasts at that pace; they do not follow the Period filter |
| `stock_other_locations`, `sold_30d_other_locations`, `movable_stock_elsewhere` | the same product + colour in the other stores; the part sitting in stores where it sells slowly |
| `status_30d` | the flag, see below |
| `stock_as_of`, `sales_up_to`, `size_order`, `product_description`, `brand_name`, `supplier_name`, `category` | dates, numeric size order, product details |

`colour_stock_qty`, `product_store_stock_qty`, `sold_last_30d`, `days_of_stock_30d`, `stock_other_locations`, `sold_30d_other_locations`, `movable_stock_elsewhere` and `status_30d` repeat on every line of the same product + colour + store. **Do not add them up.** Use `MAX()`.

**`status_30d`** (checked in this order):

| Status | Meaning |
|---|---|
| No sales data for store | the store has no sales at all in the last 30 days (today: SHINDE LEGACY, whose sales stop in August) |
| Out of stock, selling | stock 0, sold in the last 30 days |
| Out of stock, not selling recently | stock 0, sold only 31 to 180 days ago |
| Fast selling, low stock | sold 3 or more in 30 days and the stock lasts 14 days or less |
| Slow selling, high stock | 3 or more pieces and (nothing sold in 30 days, or the stock lasts 90 days or more) |
| Balanced | everything else |

The limits (3, 14, 3, 90) and the 180 days are at the top of `db/migrations/072_mv_location_stock_sales.sql`. To change them, ask for a new migration.

## 3. Step 1: add the dataset and its metrics

1. Superset (local: http://localhost:8088) → **Datasets** → **+ Dataset**.
2. Database `client_analytics_db`, schema `shinde_shoes`, table `mv_location_stock_sales`. Create.
3. Open the dataset → **Edit** → **Columns**. For `sale_date` tick **Is temporal** and set it as the dataset's **main datetime column** (the Period filter needs this).
4. **Metrics** → **+ Add item**. Add every row below. Set **D3 format** `,d` on each so quantities show as 4, not 4.000.

**Store columns for the main table:**

| Label | SQL expression |
|---|---|
| SOLD Gorai | `SUM(CASE WHEN location = 'GORAI BRANCH' AND size = 'ALL SIZES' THEN sold_qty END)` |
| SOLD LT Rd | `SUM(CASE WHEN location = 'LT ROAD BRANCH' AND size = 'ALL SIZES' THEN sold_qty END)` |
| SOLD Womens | `SUM(CASE WHEN location = 'SHINDE SHOES (WOMENS)' AND size = 'ALL SIZES' THEN sold_qty END)` |
| SOLD MH | `SUM(CASE WHEN location = 'MAHARASTRA NAGAR' AND size = 'ALL SIZES' THEN sold_qty END)` |
| SOLD Legacy | `SUM(CASE WHEN location = 'SHINDE LEGACY' AND size = 'ALL SIZES' THEN sold_qty END)` |
| AVAIL Gorai | `MAX(CASE WHEN location = 'GORAI BRANCH' THEN CASE WHEN size = 'ALL SIZES' THEN colour_stock_qty ELSE stock_qty END END)` |
| AVAIL LT Rd | `MAX(CASE WHEN location = 'LT ROAD BRANCH' THEN CASE WHEN size = 'ALL SIZES' THEN colour_stock_qty ELSE stock_qty END END)` |
| AVAIL Womens | `MAX(CASE WHEN location = 'SHINDE SHOES (WOMENS)' THEN CASE WHEN size = 'ALL SIZES' THEN colour_stock_qty ELSE stock_qty END END)` |
| AVAIL MH | `MAX(CASE WHEN location = 'MAHARASTRA NAGAR' THEN CASE WHEN size = 'ALL SIZES' THEN colour_stock_qty ELSE stock_qty END END)` |
| AVAIL Legacy | `MAX(CASE WHEN location = 'SHINDE LEGACY' THEN CASE WHEN size = 'ALL SIZES' THEN colour_stock_qty ELSE stock_qty END END)` |
| Row order | `MIN(row_rank)` |

A blank cell means the store has no stock and no sales of that item. A `0` means the store has the item on its list but nothing sold or nothing in stock. The sheet has no Legacy columns: **SOLD Legacy** is 0 today (no sales), but **AVAIL Legacy** is useful (6,441 pieces). A new store needs two new metrics of the same shape.

**Other metrics** (tiles and the optional table):

| Label | SQL expression |
|---|---|
| Available | `SUM(stock_qty)` |
| Sold | `SUM(sold_qty)` |
| Fast sellers, low stock (rows) | `COUNT(CASE WHEN row_kind = 'SUMMARY' AND status_30d = 'Fast selling, low stock' THEN 1 END)` |
| Stock as of | `MAX(stock_as_of)` |
| Sales up to | `MAX(sales_up_to)` |

## 4. Step 2: the main table

**Charts** → **+ Chart** → the dataset → chart type **Table** → *Create new chart*.

| Setting | Value |
|---|---|
| Query mode | **Aggregate** |
| Dimensions | `product_code`, `size`, `colour` (this order, like the sheet) |
| Metrics | `SOLD Gorai`, `SOLD LT Rd`, `SOLD Womens`, `SOLD MH`, then `AVAIL Gorai`, `AVAIL LT Rd`, `AVAIL Womens`, `AVAIL MH`, `AVAIL Legacy` (add `SOLD Legacy` only if you want it) |
| Filters | none; leave the time filter on `sale_date` as **No filter**: the dashboard's Period filter fills it in |
| Sort by | `Row order` |
| Sort descending | **off** (ascending) |
| Row limit | **50000** (about 33,000 lines; the 10,000 default would cut it) |
| Server pagination | off (the app pages the table itself, 100 lines per page) |
| Chart name | `Stock vs sold` |

**Check:** the first lines must read `10-003 | ALL SIZES | BLACK`, `10-003 | 41 | BLACK`, `10-003 | ALL SIZES | BROWN`, `10-008 | ALL SIZES | OLIVE`, then sizes 7 and 9. If the order is different, set "Sort by" and "Sort descending" again and save. In the app a click on a column title sorts by it, and the search box finds a product code.

## 5. Step 3: the Period filter (7, 15, 30, custom)

1. Create the dashboard `Stock vs Sold by Location` and put the table on it.
2. Dashboard → **Edit** → **Filters** → **+ Add** → type **Time range**.
3. Name `Period`, dataset `mv_location_stock_sales`, column `sale_date`.
4. In the filter's **Description** write exactly: `presets: 7d, 15d, 30d`
5. **Scope**: the stock-vs-sold table and the tiles that show sold. Not the optional "Needs action" table.

In the app the filter shows the buttons **Last 7 days**, **Last 15 days**, **Last 30 days** and, under them, **From** and **To** boxes for a custom period. The user picks a button (or two dates) and presses Search. The buttons count back from the last sales date, so "Last 7 days" is 29 Oct to 4 Nov 2026.

- With no period chosen, the SOLD columns add up all 180 days kept. Put the words "Pick a period at the top" in a text box at the top.
- The **7-day and 30-day buttons are new**: the app only had Day, Week, 15 days and Quarter. Adding `7d` and `30d` touched `frontend/src/DashboardChartsPage.jsx` (`DATE_PRESETS`) and `backend/app.py` (`ALLOWED_PRESETS`). A third change in `backend/app.py` (`KEEP_UNDATED_DATE_COLUMNS`, `_keep_undated_rows`) keeps the lines without a date (the stock lines) when dates are chosen for `sale_date`. These are on the local copy and must be deployed with the app.

## 6. Step 4: other filters and extras

**Filters** (Native filters, multi-select): `product_code`, `colour`, `brand_name`, `category`, `supplier_name`. Do **not** add a filter on `size` or `location` for the main table: a size filter removes the `ALL SIZES` line (sold disappears), and a location filter empties the other stores' columns. Use the table's search box for sizes.

**Optional: "Needs action" table** (a short list of what to move; put it on its own tab, outside the Period filter):

| Setting | Value |
|---|---|
| Chart type | **Table**, Query mode **Raw records** |
| Columns | `product_code`, `colour`, `location`, `status_30d`, `sold_last_30d`, `colour_stock_qty`, `days_of_stock_30d`, `stock_other_locations`, `movable_stock_elsewhere` |
| Filters | `row_kind` = `SUMMARY`; `status_30d` in (`Fast selling, low stock`, `Out of stock, selling`, `Slow selling, high stock`) |
| Ordering | `sold_last_30d` descending |
| Row limit | **10000** |

A *Fast selling, low stock* line with `movable_stock_elsewhere` above 0 means another store holds slow stock of the same product + colour that can come here. Add `location` and `status_30d` filters on this tab.

**Optional tiles:** Big Number `Available` (does not follow the Period), `Sold` (follows the Period), `Fast sellers, low stock (rows)` (fixed 30 days), and a one-line table with `Stock as of` and `Sales up to`.

## 7. Step 5: publish so the app shows it

The app lists a dashboard only when all of these are true:

1. The dashboard is **Published** (not Draft).
2. In dashboard **Properties**, **Roles** contains `shinde`.
3. **Embedding is enabled**: dashboard menu (⋯) → *Embed dashboard* → *Enable embedding*.
4. Optional, to put it in a menu group (the dashboard number is in the Superset address):

```sql
INSERT INTO public.dashboard_category_map (dashboard_id, category)
VALUES (<dashboard id>, 'Product Analysis');
```

Existing groups: Overview, Customer Insights, Employee, Product Analysis, Sales Analysis, Supplier Analysis. The dashboard list is cached for about 5 minutes. Then open http://localhost:3000, log in as a Shinde Shoes user and open it.

## 8. Check the numbers (local data, stock 16-11-2026, sales up to 04-11-2026)

With a period chosen, the SOLD columns added over all lines must give:

| Store | Last 7 days | Last 15 days | Last 30 days | Available |
|---|---|---|---|---|
| GORAI BRANCH | 448 | 946 | 1,669 | 10,958 |
| LT ROAD BRANCH | 265 | 541 | 881 | 2,980 |
| SHINDE SHOES (WOMENS) | 955 | 1,723 | 2,813 | 11,968 |
| MAHARASTRA NAGAR | 650 | 1,073 | 1,855 | 8,497 |
| SHINDE LEGACY | 0 | 0 | 0 | 6,441 |
| **Total** | **2,318** | **4,283** | **7,218** | **40,844** |

The tiles `Sold` and `Available` show the same totals. A custom period 10 Oct to 20 Oct 2026 gives **2,282** sold.

## 9. Things to know

- **Sold is not by size.** To show sold on each size line like the sheet, the exact size of every sold item must be saved when the sales file is uploaded. That is a change to the sales upload and only works for sales uploaded after it.
- **Custom dates** must lie inside the last 180 days; older sales are not in the dataset.
- **SHINDE LEGACY** has sales only for 21 to 31 August 2026, so it shows *No sales data for store*. Its stock counts in "stock in other stores" but is not counted as *movable*.
- **Product codes.** The stock file uses codes like `VN2-010` where older sales use `VN-010` for the same SKUs (36 SKUs, 7 codes). Those products can show as two lines until the codes are matched.
- **Refresh.** A stock upload refreshes 5 views (about 10 seconds locally), a sales upload 18. After an upload, refresh the browser.
- **Live database and app.** Migrations 071 and 072 and the app changes above have only been made on the local copy. They must be applied and deployed before this dashboard exists on the live site.
