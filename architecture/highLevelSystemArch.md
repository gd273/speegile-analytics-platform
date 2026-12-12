# High-Level System Architecture

_Updated 03 Oct 2026. Reflects the current production setup on Render._

```mermaid
graph TB
    subgraph CLIENT["Client Browser"]
        USER["User"]
    end

    subgraph RENDER["Render"]
        GATEWAY["gateway<br/>Nginx reverse proxy<br/>public web service"]

        subgraph PRIVATE["Private services"]
            FRONTEND["frontend<br/>React app<br/>dashboards drawn with ECharts"]
            BACKEND["backend<br/>Flask API on Gunicorn<br/>2 workers x 4 threads<br/>background upload threads"]
            SUPERSET["superset<br/>Apache Superset 6.1<br/>chart and dashboard definitions,<br/>query engine"]
        end

        subgraph DATA["Data layer"]
            PG[("shared-postgres<br/>PostgreSQL 18<br/>client_analytics_db<br/>public + tenant schemas<br/>+ Superset metadata")]
            REDIS[("shared-redis<br/>Flask sessions,<br/>Superset chart cache,<br/>upload lock, metadata cache")]
        end
    end

    USER -->|HTTPS| GATEWAY
    GATEWAY -->|"/"| FRONTEND
    GATEWAY -->|"/api/*"| BACKEND
    GATEWAY -->|"/superset/*"| SUPERSET

    BACKEND -->|"login, uploads, procedures<br/>(keepalive connections)"| PG
    BACKEND -->|"REST API: dashboards, charts,<br/>chart data (token retry on 401)"| SUPERSET
    BACKEND -->|"sessions, upload lock,<br/>cache clear after upload"| REDIS

    SUPERSET -->|"metadata + queries on<br/>dashboard views"| PG
    SUPERSET -->|"chart result cache (24 h)"| REDIS

    style GATEWAY fill:#60A5FA
    style FRONTEND fill:#34D399
    style BACKEND fill:#FBBF24
    style SUPERSET fill:#F87171
    style PG fill:#A78BFA
    style REDIS fill:#FB923C
```

## What changed since the previous version

| Area | Before | Now |
|---|---|---|
| Entry point | Frontend served directly | `gateway` (Nginx) routes `/`, `/api/*`, `/superset/*` |
| Dashboards | Superset dashboard embedded in an iframe (Embedded SDK + guest token) | Frontend draws each chart itself with ECharts, using chart definitions and data fetched through the backend |
| Databases | Separate `client-analytics-db` and `superset-metastore-db` | One Render Postgres (`shared-postgres`) holds both |
| File archive | Uploaded files copied to AWS S3 | Not used; uploads go straight to the database |
| Uploads | Processed inside the HTTP request | Processed in a background thread; the frontend polls the status |
| Dashboard data | Superset queried raw tables | Superset queries 13 materialized views per tenant, refreshed after each upload |

## Capacity notes

- `shared-postgres` runs on 0.1 CPU / 256 MB RAM. A full dashboard refresh takes 5–7 minutes there (about 20 seconds on a developer machine). Upgrading to 0.5 CPU / 1 GB is recommended.
- Superset caches chart results in Redis for 24 hours. The backend clears that cache after every successful upload.
