-- B2 verification: flattened 1NF sample vs reconstructed result
-- Runs in its own scratch schema so it does not touch the project schema "exam".

DROP SCHEMA IF EXISTS b2_check CASCADE;
CREATE SCHEMA b2_check;
SET search_path = b2_check;

-- 1. Flattened 1NF sample: one row per original row per email
CREATE TABLE legacy_flat (
    exam_code      text,
    exam_date      date,
    course_code    text,
    course_title   text,
    student_no     text,
    student_name   text,
    email          text,
    room_code      text,
    room_building  text,
    question_code  text,
    question_topic text,
    bank_points    int,
    exam_points    int,
    awarded_points int
);

INSERT INTO legacy_flat VALUES
('E1','2026-06-10','C101','Databases','S1','Ayse','a@x.edu','R1','Block A','Q1','SQL',  5, 5, 5),
('E1','2026-06-10','C101','Databases','S1','Ayse','a@y.com','R1','Block A','Q1','SQL',  5, 5, 5),
('E1','2026-06-10','C101','Databases','S1','Ayse','a@x.edu','R1','Block A','Q2','ER',  10, 8, 7),
('E1','2026-06-10','C101','Databases','S1','Ayse','a@y.com','R1','Block A','Q2','ER',  10, 8, 7),
('E1','2026-06-10','C101','Databases','S2','Can', 'c@x.edu','R2','Block B','Q1','SQL',  5, 5, 4),
('E1','2026-06-10','C101','Databases','S2','Can', 'c@x.edu','R2','Block B','Q2','ER',  10, 8, 8),
('E2','2026-06-17','C101','Databases','S1','Ayse','a@x.edu','R2','Block B','Q1','SQL',  5, 5, 5),
('E2','2026-06-17','C101','Databases','S1','Ayse','a@y.com','R2','Block B','Q1','SQL',  5, 5, 5);

-- 2. Decomposed tables (BCNF)
CREATE TABLE course (
    course_code  text PRIMARY KEY,
    course_title text NOT NULL
);
CREATE TABLE exam (
    exam_code   text PRIMARY KEY,
    exam_date   date NOT NULL,
    course_code text NOT NULL REFERENCES course
);
CREATE TABLE student (
    student_no   text PRIMARY KEY,
    student_name text NOT NULL
);
CREATE TABLE student_email (
    student_no text REFERENCES student,
    email      text,
    PRIMARY KEY (student_no, email)
);
CREATE TABLE room (
    room_code     text PRIMARY KEY,
    room_building text NOT NULL
);
CREATE TABLE question (
    question_code  text PRIMARY KEY,
    question_topic text NOT NULL,
    bank_points    int  NOT NULL
);
CREATE TABLE exam_question (
    exam_code     text REFERENCES exam,
    question_code text REFERENCES question,
    exam_points   int NOT NULL,
    PRIMARY KEY (exam_code, question_code)
);
CREATE TABLE exam_student (
    exam_code  text REFERENCES exam,
    student_no text REFERENCES student,
    room_code  text NOT NULL REFERENCES room,
    PRIMARY KEY (exam_code, student_no)
);
CREATE TABLE exam_result (
    exam_code      text,
    student_no     text,
    question_code  text,
    awarded_points int NOT NULL,
    PRIMARY KEY (exam_code, student_no, question_code),
    FOREIGN KEY (exam_code, student_no)     REFERENCES exam_student,
    FOREIGN KEY (exam_code, question_code)  REFERENCES exam_question
);

-- 3. Fill the decomposed tables from the flat sample (parents before children)
INSERT INTO course        SELECT DISTINCT course_code, course_title FROM legacy_flat;
INSERT INTO exam          SELECT DISTINCT exam_code, exam_date, course_code FROM legacy_flat;
INSERT INTO student       SELECT DISTINCT student_no, student_name FROM legacy_flat;
INSERT INTO student_email SELECT DISTINCT student_no, email FROM legacy_flat;
INSERT INTO room          SELECT DISTINCT room_code, room_building FROM legacy_flat;
INSERT INTO question      SELECT DISTINCT question_code, question_topic, bank_points FROM legacy_flat;
INSERT INTO exam_question SELECT DISTINCT exam_code, question_code, exam_points FROM legacy_flat;
INSERT INTO exam_student  SELECT DISTINCT exam_code, student_no, room_code FROM legacy_flat;
INSERT INTO exam_result   SELECT DISTINCT exam_code, student_no, question_code, awarded_points FROM legacy_flat;

-- 4. Reconstruct by joining everything back (same column order as legacy_flat)
CREATE VIEW reconstructed AS
SELECT e.exam_code, e.exam_date, c.course_code, c.course_title,
       s.student_no, s.student_name, se.email,
       r.room_code, r.room_building,
       q.question_code, q.question_topic, q.bank_points,
       eq.exam_points, er.awarded_points
FROM exam_result    er
JOIN exam_student   es ON es.exam_code = er.exam_code AND es.student_no = er.student_no
JOIN exam_question  eq ON eq.exam_code = er.exam_code AND eq.question_code = er.question_code
JOIN exam           e  ON e.exam_code = er.exam_code
JOIN course         c  ON c.course_code = e.course_code
JOIN student        s  ON s.student_no = er.student_no
JOIN student_email  se ON se.student_no = s.student_no
JOIN room           r  ON r.room_code = es.room_code
JOIN question       q  ON q.question_code = er.question_code;

-- 5. Compare in both directions. Both results must be empty.
SELECT 'flat minus reconstructed' AS direction, count(*) AS extra_rows
FROM (SELECT * FROM legacy_flat EXCEPT ALL SELECT * FROM reconstructed) d;

SELECT 'reconstructed minus flat' AS direction, count(*) AS extra_rows
FROM (SELECT * FROM reconstructed EXCEPT ALL SELECT * FROM legacy_flat) d;

-- Row counts for reference (both should be 8)
SELECT (SELECT count(*) FROM legacy_flat)    AS flat_rows,
       (SELECT count(*) FROM reconstructed)  AS reconstructed_rows;


DO $$
BEGIN
    IF EXISTS (SELECT * FROM legacy_flat EXCEPT ALL SELECT * FROM reconstructed)
       OR EXISTS (SELECT * FROM reconstructed EXCEPT ALL SELECT * FROM legacy_flat) THEN
        RAISE EXCEPTION 'B2 verification failed: flat and reconstructed rows differ';
    END IF;
END $$;