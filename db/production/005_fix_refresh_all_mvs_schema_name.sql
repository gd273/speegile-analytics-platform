-- Fix: routines in schema shinde_shoes still have the old schema name "shinde_shoes_live" hardcoded
-- in their bodies (a schema rename does not rewrite function bodies), so e.g.
--   CALL shinde_shoes.refresh_all_mvs()  ->  ERROR: schema "shinde_shoes_live" does not exist
-- This re-creates each affected routine from its own current definition with the name corrected.
-- Structure only: no table data is touched.

-- STEP 1 (read-only): routines that need the fix.
SELECT p.oid::regprocedure AS routine
FROM   pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE  n.nspname = 'shinde_shoes' AND p.prokind IN ('f','p')
  AND  pg_get_functiondef(p.oid) ILIKE '%shinde_shoes_live%';

-- STEP 2: fix them (all-or-nothing).
BEGIN;
DO $fix$
DECLARE
    r record;
BEGIN
    FOR r IN
        SELECT p.oid, p.oid::regprocedure AS sig
        FROM   pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE  n.nspname = 'shinde_shoes' AND p.prokind IN ('f','p')
          AND  pg_get_functiondef(p.oid) ILIKE '%shinde_shoes_live%'
    LOOP
        EXECUTE replace(pg_get_functiondef(r.oid), 'shinde_shoes_live', 'shinde_shoes');
        RAISE NOTICE 'fixed %', r.sig;
    END LOOP;
END
$fix$;
COMMIT;

-- STEP 3 (read-only): must return 0 rows.
SELECT p.oid::regprocedure AS routine
FROM   pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE  n.nspname = 'shinde_shoes' AND p.prokind IN ('f','p')
  AND  pg_get_functiondef(p.oid) ILIKE '%shinde_shoes_live%';
