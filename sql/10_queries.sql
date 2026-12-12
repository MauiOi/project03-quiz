-- 10_queries.sql
-- The 20 required queries, in the catalog's order. Each is ONE SELECT statement (CTEs allowed).
-- Run on its own after the build:   psql -f sql/10_queries.sql
--
-- General assumptions (the original catalog wording was not available):
--   * Score % of an attempt = sum of awarded points / the exam's total points * 100. Pass mark = 50%.
--   * Success rate of a question version = average of (awarded points / points the exam gave it).
--   * "Upcoming" = exam.v_upcoming_sessions (SCHEDULED and later than exam.snapshot_date() = 2026-12-10).
--   * A registration "holds a seat" unless it is CANCELLED.

SET search_path = exam;

-- ======================================================================
-- 1. BUSINESS QUESTION: For every exam, how many questions and points does it have, and what score would
--    we expect from the success rate each question version had in marked answers from EARLIER exams?
--    "Earlier" = sessions that started before this exam's first session. Questions with no earlier answers
--    cannot be estimated, so covered_points shows how much of the exam the estimate covers.
-- EXPECTED ROWS: 30  (one per exam)
WITH first_start AS (
    SELECT exam_id, min(starts_at) AS first_start
    FROM exam_session
    GROUP BY exam_id
), marked AS (
    SELECT eq.question_id, eq.version_no, s.starts_at,
           an.awarded_points / eq.points AS ratio
    FROM answer an
    JOIN exam_question eq ON eq.exam_id = an.exam_id AND eq.position = an.position
    JOIN attempt a        ON a.attempt_id = an.attempt_id
    JOIN registration r   ON r.registration_id = a.registration_id
    JOIN exam_session s   ON s.session_id = r.session_id
    WHERE an.awarded_points IS NOT NULL
)
SELECT e.exam_code,
       count(eq.position)                                          AS questions,
       e.total_points,
       count(h.rate)                                               AS questions_with_history,
       round(sum(eq.points) FILTER (WHERE h.rate IS NOT NULL), 2)  AS covered_points,
       round(sum(eq.points * h.rate), 2)                           AS expected_score
FROM exam e
JOIN first_start f    ON f.exam_id = e.exam_id
JOIN exam_question eq ON eq.exam_id = e.exam_id
LEFT JOIN LATERAL (
    SELECT avg(m.ratio) AS rate
    FROM marked m
    WHERE m.question_id = eq.question_id
      AND m.version_no  = eq.version_no
      AND m.starts_at   < f.first_start
) h ON true
GROUP BY e.exam_id, e.exam_code, e.total_points
ORDER BY e.exam_code;

-- ======================================================================
-- 2. BUSINESS QUESTION: Which question versions had a success rate below 30% in a 2026 exam? Show the exam
--    and the version's author (name and email) so the author can be contacted.
-- EXPECTED ROWS: 27
WITH rates AS (
    SELECT eq.exam_id, eq.question_id, eq.version_no,
           count(*)                              AS answers,
           avg(an.awarded_points / eq.points)    AS success_rate
    FROM answer an
    JOIN exam_question eq ON eq.exam_id = an.exam_id AND eq.position = an.position
    WHERE an.awarded_points IS NOT NULL
    GROUP BY eq.exam_id, eq.question_id, eq.version_no
)
SELECT e.exam_code, q.question_code, r.version_no, r.answers,
       round(100 * r.success_rate, 1) AS success_pct,
       i.full_name AS author_name, i.email AS author_email
FROM rates r
JOIN exam e              ON e.exam_id = r.exam_id
JOIN question q          ON q.question_id = r.question_id
JOIN question_version qv ON qv.question_id = r.question_id AND qv.version_no = r.version_no
JOIN instructor i        ON i.instructor_id = qv.author_id
WHERE r.success_rate < 0.30
  AND EXISTS (SELECT 1 FROM exam_session s
              WHERE s.exam_id = e.exam_id
                AND extract(year FROM s.starts_at AT TIME ZONE 'Europe/Istanbul') = 2026)
