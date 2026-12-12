-- 055: dim_unit's key sequence was behind its data (last value 5, highest unit_key 13), so creating a unit during
-- an upload failed with a duplicate key on dim_unit_pkey. Resync the sequence; no row is changed.
SELECT setval(pg_get_serial_sequence('manek_impex.dim_unit', 'unit_key'), (SELECT max(unit_key) FROM manek_impex.dim_unit));
