-- 20_tests.sql
-- Tests all twelve business rules (BR1 to BR12) and the atomicity of the procedures.
--
-- For every rule:  1. prepare a valid starting state   2. try something that breaks the rule
--                  3. check the database rejected it   4. print PASS (or FAIL)
-- Valid operations are shown too, so the rules are not only "no".
-- Everything runs in ONE transaction that is rolled back at the end: the database is left untouched.
--
-- Run:   psql -v ON_ERROR_STOP=1 -f sql/20_tests.sql
-- Needs the full build (roles, views, seed, functions, triggers, procedures, security).

SET client_min_messages = notice;
SET search_path = exam, test_helpers, pg_temp;

BEGIN;
CREATE SCHEMA test_helpers;      -- helper functions live here and vanish with the rollback at the end

-- ===========================================================================
-- Test helpers (a temporary schema and temporary tables: they disappear with the transaction)
-- ===========================================================================
CREATE TEMP TABLE test_results (n serial, rule text, test text, result text, detail text);
CREATE TEMP TABLE fx (k text PRIMARY KEY, v bigint);

CREATE FUNCTION test_helpers.fx(p_key text) RETURNS integer LANGUAGE sql AS $$ SELECT v::integer FROM fx WHERE k = p_key $$;
CREATE FUNCTION test_helpers.set_fx(p_key text, p_val bigint) RETURNS void LANGUAGE sql AS
$$ INSERT INTO fx VALUES (p_key, p_val) ON CONFLICT (k) DO UPDATE SET v = excluded.v $$;

