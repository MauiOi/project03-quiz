# M1 Requirements: S2 Quiz & Exam Platform

This document describes what the system must do, before any design or code. It has two kinds of content, kept apart on purpose:

- **Stated by the project guidelines:** the six actors and their tasks, and the business rules BR1 to BR12 from the S2 catalog.
- **My assumptions:** things the catalog does not say, so I decided them. They are listed in section 3 as A1, A2, and so on. If the catalog says something different, I change the assumption and update the ER diagram.

## 1. Actors

The system has six actors. In the database they match these roles: Student = `student_portal`, Lecturer = `lecturer`, Registrar clerk = `registrar_clerk`, Proctor = `proctor`, Accountant = `accountant`, Administrator = `exam_admin`. There is also a read-only `auditor` role. It is not one of the six actors, and it can read but never write.

### 1.1 Student

- **Tasks:** enrol in courses, register for exams, pay fees, attend sessions, submit answers, appeal grades.
- **Reads:** own enrolments, own registrations and session details (date, room), own fees and payments, the exam paper (questions and options, no answer keys), own awarded points and grades, own appeals.
- **Creates or changes:** enrolments, registrations (through `register_for_session`), payments, answers inside own attempt, appeals.
- **Must not:**
  - read answer keys (BR12)
  - register when the session is full, has already started, the student has no active enrolment in the course, or the student already has an active registration for that exam (BR2)
  - change awarded points or grades (BR8, BR11)
  - change a registration status in a way the rules do not allow (BR3)
  - pay more than the fee (BR9)
  - see another student's data (A1)

### 1.2 Lecturer

- **Tasks:** create and revise questions, prepare exams, mark open-ended answers, handle appeals, view relevant results.
- **Reads:** questions and their versions, answer keys (allowed by BR12), exams and exam questions, answers to mark, appeals, results.
- **Creates or changes:** questions and new question versions, options, answer keys, exams, exam questions, marking passes (awarded points), appeal decisions.
- **Must not:**
  - give more points than the exam question is worth, over all marking passes added together (BR8)
  - change an old exam by revising a question (BR4)
  - delete a question that is used somewhere (BR10)
  - touch fees, payments, sessions, or registrations

### 1.3 Registrar clerk

- **Tasks:** manage exam sessions and student registrations.
- **Reads:** sessions, rooms, free seats, registrations, enrolment status of students, the seat ledger.
- **Creates or changes:** sessions, registrations (through `register_for_session`), cancellations, moving a student from one session to another, finalizing a session (A3).
- **Must not:**
  - read answer keys (BR12)
  - change awarded points or grades
  - touch fees and payments
  - change free seats or the seat ledger directly; only through the procedures (BR1, BR6)
  - cancel a registration that is not `REGISTERED`, or after the session has started (BR3)

### 1.4 Proctor

- **Tasks:** supervise exam sessions.
- **Reads:** own proctor assignments, the sessions they supervise (time, room), the list of registered students for those sessions.
- **Creates or changes:** check-in of students, from `REGISTERED` to `CHECKED_IN` (A2); withdrawing from own assignment.
- **Must not:**
  - withdraw if that leaves fewer than 1 assigned proctor per 40 seats, rounded up (BR5)
  - read answer keys (BR12)
  - mark answers, change grades, create registrations, or touch fees

### 1.5 Accountant

- **Tasks:** handle fees and payments.
- **Reads:** fees, payments, due dates, and outstanding amounts per student and registration.
- **Creates or changes:** payments, and the fee amount and due date of a registration (A4).
- **Must not:**
  - record payments that add up to more than the fee (BR9)
  - read answer keys (BR12)
  - touch marks, grades, sessions, or registration status

### 1.6 Administrator

- **Tasks:** manage the platform and its overall configuration.
- **Reads:** everything, including answer keys (BR12) and the audit log.
- **Creates or changes:** users and roles, set-up data (campuses, rooms, departments, courses), student and instructor records, answer keys.
- **Must not:**
  - delete a student, instructor, course, room, or question that is referenced somewhere (BR10)
  - edit or delete audit log rows (A5)
  - change free seats or the seat ledger directly; only through the procedures (BR6)

## 2. Business rules stated by the instructor (BR1 to BR12)

