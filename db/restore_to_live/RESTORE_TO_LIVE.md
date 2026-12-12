# Restore the customer-analytics fix to Live (schema `manek_impex_new`)

Prepared on Local only. Nothing here has been run against Live. Local schema = `manek_impex`, Live schema = `manek_impex_new`;
every file below already has the name changed (word-boundary rename: zero standalone `manek_impex` left, no `manek_impex_new_new`).
The renamed full dump was test-restored into a scratch database, and `sp_post_load_refresh()` ran there with the same numbers as Local.

## What changed on Local
| Change | Type |
|---|---|
| `sp_process_customer`: idempotency guard (re-processing an already applied month raises an exception) | routine |
| `mv_product_trends`: `category_key` never NULL (-1 = all categories), unique index on plain columns | MV |
| `sp_refresh_advanced_kpi_mvs()`: refreshes every MV in dependency order, CONCURRENTLY only with a plain unique index | routine |
| `etl_run_log` table + `sp_post_load_refresh(boolean)`: full customer rebuild + validation + all-MV refresh in one transaction | table + routine |
| NEW `sp_upload_pipeline()`: `CALL sp_validate_data()` (stg_1 -> stg_2 -> dims + facts) then `CALL sp_post_load_refresh(false)`. One visible, ordered start point for the upload. `sp_process_data()` is unchanged (no hidden hook) | routine |
| `public.tenants.procedure_name` of the Manek tenant: `sp_validate_data` -> `sp_upload_pipeline` (the backend runs the name stored here after loading `stg_1`) | config row |

## Files
| File | Use |
|---|---|
| `manek_impex_new_routines.sql` | **Recommended.** `CREATE OR REPLACE` of 21 routines, no data touched. Excludes `sp_process_customer` |
| `manek_impex_new_sp_process_customer_LOCAL_VERSION.sql` | `sp_process_customer` with the guard. **Decision 1 below** |
| `manek_impex_new_structure_changes.sql` | `etl_run_log` + recreate `mv_product_trends` |
| `manek_impex_new_extra_indexes.sql` | the 10 Live-only indexes (`IF NOT EXISTS`, safe to re-run) |
| `manek_impex_new_full_renamed.sql` | whole schema + data from Local, renamed. Only for a full replacement of Live's schema (REPLACES Live's data) |
| `manek_impex_LOCAL_fixed_full.sql` | the same dump with the Local name, for reference |

## Decisions to make before restoring
1. **`lifetime_unique_categories` and the UNKNOWN category.** Local's `sp_process_customer` counts distinct `category_key` including UNKNOWN (key 0); Live's version excludes it. The file here is Local's behaviour. If you want Live's behaviour, do not run that file: take Live's current definition
   (`SELECT pg_get_functiondef('manek_impex_new.sp_process_customer(integer,boolean)'::regprocedure);`) and insert only the guard right after the first `BEGIN`:
   ```sql
   IF EXISTS (SELECT 1 FROM manek_impex_new.fact_customer_summary WHERE last_updated_month_key >= p_month_key) THEN
       RAISE EXCEPTION 'Month % already applied to fact_customer_summary. Re-processing requires a full rebuild (CALL manek_impex_new.sp_post_load_refresh()).', p_month_key;
   END IF;
   ```
2. **Do other routines differ on Live?** `manek_impex_new_routines.sql` replaces them with Local's. Compare Live's `sp_validate_data`, `sp_process_data`, `sp_customer_etl` and `sp_prepare_customer_month` first, and remove from the file any that Live intentionally has different (especially `sp_process_data`, which now carries the upload hook). The file also contains `sp_reset_dims_and_facts`, which wipes dimensions and sales facts: delete it from the file if Live should not get it from here.
3. **Tenant config (required).** The backend runs `public.tenants.procedure_name` for the upload. On Live set it for the Manek tenant after the routines are in place:
   ```sql
   SELECT id, tenant_name, schema_name, procedure_name FROM public.tenants WHERE schema_name = 'manek_impex_new';   -- check first
   UPDATE public.tenants SET procedure_name = 'sp_upload_pipeline' WHERE schema_name = 'manek_impex_new';          -- old value is probably sp_validate_data: note it for rollback
   ```
   Also check that Live's `sp_process_data` does not already call `sp_post_load_refresh` (it must not: the pipeline calls it).
