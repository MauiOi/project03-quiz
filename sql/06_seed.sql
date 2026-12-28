-- 06_seed.sql
-- Sample data for the S2 Quiz & Exam Platform, covering 1 Jan - 31 Dec 2026.
-- Fully deterministic: no random(), so every build produces the same rows.
-- "Today" for the story is 2026-12-10: sessions before it are FINALIZED, sessions after it are SCHEDULED.
-- Triggers are not installed yet when this runs, so the seat balance (free_seats) is computed here
-- from the ledger and must equal the ledger sum (BR6). 08_seed_checks.sql proves it.

SET search_path = exam, pg_temp;
SET client_min_messages = warning;

BEGIN;

-- Deterministic "random" helpers (temporary, vanish at the end of the session)
CREATE FUNCTION pg_temp.h(a bigint, b bigint) RETURNS bigint LANGUAGE sql IMMUTABLE AS
$$ SELECT (z3 * 16807) % 2147483647
   FROM (SELECT z2 # (z2 >> 7) AS z3
         FROM (SELECT (z1 * 69621 + 1) % 2147483647 AS z2
               FROM (SELECT z0 # (z0 >> 13) AS z1
                     FROM (SELECT (((a * 7919 + b * 104729 + 12345) % 2147483647) * 48271) % 2147483647 AS z0) s0) s1) s2) s3 $$;
CREATE FUNCTION pg_temp.rnd(a bigint, b bigint, n integer) RETURNS integer LANGUAGE sql IMMUTABLE AS
$$ SELECT (pg_temp.h(a, b) % n)::integer $$;

-- ---------------------------------------------------------------------------
-- Campuses, rooms, departments, instructors, students, courses, topics
-- ---------------------------------------------------------------------------
INSERT INTO campus (campus_id, name, city, address) VALUES
    (1, 'Main Campus',   'Istanbul', 'Ataturk Cd. 1, Sisli'),
    (2, 'Asian Campus',  'Istanbul', 'Bagdat Cd. 25, Kadikoy'),
    (3, 'Ankara Campus', 'Ankara',   'Universiteler Mh. 7, Cankaya');

INSERT INTO room (room_id, campus_id, room_code, capacity) VALUES
    (1, 1, 'A101', 30), (2, 1, 'A102', 40), (3, 1, 'A201', 60),  (4, 1, 'A202', 80),
    (5, 2, 'B101', 40), (6, 2, 'B102', 60), (7, 2, 'B201', 80),  (8, 2, 'B202', 120),
    (9, 3, 'C101', 30), (10, 3, 'C102', 60), (11, 3, 'C201', 100), (12, 3, 'C202', 120);

INSERT INTO department (department_id, name) VALUES
    (1, 'Computer Science'), (2, 'Mathematics'), (3, 'Physics'),
    (4, 'Business Administration'), (5, 'Electrical Engineering');

-- 30 instructors, 6 per department. The first of each department coordinates the others (recursive link).
INSERT INTO instructor (instructor_id, full_name, email, department_id, coordinator_id, is_active)
SELECT i,
       (ARRAY['Ahmet','Mehmet','Ayse','Fatma','Mustafa','Elif','Hasan','Zeynep','Ibrahim','Emine'])[1 + i % 10]
         || ' ' ||
       (ARRAY['Yilmaz','Kaya','Demir','Sahin','Celik','Yildiz','Ozturk','Aydin','Arslan','Dogan'])[1 + (i / 3) % 10],
       'instructor' || i || '@uni.example.edu',
       (i - 1) / 6 + 1,
       CASE WHEN (i - 1) % 6 = 0 THEN NULL
            WHEN (i - 1) % 6 <= 3 THEN ((i - 1) / 6) * 6 + 1
            ELSE ((i - 1) / 6) * 6 + 2 END,
       true
FROM generate_series(1, 30) i;

INSERT INTO student (student_id, student_no, full_name, email, city)
SELECT s, 'S2026' || lpad(s::text, 4, '0'),
       n.f || ' ' || n.l,
       lower(n.f) || '.' || lower(n.l) || s || '@student.example.edu',
       (ARRAY['Istanbul','Ankara','Izmir','Bursa','Antalya','Adana','Konya','Gaziantep','Kayseri','Trabzon','Eskisehir','Samsun'])[1 + (s * 5) % 12]
