-- 080: adds "BrandType" and "SubCategoryType" to mv_sales_detail_enriched and mv_sales_detail_enriched_full.
-- Rollback: 080_mv_sales_enriched_type_columns_rollback.sql
-- Postgres cannot add a column to a materialized view, so the views are dropped and rebuilt.
-- mv_sales_detail_enriched has 18 views built on it (directly or through others);
-- they are rebuilt with the SAME definitions, indexes and names, so Superset datasets keep working.
-- Takes about a minute locally (it fills every view); dashboards are empty while it runs, so run it
-- when nobody is uploading or viewing. Needs 078 + 079 (the type columns) first.

BEGIN;
-- 1) drop the views built on mv_sales_detail_enriched, deepest first, then the view itself
DROP VIEW IF EXISTS shinde_shoes.v_product_sales_stock_long;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_supplier_monthly_trend_full;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_sales_stock_long;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_kpi_daily_agg;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_customer_summary_v2;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_top_sales_vs_stock;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_supplier_full_performance;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_store_top_products_full_trend;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_stock_sales_summary;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_sales_stock_window;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_product_bucket_full_store;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_monthly_product_sales_trend;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_location_stock_sales;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_daily_qty_netamount_full;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_customer_bill_level_v2;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_age_vendors_detail;
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_sales_detail_enriched;

-- 2) mv_sales_detail_enriched
CREATE MATERIALIZED VIEW shinde_shoes.mv_sales_detail_enriched AS
 SELECT fsd."BillNoKey",
    fsd."BillLineNo",
    fsm."Og_BillNo",
    fsd.row_no,
    fsd."SKUKey",
    fsd."SaleQty",
    fsd."NetAmount",
    fsd."SKUMRP",
    fsd."SKUSELLPRICE",
    fsd."BillDiscount",
    fsd."TotalDiscountAmount",
    fsd."TaxableAmount",
    fsd."TaxRate",
    fsd."TaxAmount",
    fsd."BSaleStatus",
    fsd."DisplayStockDays",
    b.bucket_name AS stock_age_bucket,
    b.bucket_code AS stock_age_bucket_code,
    dd."DateKey",
    dd."Fulldate",
    dd."CalendarYear",
    dd."CalendarQuarter",
    dd."CalendarQuarterName",
    dd."CalendarMonth",
    dd."CalendarMonthName",
    dd."CalendarDay",
    dd."CalendarDayName",
    dd."isWeekend",
    dd."WeekNumber",
    dd."DayOffset",
    dd."MonthOffset",
    dd."QuarterOffset",
    dd."YearOffset",
    dl."LocationKey",
    dl."locationName",
    dp."SKU",
    dp."ProductDesc",
    dp."CategoryDesc",
    dp."MRP",
    dp."SaleRate",
    db."BrandName",
    dsup."SupplierName",
    dsz."SizeName",
    dcol."ColourName",
    dpc."ProductCodeName",
    dpc."ProdDescription",
    dsc."SubCategoryName",
    dc."CategoryName",
    dcu."CustomerKey",
    dcu."MobileNo",
    dcu."Customer",
    dsp."SalesPersonName",
    db."BrandType",
    dsc."SubCategoryType"
   FROM shinde_shoes."FactSalesDetail" fsd
     JOIN shinde_shoes."FactSalesMaster" fsm ON fsd."BillNoKey" = fsm."BillNoKey"
     JOIN shinde_shoes."DimDate" dd ON fsm."DateFrKey" = dd."DateKey"
     JOIN shinde_shoes."DimProduct" dp ON fsd."SKUKey" = dp."SKUKey"
     LEFT JOIN shinde_shoes.dim_stock_age_bucket b ON fsd."DisplayStockDays" >= b.min_days AND (fsd."DisplayStockDays" <= b.max_days OR b.max_days IS NULL)
     LEFT JOIN shinde_shoes."DimLocation" dl ON fsm."LocationFrKey" = dl."LocationKey"
     LEFT JOIN shinde_shoes."DimProductCode" dpc ON dp."ProductCodeKey" = dpc."ProductCodeKey"
     LEFT JOIN shinde_shoes."DimSubCategory" dsc ON dpc."SubCategoryKey" = dsc."SubCategoryKey"
     LEFT JOIN shinde_shoes."DimCategory" dc ON dsc."CategoryKey" = dc."CategoryKey"
     LEFT JOIN shinde_shoes."DimBrand" db ON dp."BrandKey" = db."BrandKey"
     LEFT JOIN shinde_shoes."DimSupplier" dsup ON dp."SupplierKey" = dsup."SupplierKey"
     LEFT JOIN shinde_shoes."DimSize" dsz ON dp."SizeKey" = dsz."SizeKey"
     LEFT JOIN shinde_shoes."DimColour" dcol ON dp."ColorKey" = dcol."ColourKey"
     LEFT JOIN shinde_shoes."DimCustomer" dcu ON fsm."CustomerFrKey" = dcu."CustomerKey"
     LEFT JOIN shinde_shoes."DimSalesPerson" dsp ON fsm."SalesPersonFrKey" = dsp."SalesPersonKey"
WITH DATA;
CREATE INDEX ix_mvsde_fulldate ON shinde_shoes.mv_sales_detail_enriched USING btree ("Fulldate");
CREATE INDEX ix_mvsde_location_fulldate ON shinde_shoes.mv_sales_detail_enriched USING btree ("locationName", "Fulldate");
CREATE UNIQUE INDEX ux_mv_sales_detail_enriched ON shinde_shoes.mv_sales_detail_enriched USING btree ("BillNoKey", "BillLineNo");

-- 3) rebuild every dependent exactly as it was, in dependency order

-- mv_age_vendors_detail
CREATE MATERIALIZED VIEW shinde_shoes.mv_age_vendors_detail AS
 SELECT mv_sales_detail_enriched."Fulldate" AS sale_date,
    COALESCE(mv_sales_detail_enriched."locationName", 'Unknown'::character varying) AS location_name,
    COALESCE(mv_sales_detail_enriched."SupplierName", 'Unknown'::character varying) AS supplier_name,
    COALESCE(mv_sales_detail_enriched."BrandName", 'Unknown'::character varying) AS brand_name,
    COALESCE(mv_sales_detail_enriched."CategoryName", 'Unknown'::character varying) AS category_name,
    COALESCE(mv_sales_detail_enriched."ProductCodeName", 'Unknown'::character varying) AS product_code,
    sum(mv_sales_detail_enriched."SaleQty") AS items_sold,
    sum(mv_sales_detail_enriched."DisplayStockDays" * mv_sales_detail_enriched."SaleQty") AS age_days_x_qty,
    round(sum(mv_sales_detail_enriched."DisplayStockDays" * mv_sales_detail_enriched."SaleQty")::numeric / sum(mv_sales_detail_enriched."SaleQty")::numeric, 1) AS avg_item_age_days
   FROM shinde_shoes.mv_sales_detail_enriched
  WHERE mv_sales_detail_enriched."SaleQty" > 0
  GROUP BY mv_sales_detail_enriched."Fulldate", (COALESCE(mv_sales_detail_enriched."locationName", 'Unknown'::character varying)), (COALESCE(mv_sales_detail_enriched."SupplierName", 'Unknown'::character varying)), (COALESCE(mv_sales_detail_enriched."BrandName", 'Unknown'::character varying)), (COALESCE(mv_sales_detail_enriched."CategoryName", 'Unknown'::character varying)), (COALESCE(mv_sales_detail_enriched."ProductCodeName", 'Unknown'::character varying))
WITH DATA;
CREATE UNIQUE INDEX ux_mv_age_vendors_detail ON shinde_shoes.mv_age_vendors_detail USING btree (sale_date, location_name, supplier_name, brand_name, category_name, product_code);

-- mv_customer_bill_level_v2
CREATE MATERIALIZED VIEW shinde_shoes.mv_customer_bill_level_v2 AS
 SELECT COALESCE(dcu."Customer", 'WALK-IN'::character varying) AS customername,
    COALESCE(m."MobileNo"::text, 'WALK-IN'::text) AS mobileno,
    m."Og_BillNo" AS billno,
    m."BillNoKey" AS newbillno,
    m."LocationKey" AS locationkey,
    m."locationName" AS locationname,
    m."CalendarYear" AS calendaryear,
    m."CalendarQuarter" AS calendarquarter,
    m."CalendarQuarterName" AS calendarquartername,
    m."QuarterOffset" AS quarteroffset,
    min(m."Fulldate") AS billdate,
    sum(m."SaleQty") AS billqty,
    sum(m."NetAmount") AS billnetamount
   FROM shinde_shoes.mv_sales_detail_enriched m
     LEFT JOIN shinde_shoes."DimCustomer" dcu ON m."CustomerKey" = dcu."CustomerKey"
  GROUP BY (COALESCE(dcu."Customer", 'WALK-IN'::character varying)), (COALESCE(m."MobileNo"::text, 'WALK-IN'::text)), m."Og_BillNo", m."BillNoKey", m."LocationKey", m."locationName", m."CalendarYear", m."CalendarQuarter", m."CalendarQuarterName", m."QuarterOffset"
