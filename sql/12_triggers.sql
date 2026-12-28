-- 12_triggers.sql
-- Triggers that keep the business rules true inside the database.
-- The four triggers required by the catalog are marked [CATALOG]; the others close gaps the
-- constraints cannot (BR3 to BR10). Installed AFTER the seed data on purpose: the seed writes
-- finished history (statuses, ledger, totals) directly and must not be re-judged by these rules.
--
-- Trigger functions are named tf_*, triggers trg_*. Triggers on one table fire in name order.

SET search_path = exam;

-- ===========================================================================
-- [CATALOG 1] After a seat_movement insert, update the session's free-seat balance (BR1, BR6)
-- ===========================================================================
CREATE FUNCTION tf_seat_movement_apply() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_cap  integer;
    v_free integer;
BEGIN
    SELECT capacity, free_seats INTO v_cap, v_free
    FROM exam_session WHERE session_id = NEW.session_id
    FOR UPDATE;                                   -- one balance change at a time per session
    IF v_free + NEW.delta < 0 THEN
        RAISE EXCEPTION 'Session % is full: capacity %, free seats %, movement %',
            NEW.session_id, v_cap, v_free, NEW.delta USING ERRCODE = '23514';
    END IF;
    IF v_free + NEW.delta > v_cap THEN
        RAISE EXCEPTION 'Session %: free seats would exceed capacity: capacity %, free seats %, movement %',
            NEW.session_id, v_cap, v_free, NEW.delta USING ERRCODE = '23514';
    END IF;
    PERFORM set_config('exam.ledger_update', 'on', true);   -- tells the guard below that this change is legitimate
    UPDATE exam_session SET free_seats = free_seats + NEW.delta WHERE session_id = NEW.session_id;
    PERFORM set_config('exam.ledger_update', 'off', true);
    RETURN NULL;
END $$;
CREATE TRIGGER trg_seat_movement_apply
    AFTER INSERT ON seat_movement
    FOR EACH ROW EXECUTE FUNCTION tf_seat_movement_apply();

-- The ledger is append-only (BR6): rows are never changed or removed.
CREATE FUNCTION tf_seat_movement_immutable() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'The seat ledger is append-only: movement % cannot be % (add a compensating movement instead)',
        OLD.movement_id, lower(TG_OP) USING ERRCODE = '42501';
END $$;
CREATE TRIGGER trg_seat_movement_immutable
    BEFORE UPDATE OR DELETE ON seat_movement
    FOR EACH ROW EXECUTE FUNCTION tf_seat_movement_immutable();

-- free_seats may only change through the ledger trigger; capacity is fixed once the ledger starts (BR1, BR6).
CREATE FUNCTION tf_session_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.free_seats IS DISTINCT FROM OLD.free_seats
       AND coalesce(current_setting('exam.ledger_update', true), 'off') <> 'on' THEN
        RAISE EXCEPTION 'Session %: free_seats can only change through the seat ledger (seat_movement), not directly',
            OLD.session_id USING ERRCODE = '42501';
    END IF;
    IF NEW.capacity IS DISTINCT FROM OLD.capacity THEN
        RAISE EXCEPTION 'Session %: capacity cannot change after the session is created (the seat ledger starts from it)',
            OLD.session_id USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_session_guard
    BEFORE UPDATE OF free_seats, capacity ON exam_session
    FOR EACH ROW EXECUTE FUNCTION tf_session_guard();

-- A session cannot hold more students than its room has seats.
CREATE FUNCTION tf_session_room_capacity() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_room_cap integer;
BEGIN
    SELECT capacity INTO v_room_cap FROM room WHERE room_id = NEW.room_id;
    IF NEW.capacity > v_room_cap THEN
        RAISE EXCEPTION 'Session capacity % is larger than room % (%) can hold', NEW.capacity, NEW.room_id, v_room_cap
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_session_room_capacity
    BEFORE INSERT OR UPDATE OF room_id, capacity ON exam_session
    FOR EACH ROW EXECUTE FUNCTION tf_session_room_capacity();

