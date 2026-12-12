# Plan: Superset dashboard "Sold vs Available Stock by Size" on mv_stock_sold_by_size

Status: migration 088 applied on local 5433 only. Live is untouched. The earlier change that rebuilt `mv_location_stock_sales` was rolled back: that view is exactly the 071/072 version again.

## 1. Goal
One table like the Excel sheet: for every product code, size and colour, SOLD per store, then AVAILABLE STOCK per store, with a Period filter (Last 7 / 15 / 30 days or custom dates) for the sold columns. Available stock does not change with the period.

## 2. The one dataset: shinde_shoes.mv_stock_sold_by_size (migration 088)
Built from your query. It is long-form (a materialized view cannot have a column per store); Superset makes the store columns.

| row_kind | One row per | Holds |
|---|---|---|
| STOCK | product code + colour + exact size + store (latest stock) | stock_qty, sale_date empty |
| SOLD | product code + colour + actual size + store + sales day | sold_qty, sale_date |

Other columns: product_code, colour, size (the actual size), size_range (the size band, e.g. 39 TO 49 or 1 TO 10 GENTS; usable as a filter), location, size_order, row_rank, product_description, brand_name, supplier_name, category, stock_as_of, sales_up_to. Plain SUM() is correct at any level.
- Sold size is rebuilt per SKU, because the sales load does not keep the exact size (DimSize holds a placeholder such as 39 for every ladies SKU). Order: DimSize when it holds a real size, then the exact size of the same SKU in the stock history (stock_fact_by_sku), then UNKNOWN SIZE. Checked against the raw sales file of 2026-12-01: every resolved size matched. UNKNOWN SIZE share of pieces sold: 1% in the last 7 days, 5% in 15 days, 6% in 30 days, 44% in 90 days, 82% of all history.
- size_range on STOCK rows is the most common band of the product code (the stock file has no band); 18 stock rows of products missing from the product list have no band.
- All sales history is kept (2025-01-01 to 2026-12-01 locally), so custom dates can go back that far.
- Refreshed by refresh_all_mvs: scope stock (after a stock upload) and scope all (after a sales upload).
- Separate from mv_location_stock_sales, which is unchanged.

## 3. Metrics (Datasets > mv_stock_sold_by_size > Metrics, D3 format ,d)
Also: sale_date = Is temporal and the main datetime column (the Period filter needs it).

| Label | SQL expression |
|---|---|
| SOLD Gorai | SUM(CASE WHEN location = 'GORAI BRANCH' THEN sold_qty END) |
| SOLD LT Rd | SUM(CASE WHEN location = 'LT ROAD BRANCH' THEN sold_qty END) |
| SOLD Womens | SUM(CASE WHEN location = 'SHINDE SHOES (WOMENS)' THEN sold_qty END) |
| SOLD MH | SUM(CASE WHEN location = 'MAHARASTRA NAGAR' THEN sold_qty END) |
| SOLD Legacy | SUM(CASE WHEN location = 'SHINDE LEGACY' THEN sold_qty END) |
| AVAIL Gorai, LT Rd, Womens, MH, Legacy | the same five with stock_qty |
| Row order | MIN(row_rank) |
| Available | SUM(stock_qty) |
| Sold | SUM(sold_qty) |

A new store needs two new metrics of the same shape.

## 4. Charts
1. Stock vs sold (main table): Table, Aggregate. Dimensions product_code, size, colour. Metrics: the SOLD block, then the AVAIL block. No row filter needed. Sort by Row order, ascending. Row limit 50000. Time filter on sale_date left as No filter (the dashboard Period fills it).
2. Tiles (optional): Big Number Available (does not follow the Period), Sold (follows the Period), and a one-line table with Stock as of and Sales up to.
3. Top sellers vs stock (optional): Table, Aggregate. Dimensions product_code, colour. Metrics Sold and Available, sorted by Sold descending, row limit 200. Shows which products sell most and how much is left.

## 5. Dashboard
- Name: Sold vs Available Stock by Size.
- Native filters (multi-select): product_code, colour, brand_name, category, supplier_name. No size or location filter on the main table (a location filter empties the other stores' columns).
- Period filter: Time range on sale_date, Description exactly: presets: 7d, 15d, 30d. Scope: main table and the Sold tile.
- Publish so the app shows it: Published, Roles contains shinde, embedding enabled, optional row in public.dashboard_category_map (for example Product Analysis).
- The app already keeps the STOCK rows (no sale_date) when dates are chosen, because the rule is keyed on the column name sale_date. The 7d/30d preset buttons are the same local app change as for the other dashboard.

## 6. Checks before sharing (local data: stock 2026-11-16, sales up to 2026-12-01)
- Last 15 days, SOLD columns added: Gorai 982, LT Rd 576, Womens 1,678, MH 1,488 (total 4,724).
- All sales: sold 146,897. Stock total 40,844.
- 26-003 BEIGE, last 15 days: Gorai sold 1 each in sizes 36, 40 and 42; Womens sold 1 in size 36, 2 in size 38, 1 in size 40 and 1 in size 41.
- Rows ordered product code, colour, size ascending; UNKNOWN SIZE last within a colour.

## 7. Live rollout (not done, needs your go-ahead)
1. Apply 071 and 088 on live (088 needs stock_fact_by_size from 071; it does not need 072).
2. Add mv_stock_sold_by_size to live's own refresh_all_mvs (db/live_refresh_all_mvs_18.sql has no scope; re-check it against live first).
3. Deploy the app changes (7d/30d presets, keep-undated rule).
4. Build the dashboard on live Superset, or export/import it.

## 8. Known limits
- Older sold lines often have no recoverable size (UNKNOWN SIZE is 82% of all history, 5% of the last 15 days). The real fix is to save the exact size when sales are uploaded (not built yet).
- Product codes: the stock file uses codes like VN2-010 where older sales use VN-010 for the same SKUs, so those products can show as two lines until the codes are matched.
- SHINDE LEGACY has sales only for 21 to 31 August 2026, so its SOLD columns are 0 for recent periods.
