-- 049 rollback: remove the user activity tracking objects (this deletes the recorded activity).
-- Run on localhost:5433 only.
DROP VIEW  IF EXISTS public.v_user_activity;
DROP TABLE IF EXISTS public.user_dashboard_views;
DROP TABLE IF EXISTS public.user_login_sessions;