-- ===========================================================================
-- [CATALOG 2] Before a registration status update, reject invalid transitions (BR3)
--   REGISTERED -> CHECKED_IN -> SUBMITTED -> GRADED
--   REGISTERED -> CANCELLED   only before the session starts
--   REGISTERED -> ABSENT      only when the session is finalized
-- ===========================================================================
CREATE FUNCTION tf_registration_status() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_starts  timestamptz;
    v_sstatus session_status;
BEGIN
    IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
        RETURN NEW;
    END IF;
    SELECT starts_at, status INTO v_starts, v_sstatus FROM exam_session WHERE session_id = OLD.session_id;

    IF    OLD.status = 'REGISTERED' AND NEW.status = 'CHECKED_IN' THEN NULL;
    ELSIF OLD.status = 'CHECKED_IN' AND NEW.status = 'SUBMITTED'  THEN NULL;
    ELSIF OLD.status = 'SUBMITTED'  AND NEW.status = 'GRADED'     THEN NULL;
    ELSIF OLD.status = 'REGISTERED' AND NEW.status = 'CANCELLED'  THEN
        IF now() >= v_starts THEN
            RAISE EXCEPTION 'Registration %: cannot cancel after the session started (it started at %)',
                OLD.registration_id, v_starts USING ERRCODE = '23514';
        END IF;
    ELSIF OLD.status = 'REGISTERED' AND NEW.status = 'ABSENT'     THEN
        IF v_sstatus <> 'FINALIZED' THEN
            RAISE EXCEPTION 'Registration %: ABSENT can only be set when the session is finalized (session % is %)',
                OLD.registration_id, OLD.session_id, v_sstatus USING ERRCODE = '23514';
        END IF;
    ELSE
        RAISE EXCEPTION 'Registration %: invalid status change % -> % (allowed: REGISTERED -> CHECKED_IN -> SUBMITTED -> GRADED, REGISTERED -> CANCELLED, REGISTERED -> ABSENT)',
            OLD.registration_id, OLD.status, NEW.status USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_registration_status
    BEFORE UPDATE OF status ON registration
    FOR EACH ROW EXECUTE FUNCTION tf_registration_status();

-- ===========================================================================
-- [CATALOG 3] exam_question: fill missing points from the question's default and keep the exam total (BR4, BR9, BR10)
-- ===========================================================================
-- An exam that already has sessions is built: its questions are frozen, and cannot be deleted (BR10).
CREATE FUNCTION tf_exam_question_frozen() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_exam integer := CASE WHEN TG_OP = 'INSERT' THEN NEW.exam_id ELSE OLD.exam_id END;
BEGIN
    IF EXISTS (SELECT 1 FROM exam_session WHERE exam_id = v_exam) THEN
        RAISE EXCEPTION 'Exam % already has sessions, so its questions are frozen (cannot % an exam question)',
            v_exam, lower(TG_OP) USING ERRCODE = '23503';
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER trg_exam_question_a_frozen
    BEFORE INSERT OR UPDATE OR DELETE ON exam_question
    FOR EACH ROW EXECUTE FUNCTION tf_exam_question_frozen();

CREATE FUNCTION tf_exam_question_fill_points() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.points IS NULL THEN
        SELECT default_points INTO NEW.points
        FROM question_version
        WHERE question_id = NEW.question_id AND version_no = NEW.version_no;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_exam_question_b_fill_points
    BEFORE INSERT ON exam_question
    FOR EACH ROW EXECUTE FUNCTION tf_exam_question_fill_points();

CREATE FUNCTION tf_exam_total_recalc() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_exam integer;
BEGIN
    FOR v_exam IN SELECT DISTINCT x FROM unnest(ARRAY[
            CASE WHEN TG_OP <> 'DELETE' THEN NEW.exam_id END,
            CASE WHEN TG_OP <> 'INSERT' THEN OLD.exam_id END]) x WHERE x IS NOT NULL
    LOOP
        UPDATE exam SET total_points = (SELECT coalesce(sum(points), 0) FROM exam_question WHERE exam_id = v_exam)
        WHERE exam_id = v_exam;
    END LOOP;
    RETURN NULL;
