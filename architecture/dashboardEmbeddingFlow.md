# Dashboard Rendering Flow

_Updated 03 Oct 2026. Dashboards are no longer embedded as a Superset iframe: the frontend draws each chart from definitions and data fetched through the backend. The file name is kept so existing links still work._

```mermaid
sequenceDiagram
    participant U as User
    participant F as Frontend
    participant B as Backend API
    participant R as Redis
    participant S as Superset 6.1
    participant DB as shared-postgres

    U->>F: 1. Open the analytics app
    F->>B: 2. GET /api/dashboards (session cookie)
    B->>B: 3. Superset login token (reused up to 55 min)
    B->>S: 4. GET /api/v1/dashboard/
    alt Token rejected (401)
        S-->>B: 401
        B->>S: Log in again, retry once
    end
    S-->>B: 5. Dashboard list
    B->>B: 6. Filter by the user's roles
    B-->>F: 7. Dashboards the user may see

    U->>F: 8. Select a dashboard
    par Loaded together
        F->>B: GET /api/dashboard-charts
        F->>B: GET /api/dashboard-layout
        F->>B: GET /api/filter-options
        F->>B: GET /api/dashboard-cross-filter-scope
    end
    B->>R: 9. Metadata cache (5 min)
    B->>S: 10. On a miss: dashboard + chart definitions
    B->>B: 11. Resolve colours, conditional formatting rules<br/>(Superset 6.x theme tokens, ≥ ≤ = ≠ comparators)
    B-->>F: 12. Charts, layout, filters

    loop Each chart
        F->>B: 13. POST /api/chart-data (filters applied)
        B->>S: 14. POST /api/v1/chart/data
        S->>R: 15. Chart result cache (24 h)
        S->>DB: 16. On a miss: query the tenant's dashboard views
        S-->>B: 17. Rows
        B-->>F: 18. Rows
        F->>F: 19. ChartCard draws it (ECharts / big number / pivot)
    end
    F-->>U: 20. Dashboard shown

    Note over B,S: The chart result cache is cleared by the backend<br/>after each successful upload. After a manual refresh<br/>in pgAdmin, use Superset "Refresh dashboard" or<br/>POST /api/clear-cache.
```
