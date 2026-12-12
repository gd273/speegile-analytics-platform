-- 031_file_date_check.sql
-- Stock (inventory) and Purchase files must carry a date in the file name, like the Sales date check:
--   * no date in the name              -> file rejected, with the reason
--   * date not after the last accepted file of the same type -> file rejected (already uploaded / older)
-- The date is the LAST DD[-_.]MM[-_.]YYYY in the name, so a range such as
--   shindeshoes_purchase_Mis_Purchase_Summary07_09_2026_-_14_09_2026.csv  counts as 14-09-2026.
-- Accepted dates are kept in shinde_shoes.upload_file_date; a failed upload rolls its row back with the rest.
-- Called by sp_process_upload (see 034). Rollback: 031_file_date_check_rollback.sql

CREATE TABLE IF NOT EXISTS shinde_shoes.upload_file_date (
    load_id     integer PRIMARY KEY,
    file_type   text    NOT NULL CHECK (file_type IN ('inventory', 'purchase')),
    file_date   date    NOT NULL,
    filename    text,
    created_at  timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ix_upload_file_date_type_date
    ON shinde_shoes.upload_file_date (file_type, file_date DESC);

-- Backfill from what is really stored (not from the file names: load 346 is named 07..14 Sep but holds
-- bill dates 1..6 Sep, so using its stored dates keeps the real 7..14 Sep file uploadable).
INSERT INTO shinde_shoes.upload_file_date (load_id, file_type, file_date, filename)
SELECT r.load_id, 'purchase', MAX(r.bill_date), MAX(m.filename)
FROM   shinde_shoes.purchase_bill_register r
LEFT   JOIN public.load_master m ON m.id = r.load_id
WHERE  r.load_id IS NOT NULL AND r.bill_date IS NOT NULL
GROUP  BY r.load_id
ON CONFLICT (load_id) DO NOTHING;

INSERT INTO shinde_shoes.upload_file_date (load_id, file_type, file_date, filename)
SELECT h.load_id, 'inventory', MAX(h.stock_date), MAX(m.filename)
FROM   shinde_shoes.stock_count_history h
LEFT   JOIN public.load_master m ON m.id = h.load_id
WHERE  h.load_id IS NOT NULL
GROUP  BY h.load_id
ON CONFLICT (load_id) DO NOTHING;


CREATE OR REPLACE PROCEDURE shinde_shoes.sp_check_file_date(IN p_load_id integer, IN p_file_type text)
 LANGUAGE plpgsql
AS $procedure$
DECLARE
    v_filename   text;
    v_label      text;
    v_example    text;
    v_parts      text[];
    v_date       date;
    v_last_date  date;
    v_last_file  text;
BEGIN
    CASE lower(p_file_type)
        WHEN 'inventory' THEN
            v_label   := 'Stock';
            v_example := 'shindeshoes_inventory_16_09_2026.xlsx';
        WHEN 'purchase' THEN
            v_label   := 'Purchase';
            v_example := 'shindeshoes_purchase_Mis_Purchase_Summary07_09_2026_-_14_09_2026.csv';
        ELSE
            RAISE EXCEPTION 'sp_check_file_date: unknown file type ''%'' (use inventory or purchase)', p_file_type;
    END CASE;

    SELECT filename INTO v_filename FROM public.load_master WHERE id = p_load_id;

    -- 1. The date in the file name (last one wins, so a "from - to" range uses the "to" date)
    SELECT r.m INTO v_parts
    FROM   regexp_matches(COALESCE(v_filename, ''), '(\d{1,2})[-_.](\d{1,2})[-_.](\d{4})', 'g')
           WITH ORDINALITY AS r(m, n)
    ORDER  BY r.n DESC
    LIMIT  1;

    IF v_parts IS NULL THEN
        RAISE EXCEPTION
            'File rejected: the % file name "%" has no date. Add the date to the file name as DD_MM_YYYY, for example %.',
            v_label, COALESCE(v_filename, ''), v_example;
    END IF;

    BEGIN
        v_date := make_date(v_parts[3]::int, v_parts[2]::int, v_parts[1]::int);
    EXCEPTION WHEN others THEN
        RAISE EXCEPTION
            'File rejected: the % file name "%" has an invalid date (%-%-%). Use DD_MM_YYYY, for example %.',
            v_label, v_filename, v_parts[1], v_parts[2], v_parts[3], v_example;
    END;

    IF v_date > CURRENT_DATE THEN
        RAISE EXCEPTION
            'File rejected: the % file name "%" has the date %, which is after today (%).',
            v_label, v_filename, to_char(v_date, 'DD-MM-YYYY'), to_char(CURRENT_DATE, 'DD-MM-YYYY');
    END IF;

    -- 2. Must be newer than the last accepted file of this type (a repeat or an older file is rejected)
    SELECT file_date, filename INTO v_last_date, v_last_file
    FROM   shinde_shoes.upload_file_date
    WHERE  file_type = lower(p_file_type) AND load_id <> p_load_id
    ORDER  BY file_date DESC, load_id DESC
    LIMIT  1;

    IF v_last_date IS NOT NULL AND v_date <= v_last_date THEN
        RAISE EXCEPTION
            'File rejected: the % file "%" is dated %, but the last accepted % file ("%") is dated %. The file date must be after %. This looks like an old or already uploaded file.',
            v_label, v_filename, to_char(v_date, 'DD-MM-YYYY'),
            lower(v_label), COALESCE(v_last_file, 'unknown'), to_char(v_last_date, 'DD-MM-YYYY'),
            to_char(v_last_date, 'DD-MM-YYYY');
    END IF;

    -- 3. Accepted: remember it (rolled back automatically if the upload fails later)
    INSERT INTO shinde_shoes.upload_file_date (load_id, file_type, file_date, filename)
    VALUES (p_load_id, lower(p_file_type), v_date, v_filename)
    ON CONFLICT (load_id) DO UPDATE
        SET file_type = EXCLUDED.file_type, file_date = EXCLUDED.file_date, filename = EXCLUDED.filename;
END;
$procedure$;
