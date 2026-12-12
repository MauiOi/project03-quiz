# M1 ER Diagram (v1): S2 Quiz & Exam Platform


**How to read it**


- A **solid line** means an identifying relationship: the weak entity cannot exist or be identified without its owner. A **dashed line** is a normal relationship.
- The symbol next to an entity says how many of **that** entity connect to **one** of the other entity.
  - The outer part is the **maximum**: a single bar means one, a crow's foot means many.
  - The inner part is the **minimum**: a bar means at least one, a circle means zero. So a bar means the **other** entity has total participation, and a circle means partial.
  - `||` is exactly one, `|o` is zero or one, `}o` is zero or many, `}|` is one or many.
- An M:N relationship that has its own attributes is drawn as a middle (associative) entity with a 1:N line to each side.
- Specialization is drawn as the four question-type entities hanging off `QUESTION`.

## 1. Diagram

``erDiagram
    CAMPUS ||..o{ ROOM : "has"
    DEPARTMENT ||..o{ INSTRUCTOR : "employs"
    INSTRUCTOR |o..o{ INSTRUCTOR : "coordinates"
    DEPARTMENT ||..o{ COURSE : "offers"
    DEPARTMENT ||..o{ TOPIC : "owns"
    STUDENT ||..o{ ENROLMENT : "has"
    COURSE ||..o{ ENROLMENT : "has"
    TOPIC ||..o{ QUESTION : "classifies"
    QUESTION ||--o| MCQ_QUESTION : "is a"
    QUESTION ||--o| TRUE_FALSE_QUESTION : "is a"
    QUESTION ||--o| NUMERIC_QUESTION : "is a"
    QUESTION ||--o| OPEN_ENDED_QUESTION : "is a"
    QUESTION ||--|{ QUESTION_VERSION : "has version"
    INSTRUCTOR ||..o{ QUESTION_VERSION : "authors"
    QUESTION_VERSION ||--o{ QUESTION_OPTION : "has option"
    QUESTION_VERSION ||..|| ANSWER_KEY : "has key"
    COURSE ||..o{ EXAM : "covers"
    INSTRUCTOR ||..o{ EXAM : "prepares"
    EXAM ||--o{ EXAM_QUESTION : "contains"
    QUESTION_VERSION ||..o{ EXAM_QUESTION : "used in"
    EXAM ||..o{ EXAM_SESSION : "scheduled as"
    ROOM ||..o{ EXAM_SESSION : "hosts"
    INSTRUCTOR ||--o{ PROCTOR_ASSIGNMENT : "is assigned"
    EXAM_SESSION ||--o{ PROCTOR_ASSIGNMENT : "has proctor"
    STUDENT ||..o{ REGISTRATION : "makes"
    EXAM_SESSION ||..o{ REGISTRATION : "receives"
    EXAM_SESSION ||..|{ SEAT_MOVEMENT : "has ledger"
    REGISTRATION |o..|{ SEAT_MOVEMENT : "causes"
    REGISTRATION ||..o| ATTEMPT : "leads to"
    ATTEMPT ||--|{ ANSWER : "contains"
    EXAM_QUESTION ||..o{ ANSWER : "answered by"
    ANSWER ||--o{ MARKING_PASS : "has pass"
    INSTRUCTOR ||..o{ MARKING_PASS : "marks"
    REGISTRATION ||..o{ PAYMENT : "paid by"
    ATTEMPT ||..o{ APPEAL : "appealed in"
    INSTRUCTOR |o..o{ APPEAL : "decides"

    CAMPUS {
        int campus_id PK
        string name UK
        string city
        string address
    }
    ROOM {
        int room_id PK
        int campus_id FK
        string room_code "unique per campus"
        int capacity
    }
    DEPARTMENT {
        int department_id PK
        string name UK
    }
    INSTRUCTOR {
        int instructor_id PK
        string full_name
        string email UK
        int department_id FK
        int coordinator_id FK "recursive"
        boolean is_active
    }
    STUDENT {
        int student_id PK
        string student_no UK
        string full_name
        string email UK
        string city
    }
    COURSE {
        int course_id PK
        string course_code UK
        string title
        int credits
        int department_id FK
    }
    ENROLMENT {
        int enrolment_id PK
        int student_id FK
        int course_id FK
        string status
        date enrolled_on
    }
    TOPIC {
        int topic_id PK
        string name UK
        int department_id FK
    }
    QUESTION {
        int question_id PK
        string question_code UK
        int topic_id FK
        string question_type "MCQ, TRUE_FALSE, NUMERIC, OPEN_ENDED"
        boolean is_active
    }
    MCQ_QUESTION {
        int question_id PK, FK
        boolean allows_multiple
    }
    TRUE_FALSE_QUESTION {
        int question_id PK, FK
    }
    NUMERIC_QUESTION {
        int question_id PK, FK
        string unit
        numeric tolerance
    }
    OPEN_ENDED_QUESTION {
        int question_id PK, FK
        int max_words
    }
    QUESTION_VERSION {
        int question_id PK, FK
        int version_no PK
        string stem_text
        numeric default_points
        int author_id FK
        timestamp created_at
        boolean is_current
    }
    QUESTION_OPTION {
        int question_id PK, FK
        int version_no PK, FK
        string option_label PK
        string option_text
    }
    ANSWER_KEY {
        int answer_key_id PK
        int question_id FK
        int version_no FK
        string key_value
        timestamp updated_at
    }
    EXAM {
        int exam_id PK
        string exam_code UK
        string title
        int course_id FK
        int prepared_by FK
        int duration_minutes
        numeric total_points
        timestamp created_at
    }
    EXAM_QUESTION {
        int exam_id PK, FK
        int position PK
        int question_id FK
        int version_no FK
        numeric points
    }
    EXAM_SESSION {
        int session_id PK
        int exam_id FK
        int room_id FK
        timestamp starts_at
        timestamp ends_at
        int capacity
        int free_seats
        string status
    }
    PROCTOR_ASSIGNMENT {
        int instructor_id PK, FK
        int session_id PK, FK
        string role
        string status
    }
    REGISTRATION {
        int registration_id PK
        int student_id FK
        int session_id FK
        int exam_id FK "same exam as the session"
        string status
        timestamp registered_at
        numeric fee_amount
        date fee_due_date
    }
    SEAT_MOVEMENT {
        int movement_id PK
        int session_id FK
        int registration_id FK "optional"
        int delta
        string reason
        timestamp moved_at
    }
    ATTEMPT {
        int attempt_id PK
        int registration_id FK, UK
        int exam_id FK "same exam as the registration"
        timestamp started_at
        timestamp submitted_at
    }
    ANSWER {
        int attempt_id PK, FK
        int position PK, FK
        int exam_id FK "same exam as the attempt"
        string response_text
        numeric awarded_points "empty until marked"
        timestamp answered_at
    }
    MARKING_PASS {
        int attempt_id PK, FK
        int position PK, FK
        int pass_no PK
        int marker_id FK
        numeric points
        timestamp marked_at
    }
    PAYMENT {
        int payment_id PK
        int registration_id FK
        numeric amount
        timestamp paid_at
        string method
    }
    APPEAL {
        int appeal_id PK
        int attempt_id FK
        string reason
        timestamp submitted_at
        timestamp decided_at
        string decision
        int decided_by FK
    }
    AUDIT_LOG {
        int audit_id PK
        string table_name
        string record_key
        string action
        jsonb old_value
        jsonb new_value
        string changed_by
        timestamp changed_at
    }
```

## 2. Entities (24, plus 4 question subtypes)


Every entity's attributes and keys are in the diagram. This table shows what kind of entity each one is.

| Entity | Kind | Primary key | Notes |
|---|---|---|---|
| CAMPUS | strong | `campus_id` | |
| ROOM | strong | `room_id` | `room_code` is unique per campus |
| DEPARTMENT | strong | `department_id` | |
| INSTRUCTOR | strong | `instructor_id` | recursive: `coordinator_id` points to another instructor |
| STUDENT | strong | `student_id` | `student_no` is a unique business ID |
| COURSE | strong | `course_id` | |
| ENROLMENT | associative (STUDENT–COURSE) | `enrolment_id` | unique `(student_id, course_id)` |
| TOPIC | strong | `topic_id` | |
| QUESTION | strong, supertype | `question_id` | `question_type` tells the subtype |
| MCQ_QUESTION | subtype | `question_id` | |
| TRUE_FALSE_QUESTION | subtype | `question_id` | |
| NUMERIC_QUESTION | subtype | `question_id` | |
| OPEN_ENDED_QUESTION | subtype | `question_id` | |
| QUESTION_VERSION | **weak** | `(question_id, version_no)` | identified through its QUESTION |
| QUESTION_OPTION | **weak** | `(question_id, version_no, option_label)` | identified through its QUESTION_VERSION |
| ANSWER_KEY | strong | `answer_key_id` | unique `(question_id, version_no)`, one key per version |
| EXAM | strong | `exam_id` | |
| EXAM_QUESTION | associative (EXAM–QUESTION_VERSION) | `(exam_id, position)` | stores `points` and the question version; unique `(exam_id, question_id)` |
| EXAM_SESSION | strong | `session_id` | |
| PROCTOR_ASSIGNMENT | associative (INSTRUCTOR–EXAM_SESSION) | `(instructor_id, session_id)` | stores `role` and `status` |
| REGISTRATION | associative (STUDENT–EXAM_SESSION) | `registration_id` | stores `status`, fee, due date |
| SEAT_MOVEMENT | strong | `movement_id` | the seat ledger |
| ATTEMPT | strong | `attempt_id` | one per registration |
| ANSWER | **weak** | `(attempt_id, position)` | identified through its ATTEMPT and the exam-question position |
| MARKING_PASS | **weak** | `(attempt_id, position, pass_no)` | identified through its ANSWER |
| PAYMENT | strong | `payment_id` | |
| APPEAL | strong | `appeal_id` | |
| AUDIT_LOG | strong, stands alone | `audit_id` | no relationships on purpose (see E6) |

## 3. Relationships

"Max" is the maximum cardinality A:B. "Part." is participation: total means every row of that entity must take part, partial means it may not.

| # | Relationship | Entity A | Entity B | Max | A part. | B part. |
|---|---|---|---|---|---|---|
| 1 | has | CAMPUS | ROOM | 1:N | partial | total |
| 2 | employs | DEPARTMENT | INSTRUCTOR | 1:N | partial | total |
| 3 | coordinates (**recursive**) | INSTRUCTOR (coordinator) | INSTRUCTOR (coordinated) | 1:N | partial | partial |
| 4 | offers | DEPARTMENT | COURSE | 1:N | partial | total |
| 5 | owns | DEPARTMENT | TOPIC | 1:N | partial | total |
| 6 | enrols (**M:N**, attributes `status`, `enrolled_on`) | STUDENT | COURSE | M:N | partial | partial |
| 7 | classifies | TOPIC | QUESTION | 1:N | partial | total |
| 8 | has version (identifying) | QUESTION | QUESTION_VERSION | 1:N | total | total |
| 9 | authors | INSTRUCTOR | QUESTION_VERSION | 1:N | partial | total |
| 10 | has option (identifying) | QUESTION_VERSION | QUESTION_OPTION | 1:N | partial | total |
| 11 | has key | QUESTION_VERSION | ANSWER_KEY | 1:1 | total | total |
| 12 | covers | COURSE | EXAM | 1:N | partial | total |
| 13 | prepares | INSTRUCTOR | EXAM | 1:N | partial | total |
| 14 | contains (**M:N**, attributes `position`, `points`) | EXAM | QUESTION_VERSION | M:N | partial | partial |
| 15 | scheduled as | EXAM | EXAM_SESSION | 1:N | partial | total |
| 16 | hosts | ROOM | EXAM_SESSION | 1:N | partial | total |
| 17 | supervises (**M:N**, attributes `role`, `status`) | INSTRUCTOR | EXAM_SESSION | M:N | partial | partial |
| 18 | registers for (**M:N**, attributes `status`, `registered_at`, `fee_amount`, `fee_due_date`) | STUDENT | EXAM_SESSION | M:N | partial | partial |
| 19 | has ledger | EXAM_SESSION | SEAT_MOVEMENT | 1:N | total | total |
| 20 | causes | REGISTRATION | SEAT_MOVEMENT | 1:N | total | partial |
| 21 | leads to | REGISTRATION | ATTEMPT | 1:1 | partial | total |
| 22 | contains (identifying) | ATTEMPT | ANSWER | 1:N | total | total |
| 23 | answered by | EXAM_QUESTION | ANSWER | 1:N | partial | total |
| 24 | has pass (identifying) | ANSWER | MARKING_PASS | 1:N | partial | total |
| 25 | marks | INSTRUCTOR | MARKING_PASS | 1:N | partial | total |
| 26 | paid by | REGISTRATION | PAYMENT | 1:N | partial | total |
| 27 | appealed in | ATTEMPT | APPEAL | 1:N | partial | total |
| 28 | decides | INSTRUCTOR | APPEAL | 1:N | partial | partial |
| 29 | is a (specialization) | QUESTION | the 4 subtypes | 1:1 | partial | total |

Notes on a few rows:

- **#3:** an instructor may have no coordinator, and an instructor may coordinate nobody, so both sides are partial.
- **#20:** every registration has at least one seat movement, but the opening movement of a session belongs to no registration.
- **#21:** only students who checked in have an attempt, so absent and cancelled registrations have none.
- **#28:** an appeal that is not decided yet has no deciding instructor.
- **#29:** for each question, exactly one of the four subtype rows exists (disjoint and total).

## 4. Requirements

| Requirement | Where it is in this ER |
|---|---|
| At least 14 entity types | 24 entities, plus 4 subtypes |
| Attributes and primary keys for every entity | Diagram and section 2 |
| Maximum cardinality at both ends | Diagram and section 3 |
| Total or partial participation at both ends | Section 3 |
| At least one weak entity | QUESTION_VERSION, QUESTION_OPTION, ANSWER, MARKING_PASS |
| At least two M:N with their own attributes | enrols (#6), contains (#14), supervises (#17), registers for (#18) |
| A recursive relationship | INSTRUCTOR coordinates INSTRUCTOR (#3) |
| A specialization | QUESTION into MCQ, TRUE_FALSE, NUMERIC, OPEN_ENDED (#29, section 5) |

## 5. Specialization: question types

- **Structure:** `QUESTION` is the supertype. It has four subtypes: `MCQ_QUESTION` (allows several correct options), `TRUE_FALSE_QUESTION` (no extra attributes), `NUMERIC_QUESTION` (unit, tolerance), and `OPEN_ENDED_QUESTION` (word limit). The subtypes are **disjoint** (a question is only one type) and **total** (every question is one of the four). The `question_type` column tells which one.
- **Representation I chose:** one `question` table with the `question_type` column and the type-specific columns (`allows_multiple`, `unit`, `tolerance`, `max_words`), kept correct with `CHECK` constraints. For example, `tolerance` can only be filled when the type is `NUMERIC`.
- **Why:**
  - The catalog's required table list has a single `exam.question`.
  - The subtypes have very few extra attributes (four columns in total), so four extra tables would be mostly empty.
  - Almost every query treats all questions together (success rates, active questions, exam questions), so one table avoids joining or `UNION`-ing four tables.
  - `exam_question` and the answer key only need to point at one table.
  - Downside: some columns are `NULL` for the other types. The `CHECK` constraints make sure the right ones are filled for each type.

## 6. ER assumptions

These are my own decisions, not from the instructor (the requirements document has A1 to A8; these are E1 onward).

- **E1:** Proctors and markers are instructors, so there are no separate proctor or marker tables.
- **E2:** A question keeps its type forever. A revision creates a new `QUESTION_VERSION`. The default points, options, and answer key belong to a version, so old exams keep working (BR4).
- **E3:** Whether an option is correct is stored only in `ANSWER_KEY`, never in `QUESTION_OPTION`. That way the answer key can be locked down (BR12) while options stay readable in the exam paper.
- **E4:** Every session starts with an opening seat movement for its capacity, so the running balance of the ledger starts from it. That is why `registration_id` on `SEAT_MOVEMENT` is optional.
- **E5:** An appeal is made against an attempt. The student is found through attempt, then registration.
- **E6:** `AUDIT_LOG` stands alone. It stores the table name and row key as text, with no foreign keys, so history survives when rows are deleted. `changed_by` is the database user.
- **E7:** The B3 relation `grader_assignment` is a normalization exercise only, so it is not part of this ER. I can add it if the catalog requires it.
- **E8:** exam_id is now stored on registration, attempt and answer.

## 7. How this maps to M2

Every entity except the 4 subtypes becomes a table in schema `exam`, so there will be 24 tables. The 12 table names the catalog requires are all there: `student`, `instructor`, `question`, `answer_key`, `exam`, `exam_question`, `exam_session`, `proctor_assignment`, `registration`, `seat_movement`, `answer`, and `audit_log`. If the design changes while I build, I update this diagram so the two always agree.
