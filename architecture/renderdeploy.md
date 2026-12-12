# Render Deployment

_Updated 03 Oct 2026, from `render.yaml` and the Render dashboard._

```mermaid
graph TB
    subgraph GH["GitHub · gd273/speegile-analytics-platform"]
        BRANCH["branch: feature-speegile-analytics"]
    end

    subgraph RENDER["Render"]
        subgraph PUBLIC_SVC["Public"]
            GATEWAY["gateway<br/>web service · Nginx<br/>plan: starter"]
        end
        subgraph PRIVATE_SVC["Private services (pserv)"]
            FRONTEND["frontend<br/>Docker · React build<br/>plan: starter"]
            BACKEND["backend<br/>Docker · Python 3.11<br/>Gunicorn 2 workers x 4 threads<br/>timeout 600 s · plan: starter"]
            SUPERSET["superset<br/>Docker · Superset 6.1<br/>superset-init.sh · port 8088"]
        end
        subgraph STORES["Data stores"]
            PG[("shared-postgres<br/>PostgreSQL 18<br/>0.1 CPU · 256 MB RAM<br/>client data + Superset metadata")]
            REDIS[("shared-redis<br/>Key Value · plan: free")]
        end
    end

    BRANCH -->|"push → deploy (if Auto-Deploy on)"| GATEWAY
    BRANCH --> FRONTEND
    BRANCH --> BACKEND
    BRANCH --> SUPERSET

    GATEWAY -->|"/"| FRONTEND
    GATEWAY -->|"/api/*"| BACKEND
    GATEWAY -->|"/superset/*"| SUPERSET

    BACKEND -->|"SQLAlchemy · keepalives,<br/>pre-ping, recycle 300 s"| PG
    BACKEND -->|"Flask-Session, locks, cache"| REDIS
    BACKEND -->|REST API| SUPERSET
    SUPERSET -->|"SQLALCHEMY_DATABASE_URI"| PG
    SUPERSET -->|"CACHE_CONFIG (24 h)"| REDIS

    style BRANCH fill:#60A5FA
    style GATEWAY fill:#34D399
    style FRONTEND fill:#10B981
    style BACKEND fill:#F59E0B
    style SUPERSET fill:#EF4444
    style PG fill:#8B5CF6
    style REDIS fill:#EC4899
```

## Deploying a change

1. Push to `feature-speegile-analytics`. Services with Auto-Deploy on rebuild automatically; otherwise use **Manual Deploy → Deploy latest commit**.
2. Database changes are **not** deployed by Render. Apply new files from `db/migrations` to production yourself (pgAdmin), after testing on the local copy.
3. Restarting `backend` or `superset` keeps all data: Superset stores dashboards in Postgres, not in its container.

## Known limits

- `shared-postgres` (0.1 CPU / 256 MB) makes the dashboard refresh take 5–7 minutes and spill to disk. Recommended: 0.5 CPU / 1 GB.
- Don't change `SUPERSET_SECRET_KEY`: Superset uses it to decrypt saved database connections.