CREATE FUNCTION test_helpers.record(p_rule text, p_test text, p_ok boolean, p_detail text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO test_results (rule, test, result, detail)
    VALUES (p_rule, p_test, CASE WHEN p_ok THEN 'PASS' ELSE 'FAIL' END, p_detail);
    RAISE NOTICE '% % - % %', CASE WHEN p_ok THEN 'PASS' ELSE 'FAIL' END, p_rule, p_test,
        CASE WHEN p_detail IS NULL THEN '' ELSE '   [' || left(p_detail, 140) || ']' END;
END $$;

-- Runs a statement (optionally as another role). Returns NULL if it worked, otherwise the error message.
-- A failed statement is rolled back by its own savepoint.
CREATE FUNCTION test_helpers.try(p_sql text, p_role text DEFAULT NULL) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    v_msg text;
BEGIN
    IF p_role IS NOT NULL THEN EXECUTE format('SET LOCAL ROLE %I', p_role); END IF;
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        v_msg := SQLERRM;
    END;
    IF p_role IS NOT NULL THEN RESET ROLE; END IF;
    RETURN v_msg;
END $$;

-- The statement MUST be rejected, with an error that matches the pattern.
CREATE FUNCTION test_helpers.expect_error(p_rule text, p_test text, p_sql text, p_pattern text, p_role text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_msg text := test_helpers.try(p_sql, p_role);
BEGIN
    PERFORM test_helpers.record(p_rule, p_test, coalesce(v_msg ~* p_pattern, false), coalesce(v_msg, 'NO ERROR WAS RAISED'));
END $$;

-- The statement MUST work; then an optional check query (returning boolean) must be true.
CREATE FUNCTION test_helpers.expect_ok(p_rule text, p_test text, p_sql text, p_check text DEFAULT NULL, p_role text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_msg text := test_helpers.try(p_sql, p_role);
    v_ok  boolean := true;
BEGIN
    IF v_msg IS NOT NULL THEN
        PERFORM test_helpers.record(p_rule, p_test, false, 'unexpected error: ' || v_msg);
        RETURN;
    END IF;
    IF p_check IS NOT NULL THEN EXECUTE p_check INTO v_ok; END IF;
    PERFORM test_helpers.record(p_rule, p_test, coalesce(v_ok, false));
END $$;

CREATE FUNCTION test_helpers.check_that(p_rule text, p_test text, p_check text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_ok boolean;
BEGIN
    EXECUTE p_check INTO v_ok;
    PERFORM test_helpers.record(p_rule, p_test, coalesce(v_ok, false));
END $$;

-- Value of a query when run as another role (or the error text).
CREATE FUNCTION test_helpers.scalar_as(p_role text, p_sql text) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    v text;
BEGIN
    EXECUTE format('SET LOCAL ROLE %I', p_role);
    BEGIN
        EXECUTE p_sql INTO v;
    EXCEPTION WHEN OTHERS THEN
        v := 'ERROR: ' || SQLERRM;
    END;
    RESET ROLE;
    RETURN v;
END $$;

-- ===========================================================================
-- Fixture: one test exam with three questions, a second exam, six sessions, ten students
-- ===========================================================================
DO $$
DECLARE
    v_mcq record; v_num record; v_open record;
    v_e1 integer; v_e2 integer; v_e3 integer;
    v_s integer[]; v_i integer;
BEGIN
    SELECT q.question_id, qv.version_no INTO v_mcq FROM question q
      JOIN question_version qv ON qv.question_id = q.question_id AND qv.is_current
      JOIN topic t ON t.topic_id = q.topic_id
     WHERE t.department_id = 1 AND q.question_type = 'MCQ' AND q.is_active AND q.allows_multiple IS NOT TRUE
     ORDER BY q.question_id LIMIT 1;
    SELECT q.question_id, qv.version_no INTO v_num FROM question q
      JOIN question_version qv ON qv.question_id = q.question_id AND qv.is_current
      JOIN topic t ON t.topic_id = q.topic_id
     WHERE t.department_id = 1 AND q.question_type = 'NUMERIC' AND q.is_active
     ORDER BY q.question_id LIMIT 1;
    SELECT q.question_id, qv.version_no INTO v_open FROM question q
      JOIN question_version qv ON qv.question_id = q.question_id AND qv.is_current
      JOIN topic t ON t.topic_id = q.topic_id
     WHERE t.department_id = 1 AND q.question_type = 'OPEN_ENDED' AND q.is_active
     ORDER BY q.question_id LIMIT 1;
    PERFORM set_fx('q_mcq', v_mcq.question_id);  PERFORM set_fx('v_mcq', v_mcq.version_no);
    PERFORM set_fx('q_num', v_num.question_id);  PERFORM set_fx('v_num', v_num.version_no);
    PERFORM set_fx('q_open', v_open.question_id); PERFORM set_fx('v_open', v_open.version_no);

    -- test exams for course 1 (no sessions yet, so their questions can still be built)
    INSERT INTO exam (exam_code, title, course_id, prepared_by, duration_minutes)
    VALUES ('TEST-EXAM-1', 'Test exam 1', 1, 1, 60) RETURNING exam_id INTO v_e1;
    INSERT INTO exam (exam_code, title, course_id, prepared_by, duration_minutes)
    VALUES ('TEST-EXAM-2', 'Test exam 2 (no sessions)', 1, 1, 60) RETURNING exam_id INTO v_e2;
    INSERT INTO exam (exam_code, title, course_id, prepared_by, duration_minutes)
    VALUES ('TEST-EXAM-3', 'Test exam 3 (auto-marked only)', 1, 1, 60) RETURNING exam_id INTO v_e3;
    PERFORM set_fx('E1', v_e1); PERFORM set_fx('E2', v_e2); PERFORM set_fx('E3', v_e3);

    -- exam 1: MCQ, NUMERIC, OPEN_ENDED; points deliberately left out (the trigger fills them)
    INSERT INTO exam_question (exam_id, position, question_id, version_no) VALUES
        (v_e1, 1, v_mcq.question_id, v_mcq.version_no),
        (v_e1, 2, v_num.question_id, v_num.version_no),
        (v_e1, 3, v_open.question_id, v_open.version_no);
    INSERT INTO exam_question (exam_id, position, question_id, version_no) VALUES
        (v_e3, 1, v_mcq.question_id, v_mcq.version_no),
        (v_e3, 2, v_num.question_id, v_num.version_no);

    -- students: ten with an active enrolment in course 1, one without
    SELECT array_agg(student_id ORDER BY student_id) INTO v_s FROM (
        SELECT student_id FROM enrolment WHERE course_id = 1 AND status = 'ACTIVE' ORDER BY student_id LIMIT 10) x;
    FOR v_i IN 1..10 LOOP PERFORM set_fx('s' || v_i, v_s[v_i]); END LOOP;
    PERFORM set_fx('s_out', (SELECT student_id FROM student s
                             WHERE NOT EXISTS (SELECT 1 FROM enrolment e WHERE e.student_id = s.student_id
                                               AND e.course_id = 1 AND e.status = 'ACTIVE')
                             ORDER BY student_id LIMIT 1));
END $$;

-- sessions (made with the procedure, so each starts with its opening ledger movement)
DO $$
DECLARE
    v_id integer;
BEGIN
    CALL create_session(fx('E1'), 1, now() + interval '30 days', now() + interval '30 days 1 hour', 2,  v_id); PERFORM set_fx('S1', v_id);  -- tiny: capacity 2
    CALL create_session(fx('E1'), 3, now() + interval '31 days', now() + interval '31 days 1 hour', 60, v_id); PERFORM set_fx('S2', v_id);  -- 60 seats: needs 2 proctors
    CALL create_session(fx('E1'), 1, now() + interval '32 days', now() + interval '32 days 1 hour', 5,  v_id); PERFORM set_fx('S3', v_id);  -- main flow
    CALL create_session(fx('E1'), 1, now() - interval '2 days',  now() - interval '2 days' + interval '1 hour', 5, v_id); PERFORM set_fx('S4', v_id); -- already started
    CALL create_session(fx('E1'), 1, now() + interval '33 days', now() + interval '33 days 1 hour', 3,  v_id); PERFORM set_fx('S5', v_id);  -- atomicity test 1
    CALL create_session(fx('E3'), 1, now() + interval '34 days', now() + interval '34 days 1 hour', 5,  v_id); PERFORM set_fx('S6', v_id);  -- atomicity test 2
END $$;

-- ===========================================================================
-- BR9 (part 1): exam_question points are filled from the question's default and the exam total follows
-- ===========================================================================
SELECT check_that('BR9', 'trigger fills missing points from the question''s default points',
    format($q$SELECT (SELECT points FROM exam_question WHERE exam_id = %s AND position = 1)
                   = (SELECT default_points FROM question_version WHERE question_id = %s AND version_no = %s)$q$,
           fx('E1'), fx('q_mcq'), fx('v_mcq')));
SELECT check_that('BR9', 'exam total_points equals the sum of its exam-question points',
    format($q$SELECT (SELECT total_points FROM exam WHERE exam_id = %s)
                   = (SELECT sum(points) FROM exam_question WHERE exam_id = %s) AND
                      (SELECT total_points FROM exam WHERE exam_id = %s) > 0$q$, fx('E1'), fx('E1'), fx('E1')));

-- ===========================================================================
-- BR1: free seats stay between 0 and the capacity
-- ===========================================================================
DO $$
BEGIN
    PERFORM expect_error('BR1', 'changing free_seats directly is refused',
        format('UPDATE exam_session SET free_seats = 1 WHERE session_id = %s', fx('S1')), 'only change through the seat ledger');
    PERFORM expect_error('BR1', 'CHECK constraint: free seats below 0 are refused (backstop)',
        format($q$SET LOCAL exam.ledger_update = 'on'; UPDATE exam_session SET free_seats = -1 WHERE session_id = %s$q$, fx('S1')),
        'ck_session_free_seats');
    PERFORM expect_error('BR1', 'CHECK constraint: free seats above capacity are refused (backstop)',
        format($q$SET LOCAL exam.ledger_update = 'on'; UPDATE exam_session SET free_seats = 3 WHERE session_id = %s$q$, fx('S1')),
        'ck_session_free_seats');
    PERFORM expect_error('BR1', 'ledger movement that would push free seats above capacity is refused',
        format($q$INSERT INTO seat_movement (session_id, delta, reason) VALUES (%s, 1, 'OPENING')$q$, fx('S1')),
        'exceed capacity');
    PERFORM expect_error('BR1', 'ledger movement that would push free seats below 0 is refused',
        format($q$INSERT INTO seat_movement (session_id, delta, reason) VALUES (%s, -3, 'OPENING')$q$, fx('S1')),
        'is full');
    PERFORM expect_error('BR1', 'a session cannot be bigger than its room',
        format($q$INSERT INTO exam_session (exam_id, room_id, starts_at, ends_at, capacity)
                  VALUES (%s, 1, now() + interval '90 days', now() + interval '91 days', 31)$q$, fx('E1')),
        'larger than room');
    PERFORM check_that('BR1', 'a new session starts with all seats free',
        format('SELECT free_seats = 2 AND capacity = 2 FROM exam_session WHERE session_id = %s', fx('S1')));
END $$;

-- ===========================================================================
-- BR2: registration needs a free seat, a future session, an active enrolment, no other active registration
--      for the same exam; it consumes a seat
-- ===========================================================================
DO $$
BEGIN
    PERFORM expect_ok('BR2', 'VALID: an enrolled student registers for a future session with a free seat',
        format('CALL register_for_session(%s, %s)', fx('s1'), fx('S1')),
        format($q$SELECT free_seats = 1 FROM exam_session WHERE session_id = %s$q$, fx('S1')));
    PERFORM check_that('BR2', 'registration consumed exactly one seat and wrote one ledger row',
        format($q$SELECT (SELECT count(*) FROM seat_movement WHERE session_id = %s AND reason = 'REGISTER') = 1
                      AND (SELECT status FROM registration WHERE student_id = %s AND session_id = %s) = 'REGISTERED'$q$,
               fx('S1'), fx('s1'), fx('S1')));
    PERFORM expect_error('BR2', 'a student without an active enrolment in the course is refused',
        format('CALL register_for_session(%s, %s)', fx('s_out'), fx('S3')), 'no active enrolment');
    PERFORM expect_error('BR2', 'the same student cannot register twice for the same session',
        format('CALL register_for_session(%s, %s)', fx('s1'), fx('S1')), 'already has an active registration');
    PERFORM expect_error('BR2', 'the same student cannot register for another session of the same exam',
        format('CALL register_for_session(%s, %s)', fx('s1'), fx('S3')), 'already has an active registration');
    PERFORM expect_error('BR2', 'database backstop: a second active registration for one exam violates the unique index',
        format($q$INSERT INTO registration (student_id, session_id, exam_id, fee_amount, fee_due_date)
                  VALUES (%s, %s, %s, 100, current_date + 5)$q$, fx('s1'), fx('S3'), fx('E1')),
        'uq_registration_one_active_per_exam');
    PERFORM expect_error('BR2', 'a session that has already started is refused',
        format('CALL register_for_session(%s, %s)', fx('s2'), fx('S4')), 'not open for registration');
    PERFORM expect_ok('BR2', 'VALID: the last free seat is taken',
        format('CALL register_for_session(%s, %s)', fx('s2'), fx('S1')),
        format('SELECT free_seats = 0 FROM exam_session WHERE session_id = %s', fx('S1')));
    PERFORM expect_error('BR2', 'a full session is refused, and the message names the session, capacity and free seats',
        format('CALL register_for_session(%s, %s)', fx('s3'), fx('S1')), 'Session \d+ is full: capacity 2, free seats 0');
END $$;

-- ===========================================================================
-- BR6: every seat change is in the ledger; free seats equal the sum of the movements
-- ===========================================================================
DO $$
DECLARE
    v_r2 integer := (SELECT registration_id FROM registration WHERE student_id = fx('s2') AND session_id = fx('S1'));
BEGIN
    PERFORM expect_ok('BR6', 'VALID: cancelling a registration gives the seat back through a CANCEL ledger row',
        format('CALL cancel_registration(%s)', v_r2),
        format($q$SELECT free_seats = 1 AND (SELECT count(*) FROM seat_movement WHERE session_id = %s AND reason = 'CANCEL') = 1
                  FROM exam_session WHERE session_id = %s$q$, fx('S1'), fx('S1')));
    PERFORM check_that('BR6', 'free_seats = sum of ledger movements for the test session (2 - 1 - 1 + 1)',
        format('SELECT free_seats = (SELECT sum(delta) FROM seat_movement WHERE session_id = %s) FROM exam_session WHERE session_id = %s',
               fx('S1'), fx('S1')));
    PERFORM check_that('BR6', 'free_seats = sum of ledger movements for EVERY session in the database',
        'SELECT count(*) = 0 FROM exam_session s WHERE s.free_seats <> (SELECT coalesce(sum(delta), 0) FROM seat_movement m WHERE m.session_id = s.session_id)');
    PERFORM expect_error('BR6', 'a ledger row cannot be changed',
        format('UPDATE seat_movement SET delta = 5 WHERE session_id = %s', fx('S1')), 'append-only');
    PERFORM expect_error('BR6', 'a ledger row cannot be deleted',
        format('DELETE FROM seat_movement WHERE session_id = %s', fx('S1')), 'append-only');
    PERFORM expect_error('BR6', 'the capacity cannot be changed once the ledger started from it',
        format('UPDATE exam_session SET capacity = 3 WHERE session_id = %s', fx('S1')), 'capacity cannot change');
END $$;

-- ===========================================================================
-- BR2 again: after the cancellation the freed seat can be used, and the student may register again
-- ===========================================================================
DO $$
BEGIN
    PERFORM expect_ok('BR2', 'VALID: after cancelling, the student can register again (for another session of the exam)',
        format('CALL register_for_session(%s, %s)', fx('s2'), fx('S3')));
    PERFORM expect_ok('BR2', 'VALID: further students register for the main test session',
        format('CALL register_for_session(%s, %s); CALL register_for_session(%s, %s)', fx('s3'), fx('S3'), fx('s4'), fx('S3')),
        format('SELECT free_seats = 2 FROM exam_session WHERE session_id = %s', fx('S3')));
    PERFORM set_fx('r_a', (SELECT registration_id FROM registration WHERE student_id = fx('s2') AND session_id = fx('S3')));
    PERFORM set_fx('r_b', (SELECT registration_id FROM registration WHERE student_id = fx('s3') AND session_id = fx('S3')));
    PERFORM set_fx('r_c', (SELECT registration_id FROM registration WHERE student_id = fx('s4') AND session_id = fx('S3')));
END $$;

-- ===========================================================================
-- BR3: status transitions
-- ===========================================================================
DO $$
BEGIN
    PERFORM expect_error('BR3', 'REGISTERED -> SUBMITTED is refused',
        format($q$UPDATE registration SET status = 'SUBMITTED' WHERE registration_id = %s$q$, fx('r_b')), 'invalid status change');
    PERFORM expect_error('BR3', 'REGISTERED -> GRADED is refused',
        format($q$UPDATE registration SET status = 'GRADED' WHERE registration_id = %s$q$, fx('r_b')), 'invalid status change');
    PERFORM expect_error('BR3', 'ABSENT before the session is finalized is refused',
        format($q$UPDATE registration SET status = 'ABSENT' WHERE registration_id = %s$q$, fx('r_b')), 'only be set when the session is finalized');
    PERFORM expect_ok('BR3', 'VALID: REGISTERED -> CHECKED_IN (check-in opens the attempt with one answer per question)',
        format('CALL check_in(%s); CALL check_in(%s)', fx('r_a'), fx('r_c')),
        format($q$SELECT (SELECT status FROM registration WHERE registration_id = %s) = 'CHECKED_IN'
                      AND (SELECT count(*) FROM answer an JOIN attempt a USING (attempt_id) WHERE a.registration_id = %s) = 3$q$,
               fx('r_a'), fx('r_a')));
    PERFORM set_fx('a_a', (SELECT attempt_id FROM attempt WHERE registration_id = fx('r_a')));
    PERFORM set_fx('a_c', (SELECT attempt_id FROM attempt WHERE registration_id = fx('r_c')));
    PERFORM expect_error('BR3', 'going backwards (CHECKED_IN -> REGISTERED) is refused',
        format($q$UPDATE registration SET status = 'REGISTERED' WHERE registration_id = %s$q$, fx('r_a')), 'invalid status change');
    PERFORM expect_error('BR3', 'a CHECKED_IN registration cannot be cancelled',
        format('CALL cancel_registration(%s)', fx('r_a')), 'invalid status change');
END $$;

-- ===========================================================================
-- BR7 (part 1): finalizing fails while a registration is CHECKED_IN
-- ===========================================================================
SELECT expect_error('BR7', 'finalize fails while any registration is CHECKED_IN (message lists them)',
    format('CALL finalize_session(%s)', fx('S3')), 'still CHECKED_IN \(registration ids: \d+');

-- the students answer and submit (BR3: CHECKED_IN -> SUBMITTED)
DO $$
DECLARE
    v_key_mcq text; v_key_num text;
BEGIN
    SELECT key_value INTO v_key_mcq FROM answer_key WHERE question_id = fx('q_mcq') AND version_no = fx('v_mcq');
    SELECT key_value INTO v_key_num FROM answer_key WHERE question_id = fx('q_num') AND version_no = fx('v_num');
    CALL save_answer(fx('a_a'), 1, v_key_mcq);                         -- right
    CALL save_answer(fx('a_a'), 2, v_key_num);                         -- right
    CALL save_answer(fx('a_a'), 3, 'A long essay answer.');
    CALL save_answer(fx('a_c'), 1, chr(65 + (ascii(v_key_mcq) - 65 + 1) % 4));   -- wrong option
    CALL save_answer(fx('a_c'), 2, v_key_num);                         -- right
    CALL save_answer(fx('a_c'), 3, 'A shorter essay.');
    PERFORM expect_ok('BR3', 'VALID: CHECKED_IN -> SUBMITTED (answers are auto-marked, essays stay unmarked)',
        format('CALL submit_attempt(%s); CALL submit_attempt(%s)', fx('a_a'), fx('a_c')),
        format($q$SELECT (SELECT status FROM registration WHERE registration_id = %s) = 'SUBMITTED'
                      AND (SELECT awarded_points FROM answer WHERE attempt_id = %s AND position = 1) = (SELECT points FROM exam_question WHERE exam_id = %s AND position = 1)
                      AND (SELECT awarded_points FROM answer WHERE attempt_id = %s AND position = 1) = 0
                      AND (SELECT awarded_points FROM answer WHERE attempt_id = %s AND position = 3) IS NULL$q$,
               fx('r_a'), fx('a_a'), fx('E1'), fx('a_c'), fx('a_a')));
    PERFORM expect_error('BR3', 'an attempt cannot be submitted twice',
        format('CALL submit_attempt(%s)', fx('a_a')), 'already submitted');
    PERFORM expect_error('BR3', 'answers cannot be changed after submitting',
        format($q$CALL save_answer(%s, 1, 'A')$q$, fx('a_a')), 'not open for answers');
END $$;

-- ===========================================================================
-- BR7 (part 2): finalizing fails while an answer is unmarked
-- ===========================================================================
SELECT expect_error('BR7', 'finalize fails while any answer is unmarked (the essays)',
    format('CALL finalize_session(%s)', fx('S3')), 'answer\(s\) are still unmarked');

-- ===========================================================================
-- BR8: marking passes, total awarded points cannot exceed the exam question's points
-- ===========================================================================
DO $$
DECLARE
    v_p numeric := (SELECT points FROM exam_question WHERE exam_id = fx('E1') AND position = 3);   -- points of the essay question
    v_ans_a bigint := (SELECT answer_id FROM answer WHERE attempt_id = fx('a_a') AND position = 3);
    v_ans_c bigint := (SELECT answer_id FROM answer WHERE attempt_id = fx('a_c') AND position = 3);
    v_ans_m bigint := (SELECT answer_id FROM answer WHERE attempt_id = fx('a_a') AND position = 1);
BEGIN
    PERFORM set_fx('P', v_p::bigint);
    PERFORM expect_ok('BR8', 'VALID: first marking pass of 3 points',
        format('CALL mark_answer(%s, 3)', v_ans_a),
        format('SELECT awarded_points = 3 AND (SELECT count(*) FROM marking_pass WHERE attempt_id = %s AND position = 3) = 1 FROM answer WHERE answer_id = %s', fx('a_a'), v_ans_a));
    PERFORM expect_error('BR8', 'a pass that would push the total above the question''s points is refused',
        format('CALL mark_answer(%s, %s)', v_ans_a, v_p), 'Marking limit exceeded');
    PERFORM expect_ok('BR8', 'VALID: second pass brings the total exactly to the question''s points',
        format('CALL mark_answer(%s, %s)', v_ans_a, v_p - 3),
        format('SELECT awarded_points = %s AND (SELECT count(*) FROM marking_pass WHERE attempt_id = %s AND position = 3) = 2 FROM answer WHERE answer_id = %s', v_p, fx('a_a'), v_ans_a));
    PERFORM expect_error('BR8', 'a further pass on a full-marks answer is refused',
        format('CALL mark_answer(%s, 1)', v_ans_a), 'Marking limit exceeded');
    PERFORM expect_error('BR8', 'database backstop: inserting a marking pass directly cannot exceed the limit either',
        format($q$INSERT INTO marking_pass (attempt_id, position, pass_no, marker_id, points) VALUES (%s, 3, 9, 1, 1)$q$, fx('a_a')),
        'Marking limit exceeded');
    PERFORM expect_error('BR8', 'database backstop: awarded points above the question''s points are refused',
        format('UPDATE answer SET awarded_points = %s WHERE answer_id = %s', v_p + 1, v_ans_c), 'more than the question is worth');
    PERFORM expect_error('BR8', 'negative points are refused',
        format('CALL mark_answer(%s, -1)', v_ans_c), 'must be 0 or more');
    PERFORM expect_error('BR8', 'an automatically marked (multiple-choice) answer cannot be marked by hand',
        format('CALL mark_answer(%s, 1)', v_ans_m), 'marked automatically');
    PERFORM expect_ok('BR8', 'VALID: partial marks for the other student''s essay',
        format('CALL mark_answer(%s, 2, 2)', v_ans_c),
        format('SELECT awarded_points = 2 AND (SELECT marker_id FROM marking_pass WHERE attempt_id = %s AND position = 3) = 2 FROM answer WHERE answer_id = %s', fx('a_c'), v_ans_c));
END $$;

-- ===========================================================================
-- BR3 (cancellation window) and BR7 (success): the session has now started
-- ===========================================================================
UPDATE exam_session SET starts_at = now() - interval '1 hour', ends_at = now() + interval '1 hour' WHERE session_id = fx('S3');

SELECT expect_error('BR3', 'cancelling after the session started is refused',
    format('CALL cancel_registration(%s)', fx('r_b')), 'cannot cancel after the session started');

DO $$
DECLARE
    v_pts1 numeric := (SELECT points FROM exam_question WHERE exam_id = fx('E1') AND position = 1);
    v_pts2 numeric := (SELECT points FROM exam_question WHERE exam_id = fx('E1') AND position = 2);
BEGIN
    PERFORM expect_ok('BR7', 'VALID: finalize grades SUBMITTED, marks REGISTERED as ABSENT, closes the session',
        format('CALL finalize_session(%s)', fx('S3')),
        format($q$SELECT (SELECT status FROM exam_session WHERE session_id = %s) = 'FINALIZED'
                      AND (SELECT status FROM registration WHERE registration_id = %s) = 'GRADED'
                      AND (SELECT status FROM registration WHERE registration_id = %s) = 'GRADED'
                      AND (SELECT status FROM registration WHERE registration_id = %s) = 'ABSENT'$q$,
               fx('S3'), fx('r_a'), fx('r_c'), fx('r_b')));
    PERFORM check_that('BR7', 'the grade (final_score) is stored and equals the sum of the awarded points',
        format($q$SELECT (SELECT final_score FROM attempt WHERE attempt_id = %s) = %s + %s + %s
                      AND (SELECT final_score FROM attempt WHERE attempt_id = %s) = %s + 2
                      AND (SELECT final_score FROM attempt WHERE attempt_id = %s) = attempt_score(%s)$q$,
               fx('a_a'), v_pts1, v_pts2, fx('P'), fx('a_c'), v_pts2, fx('a_a'), fx('a_a')));
    PERFORM expect_error('BR7', 'a finalized session cannot be finalized again',
        format('CALL finalize_session(%s)', fx('S3')), 'cannot be finalized: its status is FINALIZED');
    PERFORM expect_error('BR3', 'GRADED is final: GRADED -> SUBMITTED is refused',
        format($q$UPDATE registration SET status = 'SUBMITTED' WHERE registration_id = %s$q$, fx('r_a')), 'invalid status change');
END $$;

-- ===========================================================================
-- BR4: later question revisions and default-point changes do not change old exams or grades
-- ===========================================================================
DO $$
DECLARE
    v_q integer; v_v integer; v_pts numeric; v_total numeric; v_att integer; v_score numeric; v_newv integer;
BEGIN
    SELECT question_id, version_no, points INTO v_q, v_v, v_pts FROM exam_question WHERE exam_id = 1 AND position = 1;
    SELECT total_points INTO v_total FROM exam WHERE exam_id = 1;
    SELECT attempt_id, final_score INTO v_att, v_score FROM attempt WHERE exam_id = 1 ORDER BY attempt_id LIMIT 1;
    SELECT max(version_no) + 1 INTO v_newv FROM question_version WHERE question_id = v_q;

    -- revise the question: a new version becomes current, and the old version's default points change
    UPDATE question_version SET is_current = false WHERE question_id = v_q AND is_current;
    INSERT INTO question_version (question_id, version_no, stem_text, default_points, author_id, is_current)
    VALUES (v_q, v_newv, 'Revised wording', v_pts + 7, 1, true);
    UPDATE question_version SET default_points = default_points + 100 WHERE question_id = v_q AND version_no = v_v;

    PERFORM check_that('BR4', 'the old exam still points at the old version with its original points',
        format('SELECT version_no = %s AND points = %s FROM exam_question WHERE exam_id = 1 AND position = 1', v_v, v_pts));
    PERFORM check_that('BR4', 'the old exam''s total points did not change',
        format('SELECT total_points = %s FROM exam WHERE exam_id = 1', v_total));
    PERFORM check_that('BR4', 'a grade that was already given did not change (stored grade = recomputed score)',
        format('SELECT final_score = %s AND attempt_score(%s) = %s FROM attempt WHERE attempt_id = %s', v_score, v_att, v_score, v_att));
    PERFORM expect_error('BR4', 'the text of a question version used by an exam cannot be edited',
        format($q$UPDATE question_version SET stem_text = 'edited' WHERE question_id = %s AND version_no = %s$q$, v_q, v_v), 'Create a new version');
    PERFORM expect_error('BR4', 'an exam that already has sessions cannot have its questions changed',
        'UPDATE exam_question SET points = points + 1 WHERE exam_id = 1 AND position = 1', 'questions are frozen');
END $$;

-- ===========================================================================
-- BR5: a proctor may withdraw only if at least one proctor per 40 seats (rounded up) remains
-- ===========================================================================
DO $$
BEGIN
    INSERT INTO proctor_assignment (instructor_id, session_id) VALUES (1, fx('S2')), (2, fx('S2'));     -- 60 seats need 2
    PERFORM expect_error('BR5', 'withdrawing from a 60-seat session with exactly 2 proctors is refused',
        format('CALL withdraw_proctor(1, %s)', fx('S2')), '60 seats need 2 proctor\(s\) and only 1 would remain');
    PERFORM expect_error('BR5', 'database backstop: a direct status update is refused too',
        format($q$UPDATE proctor_assignment SET status = 'WITHDRAWN' WHERE instructor_id = 1 AND session_id = %s$q$, fx('S2')), 'cannot withdraw');
    PERFORM expect_error('BR5', 'database backstop: deleting the assignment is refused too',
        format('DELETE FROM proctor_assignment WHERE instructor_id = 1 AND session_id = %s', fx('S2')), 'cannot withdraw');
    INSERT INTO proctor_assignment (instructor_id, session_id) VALUES (3, fx('S2'));
    PERFORM expect_ok('BR5', 'VALID: with a third proctor, one may withdraw (2 remain)',
        format('CALL withdraw_proctor(1, %s)', fx('S2')),
        format($q$SELECT status = 'WITHDRAWN' FROM proctor_assignment WHERE instructor_id = 1 AND session_id = %s$q$, fx('S2')));
    PERFORM expect_error('BR5', 'a second withdrawal would leave only 1 proctor and is refused',
        format('CALL withdraw_proctor(2, %s)', fx('S2')), 'only 1 would remain');
END $$;

-- ===========================================================================
-- BR9 (part 2): payments cannot exceed the fee; exam totals cannot be set by hand
-- ===========================================================================
DO $$
DECLARE
    v_fee numeric := (SELECT fee_amount FROM registration WHERE registration_id = fx('r_a'));
BEGIN
    PERFORM expect_ok('BR9', 'VALID: a payment below the fee',
        format($q$INSERT INTO payment (registration_id, amount, method) VALUES (%s, 50, 'CARD')$q$, fx('r_a')));
    PERFORM expect_error('BR9', 'a payment that would take the total above the fee is refused (message shows fee and paid)',
        format($q$INSERT INTO payment (registration_id, amount, method) VALUES (%s, %s, 'CARD')$q$, fx('r_a'), v_fee),
        'would exceed the fee: registration \d+ has a fee of 125.00, already paid 50.00');
    PERFORM expect_ok('BR9', 'VALID: the rest of the fee, exactly',
        format($q$INSERT INTO payment (registration_id, amount, method) VALUES (%s, %s, 'CASH')$q$, fx('r_a'), v_fee - 50),
        format('SELECT student_open_fees(%s) >= 0 AND (SELECT outstanding FROM v_student_fees WHERE registration_id = %s) = 0', fx('s2'), fx('r_a')));
    PERFORM expect_error('BR9', 'one more cent over the fee is refused',
        format($q$INSERT INTO payment (registration_id, amount, method) VALUES (%s, 0.01, 'CARD')$q$, fx('r_a')), 'would exceed the fee');
    PERFORM expect_error('BR9', 'an exam total that differs from the sum of its questions is refused',
        format('UPDATE exam SET total_points = 999 WHERE exam_id = %s', fx('E2')), 'must equal the sum');
    PERFORM expect_ok('BR9', 'VALID: questions added to an exam without sessions update its total',
        format('INSERT INTO exam_question (exam_id, position, question_id, version_no) VALUES (%s, 1, %s, %s), (%s, 2, %s, %s)',
               fx('E2'), fx('q_mcq'), fx('v_mcq'), fx('E2'), fx('q_num'), fx('v_num')),
        format('SELECT total_points = (SELECT sum(points) FROM exam_question WHERE exam_id = %s) AND total_points > 0 FROM exam WHERE exam_id = %s', fx('E2'), fx('E2')));
END $$;

-- ===========================================================================
-- BR10: referenced rows cannot be deleted; exam questions only while the exam has no sessions
-- ===========================================================================
DO $$
BEGIN
    PERFORM expect_error('BR10', 'a referenced student cannot be deleted',
        format('DELETE FROM student WHERE student_id = %s', fx('s1')), 'foreign key');
    PERFORM expect_error('BR10', 'a referenced instructor cannot be deleted', 'DELETE FROM instructor WHERE instructor_id = 1', 'foreign key');
    PERFORM expect_error('BR10', 'a referenced course cannot be deleted', 'DELETE FROM course WHERE course_id = 1', 'foreign key');
    PERFORM expect_error('BR10', 'a referenced room cannot be deleted', 'DELETE FROM room WHERE room_id = 1', 'foreign key');
    PERFORM expect_error('BR10', 'a referenced question cannot be deleted',
        format('DELETE FROM question WHERE question_id = %s', fx('q_mcq')), 'foreign key');
    PERFORM expect_error('BR10', 'a question version used by an exam cannot be deleted',
        format('DELETE FROM question_version WHERE question_id = %s AND version_no = %s', fx('q_mcq'), fx('v_mcq')), 'foreign key');
    PERFORM expect_error('BR10', 'an exam question of an exam WITH sessions cannot be deleted',
        format('DELETE FROM exam_question WHERE exam_id = %s AND position = 3', fx('E1')), 'already has sessions');
    PERFORM expect_ok('BR10', 'VALID: an exam question of an exam WITHOUT sessions can be deleted (and the total follows)',
        format('DELETE FROM exam_question WHERE exam_id = %s AND position = 2', fx('E2')),
        format('SELECT total_points = (SELECT sum(points) FROM exam_question WHERE exam_id = %s) FROM exam WHERE exam_id = %s', fx('E2'), fx('E2')));
END $$;

-- ===========================================================================
-- BR11: changes to answer keys, awarded points and grades are audited (old value, new value, user, time)
-- ===========================================================================
DO $$
DECLARE
    v_old text;
BEGIN
    SELECT key_value INTO v_old FROM answer_key WHERE question_id = fx('q_mcq') AND version_no = fx('v_mcq');
    PERFORM expect_ok('BR11', 'VALID: a lecturer changes an answer key',
        format($q$UPDATE answer_key SET key_value = 'Z' WHERE question_id = %s AND version_no = %s$q$, fx('q_mcq'), fx('v_mcq')),
        NULL, 'lecturer');
    PERFORM check_that('BR11', 'the key change is in audit_log with old value, new value (jsonb), user and time',
        format($q$SELECT count(*) = 1 FROM audit_log
                  WHERE table_name = 'answer_key' AND action = 'UPDATE'
                    AND old_value ->> 'key_value' = %L AND new_value ->> 'key_value' = 'Z'
                    AND jsonb_typeof(old_value) = 'object' AND jsonb_typeof(new_value) = 'object'
                    AND changed_by = session_user || ' (as lecturer)'
                    AND changed_at > now() - interval '1 minute'$q$, v_old));
    PERFORM check_that('BR11', 'awarded-points changes are audited (the two marking passes of the essay)',
        format($q$SELECT count(*) >= 2 FROM audit_log
                  WHERE table_name = 'answer' AND record_key = 'attempt_id=%s, position=3'
                    AND old_value ? 'awarded_points' AND new_value ? 'awarded_points'$q$, fx('a_a')));
    PERFORM check_that('BR11', 'the grade (final_score) set at finalization is audited, old value empty, new value the grade',
        format($q$SELECT count(*) = 1 FROM audit_log
                  WHERE table_name = 'attempt' AND record_key = 'attempt_id=%s'
                    AND old_value ->> 'final_score' IS NULL AND (new_value ->> 'final_score')::numeric = attempt_score(%s)$q$, fx('a_a'), fx('a_a')));
    PERFORM expect_error('BR11', 'an audit row cannot be changed', 'UPDATE audit_log SET action = ''DELETE''', 'append-only');
    PERFORM expect_error('BR11', 'an audit row cannot be deleted', 'DELETE FROM audit_log', 'append-only');
END $$;

-- ===========================================================================
-- BR12: only lecturers and administrators can read answer keys; others use the exam-paper view without keys
-- ===========================================================================
DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY['student_portal', 'registrar_clerk', 'proctor', 'accountant', 'auditor', 'clerk_a'] LOOP
        PERFORM expect_error('BR12', r || ' cannot read answer_key', 'SELECT count(*) FROM answer_key', 'permission denied', r);
    END LOOP;
    PERFORM check_that('BR12', 'lecturer can read answer_key',
        'SELECT test_helpers.scalar_as(''lecturer'', ''SELECT count(*) FROM answer_key'')::int > 0');
    PERFORM check_that('BR12', 'exam_admin can read answer_key',
        'SELECT test_helpers.scalar_as(''exam_admin'', ''SELECT count(*) FROM answer_key'')::int > 0');
    PERFORM check_that('BR12', 'the exam-paper view shows the key of a closed exam to a lecturer',
        'SELECT test_helpers.scalar_as(''lecturer'', ''SELECT count(answer_key) FROM v_exam_paper WHERE exam_id = 1'')::int > 0');
    PERFORM check_that('BR12', 'the same view shows NO key to a proctor, even for a closed exam',
        'SELECT test_helpers.scalar_as(''proctor'', ''SELECT count(answer_key) FROM v_exam_paper WHERE exam_id = 1'')::int = 0
            AND test_helpers.scalar_as(''proctor'', ''SELECT count(*) FROM v_exam_paper WHERE exam_id = 1'')::int > 0');
    PERFORM check_that('BR12', 'the same view shows NO key to a student, and none for an exam that is not closed (even to a lecturer)',
        format($q$SELECT test_helpers.scalar_as('student_portal', 'SELECT count(answer_key) FROM v_exam_paper')::int = 0
                      AND test_helpers.scalar_as('lecturer', 'SELECT count(answer_key) FROM v_exam_paper WHERE exam_id = %s')::int = 0$q$, fx('E1')));
    PERFORM expect_error('BR12', 'the seat ledger cannot be written directly, not even by a registrar clerk',
        format($q$INSERT INTO seat_movement (session_id, delta, reason) VALUES (%s, -1, 'OPENING')$q$, fx('S2')), 'permission denied', 'registrar_clerk');
    PERFORM expect_error('BR12', 'free_seats cannot be updated directly by a registrar clerk',
        format('UPDATE exam_session SET free_seats = 0 WHERE session_id = %s', fx('S2')), 'permission denied', 'registrar_clerk');
    PERFORM expect_ok('BR12', 'VALID: a registrar clerk registers a student through the procedure (it has the rights, the clerk does not)',
        format('CALL register_for_session(%s, %s)', fx('s5'), fx('S2')),
        format('SELECT free_seats = 59 FROM exam_session WHERE session_id = %s', fx('S2')), 'clerk_a');
    PERFORM expect_error('BR12', 'the auditor cannot write', 'UPDATE exam SET title = ''x''', 'permission denied', 'auditor');
    PERFORM set_config('exam.student_id', fx('s1')::text, true);
    PERFORM check_that('BR12', 'a student portal session sees only its own registrations (row-level security)',
        format($q$SELECT test_helpers.scalar_as('student_portal', 'SELECT count(*) FROM registration')::int
                      = (SELECT count(*) FROM registration WHERE student_id = %s)
                  AND (SELECT count(*) FROM registration WHERE student_id = %s) > 0$q$, fx('s1'), fx('s1')));
    PERFORM expect_error('BR12', 'a student portal session cannot act for another student',
        format('CALL register_for_session(%s, %s)', fx('s6'), fx('S5')), 'portal session belongs to student', 'student_portal');
    PERFORM set_config('exam.student_id', '', true);
END $$;

-- ===========================================================================
-- Atomicity (1): register_for_session fails AFTER the registration row was written; nothing may remain
-- ===========================================================================
CREATE FUNCTION zz_fail_ledger() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'simulated failure while writing the ledger'; END $$;
CREATE TRIGGER zz_fail_ledger BEFORE INSERT ON seat_movement FOR EACH ROW EXECUTE FUNCTION zz_fail_ledger();

DO $$
BEGIN
    PERFORM expect_error('ATOMIC', 'register_for_session fails halfway (registration inserted, ledger fails)',
        format('CALL register_for_session(%s, %s)', fx('s6'), fx('S5')), 'simulated failure');
    PERFORM check_that('ATOMIC', 'nothing remains: no registration, free seats unchanged, no ledger row',
        format($q$SELECT NOT EXISTS (SELECT 1 FROM registration WHERE student_id = %s AND session_id = %s)
                      AND (SELECT free_seats FROM exam_session WHERE session_id = %s) = 3
                      AND (SELECT count(*) FROM seat_movement WHERE session_id = %s) = 1$q$, fx('s6'), fx('S5'), fx('S5'), fx('S5')));
END $$;
DROP TRIGGER zz_fail_ledger ON seat_movement;
SELECT expect_ok('ATOMIC', 'VALID: with the fault removed the same call succeeds',
    format('CALL register_for_session(%s, %s)', fx('s6'), fx('S5')),
    format('SELECT free_seats = 2 FROM exam_session WHERE session_id = %s', fx('S5')));

-- ===========================================================================
-- Atomicity (2): finalize_session fails AFTER it already graded a registration; nothing may remain
-- ===========================================================================
DO $$
DECLARE
    v_key_mcq text; v_key_num text; v_att integer; v_ra integer;
BEGIN
    CALL register_for_session(fx('s7')::integer, fx('S6')::integer);
    CALL register_for_session(fx('s8')::integer, fx('S6')::integer);
    v_ra := (SELECT registration_id FROM registration WHERE student_id = fx('s7') AND session_id = fx('S6'));
    PERFORM set_fx('r_7', v_ra);
    PERFORM set_fx('r_8', (SELECT registration_id FROM registration WHERE student_id = fx('s8') AND session_id = fx('S6')));
    CALL check_in(v_ra);
    v_att := (SELECT attempt_id FROM attempt WHERE registration_id = v_ra);
    PERFORM set_fx('a_7', v_att);
    SELECT key_value INTO v_key_num FROM answer_key WHERE question_id = fx('q_num') AND version_no = fx('v_num');
    CALL save_answer(v_att, 2, v_key_num);
    CALL submit_attempt(v_att);
END $$;
CREATE FUNCTION zz_fail_absent() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status = 'ABSENT' THEN RAISE EXCEPTION 'simulated failure while marking a student absent'; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER zz_fail_absent BEFORE UPDATE OF status ON registration FOR EACH ROW EXECUTE FUNCTION zz_fail_absent();

DO $$
BEGIN
    PERFORM expect_error('ATOMIC', 'finalize_session fails halfway (session closed, grade stored, student graded, then absent fails)',
        format('CALL finalize_session(%s)', fx('S6')), 'Finalizing session \d+ failed and was rolled back: simulated failure');
    PERFORM check_that('ATOMIC', 'nothing remains: session open, student still SUBMITTED, other still REGISTERED, no grade, no audit row',
        format($q$SELECT (SELECT status FROM exam_session WHERE session_id = %s) = 'SCHEDULED'
                      AND (SELECT status FROM registration WHERE registration_id = %s) = 'SUBMITTED'
                      AND (SELECT status FROM registration WHERE registration_id = %s) = 'REGISTERED'
                      AND (SELECT final_score FROM attempt WHERE attempt_id = %s) IS NULL
                      AND NOT EXISTS (SELECT 1 FROM audit_log WHERE table_name = 'attempt' AND record_key = 'attempt_id=%s')$q$,
               fx('S6'), fx('r_7'), fx('r_8'), fx('a_7'), fx('a_7')));
END $$;
DROP TRIGGER zz_fail_absent ON registration;
SELECT expect_ok('ATOMIC', 'VALID: with the fault removed the same session finalizes',
    format('CALL finalize_session(%s)', fx('S6')),
    format($q$SELECT (SELECT status FROM exam_session WHERE session_id = %s) = 'FINALIZED'
                  AND (SELECT status FROM registration WHERE registration_id = %s) = 'GRADED'
                  AND (SELECT status FROM registration WHERE registration_id = %s) = 'ABSENT'$q$, fx('S6'), fx('r_7'), fx('r_8')));

-- ===========================================================================
-- Functions
-- ===========================================================================
SELECT check_that('FUNC', 'exam_item_analysis returns one row per question with the right counts',
    format($q$SELECT count(*) = 3 AND sum(answers) = 6 FROM exam_item_analysis(%s)$q$, fx('E1')));
SELECT check_that('FUNC', 'exam_item_analysis success rate of the multiple-choice question = 1 right out of 2 answers',
    format($q$SELECT success_rate = 0.5 FROM exam_item_analysis(%s) WHERE "position" = 1$q$, fx('E1')));
SELECT check_that('FUNC', 'student_open_fees: a student with an unpaid registration owes its fee',
    format($q$SELECT student_open_fees(%s) = (SELECT sum(fee_amount) FROM registration WHERE student_id = %s AND status NOT IN ('CANCELLED') AND registration_id NOT IN (SELECT registration_id FROM payment))$q$, fx('s6'), fx('s6')));

-- ===========================================================================
-- Result
-- ===========================================================================
SELECT n, rule, test, result FROM test_results ORDER BY n;
SELECT rule, count(*) AS tests, count(*) FILTER (WHERE result = 'PASS') AS passed, count(*) FILTER (WHERE result = 'FAIL') AS failed
FROM test_results GROUP BY rule ORDER BY rule;

DO $$
DECLARE
    v_failed integer;
BEGIN
    SELECT count(*) INTO v_failed FROM test_results WHERE result = 'FAIL';
    IF v_failed > 0 THEN
        RAISE EXCEPTION '% test(s) FAILED (see the table above)', v_failed;
    END IF;
    RAISE NOTICE 'ALL % TESTS PASSED', (SELECT count(*) FROM test_results);
END $$;

ROLLBACK;
