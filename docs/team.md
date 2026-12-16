# How Words of Life is built: the team, the map and the line to release

Words of Life is one person's app built by many agents. This is the working agreement: the process
the author adopted whole on 2026-12-02. **The author owns the whole app and decides what is built and
what goes.** Agents do the staff work. Every piece of work is sized first, lands by itself through
`land.sh`, is released only from main, and a feature that lands is on trial until he says keep.
The docs are listed in AGENTS.md › "The map"; open work is in the task tracker, never BACKLOG.md.

## Who does what

| Role | Who | Owns |
|---|---|---|
| Product lead (the one owner) | The author | What is built and what is cut, what is built next, the names of things, the release line's yes. Only he decides these. |
| Engineers | Claude lane sessions, one per lane, each in its own worktree | Building a lane end to end, Mac and iPad, with its tests |
| Codex lanes | Codex (`gpt-6.1-sol`, xhigh), started clean | Long or mechanical building when a lane asks; never commits in a worktree (Claude commits its work) |
| UX integrator | the `ux-integrator` subagent (`.claude/agents/`) | Every pitch and every new screen against the product map: what it touches, whether it adds a second way, what it retires |
| Data and sync reviewer | fresh `data-safety-reviewer` subagents in `/wol-review` (three at once on a deep branch, one re-check, then a stop; Codex with the same checklist when the author asks) | Every plan and branch that touches the study, ink, models, migrations, export or sync |
| Screen walk | the `screen-walk` subagent (`.claude/agents/`) | The result of every standard and deep lane: before and after pictures of each screen it touched, iPad and Mac, and what he can no longer do or now needs more taps for |
| Staff engineer | `ARCHITECTURE.md`, `native/AGENTS.md`'s reliability rules, `tests/test_native_source.py` and the hooks | Boundaries and the bug classes that must never come back, enforced by checks |
| Release engineer | `native/tools/land.sh`, `release.sh`, the `/wol-release` skill | Main always green; installs only from green builds of main; a tag on every install |
| Technical writer | a gardening session, when its trigger fires (below) | Docs that stay true; stale lines fixed, not added to |

## From an idea to the author's iPad

1. **Idea.** Anything he asks for, and any finding, goes into the task tracker first, with how we know.
2. **Bet.** the author picks what is built next, a few things at a time; what isn't picked is dropped,
   not kept in a growing list. A trigger that is true (below) says what the next lane should be.
3. **Size it, then shape, review, build, prove and review the result** as its track asks (the next
   section; `/wol-lane` is the checklist), in its own worktree, on the Mac and the iPad both.
4. **Land** with `bash native/tools/land.sh <branch>`: onto the current origin/main, the gate at
   the tier its files give it, main pushed only when it passed.
5. **Release** with `bash native/tools/release.sh`: the newest green build of main on the Mac and
   the iPad at once, each study backed up first, the commit tagged. Never from a branch.
6. **Close.** The the task tracker task closed in the same turn, lessons put where they belong.

## The size of a change

The session that takes a request says its track in its first reply; `python3 scripts/ask_track.py
sort` reads it from the files, and `land.sh` gates by what the files say. This table is the one
copy of what each track needs; how a tier runs is in docs/verification.md › "The gate in tiers".

| | light | quick | standard | deep |
|---|---|---|---|---|
| It is | docs, a record, Python, library data that isn't built into the apps (a book through its skill), the tools | a fix or tweak in app code that is neither a screen nor his data; a file under `shared/`; a UI test; the gate's own script | something he sees: a screen, button, mode, menu item | what he wrote, drew, marked or prayed, or how it is kept (any code that opens or writes the store, `AppModel`, the widgets and share extensions); a model field; anything he uses taken away or moved |
| Shape | the commit message | three lines in the chat: what's wrong, the fix, the proof | a half-page pitch with **what he loses** (`docs/lanes/TEMPLATE-standard.md`, 40 lines) | the full pitch with its data-safety plan (`docs/lanes/TEMPLATE.md`, 100 lines); both with a `Status:` and a `Track:` line (`tests/test_lanes.py`) |
| His yes | no | no | when the "what he loses" list isn't empty | on the pitch, and on the loss list by name |
| Review before code | none | none | `ux-integrator` on the pitch | `ux-integrator` and the data-safety review |
| Review of the result | none | the author's own check | the screen walk | the screen walk; three data-safety reviewers at once, one re-check, then a stop |
| Gate at landing | none (the Python suite, when Python or the tools changed) | smoke, plus the UI classes the code map lists for its files and any it touched | area (full when a changed screen file has no code-map row with a test the gate runs) | full |
| Paper | the commit message | the record `land.sh` writes | the pitch, that record, and a trial row with its counter | the same, and `docs/objects.md` |
| Where it reaches | no app build: the repository, the data and Claude's tools; the open-source copy | his build at the next release, TestFlight with the next send, the open-source copy | the same | the same; TestFlight only after the public schema is deployed, when a model changed |

