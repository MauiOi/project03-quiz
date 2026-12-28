-- 13_procedures.sql
-- The four required procedures and five helper procedures.
--   exam.register_for_session(student_id, session_id)        [BR2, BR1, BR6]
--   exam.submit_attempt(attempt_id)                           [BR3]
--   exam.mark_answer(answer_id, points [, marker_id])         [BR8]
--   exam.finalize_session(session_id)                         [BR7, BR3]
-- Helpers: create_session, check_in, cancel_registration, withdraw_proctor, save_answer
--
-- HOW ATOMICITY WORKS HERE
--   Every procedure does its writes inside a nested  BEGIN ... EXCEPTION ... END  block. In PL/pgSQL such a
--   block is a savepoint: if anything in it fails, EVERYTHING the block wrote is undone, and the handler
--   re-raises a message that names the session / student / registration involved. Without the block the
--   failure would still abort the statement, but we could not catch low-level errors (for example a unique
--   violation caused by a concurrent session) and turn them into a clear message, and a caller that keeps
--   its own transaction open could not rely on the procedure having left nothing behind.
--   Validation (reading and locking) happens first; writes happen only inside the block.
--
--   All procedures are SECURITY DEFINER with a fixed search_path, so the roles only need EXECUTE on them:
--   they never need direct write access to the seat ledger or the balance.

SET search_path = exam;

