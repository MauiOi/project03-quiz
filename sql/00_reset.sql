-- 00_reset.sql
-- Drops ONLY the project schema (exam) and the project roles. Nothing else.
-- Safe to run on a fresh database: every drop is guarded by IF EXISTS.

SET client_min_messages = warning;

DROP SCHEMA IF EXISTS exam CASCADE;

DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY[
        'exam_admin', 'lecturer', 'registrar_clerk', 'proctor',
        'accountant', 'student_portal', 'auditor'
    ] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('DROP OWNED BY %I', r);  -- removes this role's privileges in this database
            EXECUTE format('DROP ROLE %I', r);
        END IF;
    END LOOP;
END
$$;
-- NOTE: the two demo login users are added to this list when the security file is written.