- A model field is deep whatever else is true: the public edition's CloudKit schema only grows.
- What the sorter can't see is the session's to raise with `land.sh --track deep`: something he
  uses taken away or moved inside a file that stays.
- `land.sh` refuses a branch that deletes, turns off or weakens a test of main's until each has
  its reason (`scripts/changed_tests.py`).
- The Mac logic suite and the smoke items run at every tier. What a tier left out runs after the
  push, and so does timing: a miss in either holds the next release, never the landing.

## On trial

A feature the author can use or not use lands with a counter (an ID in `FeatureCatalog`), a row in
`docs/trials.md` (under its decision, or its lane when it has none) and a review date about 30
days on. On that date the counts go in front of him with one question: keep, change or remove.
`tests/test_trials.py` fails the suite when a date passes with no outcome; the answer is his.

## Lanes at once

- **A built lane lands within 48 hours, or its pitch's Status says why not.** A lane not landed
  seven days after its pitch is cut smaller or dropped.
- **Three lanes at most with builds running**, on every surface together, until the gate is fast
  (the full tier's median under 30 minutes). It was six; the author raises it when the numbers earn it.
- **One lane, one landing, never a batch**, so each can be taken back alone.
- Notes and Ink lanes may run side by side (the author, 2026-10-29). A lane that depends on a lane not
  landed yet builds on that lane's branch tip and lands after it, in its own landing.
- A cross-cutting change (a rename, a save layer) is one session, not several.

## Done means

A lane is done when all of these hold, and not before:
- it landed through `land.sh` and, if the author uses it, it is released;
- every fix has a test that failed on the old code first, and the Mac and iPad sides were checked
  (or the reply says which wasn't seen);
- a feature he can use or not use has **its counter and its row in `docs/trials.md`**;
- a standard or deep lane's pitch is up to date: its Status, the reviews and their verdicts;
- its paper is in, and no more: `docs/app-map.json` for a screen added, moved or retired and
  `docs/code-map.md` for a new Swift file (checks hold both: `tests/test_app_map.py`,
  `tests/test_code_map.py`; a new screen file under `Views/`, `iOS/` or `Mac/` is named by a place,
  or listed under the map's `helpers` with why; a new place says where it sits and what it is drawn
  in (`sits`, `inside`), and a new sidebar row, iPhone tab or kind of tab names its place under the
  map's `code`, held by `tests/test_app_map_sits.py`); `docs/glossary.md` only when a name is new; `docs/objects.md` only for
  a deep lane; a second way to do something retired, or written down as a deliberate exception;
- **a decision only when a choice was made between real alternatives, or a rule changes** (about
  one lane in four; a lane that only builds what was asked writes none);
- the record is `land.sh`'s to write; the lane's part is a `Not seen:` block, five lines at most,
  in its pitch or a commit (docs/verification.md › "The landing's record");
- a publish that fails the public-tree scan is fixed by a rule in the rules files, never by a weaker
  scan (docs/open-source.md);
- its findings and "Later" items are in the task tracker, each in its place, and its tasks are closed.

## Triggers

There is no weekly, monthly or quarterly rhythm: it never ran. Each check fires from a number, and
`land.sh` prints the ones that are true at the end of every landing
(`python3 scripts/team_metrics.py --triggers`). The session that sees one says so in its reply.

| When this is true | This happens next |
|---|---|
| Repairs are over 30% of the last ten releases | The next lane is a cool-down: fixes and removals only |
| A gate tier passes under 90% of the time, or its median is over 20 minutes (five runs or more in 14 days) | The next lane fixes the gate |
| A trial's date passes | Keep, change or remove: the author's answer ("On trial") |
| Open tasks pass 120 (counted only by `python3 scripts/team_metrics.py --tasks`, which asks the task tracker: a session starting a lane runs it, a landing doesn't) | A triage session before any new lane: the Words of Life page read through, what landed closed, what was misfiled moved |
| Instructions a fresh chat loads pass 25,000 tokens | A gardening session: stale lines fixed or removed in AGENTS.md, docs, rules and memory |
| A lane is built and not landed for over 48 hours, or more than five branches are unmerged | Land or drop before starting another |

## Where lessons go

| The lesson is | It goes in |
|---|---|
| A rule that must hold every time | a check: a source guard, a test, a gate step or a hook (prose is a request, not a rule) |
| True for anyone working on this repo | `AGENTS.md`, or `native/AGENTS.md` for native work, kept short |
| Only when working in one folder | that folder's `AGENTS.md` (as `native/AGENTS.md`), which Claude and Codex both read there; `.claude/rules/*.md` with `paths:` for Claude-only rules |
| A procedure | a skill in `.claude/skills/`, with its row in AGENTS.md's skills table and its `.agents/skills` link (`python3 scripts/sync_skills.py`; `tests/test_skills.py` checks) |
| Evidence and history (why) | `docs/ipad-reliability.md`, `docs/verification/`, `docs/decisions/` |
| The author's preference or correction | auto memory |
| True in every repo | `~/.claude/shared/agent-common.md`, then `~/.claude/bin/sync-agent-memory` |

## Where a finding goes

A list of useful tasks only (the author, 2026-11-09, when it held 411). So a finding goes to one of
these, all on the Words of Life page in the task tracker:

| The finding is | It goes in |
|---|---|
| Something the author would feel, decide or do: a bug in what he uses, a feature, a content gap, a `Decide:` | a task, titled without "Words of Life:", saying what's wrong, who it affects and how we know |
| Only a real device can show it ("try X on the iPad") | a numbered line in the notes of the one by-hand task, `wol-1109-by-hand-checks`; never a task per release |
| A flaky or red test, a gate or tooling note | a line in the doc "Parked: flaky and red tests, gate notes" (`wol-doc-parked-tests-20261109`) |
| Speed work nobody feels yet | a line in the doc "Parked: speed leftovers nobody feels yet" (`wol-doc-parked-speed-20261109`) |
| A code chore, an edge case he won't meet, a known limit, a review's "Later" item | a line in the doc "Parked: code chores, small things and known limits" (`wol-doc-parked-chores-20261109`) |
| An idea for some later time | a task with a Someday kind |

- **Look before adding.** The open list and that kind's Parked doc may already hold it.
- **A Parked line** says what's wrong, what's left and where the evidence is (a file, a test, a
  record under `docs/verification/`), added with a `doc` op's `append`. A lane working nearby reads
  the Parked lines for its area first and takes what it can fix; a fixed line comes out.
- **A red test that points at a bug he'd feel** is that bug's task, not a Parked line.
- **The session that lands a fix closes its task in that turn**, with the commit or decision in the
  task's notes, and takes out the by-hand lines the author has answered.

## What we decided not to do

- **Story points, velocity, long specs and spec frameworks** (Kiro, Spec Kit): they coordinate many
  people, and their output is slow for one person to review.
- **More lanes for speed on a shared surface.** Parallel work helps where files are owned, and
  hurts where it isn't.
- **gstack's landing, QA and iOS skills here**: CLAUDE.md lists which fit and why.

## Measuring

`python3 scripts/team_metrics.py` prints the numbers to watch: what a fresh chat loads, the landing
gate by tier, second-try passes, repairs among the last ten releases, open lanes, trials, review
findings, and reliability rules still only prose. Changes to this process are judged by them.