4. **Superset on Live.** `mv_product_trends` is recreated and its NULL `category_key` becomes -1. Local has no Superset dataset or chart on it; check Live's Superset metadata before running `manek_impex_new_structure_changes.sql`.
5. **Runtime.** The rebuild plus MV refresh adds about 75-110 seconds to every Manek upload and holds locks on the customer tables while it runs. It is part of the upload transaction by design: a failed check rolls the whole upload back.

## Commands (psql; fill in host, user, database)
```bash
export PGHOST=<live-host> PGUSER=<user> PGDATABASE=<live-db>      # password via PGPASSWORD or ~/.pgpass

# 1. FULL BACKUP OF LIVE FIRST (structure + data), then confirm the size
pg_dump -Fp -n manek_impex_new --no-owner -f live_manek_impex_new_before_$(date +%Y%m%d_%H%M).sql
ls -l live_manek_impex_new_before_*.sql

# 2. (recommended) apply the changes without touching data
psql -v ON_ERROR_STOP=1 -f manek_impex_new_structure_changes.sql
psql -v ON_ERROR_STOP=1 -f manek_impex_new_routines.sql
psql -v ON_ERROR_STOP=1 -f manek_impex_new_sp_process_customer_LOCAL_VERSION.sql   # only if decision 1 = Local behaviour
psql -v ON_ERROR_STOP=1 -f manek_impex_new_extra_indexes.sql
psql -c "UPDATE public.tenants SET procedure_name='sp_upload_pipeline' WHERE schema_name='manek_impex_new';"   # decision 3

# 2b. (alternative, REPLACES Live's data) restore the whole schema from Local
#   psql -c 'DROP SCHEMA manek_impex_new CASCADE;'
#   psql -v ON_ERROR_STOP=1 -f manek_impex_new_full_renamed.sql
#   psql -v ON_ERROR_STOP=1 -f manek_impex_new_extra_indexes.sql
```

## Live-only indexes
Live has 10 indexes that Local does not: `idx_fcm_customerkey`, `idx_fcm_snapshotmonthkey`, `idx_fsd_customer_key`, `idx_fsd_date_key`,
`idx_fsd_prd_category_key`, `idx_fsd_product_key`, `idx_fsd_saleschallan_master_key`, `idx_fsm_city_key`, `idx_fsm_customer_key`, `idx_fsm_date_key`.
`manek_impex_new_extra_indexes.sql` recreates them. The column choices are inferred from the index names, so compare with `\d manek_impex_new.fact_saleschallan_detail` (and the other fact tables) on Live first. Option 2b drops them; re-run that file afterwards.

## Post-restore checklist
1. Run `CALL manek_impex_new.sp_post_load_refresh(false);` once (about 75 s), inside `BEGIN; ... COMMIT;`.
2. Check (the numbers depend on Live's data, but these relations must hold):
   - `SUM(lifetime_challan_count)` of `fact_customer_summary` = `COUNT(*)` of `fact_saleschallan_master`
   - `SUM(lifetime_revenue)` = `SUM(total_sale_amount)` of `fact_saleschallan_master`
   - `MAX(snapshotmonthkey)` of `fact_customer_month` = last sales month; `etl_month_control` has one SUCCESS row per month from the first sales month
   - `months_since_last_purchase` has no gaps from 0
   - one `SUCCESS` row in `etl_run_log`, with Lost / At Risk counts equal to those in `mv_customer_risk_lost`
   - every MV's latest date or month = last sales date
3. Upload a small Manek test file on Live (it now runs sp_upload_pipeline) and confirm a second `etl_run_log` row and totals that include the new rows.
4. Confirm `REFRESH MATERIALIZED VIEW CONCURRENTLY manek_impex_new.mv_product_trends;` works.

## Rollback
Restore from the backup taken in step 1. To only switch the automation off: `UPDATE public.tenants SET procedure_name='sp_validate_data' WHERE schema_name='manek_impex_new';` (the customer rebuild is then manual: `CALL manek_impex_new.sp_post_load_refresh(false);`).
