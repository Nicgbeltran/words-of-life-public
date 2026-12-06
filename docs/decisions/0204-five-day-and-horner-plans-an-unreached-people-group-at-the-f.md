# 204. Five Day and Horner plans; an unreached people group at the foot of Pray for (2026-11-21)

Status: In force. Area: Library and reference data. Amends 33 (calendar plans) and 187 (Pray for's ten for others and four for you).
Lane content-plans (docs/lanes/content-plans.md). Tests: test_content_plans.py, test_daily.py, DailyTests, ClaudeOpsTests (startPlan
fiveday and horner), the people group's tests named in docs/code-map.md.

The author, 2026-11-21: "download ALL the suggested things into word of life for content". Calendar plans: whole chapters never join a
pass (only parts of one chapter on near days do); a day with no readings isn't a reading day ("Not a reading day · next: …", and days
left count reading days; "No readings today." is retired). On M‘Cheyne's and Koechlin's real calendars no whole chapter repeats within
30 days, so their progress is unchanged.

Adds the Five Day Bible Reading Schedule ("make all the copies you want, as long as you don't alter or sell"; its 260 readings kept as
printed, on weekdays from the start day, one menu entry from week 1; server/fiveday.py) and Horner's ten lists (ten looping lists, a
method rather than a text; a new plan starts every list at its first chapter) as plans, with Claude's `startPlan` kinds `fiveday` and
`horner`.

Adds one unreached people group a day from Joshua Project's plain CSV (no key; free, non-commercial, credited "Data provided by Joshua
Project", linked; its photos, maps and profile text left out) at the very foot of Pray for, after Show all requests, under its own
heading: never one of the fourteen, no Prayed check, nothing stored in the study. Claude reads it with `wol people-groups` and MCP
`people_group_today`.
