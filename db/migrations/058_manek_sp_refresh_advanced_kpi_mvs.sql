-- 058: sp_refresh_advanced_kpi_mvs() refreshes EVERY materialized view in manek_impex, in dependency order.
-- Order comes from pg_depend / pg_rewrite (an MV that reads another MV, directly or through a view, runs after it);
-- MVs with no dependency between them run alphabetically. An MV is refreshed CONCURRENTLY only when it is populated
-- and has a valid unique index on plain columns (no expression, no WHERE); otherwise a normal refresh is used.
-- New MVs added to the schema later are picked up automatically. No COMMIT inside: the caller's transaction controls it.
CREATE OR REPLACE PROCEDURE manek_impex.sp_refresh_advanced_kpi_mvs()
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_mv      regclass;
    v_conc    boolean;
    v_left    integer;
    v_before  integer;
BEGIN
    -- every MV and the MVs it reads (through any chain of views)
    CREATE TEMP TABLE _mv_edges ON COMMIT DROP AS
    WITH RECURSIVE
    direct AS (
        SELECT dep.oid AS child, src.oid AS parent, src.relkind AS parent_kind
        FROM   pg_depend d
        JOIN   pg_rewrite r  ON r.oid  = d.objid
        JOIN   pg_class  dep ON dep.oid = r.ev_class AND dep.relkind IN ('m', 'v')
        JOIN   pg_class  src ON src.oid = d.refobjid AND src.relkind IN ('m', 'v')
        WHERE  dep.relnamespace = 'manek_impex'::regnamespace
          AND  src.relnamespace = 'manek_impex'::regnamespace
          AND  src.oid <> dep.oid
        GROUP  BY 1, 2, 3
    ),
    walk AS (
        SELECT child AS mv, parent, parent_kind FROM direct
        UNION
        SELECT w.mv, d.parent, d.parent_kind
        FROM   walk w JOIN direct d ON d.child = w.parent AND w.parent_kind = 'v'
    )
    SELECT mv, parent FROM walk WHERE parent_kind = 'm';

    CREATE TEMP TABLE _mv_todo ON COMMIT DROP AS
    SELECT c.oid AS mv FROM pg_class c
    WHERE  c.relkind = 'm' AND c.relnamespace = 'manek_impex'::regnamespace;

    SELECT count(*) INTO v_left FROM _mv_todo;
    WHILE v_left > 0 LOOP
        v_before := v_left;
        FOR v_mv IN
            SELECT t.mv::regclass
            FROM   _mv_todo t
            WHERE  NOT EXISTS (SELECT 1 FROM _mv_edges e JOIN _mv_todo p ON p.mv = e.parent WHERE e.mv = t.mv)
            ORDER  BY t.mv::regclass::text
        LOOP
            SELECT EXISTS (
                       SELECT 1
                       FROM   pg_index i
                       WHERE  i.indrelid = v_mv AND i.indisunique AND i.indisvalid
                         AND  i.indpred IS NULL AND i.indexprs IS NULL)
                   AND (SELECT relispopulated FROM pg_class WHERE oid = v_mv)
            INTO   v_conc;

            IF v_conc THEN
                EXECUTE format('REFRESH MATERIALIZED VIEW CONCURRENTLY %s', v_mv);
            ELSE
                EXECUTE format('REFRESH MATERIALIZED VIEW %s', v_mv);
            END IF;
            RAISE NOTICE 'refreshed % (%)', v_mv, CASE WHEN v_conc THEN 'concurrently' ELSE 'normal' END;
            DELETE FROM _mv_todo WHERE mv = v_mv::oid;
        END LOOP;
        SELECT count(*) INTO v_left FROM _mv_todo;
        IF v_left = v_before THEN
            RAISE EXCEPTION 'sp_refresh_advanced_kpi_mvs: circular dependency between materialized views';
        END IF;
    END LOOP;
END;
$procedure$;
