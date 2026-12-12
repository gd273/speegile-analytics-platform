-- 036 rollback: restores refresh_all_mvs without mv_monthly_age_vendors_by_store.
-- Run with psql from the repository root (the \i line reads the saved definition).
\i db/backups/before_036/refresh_all_mvs.sql
