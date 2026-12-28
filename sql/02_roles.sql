-- 02_roles.sql
-- Seven NOLOGIN group roles (BR12 and the security requirements) and two demo login users for the
-- registrar clerks, used by the concurrency experiments. Passwords are for local demos only.
-- Safe to run twice: existing roles are kept.
-- What each role may do is granted in 14_security.sql, once all tables, views and routines exist.

SET client_min_messages = warning;

DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY['exam_admin', 'lecturer', 'registrar_clerk', 'proctor',
                             'accountant', 'student_portal', 'auditor'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
        END IF;
    END LOOP;

    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'clerk_a') THEN
        CREATE ROLE clerk_a LOGIN PASSWORD 'clerk_a_demo' IN ROLE registrar_clerk;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'clerk_b') THEN
        CREATE ROLE clerk_b LOGIN PASSWORD 'clerk_b_demo' IN ROLE registrar_clerk;
    END IF;
END
$$;
