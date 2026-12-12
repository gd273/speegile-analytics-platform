# from datetime import timedelta
# import pandas as pd
# from sqlalchemy import text

# from db_utils import log_load_error


# # ---------------------------------------------------------
# # TENANT: shinde_shoes
# # ---------------------------------------------------------

# # def handle_shinde_shoes(conn, df, tenant_schema, target_table_name, load_id, log_load_error, engine):
# #     """
# #     excel_max_date is now computed internally from BillDate column.
# #     No longer passed as a parameter from upload_excel.
# #     """

# #     # ─────────────────────────────────────────────────────────────
# #     # STEP 0: BillDate processing (moved from upload_excel)
# #     # ─────────────────────────────────────────────────────────────
# #     if 'BillDate' not in df.columns:
# #         raise ValueError("Column 'BillDate' not found in uploaded file.")

# #     print(f"DEBUG [{tenant_schema}]: Processing BillDate column...", flush=True)

# #     # Remove rows with empty/null BillDate
# #     df = df[
# #         df['BillDate'].notna() &
# #         (df['BillDate'].astype(str).str.strip() != '')
# #     ].copy()

# #     # Convert to standard DD-MM-YYYY format
# #     df['BillDate'] = pd.to_datetime(
# #         df['BillDate'], dayfirst=True, errors='coerce'
# #     ).dt.strftime('%d-%m-%Y')
# #     # df['BillDate'] = pd.to_datetime(
# #     #     df['BillDate'], errors='coerce'
# #     # ).dt.strftime('%d-%m-%Y')

# #     # Validate — block upload if any dates are unrecognizable
# #     if df['BillDate'].isna().any():
# #         bad_rows  = df[df['BillDate'].isna()].index.tolist()
# #         error_msg = f"Invalid BillDate in rows: {bad_rows}. Expected format: DD-MM-YYYY."
# #         log_load_error(
# #             conn=conn, load_id=load_id,
# #             error_message=error_msg, row_number=None, column_name='BillDate'
# #         )
# #         raise ValueError(error_msg)

# #     # Compute excel_max_date from the processed BillDate column
# #     excel_max_date = pd.to_datetime(
# #         df['BillDate'], format='%d-%m-%Y'
# #     ).max().date()

# #     print(f"DEBUG [{tenant_schema}]: Excel max date: {excel_max_date}", flush=True)

# #     # ── Process LastPurDate if present (also moved from upload_excel)
# #     if 'LastPurDate' in df.columns:
# #         df['LastPurDate'] = pd.to_datetime(
# #             df['LastPurDate'], dayfirst=True, errors='coerce'
# #         ).dt.strftime('%d-%m-%Y')

# #     # ─────────────────────────────────────────────────────────────
# #     # STEP 1: Location + Date Validation
# #     # ─────────────────────────────────────────────────────────────
# #     if 'LocationName' not in df.columns:
# #         raise ValueError("Column 'LocationName' not found in uploaded file.")

# #     file_locations = (
# #         df['LocationName']
# #         .dropna()
# #         .str.strip()
# #         .unique()
# #         .tolist()
# #     )
# #     file_locations = [loc for loc in file_locations if loc != '']

# #     if not file_locations:
# #         raise ValueError("No valid 'LocationName' found in uploaded file.")

# #     print(f"DEBUG [{tenant_schema}]: File locations: {file_locations}", flush=True)
# #     print(f"DEBUG [{tenant_schema}]: File max BillDate: {excel_max_date}", flush=True)

# #     validation_errors = []

# #     with engine.connect() as val_conn:
# #         for location in file_locations:
# #             print(f"DEBUG [{tenant_schema}]: Querying base tables for location '{location}'...", flush=True)

# #             db_max_date = val_conn.execute(text(f"""
# #                 SELECT MAX(dd."Fulldate")
# #                 FROM "{tenant_schema}"."FactSalesMaster" fsm
# #                 JOIN "{tenant_schema}"."DimDate" dd
# #                     ON fsm."DateFrKey" = dd."DateKey"
# #                 JOIN "{tenant_schema}"."DimLocation" dl
# #                     ON fsm."LocationFrKey" = dl."LocationKey"
# #                 WHERE TRIM(dl."locationName") = :loc
# #             """), {"loc": location}).scalar()

# #             print(f"DEBUG [{tenant_schema}]: DB max date for '{location}': {db_max_date}", flush=True)

# #             if db_max_date is None:
# #                 print(f"DEBUG [{tenant_schema}]: '{location}' is a new location, first upload allowed.", flush=True)
# #                 continue

# #             if hasattr(db_max_date, 'date'):
# #                 db_max_date = db_max_date.date()

# #             if excel_max_date <= db_max_date:
# #                 validation_errors.append(
# #                     f"Location '{location}': file max date "
# #                     f"({excel_max_date.strftime('%d-%m-%Y')}) must be after "
# #                     f"DB max date ({db_max_date.strftime('%d-%m-%Y')})."
# #                 )

# #     if validation_errors:
# #         error_msg = "Upload blocked — " + " | ".join(validation_errors)
# #         print(f"DEBUG [{tenant_schema}]: Validation FAILED → {error_msg}", flush=True)
# #         log_load_error(
# #             conn=conn, load_id=load_id,
# #             error_message=error_msg, row_number=None, column_name='BillDate'
# #         )
# #         raise ValueError(error_msg)

# #     print(f"DEBUG [{tenant_schema}]: Validation PASSED for all locations.", flush=True)

# #     # ─────────────────────────────────────────────────────────────
# #     # STEP 2: Truncate staging table
# #     # ─────────────────────────────────────────────────────────────
# #     print(f"DEBUG [{tenant_schema}]: Truncating staging table...", flush=True)
# #     conn.execute(text(
# #         f'TRUNCATE TABLE "{tenant_schema}"."{target_table_name}" RESTART IDENTITY'
# #     ))
# #     print(f"DEBUG [{tenant_schema}]: Truncate done.", flush=True)

# #     # ─────────────────────────────────────────────────────────────
# #     # STEP 3: Bulk insert
# #     # ─────────────────────────────────────────────────────────────
# #     print(f"DEBUG [{tenant_schema}]: Starting bulk insert ({len(df)} rows)...", flush=True)
# #     df.to_sql(
# #         target_table_name,
# #         con=conn,
# #         schema=tenant_schema,
# #         if_exists='append',
# #         index=False
# #     )
# #     print(f"DEBUG [{tenant_schema}]: Bulk insert done.", flush=True)

# #     # ─────────────────────────────────────────────────────────────
# #     # STEP 4: staging -> dimension tables
# #     # ─────────────────────────────────────────────────────────────
# #     print(f"DEBUG [{tenant_schema}]: Calling sp_batch_insert_dummy_to_stagging_to_dim...", flush=True)
# #     conn.execute(text(
# #         f'CALL "{tenant_schema}".sp_batch_insert_dummy_to_stagging_to_dim(200000, 1, 0)'
# #     ))
# #     print(f"DEBUG [{tenant_schema}]: sp_batch_insert done.", flush=True)

# #     # ─────────────────────────────────────────────────────────────
# #     # STEP 5: Refresh date dimension
# #     # ─────────────────────────────────────────────────────────────
# #     print(f"DEBUG [{tenant_schema}]: Calling refresh_dimdate_offsets({excel_max_date})...", flush=True)
# #     conn.execute(
# #         text(f'CALL "{tenant_schema}".refresh_dimdate_offsets(:max_date)'),
# #         {"max_date": excel_max_date}
# #     )
# #     print(f"DEBUG [{tenant_schema}]: refresh_dimdate done.", flush=True)

# #     # ─────────────────────────────────────────────────────────────
# #     # STEP 6: Rebuild materialized views
# #     # ─────────────────────────────────────────────────────────────
# #     print(f"DEBUG [{tenant_schema}]: Calling refresh_all_mvs()...", flush=True)
# #     conn.execute(text(
# #         f'CALL "{tenant_schema}".refresh_all_mvs()'
# #     ))
# #     print(f"DEBUG [{tenant_schema}]: refresh_all_mvs done.", flush=True)

# #     print(f"DEBUG [{tenant_schema}]: All steps completed successfully.", flush=True)


# # ---------------------------------------------------------
# # TENANT: shinde_shoes
# # ---------------------------------------------------------

# def _parse_billdate_series(s: pd.Series) -> pd.Series:
#     """
#     Parses a date column that can arrive in two different shapes depending
#     on upload file type:
#       - .csv uploads: plain DD-MM-YYYY text, e.g. "07-09-2026"
#       - .xlsx uploads: a real Excel date cell, which pandas (dtype=str)
#         stringifies as "YYYY-MM-DD HH:MM:SS", e.g. "2026-09-08 00:00:00"
#     Applying dayfirst=True to the second shape swaps month/day and produces
#     a wrong date (e.g. Sept 8 becomes Aug 9). This detects which shape each
#     value is in and parses it the right way.
#     """
#     s = s.astype(str).str.strip()
#     iso_like = s.str.match(r'^\d{4}-\d{1,2}-\d{1,2}')
#     out = pd.Series(pd.NaT, index=s.index, dtype='datetime64[ns]')
#     out.loc[iso_like]  = pd.to_datetime(s[iso_like],  errors='coerce')
#     out.loc[~iso_like] = pd.to_datetime(s[~iso_like], dayfirst=True, errors='coerce')
#     return out

# def handle_shinde_shoes(conn, df, tenant_schema, target_table_name, load_id, log_load_error, engine):
#     """
#     excel_max_date is now computed internally from BillDate column.
#     No longer passed as a parameter from upload_excel.
#     """

#     # ─────────────────────────────────────────────────────────────
#     # STEP 0: BillDate processing (moved from upload_excel)
#     # ─────────────────────────────────────────────────────────────
#     if 'BillDate' not in df.columns:
#         raise ValueError("Column 'BillDate' not found in uploaded file.")

#     print(f"DEBUG [{tenant_schema}]: Processing BillDate column...", flush=True)

#     # Remove rows with empty/null BillDate
#     df = df[
#         df['BillDate'].notna() &
#         (df['BillDate'].astype(str).str.strip() != '')
#     ].copy()

#     # Convert to standard DD-MM-YYYY format
#     # df['BillDate'] = pd.to_datetime(
#     #     df['BillDate'], dayfirst=True, errors='coerce'
#     # ).dt.strftime('%d-%m-%Y')
#     # Convert to standard DD-MM-YYYY format New
#     df['BillDate'] = _parse_billdate_series(df['BillDate']).dt.strftime('%d-%m-%Y')

#     # Validate — block upload if any dates are unrecognizable
#     if df['BillDate'].isna().any():
#         bad_rows  = df[df['BillDate'].isna()].index.tolist()
#         error_msg = f"Invalid BillDate in rows: {bad_rows}. Expected format: DD-MM-YYYY."
#         log_load_error(
#             conn=conn, load_id=load_id,
#             error_message=error_msg, row_number=None, column_name='BillDate'
#         )
#         raise ValueError(error_msg)

#     # Compute excel_max_date from the processed BillDate column
#     excel_max_date = pd.to_datetime(
#         df['BillDate'], format='%d-%m-%Y'
#     ).max().date()

#     print(f"DEBUG [{tenant_schema}]: Excel max date: {excel_max_date}", flush=True)

#     # ── Process LastPurDate if present (also moved from upload_excel)
#     # if 'LastPurDate' in df.columns:
#     #     df['LastPurDate'] = pd.to_datetime(
#     #         df['LastPurDate'], dayfirst=True, errors='coerce'
#     #     ).dt.strftime('%d-%m-%Y')

#     # ── Process LastPurDate if present (also moved from upload_excel)
#     if 'LastPurDate' in df.columns:
#         df['LastPurDate'] = _parse_billdate_series(df['LastPurDate']).dt.strftime('%d-%m-%Y')

#     # ─────────────────────────────────────────────────────────────
#     # STEP 1: Location + Date Validation
#     # ─────────────────────────────────────────────────────────────
#     if 'LocationName' not in df.columns:
#         raise ValueError("Column 'LocationName' not found in uploaded file.")

#     file_locations = (
#         df['LocationName']
#         .dropna()
#         .str.strip()
#         .unique()
#         .tolist()
#     )
#     file_locations = [loc for loc in file_locations if loc != '']

#     if not file_locations:
#         raise ValueError("No valid 'LocationName' found in uploaded file.")

#     print(f"DEBUG [{tenant_schema}]: File locations: {file_locations}", flush=True)
#     print(f"DEBUG [{tenant_schema}]: File max BillDate: {excel_max_date}", flush=True)

#     validation_errors = []

#     with engine.connect() as val_conn:
#         for location in file_locations:
#             print(f"DEBUG [{tenant_schema}]: Querying base tables for location '{location}'...", flush=True)

