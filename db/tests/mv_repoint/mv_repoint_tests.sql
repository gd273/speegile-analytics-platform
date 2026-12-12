-- Before/after tests for repointing MVs from mv_sales_detail_enriched to mv_sales_detail_enriched_full.
-- READ-ONLY: only SELECTs. Run on localhost:5433 (client_analytics_db), schema shinde_shoes.
-- Run it once before the change and once after, save each output, then diff the two files.
-- Only T1 is expected to differ.
\set ON_ERROR_STOP off
\pset pager off
\pset format aligned
SET search_path = shinde_shoes, public;

\echo ===== OBJECT LIST (all MVs/views under test) =====
CREATE TEMP TABLE t_objs(name text, kind text);
INSERT INTO t_objs VALUES
 ('mv_sales_detail_enriched','m'),('mv_sales_detail_enriched_full','m'),
 ('mv_age_vendors_detail','m'),('mv_customer_bill_level_v2','m'),('mv_customer_summary_v2','m'),
 ('mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty','m'),
 ('mv_daily_qty_netamount_full','m'),('mv_location_stock_sales','m'),
 ('mv_monthly_product_sales_trend','m'),('mv_product_bucket_full_store','m'),
 ('mv_product_kpi_daily_agg','m'),('mv_product_sales_stock_long','m'),
 ('mv_product_sales_stock_window','m'),('mv_stock_sales_summary','m'),
 ('mv_store_top_products_full_trend','m'),('mv_supplier_full_performance','m'),
 ('mv_supplier_monthly_trend_full','m'),('mv_top_sales_vs_stock','m'),
 ('mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta','m'),
 ('v_product_sales_stock_long','v');
SELECT * FROM t_objs ORDER BY name;

\echo
\echo ===== T1 DEPENDENCY: who reads the old / the _full enriched MV (EXPECTED TO CHANGE) =====
SELECT sc.relname AS source_mv, dc.relname AS reader
FROM pg_depend d
JOIN pg_rewrite r ON r.oid = d.objid AND d.classid = 'pg_rewrite'::regclass
JOIN pg_class dc ON dc.oid = r.ev_class
JOIN pg_class sc ON sc.oid = d.refobjid
JOIN pg_namespace sn ON sn.oid = sc.relnamespace
JOIN pg_namespace dn ON dn.oid = dc.relnamespace
WHERE sn.nspname = 'shinde_shoes' AND dn.nspname = 'shinde_shoes'
  AND sc.relname IN ('mv_sales_detail_enriched','mv_sales_detail_enriched_full')
  AND dc.oid <> sc.oid
GROUP BY 1,2 ORDER BY 1,2;
SELECT sc.relname AS source_mv, count(DISTINCT dc.relname) AS reader_count
FROM pg_depend d
JOIN pg_rewrite r ON r.oid = d.objid AND d.classid = 'pg_rewrite'::regclass
JOIN pg_class dc ON dc.oid = r.ev_class
JOIN pg_class sc ON sc.oid = d.refobjid
JOIN pg_namespace sn ON sn.oid = sc.relnamespace
JOIN pg_namespace dn ON dn.oid = dc.relnamespace
WHERE sn.nspname = 'shinde_shoes' AND dn.nspname = 'shinde_shoes'
  AND sc.relname IN ('mv_sales_detail_enriched','mv_sales_detail_enriched_full')
  AND dc.oid <> sc.oid
GROUP BY 1 ORDER BY 1;

\echo
\echo ===== T2 ROW COUNTS =====
SELECT format('SELECT %L AS object, count(*) AS row_count FROM shinde_shoes.%I', name, name)
FROM t_objs ORDER BY name
\gexec

\echo
\echo ===== T3 CONTENT FINGERPRINT (order-independent md5 of every row) =====
SELECT format('SELECT %L AS object, count(*) AS row_count, md5(coalesce(string_agg(md5(t::text), %L ORDER BY md5(t::text)),%L)) AS fingerprint FROM shinde_shoes.%I t', name, '', '', name)
FROM t_objs ORDER BY name
\gexec

\echo
\echo ===== T4 COLUMN STRUCTURE (position, name, type) =====
SELECT c.relname AS object, a.attnum AS pos, a.attname AS column_name, format_type(a.atttypid, a.atttypmod) AS data_type
FROM pg_attribute a
JOIN pg_class c ON c.oid = a.attrelid
JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'shinde_shoes'
JOIN t_objs o ON o.name = c.relname
WHERE a.attnum > 0 AND NOT a.attisdropped
ORDER BY c.relname, a.attnum;

\echo
\echo ===== T5 INDEXES (definition of every index) =====
SELECT tablename AS object, indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'shinde_shoes' AND tablename IN (SELECT name FROM t_objs)
ORDER BY tablename, indexname;

\echo
\echo ===== T6 METRIC TOTALS (sum of every numeric column per object, as json) =====
SELECT format('SELECT %L AS object, to_jsonb(s) AS totals FROM (SELECT %s FROM shinde_shoes.%I) s',
       c.relname,
       string_agg(format('sum(%I)::numeric(38,4) AS %I', a.attname, a.attname), ', ' ORDER BY a.attnum),
       c.relname)
FROM pg_attribute a
JOIN pg_class c ON c.oid = a.attrelid
JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'shinde_shoes'
JOIN t_objs o ON o.name = c.relname
WHERE a.attnum > 0 AND NOT a.attisdropped
  AND a.atttypid IN ('int2'::regtype,'int4'::regtype,'int8'::regtype,'numeric'::regtype,'float4'::regtype,'float8'::regtype)
GROUP BY c.relname ORDER BY c.relname
\gexec

\echo
\echo ===== T6b DISTINCT COUNTS on the enriched MVs (common columns) =====
SELECT 'mv_sales_detail_enriched' AS object, count(DISTINCT "locationName") AS locations, count(DISTINCT "ProductCodeName") AS products, count(DISTINCT "BrandName") AS brands, count(DISTINCT "CategoryName") AS categories, min("Fulldate") AS min_date, max("Fulldate") AS max_date, sum("NetAmount") AS net_amount, sum("SaleQty") AS qty FROM shinde_shoes.mv_sales_detail_enriched;
SELECT 'mv_sales_detail_enriched_full' AS object, count(DISTINCT "locationName") AS locations, count(DISTINCT "ProductCodeName") AS products, count(DISTINCT "BrandName") AS brands, count(DISTINCT "CategoryName") AS categories, min("Fulldate") AS min_date, max("Fulldate") AS max_date, sum("NetAmount") AS net_amount, sum("SaleQty") AS qty FROM shinde_shoes.mv_sales_detail_enriched_full;

\echo
\echo ===== T9 OLD MV STILL PRESENT (relkind, populated flag) =====
SELECT c.relname, c.relkind, c.relispopulated
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'shinde_shoes' AND c.relname IN (SELECT name FROM t_objs) ORDER BY c.relname;

\echo
\echo ===== OBJECT DEFINITIONS (shows which enriched MV each one reads: old=mv_sales_detail_enriched, new=_full) =====
SELECT c.relname AS object,
       (pg_get_viewdef(c.oid) ~ 'mv_sales_detail_enriched_full') AS reads_full,
       (pg_get_viewdef(c.oid) ~ 'mv_sales_detail_enriched([^_]|$)') AS reads_old
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'shinde_shoes' AND c.relname IN (SELECT name FROM t_objs) ORDER BY c.relname;
\echo
\echo ===== END =====