END $$;
CREATE TRIGGER trg_exam_question_total
    AFTER INSERT OR UPDATE OR DELETE ON exam_question
    FOR EACH ROW EXECUTE FUNCTION tf_exam_total_recalc();

-- Nobody can set an exam total that differs from the sum of its exam-question points (BR9).
CREATE FUNCTION tf_exam_total_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_sum numeric;
BEGIN
    SELECT coalesce(sum(points), 0) INTO v_sum FROM exam_question WHERE exam_id = NEW.exam_id;
    IF NEW.total_points <> v_sum THEN
        RAISE EXCEPTION 'Exam %: total_points (%) must equal the sum of its exam-question points (%)',
            NEW.exam_id, NEW.total_points, v_sum USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_exam_total_guard
    BEFORE INSERT OR UPDATE OF total_points ON exam
    FOR EACH ROW EXECUTE FUNCTION tf_exam_total_guard();

-- A question version used by an exam keeps its wording: a change needs a new version (BR4).
CREATE FUNCTION tf_question_version_frozen() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.stem_text IS DISTINCT FROM OLD.stem_text
       AND EXISTS (SELECT 1 FROM exam_question WHERE question_id = OLD.question_id AND version_no = OLD.version_no) THEN
        RAISE EXCEPTION 'Question % version % is used in an exam; its text cannot change. Create a new version instead.',
            OLD.question_id, OLD.version_no USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_question_version_frozen
    BEFORE UPDATE OF stem_text ON question_version
    FOR EACH ROW EXECUTE FUNCTION tf_question_version_frozen();

-- ===========================================================================
-- Payments and marking limits (BR8, BR9)
-- ===========================================================================
CREATE FUNCTION tf_payment_limit() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_fee  numeric;
    v_paid numeric;
BEGIN
    SELECT fee_amount INTO v_fee FROM registration WHERE registration_id = NEW.registration_id FOR UPDATE;
    SELECT coalesce(sum(amount), 0) INTO v_paid
    FROM payment
    WHERE registration_id = NEW.registration_id AND payment_id IS DISTINCT FROM NEW.payment_id;
    IF v_paid + NEW.amount > v_fee THEN
        RAISE EXCEPTION 'Payment of % would exceed the fee: registration % has a fee of %, already paid %',
            NEW.amount, NEW.registration_id, v_fee, v_paid USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_payment_limit
    BEFORE INSERT OR UPDATE OF amount, registration_id ON payment
    FOR EACH ROW EXECUTE FUNCTION tf_payment_limit();

CREATE FUNCTION tf_marking_pass_limit() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_max   numeric;
    v_other numeric;
BEGIN
    SELECT eq.points INTO v_max
    FROM answer an
    JOIN exam_question eq ON eq.exam_id = an.exam_id AND eq.position = an.position
    WHERE an.attempt_id = NEW.attempt_id AND an.position = NEW.position;
    SELECT coalesce(sum(points), 0) INTO v_other
    FROM marking_pass
    WHERE attempt_id = NEW.attempt_id AND position = NEW.position AND pass_no IS DISTINCT FROM NEW.pass_no;
    IF v_other + NEW.points > v_max THEN
        RAISE EXCEPTION 'Marking limit exceeded for attempt %, question position %: worth % points, earlier passes gave %, this pass gives % (total %)',
            NEW.attempt_id, NEW.position, v_max, v_other, NEW.points, v_other + NEW.points USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_marking_pass_limit
    BEFORE INSERT OR UPDATE OF points ON marking_pass
    FOR EACH ROW EXECUTE FUNCTION tf_marking_pass_limit();

CREATE FUNCTION tf_answer_points_limit() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_max numeric;
BEGIN
    SELECT points INTO v_max FROM exam_question WHERE exam_id = NEW.exam_id AND position = NEW.position;
    IF NEW.awarded_points > v_max THEN
        RAISE EXCEPTION 'Answer (attempt %, position %): % awarded points is more than the question is worth (%)',
            NEW.attempt_id, NEW.position, NEW.awarded_points, v_max USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_answer_points_limit
    BEFORE INSERT OR UPDATE OF awarded_points ON answer
    FOR EACH ROW EXECUTE FUNCTION tf_answer_points_limit();