#             db_max_date = val_conn.execute(text(f"""
#                 SELECT MAX(dd."Fulldate")
#                 FROM "{tenant_schema}"."FactSalesMaster" fsm
#                 JOIN "{tenant_schema}"."DimDate" dd
#                     ON fsm."DateFrKey" = dd."DateKey"
#                 JOIN "{tenant_schema}"."DimLocation" dl
#                     ON fsm."LocationFrKey" = dl."LocationKey"
#                 WHERE TRIM(dl."locationName") = :loc
#             """), {"loc": location}).scalar()

#             print(f"DEBUG [{tenant_schema}]: DB max date for '{location}': {db_max_date}", flush=True)

#             if db_max_date is None:
#                 print(f"DEBUG [{tenant_schema}]: '{location}' is a new location, first upload allowed.", flush=True)
#                 continue

#             if hasattr(db_max_date, 'date'):
#                 db_max_date = db_max_date.date()

#             if excel_max_date <= db_max_date:
#                 validation_errors.append(
#                     f"Location '{location}': file max date "
#                     f"({excel_max_date.strftime('%d-%m-%Y')}) must be after "
#                     f"DB max date ({db_max_date.strftime('%d-%m-%Y')})."
#                 )

#     if validation_errors:
#         error_msg = "Upload blocked — " + " | ".join(validation_errors)
#         print(f"DEBUG [{tenant_schema}]: Validation FAILED → {error_msg}", flush=True)
#         log_load_error(
#             conn=conn, load_id=load_id,
#             error_message=error_msg, row_number=None, column_name='BillDate'
#         )
#         raise ValueError(error_msg)

#     print(f"DEBUG [{tenant_schema}]: Validation PASSED for all locations.", flush=True)

#     # ─────────────────────────────────────────────────────────────
#     # STEP 2: Truncate staging table
#     # ─────────────────────────────────────────────────────────────
#     print(f"DEBUG [{tenant_schema}]: Truncating staging table...", flush=True)
#     conn.execute(text(
#         f'TRUNCATE TABLE "{tenant_schema}"."{target_table_name}" RESTART IDENTITY'
#     ))
#     print(f"DEBUG [{tenant_schema}]: Truncate done.", flush=True)

#     # ─────────────────────────────────────────────────────────────
#     # STEP 3: Bulk insert
#     # ─────────────────────────────────────────────────────────────
#     print(f"DEBUG [{tenant_schema}]: Starting bulk insert ({len(df)} rows)...", flush=True)
#     df.to_sql(
#         target_table_name,
#         con=conn,
#         schema=tenant_schema,
#         if_exists='append',
#         index=False
#     )
#     print(f"DEBUG [{tenant_schema}]: Bulk insert done.", flush=True)

#     # ─────────────────────────────────────────────────────────────
#     # STEP 4: staging -> dimension tables
#     # ─────────────────────────────────────────────────────────────
#     print(f"DEBUG [{tenant_schema}]: Calling sp_batch_insert_dummy_to_stagging_to_dim...", flush=True)
#     conn.execute(text(
#         f'CALL "{tenant_schema}".sp_batch_insert_dummy_to_stagging_to_dim(200000, 1, 0)'
#     ))
#     print(f"DEBUG [{tenant_schema}]: sp_batch_insert done.", flush=True)

#     # ─────────────────────────────────────────────────────────────
#     # STEP 5: Refresh date dimension
#     # ─────────────────────────────────────────────────────────────
#     print(f"DEBUG [{tenant_schema}]: Calling refresh_dimdate_offsets({excel_max_date})...", flush=True)
#     conn.execute(
#         text(f'CALL "{tenant_schema}".refresh_dimdate_offsets(:max_date)'),
#         {"max_date": excel_max_date}
#     )
#     print(f"DEBUG [{tenant_schema}]: refresh_dimdate done.", flush=True)

#     # ─────────────────────────────────────────────────────────────
#     # STEP 6: Rebuild materialized views
#     # ─────────────────────────────────────────────────────────────
#     print(f"DEBUG [{tenant_schema}]: Calling refresh_all_mvs()...", flush=True)
#     conn.execute(text(
#         f'CALL "{tenant_schema}".refresh_all_mvs()'
#     ))
#     print(f"DEBUG [{tenant_schema}]: refresh_all_mvs done.", flush=True)

#     print(f"DEBUG [{tenant_schema}]: All steps completed successfully.", flush=True)



# # ---------------------------------------------------------
# # TENANT: shinde_shoes — STOCK file
# # ---------------------------------------------------------

# def handle_shinde_shoes_stock(
#     conn,
#     df,
#     tenant_schema,
#     target_table_name,
#     load_id,
#     log_load_error,
#     filename=None,
#     user_id=None
# ):
#     try:
#         print(
#             f"DEBUG [shinde_shoes]: Starting Inventory staging upload: "
#             f"{filename}",
#             flush=True
#         )

#         # ---------------------------------------------------------
#         # 1. Convert all Inventory Excel data to strings
#         # ---------------------------------------------------------
#         df = df.fillna("").astype(str)

#         # ---------------------------------------------------------
#         # 2. Add load_id
#         # ---------------------------------------------------------
#         df["load_id"] = str(load_id)

#         # ---------------------------------------------------------
#         # 3. Add created_by
#         # ---------------------------------------------------------
#         df["created_by"] = str(user_id) if user_id is not None else ""

#         print(
#             f"DEBUG [shinde_shoes]: Inventory rows: {len(df)}",
#             flush=True
#         )

#         print(
#             f"DEBUG [shinde_shoes]: Inventory columns: "
#             f"{list(df.columns)}",
#             flush=True
#         )

#         # ---------------------------------------------------------
#         # 4. Insert into staging table
#         # ---------------------------------------------------------
#         df.to_sql(
#             target_table_name,
#             con=conn,
#             schema=tenant_schema,
#             if_exists="append",
#             index=False
#         )

#         print(
#             f"DEBUG [shinde_shoes]: Successfully inserted "
#             f"{len(df)} rows into "
#             f"{tenant_schema}.{target_table_name}",
#             flush=True
#         )

#     except Exception as e:

#         print(
#             f"ERROR [shinde_shoes]: Inventory staging failed: {e}",
#             flush=True
#         )

#         log_load_error(
#             conn,
#             load_id,
#             str(e)
#         )

#         raise

    
# # ---------------------------------------------------------
# # TENANT: apparel_store
# # ---------------------------------------------------------
# def handle_apparel_store(conn, df_original, tenant_schema, load_id, log_load_error):

#     df_original = df_original.dropna(how='all')
#     df_original = df_original.where(df_original.notna(), None)

#     insert_rows = []
#     for _, row in df_original.iterrows():
#         if not row.get("Sale ID"):
#             continue
#         insert_rows.append({
#             "sale_id":       row.get("Sale ID"),
#             "location_city": row.get("Location (City)"),
#             "store_name":    row.get("Store Name"),
#             "product":       row.get("Product"),
#             "size":          row.get("Size"),
#             "color":         row.get("Color"),
#             "price_inr":     row.get("Price (INR)"),
#             "quantity_sold": row.get("Quantity Sold"),
#             "date":          row.get("Date"),
#             "sales_rep":     row.get("Sales Rep"),
#             "load_id":       load_id,
#         })

#     if insert_rows:
#         conn.execute(
#             text("""
#                 INSERT INTO apparel_sales.t_apparel_sales (
#                     sale_id,
#                     "location_(city)",
#                     store_name,
#                     product,
#                     size,
#                     color,
#                     "price_(inr)",
#                     quantity_sold,
#                     date,
#                     sales_rep,
#                     load_id
#                 ) VALUES (
#                     :sale_id, :location_city, :store_name, :product,
#                     :size, :color, :price_inr, :quantity_sold,
#                     :date, :sales_rep, :load_id
#                 )
#             """),
#             insert_rows
#         )
#         print(f"DEBUG [{tenant_schema}]: Inserted {len(insert_rows)} rows", flush=True)
#     else:
#         print(f"DEBUG [{tenant_schema}]: No rows to insert.", flush=True)


# # ---------------------------------------------------------
# # TENANT: sales_data (your new client)
# # ---------------------------------------------------------

# def handle_client_orders(conn, df, tenant_schema, target_table_name, load_id, log_load_error):
#     import re
#     from datetime import datetime

#     df.columns = [str(c).strip().lower() for c in df.columns]
#     df = df.where(df.notna(), None)

#     if "date" not in df.columns:
#         raise Exception("❌ date column missing in Excel")

#     def parse_date_dd_mm_yyyy(val):
#         """
#         Python equivalent of shinde_shoes.parse_date_dd_mm_yyyy() SQL function.
        
#         Logic:
#           1. If None or blank  → return None
#           2. If already a datetime/Timestamp (Excel date cell) → reformat to DD-MM-YYYY string first
#           3. Normalize separators (/ → -)
#           4. Parse strictly as DD-MM-YYYY
#           5. On any error → return None with a warning (mirrors SQL EXCEPTION WHEN others)
#         """
#         if val is None:
#             return None

#         try:
#             # Step 1: If Excel gave us a datetime object, convert to DD-MM-YYYY string
#             # This mirrors how the SQL function receives text after your staging insert
#             if isinstance(val, pd.Timestamp):
#                 if pd.isnull(val):
#                     return None
#                 val = val.strftime("%d-%m-%Y")   # e.g. "01-04-2025"
            
#             val_str = str(val).strip()
            
#             if not val_str or val_str.lower() in ('nan', 'nat', 'none'):
#                 return None

#             # Step 2: Normalize separators (/ → -), mirrors: replace(trim(p_date_text), '/', '-')
#             val_str = val_str.replace('/', '-')

#             # Step 3: If datetime string came as "2025-04-01 00:00:00" from dtype=str read,
#             # extract date part and reformat to DD-MM-YYYY
#             if re.match(r'^\d{4}-\d{2}-\d{2}', val_str):
#                 # Parse ISO format and reformat to DD-MM-YYYY
#                 val_str = datetime.strptime(val_str[:10], "%Y-%m-%d").strftime("%d-%m-%Y")

#             # Step 4: Parse strictly as DD-MM-YYYY, mirrors: to_date(p_date_text, 'DD-MM-YYYY')
#             return datetime.strptime(val_str, "%d-%m-%Y").date()

#         except Exception as e:
#             # Mirrors: RAISE WARNING 'Unrecognized date format: %', p_date_text; RETURN NULL;
#             print(f"⚠️  parse_date_dd_mm_yyyy: Unrecognized date format '{val}' → NULL", flush=True)
#             return None

#     def clean_numeric(val, cast_type):
#         """Handles messy values like '1 +1', '2+1', '190.00'"""
#         if val is None:
#             return None
#         val_str = str(val).strip()
#         if val_str == '' or val_str.lower() == 'nan':
#             return None
#         try:
#             if re.fullmatch(r'[\d\s\+\-\.]+', val_str):
#                 return cast_type(eval(val_str))  # safe: only digits and basic operators
#             return cast_type(val_str)
#         except Exception:
#             return None

#     # Apply parse_date_dd_mm_yyyy to every value in the date column
#     df["date"] = df["date"].apply(parse_date_dd_mm_yyyy)

#     insert_data = []
#     for _, row in df.iterrows():
#         insert_data.append({
#             "date":             row.get("date"),
#             "invoice_no":       row.get("invoice_no") or row.get("invoice no"),
#             "customer_details": row.get("customer_details") or row.get("customer details"),
#             "pincode":          row.get("pincode"),
#             "order_id":         row.get("order_id") or row.get("order id"),
#             "delhivery":        row.get("delhivery"),
#             "item_shipped":     row.get("item_shipped") or row.get("item shipped"),
#             "qnty":             clean_numeric(row.get("qnty"), int),
#             "amount":           clean_numeric(row.get("amount"), float),
#             "load_id":          load_id,
#         })

#     # Filter out completely empty rows
#     insert_data = [
#         r for r in insert_data
#         if any([r.get("invoice_no"), r.get("order_id"), r.get("amount")])
#     ]

#     if not insert_data:
#         print(f"DEBUG [{tenant_schema}]: No valid rows to insert.", flush=True)
#         return

#     conn.execute(
#         text(f"""
#             INSERT INTO "{tenant_schema}"."{target_table_name}" (
#                 date, invoice_no, customer_details, pincode,
#                 order_id, delhivery, item_shipped, qnty, amount, load_id
#             ) VALUES (
#                 :date, :invoice_no, :customer_details, :pincode,
#                 :order_id, :delhivery, :item_shipped, :qnty, :amount, :load_id
#             )
#         """),
#         insert_data
#     )
#     print(f"✅ Inserted {len(insert_data)} rows into {tenant_schema}.{target_table_name}", flush=True)


# # ---------------------------------------------------------
# # Add new tenants below, following the same pattern:
# #
# # def handle_new_tenant(conn, df, tenant_schema, load_id, ...):
# #     conn.execute(text(f'CALL "{tenant_schema}".your_procedure()'))
# # ---------------------------------------------------------