ORDER BY success_pct, e.exam_code, q.question_code;

-- ======================================================================
-- 3a. BUSINESS QUESTION: Which students have never registered for any exam session? (LEFT JOIN ... IS NULL)
-- EXPECTED ROWS: 21
SELECT s.student_id, s.student_no, s.full_name, s.city
FROM student s
LEFT JOIN registration r ON r.student_id = s.student_id
WHERE r.registration_id IS NULL
ORDER BY s.student_id;

-- ======================================================================
-- 3b. Same question, written with NOT EXISTS. It must return exactly the same students as 3a.
-- EXPECTED ROWS: 21
SELECT s.student_id, s.student_no, s.full_name, s.city
FROM student s
WHERE NOT EXISTS (SELECT 1 FROM registration r WHERE r.student_id = s.student_id)
ORDER BY s.student_id;

-- ======================================================================
-- 4. BUSINESS QUESTION: For each month of 2026, how many attempts were graded, what was the average score
--    percentage, and what share passed (score of 50% or more)? Month = month of the session.
-- EXPECTED ROWS: 10  (months that had graded attempts)
WITH scores AS (
    SELECT a.attempt_id,
           date_trunc('month', s.starts_at AT TIME ZONE 'Europe/Istanbul')::date AS month,
           100.0 * sum(an.awarded_points) / e.total_points                       AS score_pct
    FROM attempt a
    JOIN registration r ON r.registration_id = a.registration_id
    JOIN exam_session s ON s.session_id = r.session_id
    JOIN exam e         ON e.exam_id = a.exam_id
    JOIN answer an      ON an.attempt_id = a.attempt_id
    WHERE r.status = 'GRADED'
      AND extract(year FROM s.starts_at AT TIME ZONE 'Europe/Istanbul') = 2026
    GROUP BY a.attempt_id, month, e.total_points
)
SELECT month,
       count(*)                                       AS graded_attempts,
       round(avg(score_pct), 1)                       AS avg_score_pct,
       round(100.0 * avg((score_pct >= 50)::int), 1) AS pass_rate_pct
FROM scores
GROUP BY month
ORDER BY month;

-- ======================================================================
-- 5. BUSINESS QUESTION: Who are the top three students in each course by average score percentage over the
--    exams of that course they sat? (window function; ties broken by student id)
-- EXPECTED ROWS: 45  (3 per course)
WITH attempt_scores AS (
    SELECT a.attempt_id, r.student_id, e.course_id,
           100.0 * sum(an.awarded_points) / e.total_points AS score_pct
    FROM attempt a
    JOIN registration r ON r.registration_id = a.registration_id
    JOIN exam e         ON e.exam_id = a.exam_id
    JOIN answer an      ON an.attempt_id = a.attempt_id
    WHERE r.status = 'GRADED'
    GROUP BY a.attempt_id, r.student_id, e.course_id, e.total_points
), ranked AS (
    SELECT course_id, student_id,
           round(avg(score_pct), 1) AS avg_score_pct,
           count(*)                 AS exams_sat,
           row_number() OVER (PARTITION BY course_id ORDER BY avg(score_pct) DESC, student_id) AS rank_in_course
    FROM attempt_scores
    GROUP BY course_id, student_id
)
SELECT c.course_code, c.title, rk.rank_in_course, s.student_no, s.full_name, rk.avg_score_pct, rk.exams_sat
FROM ranked rk
JOIN course c  ON c.course_id = rk.course_id
JOIN student s ON s.student_id = rk.student_id
WHERE rk.rank_in_course <= 3
ORDER BY c.course_code, rk.rank_in_course;

-- ======================================================================
-- 6. BUSINESS QUESTION: Which instructors did more marking passes than the average instructor who marks?
--    (average taken over all instructors with at least one marking pass)
-- EXPECTED ROWS: 6
WITH passes AS (
    SELECT marker_id, count(*) AS n
    FROM marking_pass
    GROUP BY marker_id
)
SELECT i.instructor_id, i.full_name, d.name AS department,
       p.n AS marking_passes,
       round((SELECT avg(n) FROM passes), 1) AS average_over_all_markers
