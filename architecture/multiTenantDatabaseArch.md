# Multi-Tenant Database Architecture

_Updated 03 Oct 2026. One PostgreSQL 18 database (`client_analytics_db` on Render's `shared-postgres`). Shared tables live in `public`; each tenant has its own schema. Shinde Shoes (`shinde_shoes`) is shown in detail._

```mermaid
graph TB
    subgraph PUBLIC["public schema (shared)"]
        TENANTS["tenants<br/>tenant_name, schema_name,<br/>table_name, fileprefix"]
        USERS["users<br/>email, role, tenant_id,<br/>superset_username, upload_access"]
        TEMPLATES["tenant_templates<br/>logo_url, branding_name"]
        LOAD_MASTER["load_master<br/>tenant_id, user_id, filename, status,<br/>started_at, finished_at,<br/>stage_times, row_count"]
        LOAD_ERRORS["load_errors<br/>load_id, error_message"]
    end

    subgraph SS["shinde_shoes schema"]
        subgraph STAGING["Staging (raw file rows)"]
            STG1["stg-1 (sales)"]
            STGS1["stg_stock_1 → stg_stock_2"]
            STGP1["stg_purchase_1 → stg_purchase_2"]
            VERR["validation_error<br/>rows skipped by checks"]
        end
        subgraph SALES["Sales star schema"]
            FSM["FactSalesMaster<br/>one row per bill"]
            FSD["FactSalesDetail<br/>one row per bill line,<br/>posted_to_stock"]
            DIMS["Dim tables<br/>Product, Location, Date,<br/>Customer, Brand, Category, ..."]
        end
        subgraph STOCK["Stock and purchases"]
            STX["stock_transaction<br/>every movement:<br/>OPENING (count), PURCHASE, SALE"]
            SFM["stock_fact_master<br/>balance per SKU + store + day"]
            SCH["stock_count_history<br/>counted vs expected qty"]
            PFM["purchase_fact_master"]
            PBR["purchase_bill_register<br/>blocks duplicate bills"]
        end
        subgraph REPORTING["Reporting"]
            MV["13 materialized views<br/>mv_sales_detail_enriched, ...<br/>each with a unique index"]
            VIEWS["v_stock_current<br/>v_stock_effective_transaction"]
        end
        subgraph LOGS["Logs"]
            LOGR["log_refresh<br/>live refresh progress"]
            PRL["proc_run_log<br/>start, end, duration per procedure"]
        end
    end

    USERS -.->|tenant_id| TENANTS
    TEMPLATES -.->|tenant_id| TENANTS
    LOAD_MASTER -.->|tenant_id| TENANTS
    LOAD_ERRORS -.->|load_id| LOAD_MASTER
    TENANTS -.->|schema_name| SS

    STG1 --> FSM
    STG1 --> FSD
    FSD -->|SALE| STX
    STGS1 -->|OPENING| STX
    STGS1 --> SCH
    STGP1 -->|PURCHASE| STX
    STGP1 --> PFM
    STGP1 --> PBR
    STX -->|rebuild| SFM
    FSM --> MV
    FSD --> MV
    DIMS --> MV
    SFM --> VIEWS

    style TENANTS fill:#60A5FA
    style USERS fill:#34D399
    style LOAD_MASTER fill:#F87171
    style STX fill:#FBBF24
    style SFM fill:#FBBF24
    style MV fill:#A78BFA
    style PRL fill:#EC4899
    style LOGR fill:#EC4899
```

## Key procedures (`shinde_shoes`)

| Procedure | Role |
|---|---|
| `sp_load_sales_set()` | Sales staging → dimension tables, `FactSalesMaster`, `FactSalesDetail` (set-based) |
| `sp_process_upload(load_id, file_type)` | Dispatcher for sales / inventory / purchase; runs checks, processing and the stock rebuild |
| `sp_check_sku_format`, `sp_check_purchase_duplicates` | Reject a whole file for bad SKUs or already-loaded bills |
| `sp_validate_stock_load`, `sp_process_stock_load` | Stock file checks, then stock counts (stock date from the file name) |
| `sp_validate_purchase_load`, `sp_process_purchase_load` | Purchase checks, then purchase facts and stock movements |
| `sp_process_sales_stock_impact()` | Posts new sale lines as SALE movements |
| `sp_rebuild_stock_fact_master(from_id)` | Recalculates daily stock balances from `stock_transaction` |
| `refresh_dimdate_offsets(date)` | Sets "today" for date-relative dashboard filters |
| `refresh_all_mvs()` | Refreshes the 13 dashboard views, committing after each |

## Stock rule

Each store's stock starts at its first stock count. Current stock = latest count + purchases − sales dated after that count. Products missing from a new stock file keep their stock.