# # ---------------------------------------------------------
# # TENANT: tally_data (your new client)
# # ---------------------------------------------------------

# # ---------------------------------------------------------
# # TENANT: sales_vouchers (Tally Export)
# # Exact columns: Date, Particulars, Buyer, Buyer Address,
# #   Voucher Type, Voucher No., Quantity, Rate, Value,
# #   Gross Total, Sales A/C, Discount on Sales, CGST@, SGST@, Round Off
# # ---------------------------------------------------------
# def handle_tally_sales(conn, df_original, tenant_schema, target_table_name, load_id, log_load_error):
#     import re
#     from datetime import datetime
#     import pandas as pd

#     # Step 1: Normalize column names (strip whitespace only, keep original case)
#     df = df_original.copy()
#     df.columns = [str(c).strip() for c in df.columns]
#     df = df.where(df.notna(), None)


#     print(f"DEBUG [{tenant_schema}]: Columns after normalization: {df.columns.tolist()}", flush=True)
    
#     if "Date" not in df.columns:
#         raise Exception("❌ 'Date' column missing in Excel")

#     # ── Helpers ────────────────────────────────────────────

#     def parse_date(val):
#         if val is None:
#             return None
#         try:
#             if isinstance(val, pd.Timestamp):
#                 return None if pd.isnull(val) else val.date()
#             val_str = str(val).strip().replace('/', '-')
#             if not val_str or val_str.lower() in ('nan', 'nat', 'none'):
#                 return None
#             # Tally exports as "2025-04-01 00:00:00" when read as str
#             if re.match(r'^\d{4}-\d{2}-\d{2}', val_str):
#                 return datetime.strptime(val_str[:10], "%Y-%m-%d").date()
#             return datetime.strptime(val_str, "%d-%m-%Y").date()
#         except Exception:
#             print(f"⚠️  parse_date: Unrecognized format '{val}' → NULL", flush=True)
#             return None

#     def clean_numeric(val, cast_type=float):
#         if val is None:
#             return None
#         val_str = str(val).strip().replace(',', '')
#         if val_str == '' or val_str.lower() in ('nan', 'none'):
#             return None
#         try:
#             return cast_type(val_str)
#         except Exception:
#             return None

#     def extract_mobile_numbers(address_str):
#         """Extract up to 2 mobile/phone numbers from Buyer Address string."""
#         if not address_str:
#             return None, None
#         # Match patterns like: 09867395993, 9226290517, 0250 2500748
#         numbers = re.findall(r'\b(?:\d[\d\s]{8,12}\d)\b', str(address_str))
#         # Clean spaces inside numbers
#         numbers = [re.sub(r'\s+', '', n) for n in numbers]
#         mobile_1 = numbers[0] if len(numbers) > 0 else None
#         mobile_2 = numbers[1] if len(numbers) > 1 else None
#         return mobile_1, mobile_2

#     def extract_pin(address_str):
#         """Extract 6-digit PIN code from Buyer Address string."""
#         if not address_str:
#             return None
#         match = re.search(r'\b(\d{6})\b', str(address_str))
#         return match.group(1) if match else None

#     def extract_city_state(address_str):
#         """
#         Extract city and state from Buyer Address.
#         Tally format: '..., City-PINCODE. State. @, ...'
#         Example: 'Mumbai-400 004. Maharashtra. @'
#         """
#         if not address_str:
#             return None, None
#         # Pattern: word(s) followed by dash + pincode, then state before '@'
#         city_match = re.search(r',\s*([A-Za-z\s\(\)]+?)-\d{6}', str(address_str))
#         city = city_match.group(1).strip() if city_match else None

#         # State typically appears after the PIN and before '@'
#         state_match = re.search(r'\d{3}\s*\d{3}\.?\s+([A-Za-z\s]+?)\.?\s*@', str(address_str))
#         state = state_match.group(1).strip() if state_match else None

#         return city, state

#     # Step 2: Parse date column
#     df["Date"] = df["Date"].apply(parse_date)

#     # Step 3: Build insert rows
#     insert_data = []
#     for _, row in df.iterrows():

#         address       = row.get("Buyer Address")
#         mobile_1, mobile_2 = extract_mobile_numbers(address)
#         pin           = extract_pin(address)
#         city, state   = extract_city_state(address)

#         insert_data.append({
#             # ── Core fields (exact Excel column names as keys) ──
#             "date":               row.get("Date"),
#             "particulars":        row.get("Particulars"),
#             "buyer_name":         row.get("Buyer"),
#             "buyer_address":      address,

#             # ── Parsed from Buyer Address ───────────────────────
#             "buyer_city":         city,
#             "buyer_state":        state,
#             "buyer_pin":          pin,
#             "buyer_mobile_1":     mobile_1,
#             "buyer_mobile_2":     mobile_2,

#             # ── Voucher fields ──────────────────────────────────
#             "voucher_type":       row.get("Voucher Type"),
#             "voucher_no":         row.get("Voucher No."),        # exact: "Voucher No."

#             # ── Item fields ─────────────────────────────────────
#             "quantity":           clean_numeric(row.get("Quantity"), int),
#             "rate":               clean_numeric(row.get("Rate"), float),
#             "value":              clean_numeric(row.get("Value"), float),

#             # ── Financial fields (plain numbers, no Dr/Cr in file) ──
#             "gross_total":        clean_numeric(row.get("Gross Total"), float),
#             "sales_ac":           clean_numeric(row.get("Sales A/C"), float),
#             "discount_on_sales":  clean_numeric(row.get("Discount on Sales"), float),
#             "cgst_amount":        clean_numeric(row.get("CGST@"), float),      # exact: "CGST@"
#             "sgst_amount":        clean_numeric(row.get("SGST@"), float),      # exact: "SGST@"
#             "round_off":          clean_numeric(row.get("Round Off"), float),

#             "load_id":            load_id,
#         })

#     # Step 4: Filter out completely empty rows
#     insert_data = [
#         r for r in insert_data
#         if any([r.get("voucher_no"), r.get("buyer_name"), r.get("date")])
#     ]

#     if not insert_data:
#         print(f"DEBUG [{tenant_schema}]: No valid rows to insert.", flush=True)
#         return

#     # Step 5: Insert into DB
#     conn.execute(
#         text(f"""
#             INSERT INTO "{tenant_schema}"."{target_table_name}" (
#                 date, particulars,
#                 buyer_name, buyer_address,
#                 buyer_city, buyer_state, buyer_pin,
#                 buyer_mobile_1, buyer_mobile_2,
#                 voucher_type, voucher_no,
#                 quantity, rate, value,
#                 gross_total, sales_ac,
#                 discount_on_sales,
#                 cgst_amount, sgst_amount,
#                 round_off, load_id
#             ) VALUES (
#                 :date, :particulars,
#                 :buyer_name, :buyer_address,
#                 :buyer_city, :buyer_state, :buyer_pin,
#                 :buyer_mobile_1, :buyer_mobile_2,
#                 :voucher_type, :voucher_no,
#                 :quantity, :rate, :value,
#                 :gross_total, :sales_ac,
#                 :discount_on_sales,
#                 :cgst_amount, :sgst_amount,
#                 :round_off, :load_id
#             )
#         """),
#         insert_data
#     )
#     print(f"✅ Inserted {len(insert_data)} rows into {tenant_schema}.{target_table_name}", flush=True)



# # ---------------------------------------------------------
# # TENANT: tally_data2 (your new client)
# # ---------------------------------------------------------

# def handle_tally_sales_v2(conn, df_original, tenant_schema, target_table_name, load_id, log_load_error):
#     import re
#     import pandas as pd
#     from datetime import datetime
#     from sqlalchemy import text

#     df = df_original.copy()
#     df.columns = [str(c).strip() for c in df.columns]
#     df = df.where(pd.notna(df), None)

#     print(f"DEBUG Columns: {df.columns.tolist()}", flush=True)

#     # ── Date parser ───────────────────────────────────────────
#     def parse_date(val):
#         if val is None:
#             return None
#         try:
#             if isinstance(val, pd.Timestamp):
#                 return None if pd.isnull(val) else val.date()
#             val_str = str(val).strip().replace('/', '-')
#             if not val_str or val_str.lower() in ('nan', 'nat', 'none'):
#                 return None
#             # Tally exports as "2025-04-01 00:00:00" when read as str
#             if re.match(r'^\d{4}-\d{2}-\d{2}', val_str):
#                 return datetime.strptime(val_str[:10], "%Y-%m-%d").date()
#             return datetime.strptime(val_str, "%d-%m-%Y").date()
#         except Exception:
#             print(f"⚠️  parse_date: Unrecognized format '{val}' → NULL", flush=True)
#             return None

#     # ── Address parsers ───────────────────────────────────────
#     def extract_pincode(address):
#         if not address:
#             return None
#         match = re.search(r'\b\d{6}\b', str(address))
#         return match.group(0) if match else None

#     def extract_phones(address):
#         if not address:
#             return None, None
#         numbers = re.findall(r'\b\d{10}\b', str(address))
#         return (
#             numbers[0] if len(numbers) > 0 else None,
#             numbers[1] if len(numbers) > 1 else None
#         )

#     def extract_state(address):
#         if not address:
#             return None
#         match = re.search(r'\d{6}\s*,?\s*([A-Za-z ]+)', str(address))
#         return match.group(1).strip() if match else None

#     # ── Build insert rows ─────────────────────────────────────
#     insert_data = []
#     for _, row in df.iterrows():
#         address = row.get("Buyer Address")
#         phone1, phone2 = extract_phones(address)

#         insert_data.append({
#             "date":              parse_date(row.get("Date")),
#             "particulars":       row.get("Particulars"),
#             "buyer":             row.get("Buyer"),
#             "buyer_address":     address,
#             "voucher_type":      row.get("Voucher Type"),
#             "voucher_no":        row.get("Voucher No."),
#             "order_no_date":     row.get("Order No. & Date"),
#             "terms_payment":     row.get("Terms of Payment"),
#             "other_references":  row.get("Other References"),
#             "terms_delivery":    row.get("Terms of Delivery"),
#             "quantity":          row.get("Quantity"),
#             "rate":              row.get("Rate"),
#             "value":             row.get("Value"),
#             "gross_total":       row.get("Gross Total"),
#             "gst_sales":         row.get("GST SALES"),
#             "cgst_6":            row.get("Output CGST @ 6%"),
#             "sgst_6":            row.get("Output SGST @ 6%"),
#             "rounded_off":       row.get("Rounded Off"),
#             "transport_charges": row.get("Transportation & Forwarding Charges"),
#             "igst_18":           row.get("Output IGST @ 18%"),
#             "shipping_charges":  row.get("Shipping Charges"),
#             "igst_12":           row.get("Output IGST @ 12%"),
#             "cgst_2_5":          row.get("Output CGST @ 2.5%"),
#             "sgst_2_5":          row.get("Output SGST @ 2.5%"),
#             "igst_5":            row.get("Output IGST @ 5%"),
#             "cost_of_sales":     row.get("Cost of Sales"),
#             "gross_profit":      row.get("Gross Profit"),
#             "gp_percent":        row.get("GP %"),
#             "buyer_pincode":     extract_pincode(address),
#             "buyer_state":       extract_state(address),
#             "buyer_phone_1":     phone1,
#             "buyer_phone_2":     phone2,
#             "load_id":           load_id,
#         })

#     # Drop rows with no meaningful data
#     insert_data = [
#         r for r in insert_data
#         if any([r.get("buyer"), r.get("voucher_no"), r.get("date")])
#     ]

#     if not insert_data:
#         print("DEBUG: No valid rows to insert", flush=True)
#         return

#     conn.execute(
#         text(f"""
#             INSERT INTO "{tenant_schema}"."{target_table_name}" (
#                 "Date", "Particulars", "Buyer", "Buyer Address",
#                 "Voucher Type", "Voucher No.", "Order No. & Date",
#                 "Terms of Payment", "Other References", "Terms of Delivery",
#                 "Quantity", "Rate", "Value", "Gross Total",
#                 "GST SALES", "Output CGST @ 6%", "Output SGST @ 6%",
#                 "Rounded Off", "Transportation & Forwarding Charges",
#                 "Output IGST @ 18%", "Shipping Charges",
#                 "Output IGST @ 12%", "Output CGST @ 2.5%",
#                 "Output SGST @ 2.5%", "Output IGST @ 5%",
#                 "Cost of Sales", "Gross Profit", "GP %",
#                 buyer_pincode, buyer_state, buyer_phone_1, buyer_phone_2,
#                 load_id
#             ) VALUES (
#                 :date, :particulars, :buyer, :buyer_address,
#                 :voucher_type, :voucher_no, :order_no_date,
#                 :terms_payment, :other_references, :terms_delivery,
#                 :quantity, :rate, :value, :gross_total,
#                 :gst_sales, :cgst_6, :sgst_6,
#                 :rounded_off, :transport_charges,
#                 :igst_18, :shipping_charges,
#                 :igst_12, :cgst_2_5,
#                 :sgst_2_5, :igst_5,
#                 :cost_of_sales, :gross_profit, :gp_percent,
#                 :buyer_pincode, :buyer_state, :buyer_phone_1, :buyer_phone_2,
#                 :load_id
#             )
#         """),
#         insert_data
#     )