FROM passes p
JOIN instructor i ON i.instructor_id = p.marker_id
JOIN department d ON d.department_id = i.department_id
WHERE p.n > (SELECT avg(n) FROM passes)
ORDER BY p.n DESC, i.instructor_id;

-- ======================================================================
-- 7. BUSINESS QUESTION: Which ACTIVE questions were not used in any exam held during the last 90 days of the
--    data? "Last 90 days of the data" = the 90 days up to the latest session in the data (2026-12-30);
--    "held" = a FINALIZED session.
-- EXPECTED ROWS: 195
WITH bounds AS (
    SELECT max(starts_at) AS last_session FROM exam_session
), recent_exams AS (
    SELECT DISTINCT s.exam_id
    FROM exam_session s
    CROSS JOIN bounds b
    WHERE s.status = 'FINALIZED'
      AND s.starts_at >  b.last_session - interval '90 days'
      AND s.starts_at <= b.last_session
)
SELECT q.question_id, q.question_code, t.name AS topic, q.question_type
FROM question q
JOIN topic t ON t.topic_id = q.topic_id
WHERE q.is_active
  AND NOT EXISTS (SELECT 1
                  FROM exam_question eq
                  JOIN recent_exams re ON re.exam_id = eq.exam_id
                  WHERE eq.question_id = q.question_id)
ORDER BY q.question_code;

-- ======================================================================
-- 8. BUSINESS QUESTION: Which exams have a stored total that differs from the sum of their exam-question
--    points (BR9)? This is a consistency check, so on correct data it returns nothing.
-- EXPECTED ROWS: 0
SELECT e.exam_code,
       e.total_points                       AS stored_total,
       coalesce(sum(eq.points), 0)          AS sum_of_exam_questions
FROM exam e
LEFT JOIN exam_question eq ON eq.exam_id = e.exam_id
GROUP BY e.exam_id, e.exam_code, e.total_points
HAVING e.total_points <> coalesce(sum(eq.points), 0)
ORDER BY e.exam_code;

-- ======================================================================
-- 9. BUSINESS QUESTION: For each upcoming exam, are there enough seats? Compare the students with an ACTIVE
--    enrolment in its course who have no active registration for it with the free seats over all its
--    upcoming sessions, and show the shortage. (Rows with SHORTAGE are the ones to act on.)
-- EXPECTED ROWS: 4  (one per upcoming exam; of these 2 show a shortage)
WITH upcoming_exams AS (
    SELECT exam_id, count(*) AS upcoming_sessions, sum(free_seats) AS free_seats
    FROM v_upcoming_sessions
    GROUP BY exam_id
), not_registered AS (
    SELECT ue.exam_id, count(*) AS students
    FROM upcoming_exams ue
    JOIN exam e       ON e.exam_id = ue.exam_id
    JOIN enrolment en ON en.course_id = e.course_id AND en.status = 'ACTIVE'
    WHERE NOT EXISTS (SELECT 1 FROM registration r
                      WHERE r.student_id = en.student_id
                        AND r.exam_id = ue.exam_id
                        AND r.status NOT IN ('CANCELLED', 'ABSENT'))
    GROUP BY ue.exam_id
)
SELECT e.exam_code,
       ue.upcoming_sessions,
       coalesce(nr.students, 0)                              AS active_students_not_registered,
       ue.free_seats,
       greatest(coalesce(nr.students, 0) - ue.free_seats, 0) AS shortage,
       CASE WHEN coalesce(nr.students, 0) > ue.free_seats THEN 'SHORTAGE' ELSE 'ENOUGH SEATS' END AS result
FROM upcoming_exams ue
JOIN exam e ON e.exam_id = ue.exam_id
LEFT JOIN not_registered nr ON nr.exam_id = ue.exam_id
ORDER BY shortage DESC, e.exam_code;