-- ===========================================================================
-- Proctors may only withdraw while at least 1 assigned proctor per 40 seats remains (BR5)
-- NOTE: this check reads the other rows without locking them, so two proctors withdrawing at the
-- same moment can both pass (write skew). Concurrency experiment 4 shows it and the fixes.
-- ===========================================================================
CREATE FUNCTION tf_proctor_withdraw() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_cap       integer;
    v_required  integer;
    v_remaining integer;
BEGIN
    IF TG_OP = 'UPDATE' AND NOT (OLD.status = 'ASSIGNED' AND NEW.status = 'WITHDRAWN') THEN
        RETURN NEW;
    END IF;
    IF OLD.status <> 'ASSIGNED' THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;
    SELECT capacity INTO v_cap FROM exam_session WHERE session_id = OLD.session_id;
    v_required := ceil(v_cap / 40.0)::int;
    SELECT count(*) INTO v_remaining
    FROM proctor_assignment
    WHERE session_id = OLD.session_id AND status = 'ASSIGNED' AND instructor_id <> OLD.instructor_id;
    IF v_remaining < v_required THEN
        RAISE EXCEPTION 'Proctor % cannot withdraw from session %: % seats need % proctor(s) and only % would remain',
            OLD.instructor_id, OLD.session_id, v_cap, v_required, v_remaining USING ERRCODE = '23514';
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER trg_proctor_withdraw
    BEFORE UPDATE OF status OR DELETE ON proctor_assignment
    FOR EACH ROW EXECUTE FUNCTION tf_proctor_withdraw();

-- ===========================================================================
-- [CATALOG 4] Audit changes to answer keys, awarded points and grades (BR11)
-- Writes old and new values as jsonb, with the user and the time.
-- SECURITY DEFINER so that roles without any access to audit_log still get their changes logged.
-- ===========================================================================
CREATE FUNCTION tf_audit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
    v_old jsonb := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
    v_new jsonb := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
    v_key text;
    v_who text;
BEGIN
    SELECT string_agg(k || '=' || (coalesce(v_new, v_old) ->> k), ', ')
      INTO v_key
    FROM unnest(string_to_array(TG_ARGV[0], ',')) k;
    v_who := CASE WHEN current_setting('role') NOT IN ('none', '')
                  THEN session_user || ' (as ' || current_setting('role') || ')'
                  ELSE session_user END;
    INSERT INTO audit_log (table_name, record_key, action, old_value, new_value, changed_by)
    VALUES (TG_TABLE_NAME, v_key, TG_OP, v_old, v_new, v_who);
    RETURN NULL;
END $$;

CREATE TRIGGER trg_audit_answer_key
    AFTER INSERT OR UPDATE OR DELETE ON answer_key
    FOR EACH ROW EXECUTE FUNCTION tf_audit('answer_key_id');
CREATE TRIGGER trg_audit_awarded_points
    AFTER UPDATE OF awarded_points ON answer
    FOR EACH ROW WHEN (OLD.awarded_points IS DISTINCT FROM NEW.awarded_points)
    EXECUTE FUNCTION tf_audit('attempt_id,position');
CREATE TRIGGER trg_audit_grade
    AFTER UPDATE OF final_score ON attempt
    FOR EACH ROW WHEN (OLD.final_score IS DISTINCT FROM NEW.final_score)
    EXECUTE FUNCTION tf_audit('attempt_id');

-- The audit log is append-only (assumption A5).
CREATE FUNCTION tf_audit_log_immutable() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'The audit log is append-only: audit row % cannot be %', OLD.audit_id, lower(TG_OP)
        USING ERRCODE = '42501';
END $$;
CREATE TRIGGER trg_audit_log_immutable
    BEFORE UPDATE OR DELETE ON audit_log
    FOR EACH ROW EXECUTE FUNCTION tf_audit_log_immutable();