#     print(f"DEBUG: Inserted {len(insert_data)} rows into {tenant_schema}.{target_table_name}", flush=True)


# # ----------------------------------------------------------------------------------------
# #  New Accres Invoices Data
# # ----------------------------------------------------------------------------------------

# def handle_accrec(conn, df, tenant_schema, target_table_name, load_id, log_load_error):
#     """
#     Handler for AccRec (Accounts Receivable) invoice files.
#     Source: Tally / manual export — Tab or CSV separated.

#     Expected columns (exact names from export):
#         Invoice No./Txn No., Date, Parent Party, Party Name,
#         Category, GSTIN, Party Address, PINCODE, CITY, STATE,
#         Party Phone No., Total Amount, Item Name, Description,
#         Quantity, Unit, UnitPrice, Discount, Tax Percent, Tax, Amount
#     """
#     import re
#     from datetime import datetime

#     # ─────────────────────────────────────────────────────────────
#     #  STEP 1: Validate required columns
#     # ─────────────────────────────────────────────────────────────
#     REQUIRED_COLS = ["Invoice No./Txn No.", "Date", "Party Name", "Amount"]
#     missing = [c for c in REQUIRED_COLS if c not in df.columns]
#     if missing:
#         raise ValueError(
#             f"Missing required columns in uploaded file: {missing}. "
#             f"Found columns: {list(df.columns)}"
#         )

#     print(f"DEBUG [{tenant_schema}]: AccRec file — {len(df)} rows", flush=True)
#     print(f"DEBUG [{tenant_schema}]: Columns: {list(df.columns)}", flush=True)

#     # ─────────────────────────────────────────────────────────────
#     #  STEP 2: Column rename map → clean DB column names
#     # ─────────────────────────────────────────────────────────────
#     COLUMN_MAP = {
#         "Invoice No./Txn No.": "invoice_no",
#         "Date":                "invoice_date",
#         "Parent Party":        "parent_party",
#         "Party Name":          "party_name",
#         "Category":            "category",
#         "GSTIN":               "gstin",
#         "Party Address":       "party_address",
#         "PINCODE":             "pincode",
#         "CITY":                "city",
#         "STATE":               "state",
#         "Party Phone No.":     "party_phone",
#         "Total Amount":        "total_amount",
#         "Item Name":           "item_name",
#         "Description":         "description",
#         "Quantity":            "quantity",
#         "Unit":                "unit",
#         "UnitPrice":           "unit_price",
#         "Discount":            "discount",
#         "Tax Percent":         "tax_percent",
#         "Tax":                 "tax",
#         "Amount":              "amount",
#         "Product Category":    "product_category",      # ← ADD
#         "Product Sub Category": "product_subcategory",   # ← ADD
#     }

#     # Rename only columns that exist in the file
#     existing_map = {k: v for k, v in COLUMN_MAP.items() if k in df.columns}
#     df = df.rename(columns=existing_map)

#     # ─────────────────────────────────────────────────────────────
#     #  STEP 3: Clean nullish strings
#     # ─────────────────────────────────────────────────────────────
#     df = df.replace(
#         {'nan': None, 'NaT': None, 'None': None, '<NA>': None, '': None}
#     )
#     # Strip whitespace from all string columns
#     for col in df.select_dtypes(include='object').columns:
#         df[col] = df[col].str.strip()
#     # Re-replace empty strings after strip
#     df = df.replace({'': None})

#     # ─────────────────────────────────────────────────────────────
#     #  STEP 4: Explicit type conversions
#     # ─────────────────────────────────────────────────────────────

#     # ── Date: DD/MM/YYYY → Python date ───────────────────────────
#     if "invoice_date" in df.columns:
#         df["invoice_date"] = pd.to_datetime(
#             df["invoice_date"], dayfirst=True, errors="coerce"
#         ).dt.date

#     # ── Amount column: remove commas, spaces, ₹ symbol ───────────
#     def clean_amount(val):
#         """'  17,500 '  →  17500.0"""
#         if val is None:
#             return None
#         cleaned = re.sub(r'[₹,\s]', '', str(val))
#         try:
#             return float(cleaned) if cleaned else None
#         except ValueError:
#             return None

#     NUMERIC_COLS = [
#         "total_amount", "unit_price", "discount",
#         "tax_percent", "tax", "amount"
#     ]
#     for col in NUMERIC_COLS:
#         if col in df.columns:
#             df[col] = df[col].apply(clean_amount)

#     # ── Quantity: numeric ─────────────────────────────────────────
#     if "quantity" in df.columns:
#         df["quantity"] = pd.to_numeric(df["quantity"], errors="coerce")

#     # ── PINCODE and phone: keep as text, no formatting ────────────
#     for col in ["pincode", "party_phone"]:
#         if col in df.columns:
#             df[col] = df[col].astype(str).replace('nan', None)

#         # ── product_category and product_subcategory ──────────────────
#     for col in ["product_category", "product_subcategory"]:   # ← ADD
#         if col in df.columns:                                  # ← ADD
#             df[col] = df[col].astype(str)                      # ← ADD
#             df[col] = df[col].replace('nan', None)             # ← ADD
#             df[col] = df[col].str[:200]                        # ← ADD        

#     print(
#         f"DEBUG [{tenant_schema}]: Types after conversion: "
#         f"{ {c: str(df[c].dtype) for c in df.columns} }",
#         flush=True
#     )

#     # ─────────────────────────────────────────────────────────────
#     #  STEP 5: Add system columns
#     # ─────────────────────────────────────────────────────────────
#     df["load_id"] = load_id
#     df["row_no"]  = range(1, len(df) + 1)

#     # ─────────────────────────────────────────────────────────────
#     #  STEP 6: Keep only columns that exist in the DB table
#     # ─────────────────────────────────────────────────────────────
#     table_columns = conn.execute(text("""
#         SELECT column_name
#         FROM information_schema.columns
#         WHERE table_schema = :schema
#           AND table_name   = :table
#     """), {
#         "schema": tenant_schema,
#         "table":  target_table_name
#     }).scalars().all()

#     # Drop columns not in DB, keep all DB columns that exist in df
#     df = df[[col for col in df.columns if col in table_columns]]

#     print(
#         f"DEBUG [{tenant_schema}]: Final columns for insert: {list(df.columns)}",
#         flush=True
#     )

#     # ─────────────────────────────────────────────────────────────
#     #  STEP 7: Insert (append — no truncate, each upload adds rows)
#     # ─────────────────────────────────────────────────────────────
#     print(
#         f"DEBUG [{tenant_schema}]: Inserting {len(df)} invoice rows...",
#         flush=True
#     )
#     df.to_sql(
#         target_table_name,
#         con=conn,
#         schema=tenant_schema,
#         if_exists="append",
#         index=False,
#     )
#     print(
#         f"DEBUG [{tenant_schema}]: AccRec insert done. load_id={load_id}",
#         flush=True
#     )    




from datetime import timedelta
import pandas as pd
from sqlalchemy import text

from db_utils import log_load_error


# ---------------------------------------------------------
# TENANT: shinde_shoes — SALES file
# ---------------------------------------------------------

def _parse_billdate_series(s: pd.Series) -> pd.Series:
    """
    Parses a date column that can arrive in two different shapes depending
    on upload file type:
      - .csv uploads: plain DD-MM-YYYY text, e.g. "07-09-2026"
      - .xlsx uploads: a real Excel date cell, which pandas (dtype=str)
        stringifies as "YYYY-MM-DD HH:MM:SS", e.g. "2026-09-08 00:00:00"
    Applying dayfirst=True to the second shape swaps month/day and produces
    a wrong date (e.g. Sept 8 becomes Aug 9). This detects which shape each
    value is in and parses it the right way.
    """
    s = s.astype(str).str.strip()
    iso_like = s.str.match(r'^\d{4}-\d{1,2}-\d{1,2}')
    out = pd.Series(pd.NaT, index=s.index, dtype='datetime64[ns]')
    out.loc[iso_like]  = pd.to_datetime(s[iso_like],  errors='coerce')
    out.loc[~iso_like] = pd.to_datetime(s[~iso_like], dayfirst=True, errors='coerce')
    return out

