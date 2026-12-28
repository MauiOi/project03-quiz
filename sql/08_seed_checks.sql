-- 08_seed_checks.sql
-- Proves the seed data meets the catalog's minimum volumes and its consistency rules.
-- Prints one row per check and STOPS THE BUILD (raises an error) if any check fails.

SET search_path = exam, pg_temp;

CREATE TEMP TABLE chk (
    n          serial,
    area       text,
    check_name text,
    actual     bigint,
    expected   text,
    ok         boolean
);

-- Volumes (minimums from the catalog)
INSERT INTO chk (area, check_name, actual, expected, ok)
SELECT 'volume', name, actual, 'at least ' || minimum, actual >= minimum
FROM (VALUES
    ('campuses',                         (SELECT count(*) FROM campus),                                   3),
    ('rooms',                            (SELECT count(*) FROM room),                                    12),
    ('departments',                      (SELECT count(*) FROM department),                               5),
    ('instructors',                      (SELECT count(*) FROM instructor),                              30),
    ('students',                         (SELECT count(*) FROM student),                                200),
    ('distinct student cities',          (SELECT count(DISTINCT city) FROM student),                      8),
    ('courses',                          (SELECT count(*) FROM course),                                  15),
    ('enrolments',                       (SELECT count(*) FROM enrolment),                              800),
    ('topics',                           (SELECT count(*) FROM topic),                                   30),
    ('questions',                        (SELECT count(*) FROM question),                               250),
    ('questions with two versions',      (SELECT count(*) FROM (SELECT question_id FROM question_version GROUP BY 1 HAVING count(*) >= 2) x), 30),
    ('question types represented',       (SELECT count(DISTINCT question_type) FROM question),            4),
    ('options',                          (SELECT count(*) FROM question_option),                        600),
    ('exams',                            (SELECT count(*) FROM exam),                                    30),
    ('exam questions',                   (SELECT count(*) FROM exam_question),                          300),
    ('exam sessions',                    (SELECT count(*) FROM exam_session),                            40),
    ('proctor assignments',              (SELECT count(*) FROM proctor_assignment),                      70),
    ('registrations',                    (SELECT count(*) FROM registration),                           600),
    ('attempts',                         (SELECT count(*) FROM attempt),                                550),
    ('payments',                         (SELECT count(*) FROM payment),                                100),
    ('appeals',                          (SELECT count(*) FROM appeal),                                  50)
) v(name, actual, minimum);