-- ======================================================================
-- 10. BUSINESS QUESTION: For every question with at least two versions, which version has the highest
--     success rate, and how far is that above (or below) the CURRENT version? Success rate uses all marked
--     answers to the version. A version nobody has answered yet has no rate.
-- EXPECTED ROWS: 41
WITH rates AS (
    SELECT eq.question_id, eq.version_no,
           avg(an.awarded_points / eq.points) AS success_rate
    FROM answer an
    JOIN exam_question eq ON eq.exam_id = an.exam_id AND eq.position = an.position
    WHERE an.awarded_points IS NOT NULL
    GROUP BY eq.question_id, eq.version_no
), multi AS (
    SELECT question_id
    FROM question_version
    GROUP BY question_id
    HAVING count(*) >= 2
)
SELECT q.question_code,
       best.version_no                                   AS best_version,
       round(100 * best.success_rate, 1)                 AS best_success_pct,
       qv.version_no                                     AS current_version,
       round(100 * cur.success_rate, 1)                  AS current_success_pct,
       round(100 * (best.success_rate - cur.success_rate), 1) AS best_minus_current_pts
FROM multi m
JOIN question q ON q.question_id = m.question_id
LEFT JOIN LATERAL (
    SELECT r.version_no, r.success_rate
    FROM rates r
    WHERE r.question_id = m.question_id
    ORDER BY r.success_rate DESC, r.version_no DESC
    LIMIT 1
) best ON true
JOIN question_version qv ON qv.question_id = m.question_id AND qv.is_current
LEFT JOIN rates cur ON cur.question_id = m.question_id AND cur.version_no = qv.version_no
ORDER BY q.question_code;

-- ======================================================================
-- 11. BUSINESS QUESTION: List every instructor with their coordinator and the headcount of their
--     department. (self-join instructor -> coordinator)
-- EXPECTED ROWS: 30  (one per instructor)
SELECT i.instructor_id,
       i.full_name                                           AS instructor,
       d.name                                                AS department,
       c.full_name                                           AS coordinator,
       count(*) OVER (PARTITION BY i.department_id)          AS department_headcount
FROM instructor i
JOIN department d        ON d.department_id = i.department_id
LEFT JOIN instructor c   ON c.instructor_id = i.coordinator_id
ORDER BY d.name, i.instructor_id;

-- ======================================================================
-- 12. BUSINESS QUESTION: Which upcoming sessions are more than 80% full, counting registered students?
-- EXPECTED ROWS: 3
SELECT u.session_id, e.exam_code, u.starts_at, u.capacity,
       reg.registered,
       round(100.0 * reg.registered / u.capacity, 1) AS percent_full
FROM v_upcoming_sessions u
JOIN exam e ON e.exam_id = u.exam_id
CROSS JOIN LATERAL (
    SELECT count(*) AS registered
    FROM registration r
    WHERE r.session_id = u.session_id AND r.status <> 'CANCELLED'
) reg
WHERE reg.registered > 0.8 * u.capacity
ORDER BY percent_full DESC, u.session_id;

-- ======================================================================
-- 13. BUSINESS QUESTION: On average, how many days pass between an appeal being submitted and decided,
--     per department and quarter (of the submission)? Only decided appeals count.
-- EXPECTED ROWS: 11
SELECT d.name AS department,
       to_char(ap.submitted_at AT TIME ZONE 'Europe/Istanbul', 'YYYY"-Q"Q') AS quarter,
       count(*) AS decided_appeals,
       round(avg(extract(epoch FROM ap.decided_at - ap.submitted_at) / 86400)::numeric, 1) AS avg_days_to_decision
FROM appeal ap
JOIN attempt a     ON a.attempt_id = ap.attempt_id
JOIN exam e        ON e.exam_id = a.exam_id
JOIN course c      ON c.course_id = e.course_id
JOIN department d  ON d.department_id = c.department_id
WHERE ap.decided_at IS NOT NULL
GROUP BY d.name, quarter
ORDER BY d.name, quarter;