FROM generate_series(1, 200) s
CROSS JOIN LATERAL (
    SELECT (ARRAY['Ali','Veli','Ayse','Fatma','Mehmet','Zeynep','Emre','Elif','Can','Deniz',
                  'Burak','Selin','Mert','Ece','Kerem','Derya','Onur','Gizem','Cem','Melis'])[1 + (s * 7) % 20] AS f,
           (ARRAY['Yilmaz','Kaya','Demir','Sahin','Celik','Yildiz','Ozturk','Aydin','Arslan','Dogan',
                  'Kilic','Aslan','Cetin','Koc','Kurt','Ozdemir','Simsek','Polat','Gunes','Acar'])[1 + (s * 3 + s / 20) % 20] AS l
) n;

INSERT INTO course (course_id, course_code, title, credits, department_id) VALUES
    (1,  'CS201', 'Database Systems',    6, 1), (2,  'CS301', 'Algorithms',          6, 1), (3,  'CS302', 'Operating Systems', 6, 1),
    (4,  'MA101', 'Calculus I',          6, 2), (5,  'MA201', 'Linear Algebra',      6, 2), (6,  'MA301', 'Probability',       5, 2),
    (7,  'PH101', 'Mechanics',           6, 3), (8,  'PH102', 'Thermodynamics',      5, 3), (9,  'PH201', 'Electromagnetism',  6, 3),
    (10, 'BA101', 'Accounting',          5, 4), (11, 'BA201', 'Marketing',           5, 4), (12, 'BA202', 'Microeconomics',    5, 4),
    (13, 'EE101', 'Circuits',            6, 5), (14, 'EE201', 'Signals and Systems', 6, 5), (15, 'EE202', 'Digital Design',    6, 5);

INSERT INTO topic (topic_id, name, department_id) VALUES
    (1,'Relational model',1),(2,'SQL basics',1),(3,'Normalization',1),(4,'Transactions',1),(5,'Indexing',1),(6,'Query optimization',1),
    (7,'Limits',2),(8,'Derivatives',2),(9,'Integrals',2),(10,'Matrices',2),(11,'Eigenvalues',2),(12,'Random variables',2),
    (13,'Kinematics',3),(14,'Newton laws',3),(15,'Energy',3),(16,'Heat transfer',3),(17,'Electric fields',3),(18,'Magnetism',3),
    (19,'Balance sheet',4),(20,'Cash flow',4),(21,'Market research',4),(22,'Branding',4),(23,'Supply and demand',4),(24,'Elasticity',4),
    (25,'Ohm law',5),(26,'Kirchhoff laws',5),(27,'Fourier series',5),(28,'Sampling',5),(29,'Logic gates',5),(30,'Flip-flops',5);

-- ---------------------------------------------------------------------------
-- Enrolments: 4 courses per student, a 5th for even-numbered students (900 rows)
-- ---------------------------------------------------------------------------
INSERT INTO enrolment (enrolment_id, student_id, course_id, status, enrolled_on)
SELECT row_number() OVER (ORDER BY s, j), s, c,
       CASE WHEN (s * 7 + c) % 11 = 0 THEN 'DROPPED'
            WHEN (s * 3 + c) % 17 = 0 THEN 'COMPLETED'
            ELSE 'ACTIVE' END::enrolment_status,
       DATE '2026-01-02' + (s + c) % 3
FROM (
    SELECT s, j, ((s + CASE WHEN j < 4 THEN j * 4 ELSE 16 END - 1) % 15) + 1 AS c
    FROM generate_series(1, 200) s CROSS JOIN generate_series(0, 4) j
    WHERE j < 4 OR s % 2 = 0
) x;

-- ---------------------------------------------------------------------------
-- Question bank: 250 questions, 41 of them with two versions
-- ---------------------------------------------------------------------------
INSERT INTO question (question_id, question_code, topic_id, question_type, is_active,
                      allows_multiple, unit, tolerance, max_words)
SELECT q, 'Q' || lpad(q::text, 4, '0'), ((q - 1) % 30) + 1, x.t,
       q % 13 <> 0,
       CASE WHEN x.t = 'MCQ'        THEN q % 5 = 0 END,
       CASE WHEN x.t = 'NUMERIC'    THEN (ARRAY['kg','m','s','%','J'])[1 + q % 5] END,
       CASE WHEN x.t = 'NUMERIC'    THEN 0.5 END,
       CASE WHEN x.t = 'OPEN_ENDED' THEN 150 + (q % 4) * 50 END
