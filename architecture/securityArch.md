# Security Architecture

_Updated 03 Oct 2026. Dashed boxes are known gaps._

```mermaid
graph TB
    subgraph LAYERS["Security layers"]
        subgraph TRANSPORT["Transport"]
            HTTPS["HTTPS via Render + gateway"]
        end
        subgraph AUTHN["Authentication"]
            SESSION["Flask session in Redis<br/>HttpOnly cookie"]
            SSTOKEN["Backend → Superset<br/>admin login token, cached 55 min,<br/>re-login on 401"]
        end
        subgraph AUTHZ["Authorization"]
            RBAC["Dashboards filtered by user role"]
            UPLOAD_ACC["upload_access flag per user"]
            TENANT_ISO["Tenant isolation<br/>one schema per tenant,<br/>file prefix → tenant config"]
        end
        subgraph DATAP["Data protection"]
            CHECKS["Upload checks<br/>SKU format, duplicate bills,<br/>row validation"]
            TX["One transaction per upload<br/>rollback on any error"]
            AUDIT["Audit trail<br/>load_master, load_errors,<br/>proc_run_log, log_refresh"]
        end
        subgraph SECRETS["Secrets"]
            ENV["Secrets in .env / Render env vars<br/>.gitignore: every .env variant,<br/>test scripts, data exports"]
        end
        PWD["Passwords compared as plain text<br/>(users.password_hash holds the password)"]
        RATE["Rate limiting: not implemented"]
    end

    USER["User request"] --> HTTPS --> SESSION --> RBAC --> TENANT_ISO
    SESSION --> UPLOAD_ACC --> CHECKS --> TX --> AUDIT
    SESSION --> SSTOKEN

    style HTTPS fill:#60A5FA
    style SESSION fill:#34D399
    style SSTOKEN fill:#FBBF24
    style RBAC fill:#F87171
    style TENANT_ISO fill:#FB923C
    style CHECKS fill:#A78BFA
    style AUDIT fill:#10B981
    style ENV fill:#3B82F6
    style PWD fill:#FECACA,stroke:#DC2626,stroke-width:2px,stroke-dasharray: 5 5
    style RATE fill:#FECACA,stroke:#DC2626,stroke-width:2px,stroke-dasharray: 5 5
```

## Known gaps

| Gap | Risk | Suggested fix |
|---|---|---|
| Login compares the password directly with `users.password_hash` | Anyone with database access can read every password | Store bcrypt/argon2 hashes and verify with `check_password_hash` |
| No rate limiting on `/api/login` | Password guessing | Flask-Limiter on login and upload |
| Repository is public | Old commits may contain configuration details | Make the repo private; rotate any secret that was ever committed |
| `CORS_ALLOW_ORIGINS="*"` in `render.yaml` | Any site can call the API with a user's cookie if other protections fail | List the real frontend origin |