-- ======================================================================
-- 14. BUSINESS QUESTION: Which students sat ALL the exams of a course? (relational division, nested NOT EXISTS)
--     "Exams of a course" = its exams that have been held (have a FINALIZED session); "sat" = has an attempt.
-- EXPECTED ROWS: 236  (student/course pairs)
SELECT s.student_no, s.full_name, c.course_code, c.title
FROM student s
CROSS JOIN course c
WHERE EXISTS (SELECT 1 FROM exam e
              WHERE e.course_id = c.course_id
                AND EXISTS (SELECT 1 FROM exam_session x WHERE x.exam_id = e.exam_id AND x.status = 'FINALIZED'))
  AND NOT EXISTS (
        SELECT 1 FROM exam e
        WHERE e.course_id = c.course_id
          AND EXISTS (SELECT 1 FROM exam_session x WHERE x.exam_id = e.exam_id AND x.status = 'FINALIZED')
          AND NOT EXISTS (SELECT 1
                          FROM attempt a
                          JOIN registration r ON r.registration_id = a.registration_id
                          WHERE r.student_id = s.student_id AND a.exam_id = e.exam_id))
ORDER BY c.course_code, s.student_no;

-- ======================================================================
-- 15. BUSINESS QUESTION: Which topics have active questions but were not examined in any 2026 exam, and
--     which topics are in both groups (active questions AND examined in 2026)? (EXCEPT and INTERSECT)
-- EXPECTED ROWS: 30  (5 not examined + 25 in both)
WITH active_topics AS (
    SELECT DISTINCT topic_id FROM question WHERE is_active
), exam_topics AS (
    SELECT DISTINCT q.topic_id
    FROM exam_question eq
    JOIN question q ON q.question_id = eq.question_id
    WHERE EXISTS (SELECT 1 FROM exam_session s
                  WHERE s.exam_id = eq.exam_id
                    AND extract(year FROM s.starts_at AT TIME ZONE 'Europe/Istanbul') = 2026)
)
SELECT t.topic_id, t.name, 'active questions, no 2026 exam' AS grp
FROM topic t
JOIN (SELECT topic_id FROM active_topics EXCEPT SELECT topic_id FROM exam_topics) x ON x.topic_id = t.topic_id
UNION ALL
SELECT t.topic_id, t.name, 'in both groups' AS grp
FROM topic t
JOIN (SELECT topic_id FROM active_topics INTERSECT SELECT topic_id FROM exam_topics) x ON x.topic_id = t.topic_id
ORDER BY grp, topic_id;

-- ======================================================================
-- 16. BUSINESS QUESTION: How much fee revenue (payments received) did 2026 bring, per department and course,
--     with a subtotal per department and a grand total? (ROLLUP)
-- EXPECTED ROWS: 21  (courses + department subtotals + 1 grand total)
SELECT CASE WHEN GROUPING(d.name) = 1 THEN 'GRAND TOTAL' ELSE d.name END AS department,
       CASE WHEN GROUPING(c.course_code) = 1 AND GROUPING(d.name) = 0 THEN 'subtotal'
            ELSE c.course_code END                                      AS course,
       sum(p.amount)                                                    AS fee_revenue
FROM payment p
JOIN registration r ON r.registration_id = p.registration_id
JOIN exam e         ON e.exam_id = r.exam_id
JOIN course c       ON c.course_id = e.course_id
JOIN department d   ON d.department_id = c.department_id
WHERE p.paid_at >= TIMESTAMPTZ '2026-01-01 00:00+03' AND p.paid_at < TIMESTAMPTZ '2027-01-01 00:00+03'
GROUP BY ROLLUP (d.name, c.course_code)
ORDER BY GROUPING(d.name), d.name, GROUPING(c.course_code), c.course_code;

