# 207. A launch shows the page before it reads the study's writing, when the page doesn't need it (2026-11-23)

Status: In force. Area: Look, layout and first use. Lane launch-speed (docs/lanes/launch-speed.md); builds on 197
(the launch's own record) and 193 (reads kept until they change, `MainSteps`). Not yet in a version: its number is
this landing's. Tests: `LaunchSpeedTests`, `LaunchPhasesTests`, `tests/test_timing.py`, four guards in
`tests/test_native_source.py`.

His iPad took 12.6 s to a first frame (2026-11-21) and the system ended a launch at its 10 s limit (2026-11-22).
The launch's own log (lane launch-phases) showed the first layout spending 3.8 s or more working out sermon marks
for a chapter that has none: every chapter's first layout built the study-wide reading of the writing (the
coverage index, every piece and change, the rule) to learn that 1,180 of his 1,189 chapters have no sermon mark.

- **A chapter's sermon marks ask the rows who could mark it before reading the study's writing**
  (`sermonMarkCandidates`, then `sermonMarkBlocksOfTheStudy`). The rule that answers is a superset by
  construction and is never narrowed to save time: any sermon piece anchored in the chapter, every row of every
  leaf, every copy of a sermon's row, unsaved rows included, and a read that fails says yes. Nothing is kept. A
  test holds it equal to the study's answer.
- **What the first layout no longer reads is read after the first frame in five steps**, each a pass of the main
  thread with the window given a turn between (`readWritingInSteps`, `MainSteps`), ahead of the upkeep: the index,
  the changes, the reading, the rule's sources, the rule's walk. Never left to land whole on the first thing that
  asks. Today's and Prayer's lists fill after them.
- **Work the first window waits for may start on a worker and be waited for under a lock that gives the waiter's
  priority to the worker** (`DrawingFiles.begin`, `WarmedOnce` for the books that are one book): the same answer,
  never a default, nothing kept between launches.
- **Which files are missing is kept only from a scan that finished** (`SQLITE_DONE`), with a busy timeout; a store
  that stays locked is waited on three times a launch. Before, an open error or a lock was kept as "none missing".
- **The reading builds the coverage index before it fetches its rows**, so a batch that arrives between the two is
  dropped by the count that moved (a hole older than this lane, found by its data-safety review).
- **A launch built with the app not in front keeps building its window.** It says so in the log, with a row of its
  own (`launch-background`) and a note on what a launch cut short leaves (`background`). The window's first build,
  `App.init` and the steps have their own marks and spans.

**Measured** (Mac, a private copy of his study, medians of three; docs/reliability/a-launch-read-the-studys-writing-before-its-first-frame-2026-11-23.md):
the first layout of a chapter no sermon stands on 630–694 ms → 151–161 ms; a sermon's chapter unchanged
(805–831 ms); the window's reads of the model 781 → 509 ms; the longest pass after the first frame 301 → 308 ms;
the first layout and every pass after it 4,394 → 4,401 ms. The launch is no shorter; the page comes sooner in it.

**What it costs:** the index is one pass after the frame (125–132 ms on the Mac, about a second on a throttled
iPad); a tap during the steps that needs the reading builds what is left in one pass (up to 254 ms on the Mac, 367
with the walk); Today's and Prayer's lists fill about 0.8 s after the frame on the Mac against 0.2 s; a chapter
with a sermon or a note's leaf (36 of his) still reads everything before the frame.

**Not decided here:** building no window until the scene leaves the background; the reading off the main thread.

**Would change it:** a row from a launch he opened himself still slow in the steps (then the reading moves off the
main thread, a lane of its own); background launches still ended at 10 s (then no window is built until the scene
leaves the background); the `sidebar` mark showing the iPad builds its hidden sidebar at launch (then what it reads
waits for it to be opened).
