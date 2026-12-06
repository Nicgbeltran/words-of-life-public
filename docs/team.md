# How Words of Life is built: the team, the map and the line to release

Words of Life is one person's app built by many agents. On 2026-10-17 the author asked for it to be
run "100% like a professional software engineering team would do it". This page is how it runs
now. The reasons and sources are in `.local/research/reports/Organizing Claude for Words of
Life.md` (not in git); what each of its 18 steps became is in "The setup plan" at the end.

The short version: **the author owns the whole app and decides what is built and what goes.** Agents
do the staff work around him (maps, reviews, guards, releases). Every piece of work is sized
first ("The size of a change"); standard and deep work starts as a pitch that says what it retires
and what he loses, is reviewed in a fresh context before code, and everything lands on main only
through `land.sh` and is released only from main.

## Who does what

| Role | Who | Owns |
|---|---|---|
| Product lead (the one owner) | The author | What is built and what is cut, the weekly bet, the names of things, the release line's yes. Only he decides these. |
| Engineers | Claude lane sessions, one per lane, each in its own worktree | Building a pitched lane end to end, Mac and iPad, with its tests |
| Codex lanes | Codex (`gpt-6.1-sol`, xhigh), started clean | Long or mechanical building when a lane asks; never commits in a worktree (Claude commits its work) |
| UX integrator | the `ux-integrator` subagent (`.claude/agents/`) | Every pitch and every new screen against the product map: what it touches, whether it adds a second way, what it retires |
| Data and sync reviewer | Codex in `/wol-review`, with `.claude/agents/data-safety-reviewer.md`'s checklist | Every plan and branch that touches the study, ink, models, migrations, export or sync |
| Staff engineer | `ARCHITECTURE.md`, `native/AGENTS.md`'s reliability rules, `tests/test_native_source.py` and the hooks | Boundaries and the bug classes that must never come back, enforced by checks |
| Release engineer | `native/tools/land.sh`, `release.sh`, the `/wol-release` skill | Main always green; installs only from green builds of main; a tag on every install |
| Technical writer | a doc-gardening session each month | Docs that stay true; stale lines fixed, not added to |

## Where things are