-- Consistency: every check counts violations, so the expected value is always 0.
INSERT INTO chk (area, check_name, actual, expected, ok)
SELECT 'consistency', name, bad, '0', bad = 0
FROM (VALUES
    ('exam total_points differs from the sum of its exam_question points (BR9)',
        (SELECT count(*) FROM exam e
         WHERE e.total_points <> coalesce((SELECT sum(points) FROM exam_question eq WHERE eq.exam_id = e.exam_id), 0))),
    ('answers = one per exam question of every attempt',
        (SELECT count(*) FROM attempt a
         WHERE (SELECT count(*) FROM answer an WHERE an.attempt_id = a.attempt_id)
            <> (SELECT count(*) FROM exam_question eq WHERE eq.exam_id = a.exam_id))),
    ('registration without an active enrolment in the exam''s course (BR2)',
        (SELECT count(*) FROM registration r JOIN exam e ON e.exam_id = r.exam_id
         WHERE NOT EXISTS (SELECT 1 FROM enrolment en
                           WHERE en.student_id = r.student_id AND en.course_id = e.course_id
                             AND en.status = 'ACTIVE'
                             AND en.enrolled_on <= (r.registered_at AT TIME ZONE 'Europe/Istanbul')::date))),
    ('registration made after its session started (BR2)',
        (SELECT count(*) FROM registration r JOIN exam_session s ON s.session_id = r.session_id
         WHERE r.registered_at >= s.starts_at)),
    ('payments add up to more than the fee (BR9)',
        (SELECT count(*) FROM (SELECT registration_id, sum(amount) AS paid FROM payment GROUP BY 1) p
         JOIN registration r ON r.registration_id = p.registration_id WHERE p.paid > r.fee_amount)),
    ('payment made before its registration',
        (SELECT count(*) FROM payment p JOIN registration r ON r.registration_id = p.registration_id
         WHERE p.paid_at < r.registered_at)),
    ('session free_seats differs from the seat-ledger sum (BR6)',
        (SELECT count(*) FROM exam_session s
         WHERE s.free_seats <> (SELECT coalesce(sum(delta), 0) FROM seat_movement m WHERE m.session_id = s.session_id))),
    ('seat movement before the session''s opening movement',
        (SELECT count(*) FROM seat_movement m
         WHERE m.reason <> 'OPENING'
           AND m.moved_at < (SELECT o.moved_at FROM seat_movement o WHERE o.session_id = m.session_id AND o.reason = 'OPENING'))),
    ('held session with fewer assigned proctors than 1 per 40 seats (BR5)',
        (SELECT count(*) FROM exam_session s WHERE s.status = 'FINALIZED'
         AND (SELECT count(*) FROM proctor_assignment pa WHERE pa.session_id = s.session_id AND pa.status = 'ASSIGNED') < ceil(s.capacity / 40.0))),
    ('instructor proctoring two overlapping sessions',
        (SELECT count(*) FROM proctor_assignment a
         JOIN proctor_assignment b ON b.instructor_id = a.instructor_id AND b.session_id > a.session_id
         JOIN exam_session sa ON sa.session_id = a.session_id
         JOIN exam_session sb ON sb.session_id = b.session_id
         WHERE sa.starts_at < sb.ends_at AND sb.starts_at < sa.ends_at)),
    ('attempt for a registration that is not SUBMITTED or GRADED (BR3)',
        (SELECT count(*) FROM attempt a JOIN registration r ON r.registration_id = a.registration_id
         WHERE r.status NOT IN ('SUBMITTED', 'GRADED'))),
    ('attempt submitted after its session ended',
        (SELECT count(*) FROM attempt a JOIN registration r ON r.registration_id = a.registration_id
         JOIN exam_session s ON s.session_id = r.session_id WHERE a.submitted_at > s.ends_at)),
    ('awarded points above the exam question''s points (BR8)',
        (SELECT count(*) FROM answer an JOIN exam_question eq ON eq.exam_id = an.exam_id AND eq.position = an.position
         WHERE an.awarded_points > eq.points)),
    ('marking passes that do not add up to the awarded points (BR8)',
        (SELECT count(*) FROM answer an
         WHERE EXISTS (SELECT 1 FROM marking_pass mp WHERE mp.attempt_id = an.attempt_id AND mp.position = an.position)
           AND an.awarded_points <> (SELECT sum(points) FROM marking_pass mp WHERE mp.attempt_id = an.attempt_id AND mp.position = an.position))),
    ('open-ended answer in a graded attempt without a marking pass',
        (SELECT count(*) FROM answer an
         JOIN exam_question eq ON eq.exam_id = an.exam_id AND eq.position = an.position
         JOIN question q ON q.question_id = eq.question_id
         WHERE q.question_type = 'OPEN_ENDED'
           AND NOT EXISTS (SELECT 1 FROM marking_pass mp WHERE mp.attempt_id = an.attempt_id AND mp.position = an.position))),
    ('answer not marked (awarded_points empty) in a graded attempt (BR7)',
        (SELECT count(*) FROM answer WHERE awarded_points IS NULL)),
    ('exam question taken from a different department than the exam''s course',
        (SELECT count(*) FROM exam_question eq
         JOIN exam e ON e.exam_id = eq.exam_id JOIN course c ON c.course_id = e.course_id
         JOIN question q ON q.question_id = eq.question_id JOIN topic t ON t.topic_id = q.topic_id
         WHERE t.department_id <> c.department_id)),
    ('exam built before the question version it uses existed (BR4)',
        (SELECT count(*) FROM exam_question eq JOIN exam e ON e.exam_id = eq.exam_id
         JOIN question_version qv ON qv.question_id = eq.question_id AND qv.version_no = eq.version_no
         WHERE e.created_at < qv.created_at)),
    ('question without a current version',
        (SELECT count(*) FROM question q
         WHERE NOT EXISTS (SELECT 1 FROM question_version qv WHERE qv.question_id = q.question_id AND qv.is_current))),
    ('session, registration or payment dated outside 2026',
        (SELECT (SELECT count(*) FROM exam_session WHERE starts_at < '2026-01-01+03' OR starts_at >= '2027-01-01+03')
              + (SELECT count(*) FROM registration WHERE registered_at < '2026-01-01+03' OR registered_at >= '2027-01-01+03')
              + (SELECT count(*) FROM payment WHERE paid_at < '2026-01-01+03' OR paid_at >= '2027-01-01+03'))),
    ('attempt grade (final_score) differs from the sum of its awarded points',
        (SELECT count(*) FROM attempt a
         WHERE a.final_score IS DISTINCT FROM (SELECT sum(awarded_points) FROM answer an WHERE an.attempt_id = a.attempt_id))),
    ('appeal decided before it was submitted',
        (SELECT count(*) FROM appeal WHERE decided_at < submitted_at))
) v(name, bad);

SELECT n, area, check_name, actual, expected,
       CASE WHEN ok THEN 'PASS' ELSE 'FAIL' END AS result
FROM chk ORDER BY n;

DO $$
DECLARE
    failed integer;
BEGIN
    SELECT count(*) INTO failed FROM chk WHERE NOT ok;
    IF failed > 0 THEN
        RAISE EXCEPTION 'Seed check failed: % check(s) did not pass (see the table above)', failed;
    END IF;
END
$$;