WITH DATA;
CREATE UNIQUE INDEX ux_mv_customer_bill_level_v2 ON shinde_shoes.mv_customer_bill_level_v2 USING btree (newbillno);

-- mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty
CREATE MATERIALIZED VIEW shinde_shoes.mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty AS
 WITH currentmonth AS (
         SELECT max(mv_sales_detail_enriched."CalendarMonth") AS current_month
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE mv_sales_detail_enriched."YearOffset" = 0
        )
 SELECT v."CalendarMonth" AS monthno,
    v."CalendarMonthName" AS monthname,
    make_date(EXTRACT(year FROM CURRENT_DATE)::integer, v."CalendarMonth", 1) AS monthdate,
    v."locationName",
    v."CategoryName",
    v."BrandName",
    v."SupplierName",
    v."SalesPersonName",
    sum(
        CASE
            WHEN v."YearOffset" = '-1'::integer THEN v."NetAmount"
            ELSE NULL::numeric
        END) AS prev_yr_net,
    sum(
        CASE
            WHEN v."YearOffset" = 0 AND v."CalendarMonth" <= cm.current_month THEN v."NetAmount"
            ELSE NULL::numeric
        END) AS current_yr_net,
    sum(
        CASE
            WHEN v."YearOffset" = '-1'::integer THEN v."SaleQty"
            ELSE NULL::integer
        END) AS prev_yr_qty,
    sum(
        CASE
            WHEN v."YearOffset" = 0 AND v."CalendarMonth" <= cm.current_month THEN v."SaleQty"
            ELSE NULL::integer
        END) AS current_yr_qty
   FROM shinde_shoes.mv_sales_detail_enriched v
     CROSS JOIN currentmonth cm
  WHERE v."YearOffset" = ANY (ARRAY[0, '-1'::integer])
  GROUP BY v."CalendarMonth", v."CalendarMonthName", v."locationName", v."CategoryName", v."BrandName", v."SupplierName", v."SalesPersonName", cm.current_month
WITH DATA;
CREATE UNIQUE INDEX ux_mv_cy_py_month ON shinde_shoes.mv_cy_py_month_location_cat_brand_supplier_salesp_netamt_qty USING btree (monthno, monthname, "locationName", "CategoryName", "BrandName", "SupplierName", "SalesPersonName");

-- mv_daily_qty_netamount_full
CREATE MATERIALIZED VIEW shinde_shoes.mv_daily_qty_netamount_full AS
 SELECT v."Fulldate" AS sales_date,
    v."locationName",
    v."ProductCodeName",
    v."ProdDescription",
    v."SubCategoryName",
    v."CategoryName",
    v."BrandName",
    v."SupplierName",
    v."SalesPersonName",
    v."isWeekend",
    sum(v."SaleQty") AS daily_qty,
    sum(v."NetAmount") AS daily_netamount
   FROM shinde_shoes.mv_sales_detail_enriched v
  GROUP BY v."Fulldate", v."locationName", v."ProductCodeName", v."ProdDescription", v."SubCategoryName", v."CategoryName", v."BrandName", v."SupplierName", v."SalesPersonName", v."isWeekend"
WITH DATA;
CREATE UNIQUE INDEX ux_mv_daily_qty_netamount_full ON shinde_shoes.mv_daily_qty_netamount_full USING btree (sales_date, "locationName", "ProductCodeName", "ProdDescription", "SubCategoryName", "CategoryName", "BrandName", "SupplierName", "SalesPersonName", "isWeekend");

