-- 14_security.sql
-- Permissions: least privilege per role (BR12 and the security requirements).
-- The roles themselves were created in 02_roles.sql. The privilege matrix is in docs/ (see the report).
--
-- Principles
--   * PUBLIC gets nothing in schema exam (no USAGE, no table or routine privileges).
--   * Nobody can write the seat ledger or the free-seat balance directly: the triggers and the
--     SECURITY DEFINER procedures do it. Roles only get EXECUTE on the procedures.
--   * Only exam_admin and lecturer can read answer_key (BR12). Everyone else uses v_exam_paper, whose
--     answer-key column stays empty for them.
--   * auditor can read (not the answer keys) and cannot write anywhere.
--   * student_portal sees only its own student's rows (row-level security, driven by SET exam.student_id).

SET search_path = exam;

-- ---------------------------------------------------------------------------
-- 1. Take everything away from PUBLIC (including for objects created later)
-- ---------------------------------------------------------------------------
REVOKE ALL ON SCHEMA exam FROM PUBLIC;
REVOKE ALL ON ALL TABLES    IN SCHEMA exam FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA exam FROM PUBLIC;
REVOKE ALL ON ALL ROUTINES  IN SCHEMA exam FROM PUBLIC;   -- functions and procedures (they are executable by PUBLIC by default)
ALTER DEFAULT PRIVILEGES IN SCHEMA exam REVOKE ALL ON TABLES   FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA exam REVOKE ALL ON ROUTINES FROM PUBLIC;

GRANT USAGE ON SCHEMA exam TO exam_admin, lecturer, registrar_clerk, proctor, accountant, student_portal, auditor;

-- ---------------------------------------------------------------------------
-- 2. exam_admin: manages the platform. Reads everything (answer keys and the audit log included),
--    maintains master data, and runs every routine. Cannot touch the ledger, the balance, or the audit log.
-- ---------------------------------------------------------------------------
GRANT SELECT ON ALL TABLES IN SCHEMA exam TO exam_admin;
GRANT INSERT, UPDATE, DELETE ON campus, room, department, instructor, student, course, enrolment, topic,
                                question, question_version, question_option, answer_key,
                                exam, exam_question, proctor_assignment TO exam_admin;
GRANT UPDATE (room_id, starts_at, ends_at, status) ON exam_session TO exam_admin;
GRANT EXECUTE ON ALL ROUTINES IN SCHEMA exam TO exam_admin;

-- ---------------------------------------------------------------------------
-- 3. lecturer: question bank, exams, marking, appeals, results
-- ---------------------------------------------------------------------------
GRANT SELECT ON department, course, instructor, topic, question, question_version, question_option, answer_key,
                exam, exam_question, exam_session, room, attempt, answer, marking_pass, appeal,
                v_monthly_results, v_exam_paper TO lecturer;
GRANT SELECT (student_id, student_no, full_name)                     ON student      TO lecturer;
GRANT SELECT (registration_id, student_id, session_id, exam_id, status) ON registration TO lecturer;
GRANT INSERT, UPDATE ON question, question_version, question_option, answer_key, exam, exam_question TO lecturer;
GRANT DELETE ON question_option, exam_question TO lecturer;        -- exam_question: only while the exam has no sessions (trigger)
GRANT UPDATE (decided_at, decision, decided_by) ON appeal TO lecturer;
GRANT EXECUTE ON PROCEDURE mark_answer(bigint, numeric, integer) TO lecturer;
GRANT EXECUTE ON FUNCTION exam_item_analysis(integer), attempt_score(integer) TO lecturer;

-- ---------------------------------------------------------------------------
-- 4. registrar_clerk: sessions and registrations. No answer keys, no marks, no money.
-- ---------------------------------------------------------------------------
GRANT SELECT ON department, course, instructor, exam, exam_session, room, campus, enrolment, registration,
                seat_movement, proctor_assignment, v_session_occupancy, v_upcoming_sessions TO registrar_clerk;
GRANT SELECT (student_id, student_no, full_name, email, city) ON student TO registrar_clerk;
GRANT UPDATE (room_id, starts_at, ends_at, status) ON exam_session TO registrar_clerk;   -- never free_seats or capacity
GRANT EXECUTE ON PROCEDURE create_session(integer, integer, timestamptz, timestamptz, integer, integer),
                           register_for_session(integer, integer),
                           cancel_registration(integer),
                           finalize_session(integer) TO registrar_clerk;

