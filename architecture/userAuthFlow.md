# User Authentication Flow

_Updated 03 Oct 2026._

```mermaid
sequenceDiagram
    participant U as User
    participant F as Frontend
    participant B as Backend API
    participant DB as shared-postgres (public)
    participant R as Redis

    U->>F: 1. Enter email and password
    F->>B: 2. POST /api/login {username, password}
    B->>DB: 3. users JOIN tenants LEFT JOIN tenant_templates<br/>WHERE email = :u
    DB-->>B: 4. User, role, tenant schema,<br/>upload_access, logo, tenant config

    alt Unknown user or wrong password
        B-->>F: 5a. 401 Invalid credentials
        F-->>U: Error message
    else Valid
        B->>R: 5b. Create session
        R-->>B: Session id
        B-->>F: 6. 200 OK + Set-Cookie
        F->>F: 7. Store user context, load branding
        F-->>U: 8. Dashboards page
    end

    Note over B,R: Session keys: user, name, role, roles,<br/>superset_username, tenant_schema, tenant_id,<br/>user_id, logo_url, upload_access,<br/>table_name, procedure_name, function_name
    Note over B,DB: The password is compared directly with<br/>users.password_hash (see securityArch.md)
```

`GET /api/check-auth` restores the session on page load; `POST /api/logout` clears it.