# Handles a Shinde Shoes SALES file (the biggest and most important upload).
# How it works: 1) cleans the BillDate column and finds the newest date in the file, 2) puts the rows into the staging table,
# 3) runs the database procedure sp_load_sales_set to move them into the sales tables, 4) runs sp_backup_sales_load to keep a copy,
# 5) updates the report date offsets (refresh_dimdate_offsets). Any error stops the upload and it is rolled back.
# Used by: _process_upload_background() in app.py when tenant = shinde_shoes and file type = sales.
def handle_shinde_shoes(conn, df, tenant_schema, target_table_name, load_id, log_load_error, engine,
                        progress=None):
    """
    excel_max_date is now computed internally from BillDate column.
    No longer passed as a parameter from upload_excel.
    progress(step) reports the current step to the upload popup (see app.py UPLOAD_STEPS).
    """
    report = progress or (lambda step: None)
    report('CheckingDates')

    # ─────────────────────────────────────────────────────────────
    # STEP 0: BillDate processing (moved from upload_excel)
    # ─────────────────────────────────────────────────────────────
    if 'BillDate' not in df.columns:
        raise ValueError("Column 'BillDate' not found in uploaded file.")

    print(f"DEBUG [{tenant_schema}]: Processing BillDate column...", flush=True)

    df = df[
        df['BillDate'].notna() &
        (df['BillDate'].astype(str).str.strip() != '')
    ].copy()

    df['BillDate'] = _parse_billdate_series(df['BillDate']).dt.strftime('%d-%m-%Y')

    if df['BillDate'].isna().any():
        bad_rows  = df[df['BillDate'].isna()].index.tolist()
        error_msg = f"Invalid BillDate in rows: {bad_rows}. Expected format: DD-MM-YYYY."
        log_load_error(
            conn=conn, load_id=load_id,
            error_message=error_msg, row_number=None, column_name='BillDate'
        )
        raise ValueError(error_msg)

    excel_max_date = pd.to_datetime(
        df['BillDate'], format='%d-%m-%Y'
    ).max().date()

    print(f"DEBUG [{tenant_schema}]: Excel max date: {excel_max_date}", flush=True)

    if 'LastPurDate' in df.columns:
        df['LastPurDate'] = _parse_billdate_series(df['LastPurDate']).dt.strftime('%d-%m-%Y')

    # ─────────────────────────────────────────────────────────────
    # STEP 1: Location + Date Validation
    # ─────────────────────────────────────────────────────────────
    if 'LocationName' not in df.columns:
        raise ValueError("Column 'LocationName' not found in uploaded file.")

    file_locations = (
        df['LocationName']
        .dropna()
        .str.strip()
        .unique()
        .tolist()
    )
    file_locations = [loc for loc in file_locations if loc != '']

    if not file_locations:
        raise ValueError("No valid 'LocationName' found in uploaded file.")

    print(f"DEBUG [{tenant_schema}]: File locations: {file_locations}", flush=True)
    print(f"DEBUG [{tenant_schema}]: File max BillDate: {excel_max_date}", flush=True)

    validation_errors = []

    with engine.connect() as val_conn:
        for location in file_locations:
            print(f"DEBUG [{tenant_schema}]: Querying base tables for location '{location}'...", flush=True)

            db_max_date = val_conn.execute(text(f"""
                SELECT MAX(dd."Fulldate")
                FROM "{tenant_schema}"."FactSalesMaster" fsm
                JOIN "{tenant_schema}"."DimDate" dd
                    ON fsm."DateFrKey" = dd."DateKey"
                JOIN "{tenant_schema}"."DimLocation" dl
                    ON fsm."LocationFrKey" = dl."LocationKey"
                WHERE TRIM(dl."locationName") = :loc
            """), {"loc": location}).scalar()

            print(f"DEBUG [{tenant_schema}]: DB max date for '{location}': {db_max_date}", flush=True)

            if db_max_date is None:
                print(f"DEBUG [{tenant_schema}]: '{location}' is a new location, first upload allowed.", flush=True)
                continue

            if hasattr(db_max_date, 'date'):
                db_max_date = db_max_date.date()

            if excel_max_date <= db_max_date:
                validation_errors.append(
                    f"Location '{location}': file max date "
                    f"({excel_max_date.strftime('%d-%m-%Y')}) must be after "
                    f"DB max date ({db_max_date.strftime('%d-%m-%Y')})."
                )

    if validation_errors:
        error_msg = "Upload blocked — " + " | ".join(validation_errors)
        print(f"DEBUG [{tenant_schema}]: Validation FAILED → {error_msg}", flush=True)
        log_load_error(
            conn=conn, load_id=load_id,
            error_message=error_msg, row_number=None, column_name='BillDate'
        )
        raise ValueError(error_msg)

    print(f"DEBUG [{tenant_schema}]: Validation PASSED for all locations.", flush=True)

    # ─────────────────────────────────────────────────────────────
    # STEP 2: Truncate staging table
    # ─────────────────────────────────────────────────────────────
    report('LoadingRows')
    print(f"DEBUG [{tenant_schema}]: Truncating staging table...", flush=True)
    conn.execute(text(
        f'TRUNCATE TABLE "{tenant_schema}"."{target_table_name}" RESTART IDENTITY'
    ))
    print(f"DEBUG [{tenant_schema}]: Truncate done.", flush=True)

    # ─────────────────────────────────────────────────────────────
    # STEP 3: Bulk insert
    # ─────────────────────────────────────────────────────────────
    print(f"DEBUG [{tenant_schema}]: Starting bulk insert ({len(df)} rows)...", flush=True)
    df.to_sql(
        target_table_name,
        con=conn,
        schema=tenant_schema,
        if_exists='append',
        index=False
    )
    print(f"DEBUG [{tenant_schema}]: Bulk insert done.", flush=True)

    # ─────────────────────────────────────────────────────────────
    # STEP 4: staging -> dimensions, FactSalesMaster, FactSalesDetail.
    # sp_load_sales_set() does this with one statement per table
    # (db/migrations/004_set_based_sales_load.sql). It replaces the
    # row-by-row sp_batch_insert_dummy_to_stagging_to_dim(200000, 1, 0),
    # which is kept in the database as a fallback. It stops with a clear
    # message on a bad row instead of skipping it silently.
    # ─────────────────────────────────────────────────────────────
    report('SavingSales')
    print(f"DEBUG [{tenant_schema}]: Calling sp_load_sales_set...", flush=True)
    conn.execute(text(
        f'CALL "{tenant_schema}".sp_load_sales_set()'
    ))
    print(f"DEBUG [{tenant_schema}]: sp_load_sales_set done.", flush=True)

    # Save a copy of stg-2 in backup_stg_2_sales, tagged with this load_id
    # (db/migrations/089_sales_backup_load_id.sql). Same transaction as the load:
    # if the backup fails, the whole sales load is rolled back.
    print(f"DEBUG [{tenant_schema}]: Calling sp_backup_sales_load({load_id})...", flush=True)
    conn.execute(
        text(f'CALL "{tenant_schema}".sp_backup_sales_load(:load_id)'),
        {"load_id": load_id}
    )
    print(f"DEBUG [{tenant_schema}]: sp_backup_sales_load done.", flush=True)

    # ─────────────────────────────────────────────────────────────
    # STEP 5: Refresh date dimension
    # ─────────────────────────────────────────────────────────────
    report('UpdatingDates')
    print(f"DEBUG [{tenant_schema}]: Calling refresh_dimdate_offsets({excel_max_date})...", flush=True)
    conn.execute(
        text(f'CALL "{tenant_schema}".refresh_dimdate_offsets(:max_date)'),
        {"max_date": excel_max_date}
    )
    print(f"DEBUG [{tenant_schema}]: refresh_dimdate done.", flush=True)

    # ─────────────────────────────────────────────────────────────
    # STEP 6: Materialized views are NOT refreshed here any more.
    # Refreshing inside the upload transaction locked every view until
    # commit, which froze dashboards. app.py now calls refresh_all_mvs()
    # after the data is committed (see refresh_views_after_commit).
    # ─────────────────────────────────────────────────────────────

    # ─────────────────────────────────────────────────────────────
    # Sales no longer updates stock. Stock only changes when a stock file is
    # uploaded (it overwrites the qty of the products in the file), and purchases
    # are stored by bill date without touching stock. The old step 7
    # (sp_process_upload(NULL, 'sales') -> sp_process_sales_stock_impact) was removed.
    # ─────────────────────────────────────────────────────────────
    print(f"DEBUG [{tenant_schema}]: All steps completed successfully.", flush=True)


# ---------------------------------------------------------
# TENANT: shinde_shoes — STOCK / INVENTORY file
# ---------------------------------------------------------

def _check_one_brand_supplier_per_product(df, max_listed=50):
    """Raise ValueError naming every Product that has more than one Brand or Supplier in the stock file."""
    needed = ["Product", "Brand", "Supplier"]
    missing = [c for c in needed if c not in df.columns]
    if missing:
        raise ValueError(f"Stock file is missing required column(s): {', '.join(missing)}.")

    work = df[needed].apply(lambda col: col.astype(str).str.strip())
    work = work[work["Product"] != ""]

    problems = []
    for column in ("Brand", "Supplier"):
        # Blank values are not counted as a second value; case differences are not errors.
        values = work[work[column] != ""].assign(_key=lambda d: d[column].str.upper())
        distinct = values.groupby("Product")["_key"].nunique()
        for product in distinct[distinct > 1].index:
            names = sorted(values.loc[values["Product"] == product, column].unique())
            problems.append((product, column, names))

    if not problems:
        return

    problems.sort(key=lambda p: (p[0], p[1]))
    listed = [f"{product} ({column}s: {', '.join(names)})" for product, column, names in problems[:max_listed]]
    more = f" ... and {len(problems) - max_listed} more" if len(problems) > max_listed else ""
    raise ValueError(
        "File rejected: each Product must have only one Brand and one Supplier. "
        f"{len(problems)} problem(s) found: " + "; ".join(listed) + more
    )


STOCK_DEFAULT_BILLDATE = "2025-01-01"   # used when a stock row has no BillDate (shown to users as 01-01-2025)


def find_brand_supplier_conflicts(df):
    """Return [(product, column, names)] for every Product with more than one Brand or Supplier.

    Raises ValueError if Product / Brand / Supplier columns are missing.
    """
    needed = ["Product", "Brand", "Supplier"]
    missing = [c for c in needed if c not in df.columns]
    if missing:
        raise ValueError(f"Stock file is missing required column(s): {', '.join(missing)}.")

    work = df[needed].apply(lambda col: col.fillna("").astype(str).str.strip())
    work = work[work["Product"] != ""]

    problems = []
    for column in ("Brand", "Supplier"):
        # Blank values are not counted as a second value; case differences are not errors.
        values = work[work[column] != ""].assign(_key=lambda d: d[column].str.upper())
        distinct = values.groupby("Product")["_key"].nunique()
        for product in distinct[distinct > 1].index:
            names = sorted(values.loc[values["Product"] == product, column].unique())
            problems.append((product, column, names))

    problems.sort(key=lambda p: (p[0], p[1]))
    return problems


def count_blank_billdate(df):
    """Number of rows with a blank BillDate (all rows if the column is missing)."""
    if "BillDate" not in df.columns:
        return len(df)
    return int((df["BillDate"].fillna("").astype(str).str.strip() == "").sum())


def fill_blank_billdate(df, default=STOCK_DEFAULT_BILLDATE):
    """Set blank BillDate cells to the default date; adds the column if the file has none."""
    if "BillDate" not in df.columns:
        df["BillDate"] = default
        return df
    blank = df["BillDate"].fillna("").astype(str).str.strip() == ""
    df.loc[blank, "BillDate"] = default
    return df


# Handles a Shinde Shoes STOCK (inventory) file.
# How it works: turns everything into text, skips products that have more than one brand/supplier (the user already chose Proceed),
# fills blank BillDate, puts the rows into the staging table, then runs the database procedure sp_process_upload with the stock date.
# Used by: _process_upload_background() in app.py when tenant = shinde_shoes and file type = inventory.
def handle_shinde_shoes_stock(
    conn,
    df,
    tenant_schema,
    target_table_name,
    load_id,
    log_load_error,
    filename=None,
    user_id=None,
    progress=None,
    stock_as_of=None
):
    # progress(step) reports the current step to the upload popup (see app.py UPLOAD_STEPS).
    report = progress or (lambda step: None)
    try:
        print(
            f"DEBUG [shinde_shoes]: Starting Inventory staging upload: "
            f"{filename}",
            flush=True
        )

        if stock_as_of is None:
            raise ValueError("Stock date (stock_as_of) is required for a stock file.")

        # ---------------------------------------------------------
        # 1. Convert all Inventory Excel data to strings
        # ---------------------------------------------------------
        df = df.fillna("").astype(str)

        # ---------------------------------------------------------
        # 1b. One product = one brand + one supplier.
        # upload_excel() already asked the user (Proceed / Reject) when the
        # file has products with several brands or suppliers. Reaching this
        # point means the user chose Proceed: those products' rows are left
        # out so the database check never sees them; the rest of the file loads.
        # ---------------------------------------------------------
        conflicts = find_brand_supplier_conflicts(df)
        if conflicts:
            bad_products = {product for product, _col, _names in conflicts}
            keep = ~df["Product"].str.strip().isin(bad_products)
            print(
                f"DEBUG [shinde_shoes]: Skipping {int((~keep).sum())} row(s) of "
                f"{len(bad_products)} product(s) with several brands/suppliers",
                flush=True
            )
            df = df[keep].reset_index(drop=True)
            if df.empty:
                raise ValueError("No rows left to load after skipping products with several brands or suppliers.")

        # ---------------------------------------------------------
        # 1c. Blank BillDate -> 01-01-2025
        # ---------------------------------------------------------
        fill_blank_billdate(df)

        # ---------------------------------------------------------
        # 2. Add load_id
        # ---------------------------------------------------------
        df["load_id"] = str(load_id)

        # ---------------------------------------------------------
        # 3. Add created_by
        # ---------------------------------------------------------
        df["created_by"] = str(user_id) if user_id is not None else ""

        print(
            f"DEBUG [shinde_shoes]: Inventory rows: {len(df)}",
            flush=True
        )

        print(
            f"DEBUG [shinde_shoes]: Inventory columns: "
            f"{list(df.columns)}",
            flush=True
        )

        # ---------------------------------------------------------
        # 4. Insert into staging table
        # ---------------------------------------------------------
        report('LoadingRows')
        df.to_sql(
            target_table_name,
            con=conn,
            schema=tenant_schema,
            if_exists="append",
            index=False
        )

        print(
            f"DEBUG [shinde_shoes]: Successfully inserted "
            f"{len(df)} rows into "
            f"{tenant_schema}.{target_table_name}",
            flush=True
        )

        # ---------------------------------------------------------
        # 5. (NEW) Validate -> Process, via the single dispatcher.
        # Previously this staging insert was the LAST step run
        # automatically — sp_validate_stock_load(load_id) and
        # sp_process_stock_load(load_id) had to be called by hand.
        # ---------------------------------------------------------
        report('SavingStockCount')
        print(
            f"DEBUG [shinde_shoes]: Calling sp_process_upload("
            f"load_id={load_id}, 'inventory')...",
            flush=True
        )
        conn.execute(
            text(f'CALL "{tenant_schema}".sp_process_upload(:load_id, :file_type, :stock_as_of)'),
            {"load_id": load_id, "file_type": "inventory", "stock_as_of": stock_as_of}
        )
        print(f"DEBUG [shinde_shoes]: sp_process_upload(inventory) done.", flush=True)

    except Exception as e:

        print(
            f"ERROR [shinde_shoes]: Inventory staging failed: {e}",
            flush=True
        )

        log_load_error(
            conn,
            load_id,
            str(e)
        )

        raise


# ---------------------------------------------------------
# TENANT: shinde_shoes — PURCHASE file  (NEW)
# ---------------------------------------------------------