-- ---------------------------------------------------------------------------
-- 5. proctor: supervises sessions, checks students in, withdraws
-- ---------------------------------------------------------------------------
GRANT SELECT ON exam, exam_session, room, campus, proctor_assignment, v_session_occupancy, v_exam_paper TO proctor;
GRANT SELECT (student_id, student_no, full_name)                        ON student      TO proctor;
GRANT SELECT (registration_id, student_id, session_id, exam_id, status) ON registration TO proctor;
GRANT EXECUTE ON PROCEDURE check_in(integer), withdraw_proctor(integer, integer) TO proctor;

-- ---------------------------------------------------------------------------
-- 6. accountant: fees and payments only
-- ---------------------------------------------------------------------------
GRANT SELECT ON payment, exam, course, v_student_fees TO accountant;
GRANT SELECT (student_id, student_no, full_name)                                              ON student      TO accountant;
GRANT SELECT (registration_id, student_id, session_id, exam_id, status, fee_amount, fee_due_date) ON registration TO accountant;
GRANT INSERT ON payment TO accountant;
GRANT UPDATE (fee_amount, fee_due_date) ON registration TO accountant;
GRANT EXECUTE ON FUNCTION student_open_fees(integer) TO accountant;

-- ---------------------------------------------------------------------------
-- 7. student_portal: the student-facing application
-- ---------------------------------------------------------------------------
GRANT SELECT ON course, exam, exam_session, room, enrolment, registration, attempt, payment, appeal,
                v_exam_paper, v_upcoming_sessions TO student_portal;
GRANT SELECT (attempt_id, position, response_text, awarded_points, answered_at) ON answer TO student_portal;
GRANT INSERT (attempt_id, reason) ON appeal TO student_portal;
GRANT EXECUTE ON PROCEDURE register_for_session(integer, integer), cancel_registration(integer),
                           submit_attempt(integer), save_answer(integer, integer, text) TO student_portal;
GRANT EXECUTE ON FUNCTION student_open_fees(integer) TO student_portal;

-- ---------------------------------------------------------------------------
-- 8. auditor: read-only everywhere except the answer keys
-- ---------------------------------------------------------------------------
GRANT SELECT ON ALL TABLES IN SCHEMA exam TO auditor;
REVOKE SELECT ON answer_key FROM auditor;                    -- BR12
ALTER ROLE auditor SET default_transaction_read_only = on;   -- belt and braces: sessions of this role cannot write

-- ---------------------------------------------------------------------------
-- 9. Row-level security: a student only sees his or her own rows.
--    The portal runs  SET exam.student_id = '<id>'  after the student logs in.
--    Staff roles keep full access (their table privileges already limit what they can do).
--    The owner and the SECURITY DEFINER procedures are not filtered (table owners bypass RLS).
-- ---------------------------------------------------------------------------
CREATE FUNCTION portal_student_id() RETURNS integer
LANGUAGE sql STABLE SET search_path = exam, pg_temp
AS $$ SELECT nullif(current_setting('exam.student_id', true), '')::integer $$;
GRANT EXECUTE ON FUNCTION portal_student_id() TO student_portal;

DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['enrolment', 'registration', 'attempt', 'answer', 'payment', 'appeal'] LOOP
        EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
        EXECUTE format('CREATE POLICY staff_all ON %I FOR ALL TO exam_admin, lecturer, registrar_clerk, proctor, accountant, auditor USING (true) WITH CHECK (true)', t);
    END LOOP;
END
$$;

CREATE POLICY own_rows ON enrolment   FOR SELECT TO student_portal USING (student_id = portal_student_id());
CREATE POLICY own_rows ON registration FOR SELECT TO student_portal USING (student_id = portal_student_id());
CREATE POLICY own_rows ON attempt     FOR SELECT TO student_portal
    USING (registration_id IN (SELECT registration_id FROM registration WHERE student_id = portal_student_id()));
CREATE POLICY own_rows ON answer      FOR SELECT TO student_portal
    USING (attempt_id IN (SELECT a.attempt_id FROM attempt a JOIN registration r ON r.registration_id = a.registration_id
                          WHERE r.student_id = portal_student_id()));
CREATE POLICY own_rows ON payment     FOR SELECT TO student_portal
    USING (registration_id IN (SELECT registration_id FROM registration WHERE student_id = portal_student_id()));
CREATE POLICY own_rows ON appeal      FOR SELECT TO student_portal
    USING (attempt_id IN (SELECT a.attempt_id FROM attempt a JOIN registration r ON r.registration_id = a.registration_id
                          WHERE r.student_id = portal_student_id()));
CREATE POLICY own_rows_insert ON appeal FOR INSERT TO student_portal
    WITH CHECK (attempt_id IN (SELECT a.attempt_id FROM attempt a JOIN registration r ON r.registration_id = a.registration_id
                               WHERE r.student_id = portal_student_id()));
