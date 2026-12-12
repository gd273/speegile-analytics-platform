# Shinde Shoes: faster dashboard refresh (summary)

## The problem
Refreshing the 17 materialized views (`refresh_all_mvs`) took about 8.5 to 10 minutes on live (run 190: 507 s).

## Main reason
The live Render database has only **0.1 CPU and 256 MB RAM**. The same data and views refresh in **31 s** on a 6-CPU machine. The queries are not broken; the server is very small.

## What we changed (all tested on the local copy, 0.1 CPU)

| # | Change | Where | Result |
|---|---|---|---|
| 1 | Removed the `ANALYZE` of 7 tables before every refresh (autovacuum already does it) | Migration 067 | about 18 s saved locally, about 32 s on live |
| 2 | Removed a useless final `ORDER BY` from 4 views | Migration 068 | almost no change; keeps the views simpler |
| 3 | Rewrote `mv_product_sales_stock_window` (each step done once, same output) | Migration 069 | 38.5 s down to about 27 s |
| 4 | Refresh only the views an upload changes | `backend/app.py` | see below |

Backend rule (change 4):
- **Sales upload:** all 17 views, as before.
- **Stock upload:** only 4 views (`mv_product_sales_stock_window`, `mv_top_sales_vs_stock`, `mv_stock_sales_summary`, `mv_product_sales_stock_long`). Locally 85 s instead of 268 s.
- **Purchase upload:** no refresh. No materialized view reads purchase data.
- **Update (migration 072, Nov 2026):** the new view `mv_location_stock_sales` ("Stock vs Sold by Location" dataset) reads both stock and sales, so it is refreshed by both uploads. Sales upload now refreshes **18** views, stock upload **5** (the new view takes about 1 s). The timings below were measured before this view existed.

Every changed view was compared with the original: 0 rows different in both directions, same columns and types. Each migration has a rollback file.

## Results (local copy, limited to 0.1 CPU like live)

| Run | Time |
|---|---|
| Full refresh before | 309.8 s |
| Full refresh after changes 1 to 3 | 267.6 s |
| Stock-upload refresh (change 4) | 85 s |

## Multithreading test (can we refresh views at the same time?)
We ran the 17 views with 1 worker and with 3 workers in parallel, at 0.1 CPU.

| Workers | Total time | Peak memory |
|---|---|---|
| 1 | 290.8 s | 360 MiB |
| 3 | 294.6 s | 481 MiB |

- **No speed-up.** Three workers share the same 0.1 CPU, so each view just takes about 3 times longer.
- **More memory.** With a 256 MB limit, the local database was killed for running out of memory even with 1 worker. 3 workers use even more.
- **Conclusion:** do not use multithreading on the current plan.
- **After a plan upgrade** (1 CPU or more, 1 GB RAM or more) it can help. The slowest chain of views is about 21 s with enough CPU: `mv_sales_detail_enriched`, then `mv_product_sales_stock_window`, then `mv_product_sales_stock_long`. A small `MV_REFRESH_WORKERS` setting would control it. It has not been built.

## Final solution
1. Apply migrations 067, 068, 069 on live (as the view owner) and deploy `backend/app.py`.
2. Upgrade the Render plan. At more CPU the refresh time drops roughly in proportion (about 30 to 50 s at 1 CPU).
3. Only if still needed, add multithreading after the upgrade.