| What | Where |
|---|---|
| The rules every agent follows | `AGENTS.md` (Claude and Codex), `CLAUDE.md` (Claude's extras), `native/AGENTS.md` (native work, read by Codex lanes started in native/) |
| How the code is laid out, and what never happens | `ARCHITECTURE.md` |
| Every place in the app and how they connect (the app map) | `docs/app-map.json`. One place as a card: `python3 scripts/app_map.py show <place>`; the places a file belongs to: `… touching <file>`; the shortest way from one place to another: `… route <from> <to>`; the places a few words find: `… find <words>`; the page, the window drawn for the Mac, the iPad or the iPhone with one place open beside it (its shortest way, what leads in and out), is (link withheld) |
| The app's objects, every action on each, every place to write a note | `docs/objects.md` |
| One name per thing and per mode; words not to use | `docs/glossary.md` |
| Feature → files, tests, decision | `docs/code-map.md` |
| Decisions, numbered, with status | `docs/decisions/` (index: `docs/decisions/README.md`) |
| What was checked for each release | `docs/verification.md` (how) and `docs/verification/` (each record) |
| Why the iPad hung or crashed, and the rules that came from it | `docs/ipad-reliability.md`; the short rules are in `native/AGENTS.md`, which loads by itself for native work |
| Lane pitches | `docs/lanes/` (template: `docs/lanes/TEMPLATE.md`) |
| The notes rewrite (the chosen design) | `docs/notes-rewrite.md` |
| Open work, findings, follow-ups | The task tracker, Words of Life project, each in its place ("Where a finding goes" below). Not BACKLOG.md, not memory. |
| Preferences and corrections only the author can give | auto memory |
| Procedures | `.claude/skills/`, one copy each, listed in AGENTS.md › "Skills, for every agent" so any agent finds them; `.agents/skills/` links to them for Codex (`scripts/sync_skills.py`) |
| Checks that run by themselves | `.claude/hooks/` (writes into the real study or the vault refused; `git add -A` refused; Swift edits parsed; source guards before a turn ends) |

## From an idea to the author's iPad

1. **Idea.** Anything the author asks for, and any finding, goes into the task tracker (Words of Life)
   first, with how we know, in the place "Where a finding goes" gives it.
2. **Bet.** the author picks what is built next, a few things at a time; what isn't picked is
   dropped, not kept in a growing list (it comes back if it matters). Claude prepares the
   choice: each candidate's pitch, cost and what it would retire.
3. **Pitch.** One page from `docs/lanes/TEMPLATE.md`: the problem in his words, the appetite,
   what it adds, **what it retires**, the objects and screens it touches, no-gos, rabbit holes,
   the data-safety plan and the proof.
4. **Reviews before code.** The `ux-integrator` checks the pitch against the map; the data-safety
   review checks the plan when the study, ink, models or sync are touched (deep work). A lane whose
   **what he loses** list isn't empty (it takes away, moves or renames something he uses) waits for
   his yes on that list, by name; a deep lane waits for his yes on the pitch too. Steps 3 and 4 are
   for standard and deep work: light and quick work goes from step 1 to step 5.
5. **Build.** In the lane's own worktree, on the files the pitch names. Every compile is under the
   shared build lock. The reliability rules load by themselves; the hooks parse each Swift edit
   and run the source guards before a turn ends.
6. **Prove.** A test that fails on the old code first, for every fix. Writing is checked by where
   the ink is, not by stroke counts. Mac and iPad (a simulator at least; say when not seen).
7. **Review the branch.** Codex with the same checklists (`/wol-review`). Findings go back to the
   lane, each fixed with a regression test or disputed; later rounds cover only the fix commit.
8. **Land.** `bash native/tools/land.sh <branch>`: onto the current origin/main, the release gate
   at the tier the change's size gives it (below), the Python suite for Python, nothing for docs;
   main is pushed only when it passed. It then brings the main checkout up to date (when it has nothing
   uncommitted), so chats started in the project folder read what just landed. The decision number is taken here, and the map's three files are updated in
   the same landing.
9. **Release.** `bash native/tools/release.sh`: the newest green build of main, on the Mac and the
   iPad at once, each study backed up first, the commit tagged `v<version>-b<build>`. Nothing is
   ever installed from a branch.
10. **Record and close.** A short entry under `docs/verification/`, the the task tracker task closed in
    the same turn with the commit or decision that did it, lessons put where they belong (below).

## The size of a change

The author adopted three tracks on 2026-12-02 (quick, standard, deep); the gate has followed them
since lane fast-lane (2026-12-05), which added **light** for what isn't built into the apps at all.
The session that takes a request says its track in its first reply, and
`python3 scripts/ask_track.py sort` checks it from the files (docs/verification.md › "The gate in
tiers"). `land.sh` gates by what the files say, whatever the session called it.

| | light | quick | standard | deep |
|---|---|---|---|---|
| It is | docs, a record, Python, library data that isn't built into the apps (a book through its skill), the tools | a fix or tweak in app code that is neither a screen nor his data; a file under `shared/`; a UI test; the gate's own script | something he sees: a screen, button, mode, menu item | what he wrote, drew, marked or prayed, or how it is kept (any code that opens or writes the store, `AppModel`, the widgets and share extensions); a model field; anything he uses taken away or moved |
| Shape | the commit message | three lines in the chat: what's wrong, the fix, the proof | a half-page pitch with **what he loses** | the full pitch with its data-safety plan |
| His yes | no | no | when the "what he loses" list isn't empty | on the pitch, and on the loss list by name |
| Review before code | none | none | `ux-integrator` on the pitch | `ux-integrator` and the data-safety review |
| Gate at landing | none (the Python suite, when Python or the tools changed) | smoke, plus the UI classes the code map lists for its files and any it touched | area (full when a changed screen file has no code-map row with a test the gate runs) | full |
| Where it reaches | no app build: the repository, the data and Claude's tools; the open-source copy | his build at the next release, TestFlight with the next send, the open-source copy | the same | the same; TestFlight only after the public schema is deployed, when a model changed |

- A model field is deep whatever else is true: the public edition's CloudKit schema only grows.
- The sorter reads file names, `@Model` and whether a file's code opens or writes the store. What it can't see is the session's to raise with
  `land.sh --track deep`: something he uses taken away or moved inside a file that stays.
- The Mac logic suite (every unit test) and the smoke items run at every tier; the items a tier
  left out run after the push (the full step).

## Lanes at once

- **Notes and Ink: lanes may run side by side** (the author, 2026-10-29; it was one lane at a time
  until then, because the bugs that lost writing came from canvases built side by side). A lane that
  depends on a lane not landed yet builds on that lane's branch tip, and lands after it: the merger
  orders each batch by dependency (docs/notes-rewrite.md's N2–N7 and the lanes built on them).
- **Other surfaces** (the reader, the library, prayer, Memory, sermons, Claude's tools, Python
  data): up to two lanes per surface, and six lanes in all (the author raised it from four on 2026-10-29).
  Lanes split by file ownership merged about 50 files without a conflict; nine lanes and four
  chats at once took the load average to 160 and five lanes claimed one decision number.
- A cross-cutting change (one that touches many areas, like a rename or a save layer) is one
  session, not several, so its decisions aren't made again in each part.

## Done means

A lane is done when all of these hold, and not before:
- its pitch is up to date, with the reviews and their verdicts;
- it landed through `land.sh` (main is green with it) and, if the author uses it, it is released;
- every fix has a test that failed on the old code first, and the Mac and iPad sides were checked
  (or the reply says which wasn't seen);
- `docs/app-map.json`, `docs/objects.md`, `docs/glossary.md` and `docs/code-map.md` say what
  changed, and any second way to do something is retired or written down as a deliberate exception
  (the Python suite holds the map to the code: a new screen file under `Views/`, `iOS/` or `Mac/` is
  named by a place, or listed under the map's `helpers` with why, or `tests/test_app_map.py` fails; a
  new place says where it sits and what it is drawn in (`sits`, `inside`), an opened one has a link to
  it, and a new sidebar row, iPhone tab or kind of tab (`SidebarPlan.Row`, `PhoneTab`, `Tiles.Tab`,
  `TabPage`) names its place under the map's `code`, or `tests/test_app_map_sits.py` fails);
- the decision is in `docs/decisions/` and the record in `docs/verification/`;
- a publish that fails the public-tree scan is fixed by a rule in the rules files, never by a weaker
  scan (docs/open-source.md);
- its findings and "Later" items are in the task tracker, each in its place (below), and every task it
  finished is closed.

## The rhythm

| When | What | Who |
|---|---|---|
| Each week (about 30 minutes) | The bet: what is built next, what is cut | The author, with Claude's prepared choice |
| Every 4 or 5 releases | A cool-down release that only pays down UX debt and removes things, with a fresh-context review of his two real jobs (sermon notes on the iPad, study on the Mac) against usability heuristics, findings to the task tracker, and a 15-minute think-aloud by the author on the worst flow | Claude runs it; the author does the think-aloud |
| Monthly | Doc gardening: stale lines fixed or removed in AGENTS.md, docs, rules and memory; the Words of Life page in the task tracker read through (what landed closed, what was misfiled moved, the open count noted); `/doctor prompt-audit`; `python3 scripts/team_metrics.py` recorded | a Claude session |
| Quarterly | Keep, merge, hide or remove: every feature by how often it's used (decision 112's counts, once built) | The author decides, Claude prepares |

## Where lessons go

| The lesson is | It goes in |
|---|---|
| A rule that must hold every time | a check: a source guard, a test, a gate step or a hook (prose is a request, not a rule) |
| True for anyone working on this repo | `AGENTS.md`, or `native/AGENTS.md` for native work, kept short |
| Only when working in one folder | that folder's `AGENTS.md` (as `native/AGENTS.md`), which Claude and Codex both read there; `.claude/rules/*.md` with `paths:` for Claude-only rules |
| A procedure | a skill in `.claude/skills/`, with its row in AGENTS.md's skills table and its `.agents/skills` link (`python3 scripts/sync_skills.py`; `tests/test_skills.py` checks) |
| Evidence and history (why) | `docs/ipad-reliability.md`, `docs/verification/`, `docs/decisions/` |
| Open work or a finding | The task tracker, Words of Life, in the place "Where a finding goes" gives it |
| The author's preference or correction | auto memory |
| True in every repo | `~/.claude/shared/agent-common.md`, then `~/.claude/bin/sync-agent-memory` |

## Where a finding goes

On 2026-11-09 the Words of Life list held 411 open tasks. 97 were already done on main, 75 were
by-hand checks, and 117 were test, gate, speed and code chores the author would never feel. He asked
for a list of useful tasks only; the audit that cut it to 88 is the page's doc "Audit, 2026-11-09".
So a finding goes to one of these, all on the Words of Life page in the task tracker:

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
  the Parked lines for its area first and takes what it can fix; a fixed line comes out. The
  audit's lines end with the uid of a closed task that holds fuller notes.
- **A red test that points at a bug he'd feel** is that bug's task, not a Parked line.
- **The session that lands a fix closes its task in that turn**, with the commit or decision in the
  task's notes. A release's record takes out the by-hand lines the author has answered.

## Measuring

`python3 scripts/team_metrics.py` prints the numbers to watch: what a fresh chat loads before its
first step, versions and patch releases, Codex findings per review, and how many reliability
rules are still only prose against how many are guarded. Escaped data-loss bugs (found after a
release) are counted in the cool-down from the task tracker. Perception misleads (developers in
METR's trial were 19% slower with AI while feeling 20% faster), so changes to this process are
judged by these numbers.

## What we decided not to do

- **gstack's `/ship`, `/land-and-deploy`, `/qa`, `/learn`, the iOS skills** and the web design
  skills: they fight `release-gate.sh`, the memory routing or this XcodeGen project, or assume a
  website (`.claude/settings.json` turns them off here; CLAUDE.md lists what fits).
- **Story points, velocity, long specs and spec frameworks** (Kiro, Spec Kit): they coordinate many
  people, and their output is slow for one person to review.
- **More lanes for speed on a shared surface.** Parallel work helps where files are owned, and
  hurts where it isn't.

## The setup plan (2026-10-17)

What each of the research report's 18 steps became. Everything here landed on main as 7f91fdf
(2026-10-17) unless the row says it waits; the record is docs/verification/2026-10-17-the-team-setup-hooks-guards-map-and-split-logs.md.

| # | Step | What it became |
|---|---|---|
| 1 | origin/main the only release line; ship 0.85.0 | Done by the fast-release lane: `land.sh` lands onto main and `release.sh` installs only green builds of main; 0.85.0 landed as b02549e and is installed (tag `v0.85.0-b97`). Deleting the old `release-*` branches is the author's (auto mode refuses it). |
| 2 | The release must contain main; tag each install | `release.sh` tags every install (fast-release) and now refuses a build not on origin/main unless `--off-main "<why>"` (cdbac3e). |
| 3 | Reliability log out of every chat | df6fd3e moved it to a path rule; a13db33 folded the rules into `native/AGENTS.md`, which Claude reads by itself for native work (tested on Claude Code 2.1.301) and Codex reads in native/. |
| 4 | Split the global CLAUDE.md | Done 2026-10-17 (`~/.claude/shared/agent-common.md` and `sync-agent-memory`; topic files in `~/.claude/rules` and `shared/reference`): 106 KB to 30 KB. |
| 5 | Narrow gstack here | 74ce636 (`skillOverrides`), CLAUDE.md's list; auto-upgrade and telemetry stay on, the author's choice. |
| 6 | Stale instructions and permissions | 63ce111 and a13db33 fixed the stale lines (Native gaps, the launch.py rule, "not built", "in progress", the web-era architecture page). The rewritten allowlist is a proposal waiting for the author. |
| 7 | Prune worktrees and memory | Worktrees: a cleanup chat removed most; the rest wait on the author. Memory: the index was cut to 7 KB (about 2,900 tokens). Cutting it further to preferences only was decided against: what's left is short, and some entries (the MacArthur and IVP copyright limits) aren't anywhere else; the monthly doc gardening reviews it. |
| 8 | The product map; AGENTS.md as a map | d4d40ba (`docs/objects.md` with all 69 ways into writing a note, `docs/glossary.md`, `ARCHITECTURE.md`, `docs/code-map.md`), a13db33 (AGENTS.md as a map). Which way in is the one to keep is the notes rewrite's choice, already made. |
| 9 | Source guards and hooks | 5049ba6 (five guards: measured layout, rounded hit shapes, self-delegating canvases, first responder in updateUIView, CloudKit-unsafe models), 9f1ff60 (the glossary ratchet), the hooks 4a453cf onward. |
| 10 | Data-safety tests and reviewer | The reviewer and its checklist (e3ef1cc); Codex runs the same list (`/wol-review`). The property tests for the stroke merge belong to notes-rewrite lane N2, which replaces that merge: writing them now would be a second lane on Notes and Ink. |
| 11 | Project skills and reviewers | e3ef1cc: `/wol-lane`, `/wol-review`, `/wol-release`, `/wol-sim-scratch`, `ux-integrator`, `data-safety-reviewer`. |
| 12 | Pitch, integrator review, lane cap | `docs/lanes/TEMPLATE.md`, the `ux-integrator`, "Lanes at once" above. The author kept the default caps (2026-10-17). |
| 13 | Screen inventory and mode map | `scripts/screen_inventory.py`; `land.sh` makes it after every gate (cdbac3e). It covers what the UI tests photograph. The app map (`docs/app-map.json`, `scripts/app_map.py`, 2026-10-17) covers every section, how they connect and every mode, from the code. |
| 14 | Decision and verification logs split | 306789f: `docs/decisions/` (110 decisions, by area, with status) and `scripts/decisions.py`, `docs/verification/` (67 records), `docs/reliability/` (13 incidents); checked line for line. `land.sh` checks decision numbers on every landing that adds one (cdbac3e). |
| 15 | The notes model and one save layer | The author chose it (a3bae57, docs/notes-rewrite.md); lanes N1–N7 build it, N1 first. |
| 16 | Usage counts, quarterly audit, Labs expiry | Labs review dates and their test (63ce111). Counting use: the author said yes (decision 112); built as a lane after N2 lands. |
| 17 | Feature folders and lane-name renames | Waits for a week with no lanes open, which the author picks: N1 is editing the reader now, and moving 400 files would collide with it. |
| 18 | Cool-downs, reviews, gardening, measuring | "The rhythm" and "Measuring" above, `scripts/team_metrics.py`. The author kept the default cadence (2026-10-17). |