-- mv_location_stock_sales
CREATE MATERIALIZED VIEW shinde_shoes.mv_location_stock_sales AS
 WITH params AS (
         SELECT 3 AS fast_min_sold,
            14 AS low_days,
            3 AS slow_min_stock,
            90 AS high_days,
            180 AS history_days
        ), anchor AS (
         SELECT max(mv_sales_detail_enriched."Fulldate") AS sales_up_to
           FROM shinde_shoes.mv_sales_detail_enriched
        ), stock_date AS (
         SELECT max(stock_fact_master.stock_as_of) AS stock_as_of
           FROM shinde_shoes.stock_fact_master
          WHERE stock_fact_master.latest_flag
        ), stock_rows AS (
         SELECT upper(TRIM(BOTH FROM pc."ProductCodeName")) AS pk,
            upper(TRIM(BOTH FROM col."ColourName")) AS ck,
            upper(TRIM(BOTH FROM v."Location")) AS lk,
            pc."ProductCodeName"::text AS product_code,
            pc."ProdDescription"::text AS product_description,
            b."BrandName"::text AS brand_name,
            su."SupplierName"::text AS supplier_name,
            cat."CategoryName"::text AS category,
            col."ColourName"::text AS colour,
            f."Size"::text AS size,
            v."Location"::text AS location,
            f.current_qty AS stock_qty,
            v.current_qty AS product_store_stock_qty
           FROM shinde_shoes.stock_fact_by_size f
             JOIN shinde_shoes.v_stock_current v ON v."ProductCodeKey" = f."ProductCodeKey" AND v."LocationKey" = f."LocationKey"
             JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = f."ProductCodeKey"
             JOIN shinde_shoes."DimColour" col ON col."ColourKey" = f."ColourKey"
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
             LEFT JOIN shinde_shoes."DimCategory" cat ON cat."CategoryKey" = sc."CategoryKey"
             LEFT JOIN shinde_shoes."DimBrand" b ON b."BrandKey" = v."BrandKey"
             LEFT JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = v."SupplierKey"
          WHERE f.latest_flag
        ), stock_colour AS (
         SELECT stock_rows.pk,
            stock_rows.ck,
            stock_rows.lk,
            max(stock_rows.product_code) AS product_code,
            max(stock_rows.product_description) AS product_description,
            max(stock_rows.brand_name) AS brand_name,
            max(stock_rows.supplier_name) AS supplier_name,
            max(stock_rows.category) AS category,
            max(stock_rows.colour) AS colour,
            max(stock_rows.location) AS location,
            sum(stock_rows.stock_qty) AS colour_stock_qty,
            max(stock_rows.product_store_stock_qty) AS product_store_stock_qty
           FROM stock_rows
          GROUP BY stock_rows.pk, stock_rows.ck, stock_rows.lk
        ), sales_daily AS (
         SELECT upper(TRIM(BOTH FROM e."ProductCodeName")) AS pk,
            upper(TRIM(BOTH FROM e."ColourName")) AS ck,
            upper(TRIM(BOTH FROM e."locationName")) AS lk,
            e."Fulldate" AS sale_date,
            max(e."ProductCodeName"::text) AS product_code,
            max(e."ProdDescription"::text) AS product_description,
            max(e."BrandName"::text) AS brand_name,
            max(e."SupplierName"::text) AS supplier_name,
            max(e."CategoryName"::text) AS category,
            max(e."ColourName"::text) AS colour,
            max(e."locationName"::text) AS location,
            sum(e."SaleQty") AS sold_qty
           FROM shinde_shoes.mv_sales_detail_enriched e
             CROSS JOIN anchor a_1
             CROSS JOIN params p
          WHERE e."SaleQty" > 0 AND e."Fulldate" > (a_1.sales_up_to - p.history_days) AND e."Fulldate" <= a_1.sales_up_to AND e."ProductCodeName" IS NOT NULL AND e."ColourName" IS NOT NULL AND e."locationName" IS NOT NULL
          GROUP BY (upper(TRIM(BOTH FROM e."ProductCodeName"))), (upper(TRIM(BOTH FROM e."ColourName"))), (upper(TRIM(BOTH FROM e."locationName"))), e."Fulldate"
        ), sales_colour AS (
         SELECT d.pk,
            d.ck,
            d.lk,
            max(d.product_code) AS product_code,
            max(d.product_description) AS product_description,
            max(d.brand_name) AS brand_name,
            max(d.supplier_name) AS supplier_name,
            max(d.category) AS category,
            max(d.colour) AS colour,
            max(d.location) AS location,
            COALESCE(sum(d.sold_qty) FILTER (WHERE d.sale_date > (a_1.sales_up_to - 30)), 0::numeric)::bigint AS sold_last_30d
           FROM sales_daily d
             CROSS JOIN anchor a_1
          GROUP BY d.pk, d.ck, d.lk
        ), combos AS (
         SELECT stock_colour.pk,
            stock_colour.ck,
            stock_colour.lk
           FROM stock_colour
        UNION
         SELECT sales_colour.pk,
            sales_colour.ck,
            sales_colour.lk
           FROM sales_colour
        ), cl AS (
         SELECT c.pk,
            c.ck,
            c.lk,
            COALESCE(st.product_code, sa.product_code) AS product_code,
            COALESCE(st.product_description, sa.product_description) AS product_description,
            COALESCE(st.brand_name, sa.brand_name) AS brand_name,
            COALESCE(st.supplier_name, sa.supplier_name) AS supplier_name,
            COALESCE(st.category, sa.category) AS category,
            COALESCE(st.colour, sa.colour) AS colour,
            COALESCE(st.location, sa.location) AS location,
            COALESCE(st.colour_stock_qty, 0::numeric) AS colour_stock_qty,
            COALESCE(st.product_store_stock_qty, 0::numeric) AS product_store_stock_qty,
            COALESCE(sa.sold_last_30d, 0::bigint) AS sold_last_30d
           FROM combos c
             LEFT JOIN stock_colour st USING (pk, ck, lk)
             LEFT JOIN sales_colour sa USING (pk, ck, lk)
        ), cl2 AS (
         SELECT cl.pk,
            cl.ck,
            cl.lk,
            cl.product_code,
            cl.product_description,
            cl.brand_name,
            cl.supplier_name,
            cl.category,
            cl.colour,
            cl.location,
            cl.colour_stock_qty,
            cl.product_store_stock_qty,
            cl.sold_last_30d,
            sum(cl.sold_last_30d) OVER (PARTITION BY cl.lk) AS store_sold_30d,
                CASE
                    WHEN cl.sold_last_30d > 0 THEN round(cl.colour_stock_qty / (cl.sold_last_30d::numeric / 30.0), 1)
                    ELSE NULL::numeric
                END AS days_of_stock_30d
           FROM cl
        ), cl3 AS (
         SELECT cl2.pk,
            cl2.ck,
            cl2.lk,
            cl2.product_code,
            cl2.product_description,
            cl2.brand_name,
            cl2.supplier_name,
            cl2.category,
            cl2.colour,
            cl2.location,
            cl2.colour_stock_qty,
            cl2.product_store_stock_qty,
            cl2.sold_last_30d,
            cl2.store_sold_30d,
            cl2.days_of_stock_30d,
                CASE
                    WHEN cl2.store_sold_30d = 0::numeric THEN 'No sales data for store'::text
                    WHEN cl2.colour_stock_qty = 0::numeric AND cl2.sold_last_30d >= 1 THEN 'Out of stock, selling'::text
                    WHEN cl2.colour_stock_qty = 0::numeric THEN 'Out of stock, not selling recently'::text
                    WHEN cl2.sold_last_30d >= p.fast_min_sold AND cl2.days_of_stock_30d <= p.low_days::numeric THEN 'Fast selling, low stock'::text
                    WHEN cl2.colour_stock_qty >= p.slow_min_stock::numeric AND (cl2.sold_last_30d = 0 OR cl2.days_of_stock_30d >= p.high_days::numeric) THEN 'Slow selling, high stock'::text
                    ELSE 'Balanced'::text
                END AS status_30d
           FROM cl2
             CROSS JOIN params p
        ), cl4 AS (
         SELECT cl3.pk,
            cl3.ck,
            cl3.lk,
            cl3.product_code,
            cl3.product_description,
            cl3.brand_name,
            cl3.supplier_name,
            cl3.category,
            cl3.colour,
            cl3.location,
            cl3.colour_stock_qty,
            cl3.product_store_stock_qty,
            cl3.sold_last_30d,
            cl3.store_sold_30d,
            cl3.days_of_stock_30d,
            cl3.status_30d,
            sum(cl3.colour_stock_qty) OVER w - cl3.colour_stock_qty AS stock_other_locations,
            sum(cl3.sold_last_30d) OVER w - cl3.sold_last_30d::numeric AS sold_30d_other_locations,
            sum(
                CASE
                    WHEN cl3.status_30d = 'Slow selling, high stock'::text THEN cl3.colour_stock_qty
                    ELSE 0::numeric
                END) OVER w -
                CASE
                    WHEN cl3.status_30d = 'Slow selling, high stock'::text THEN cl3.colour_stock_qty
                    ELSE 0::numeric
                END AS movable_stock_elsewhere
           FROM cl3
          WINDOW w AS (PARTITION BY cl3.pk, cl3.ck)
        ), size_rows AS (
         SELECT 'SIZE'::text AS row_kind,
            s.product_code,
            s.product_description,
            s.brand_name,
            s.supplier_name,
            s.category,
            s.colour,
            s.size,
            s.location,
            NULL::date AS sale_date,
            s.stock_qty,
            0::bigint AS sold_qty,
            c.colour_stock_qty,
            c.product_store_stock_qty,
            c.sold_last_30d,
            c.days_of_stock_30d,
            c.stock_other_locations,
            c.sold_30d_other_locations,
            c.movable_stock_elsewhere,
            c.status_30d
           FROM stock_rows s
             JOIN cl4 c USING (pk, ck, lk)
        ), summary_rows AS (
         SELECT 'SUMMARY'::text AS row_kind,
            c.product_code,
            c.product_description,
            c.brand_name,
            c.supplier_name,
            c.category,
            c.colour,
            'ALL SIZES'::text AS size,
            c.location,
            NULL::date AS sale_date,
            0::numeric(18,3) AS stock_qty,
            0::bigint AS sold_qty,
            c.colour_stock_qty,
            c.product_store_stock_qty,
            c.sold_last_30d,
            c.days_of_stock_30d,
            c.stock_other_locations,
            c.sold_30d_other_locations,
            c.movable_stock_elsewhere,
            c.status_30d
           FROM cl4 c
        ), sales_day_rows AS (
         SELECT 'SALES DAY'::text AS row_kind,
            c.product_code,
            c.product_description,
            c.brand_name,
            c.supplier_name,
            c.category,
            c.colour,
            'ALL SIZES'::text AS size,
            c.location,
            d.sale_date,
            0::numeric(18,3) AS stock_qty,
            d.sold_qty,
            c.colour_stock_qty,
            c.product_store_stock_qty,
            c.sold_last_30d,
            c.days_of_stock_30d,
            c.stock_other_locations,
            c.sold_30d_other_locations,
            c.movable_stock_elsewhere,
            c.status_30d
           FROM sales_daily d
             JOIN cl4 c USING (pk, ck, lk)
        ), all_rows AS (
         SELECT size_rows.row_kind,
            size_rows.product_code,
            size_rows.product_description,
            size_rows.brand_name,
            size_rows.supplier_name,
            size_rows.category,
            size_rows.colour,
            size_rows.size,
            size_rows.location,
            size_rows.sale_date,
            size_rows.stock_qty,
            size_rows.sold_qty,
            size_rows.colour_stock_qty,
            size_rows.product_store_stock_qty,
            size_rows.sold_last_30d,
            size_rows.days_of_stock_30d,
            size_rows.stock_other_locations,
            size_rows.sold_30d_other_locations,
            size_rows.movable_stock_elsewhere,
            size_rows.status_30d
           FROM size_rows
        UNION ALL
         SELECT summary_rows.row_kind,
            summary_rows.product_code,
            summary_rows.product_description,
            summary_rows.brand_name,
            summary_rows.supplier_name,
            summary_rows.category,
            summary_rows.colour,
            summary_rows.size,
            summary_rows.location,
            summary_rows.sale_date,
            summary_rows.stock_qty,
            summary_rows.sold_qty,
            summary_rows.colour_stock_qty,
            summary_rows.product_store_stock_qty,
            summary_rows.sold_last_30d,
            summary_rows.days_of_stock_30d,
            summary_rows.stock_other_locations,
            summary_rows.sold_30d_other_locations,
            summary_rows.movable_stock_elsewhere,
            summary_rows.status_30d
           FROM summary_rows
        UNION ALL
         SELECT sales_day_rows.row_kind,
            sales_day_rows.product_code,
            sales_day_rows.product_description,
            sales_day_rows.brand_name,
            sales_day_rows.supplier_name,
            sales_day_rows.category,
            sales_day_rows.colour,
            sales_day_rows.size,
            sales_day_rows.location,
            sales_day_rows.sale_date,
            sales_day_rows.stock_qty,
            sales_day_rows.sold_qty,
            sales_day_rows.colour_stock_qty,
            sales_day_rows.product_store_stock_qty,
            sales_day_rows.sold_last_30d,
            sales_day_rows.days_of_stock_30d,
            sales_day_rows.stock_other_locations,
            sales_day_rows.sold_30d_other_locations,
            sales_day_rows.movable_stock_elsewhere,
            sales_day_rows.status_30d
           FROM sales_day_rows
        ), ordered AS (
         SELECT r_1.row_kind,
            r_1.product_code,
            r_1.product_description,
            r_1.brand_name,
            r_1.supplier_name,
            r_1.category,
            r_1.colour,
            r_1.size,
            r_1.location,
            r_1.sale_date,
            r_1.stock_qty,
            r_1.sold_qty,
            r_1.colour_stock_qty,
            r_1.product_store_stock_qty,
            r_1.sold_last_30d,
            r_1.days_of_stock_30d,
            r_1.stock_other_locations,
            r_1.sold_30d_other_locations,
            r_1.movable_stock_elsewhere,
            r_1.status_30d,
                CASE
                    WHEN r_1.size = 'ALL SIZES'::text THEN 0::numeric
                    WHEN r_1.size ~ '^[0-9]+(\.[0-9]+)?$'::text THEN r_1.size::numeric
                    WHEN r_1.size ~ '^[0-9]+K$'::text THEN 1000::numeric + replace(r_1.size, 'K'::text, ''::text)::numeric
                    WHEN r_1.size ~ '^[0-9]+/[0-9]+$'::text THEN split_part(r_1.size, '/'::text, 1)::numeric + 0.5
                    WHEN r_1.size = ANY (ARRAY['XXS'::text, 'XS'::text]) THEN 2000::numeric
                    WHEN r_1.size = 'S'::text THEN 2001::numeric
                    WHEN r_1.size = 'M'::text THEN 2002::numeric
                    WHEN r_1.size = 'L'::text THEN 2003::numeric
                    WHEN r_1.size = 'XL'::text THEN 2004::numeric
                    WHEN r_1.size = ANY (ARRAY['XXL'::text, '2XL'::text]) THEN 2005::numeric
                    WHEN r_1.size = ANY (ARRAY['F/S'::text, 'FS'::text]) THEN 3000::numeric
                    ELSE 9999::numeric
                END::numeric(10,1) AS size_order
           FROM all_rows r_1
        )
 SELECT r.row_kind,
    r.product_code,
    r.product_description,
    r.brand_name,
    r.supplier_name,
    r.category,
    r.colour,
    r.size,
    r.size_order,
    dense_rank() OVER (ORDER BY r.product_code, r.colour, r.size_order, r.size) AS row_rank,
    r.location,
    r.sale_date,
    r.stock_qty,
    r.sold_qty,
    r.colour_stock_qty::numeric(18,3) AS colour_stock_qty,
    r.product_store_stock_qty::numeric(18,3) AS product_store_stock_qty,
    r.sold_last_30d,
    r.days_of_stock_30d,
    r.stock_other_locations::numeric(18,3) AS stock_other_locations,
    r.sold_30d_other_locations::bigint AS sold_30d_other_locations,
    r.movable_stock_elsewhere::numeric(18,3) AS movable_stock_elsewhere,
    r.status_30d,
    sd.stock_as_of,
    a.sales_up_to
   FROM ordered r
     CROSS JOIN stock_date sd
     CROSS JOIN anchor a