FROM generate_series(1, 250) q
CROSS JOIN LATERAL (
    SELECT (CASE WHEN q % 20 < 9  THEN 'MCQ'
                 WHEN q % 20 < 13 THEN 'TRUE_FALSE'
                 WHEN q % 20 < 16 THEN 'NUMERIC'
                 ELSE 'OPEN_ENDED' END)::question_type AS t
) x;

INSERT INTO question_version (question_id, version_no, stem_text, default_points, author_id, created_at, is_current)
SELECT q.question_id, v,
       t.name || ' (' || q.question_type || ') question ' || q.question_code || ', version ' || v,
       b.base + CASE WHEN v = 2 AND q.question_id % 4 = 0 THEN 1 ELSE 0 END,
       (t.department_id - 1) * 6 + 1 + ((q.question_id + v - 1) % 6),
       CASE v WHEN 1 THEN TIMESTAMPTZ '2026-01-02 09:00+03' ELSE TIMESTAMPTZ '2026-06-10 09:00+03' END,
       (v = 2) OR (q.question_id % 6 <> 0)
FROM question q
JOIN topic t ON t.topic_id = q.topic_id
CROSS JOIN LATERAL generate_series(1, CASE WHEN q.question_id % 6 = 0 THEN 2 ELSE 1 END) v
CROSS JOIN LATERAL (
    SELECT CASE q.question_type WHEN 'MCQ' THEN 2 + q.question_id % 2
                                WHEN 'TRUE_FALSE' THEN 1 + q.question_id % 2
                                WHEN 'NUMERIC' THEN 3 + q.question_id % 2
                                ELSE 8 + (q.question_id % 2) * 2 END AS base
) b;

INSERT INTO question_option (question_id, version_no, option_label, option_text)
SELECT qv.question_id, qv.version_no, chr(64 + n),
       CASE WHEN q.question_type = 'TRUE_FALSE' THEN CASE n WHEN 1 THEN 'True' ELSE 'False' END
            ELSE 'Option ' || chr(64 + n) || ' of ' || q.question_code || ' v' || qv.version_no END
FROM question_version qv
JOIN question q ON q.question_id = qv.question_id
CROSS JOIN LATERAL generate_series(1, CASE q.question_type
        WHEN 'MCQ' THEN CASE WHEN q.question_id % 4 = 0 THEN 5 ELSE 4 END
        WHEN 'TRUE_FALSE' THEN 2 ELSE 0 END) n;

INSERT INTO answer_key (answer_key_id, question_id, version_no, key_value, updated_at)
SELECT row_number() OVER (ORDER BY qv.question_id, qv.version_no), qv.question_id, qv.version_no,
       CASE q.question_type
            WHEN 'MCQ'        THEN CASE WHEN q.allows_multiple THEN 'A,C' ELSE chr(65 + q.question_id % 4) END
            WHEN 'TRUE_FALSE' THEN CASE WHEN q.question_id % 2 = 0 THEN 'A' ELSE 'B' END
            WHEN 'NUMERIC'    THEN round(10 + (q.question_id * 13) % 900 + ((q.question_id * 7) % 10) / 10.0, 1)::text
            ELSE 'Model answer for ' || q.question_code || ' v' || qv.version_no END,
       qv.created_at
FROM question_version qv
JOIN question q ON q.question_id = qv.question_id;

-- ---------------------------------------------------------------------------
-- Exams: 30 (26 already held, 4 upcoming in December)
-- ---------------------------------------------------------------------------
CREATE TEMP TABLE exam_plan AS
SELECT i AS exam_id,
       CASE WHEN i <= 26 THEN DATE '2026-02-02' + (i - 1) * 12
            ELSE (ARRAY[DATE '2026-12-14', DATE '2026-12-18', DATE '2026-12-23', DATE '2026-12-29'])[i - 26] END AS first_date
FROM generate_series(1, 30) i;

INSERT INTO exam (exam_id, exam_code, title, course_id, prepared_by, duration_minutes, total_points, created_at)
SELECT p.exam_id, 'EX2026-' || lpad(p.exam_id::text, 3, '0'),
       c.title || CASE WHEN p.exam_id <= 15 THEN ' Midterm' ELSE ' Final' END,
       c.course_id,
       (c.department_id - 1) * 6 + 1 + (p.exam_id % 6),
       (ARRAY[60, 90, 120])[1 + p.exam_id % 3],
       0,
       (least(p.first_date - 14, DATE '2026-12-01') + TIME '10:00') AT TIME ZONE 'Europe/Istanbul'
FROM exam_plan p
JOIN course c ON c.course_id = ((p.exam_id - 1) % 15) + 1;

