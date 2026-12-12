-- 004_inspect_age_vendor_kpis.sql  (read-only; run on localhost:5433 only)
-- Finds whether an existing MV already answers:
--   1. average age of items sold per month
--   2. number of unique vendors (suppliers) per month

-- 1. All MVs in shinde_shoes with their columns
SELECT c.relname AS mv, a.attnum, a.attname, format_type(a.atttypid, a.atttypmod) AS type
FROM   pg_class c
JOIN   pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'shinde_shoes'
JOIN   pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
WHERE  c.relkind = 'm'
ORDER  BY c.relname, a.attnum;

-- 2. Any MV column that looks like age / vendor / supplier
SELECT c.relname AS mv, a.attname
FROM   pg_class c
JOIN   pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'shinde_shoes'
JOIN   pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
WHERE  c.relkind = 'm' AND a.attname ~* '(age|vendor|supplier|launch|created|first|aging)'
ORDER  BY 1, 2;

-- 3. Full definition of the sales-based MVs
SELECT matviewname, definition
FROM   pg_matviews
WHERE  schemaname = 'shinde_shoes'
  AND  matviewname IN ('mv_sales_detail_enriched', 'mv_supplier_monthly_trend_full');

-- 4. Date-like / age-like columns in the base tables (fact + dims)
SELECT table_name, column_name, data_type
FROM   information_schema.columns
WHERE  table_schema = 'shinde_shoes'
  AND  (data_type IN ('date', 'timestamp without time zone', 'timestamp with time zone')
        OR column_name ~* '(age|vendor|supplier|launch|season)')
ORDER  BY table_name, ordinal_position;