WITH DATA;
CREATE INDEX ix_mv_location_stock_sales_sale_date ON shinde_shoes.mv_location_stock_sales USING btree (sale_date);
CREATE INDEX ix_mv_location_stock_sales_status ON shinde_shoes.mv_location_stock_sales USING btree (status_30d);
CREATE UNIQUE INDEX ux_mv_location_stock_sales ON shinde_shoes.mv_location_stock_sales USING btree (product_code, colour, size, location, sale_date) NULLS NOT DISTINCT;

-- mv_monthly_product_sales_trend
CREATE MATERIALIZED VIEW shinde_shoes.mv_monthly_product_sales_trend AS
 SELECT date_trunc('month'::text, mv_sales_detail_enriched."Fulldate"::timestamp with time zone)::date AS month_start_date,
    (date_trunc('month'::text, mv_sales_detail_enriched."Fulldate"::timestamp with time zone) + '1 mon'::interval - '1 day'::interval)::date AS month_end_date,
    max(mv_sales_detail_enriched."Fulldate") AS actual_last_sale_date,
    mv_sales_detail_enriched."CalendarYear" AS calendar_year,
    mv_sales_detail_enriched."CalendarMonth" AS calendar_month,
    mv_sales_detail_enriched."CalendarMonthName" AS calendar_month_name,
    mv_sales_detail_enriched."MonthOffset" AS month_offset,
    mv_sales_detail_enriched."locationName" AS location_name,
    mv_sales_detail_enriched."BrandName" AS brand_name,
    mv_sales_detail_enriched."SubCategoryName" AS subcategory_name,
    mv_sales_detail_enriched."CategoryName" AS category_name,
    mv_sales_detail_enriched."ProductCodeName" AS product_code,
    mv_sales_detail_enriched."ProdDescription" AS prod_description,
    sum(mv_sales_detail_enriched."SaleQty") AS qty,
    sum(mv_sales_detail_enriched."NetAmount") AS revenue
   FROM shinde_shoes.mv_sales_detail_enriched
  GROUP BY (date_trunc('month'::text, mv_sales_detail_enriched."Fulldate"::timestamp with time zone)), mv_sales_detail_enriched."CalendarYear", mv_sales_detail_enriched."CalendarMonth", mv_sales_detail_enriched."CalendarMonthName", mv_sales_detail_enriched."MonthOffset", mv_sales_detail_enriched."locationName", mv_sales_detail_enriched."BrandName", mv_sales_detail_enriched."SubCategoryName", mv_sales_detail_enriched."CategoryName", mv_sales_detail_enriched."ProductCodeName", mv_sales_detail_enriched."ProdDescription"
WITH DATA;
CREATE UNIQUE INDEX ux_mv_monthly_product_sales_trend ON shinde_shoes.mv_monthly_product_sales_trend USING btree (month_start_date, location_name, brand_name, subcategory_name, category_name, product_code, prod_description);