-- Exam questions: 4 two-version questions + 6 (or 8) others from the exam's own department.
-- Neighbouring exams of a department overlap, so a question has earlier answers to learn a success rate from.
-- An exam built before 2026-06-10 uses version 1 of a revised question, a later one uses version 2 (BR4).
CREATE TEMP TABLE eq_pick AS
WITH ex AS (
    SELECT e.exam_id, e.created_at AS built_at, c.department_id AS dept,
           row_number() OVER (PARTITION BY c.department_id ORDER BY e.exam_id) - 1 AS ord,
           CASE WHEN e.exam_id % 3 = 0 THEN 8 ELSE 6 END AS n_other
    FROM exam e JOIN course c ON c.course_id = e.course_id
), qd AS (
    SELECT q.question_id, t.department_id AS dept, (q.question_id % 6 = 0) AS two_ver,
           row_number() OVER (PARTITION BY t.department_id, (q.question_id % 6 = 0) ORDER BY q.question_id) - 1 AS idx,
           count(*)     OVER (PARTITION BY t.department_id, (q.question_id % 6 = 0)) AS cnt
    FROM question q JOIN topic t ON t.topic_id = q.topic_id
    WHERE t.topic_id % 6 <> 1        -- the first topic of each department is never examined (gives query 15 something to find)
)
SELECT ex.exam_id, qd.question_id, qd.two_ver, ex.built_at
FROM ex JOIN qd ON qd.dept = ex.dept
WHERE (qd.two_ver     AND ((qd.idx - ex.ord * 4) % qd.cnt + qd.cnt) % qd.cnt < 4)
   OR (NOT qd.two_ver AND ((qd.idx - ex.ord * 3) % qd.cnt + qd.cnt) % qd.cnt < ex.n_other);   -- stride 3: consecutive exams of a department share questions

INSERT INTO exam_question (exam_id, position, question_id, version_no, points)
SELECT p.exam_id, p.pos, p.question_id, p.v,
       qv.default_points + CASE WHEN (p.exam_id + p.pos) % 9 = 0 THEN 1 ELSE 0 END   -- some exams give more than the bank default
FROM (
    SELECT k.exam_id, k.question_id,
           row_number() OVER (PARTITION BY k.exam_id ORDER BY pg_temp.rnd(k.question_id, k.exam_id, 1000000), k.question_id) AS pos,
           CASE WHEN k.two_ver AND k.built_at >= TIMESTAMPTZ '2026-06-10 09:00+03' THEN 2 ELSE 1 END AS v
    FROM eq_pick k
) p
JOIN question_version qv ON qv.question_id = p.question_id AND qv.version_no = p.v;

UPDATE exam e SET total_points = t.total
FROM (SELECT exam_id, sum(points) AS total FROM exam_question GROUP BY exam_id) t
WHERE t.exam_id = e.exam_id;