-- ---------------------------------------------------------------------------
-- Create a session together with its opening ledger movement (balance = capacity).
-- ---------------------------------------------------------------------------
CREATE PROCEDURE create_session(p_exam_id integer, p_room_id integer,
                                p_starts_at timestamptz, p_ends_at timestamptz,
                                p_capacity integer, INOUT p_session_id integer DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
BEGIN
    BEGIN
        INSERT INTO exam_session (exam_id, room_id, starts_at, ends_at, capacity, free_seats, status)
        VALUES (p_exam_id, p_room_id, p_starts_at, p_ends_at, p_capacity, 0, 'SCHEDULED')
        RETURNING session_id INTO p_session_id;
        INSERT INTO seat_movement (session_id, delta, reason)
        VALUES (p_session_id, p_capacity, 'OPENING');
    EXCEPTION
        WHEN foreign_key_violation THEN
            RAISE EXCEPTION 'Cannot create the session: exam % or room % does not exist', p_exam_id, p_room_id
                USING ERRCODE = '23503';
    END;
END
$$;

-- ---------------------------------------------------------------------------
-- BR2: register a student for a session.
-- Needs: a free seat, a future session, an active enrolment in the exam's course, and no other active
-- registration for the same exam. Registering consumes one seat (registration + ledger movement together).
-- ---------------------------------------------------------------------------
CREATE PROCEDURE register_for_session(p_student_id integer, p_session_id integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
DECLARE
    v_sess   exam_session%ROWTYPE;
    v_exam   exam%ROWTYPE;
    v_reg_id integer;
    v_fee    numeric;
BEGIN
    PERFORM assert_portal_student(p_student_id);

    -- lock the session row: registrations for one session are processed one after the other
    SELECT * INTO v_sess FROM exam_session WHERE session_id = p_session_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Session % does not exist', p_session_id USING ERRCODE = '23503';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM student WHERE student_id = p_student_id) THEN
        RAISE EXCEPTION 'Student % does not exist', p_student_id USING ERRCODE = '23503';
    END IF;
    SELECT * INTO v_exam FROM exam WHERE exam_id = v_sess.exam_id;

    IF v_sess.status <> 'SCHEDULED' OR v_sess.starts_at <= now() THEN
        RAISE EXCEPTION 'Session % is not open for registration: it starts at % and its status is %',
            p_session_id, v_sess.starts_at, v_sess.status USING ERRCODE = '23514';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM enrolment
                   WHERE student_id = p_student_id AND course_id = v_exam.course_id AND status = 'ACTIVE') THEN
        RAISE EXCEPTION 'Student % has no active enrolment in course % (exam %)',
            p_student_id, v_exam.course_id, v_exam.exam_code USING ERRCODE = '23514';
    END IF;
    IF EXISTS (SELECT 1 FROM registration
               WHERE student_id = p_student_id AND exam_id = v_sess.exam_id
                 AND status NOT IN ('CANCELLED', 'ABSENT')) THEN
        RAISE EXCEPTION 'Student % already has an active registration for exam %', p_student_id, v_exam.exam_code
            USING ERRCODE = '23505';
    END IF;
    IF v_sess.free_seats <= 0 THEN
        RAISE EXCEPTION 'Session % is full: capacity %, free seats %', p_session_id, v_sess.capacity, v_sess.free_seats
            USING ERRCODE = '23514';
    END IF;

    v_fee := 100 + (v_exam.course_id % 4) * 25;
    BEGIN
        INSERT INTO registration (student_id, session_id, exam_id, status, fee_amount, fee_due_date)
        VALUES (p_student_id, p_session_id, v_sess.exam_id, 'REGISTERED', v_fee,
                least((now() AT TIME ZONE 'Europe/Istanbul')::date + 10,
                      (v_sess.starts_at AT TIME ZONE 'Europe/Istanbul')::date - 1))
        RETURNING registration_id INTO v_reg_id;
        INSERT INTO seat_movement (session_id, registration_id, delta, reason)
        VALUES (p_session_id, v_reg_id, -1, 'REGISTER');
    EXCEPTION
        WHEN unique_violation THEN
            RAISE EXCEPTION 'Student % already has an active registration for exam % (registered at the same moment by someone else)',
                p_student_id, v_exam.exam_code USING ERRCODE = '23505';
    END;
    RAISE NOTICE 'Student % registered for session % (registration %); % seat(s) left',
        p_student_id, p_session_id, v_reg_id, v_sess.free_seats - 1;
END
$$;

-- ---------------------------------------------------------------------------
-- Cancel a registration (only from REGISTERED, before the session starts: the BR3 trigger checks that)
-- and give the seat back through the ledger.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE cancel_registration(p_registration_id integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
DECLARE
    v_reg  registration%ROWTYPE;
    v_paid numeric;
BEGIN
    SELECT * INTO v_reg FROM registration WHERE registration_id = p_registration_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registration % does not exist', p_registration_id USING ERRCODE = '23503';
    END IF;
    PERFORM assert_portal_student(v_reg.student_id);
    PERFORM 1 FROM exam_session WHERE session_id = v_reg.session_id FOR UPDATE;
    SELECT coalesce(sum(amount), 0) INTO v_paid FROM payment WHERE registration_id = p_registration_id;
    BEGIN
        UPDATE registration SET status = 'CANCELLED',
                                fee_amount = v_paid            -- what was paid stays; nothing more is owed
        WHERE registration_id = p_registration_id;
        INSERT INTO seat_movement (session_id, registration_id, delta, reason)
        VALUES (v_reg.session_id, p_registration_id, 1, 'CANCEL');
    EXCEPTION
        WHEN OTHERS THEN
            RAISE EXCEPTION 'Cancelling registration % failed and was rolled back: %', p_registration_id, SQLERRM
                USING ERRCODE = SQLSTATE;
    END;
END
$$;

-- ---------------------------------------------------------------------------
-- Check a student in: REGISTERED -> CHECKED_IN, and open the attempt with one empty answer per exam question.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE check_in(p_registration_id integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
DECLARE
    v_reg registration%ROWTYPE;
    v_att integer;
BEGIN
    SELECT * INTO v_reg FROM registration WHERE registration_id = p_registration_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registration % does not exist', p_registration_id USING ERRCODE = '23503';
    END IF;
    IF v_reg.status <> 'REGISTERED' THEN
        RAISE EXCEPTION 'Registration % cannot be checked in: its status is % (it must be REGISTERED)',
            p_registration_id, v_reg.status USING ERRCODE = '23514';
    END IF;
    BEGIN
        UPDATE registration SET status = 'CHECKED_IN' WHERE registration_id = p_registration_id;
        INSERT INTO attempt (registration_id, exam_id) VALUES (p_registration_id, v_reg.exam_id)
        RETURNING attempt_id INTO v_att;
        INSERT INTO answer (attempt_id, exam_id, position)
        SELECT v_att, exam_id, position FROM exam_question WHERE exam_id = v_reg.exam_id;
    EXCEPTION
        WHEN OTHERS THEN
            RAISE EXCEPTION 'Check-in of registration % failed and was rolled back: %', p_registration_id, SQLERRM
                USING ERRCODE = SQLSTATE;
    END;
END
$$;

-- ---------------------------------------------------------------------------
-- A student writes (or rewrites) an answer while the attempt is open.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE save_answer(p_attempt_id integer, p_position integer, p_response text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
DECLARE
    v_status  registration_status;
    v_student integer;
BEGIN
    SELECT r.status, r.student_id INTO v_status, v_student
    FROM attempt a JOIN registration r ON r.registration_id = a.registration_id
    WHERE a.attempt_id = p_attempt_id FOR UPDATE OF r;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Attempt % does not exist', p_attempt_id USING ERRCODE = '23503';
    END IF;
    PERFORM assert_portal_student(v_student);
    IF v_status <> 'CHECKED_IN' THEN
        RAISE EXCEPTION 'Attempt % is not open for answers: its registration is %', p_attempt_id, v_status
            USING ERRCODE = '23514';
    END IF;
    UPDATE answer SET response_text = p_response, answered_at = now()
    WHERE attempt_id = p_attempt_id AND position = p_position;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Attempt % has no question at position %', p_attempt_id, p_position USING ERRCODE = '23503';
    END IF;
END
$$;

-- ---------------------------------------------------------------------------
-- BR3: submit an attempt. Multiple-choice, true/false and numeric answers are marked now against the
-- answer key; open-ended answers stay unmarked for a lecturer. CHECKED_IN -> SUBMITTED.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE submit_attempt(p_attempt_id integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
DECLARE
    v_reg_id  integer;
    v_status  registration_status;
    v_student integer;
    v_done    timestamptz;
    v_marked  integer;
BEGIN
    SELECT r.registration_id, r.status, r.student_id, a.submitted_at
      INTO v_reg_id, v_status, v_student, v_done
    FROM attempt a JOIN registration r ON r.registration_id = a.registration_id
    WHERE a.attempt_id = p_attempt_id FOR UPDATE OF a, r;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Attempt % does not exist', p_attempt_id USING ERRCODE = '23503';
    END IF;
    PERFORM assert_portal_student(v_student);
    IF v_done IS NOT NULL THEN
        RAISE EXCEPTION 'Attempt % was already submitted at %', p_attempt_id, v_done USING ERRCODE = '23514';
    END IF;
    IF v_status <> 'CHECKED_IN' THEN
        RAISE EXCEPTION 'Attempt % cannot be submitted: its registration is % (it must be CHECKED_IN)',
            p_attempt_id, v_status USING ERRCODE = '23514';
    END IF;

    BEGIN
        UPDATE answer an
           SET awarded_points = CASE WHEN answer_is_correct(q.question_type, an.response_text, ak.key_value, q.tolerance)
                                     THEN eq.points ELSE 0 END
        FROM exam_question eq
        JOIN question q   ON q.question_id = eq.question_id
        JOIN answer_key ak ON ak.question_id = eq.question_id AND ak.version_no = eq.version_no
        WHERE an.attempt_id = p_attempt_id
          AND eq.exam_id = an.exam_id AND eq.position = an.position
          AND q.question_type <> 'OPEN_ENDED';
        GET DIAGNOSTICS v_marked = ROW_COUNT;
        UPDATE attempt SET submitted_at = now() WHERE attempt_id = p_attempt_id;
        UPDATE registration SET status = 'SUBMITTED' WHERE registration_id = v_reg_id;
    EXCEPTION
        WHEN OTHERS THEN
            RAISE EXCEPTION 'Submitting attempt % failed and was rolled back: %', p_attempt_id, SQLERRM
                USING ERRCODE = SQLSTATE;
    END;
    RAISE NOTICE 'Attempt % submitted; % answer(s) marked automatically', p_attempt_id, v_marked;
END
$$;

-- ---------------------------------------------------------------------------
-- BR8: a lecturer awards points to an open-ended answer. Each call is one marking pass; the passes of an
-- answer may add up to at most the points of the exam question. If no marker is given, the pass is
-- credited to the instructor who prepared the exam.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE mark_answer(p_answer_id bigint, p_points numeric, p_marker_id integer DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
DECLARE
    a       record;
    v_total numeric;
    v_marker integer;
BEGIN
    SELECT an.attempt_id, an.position, eq.points, q.question_type, r.status, e.prepared_by
      INTO a
    FROM answer an
    JOIN exam_question eq ON eq.exam_id = an.exam_id AND eq.position = an.position
    JOIN question q       ON q.question_id = eq.question_id
    JOIN attempt att      ON att.attempt_id = an.attempt_id
    JOIN registration r   ON r.registration_id = att.registration_id
    JOIN exam e           ON e.exam_id = an.exam_id
    WHERE an.answer_id = p_answer_id
    FOR UPDATE OF an;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Answer % does not exist', p_answer_id USING ERRCODE = '23503';
    END IF;
    IF a.question_type <> 'OPEN_ENDED' THEN
        RAISE EXCEPTION 'Answer % belongs to a % question, which is marked automatically', p_answer_id, a.question_type
            USING ERRCODE = '23514';
    END IF;
    IF a.status <> 'SUBMITTED' THEN
        RAISE EXCEPTION 'Answer % cannot be marked: its registration is % (only SUBMITTED attempts are marked)',
            p_answer_id, a.status USING ERRCODE = '23514';
    END IF;
    IF p_points IS NULL OR p_points < 0 THEN
        RAISE EXCEPTION 'Points must be 0 or more (got %)', p_points USING ERRCODE = '23514';
    END IF;

    SELECT coalesce(sum(points), 0) INTO v_total
    FROM marking_pass WHERE attempt_id = a.attempt_id AND position = a.position;
    IF v_total + p_points > a.points THEN
        RAISE EXCEPTION 'Marking limit exceeded for answer %: the question is worth % points, earlier passes gave %, this pass would add % (total %)',
            p_answer_id, a.points, v_total, p_points, v_total + p_points USING ERRCODE = '23514';
    END IF;

    v_marker := coalesce(p_marker_id, a.prepared_by);
    BEGIN
        INSERT INTO marking_pass (attempt_id, position, pass_no, marker_id, points)
        VALUES (a.attempt_id, a.position,
                (SELECT coalesce(max(pass_no), 0) + 1 FROM marking_pass
                 WHERE attempt_id = a.attempt_id AND position = a.position),
                v_marker, p_points);
        UPDATE answer SET awarded_points = v_total + p_points WHERE answer_id = p_answer_id;
    EXCEPTION
        WHEN foreign_key_violation THEN
            RAISE EXCEPTION 'Marker % is not an instructor', v_marker USING ERRCODE = '23503';
    END;
END
$$;

-- ---------------------------------------------------------------------------
-- BR7: finalize a session, all or nothing.
--   * fails if any registration is still CHECKED_IN, or any answer of a submitted attempt is unmarked
--   * otherwise: SUBMITTED -> GRADED (the grade is stored in attempt.final_score), REGISTERED -> ABSENT,
--     and the session becomes FINALIZED
-- ---------------------------------------------------------------------------
CREATE PROCEDURE finalize_session(p_session_id integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
DECLARE
    v_sess      exam_session%ROWTYPE;
    v_checked   integer;
    v_ids       text;
    v_unmarked  integer;
    v_graded    integer;
    v_absent    integer;
BEGIN
    SELECT * INTO v_sess FROM exam_session WHERE session_id = p_session_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Session % does not exist', p_session_id USING ERRCODE = '23503';
    END IF;
    IF v_sess.status <> 'SCHEDULED' THEN
        RAISE EXCEPTION 'Session % cannot be finalized: its status is %', p_session_id, v_sess.status
            USING ERRCODE = '23514';
    END IF;

    SELECT count(*), string_agg(registration_id::text, ', ' ORDER BY registration_id)
      INTO v_checked, v_ids
    FROM registration WHERE session_id = p_session_id AND status = 'CHECKED_IN';
    IF v_checked > 0 THEN
        RAISE EXCEPTION 'Cannot finalize session %: % registration(s) are still CHECKED_IN (registration ids: %)',
            p_session_id, v_checked, v_ids USING ERRCODE = '23514';
    END IF;

    SELECT count(*) INTO v_unmarked
    FROM answer an
    JOIN attempt a      ON a.attempt_id = an.attempt_id
    JOIN registration r ON r.registration_id = a.registration_id
    WHERE r.session_id = p_session_id AND r.status = 'SUBMITTED' AND an.awarded_points IS NULL;
    IF v_unmarked > 0 THEN
        RAISE EXCEPTION 'Cannot finalize session %: % answer(s) are still unmarked', p_session_id, v_unmarked
            USING ERRCODE = '23514';
    END IF;

    BEGIN
        UPDATE exam_session SET status = 'FINALIZED' WHERE session_id = p_session_id;   -- first, so ABSENT is allowed below
        UPDATE attempt SET final_score = attempt_score(attempt_id)
        WHERE registration_id IN (SELECT registration_id FROM registration
                                  WHERE session_id = p_session_id AND status = 'SUBMITTED');
        UPDATE registration SET status = 'GRADED' WHERE session_id = p_session_id AND status = 'SUBMITTED';
        GET DIAGNOSTICS v_graded = ROW_COUNT;
        UPDATE registration SET status = 'ABSENT' WHERE session_id = p_session_id AND status = 'REGISTERED';
        GET DIAGNOSTICS v_absent = ROW_COUNT;
    EXCEPTION
        WHEN OTHERS THEN
            RAISE EXCEPTION 'Finalizing session % failed and was rolled back: %', p_session_id, SQLERRM
                USING ERRCODE = SQLSTATE;
    END;
    RAISE NOTICE 'Session % finalized: % graded, % absent', p_session_id, v_graded, v_absent;
END
$$;

-- ---------------------------------------------------------------------------
-- BR5: a proctor withdraws. Locking the session row first makes two withdrawals from the same session
-- queue up, so the "enough proctors remain" check always sees the other one's result.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE withdraw_proctor(p_instructor_id integer, p_session_id integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp
AS $$
BEGIN
    PERFORM 1 FROM exam_session WHERE session_id = p_session_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Session % does not exist', p_session_id USING ERRCODE = '23503';
    END IF;
    UPDATE proctor_assignment SET status = 'WITHDRAWN'
    WHERE instructor_id = p_instructor_id AND session_id = p_session_id AND status = 'ASSIGNED';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Instructor % is not an assigned proctor of session %', p_instructor_id, p_session_id
            USING ERRCODE = '23503';
    END IF;
END
$$;
