# 258. New work carries a trial, a changed test says why, and checks fire from numbers (2026-12-06)

Status: In force. Area: Look, layout and first use. Amends 240 and 248. Lanes trials, lane-checks, triggers, pitch-status and
paper (`docs/lanes/paper.md`), steps 4 to 7 of the order of work adopted on 2026-12-02. Tools and docs only, no app version.
Tests: `tests/test_trials.py`, `tests/test_decisions.py`, `tests/test_changed_tests.py`, `tests/test_lanes.py`,
`tests/test_team_metrics.py`, `tests/test_landing_record.py`, `tests/test_land_flow.py`.
Trial: none (process rules, nothing he uses in the app).

The author, 2026-12-02, on the audit of how the app is built: "adopt the whole proposal, go M1", then on 2026-12-05 "Y1 your
pick, go M3". Decisions 240 and 248 made the gate fast; this one changes what a lane carries and what it writes. The audit
found a lane writing about 30 lines of paper for each line of record a reader used, features nobody measured staying for
good, test files edited so a gate would pass, and a calendar rhythm (weekly, monthly, quarterly) that never ran once.

**Decision.**

- **A feature he can use or not use is on trial.** It has a counter (a `FeatureCatalog` value) and a row in
  `docs/trials.md` with a review date. From 2026-12-08 a new decision carries a `Trial:` line: the counter and the date,
  or `none` and why. At the date the numbers decide keep, change or retire, and he says which.
- **A changed test says why.** `scripts/changed_tests.py <base> <head>` lists every test a branch edits or deletes. Each
  needs a line `Test changed: <name>: <reason>` in the pitch or a commit, or the landing check fails. A test that fails on
  the old code first is still the proof of a fix.
- **Lanes are checked before review.** A pitch stays one page; the `screen-walk` agent walks every screen a standard or deep
  lane touches; the reviewers run together, not one after another. A pitch's Status line is kept true as it moves.
- **Checks fire from numbers.** `land.sh` ends every landing with `scripts/team_metrics.py --triggers`, one line for each
  number over its limit and what happens next: repairs over 30% of recent releases (a cool-down lane), a gate tier's pass
  rate or median time (the next lane fixes the gate), a trial past its date (his keep, change or retire), too many open
  tasks (a triage session), a fresh chat's instructions too long (a gardening session), lanes built and not landed or too
  many unmerged branches (land or drop before starting another). The table is in `docs/team.md` › Triggers; it replaces
  the calendar rhythm, which never ran.
- **The paper is smaller.** `land.sh` writes the landing's record from its own log (`docs/verification/<date>-<lane>.md`),
  only for a green build, one file per landing. The lane adds a `Not seen:` block of five lines at most. A decision is
  written only when a choice was made between real alternatives or a rule changes. `docs/app-map.json` and
  `docs/code-map.md` change when a screen or a Swift file does; the glossary and the objects page only when a name is new or
  the lane is deep. The list of copyrighted works moved into the `add-library-content` skill, where it is read.

**What this gives up.** A hand-written record of each landing (its reader now sees the gate's own lines and the `Not seen:`
block). A pitch's long sections. A test edit with no reason, even a harmless one, now stops a landing until it has its line.
