-- 04_views.sql
-- The five required views, plus one helper function.
--
-- ASSUMPTIONS (the catalog wording was not available, so these are mine):
--   * "Today" for the sample data is 2026-12-10 (exam.snapshot_date()). Using a fixed date keeps every
--     "upcoming" result and expected row count the same no matter when the project is graded.
--     In a live system this function would simply return current_date.
--   * A student "registered" for a session = a registration that is not CANCELLED (it holds a seat).
--   * Pass mark = 50% of the exam's total points.
--   * An exam is "closed" when it has at least one session and every session is FINALIZED.
--     Only then does v_exam_paper show the answer key.

SET search_path = exam;

CREATE FUNCTION snapshot_date() RETURNS date
LANGUAGE sql IMMUTABLE
AS $$ SELECT DATE '2026-12-10' $$;

-- Capacity, registered students, free seats, proctors, and whether the session is understaffed (BR5).
CREATE VIEW v_session_occupancy AS
SELECT s.session_id,
       e.exam_code,
       s.starts_at,
       r.room_code,
       s.status,
       s.capacity,
       coalesce(reg.registered, 0)                              AS registered_students,
       s.free_seats,
       round(100.0 * coalesce(reg.registered, 0) / s.capacity, 1) AS percent_full,
       coalesce(p.assigned, 0)                                  AS assigned_proctors,
       ceil(s.capacity / 40.0)::int                             AS required_proctors,
       coalesce(p.assigned, 0) < ceil(s.capacity / 40.0)        AS understaffed
FROM exam_session s
JOIN exam e ON e.exam_id = s.exam_id
JOIN room r ON r.room_id = s.room_id
LEFT JOIN (SELECT session_id, count(*) AS registered
           FROM registration WHERE status <> 'CANCELLED' GROUP BY session_id) reg ON reg.session_id = s.session_id
LEFT JOIN (SELECT session_id, count(*) AS assigned
           FROM proctor_assignment WHERE status = 'ASSIGNED' GROUP BY session_id) p ON p.session_id = s.session_id;

-- Upcoming sessions. A plain one-table view with WITH CHECK OPTION: it can be updated through,
-- but an update that would push a row out of the filter (past date, or not SCHEDULED) is rejected.
-- (Demonstrated in sql/09_view_demo.sql.)
CREATE VIEW v_upcoming_sessions AS
SELECT session_id, exam_id, room_id, starts_at, ends_at, capacity, free_seats, status
FROM exam_session
WHERE status = 'SCHEDULED'
  AND (starts_at AT TIME ZONE 'Europe/Istanbul')::date > snapshot_date()
WITH CHECK OPTION;

-- Results per month: graded attempts, average score %, pass rate.
CREATE VIEW v_monthly_results AS
WITH scores AS (
    SELECT a.attempt_id,
           date_trunc('month', s.starts_at AT TIME ZONE 'Europe/Istanbul')::date AS month,
           100.0 * sum(an.awarded_points) / e.total_points                       AS score_pct
    FROM attempt a
    JOIN registration r  ON r.registration_id = a.registration_id
    JOIN exam_session s  ON s.session_id = r.session_id
    JOIN exam e          ON e.exam_id = a.exam_id
    JOIN answer an       ON an.attempt_id = a.attempt_id
    WHERE r.status = 'GRADED'
    GROUP BY a.attempt_id, month, e.total_points
)
SELECT month,
       count(*)                                  AS graded_attempts,
       round(avg(score_pct), 1)                  AS avg_score_pct,
       round(100.0 * avg((score_pct >= 50)::int), 1) AS pass_rate_pct,
       round(min(score_pct), 1)                  AS lowest_score_pct,
       round(max(score_pct), 1)                  AS highest_score_pct
FROM scores
GROUP BY month
ORDER BY month;

-- Fee, amount paid and outstanding amount per registration (and so per student).
CREATE VIEW v_student_fees AS
SELECT r.registration_id,
       st.student_id,
       st.student_no,
       st.full_name,
       e.exam_code,
       r.status                                      AS registration_status,
       r.fee_amount,
       coalesce(p.paid, 0)                           AS amount_paid,
       r.fee_amount - coalesce(p.paid, 0)            AS outstanding,
       r.fee_due_date,
       (r.fee_amount - coalesce(p.paid, 0) > 0 AND r.fee_due_date < snapshot_date()) AS overdue
FROM registration r
JOIN student st ON st.student_id = r.student_id
JOIN exam e     ON e.exam_id = r.exam_id
LEFT JOIN (SELECT registration_id, sum(amount) AS paid FROM payment GROUP BY registration_id) p
       ON p.registration_id = r.registration_id;

-- The exam paper: questions and options. The answer key column is filled in only when BOTH hold:
--   (1) the exam is closed (it has sessions and all of them are FINALIZED), and
--   (2) the reader is a lecturer or an administrator (BR12). Everybody else gets NULL.
-- (The roles are created in 02_roles.sql; the check runs when the view is queried.)
CREATE VIEW v_exam_paper AS
SELECT e.exam_id,
       e.exam_code,
       eq.position,
       q.question_code,
       q.question_type,
       eq.points,
       qv.stem_text,
       o.option_label,
       o.option_text,
       CASE WHEN c.closed AND (pg_has_role(current_user, 'lecturer', 'USAGE') OR pg_has_role(current_user, 'exam_admin', 'USAGE'))
            THEN ak.key_value END AS answer_key
FROM exam e
JOIN exam_question eq   ON eq.exam_id = e.exam_id
JOIN question q         ON q.question_id = eq.question_id
JOIN question_version qv ON qv.question_id = eq.question_id AND qv.version_no = eq.version_no
LEFT JOIN question_option o ON o.question_id = eq.question_id AND o.version_no = eq.version_no
LEFT JOIN answer_key ak     ON ak.question_id = eq.question_id AND ak.version_no = eq.version_no
CROSS JOIN LATERAL (
    SELECT EXISTS (SELECT 1 FROM exam_session s WHERE s.exam_id = e.exam_id)
       AND NOT EXISTS (SELECT 1 FROM exam_session s WHERE s.exam_id = e.exam_id AND s.status <> 'FINALIZED') AS closed
) c;