# Handles a Shinde Shoes PURCHASE file.
# How it works: empties the staging table, loads this file's rows into it, then runs sp_process_upload which checks the file date, SKUs and duplicates and saves the purchases by bill date.
# Purchases do not change stock; stock changes only when a stock file is uploaded.
# Used by: _process_upload_background() in app.py when tenant = shinde_shoes and file type = purchase.
def handle_shinde_shoes_purchase(conn, df, tenant_schema, target_table_name, load_id, log_load_error,
                                 progress=None):
    """
    Purchase's staging/processing is load_id-scoped end to end:
        stg_purchase_1 (this upload's raw rows, load_id tagged)
          -> sp_process_upload(load_id, 'purchase'):
               sp_check_file_date        (file name must carry a date newer than the last purchase file)
               sp_check_sku_format, sp_check_purchase_duplicates
               sp_validate_purchase_load -> stg_purchase_2 (validated, accumulates across loads)
               sp_process_purchase_load  -> purchase_fact_detail (one row per bill line, by bill date)

    Purchases are only stored by date for analysis (view v_purchase_daily). They do NOT
    change stock: stock changes only when a stock file is uploaded (migrations 031-034).
    """
    # progress(step) reports the current step to the upload popup (see app.py UPLOAD_STEPS).
    report = progress or (lambda step: None)
    try:
        print(f"DEBUG [shinde_shoes]: Starting Purchase staging upload (load_id={load_id})", flush=True)
        report('LoadingRows')

        # Transient raw buffer — holds only this upload's rows, same
        # pattern as Sales' "stg-1". stg_purchase_2 (populated by
        # sp_validate_purchase_load below) is what actually accumulates
        # history across loads, keyed by (load_id, row_no).
        conn.execute(text(
            f'TRUNCATE TABLE "{tenant_schema}"."{target_table_name}" RESTART IDENTITY'
        ))
        print(f"DEBUG [shinde_shoes]: Truncated {target_table_name}.", flush=True)

        df.to_sql(
            target_table_name,
            con=conn,
            schema=tenant_schema,
            if_exists="append",
            index=False
        )
        print(
            f"DEBUG [shinde_shoes]: Inserted {len(df)} rows into "
            f"{tenant_schema}.{target_table_name}.",
            flush=True
        )

        report('SavingPurchases')
        print(
            f"DEBUG [shinde_shoes]: Calling sp_process_upload("
            f"load_id={load_id}, 'purchase')...",
            flush=True
        )
        conn.execute(
            text(f'CALL "{tenant_schema}".sp_process_upload(:load_id, :file_type)'),
            {"load_id": load_id, "file_type": "purchase"}
        )
        print(f"DEBUG [shinde_shoes]: sp_process_upload(purchase) done.", flush=True)

    except Exception as e:
        print(f"ERROR [shinde_shoes]: Purchase staging/processing failed: {e}", flush=True)
        log_load_error(conn, load_id, str(e))
        raise


# ---------------------------------------------------------
# TENANT: shinde_shoes — SALES RETURN file
# File name prefix: shindeshoes_salesreturn (public.tenants, migration 095).
# Flow (app.py upload_excel + _process_upload_background):
#   1. preflight_shinde_shoes_sales_return(): before anything is saved
#        a. validate_sales_return_df()          any problem rejects the whole file
#        b. check_sales_return_date_order()     per store, only dates after the last loaded return date
#        c. find_unmatched_sales_return_bills() sale bill (SaleBillNo1 + SaleBillDate1 + store) must exist
#           in sales; unmatched bills are shown to the user, who chooses Proceed or Reject
#   2. handle_shinde_shoes_sales_return(): stages the file and calls sp_load_sales_return_set (migration 097),
#      which loads only the matched rows, then sp_backup_sales_return_load.
# Tables: migration 095. Match function: 096. Load procedures: 097.
# ---------------------------------------------------------
import json
import re

# Columns the file must have (the sale link and the bill, date, store, product, qty and amount).
RETURN_REQUIRED_COLUMNS = ["BillNo", "BillDate", "SKU", "SaleBillNo1", "SaleBillDate1",
                           "LocationName", "TotalQty", "NetAmount"]
# These must be filled on every row.
RETURN_NOT_BLANK_COLUMNS = RETURN_REQUIRED_COLUMNS
RETURN_DATE_COLUMNS      = ["BillDate", "SaleBillDate1"]          # always needed
RETURN_OPTIONAL_DATES    = ["SaleBillDate", "LastPurDate"]        # checked when filled
# Types of the staging table "stg-return-1" (migration 095): a bad value would fail the insert.
RETURN_INT_COLUMNS = ["BillNo", "SaleBillNo1", "Qty", "PackQty", "TotalQty", "DisplayStockDays", "MobileNo"]
RETURN_NUM_COLUMNS = ["Composite", "MRP", "SaleRate", "ProductDiscountPer", "ProductDiscountAmount", "Rate",
                      "Amount", "BillDiscount", "RateAfterDiscount", "TotalDiscountAmount", "TaxableAmount",
                      "TaxRate", "TaxAmount", "NetAmount", "SalesMan1Points", "SalesMan2Points",
                      "SubCategoryCommission1", "SubCategoryCommission2", "CessAmount", "BillAmount"]
RETURN_TIME_RE = re.compile(r'^\d{1,2}:\d{2}(:\d{2})?\s*(am|pm)?$', re.IGNORECASE)


def read_sales_return_df(file_bytes, file_ext):
    """The sales return file as text, the way _process_upload_background reads it: every sheet is parsed,
    the last non-empty one is used (csv has one). Column names are trimmed, empty rows dropped."""
    import io
    if file_ext == 'xlsx':
        xls = pd.ExcelFile(io.BytesIO(file_bytes), engine='openpyxl')
        frames = [xls.parse(s, dtype=str) for s in xls.sheet_names]
    elif file_ext == 'csv':
        frames = [pd.read_csv(io.BytesIO(file_bytes), dtype=str, encoding='utf-8-sig')]
    else:
        raise ValueError("Unsupported file format")

    frames = [f for f in frames if not f.empty]
    if not frames:
        raise ValueError("Uploaded file contains no data rows.")
    df = frames[-1]
    df.columns = [str(c).strip() for c in df.columns]
    df = df.dropna(how='all').reset_index(drop=True)
    if df.empty:
        raise ValueError("Uploaded file contains no data rows.")
    return df


def validate_sales_return_df(df):
    """Checks every row. Returns a list of problems, each
        {"column": ..., "issue": ..., "rows": [every row number], "count": number of rows}.
    Row numbers count the data rows of the file (the first data row is 1, the header is not counted),
    the same numbering the load procedure uses. An empty list means the file is fine."""
    missing = [c for c in RETURN_REQUIRED_COLUMNS if c not in df.columns]
    if missing:
        return [{"column": c, "issue": "column is missing from the file", "rows": [], "count": 0}
                for c in missing]

    problems = []

    # Returns a column as clean text (blank for empty cells, spaces removed). Used by the checks below.
    def text_of(col):
        return df[col].fillna('').astype(str).str.strip()

    # Records a problem: the column, what is wrong, and which row numbers have it. Used by validate_sales_return_df.
    def add(col, mask, issue):
        rows = (mask[mask].index + 1).tolist()
        if rows:
            # Every row is sent: the screen shows the first few, the Export button writes them all.
            problems.append({"column": col, "issue": issue, "rows": rows, "count": len(rows)})

    for col in RETURN_NOT_BLANK_COLUMNS:
        add(col, text_of(col) == '', "is empty")

    for col in RETURN_DATE_COLUMNS + [c for c in RETURN_OPTIONAL_DATES if c in df.columns]:
        blank = text_of(col) == ''
        bad = ~blank & _parse_billdate_series(df[col]).isna()
        add(col, bad, "is not a valid date (expected DD-MM-YYYY)")

    for col in RETURN_INT_COLUMNS:
        if col in df.columns:
            v = text_of(col)
            add(col, (v != '') & ~v.str.fullmatch(r'-?\d+'), "must be a whole number")

    for col in RETURN_NUM_COLUMNS:
        if col in df.columns:
            v = text_of(col)
            add(col, (v != '') & ~v.str.fullmatch(r'-?\d+(\.\d+)?'), "must be a number")

    sku = text_of("SKU")
    add("SKU", (sku != '') & ~sku.str.fullmatch(r'\d{12}'),
        "must be 12 digits (in Excel, format the SKU column as Text)")

    if "Time" in df.columns:
        t = text_of("Time")
        add("Time", (t != '') & ~t.apply(lambda x: bool(RETURN_TIME_RE.match(x))),
            "is not a valid time (for example 3:24 PM)")

    return problems


def check_sales_return_date_order(conn, tenant_schema, df):
    """Same rule as the sales upload, per store: only dates after the last return date already loaded for
    that store are accepted. (Returns up to the 6th are loaded: the 7th and later are fine, the 5th or 6th
    is not.) A store with no returns yet accepts any date. Returns a list of messages, empty when fine."""
    d = pd.DataFrame({
        "date":  _parse_billdate_series(df["BillDate"]),
        "store": df["LocationName"].fillna('').astype(str).str.strip(),
    }).dropna(subset=["date"])

    messages = []
    for store, grp in d.groupby("store"):
        if store == '':
            continue
        file_min = grp["date"].min().date()
        db_max = conn.execute(text(f"""
            SELECT MAX(dd."Fulldate")
            FROM "{tenant_schema}"."FactSalesReturnMaster" m
            JOIN "{tenant_schema}"."DimDate"     dd ON dd."DateKey"     = m."DateFrKey"
            JOIN "{tenant_schema}"."DimLocation" dl ON dl."LocationKey" = m."LocationFrKey"
            WHERE TRIM(dl."locationName") = :loc
        """), {"loc": store}).scalar()
        if db_max is None:
            continue
        if hasattr(db_max, "date"):
            db_max = db_max.date()
        if file_min <= db_max:
            messages.append(
                f"Location '{store}': the file has returns dated {file_min:%d-%m-%Y}, but returns are "
                f"already loaded up to {db_max:%d-%m-%Y}. Only dates after {db_max:%d-%m-%Y} are accepted."
            )
    return messages


def check_sales_return_sales_loaded(conn, tenant_schema, df):
    """The sales for the return dates must already be loaded. Per store, sales have to be loaded up to at
    least the latest return date in the file (a file with returns of the 5th needs that store's sales up to
    the 5th or later). It checks "loaded up to", not "has a sale on that exact day": a store can have a day
    without any sale. Returns a list of messages, empty when fine."""
    d = pd.DataFrame({
        "date":  _parse_billdate_series(df["BillDate"]),
        "store": df["LocationName"].fillna('').astype(str).str.strip(),
    }).dropna(subset=["date"])

    messages = []
    for store, grp in d.groupby("store"):
        if store == '':
            continue
        file_max = grp["date"].max().date()
        sales_max = conn.execute(text(f"""
            SELECT MAX(dd."Fulldate")
            FROM "{tenant_schema}"."FactSalesMaster" m
            JOIN "{tenant_schema}"."DimDate"     dd ON dd."DateKey"     = m."DateFrKey"
            JOIN "{tenant_schema}"."DimLocation" dl ON dl."LocationKey" = m."LocationFrKey"
            WHERE TRIM(dl."locationName") = :loc
        """), {"loc": store}).scalar()
        if sales_max is None:
            messages.append(
                f"Location '{store}': no sales are loaded for this location yet, but the file has returns "
                f"dated up to {file_max:%d-%m-%Y}. Upload the sales first."
            )
            continue
        if hasattr(sales_max, "date"):
            sales_max = sales_max.date()
        if file_max > sales_max:
            messages.append(
                f"Location '{store}': the file has returns dated up to {file_max:%d-%m-%Y}, but sales are "
                f"loaded only up to {sales_max:%d-%m-%Y}. Upload the sales up to {file_max:%d-%m-%Y} first."
            )
    return messages


def find_unmatched_sales_return_bills(conn, tenant_schema, df):
    """Looks each return up in the sales data (fn_match_sales_return_bills, migration 096): the original
    sale is found by SaleBillNo1 + SaleBillDate1 + store. Read-only.
    Returns {"rows_total", "rows_matched", "bills_total", "bills_matched",
             "unmatched_bills": [{return_bill_no, return_date, sale_bill_no, sale_bill_date, store}, ...]}
    where a bill is one return bill (store + date + BillNo)."""
    d = pd.DataFrame({
        "return_bill_no": df["BillNo"].fillna('').astype(str).str.strip().astype(int),
        "return_date":    _parse_billdate_series(df["BillDate"]).dt.date,
        "sale_bill_no":   df["SaleBillNo1"].fillna('').astype(str).str.strip().astype(int),
        "sale_date":      _parse_billdate_series(df["SaleBillDate1"]).dt.date,
        "store":          df["LocationName"].fillna('').astype(str).str.strip(),
    })

    pairs = d[["sale_bill_no", "sale_date", "store"]].drop_duplicates()
    payload = [{"sale_bill_no": int(r.sale_bill_no), "sale_bill_date": r.sale_date.isoformat(), "store": r.store}
               for r in pairs.itertuples(index=False)]
    found = conn.execute(text(f"""
        SELECT sale_bill_no, sale_bill_date, store, sale_bill_key
        FROM   "{tenant_schema}".fn_match_sales_return_bills(CAST(:j AS jsonb))
    """), {"j": json.dumps(payload)}).all()
    matched = {(int(r[0]), r[1], r[2]) for r in found if r[3] is not None}

    d["matched"] = [(a, b, c) in matched for a, b, c in zip(d["sale_bill_no"], d["sale_date"], d["store"])]

    # The sale link is per line (migration 098): one return bill can hold lines bought on different sale
    # bills. A "bill" here is one return bill + the sale bill it points to, so a return bill with two sales
    # counts twice and each sale that is not found is listed on its own.
    bills = d.drop_duplicates(subset=["store", "return_date", "return_bill_no", "sale_bill_no", "sale_date"])
    unmatched = bills[~bills["matched"]]
    return {
        "rows_total":    int(len(d)),
        "rows_matched":  int(d["matched"].sum()),
        "bills_total":   int(len(bills)),
        "bills_matched": int(bills["matched"].sum()),
        "unmatched_bills": [
            {"return_bill_no": int(r.return_bill_no),
             "return_date":    r.return_date.strftime('%d-%m-%Y'),
             "sale_bill_no":   int(r.sale_bill_no),
             "sale_bill_date": r.sale_date.strftime('%d-%m-%Y'),
             "store":          r.store}
            for r in unmatched.itertuples(index=False)
        ],
    }