-- mv_product_bucket_full_store
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_bucket_full_store AS
 WITH base AS (
         SELECT v."locationName" AS location_name,
            v."SupplierName" AS supplier_name,
            v."ProductCodeName" AS product_code,
            v."SubCategoryName" AS subcategory_name,
            v."CategoryName" AS category_name,
            v."BrandName" AS brand_name,
            min(v."Fulldate") AS first_sale_date,
            max(v."Fulldate") AS last_sale_date,
            sum(v."SaleQty") AS qty_total
           FROM shinde_shoes.mv_sales_detail_enriched v
          GROUP BY v."locationName", v."SupplierName", v."ProductCodeName", v."SubCategoryName", v."CategoryName", v."BrandName"
        ), ordered AS (
         SELECT base.location_name,
            base.supplier_name,
            base.product_code,
            base.subcategory_name,
            base.category_name,
            base.brand_name,
            base.first_sale_date,
            base.last_sale_date,
            base.qty_total,
            sum(base.qty_total) OVER (PARTITION BY base.location_name) AS total_qty,
            sum(base.qty_total) OVER (PARTITION BY base.location_name ORDER BY base.qty_total DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_qty
           FROM base
        )
 SELECT ordered.location_name,
    ordered.supplier_name,
    ordered.product_code,
    ordered.subcategory_name,
    ordered.category_name,
    ordered.brand_name,
    ordered.first_sale_date,
    ordered.last_sale_date,
    ordered.qty_total,
    ordered.total_qty,
    ordered.cumulative_qty,
    ordered.cumulative_qty / NULLIF(ordered.total_qty, 0::numeric) AS cumulative_ratio,
        CASE
            WHEN (ordered.cumulative_qty / NULLIF(ordered.total_qty, 0::numeric)) <= 0.33 THEN 'Top 33%'::text
            WHEN (ordered.cumulative_qty / NULLIF(ordered.total_qty, 0::numeric)) <= 0.66 THEN 'Middle 33%'::text
            ELSE 'Bottom 33%'::text
        END AS bucket_name
   FROM ordered
WITH DATA;
CREATE UNIQUE INDEX ux_mv_product_bucket_full_store ON shinde_shoes.mv_product_bucket_full_store USING btree (location_name, supplier_name, product_code, subcategory_name, category_name, brand_name);

-- mv_product_sales_stock_window
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_window AS
 WITH cur AS (
         SELECT date_trunc('month'::text, max(mv_sales_detail_enriched."Fulldate")::timestamp with time zone)::date AS cur_month
           FROM shinde_shoes.mv_sales_detail_enriched
        ), pmode AS (
         SELECT dp."ProductCodeKey",
            mode() WITHIN GROUP (ORDER BY b."BrandName") AS brand_name,
            mode() WITHIN GROUP (ORDER BY s."SupplierName") AS supplier_name
           FROM shinde_shoes."DimProduct" dp
             LEFT JOIN shinde_shoes."DimBrand" b ON b."BrandKey" = dp."BrandKey"
             LEFT JOIN shinde_shoes."DimSupplier" s ON s."SupplierKey" = dp."SupplierKey"
          GROUP BY dp."ProductCodeKey"
        ), prod AS (
         SELECT pc."ProductCodeName" AS product_code,
            pc."ProdDescription" AS product_description,
            sc."SubCategoryName" AS sub_category,
            cat."CategoryName" AS category,
            pm.brand_name,
            pm.supplier_name
           FROM shinde_shoes."DimProductCode" pc
             JOIN pmode pm ON pm."ProductCodeKey" = pc."ProductCodeKey"
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
             LEFT JOIN shinde_shoes."DimCategory" cat ON cat."CategoryKey" = sc."CategoryKey"
        ), monthly AS (
         SELECT mv_sales_detail_enriched."ProductCodeName" AS product_code,
            date_trunc('month'::text, mv_sales_detail_enriched."Fulldate"::timestamp with time zone)::date AS sale_month,
            sum(mv_sales_detail_enriched."SaleQty") AS qty
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE mv_sales_detail_enriched."ProductCodeName" IS NOT NULL
          GROUP BY mv_sales_detail_enriched."ProductCodeName", (date_trunc('month'::text, mv_sales_detail_enriched."Fulldate"::timestamp with time zone)::date)
        ), stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            sum(v_stock_current.current_qty) AS stock_qty
           FROM shinde_shoes.v_stock_current
          WHERE v_stock_current."ProductCode" IS NOT NULL
          GROUP BY v_stock_current."ProductCode"
        ), offs AS (
         SELECT o.m_off,
            (cur.cur_month - make_interval(months => o.m_off))::date AS month_start,
            (cur.cur_month - make_interval(months => o.m_off + 12))::date AS py_month
           FROM cur,
            generate_series('-1'::integer, 11) o(m_off)
        ), rows_all AS (
         SELECT p.product_code,
            p.product_description,
            p.brand_name,
            p.category,
            p.sub_category,
            p.supplier_name,
            o.m_off,
            o.month_start,
            COALESCE(cy.qty, 0::bigint) AS cy_qty,
            COALESCE(py.qty, 0::bigint) AS py_qty,
                CASE
                    WHEN o.m_off = 0 THEN COALESCE(st.stock_qty, 0::numeric)
                    ELSE 0::numeric
                END AS stock_qty
           FROM prod p
             CROSS JOIN offs o
             LEFT JOIN monthly cy ON cy.product_code::text = p.product_code::text AND cy.sale_month = o.month_start
             LEFT JOIN monthly py ON py.product_code::text = p.product_code::text AND py.sale_month = o.py_month
             LEFT JOIN stock st ON st.product_code::text = p.product_code::text
        )
 SELECT w.months_selected,
    r.product_code,
    r.product_description,
    r.brand_name,
    r.category,
    r.sub_category,
    r.supplier_name,
    r.m_off,
    r.month_start,
    r.cy_qty,
    r.py_qty,
    r.stock_qty
   FROM rows_all r
     JOIN ( VALUES (3), (6), (9), (12)) w(months_selected) ON r.m_off <= (w.months_selected - 1)
  WHERE r.cy_qty <> 0 OR r.py_qty <> 0 OR r.stock_qty <> 0::numeric
WITH DATA;
CREATE UNIQUE INDEX ux_mv_product_sales_stock_window ON shinde_shoes.mv_product_sales_stock_window USING btree (months_selected, product_code, m_off);

-- mv_stock_sales_summary
CREATE MATERIALIZED VIEW shinde_shoes.mv_stock_sales_summary AS
 WITH stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            v_stock_current."Location" AS location,
            max(v_stock_current.stock_as_of) AS stock_as_of,
            sum(v_stock_current.current_qty) AS stock_qty
           FROM shinde_shoes.v_stock_current
          WHERE v_stock_current."ProductCode" IS NOT NULL
          GROUP BY v_stock_current."ProductCode", v_stock_current."Location"
         HAVING sum(v_stock_current.current_qty) > 0::numeric
        ), stock_age AS (
         SELECT pc."ProductCodeName" AS product_code,
            s_1."BranchName" AS location,
            round(sum(s_1."StockDays"::numeric * s_1."Qty") / NULLIF(sum(s_1."Qty"), 0::numeric), 1) AS stock_age_days
           FROM shinde_shoes.stg_stock_2 s_1
             JOIN shinde_shoes."DimProduct" dp ON dp."SKU"::text = s_1."SKU"::text
             JOIN shinde_shoes."DimProductCode" pc ON pc."ProductCodeKey" = dp."ProductCodeKey"
          WHERE s_1.load_id = (( SELECT max(stg_stock_2.load_id) AS max
                   FROM shinde_shoes.stg_stock_2)) AND s_1."Qty" > 0::numeric AND s_1."StockDays" IS NOT NULL
          GROUP BY pc."ProductCodeName", s_1."BranchName"
        ), prod AS (
         SELECT pc."ProductCodeName" AS product_code,
            pc."ProdDescription" AS product_description,
            mode() WITHIN GROUP (ORDER BY b."BrandName") AS brand_name,
            mode() WITHIN GROUP (ORDER BY su."SupplierName") AS supplier_name,
            cat."CategoryName" AS category
           FROM shinde_shoes."DimProductCode" pc
             JOIN shinde_shoes."DimProduct" dp ON dp."ProductCodeKey" = pc."ProductCodeKey"
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
             LEFT JOIN shinde_shoes."DimCategory" cat ON cat."CategoryKey" = sc."CategoryKey"
             LEFT JOIN shinde_shoes."DimBrand" b ON b."BrandKey" = dp."BrandKey"
             LEFT JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = dp."SupplierKey"
          GROUP BY pc."ProductCodeName", pc."ProdDescription", cat."CategoryName"
        ), sold AS (
         SELECT mv_sales_detail_enriched."ProductCodeName" AS product_code,
            sum(mv_sales_detail_enriched."SaleQty") AS sold_qty,
            max(mv_sales_detail_enriched."Fulldate") AS last_sale_date
           FROM shinde_shoes.mv_sales_detail_enriched
          WHERE mv_sales_detail_enriched."SaleQty" > 0 AND mv_sales_detail_enriched."ProductCodeName" IS NOT NULL
          GROUP BY mv_sales_detail_enriched."ProductCodeName"
        ), anchor AS (
         SELECT max(mv_sales_detail_enriched."Fulldate") AS anchor_date
           FROM shinde_shoes.mv_sales_detail_enriched
        ), file_attrs AS (
         SELECT TRIM(BOTH FROM s2."Product") AS product_code,
            max(s2."ProductDesc"::text) AS product_description,
            mode() WITHIN GROUP (ORDER BY s2."Brand") AS brand_name,
            mode() WITHIN GROUP (ORDER BY s2."Supplier") AS supplier_name
           FROM shinde_shoes.stg_stock_2 s2
          WHERE s2.load_id = (( SELECT max(stg_stock_2.load_id) AS max
                   FROM shinde_shoes.stg_stock_2)) AND s2."Product" IS NOT NULL
          GROUP BY (TRIM(BOTH FROM s2."Product"))
        )
 SELECT s.product_code,
    COALESCE(p.product_description, fa.product_description::character varying) AS product_description,
    COALESCE(p.brand_name, fa.brand_name) AS brand_name,
    COALESCE(p.supplier_name, fa.supplier_name) AS supplier_name,
    p.category,
    s.stock_qty,
    sa.stock_age_days,
    COALESCE(so.sold_qty, 0::bigint) AS sold_qty,
    so.last_sale_date,
    a.anchor_date,
    a.anchor_date - so.last_sale_date AS days_since_last_sale,
    s.location,
    s.stock_as_of,
        CASE
            WHEN so.last_sale_date IS NULL THEN 'Dead Stock'::text
            WHEN (a.anchor_date - so.last_sale_date) <= 30 THEN 'Active (0-30 days)'::text
            WHEN (a.anchor_date - so.last_sale_date) <= 90 THEN 'Slow Moving (31-90 days)'::text
            ELSE 'Stagnant (90+ days)'::text
        END AS stock_status
   FROM stock s
     LEFT JOIN prod p ON p.product_code::text = s.product_code::text
     LEFT JOIN file_attrs fa ON fa.product_code = s.product_code::text
     LEFT JOIN stock_age sa ON sa.product_code::text = s.product_code::text AND sa.location::text = s.location::text
     LEFT JOIN sold so ON so.product_code::text = s.product_code::text
     CROSS JOIN anchor a