| Rule | What it says | Actors involved |
|---|---|---|
| BR1 | Free seats stay between 0 and the session capacity | Registrar clerk, Student |
| BR2 | Registration needs a free seat, a future session, active enrolment in the exam's course, and no other active registration for the same exam; it uses up one seat | Student, Registrar clerk |
| BR3 | Registration status goes `REGISTERED → CHECKED_IN → SUBMITTED → GRADED`; cancel only from `REGISTERED` before the session starts; `ABSENT` only from `REGISTERED` when the session is finalized | Student, Registrar clerk, Proctor |
| BR4 | Exam questions keep the question version and points from when the exam was built; later revisions do not change old exams or grades | Lecturer |
| BR5 | A proctor can withdraw only if at least 1 assigned proctor per 40 seats (rounded up) remains | Proctor |
| BR6 | Every seat change goes in the ledger; free seats equal the sum of ledger movements | Registrar clerk |
| BR7 | Finalizing a session grades all `SUBMITTED` registrations and marks `REGISTERED` ones `ABSENT`; it fails if any registration is `CHECKED_IN` or any answer is unmarked | Registrar clerk (A3), Lecturer |
| BR8 | Open-ended answers can have several marking passes, but the total cannot go over the exam question's points | Lecturer |
| BR9 | Exam total points equal the sum of its exam-question points; payments cannot go over the fee | Lecturer, Accountant |
| BR10 | Students, instructors, courses, rooms, and questions that are referenced cannot be deleted; exam questions can be deleted only if the exam has no sessions | Administrator, Lecturer |
| BR11 | Changes to answer keys, awarded points, and grades are logged with old value, new value, user, and time | Lecturer, Administrator |
| BR12 | Only lecturers and administrators can read answer keys; everyone else uses the exam-paper view, which has no keys | All |

## 3. Assumptions

These are my own decisions, not from the instructor.

- **A1:** A student can only see their own enrolments, registrations, fees, and results.
- **A2:** The proctor checks students in (`REGISTERED → CHECKED_IN`), and an attempt is created at check-in, with one answer row for each exam question.
- **A3:** The registrar clerk finalizes a session (the `finalize_session` procedure).
- **A4:** Each registration has one fee amount and one due date, and the fee can be paid in several smaller payments that never add up to more than the fee.
- **A5:** The audit log can only be added to, never edited or deleted.
- **A6:** Multiple-choice, true/false, and numeric answers are marked automatically against the answer key. Open-ended answers are marked by a lecturer.
- **A7:** An exam can have several sessions, and a student sits an exam in one session.
- **A8:** The pass mark is 50% of the exam's total points. This is only used for the pass-rate reports.

## 4. One successful operation: registering for a session

**Starting state:** session S7 has capacity 40, **1** free seat, and starts in the future. Its exam belongs to course C. The student has an active enrolment in C and no active registration for this exam.

**Steps:**

1. The student (or a registrar clerk) calls `register_for_session(student, S7)`. A transaction starts.
2. The database locks the S7 row, so nobody else can take the last seat at the same time.
3. It checks that S7 starts in the future. Yes.
4. It checks the student has an active enrolment in course C. Yes.
5. It checks the student has no other active registration for this exam. Correct.
6. It checks that free seats are more than 0. There is 1.
7. It creates the registration with status `REGISTERED`, and records the fee and due date (A4).
8. It adds a ledger row to `seat_movement` with −1 seat (BR6).
9. The ledger trigger lowers the free seats of S7 from 1 to 0.
10. The transaction commits.

**The database must keep true:**

- Free seats are 0, which is between 0 and capacity (BR1).
- Free seats equal the sum of the ledger movements (BR6).
- The student has exactly one active registration for this exam (BR2).
- The registration, the ledger row, and the seat change all happened together, or none did.

## 5. One rejected operation: registering for a full session

**Starting state:** the same session S7 now has **0** free seats. A second student, who is otherwise allowed to register, tries to register.

**Steps:**

1. `register_for_session(student2, S7)` is called. A transaction starts.
2. The database locks the S7 row. If another registration is still in progress, it waits for it to finish.
3. It checks the session is in the future, the enrolment is active, and there is no duplicate registration. All pass.
4. It checks free seats. There are 0, so the check fails.
5. The procedure raises a clear error, for example: `Session 7 is full: capacity 40, free seats 0`.
6. The transaction rolls back.

**The database must keep true:**

- Free seats stay at 0. They never go to −1 (BR1).
- Free seats still equal the sum of the ledger movements (BR6).
- No registration row, ledger row, or seat change is left behind. The failed attempt leaves no partial changes.

## 6. Later stages (not part of M1)

These two items depend on the original catalog wording. They belong to later milestones, so they do not affect M1:

- **M2:** the exact **closed-exam condition** that decides when the answer-key columns in the exam-paper view (`exam.v_exam_paper`) are filled in. I will add it when I build the views.
- **Final:** the exact privileges for each role. I will add them in the security part.
