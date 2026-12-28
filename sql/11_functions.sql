-- 11_functions.sql
-- The three required functions, plus two small helpers used by the procedures.
--   exam.exam_item_analysis(exam_id)   table function: one row per exam question
--   exam.attempt_score(attempt_id)     the score of an attempt
--   exam.student_open_fees(student_id) what a student still owes
-- Helpers: exam.answer_is_correct(...) and exam.assert_portal_student(...)

SET search_path = exam;
-- Every function below also pins its own search_path, so it works from any session.

-- Item analysis: for each question of an exam, how many answers it got and how well it was answered.
-- answers = answer rows; avg_awarded and success_rate only look at answers that are already marked.
CREATE FUNCTION exam_item_analysis(p_exam_id integer)
RETURNS TABLE ("position"   smallint,
               question_code text,
               points       numeric,
               answers      bigint,
               avg_awarded  numeric,
               success_rate numeric)
LANGUAGE sql STABLE SET search_path = exam, pg_temp
AS $$
    SELECT eq.position,
           q.question_code,
           eq.points::numeric,
           count(an.attempt_id),
           round(avg(an.awarded_points), 2),
           round(avg(an.awarded_points / eq.points), 4)
    FROM exam_question eq
    JOIN question q ON q.question_id = eq.question_id
    LEFT JOIN answer an ON an.exam_id = eq.exam_id AND an.position = eq.position
    WHERE eq.exam_id = p_exam_id
    GROUP BY eq.position, q.question_code, eq.points
    ORDER BY eq.position
$$;

-- Score of an attempt = sum of the awarded points of its answers (an unmarked answer counts as 0).
CREATE FUNCTION attempt_score(p_attempt_id integer)
RETURNS numeric
LANGUAGE plpgsql STABLE SET search_path = exam, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM attempt WHERE attempt_id = p_attempt_id) THEN
        RAISE EXCEPTION 'Attempt % does not exist', p_attempt_id;
    END IF;
    RETURN (SELECT coalesce(sum(awarded_points), 0) FROM answer WHERE attempt_id = p_attempt_id);
END
$$;

-- Fees a student still owes over all registrations that are not cancelled.
CREATE FUNCTION student_open_fees(p_student_id integer)
RETURNS numeric
LANGUAGE plpgsql STABLE SET search_path = exam, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM student WHERE student_id = p_student_id) THEN
        RAISE EXCEPTION 'Student % does not exist', p_student_id;
    END IF;
    RETURN (SELECT coalesce(sum(outstanding), 0)
            FROM v_student_fees
            WHERE student_id = p_student_id AND registration_status <> 'CANCELLED');
END
$$;

-- Helper: is a response correct for an automatically marked question type?
--   MCQ        same set of option labels as the key ("A,C" equals "c, a")
--   TRUE_FALSE same letter as the key
--   NUMERIC    within the question's tolerance of the key
-- Open-ended answers are never correct here: a lecturer marks them.
CREATE FUNCTION answer_is_correct(p_type question_type, p_response text, p_key text, p_tolerance numeric)
RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path = exam, pg_temp
AS $$
BEGIN
    IF p_response IS NULL OR btrim(p_response) = '' THEN
        RETURN false;
    END IF;
    CASE p_type
        WHEN 'MCQ' THEN
            RETURN (SELECT string_agg(x, ',' ORDER BY x) FROM unnest(string_to_array(upper(replace(p_response, ' ', '')), ',')) x)
                 = (SELECT string_agg(x, ',' ORDER BY x) FROM unnest(string_to_array(upper(replace(p_key, ' ', '')), ',')) x);
        WHEN 'TRUE_FALSE' THEN
            RETURN upper(btrim(p_response)) = upper(btrim(p_key));
        WHEN 'NUMERIC' THEN
            IF btrim(p_response) ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
                RETURN abs(btrim(p_response)::numeric - p_key::numeric) <= coalesce(p_tolerance, 0);
            END IF;
            RETURN false;
        ELSE
            RETURN false;
    END CASE;
END
$$;

-- Helper: the student portal tells the database which student is logged in with
--   SET exam.student_id = '42';
-- If that is set, the procedures refuse to act for any other student.
CREATE FUNCTION assert_portal_student(p_student_id integer)
RETURNS void
LANGUAGE plpgsql STABLE SET search_path = exam, pg_temp
AS $$
DECLARE
    bound text := nullif(current_setting('exam.student_id', true), '');
BEGIN
    IF bound IS NOT NULL AND bound::integer <> p_student_id THEN
        RAISE EXCEPTION 'Not allowed: this portal session belongs to student %, not student %', bound, p_student_id
            USING ERRCODE = '42501';
    END IF;
END
$$;
