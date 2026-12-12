-- 057: make mv_product_trends refreshable CONCURRENTLY. category_key is never NULL now (-1 = all categories, the
-- basket_size rows) and the unique index is on plain columns. Nothing in Superset or the code reads this MV.
BEGIN;
DROP MATERIALIZED VIEW manek_impex.mv_product_trends;
CREATE MATERIALIZED VIEW manek_impex.mv_product_trends AS
SELECT metric_type, monthkey, yearmonth, COALESCE(category_key, (-1)::bigint) AS category_key, category_name,
       total_diff_amt, total_sale_amount, rate_variance_pct, avg_basket_value, avg_line_depth
FROM (
SELECT 'price_realization'::text AS metric_type,
    dm.monthkey,
    dm.yearmonth,
    dc.category_key,
    dc.category_name,
    sum(fsd.diff_amt) AS total_diff_amt,
    sum(fsd.sale_amount) AS total_sale_amount,
    round(sum(fsd.diff_amt) / NULLIF(sum(fsd.sale_amount), 0::numeric) * 100::numeric, 2) AS rate_variance_pct,
    NULL::numeric AS avg_basket_value,
    NULL::numeric AS avg_line_depth
   FROM manek_impex.fact_saleschallan_detail fsd
     JOIN manek_impex.dim_date dd ON dd."DateKey" = fsd.date_key
     JOIN manek_impex.dim_month dm ON dm.monthstartdate <= dd."Fulldate" AND dm.monthenddate >= dd."Fulldate"
     JOIN manek_impex.dim_category dc ON dc.category_key = fsd.prd_category_key
  GROUP BY dm.monthkey, dm.yearmonth, dc.category_key, dc.category_name
UNION ALL
 SELECT 'basket_size'::text AS metric_type,
    dm.monthkey,
    dm.yearmonth,
    (-1)::bigint AS category_key,
    'ALL'::text AS category_name,
    NULL::numeric AS total_diff_amt,
    NULL::numeric AS total_sale_amount,
    NULL::numeric AS rate_variance_pct,
    round(avg(fsm.total_sale_amount), 2) AS avg_basket_value,
    round(count(fsd.line_no)::numeric / NULLIF(count(DISTINCT fsm.saleschallan_master_key), 0)::numeric, 2) AS avg_line_depth
   FROM manek_impex.fact_saleschallan_master fsm
     JOIN manek_impex.dim_date dd ON dd."DateKey" = fsm.date_key
     JOIN manek_impex.dim_month dm ON dm.monthstartdate <= dd."Fulldate" AND dm.monthenddate >= dd."Fulldate"
     JOIN manek_impex.fact_saleschallan_detail fsd ON fsd.saleschallan_master_key = fsm.saleschallan_master_key
  GROUP BY dm.monthkey, dm.yearmonth
) u;
CREATE UNIQUE INDEX ux_mv_product_trends ON manek_impex.mv_product_trends (metric_type, monthkey, category_key);
CREATE INDEX ix_mv_product_trends_type ON manek_impex.mv_product_trends (metric_type);
COMMIT;