-- ---------------------------------------------------------------------------
-- Sessions: 40 (32 held, 8 upcoming)
-- ---------------------------------------------------------------------------
CREATE TEMP TABLE sess_plan AS
SELECT row_number() OVER (ORDER BY d, hr) AS session_id, exam_id, sn, d, hr, cap, k, upcoming,
       coalesce(sum(k) OVER (PARTITION BY exam_id ORDER BY sn
                             ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS off
FROM (
    SELECT i AS exam_id, 1 AS sn, DATE '2026-02-02' + (i - 1) * 12 AS d, 9 AS hr,
           (ARRAY[30, 40, 60])[1 + pg_temp.rnd(i, 11, 3)] AS cap,
           15 + pg_temp.rnd(i, 12, 14) AS k, false AS upcoming
    FROM generate_series(1, 26) i
    UNION ALL
    SELECT i, 2, DATE '2026-02-02' + (i - 1) * 12 + 5, 14,
           (ARRAY[30, 40, 60])[1 + pg_temp.rnd(i, 21, 3)],
           15 + pg_temp.rnd(i, 22, 14), false
    FROM unnest(ARRAY[2, 6, 10, 14, 18, 22]) i
    UNION ALL
    SELECT * FROM (VALUES
        (27, 1, DATE '2026-12-14',  9, 30, 28, true),   -- exam 27: total capacity 44 < active students -> shortage
        (27, 2, DATE '2026-12-16', 14, 14, 11, true),
        (28, 1, DATE '2026-12-18',  9, 40, 38, true),   -- exam 28: plenty of seats
        (28, 2, DATE '2026-12-21', 14, 40, 14, true),
        (29, 1, DATE '2026-12-23',  9, 60, 30, true),   -- exam 29: plenty of seats
        (29, 2, DATE '2026-12-28', 14, 60, 20, true),
        (30, 1, DATE '2026-12-29',  9, 30, 26, true),   -- exam 30: total capacity 46 < active students -> shortage
        (30, 2, DATE '2026-12-30', 14, 16, 12, true)
    ) v(exam_id, sn, d, hr, cap, k, upcoming)
) s;

INSERT INTO exam_session (session_id, exam_id, room_id, starts_at, ends_at, capacity, free_seats, status)
SELECT DISTINCT ON (p.session_id)
       p.session_id, p.exam_id, r.room_id,
       (p.d + make_time(p.hr, 0, 0)) AT TIME ZONE 'Europe/Istanbul',
       (p.d + make_time(p.hr, 0, 0) + make_interval(mins => e.duration_minutes)) AT TIME ZONE 'Europe/Istanbul',
       p.cap, 0,
       CASE WHEN p.upcoming THEN 'SCHEDULED' ELSE 'FINALIZED' END::session_status
FROM sess_plan p
JOIN exam e ON e.exam_id = p.exam_id
JOIN room r ON r.capacity >= p.cap
ORDER BY p.session_id, pg_temp.rnd(r.room_id, p.session_id, 100000);

-- Proctors: one more than needed for held sessions (a few of the extras later withdrew),
-- exactly the required number for upcoming sessions, and one short for some large upcoming ones.
INSERT INTO proctor_assignment (instructor_id, session_id, role, status)
SELECT ((s.session_id * 5 + n * 7) % 30) + 1, s.session_id,
       CASE WHEN n = 0 THEN 'CHIEF' ELSE 'ASSISTANT' END::proctor_role,
       CASE WHEN s.status = 'FINALIZED' AND n = s.need AND pg_temp.rnd(s.session_id, 7, 6) = 0
            THEN 'WITHDRAWN' ELSE 'ASSIGNED' END::assignment_status
FROM (
    SELECT es.*, ceil(es.capacity / 40.0)::int AS need,
           CASE WHEN es.status = 'FINALIZED' THEN ceil(es.capacity / 40.0)::int + 1
                WHEN es.session_id % 12 = 0 THEN 0                                   -- nobody assigned yet
                WHEN es.capacity > 40 AND es.session_id % 2 = 1 THEN ceil(es.capacity / 40.0)::int - 1   -- one short
                ELSE ceil(es.capacity / 40.0)::int END AS n_assigned
    FROM exam_session es
) s
CROSS JOIN LATERAL generate_series(0, s.n_assigned - 1) n;

-- ---------------------------------------------------------------------------
-- Registrations, seat ledger
-- ---------------------------------------------------------------------------
-- Students with a number divisible by 10 never register (so "students who never registered" has an answer).
CREATE TEMP TABLE reg_plan AS
WITH ranked AS (
    SELECT e.exam_id, en.student_id, e.course_id,
           row_number() OVER (PARTITION BY e.exam_id
                              ORDER BY pg_temp.rnd(en.student_id, e.exam_id, 1000000), en.student_id) AS rk
    FROM exam e
    JOIN enrolment en ON en.course_id = e.course_id AND en.status = 'ACTIVE'
    WHERE en.student_id % 10 <> 0
)
SELECT p.session_id, p.exam_id, p.upcoming, r.student_id, r.course_id, es.starts_at, es.ends_at,
       pg_temp.rnd(r.student_id, p.session_id, 100) AS roll
FROM sess_plan p
JOIN ranked r ON r.exam_id = p.exam_id AND r.rk > p.off AND r.rk <= p.off + p.k
JOIN exam_session es ON es.session_id = p.session_id;

CREATE TEMP TABLE reg_final AS
SELECT row_number() OVER (ORDER BY session_id, student_id) AS registration_id,
       x.*,
       CASE WHEN roll < 4 THEN 'CANCELLED'
            WHEN upcoming THEN 'REGISTERED'
            WHEN roll < 7 THEN 'ABSENT'
            ELSE 'GRADED' END::registration_status AS status,
       CASE WHEN upcoming
            THEN ((DATE '2026-11-20' + pg_temp.rnd(student_id, session_id + 5, 18)) + TIME '08:00'
                  + make_interval(mins => pg_temp.rnd(student_id, session_id + 6, 600))) AT TIME ZONE 'Europe/Istanbul'
            ELSE starts_at - make_interval(days => 3 + pg_temp.rnd(student_id, session_id + 1, 25))
                           + make_interval(mins => pg_temp.rnd(student_id, session_id + 2, 600))
       END AS registered_at
FROM reg_plan x;

ALTER TABLE reg_final ADD COLUMN fee numeric(10,2), ADD COLUMN due date, ADD COLUMN cancelled_at timestamptz;
UPDATE reg_final SET
    fee = CASE WHEN status = 'CANCELLED' THEN 0 ELSE 100 + (course_id % 4) * 25 END,
    due = least((registered_at AT TIME ZONE 'Europe/Istanbul')::date + 10,
                (starts_at AT TIME ZONE 'Europe/Istanbul')::date - 1),
    cancelled_at = CASE WHEN status = 'CANCELLED'
                        THEN registered_at + interval '1 day' + make_interval(mins => pg_temp.rnd(student_id, session_id + 9, 300)) END;

INSERT INTO registration (registration_id, student_id, session_id, exam_id, status, registered_at, fee_amount, fee_due_date)
SELECT registration_id, student_id, session_id, exam_id, status, registered_at, fee, due
FROM reg_final;

-- Ledger: an opening movement per session, -1 per registration, +1 per cancellation.
INSERT INTO seat_movement (movement_id, session_id, registration_id, delta, reason, moved_at)
SELECT row_number() OVER (ORDER BY m.moved_at, m.session_id, m.reg_id NULLS FIRST, m.reason),
       m.session_id, m.reg_id, m.delta, m.reason, m.moved_at
FROM (
    SELECT es.session_id, NULL::int AS reg_id, es.capacity::int AS delta, 'OPENING'::movement_reason AS reason,
           CASE WHEN es.status = 'SCHEDULED' THEN TIMESTAMPTZ '2026-11-16 08:00+03'
                ELSE es.starts_at - interval '28 days' END AS moved_at
    FROM exam_session es
    UNION ALL
    SELECT session_id, registration_id, -1, 'REGISTER'::movement_reason, registered_at FROM reg_final
    UNION ALL
    SELECT session_id, registration_id, 1, 'CANCEL'::movement_reason, cancelled_at FROM reg_final WHERE status = 'CANCELLED'
) m;

UPDATE exam_session s SET free_seats = m.total
FROM (SELECT session_id, sum(delta) AS total FROM seat_movement GROUP BY session_id) m
WHERE m.session_id = s.session_id;

-- ---------------------------------------------------------------------------
-- Attempts, answers, marking passes
-- ---------------------------------------------------------------------------
INSERT INTO attempt (attempt_id, registration_id, exam_id, started_at, submitted_at)
SELECT row_number() OVER (ORDER BY rf.registration_id), rf.registration_id, rf.exam_id,
       rf.starts_at + make_interval(mins => pg_temp.rnd(rf.registration_id, 31, 10)),
       rf.ends_at   - make_interval(mins => pg_temp.rnd(rf.registration_id, 32, 20))
FROM reg_final rf
WHERE rf.status = 'GRADED';

-- One answer for every exam question of every attempt. Each question has a difficulty,
-- each student an ability; together they decide who answers correctly.
CREATE TEMP TABLE ans_final AS
SELECT x.*,
       CASE WHEN x.qtype = 'OPEN_ENDED'
            THEN round(x.points * greatest(0, least(1, x.p_eff + (pg_temp.rnd(x.attempt_id, x.position + 7, 40) - 20) / 100.0)) * 2) / 2
            WHEN x.correct THEN x.points
            ELSE 0 END AS awarded
FROM (
    SELECT a.attempt_id, a.exam_id, eq.position, eq.question_id AS q, eq.version_no AS v, eq.points,
           qq.question_type AS qtype, qq.allows_multiple, ak.key_value,
           t.department_id AS dept, a.submitted_at,
           pe.p_eff,
           pg_temp.rnd(a.attempt_id, eq.position, 1000) < pe.p_eff * 1000 AS correct
    FROM attempt a
    JOIN reg_final rf ON rf.registration_id = a.registration_id
    JOIN exam_question eq ON eq.exam_id = a.exam_id
    JOIN question qq ON qq.question_id = eq.question_id
    JOIN topic t ON t.topic_id = qq.topic_id
    JOIN answer_key ak ON ak.question_id = eq.question_id AND ak.version_no = eq.version_no
    CROSS JOIN LATERAL (
        SELECT least(0.97,
                 greatest(0.05, least(0.95,
                     CASE WHEN eq.question_id % 17 = 3 THEN 0.18 + (eq.question_id % 7) / 100.0
                          ELSE 0.35 + ((eq.question_id * 37) % 60) / 100.0 END
                     + CASE WHEN eq.version_no = 2 THEN ((eq.question_id % 5) - 2) * 0.07 ELSE 0 END))
                 * (0.70 + ((rf.student_id * 53) % 40) / 100.0)) AS p_eff
    ) pe
) x;

INSERT INTO answer (attempt_id, exam_id, position, response_text, awarded_points, answered_at)
SELECT attempt_id, exam_id, position,
       CASE qtype
            WHEN 'MCQ' THEN CASE WHEN correct THEN key_value
                                 WHEN allows_multiple THEN CASE WHEN pg_temp.rnd(attempt_id, position + 3, 2) = 0 THEN 'A' ELSE 'B,C' END
                                 ELSE chr(65 + (ascii(key_value) - 65 + 1 + pg_temp.rnd(attempt_id, position + 3, 2)) % 4) END
            WHEN 'TRUE_FALSE' THEN CASE WHEN correct THEN key_value WHEN key_value = 'A' THEN 'B' ELSE 'A' END
            WHEN 'NUMERIC' THEN CASE WHEN correct THEN key_value ELSE round(key_value::numeric * 1.25, 1)::text END
            ELSE 'Essay answer of attempt ' || attempt_id || ' to question ' || q END,
       awarded,
       submitted_at - interval '5 minutes'
FROM ans_final
ORDER BY attempt_id, position;

-- Open-ended answers are marked by instructors of the exam's department.
-- About a third get a second marking pass; the passes add up to the awarded points (BR8).
INSERT INTO marking_pass (attempt_id, position, pass_no, marker_id, points, marked_at)
SELECT f.attempt_id, f.position, 1,
       (f.dept - 1) * 6 + 1 + (f.attempt_id % 6),
       CASE WHEN f.two_passes THEN round(f.awarded * 0.6 * 2) / 2 ELSE f.awarded END,
       f.ends_at + interval '1 day'
FROM (
    SELECT af.*, es.ends_at, (af.awarded >= 1 AND pg_temp.rnd(af.attempt_id, af.position + 3, 100) < 35) AS two_passes
    FROM ans_final af
    JOIN exam_session es ON es.session_id = (SELECT rf.session_id FROM attempt a JOIN reg_final rf ON rf.registration_id = a.registration_id WHERE a.attempt_id = af.attempt_id)
    WHERE af.qtype = 'OPEN_ENDED'
) f
UNION ALL
SELECT f.attempt_id, f.position, 2,
       (f.dept - 1) * 6 + 1 + ((f.attempt_id + 1) % 6),
       f.awarded - round(f.awarded * 0.6 * 2) / 2,
       f.ends_at + interval '2 days'
FROM (
    SELECT af.*, es.ends_at, (af.awarded >= 1 AND pg_temp.rnd(af.attempt_id, af.position + 3, 100) < 35) AS two_passes
    FROM ans_final af
    JOIN exam_session es ON es.session_id = (SELECT rf.session_id FROM attempt a JOIN reg_final rf ON rf.registration_id = a.registration_id WHERE a.attempt_id = af.attempt_id)
    WHERE af.qtype = 'OPEN_ENDED'
) f
WHERE f.two_passes;

-- The grade of every graded attempt is stored once, from its marked answers.
UPDATE attempt a SET final_score = s.total
FROM (SELECT attempt_id, sum(awarded_points) AS total FROM answer GROUP BY attempt_id) s
WHERE s.attempt_id = a.attempt_id;

-- ---------------------------------------------------------------------------
-- Payments: most registrations are paid on time, some late, some in two parts, some not yet.
-- ---------------------------------------------------------------------------
INSERT INTO payment (payment_id, registration_id, amount, paid_at, method)
SELECT row_number() OVER (ORDER BY p.registration_id, p.paid_at), p.registration_id, p.amount, p.paid_at,
       (ARRAY['CARD', 'CASH', 'TRANSFER'])[1 + pg_temp.rnd(p.registration_id, p.part + 60, 3)]::payment_method
FROM (
    -- paid in full, on time
    SELECT rf.registration_id, 1 AS part, rf.fee AS amount,
           rf.registered_at + interval '1 day' - make_interval(mins => pg_temp.rnd(rf.registration_id, 43, 1000)) AS paid_at
    FROM reg_final rf WHERE rf.status <> 'CANCELLED' AND pg_temp.rnd(rf.registration_id, 41, 100) < 55
    UNION ALL
    -- paid in full, late
    SELECT rf.registration_id, 1, rf.fee,
           ((rf.due + 2 + pg_temp.rnd(rf.registration_id, 44, 19)) + TIME '12:00') AT TIME ZONE 'Europe/Istanbul'
    FROM reg_final rf WHERE rf.status <> 'CANCELLED' AND pg_temp.rnd(rf.registration_id, 41, 100) BETWEEN 55 AND 69
    UNION ALL
    -- two parts: first half on time ...
    SELECT rf.registration_id, 1, floor(rf.fee / 2),
           rf.registered_at + interval '1 day' - make_interval(mins => pg_temp.rnd(rf.registration_id, 45, 1000))
    FROM reg_final rf WHERE rf.status <> 'CANCELLED' AND pg_temp.rnd(rf.registration_id, 41, 100) BETWEEN 70 AND 84
    UNION ALL
    -- ... second half late
    SELECT rf.registration_id, 2, rf.fee - floor(rf.fee / 2),
           ((rf.due + 1 + pg_temp.rnd(rf.registration_id, 46, 10)) + TIME '12:00') AT TIME ZONE 'Europe/Istanbul'
    FROM reg_final rf WHERE rf.status <> 'CANCELLED' AND pg_temp.rnd(rf.registration_id, 41, 100) BETWEEN 70 AND 84
) p
WHERE p.paid_at <= TIMESTAMPTZ '2026-12-10 12:00+03';

-- ---------------------------------------------------------------------------
-- Appeals: 50, a few still waiting for a decision
-- ---------------------------------------------------------------------------
INSERT INTO appeal (appeal_id, attempt_id, reason, submitted_at, decided_at, decision, decided_by)
SELECT c.rn, c.attempt_id,
       (ARRAY['Marking error on an open-ended question', 'The answer key seems wrong',
              'Points were not added up correctly', 'Please review my essay marking'])[1 + c.rn % 4],
       c.submitted_at,
       CASE WHEN c.rn <= 42 AND c.decided_at <= TIMESTAMPTZ '2026-12-09 18:00+03' THEN c.decided_at END,
       CASE WHEN c.rn <= 42 AND c.decided_at <= TIMESTAMPTZ '2026-12-09 18:00+03'
            THEN (CASE WHEN pg_temp.rnd(c.attempt_id, 55, 100) < 40 THEN 'ACCEPTED' ELSE 'REJECTED' END)::appeal_decision END,
       CASE WHEN c.rn <= 42 AND c.decided_at <= TIMESTAMPTZ '2026-12-09 18:00+03'
            THEN (c.dept - 1) * 6 + 1 + pg_temp.rnd(c.attempt_id, 54, 6) END
FROM (
    SELECT s.*, s.submitted_at + make_interval(days => 1 + pg_temp.rnd(s.attempt_id, 53, 15), hours => 3) AS decided_at
    FROM (
        SELECT a.attempt_id, ex.course_dept AS dept,
               row_number() OVER (ORDER BY pg_temp.rnd(a.attempt_id, 51, 1000000), a.attempt_id) AS rn,
               rf.ends_at + make_interval(days => 1 + pg_temp.rnd(a.attempt_id, 52, 8), hours => 10) AS submitted_at
        FROM attempt a
        JOIN reg_final rf ON rf.registration_id = a.registration_id
        JOIN (SELECT e.exam_id, c.department_id AS course_dept FROM exam e JOIN course c ON c.course_id = e.course_id) ex ON ex.exam_id = a.exam_id
        WHERE rf.ends_at < TIMESTAMPTZ '2026-12-01 00:00+03'
    ) s
) c
WHERE c.rn <= 50;

-- ---------------------------------------------------------------------------
-- Move every identity counter past the ids inserted above, then refresh statistics.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    r record;
BEGIN
    FOR r IN SELECT table_name AS t, column_name AS c
             FROM information_schema.columns
             WHERE table_schema = 'exam' AND is_identity = 'YES'
    LOOP
        EXECUTE format(
            'SELECT setval(pg_get_serial_sequence(%L, %L), coalesce((SELECT max(%I) FROM exam.%I), 1), (SELECT count(*) > 0 FROM exam.%I))',
            'exam.' || r.t, r.c, r.c, r.t, r.t);
    END LOOP;
END
$$;

COMMIT;
ANALYZE;