def preflight_shinde_shoes_sales_return(file_bytes, file_ext, tenant_schema, engine):
    """Everything that is checked before a sales return upload is queued. Nothing is saved.
    Returns one of
        {"problems": [...]}      the file has problems (validate_sales_return_df): reject it
        {"date_errors": [...]}   a store's dates are not after its last loaded return date: reject it
        {"match": {...}}         the file is fine; the sale-bill match result (find_unmatched_sales_return_bills)
    The caller decides what to do with unmatched bills (ask the user to Proceed or Reject)."""
    df = read_sales_return_df(file_bytes, file_ext)

    problems = validate_sales_return_df(df)
    if problems:
        return {"problems": problems}

    with engine.connect() as conn:
        # Both date checks run, so the user sees every date problem at once.
        date_errors = (check_sales_return_date_order(conn, tenant_schema, df)
                       + check_sales_return_sales_loaded(conn, tenant_schema, df))
        if date_errors:
            return {"date_errors": date_errors}
        return {"match": find_unmatched_sales_return_bills(conn, tenant_schema, df)}


def handle_shinde_shoes_sales_return(conn, df, tenant_schema, target_table_name, load_id, log_load_error,
                                     engine=None, progress=None):
    """Background part of a sales return upload (the preflight above already checked the file and the user
    confirmed any unmatched bills). Stages the file, then sp_load_sales_return_set loads the rows whose sale
    bill exists and skips the rest, then sp_backup_sales_return_load copies what was loaded.
    Returns no dashboard refresh: no materialized view reads returns yet (REFRESH_SCOPE_BY_FILE_TYPE)."""
    report = progress or (lambda step: None)
    report('CheckingDates')

    # Dates to DD-MM-YYYY text (csv text and Excel date cells both), as the sales upload does.
    for col in ["BillDate", "SaleBillDate1", "SaleBillDate", "LastPurDate"]:
        if col in df.columns:
            df[col] = _parse_billdate_series(df[col]).dt.strftime('%d-%m-%Y')

    # Same date rules as the preflight, inside the load transaction.
    date_errors = (check_sales_return_date_order(conn, tenant_schema, df)
                   + check_sales_return_sales_loaded(conn, tenant_schema, df))
    if date_errors:
        error_msg = "Upload blocked — " + " | ".join(date_errors)
        log_load_error(conn=conn, load_id=load_id, error_message=error_msg,
                       row_number=None, column_name='BillDate')
        raise ValueError(error_msg)

    report('LoadingRows')
    conn.execute(text(f'TRUNCATE TABLE "{tenant_schema}"."{target_table_name}" RESTART IDENTITY'))
    df.to_sql(target_table_name, con=conn, schema=tenant_schema, if_exists='append', index=False)
    print(f"DEBUG [{tenant_schema}]: Inserted {len(df)} sales return rows into {target_table_name}.", flush=True)

    report('SavingReturns')
    conn.execute(text(f'CALL "{tenant_schema}".sp_load_sales_return_set(:load_id)'), {"load_id": load_id})
    conn.execute(text(f'CALL "{tenant_schema}".sp_backup_sales_return_load(:load_id)'), {"load_id": load_id})
    print(f"DEBUG [{tenant_schema}]: sales return load done.", flush=True)


# ---------------------------------------------------------
# TENANT: apparel_store
# ---------------------------------------------------------
# Handles an 'apparel_sales' file: reads each row (skips rows with no Sale ID), maps Excel column names to table columns and inserts them with the load_id.
# Used by: _process_upload_background() in app.py when tenant = apparel_sales.
def handle_apparel_store(conn, df_original, tenant_schema, load_id, log_load_error):

    df_original = df_original.dropna(how='all')
    df_original = df_original.where(df_original.notna(), None)

    insert_rows = []
    for _, row in df_original.iterrows():
        if not row.get("Sale ID"):
            continue
        insert_rows.append({
            "sale_id":       row.get("Sale ID"),
            "location_city": row.get("Location (City)"),
            "store_name":    row.get("Store Name"),
            "product":       row.get("Product"),
            "size":          row.get("Size"),
            "color":         row.get("Color"),
            "price_inr":     row.get("Price (INR)"),
            "quantity_sold": row.get("Quantity Sold"),
            "date":          row.get("Date"),
            "sales_rep":     row.get("Sales Rep"),
            "load_id":       load_id,
        })

    if insert_rows:
        conn.execute(
            text("""
                INSERT INTO apparel_sales.t_apparel_sales (
                    sale_id,
                    "location_(city)",
                    store_name,
                    product,
                    size,
                    color,
                    "price_(inr)",
                    quantity_sold,
                    date,
                    sales_rep,
                    load_id
                ) VALUES (
                    :sale_id, :location_city, :store_name, :product,
                    :size, :color, :price_inr, :quantity_sold,
                    :date, :sales_rep, :load_id
                )
            """),
            insert_rows
        )
        print(f"DEBUG [{tenant_schema}]: Inserted {len(insert_rows)} rows", flush=True)
    else:
        print(f"DEBUG [{tenant_schema}]: No rows to insert.", flush=True)


# ---------------------------------------------------------
# TENANT: sales_data (siddhesh)
# ---------------------------------------------------------

# Handles a 'siddhesh' client-orders file: makes column names lower case, cleans the date and number columns and inserts the rows into the target table.
# Used by: _process_upload_background() in app.py when tenant = siddhesh.
def handle_client_orders(conn, df, tenant_schema, target_table_name, load_id, log_load_error):
    import re
    from datetime import datetime

    df.columns = [str(c).strip().lower() for c in df.columns]
    df = df.where(df.notna(), None)

    if "date" not in df.columns:
        raise Exception("❌ date column missing in Excel")

    # Reads a date like 31-12-2026 (also accepts / or 2026-12-31) and returns a real date. Returns None if it cannot read it.
    def parse_date_dd_mm_yyyy(val):
        if val is None:
            return None
        try:
            if isinstance(val, pd.Timestamp):
                if pd.isnull(val):
                    return None
                val = val.strftime("%d-%m-%Y")

            val_str = str(val).strip()

            if not val_str or val_str.lower() in ('nan', 'nat', 'none'):
                return None

            val_str = val_str.replace('/', '-')

            if re.match(r'^\d{4}-\d{2}-\d{2}', val_str):
                val_str = datetime.strptime(val_str[:10], "%Y-%m-%d").strftime("%d-%m-%Y")

            return datetime.strptime(val_str, "%d-%m-%Y").date()

        except Exception as e:
            print(f"⚠️  parse_date_dd_mm_yyyy: Unrecognized date format '{val}' → NULL", flush=True)
            return None

    # Cleans a number from Excel (also adds simple sums like '10+5') and converts it to int or float. Returns None if it is empty or wrong.
    def clean_numeric(val, cast_type):
        if val is None:
            return None
        val_str = str(val).strip()
        if val_str == '' or val_str.lower() == 'nan':
            return None
        try:
            if re.fullmatch(r'[\d\s\+\-\.]+', val_str):
                return cast_type(eval(val_str))
            return cast_type(val_str)
        except Exception:
            return None

    df["date"] = df["date"].apply(parse_date_dd_mm_yyyy)

    insert_data = []
    for _, row in df.iterrows():
        insert_data.append({
            "date":             row.get("date"),
            "invoice_no":       row.get("invoice_no") or row.get("invoice no"),
            "customer_details": row.get("customer_details") or row.get("customer details"),
            "pincode":          row.get("pincode"),
            "order_id":         row.get("order_id") or row.get("order id"),
            "delhivery":        row.get("delhivery"),
            "item_shipped":     row.get("item_shipped") or row.get("item shipped"),
            "qnty":             clean_numeric(row.get("qnty"), int),
            "amount":           clean_numeric(row.get("amount"), float),
            "load_id":          load_id,
        })

    insert_data = [
        r for r in insert_data
        if any([r.get("invoice_no"), r.get("order_id"), r.get("amount")])
    ]

    if not insert_data:
        print(f"DEBUG [{tenant_schema}]: No valid rows to insert.", flush=True)
        return

    conn.execute(
        text(f"""
            INSERT INTO "{tenant_schema}"."{target_table_name}" (
                date, invoice_no, customer_details, pincode,
                order_id, delhivery, item_shipped, qnty, amount, load_id
            ) VALUES (
                :date, :invoice_no, :customer_details, :pincode,
                :order_id, :delhivery, :item_shipped, :qnty, :amount, :load_id
            )
        """),
        insert_data
    )
    print(f"✅ Inserted {len(insert_data)} rows into {tenant_schema}.{target_table_name}", flush=True)


# ---------------------------------------------------------
# TENANT: tally_data (Tally Export — sales_vouchers shape)
# ---------------------------------------------------------
# Handles a 'tally_data' file (Tally sales export).
# How it works: cleans dates and numbers, picks the mobile numbers, PIN code, city and state out of the address text, then inserts the rows into the target table.
# Used by: _process_upload_background() in app.py when tenant = tally_data.
def handle_tally_sales(conn, df_original, tenant_schema, target_table_name, load_id, log_load_error):
    import re
    from datetime import datetime
    import pandas as pd

    df = df_original.copy()
    df.columns = [str(c).strip() for c in df.columns]
    df = df.where(df.notna(), None)

    print(f"DEBUG [{tenant_schema}]: Columns after normalization: {df.columns.tolist()}", flush=True)

    if "Date" not in df.columns:
        raise Exception("❌ 'Date' column missing in Excel")

    # Reads a date from the Tally file (accepts 31-12-2026 and 2026-12-31). Returns None if it cannot.
    def parse_date(val):
        if val is None:
            return None
        try:
            if isinstance(val, pd.Timestamp):
                return None if pd.isnull(val) else val.date()
            val_str = str(val).strip().replace('/', '-')
            if not val_str or val_str.lower() in ('nan', 'nat', 'none'):
                return None
            if re.match(r'^\d{4}-\d{2}-\d{2}', val_str):
                return datetime.strptime(val_str[:10], "%Y-%m-%d").date()
            return datetime.strptime(val_str, "%d-%m-%Y").date()
        except Exception:
            print(f"⚠️  parse_date: Unrecognized format '{val}' → NULL", flush=True)
            return None

    # Cleans a number (removes commas) and converts it to float or int. Returns None if empty or wrong.
    def clean_numeric(val, cast_type=float):
        if val is None:
            return None
        val_str = str(val).strip().replace(',', '')
        if val_str == '' or val_str.lower() in ('nan', 'none'):
            return None
        try:
            return cast_type(val_str)
        except Exception:
            return None

    # Finds up to two mobile numbers inside the address text.
    def extract_mobile_numbers(address_str):
        if not address_str:
            return None, None
        numbers = re.findall(r'\b(?:\d[\d\s]{8,12}\d)\b', str(address_str))
        numbers = [re.sub(r'\s+', '', n) for n in numbers]
        mobile_1 = numbers[0] if len(numbers) > 0 else None
        mobile_2 = numbers[1] if len(numbers) > 1 else None
        return mobile_1, mobile_2

    # Finds the 6 digit PIN code inside the address text.
    def extract_pin(address_str):
        if not address_str:
            return None
        match = re.search(r'\b(\d{6})\b', str(address_str))
        return match.group(1) if match else None

    # Finds the city and the state inside the address text.
    def extract_city_state(address_str):
        if not address_str:
            return None, None
        city_match = re.search(r',\s*([A-Za-z\s\(\)]+?)-\d{6}', str(address_str))
        city = city_match.group(1).strip() if city_match else None
        state_match = re.search(r'\d{3}\s*\d{3}\.?\s+([A-Za-z\s]+?)\.?\s*@', str(address_str))
        state = state_match.group(1).strip() if state_match else None
        return city, state

    df["Date"] = df["Date"].apply(parse_date)

    insert_data = []
    for _, row in df.iterrows():

        address       = row.get("Buyer Address")
        mobile_1, mobile_2 = extract_mobile_numbers(address)
        pin           = extract_pin(address)
        city, state   = extract_city_state(address)

        insert_data.append({
            "date":               row.get("Date"),
            "particulars":        row.get("Particulars"),
            "buyer_name":         row.get("Buyer"),
            "buyer_address":      address,
            "buyer_city":         city,
            "buyer_state":        state,
            "buyer_pin":          pin,
            "buyer_mobile_1":     mobile_1,
            "buyer_mobile_2":     mobile_2,
            "voucher_type":       row.get("Voucher Type"),
            "voucher_no":         row.get("Voucher No."),
            "quantity":           clean_numeric(row.get("Quantity"), int),
            "rate":               clean_numeric(row.get("Rate"), float),
            "value":              clean_numeric(row.get("Value"), float),
            "gross_total":        clean_numeric(row.get("Gross Total"), float),
            "sales_ac":           clean_numeric(row.get("Sales A/C"), float),
            "discount_on_sales":  clean_numeric(row.get("Discount on Sales"), float),
            "cgst_amount":        clean_numeric(row.get("CGST@"), float),
            "sgst_amount":        clean_numeric(row.get("SGST@"), float),
            "round_off":          clean_numeric(row.get("Round Off"), float),
            "load_id":            load_id,
        })

    insert_data = [
        r for r in insert_data
        if any([r.get("voucher_no"), r.get("buyer_name"), r.get("date")])
    ]

    if not insert_data:
        print(f"DEBUG [{tenant_schema}]: No valid rows to insert.", flush=True)
        return

    conn.execute(
        text(f"""
            INSERT INTO "{tenant_schema}"."{target_table_name}" (
                date, particulars,
                buyer_name, buyer_address,
                buyer_city, buyer_state, buyer_pin,
                buyer_mobile_1, buyer_mobile_2,
                voucher_type, voucher_no,
                quantity, rate, value,
                gross_total, sales_ac,
                discount_on_sales,
                cgst_amount, sgst_amount,
                round_off, load_id
            ) VALUES (
                :date, :particulars,
                :buyer_name, :buyer_address,
                :buyer_city, :buyer_state, :buyer_pin,
                :buyer_mobile_1, :buyer_mobile_2,
                :voucher_type, :voucher_no,
                :quantity, :rate, :value,
                :gross_total, :sales_ac,
                :discount_on_sales,
                :cgst_amount, :sgst_amount,
                :round_off, :load_id
            )
        """),
        insert_data
    )
    print(f"✅ Inserted {len(insert_data)} rows into {tenant_schema}.{target_table_name}", flush=True)


