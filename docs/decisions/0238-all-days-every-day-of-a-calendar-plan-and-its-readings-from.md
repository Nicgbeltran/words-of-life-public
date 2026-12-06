# 238. All days: every day of a calendar plan and its readings, from its row on Today (2026-12-02)

Status: In force. Area: Look, layout and first use. Shipped in 0.169.0 (236). Lane plan-all-days (docs/lanes/plan-all-days.md). Tests: DailyTests
(`testAllDaysListsEveryDayOfACalendarPlan`), DailyPlainTests, ClaudeOpsTests (`testStartPlanFromHisOwnDays`).

The author, 2026-12-02: "Make it so I can easily see the expected reading for each day for advent since rn I can't readily
find that from today tab." His Advent 2026 plan (a `days` plan, kept as the topical kind) showed only today's readings and
From earlier days.

- A calendar plan's row in Today's reading (M‘Cheyne, the Five Day schedule, Horner's lists, topical and his own days'
  plans) has an **All days** pill where Add 30 days sits on a sequence plan; Day by Day keeps its own box.
- It opens a sheet, "<plan> · All days", on Mac, iPad and iPhone: one row a day (date, day number, Today marked and opened
  on), its readings as the row's ticks (`PlanTick`, shared: tick to mark read, the name opens the reading and closes the
  sheet). A day gone by says how many readings are left, a skipped day says Skipped (Undo stays on the row), a day with
  none says Not a reading day.
- What counts read is `Daily.calendarStatus`'s one pass (`PlanStatus.readings`, `Daily.planDays`); no new rule, model or op.
- A topical or his own days' plan is no one's calendar, so its row no longer carries M‘Cheyne's credit line.

What would change it: a plan he'd want to edit day by day (move a reading, add a day), which would be an op, not this sheet.