WITH DATA;
CREATE UNIQUE INDEX ux_mv_stock_sales_summary ON shinde_shoes.mv_stock_sales_summary USING btree (product_code, location);

-- mv_store_top_products_full_trend
CREATE MATERIALIZED VIEW shinde_shoes.mv_store_top_products_full_trend AS
 WITH product_alltime AS (
         SELECT e."locationName" AS location_name,
            e."ProductCodeName" AS product_code,
            e."BrandName" AS brand_name,
            e."CategoryName" AS category_name,
            e."SubCategoryName" AS subcategory_name,
            sum(e."SaleQty") AS qty_total_all_time,
            sum(e."NetAmount") AS netamount_total_all_time
           FROM shinde_shoes.mv_sales_detail_enriched e
          GROUP BY e."locationName", e."ProductCodeName", e."BrandName", e."CategoryName", e."SubCategoryName"
        ), ranked_alltime AS (
         SELECT product_alltime.location_name,
            product_alltime.product_code,
            product_alltime.brand_name,
            product_alltime.category_name,
            product_alltime.subcategory_name,
            product_alltime.qty_total_all_time,
            product_alltime.netamount_total_all_time,
            row_number() OVER (PARTITION BY product_alltime.location_name ORDER BY product_alltime.qty_total_all_time DESC) AS rn
           FROM product_alltime
        ), top_products AS (
         SELECT DISTINCT ranked_alltime.location_name,
            ranked_alltime.product_code
           FROM ranked_alltime
          WHERE ranked_alltime.rn <= 10
        ), quarterly_base AS (
         SELECT e."locationName" AS location_name,
            e."CalendarYear" AS calendar_year,
            e."CalendarQuarter" AS calendar_quarter,
            e."QuarterOffset" AS quarter_offset,
            e."ProductCodeName" AS product_code,
            sum(e."SaleQty") AS qty,
            sum(e."NetAmount") AS netamount
           FROM shinde_shoes.mv_sales_detail_enriched e
          GROUP BY e."locationName", e."CalendarYear", e."CalendarQuarter", e."QuarterOffset", e."ProductCodeName"
        )
 SELECT qb.location_name,
    qb.calendar_year,
    qb.calendar_quarter,
    qb.quarter_offset,
    make_date(qb.calendar_year, (qb.calendar_quarter - 1) * 3 + 1, 1) AS quarter_start_date,
    concat('Q', qb.calendar_quarter, ' ', qb.calendar_year) AS quarter_label,
    qb.product_code,
    pa.brand_name,
    pa.category_name,
    pa.subcategory_name,
    qb.qty,
    qb.netamount,
    pa.qty_total_all_time,
    pa.netamount_total_all_time
   FROM quarterly_base qb
     JOIN top_products tp ON qb.location_name::text = tp.location_name::text AND qb.product_code::text = tp.product_code::text
     JOIN product_alltime pa ON qb.location_name::text = pa.location_name::text AND qb.product_code::text = pa.product_code::text
  ORDER BY qb.location_name, qb.quarter_offset, qb.qty DESC
WITH DATA;
CREATE UNIQUE INDEX ux_mv_store_top_products_full_trend ON shinde_shoes.mv_store_top_products_full_trend USING btree (location_name, calendar_year, calendar_quarter, product_code, brand_name, category_name, subcategory_name);

-- mv_supplier_full_performance
CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_full_performance AS
 WITH supplier_agg AS (
         SELECT e."SupplierName" AS supplier_name,
            sum(e."SaleQty") AS total_qty_all_time,
            sum(e."NetAmount") AS total_amount_all_time
           FROM shinde_shoes.mv_sales_detail_enriched e
          WHERE e."DateKey" > 0 AND e."SaleQty" > 0 AND e."NetAmount" > 0::numeric AND e."SupplierName" IS NOT NULL
          GROUP BY e."SupplierName"
        ), final AS (
         SELECT supplier_agg.supplier_name,
            supplier_agg.total_qty_all_time,
            supplier_agg.total_amount_all_time,
                CASE
                    WHEN supplier_agg.total_qty_all_time > 0 THEN supplier_agg.total_amount_all_time / supplier_agg.total_qty_all_time::numeric
                    ELSE 0::numeric
                END AS avg_selling_price,
            supplier_agg.total_qty_all_time::numeric / NULLIF(sum(supplier_agg.total_qty_all_time) OVER (), 0::numeric) AS qty_contribution_ratio,
            supplier_agg.total_amount_all_time / NULLIF(sum(supplier_agg.total_amount_all_time) OVER (), 0::numeric) AS amount_contribution_ratio,
            rank() OVER (ORDER BY supplier_agg.total_qty_all_time DESC) AS supplier_rank_qty,
            rank() OVER (ORDER BY supplier_agg.total_amount_all_time DESC) AS supplier_rank_amount,
            sum(supplier_agg.total_qty_all_time) OVER (ORDER BY supplier_agg.total_qty_all_time DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) / NULLIF(sum(supplier_agg.total_qty_all_time) OVER (), 0::numeric) AS cumulative_qty_ratio,
            sum(supplier_agg.total_amount_all_time) OVER (ORDER BY supplier_agg.total_amount_all_time DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) / NULLIF(sum(supplier_agg.total_amount_all_time) OVER (), 0::numeric) AS cumulative_amount_ratio
           FROM supplier_agg
        )
 SELECT final.supplier_name,
    final.total_qty_all_time,
    final.total_amount_all_time,
    final.avg_selling_price,
    final.qty_contribution_ratio,
    final.amount_contribution_ratio,
    final.supplier_rank_qty,
    final.supplier_rank_amount,
    final.cumulative_qty_ratio,
    final.cumulative_amount_ratio,
        CASE
            WHEN final.cumulative_qty_ratio <= 0.80 THEN 'A'::text
            WHEN final.cumulative_qty_ratio <= 0.95 THEN 'B'::text
            ELSE 'C'::text
        END AS abc_category_qty,
        CASE
            WHEN final.cumulative_amount_ratio <= 0.80 THEN 'A'::text
            WHEN final.cumulative_amount_ratio <= 0.95 THEN 'B'::text
            ELSE 'C'::text
        END AS abc_category_amount,
        CASE
            WHEN final.cumulative_qty_ratio <= 0.80 THEN 1
            WHEN final.cumulative_qty_ratio <= 0.95 THEN 2
            ELSE 3
        END AS abc_category_qty_order,
        CASE
            WHEN final.cumulative_amount_ratio <= 0.80 THEN 1
            WHEN final.cumulative_amount_ratio <= 0.95 THEN 2
            ELSE 3
        END AS abc_category_amount_order
   FROM final
WITH DATA;
CREATE UNIQUE INDEX ux_mv_supplier_full_performance ON shinde_shoes.mv_supplier_full_performance USING btree (supplier_name);