# ---------------------------------------------------------
# TENANT: tally_data2
# ---------------------------------------------------------

# Handles a 'tally_data2' file (second version of the Tally sales export).
# Same idea as handle_tally_sales: cleans dates, takes phone numbers, pincode and state from the Buyer Address, and inserts the rows.
# Used by: _process_upload_background() in app.py when tenant = tally_data2.
def handle_tally_sales_v2(conn, df_original, tenant_schema, target_table_name, load_id, log_load_error):
    import re
    import pandas as pd
    from datetime import datetime
    from sqlalchemy import text

    df = df_original.copy()
    df.columns = [str(c).strip() for c in df.columns]
    df = df.where(pd.notna(df), None)

    print(f"DEBUG Columns: {df.columns.tolist()}", flush=True)

    # Reads a date from the file (accepts 31-12-2026 and 2026-12-31). Returns None if it cannot.
    def parse_date(val):
        if val is None:
            return None
        try:
            if isinstance(val, pd.Timestamp):
                return None if pd.isnull(val) else val.date()
            val_str = str(val).strip().replace('/', '-')
            if not val_str or val_str.lower() in ('nan', 'nat', 'none'):
                return None
            if re.match(r'^\d{4}-\d{2}-\d{2}', val_str):
                return datetime.strptime(val_str[:10], "%Y-%m-%d").date()
            return datetime.strptime(val_str, "%d-%m-%Y").date()
        except Exception:
            print(f"⚠️  parse_date: Unrecognized format '{val}' → NULL", flush=True)
            return None

    # Finds the 6 digit pincode in the address.
    def extract_pincode(address):
        if not address:
            return None
        match = re.search(r'\b\d{6}\b', str(address))
        return match.group(0) if match else None

    # Finds up to two 10 digit phone numbers in the address.
    def extract_phones(address):
        if not address:
            return None, None
        numbers = re.findall(r'\b\d{10}\b', str(address))
        return (
            numbers[0] if len(numbers) > 0 else None,
            numbers[1] if len(numbers) > 1 else None
        )

    # Finds the state name written after the pincode in the address.
    def extract_state(address):
        if not address:
            return None
        match = re.search(r'\d{6}\s*,?\s*([A-Za-z ]+)', str(address))
        return match.group(1).strip() if match else None

    insert_data = []
    for _, row in df.iterrows():
        address = row.get("Buyer Address")
        phone1, phone2 = extract_phones(address)

        insert_data.append({
            "date":              parse_date(row.get("Date")),
            "particulars":       row.get("Particulars"),
            "buyer":             row.get("Buyer"),
            "buyer_address":     address,
            "voucher_type":      row.get("Voucher Type"),
            "voucher_no":        row.get("Voucher No."),
            "order_no_date":     row.get("Order No. & Date"),
            "terms_payment":     row.get("Terms of Payment"),
            "other_references":  row.get("Other References"),
            "terms_delivery":    row.get("Terms of Delivery"),
            "quantity":          row.get("Quantity"),
            "rate":              row.get("Rate"),
            "value":             row.get("Value"),
            "gross_total":       row.get("Gross Total"),
            "gst_sales":         row.get("GST SALES"),
            "cgst_6":            row.get("Output CGST @ 6%"),
            "sgst_6":            row.get("Output SGST @ 6%"),
            "rounded_off":       row.get("Rounded Off"),
            "transport_charges": row.get("Transportation & Forwarding Charges"),
            "igst_18":           row.get("Output IGST @ 18%"),
            "shipping_charges":  row.get("Shipping Charges"),
            "igst_12":           row.get("Output IGST @ 12%"),
            "cgst_2_5":          row.get("Output CGST @ 2.5%"),
            "sgst_2_5":          row.get("Output SGST @ 2.5%"),
            "igst_5":            row.get("Output IGST @ 5%"),
            "cost_of_sales":     row.get("Cost of Sales"),
            "gross_profit":      row.get("Gross Profit"),
            "gp_percent":        row.get("GP %"),
            "buyer_pincode":     extract_pincode(address),
            "buyer_state":       extract_state(address),
            "buyer_phone_1":     phone1,
            "buyer_phone_2":     phone2,
            "load_id":           load_id,
        })

    insert_data = [
        r for r in insert_data
        if any([r.get("buyer"), r.get("voucher_no"), r.get("date")])
    ]

    if not insert_data:
        print("DEBUG: No valid rows to insert", flush=True)
        return

    conn.execute(
        text(f"""
            INSERT INTO "{tenant_schema}"."{target_table_name}" (
                "Date", "Particulars", "Buyer", "Buyer Address",
                "Voucher Type", "Voucher No.", "Order No. & Date",
                "Terms of Payment", "Other References", "Terms of Delivery",
                "Quantity", "Rate", "Value", "Gross Total",
                "GST SALES", "Output CGST @ 6%", "Output SGST @ 6%",
                "Rounded Off", "Transportation & Forwarding Charges",
                "Output IGST @ 18%", "Shipping Charges",
                "Output IGST @ 12%", "Output CGST @ 2.5%",
                "Output SGST @ 2.5%", "Output IGST @ 5%",
                "Cost of Sales", "Gross Profit", "GP %",
                buyer_pincode, buyer_state, buyer_phone_1, buyer_phone_2,
                load_id
            ) VALUES (
                :date, :particulars, :buyer, :buyer_address,
                :voucher_type, :voucher_no, :order_no_date,
                :terms_payment, :other_references, :terms_delivery,
                :quantity, :rate, :value, :gross_total,
                :gst_sales, :cgst_6, :sgst_6,
                :rounded_off, :transport_charges,
                :igst_18, :shipping_charges,
                :igst_12, :cgst_2_5,
                :sgst_2_5, :igst_5,
                :cost_of_sales, :gross_profit, :gp_percent,
                :buyer_pincode, :buyer_state, :buyer_phone_1, :buyer_phone_2,
                :load_id
            )
        """),
        insert_data
    )

    print(f"DEBUG: Inserted {len(insert_data)} rows into {tenant_schema}.{target_table_name}", flush=True)


# ---------------------------------------------------------
# TENANT: accrec (Accounts Receivable invoices)
# ---------------------------------------------------------

# Handles an 'accrec' (accounts receivable) file.
# How it works: checks that the needed columns exist (Invoice No., Date, Party Name, Amount), renames Excel columns to table columns, cleans dates and amounts, then inserts the rows.
# Used by: _process_upload_background() in app.py when tenant = accrec.
def handle_accrec(conn, df, tenant_schema, target_table_name, load_id, log_load_error):
    import re
    from datetime import datetime

    REQUIRED_COLS = ["Invoice No./Txn No.", "Date", "Party Name", "Amount"]
    missing = [c for c in REQUIRED_COLS if c not in df.columns]
    if missing:
        raise ValueError(
            f"Missing required columns in uploaded file: {missing}. "
            f"Found columns: {list(df.columns)}"
        )

    print(f"DEBUG [{tenant_schema}]: AccRec file — {len(df)} rows", flush=True)
    print(f"DEBUG [{tenant_schema}]: Columns: {list(df.columns)}", flush=True)

    COLUMN_MAP = {
        "Invoice No./Txn No.": "invoice_no",
        "Date":                "invoice_date",
        "Parent Party":        "parent_party",
        "Party Name":          "party_name",
        "Category":            "category",
        "GSTIN":               "gstin",
        "Party Address":       "party_address",
        "PINCODE":             "pincode",
        "CITY":                "city",
        "STATE":               "state",
        "Party Phone No.":     "party_phone",
        "Total Amount":        "total_amount",
        "Item Name":           "item_name",
        "Description":         "description",
        "Quantity":            "quantity",
        "Unit":                "unit",
        "UnitPrice":           "unit_price",
        "Discount":            "discount",
        "Tax Percent":         "tax_percent",
        "Tax":                 "tax",
        "Amount":              "amount",
        "Product Category":    "product_category",
        "Product Sub Category": "product_subcategory",
    }

    existing_map = {k: v for k, v in COLUMN_MAP.items() if k in df.columns}
    df = df.rename(columns=existing_map)

    df = df.replace(
        {'nan': None, 'NaT': None, 'None': None, '<NA>': None, '': None}
    )
    for col in df.select_dtypes(include='object').columns:
        df[col] = df[col].str.strip()
    df = df.replace({'': None})

    if "invoice_date" in df.columns:
        df["invoice_date"] = pd.to_datetime(
            df["invoice_date"], dayfirst=True, errors="coerce"
        ).dt.date

    # Cleans an amount: removes the rupee sign, commas and spaces and converts it to a number. Returns None if it is empty or wrong.
    def clean_amount(val):
        if val is None:
            return None
        cleaned = re.sub(r'[₹,\s]', '', str(val))
        try:
            return float(cleaned) if cleaned else None
        except ValueError:
            return None

    NUMERIC_COLS = [
        "total_amount", "unit_price", "discount",
        "tax_percent", "tax", "amount"
    ]
    for col in NUMERIC_COLS:
        if col in df.columns:
            df[col] = df[col].apply(clean_amount)

    if "quantity" in df.columns:
        df["quantity"] = pd.to_numeric(df["quantity"], errors="coerce")

    for col in ["pincode", "party_phone"]:
        if col in df.columns:
            df[col] = df[col].astype(str).replace('nan', None)

    for col in ["product_category", "product_subcategory"]:
        if col in df.columns:
            df[col] = df[col].astype(str)
            df[col] = df[col].replace('nan', None)
            df[col] = df[col].str[:200]

    print(
        f"DEBUG [{tenant_schema}]: Types after conversion: "
        f"{ {c: str(df[c].dtype) for c in df.columns} }",
        flush=True
    )

    df["load_id"] = load_id
    df["row_no"]  = range(1, len(df) + 1)

    table_columns = conn.execute(text("""
        SELECT column_name
        FROM information_schema.columns
        WHERE table_schema = :schema
          AND table_name   = :table
    """), {
        "schema": tenant_schema,
        "table":  target_table_name
    }).scalars().all()

    df = df[[col for col in df.columns if col in table_columns]]

    print(
        f"DEBUG [{tenant_schema}]: Final columns for insert: {list(df.columns)}",
        flush=True
    )

    print(
        f"DEBUG [{tenant_schema}]: Inserting {len(df)} invoice rows...",
        flush=True
    )
    df.to_sql(
        target_table_name,
        con=conn,
        schema=tenant_schema,
        if_exists="append",
        index=False,
    )
    print(
        f"DEBUG [{tenant_schema}]: AccRec insert done. load_id={load_id}",
        flush=True
    )