# 159. A reading plan on chosen weekdays, and days skipped on purpose (2026-10-29)

Status: In force. Area: Memory. Lane: docs/lanes/plan-reading-days.md (wave 2, W2-05; built
2026-10-29 on claude/wave-plan-days by the books worker, on the daily worker's DAILY lane). Amends 33
(M‘Cheyne’s calendar: a skipped day leaves its readings out of From earlier days).

The author approved the pitch with every pick on 2026-10-29 ("your picks on all the wave 2 questions"):
the names as pitched, no reminders, Skip only for calendar plans, no history of weekday changes.
Reviewed by the data-safety-reviewer (Claude) before code and on the branch, and by the integrator.

- **A plan reads on its reading days.** Reading days… in a plan's ⋯ on Today chooses a sequence
  plan's weekdays from today, with both ways of fitting shown before saving: Keep the end date (more a
  reading day) or Keep the pace (a later end). Days before the change count as they did; the expected
  line restarts where the weekdays took effect. A day off says Not a reading day and names the next.
- **A day skipped on purpose (Skip a day…, any plan)** isn't a reading day and never counts as behind;
  reading done that day still counts read; a calendar plan's skipped readings leave From earlier days
  and the plan still finishes. Skipped days lists each with Undo, which keeps the row as a tombstone.
- **The model**: `ReadingPlan.readingDays`, `readingDaysFrom` (String, "" every day, so every plan read
  as before) and `ReadingPlanSkip` (one per `<plan>/<day>`, the newest copy wins everywhere), all
  CloudKit-safe; the store backs itself up before migrating (proven on scratch copies). Nothing writes
  the reading log. The archive carries both; `wol` reads the same rule; Claude's `changePlan` takes
  `readingDays` and `keep`, with new `skipPlanDay` and `undoSkip`.

Tests: PlanReadingDaysTests, ClaudeOpsTests, StudyExportTests (the round trip), PlanReadingDaysUITests;
tests/test_daily.py, tests/test_native_export.py.