-- ======================================================================
-- 17. BUSINESS QUESTION: What percentage of appeals were decided within seven days of submission, per month
--     of submission? (Appeals not yet decided count as not decided within seven days.)
-- EXPECTED ROWS: 11
SELECT to_char(submitted_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM') AS month,
       count(*)                                                        AS appeals,
       count(*) FILTER (WHERE decided_at IS NOT NULL
                          AND decided_at <= submitted_at + interval '7 days') AS decided_within_7_days,
       round(100.0 * count(*) FILTER (WHERE decided_at IS NOT NULL
                                        AND decided_at <= submitted_at + interval '7 days') / count(*), 1) AS pct_within_7_days
FROM appeal
GROUP BY month
ORDER BY month;

-- ======================================================================
-- 18. BUSINESS QUESTION: ABC classification of questions by how often they were answered in 2026. Sorted by
--     answer count, a question is class A while the questions BEFORE it have made up less than 80% of all
--     answers, class B while less than 95%, and class C for the rest.
-- EXPECTED ROWS: 142  (questions answered at least once: 92 A, 32 B, 18 C)
WITH counts AS (
    SELECT eq.question_id, count(*) AS answers
    FROM answer an
    JOIN exam_question eq ON eq.exam_id = an.exam_id AND eq.position = an.position
    JOIN attempt a        ON a.attempt_id = an.attempt_id
    JOIN registration r   ON r.registration_id = a.registration_id
    JOIN exam_session s   ON s.session_id = r.session_id
    WHERE extract(year FROM s.starts_at AT TIME ZONE 'Europe/Istanbul') = 2026
    GROUP BY eq.question_id
), cum AS (
    SELECT question_id, answers,
           sum(answers) OVER w                                    AS running,
           coalesce(sum(answers) OVER (w ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS before_this,
           sum(answers) OVER ()                                   AS total
    FROM counts
    WINDOW w AS (ORDER BY answers DESC, question_id)
)
SELECT q.question_code, c.answers,
       round(100.0 * c.running / c.total, 1) AS cumulative_pct,
       CASE WHEN c.before_this < 0.80 * c.total THEN 'A'
            WHEN c.before_this < 0.95 * c.total THEN 'B'
            ELSE 'C' END AS abc_class
FROM cum c
JOIN question q ON q.question_id = c.question_id
ORDER BY c.answers DESC, q.question_code;

-- ======================================================================
-- 19. BUSINESS QUESTION: Show the seat-ledger history of one session (session 33), with the number of free
--     seats after each movement (running balance). The last balance equals the session's free_seats.
-- EXPECTED ROWS: 30  (one per ledger movement of session 33)
SELECT m.movement_id, m.moved_at, m.reason, m.delta, m.registration_id,
       sum(m.delta) OVER (ORDER BY m.moved_at, m.movement_id) AS free_seats_after
FROM seat_movement m
WHERE m.session_id = 33
ORDER BY m.moved_at, m.movement_id;

-- ======================================================================
-- 20. BUSINESS QUESTION: Which fee payments were made after the due date? Show how many days late each was and
--     each student's total late amount. (days late = payment date minus due date, Istanbul time)
-- EXPECTED ROWS: 217  (one per late payment)
SELECT st.student_no, st.full_name, e.exam_code, p.payment_id,
       r.fee_due_date,
       (p.paid_at AT TIME ZONE 'Europe/Istanbul')::date                    AS paid_on,
       (p.paid_at AT TIME ZONE 'Europe/Istanbul')::date - r.fee_due_date   AS days_late,
       p.amount,
       sum(p.amount) OVER (PARTITION BY st.student_id)                     AS student_total_late_amount
FROM payment p
JOIN registration r ON r.registration_id = p.registration_id
JOIN student st     ON st.student_id = r.student_id
JOIN exam e         ON e.exam_id = r.exam_id
WHERE (p.paid_at AT TIME ZONE 'Europe/Istanbul')::date > r.fee_due_date
ORDER BY st.student_no, paid_on, p.payment_id;
