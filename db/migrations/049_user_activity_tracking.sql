-- 049_user_activity_tracking.sql
-- Track user activity: one row per login (login/logout time, last activity) and one row per
-- dashboard opened during that login.
--   public.user_login_sessions  - login_at, logout_at, last_seen_at, how the session ended
--   public.user_dashboard_views - dashboards opened in each login (first/last opened, times opened)
--   public.v_user_activity      - one row per login with the time used
-- Time used = (logout_at, or last_seen_at when the user never logged out) - login_at.
-- Rollback: 049_user_activity_tracking_rollback.sql
-- Run on localhost:5433 only.

BEGIN;

CREATE TABLE IF NOT EXISTS public.user_login_sessions (
    id             BIGSERIAL PRIMARY KEY,
    user_id        INTEGER,
    user_email     TEXT        NOT NULL,
    tenant_id      INTEGER,
    tenant_schema  TEXT,
    login_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    logout_at      TIMESTAMPTZ,
    logout_reason  TEXT,                 -- 'logout' | 'relogin' (NULL = never logged out: closed tab / session expired)
    ip_address     TEXT,
    user_agent     TEXT
);
CREATE INDEX IF NOT EXISTS ix_user_login_sessions_user  ON public.user_login_sessions (user_email, login_at DESC);
CREATE INDEX IF NOT EXISTS ix_user_login_sessions_login ON public.user_login_sessions (login_at DESC);

CREATE TABLE IF NOT EXISTS public.user_dashboard_views (
    id                BIGSERIAL PRIMARY KEY,
    login_session_id  BIGINT      NOT NULL REFERENCES public.user_login_sessions(id) ON DELETE CASCADE,
    dashboard_id      INTEGER     NOT NULL,
    dashboard_title   TEXT,
    first_viewed_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_viewed_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    view_count        INTEGER     NOT NULL DEFAULT 1,
    UNIQUE (login_session_id, dashboard_id)
);

CREATE OR REPLACE VIEW public.v_user_activity AS
SELECT s.id                                         AS login_session_id,
       s.user_email,
       s.tenant_schema,
       s.login_at,
       s.logout_at,
       s.logout_reason,
       s.last_seen_at,
       COALESCE(s.logout_at, s.last_seen_at) - s.login_at AS time_used,
       d.dashboard_id,
       d.dashboard_title,
       d.first_viewed_at,
       d.view_count
FROM   public.user_login_sessions s
LEFT   JOIN public.user_dashboard_views d ON d.login_session_id = s.id;

COMMIT;
