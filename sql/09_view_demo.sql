-- 09_view_demo.sql
-- Shows that exam.v_upcoming_sessions is updatable and that WITH CHECK OPTION rejects any change that
-- would move a row outside the view's filter. Prints PASS/FAIL per step; leaves the data unchanged.

SET search_path = exam, pg_temp;

CREATE TEMP TABLE view_demo (n serial, step text, ok boolean);

DO $$
DECLARE
    sid integer := 33;                       -- an upcoming session
    before_end timestamptz;
BEGIN
    SELECT ends_at INTO before_end FROM exam_session WHERE session_id = sid;

    -- 1. A change that keeps the row inside the filter is allowed.
    UPDATE v_upcoming_sessions SET ends_at = ends_at + interval '10 minutes' WHERE session_id = sid;
    INSERT INTO view_demo (step, ok) VALUES
        ('update through the view, row stays upcoming: allowed',
         (SELECT ends_at FROM exam_session WHERE session_id = sid) = before_end + interval '10 minutes');
    UPDATE v_upcoming_sessions SET ends_at = before_end WHERE session_id = sid;   -- put it back

    -- 2. Moving the session into the past would leave the view: rejected.
    BEGIN
        UPDATE v_upcoming_sessions
           SET starts_at = starts_at - interval '120 days', ends_at = ends_at - interval '120 days'
         WHERE session_id = sid;
        INSERT INTO view_demo (step, ok) VALUES ('update moving the session into the past: rejected', false);
    EXCEPTION WHEN with_check_option_violation THEN
        INSERT INTO view_demo (step, ok) VALUES ('update moving the session into the past: rejected', true);
    END;

    -- 3. Changing the status to FINALIZED would leave the view: rejected.
    BEGIN
        UPDATE v_upcoming_sessions SET status = 'FINALIZED' WHERE session_id = sid;
        INSERT INTO view_demo (step, ok) VALUES ('update setting status FINALIZED: rejected', false);
    EXCEPTION WHEN with_check_option_violation THEN
        INSERT INTO view_demo (step, ok) VALUES ('update setting status FINALIZED: rejected', true);
    END;

    -- 4. Inserting a row that is not upcoming through the view: rejected.
    BEGIN
        INSERT INTO v_upcoming_sessions (exam_id, room_id, starts_at, ends_at, capacity, free_seats, status)
        VALUES (1, 1, '2026-03-01 09:00+03', '2026-03-01 10:30+03', 30, 0, 'FINALIZED');
        INSERT INTO view_demo (step, ok) VALUES ('insert of a past, finalized session through the view: rejected', false);
    EXCEPTION WHEN with_check_option_violation THEN
        INSERT INTO view_demo (step, ok) VALUES ('insert of a past, finalized session through the view: rejected', true);
    END;

    -- 5. The data is back exactly as it was.
    INSERT INTO view_demo (step, ok) VALUES
        ('session data unchanged after the demo',
         (SELECT ends_at = before_end AND status = 'SCHEDULED' FROM exam_session WHERE session_id = sid));
END
$$;

SELECT n, step, CASE WHEN ok THEN 'PASS' ELSE 'FAIL' END AS result FROM view_demo ORDER BY n;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM view_demo WHERE NOT ok) THEN
        RAISE EXCEPTION 'View demo failed (see the table above)';
    END IF;
END
$$;