-- mv_top_sales_vs_stock
CREATE MATERIALIZED VIEW shinde_shoes.mv_top_sales_vs_stock AS
 WITH cur AS (
         SELECT max(mv_sales_detail_enriched."Fulldate") AS anchor_date
           FROM shinde_shoes.mv_sales_detail_enriched
        ), sales AS (
         SELECT e."ProductCodeName" AS product_code,
            sum(e."SaleQty") FILTER (WHERE e."Fulldate" = c_1.anchor_date) AS yesterday_qty,
            sum(e."SaleQty") FILTER (WHERE e."Fulldate" >= date_trunc('week'::text, c_1.anchor_date::timestamp with time zone)::date) AS week_qty,
            sum(e."SaleQty") FILTER (WHERE e."Fulldate" >= date_trunc('month'::text, c_1.anchor_date::timestamp with time zone)::date) AS month_qty
           FROM shinde_shoes.mv_sales_detail_enriched e
             CROSS JOIN cur c_1
          WHERE e."ProductCodeName" IS NOT NULL AND e."Fulldate" >= LEAST(date_trunc('week'::text, c_1.anchor_date::timestamp with time zone), date_trunc('month'::text, c_1.anchor_date::timestamp with time zone))::date AND e."Fulldate" <= c_1.anchor_date
          GROUP BY e."ProductCodeName"
        ), stock AS (
         SELECT v_stock_current."ProductCode" AS product_code,
            sum(v_stock_current.current_qty) AS available_qty
           FROM shinde_shoes.v_stock_current
          WHERE v_stock_current."ProductCode" IS NOT NULL
          GROUP BY v_stock_current."ProductCode"
         HAVING sum(v_stock_current.current_qty) > 0::numeric
        ), prod AS (
         SELECT pc."ProductCodeName" AS product_code,
            pc."ProdDescription" AS product_description,
            mode() WITHIN GROUP (ORDER BY b."BrandName") AS brand_name,
            mode() WITHIN GROUP (ORDER BY su."SupplierName") AS supplier_name,
            cat."CategoryName" AS category
           FROM shinde_shoes."DimProductCode" pc
             JOIN shinde_shoes."DimProduct" dp ON dp."ProductCodeKey" = pc."ProductCodeKey"
             LEFT JOIN shinde_shoes."DimSubCategory" sc ON sc."SubCategoryKey" = pc."SubCategoryKey"
             LEFT JOIN shinde_shoes."DimCategory" cat ON cat."CategoryKey" = sc."CategoryKey"
             LEFT JOIN shinde_shoes."DimBrand" b ON b."BrandKey" = dp."BrandKey"
             LEFT JOIN shinde_shoes."DimSupplier" su ON su."SupplierKey" = dp."SupplierKey"
          GROUP BY pc."ProductCodeName", pc."ProdDescription", cat."CategoryName"
        )
 SELECT p.product_code,
    p.product_description,
    p.brand_name,
    p.supplier_name,
    p.category,
    c.anchor_date,
    COALESCE(s.yesterday_qty, 0::bigint) AS yesterday_qty,
    COALESCE(s.week_qty, 0::bigint) AS week_qty,
    COALESCE(s.month_qty, 0::bigint) AS month_qty,
    COALESCE(st.available_qty, 0::numeric) AS available_qty
   FROM prod p
     CROSS JOIN cur c
     LEFT JOIN sales s ON s.product_code::text = p.product_code::text
     LEFT JOIN stock st ON st.product_code::text = p.product_code::text
  WHERE s.product_code IS NOT NULL OR st.product_code IS NOT NULL
WITH DATA;
CREATE UNIQUE INDEX ux_mv_top_sales_vs_stock ON shinde_shoes.mv_top_sales_vs_stock USING btree (product_code);

-- mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta
CREATE MATERIALIZED VIEW shinde_shoes.mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta AS
 SELECT v."locationName",
    v."CategoryName",
    v."BrandName",
    v."SupplierName",
    v."SalesPersonName",
    'CY'::text AS year_type,
    CURRENT_DATE AS as_of_date,
    sum(v."NetAmount") AS net_amount,
    sum(v."SaleQty") AS quantity
   FROM shinde_shoes.mv_sales_detail_enriched v
  WHERE v."YearOffset" = 0 AND v."DayOffset" <= 0
  GROUP BY v."locationName", v."CategoryName", v."BrandName", v."SupplierName", v."SalesPersonName"
UNION ALL
 SELECT v."locationName",
    v."CategoryName",
    v."BrandName",
    v."SupplierName",
    v."SalesPersonName",
    'PY'::text AS year_type,
    CURRENT_DATE AS as_of_date,
    sum(v."NetAmount") AS net_amount,
    sum(v."SaleQty") AS quantity
   FROM shinde_shoes.mv_sales_detail_enriched v
  WHERE v."YearOffset" = '-1'::integer AND v."DayOffset" <= '-365'::integer
  GROUP BY v."locationName", v."CategoryName", v."BrandName", v."SupplierName", v."SalesPersonName"
WITH DATA;
CREATE UNIQUE INDEX ux_mv_ytd_samedayspy ON shinde_shoes.mv_ytd_samedayspy_month_location_cat_brand_supplier_salesp_neta USING btree (year_type, "locationName", "CategoryName", "BrandName", "SupplierName", "SalesPersonName");

-- mv_customer_summary_v2
CREATE MATERIALIZED VIEW shinde_shoes.mv_customer_summary_v2 AS
 WITH agg AS (
         SELECT cbl.mobileno,
            count(DISTINCT cbl.billno) AS billcount,
            sum(cbl.billnetamount) AS totalamount,
            sum(cbl.billqty) AS totalqty,
            min(cbl.billdate) AS firstbilldate,
            max(cbl.billdate) AS lastbilldate
           FROM shinde_shoes.mv_customer_bill_level_v2 cbl
          WHERE cbl.mobileno <> 'WALK-IN'::text
          GROUP BY cbl.mobileno
        )
 SELECT agg.mobileno,
    agg.billcount,
    agg.totalamount,
    agg.totalqty,
    agg.firstbilldate,
    agg.lastbilldate,
        CASE
            WHEN agg.billcount = 1 THEN '1 Bill'::text
            WHEN agg.billcount = 2 THEN '2 Bills'::text
            WHEN agg.billcount = 3 THEN '3 Bills'::text
            WHEN agg.billcount = 4 THEN '4 Bills'::text
            ELSE '5+ Bills'::text
        END AS billbucket,
        CASE
            WHEN agg.billcount = 1 THEN 1
            WHEN agg.billcount = 2 THEN 2
            WHEN agg.billcount = 3 THEN 3
            WHEN agg.billcount = 4 THEN 4
            ELSE 5
        END AS bucket_sort
   FROM agg
WITH DATA;
CREATE UNIQUE INDEX ux_mv_customer_summary_v2 ON shinde_shoes.mv_customer_summary_v2 USING btree (mobileno);

-- mv_product_kpi_daily_agg
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_kpi_daily_agg AS
 SELECT m.sales_date,
    m."ProductCodeName",
    m."ProdDescription",
    m."SubCategoryName",
    m."CategoryName",
    m."BrandName",
    m."SupplierName",
    sum(m.daily_qty) AS total_qty,
    sum(m.daily_netamount) AS total_netamount
   FROM shinde_shoes.mv_daily_qty_netamount_full m
  GROUP BY m.sales_date, m."ProductCodeName", m."ProdDescription", m."SubCategoryName", m."CategoryName", m."BrandName", m."SupplierName"
WITH DATA;
CREATE UNIQUE INDEX ux_mv_product_kpi_daily_agg ON shinde_shoes.mv_product_kpi_daily_agg USING btree (sales_date, "ProductCodeName", "ProdDescription", "SubCategoryName", "CategoryName", "BrandName", "SupplierName");

