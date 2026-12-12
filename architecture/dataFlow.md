# Data Flow

_Updated 03 Oct 2026._

```mermaid
flowchart TD
    START([User opens the platform])
    START --> LOGIN{Logged in?}
    LOGIN -->|No| AUTH["Login<br/>POST /api/login<br/>session stored in Redis"]
    AUTH --> HOME
    LOGIN -->|Yes| HOME["Dashboards page"]

    HOME --> ACTION{User action}

    ACTION -->|View dashboards| DASH["Dashboard flow<br/>1. GET /api/dashboards<br/>2. Chart definitions via backend<br/>3. Chart data via backend<br/>4. Drawn with ECharts"]
    DASH --> DISPLAY["Dashboard shown"]

    ACTION -->|Upload a file| UPLOAD["Upload flow<br/>POST /api/upload-excel<br/>file type from file name prefix<br/>background thread"]
    UPLOAD --> CHECKS{"Checks passed?<br/>SKU format, dates,<br/>duplicate bills"}
    CHECKS -->|No| ERR["Upload rejected<br/>load_errors + proc_run_log<br/>message shown in popup"]
    CHECKS -->|Yes| SAVE["Data saved in one transaction<br/>facts, stock movements,<br/>stock balances"]
    SAVE --> REFRESH["Dashboard views refreshed<br/>one view at a time<br/>progress in log_refresh"]
    REFRESH --> CLEAR["Superset chart cache cleared"]
    CLEAR --> READY["Status Pass:<br/>'refresh the page to see<br/>the updated dashboards'"]

    READY --> DASH
    DISPLAY --> ACTION
    ERR --> ACTION

    style START fill:#60A5FA
    style AUTH fill:#FBBF24
    style DASH fill:#A78BFA
    style UPLOAD fill:#EC4899
    style CHECKS fill:#FB923C
    style SAVE fill:#34D399
    style REFRESH fill:#34D399
    style READY fill:#10B981
    style ERR fill:#EF4444
```
