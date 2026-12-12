# Component Interaction

_Updated 03 Oct 2026._

```mermaid
graph LR
    subgraph FE["Frontend (React)"]
        LOGIN["Login.jsx"]
        APP["App.js<br/>dashboard list + tabs"]
        DCP["DashboardChartsPage.jsx<br/>layout, filters, cross-filters"]
        CARD["ChartCard.jsx<br/>ECharts, big numbers,<br/>conditional colours"]
        PIVOT["PivotTable.jsx"]
        UPLOAD["UploadExcel.jsx"]
        POPUP["UploadProgressPopup.jsx<br/>polls every 3 s"]
    end

    subgraph BE["Backend (Flask, app.py)"]
        AUTH_EP["/api/login · /api/logout<br/>/api/check-auth"]
        DASH_EP["/api/dashboards"]
        CHARTS_EP["/api/dashboard-charts<br/>/api/dashboard-layout<br/>/api/dashboard-cross-filter-scope"]
        DATA_EP["/api/chart-data<br/>/api/filter-options"]
        UP_EP["/api/upload-excel"]
        STATUS_EP["/api/upload-status/:id"]
        CACHE_EP["/api/clear-cache"]
        SSREQ["superset_request()<br/>login token + retry on 401"]
        WORKER["background upload thread<br/>tenants_handler.py"]
    end

    subgraph SS["Superset 6.1"]
        SSAPI["REST API<br/>/api/v1/dashboard · /chart · /chart/data"]
    end

    subgraph DB["shared-postgres"]
        PUB["public<br/>users, tenants, load_master,<br/>load_errors"]
        TEN["shinde_shoes<br/>staging, facts, stock,<br/>13 dashboard views,<br/>procedures, logs"]
    end

    LOGIN --> AUTH_EP --> PUB
    APP --> DASH_EP --> SSREQ
    DCP --> CHARTS_EP --> SSREQ
    CARD --> DATA_EP --> SSREQ
    PIVOT --> DATA_EP
    SSREQ --> SSAPI
    SSAPI -.->|queries| TEN

    UPLOAD --> UP_EP --> WORKER
    WORKER -->|"staging insert + CALL procedures"| TEN
    WORKER -->|status per step| PUB
    POPUP --> STATUS_EP
    STATUS_EP -->|"status + refresh progress<br/>(log_refresh)"| PUB
    STATUS_EP -.-> TEN
```

## Notes

- Every backend call to Superset goes through `superset_request()`. If Superset rejects the cached login token (401), it logs in again and retries once; other failures are logged with their status code.
- Chart definitions and dashboard metadata from Superset are cached in Redis for 5 minutes (`speegile:meta:*`).
- `/api/guest-token` and the Embedded SDK component (`SupersetChart.jsx`) still exist but are not used by the current dashboard page.