-- mv_product_sales_stock_long
CREATE MATERIALIZED VIEW shinde_shoes.mv_product_sales_stock_long AS
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '1. Previous Year'::text AS period_type,
    to_char((mv_product_sales_stock_window.month_start - '1 year'::interval)::date::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.py_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.py_qty <> 0
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '2. Current Year'::text AS period_type,
    to_char(mv_product_sales_stock_window.month_start::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.cy_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.cy_qty <> 0
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '3. Current Stock'::text AS period_type,
    'Stock'::text AS month_label,
    mv_product_sales_stock_window.stock_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.m_off = 0 AND mv_product_sales_stock_window.stock_qty <> 0::numeric
WITH DATA;
CREATE INDEX ix_mv_product_sales_stock_long_months ON shinde_shoes.mv_product_sales_stock_long USING btree (months_selected);
CREATE UNIQUE INDEX ux_mv_product_sales_stock_long ON shinde_shoes.mv_product_sales_stock_long USING btree (months_selected, product_code, period_type, month_label);

-- mv_supplier_monthly_trend_full
CREATE MATERIALIZED VIEW shinde_shoes.mv_supplier_monthly_trend_full AS
 WITH monthly AS (
         SELECT e."SupplierName" AS supplier_name,
            date_trunc('month'::text, e."Fulldate"::timestamp with time zone)::date AS monthdate,
            e."CalendarYear",
            e."CalendarMonth",
            e."CalendarMonthName",
            sum(e."SaleQty") AS monthly_qty,
            sum(e."NetAmount") AS monthly_amount
           FROM shinde_shoes.mv_sales_detail_enriched e
          WHERE e."DateKey" > 0
          GROUP BY e."SupplierName", (date_trunc('month'::text, e."Fulldate"::timestamp with time zone)::date), e."CalendarYear", e."CalendarMonth", e."CalendarMonthName"
        ), with_totals AS (
         SELECT monthly.supplier_name,
            monthly.monthdate,
            monthly."CalendarYear",
            monthly."CalendarMonth",
            monthly."CalendarMonthName",
            monthly.monthly_qty,
            monthly.monthly_amount,
            sum(monthly.monthly_qty) OVER (PARTITION BY monthly.supplier_name) AS total_qty_all_time,
            sum(monthly.monthly_amount) OVER (PARTITION BY monthly.supplier_name) AS total_amount_all_time
           FROM monthly
        )
 SELECT w.supplier_name,
    w.monthdate,
    w."CalendarYear",
    w."CalendarMonth",
    w."CalendarMonthName",
    w.monthly_qty,
    w.monthly_amount,
    w.total_qty_all_time,
    w.total_amount_all_time,
    s.avg_selling_price,
    s.qty_contribution_ratio,
    s.amount_contribution_ratio,
    s.supplier_rank_qty,
    s.supplier_rank_amount,
    s.cumulative_qty_ratio,
    s.cumulative_amount_ratio,
    s.abc_category_qty,
    s.abc_category_amount,
    s.abc_category_qty_order,
    s.abc_category_amount_order
   FROM with_totals w
     LEFT JOIN shinde_shoes.mv_supplier_full_performance s ON w.supplier_name::text = s.supplier_name::text
WITH DATA;
CREATE UNIQUE INDEX ux_mv_supplier_monthly_trend_full ON shinde_shoes.mv_supplier_monthly_trend_full USING btree (supplier_name, monthdate);

-- v_product_sales_stock_long
CREATE VIEW shinde_shoes.v_product_sales_stock_long AS
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '1. Previous Year'::text AS period_type,
    to_char((mv_product_sales_stock_window.month_start - '1 year'::interval)::date::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.py_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.py_qty <> 0
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '2. Current Year'::text AS period_type,
    to_char(mv_product_sales_stock_window.month_start::timestamp with time zone, 'YYYY-MM Mon'::text) AS month_label,
    mv_product_sales_stock_window.cy_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.cy_qty <> 0
UNION ALL
 SELECT mv_product_sales_stock_window.months_selected,
    mv_product_sales_stock_window.product_code,
    mv_product_sales_stock_window.product_description,
    mv_product_sales_stock_window.brand_name,
    mv_product_sales_stock_window.category,
    mv_product_sales_stock_window.sub_category,
    mv_product_sales_stock_window.supplier_name,
    '3. Current Stock'::text AS period_type,
    'Stock'::text AS month_label,
    mv_product_sales_stock_window.stock_qty AS qty
   FROM shinde_shoes.mv_product_sales_stock_window
  WHERE mv_product_sales_stock_window.m_off = 0 AND mv_product_sales_stock_window.stock_qty <> 0::numeric;

COMMENT ON MATERIALIZED VIEW shinde_shoes.mv_location_stock_sales IS 'Stock vs sold by product code + colour + size + store. SIZE rows carry stock_qty, SALES DAY rows carry sold_qty per day, SUMMARY rows carry the status. See db/migrations/072.';

-- 4) mv_sales_detail_enriched_full (no view depends on it)
DROP MATERIALIZED VIEW IF EXISTS shinde_shoes.mv_sales_detail_enriched_full;
CREATE MATERIALIZED VIEW shinde_shoes.mv_sales_detail_enriched_full AS
 SELECT fsd."BillNoKey",
    fsd."BillLineNo",
    fsm."Og_BillNo",
    fsd.row_no,
    fsd."SKUKey",
    fsd."SaleQty",
    fsd."NetAmount",
    fsd."SKUMRP",
    fsd."SKUSELLPRICE",
    fsd."BillDiscount",
    fsd."TotalDiscountAmount",
    fsd."TaxableAmount",
    fsd."TaxRate",
    fsd."TaxAmount",
    fsd."BSaleStatus",
    fsd."DisplayStockDays",
    b.bucket_name AS stock_age_bucket,
    b.bucket_code AS stock_age_bucket_code,
    dd."DateKey",
    dd."Fulldate",
    dd."CalendarYear",
    dd."CalendarQuarter",
    dd."CalendarQuarterName",
    dd."CalendarMonth",
    dd."CalendarMonthName",
    dd."CalendarDay",
    dd."CalendarDayName",
    dd."isWeekend",
    dd."WeekNumber",
    dd."DayOffset",
    dd."MonthOffset",
    dd."QuarterOffset",
    dd."YearOffset",
    dl."LocationKey",
    dl."locationName",
    dp."SKU",
    dp."ProductDesc",
    dp."CategoryDesc",
    dp."MRP",
    dp."SaleRate",
    db."BrandName",
    dsup."SupplierName",
    dsz."SizeName",
    dcol."ColourName",
    dpc."ProductCodeName",
    dpc."ProdDescription",
    dsc."SubCategoryName",
    dc."CategoryName",
    dcu."CustomerKey",
    dcu."MobileNo",
    dcu."Customer",
    dsp."SalesPersonName",
    dp."BrandKey",
    dp."SupplierKey",
    dp."SizeKey",
    dp."ColorKey" AS "ColourKey",
    dp."ProductCodeKey",
    dpc."SubCategoryKey",
    dsc."CategoryKey",
    fsm."SalesPersonFrKey" AS "SalesPersonKey",
    fsm."TimeFrKey" AS "TimeKey",
    dt."Time",
    dsz."SizeRange",
    dcol."ColourCode",
    dsc."SubCategoryCode",
    dc."CategoryCode",
    dcu."GSTIN",
    dp."PurchaseDate",
    fsm."BillNo",
    fsm."BillTime",
    fsm."BILLNetAmount",
    fsm."BILLNetAmountAsIs",
    fsm."NewBillNo",
    fsm."BillComment",
    fsm."BillCounter",
    fsm."BillCreatedBy",
    fsm."BillModifiedBy",
    fsd."LastPurDate",
    fsd.posted_to_stock,
    db."BrandType",
    dsc."SubCategoryType"
   FROM shinde_shoes."FactSalesDetail" fsd
     JOIN shinde_shoes."FactSalesMaster" fsm ON fsd."BillNoKey" = fsm."BillNoKey"
     JOIN shinde_shoes."DimDate" dd ON fsm."DateFrKey" = dd."DateKey"
     JOIN shinde_shoes."DimProduct" dp ON fsd."SKUKey" = dp."SKUKey"
     LEFT JOIN shinde_shoes.dim_stock_age_bucket b ON fsd."DisplayStockDays" >= b.min_days AND (fsd."DisplayStockDays" <= b.max_days OR b.max_days IS NULL)
     LEFT JOIN shinde_shoes."DimLocation" dl ON fsm."LocationFrKey" = dl."LocationKey"
     LEFT JOIN shinde_shoes."DimProductCode" dpc ON dp."ProductCodeKey" = dpc."ProductCodeKey"
     LEFT JOIN shinde_shoes."DimSubCategory" dsc ON dpc."SubCategoryKey" = dsc."SubCategoryKey"
     LEFT JOIN shinde_shoes."DimCategory" dc ON dsc."CategoryKey" = dc."CategoryKey"
     LEFT JOIN shinde_shoes."DimBrand" db ON dp."BrandKey" = db."BrandKey"
     LEFT JOIN shinde_shoes."DimSupplier" dsup ON dp."SupplierKey" = dsup."SupplierKey"
     LEFT JOIN shinde_shoes."DimSize" dsz ON dp."SizeKey" = dsz."SizeKey"
     LEFT JOIN shinde_shoes."DimColour" dcol ON dp."ColorKey" = dcol."ColourKey"
     LEFT JOIN shinde_shoes."DimCustomer" dcu ON fsm."CustomerFrKey" = dcu."CustomerKey"
     LEFT JOIN shinde_shoes."DimSalesPerson" dsp ON fsm."SalesPersonFrKey" = dsp."SalesPersonKey"
     LEFT JOIN shinde_shoes."DimTime" dt ON fsm."TimeFrKey" = dt."TimeKey"
WITH DATA;
CREATE INDEX ix_mvsdef_fulldate ON shinde_shoes.mv_sales_detail_enriched_full USING btree ("Fulldate");
CREATE INDEX ix_mvsdef_location_fulldate ON shinde_shoes.mv_sales_detail_enriched_full USING btree ("LocationKey", "Fulldate");
CREATE INDEX ix_mvsdef_productcode ON shinde_shoes.mv_sales_detail_enriched_full USING btree ("ProductCodeKey");
CREATE INDEX ix_mvsdef_stock_join ON shinde_shoes.mv_sales_detail_enriched_full USING btree ("ProductCodeKey", "ColourKey", "SizeKey", "LocationKey");
CREATE UNIQUE INDEX ux_mv_sales_detail_enriched_full ON shinde_shoes.mv_sales_detail_enriched_full USING btree ("BillNoKey", "BillLineNo");

COMMIT;
