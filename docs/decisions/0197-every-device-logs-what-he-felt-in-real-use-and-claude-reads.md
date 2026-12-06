# 197. Every device logs what he felt, in real use, and Claude reads it (2026-11-09)

Status: In force. Area: Look, layout and first use. Shipped in 0.155.0.

The author, 2026-11-09: "from now on, if the data from real usage time could all be collected so it is easier for
problems to always be found that would be perfect". Lane real-use-timing (docs/lanes/real-use-timing.md).

**Decision.** Every shipping build on the real devices keeps a timing log (`Model/TimingLog.swift`): a stall is a pass of
the main run loop of `TimingLog.felt` (0.05 s) or more, with the screen in front, the last named action and how long
before it was, and the device and version; and two launch times, the first frame and the Bible's text. The earlier
"nothing of the meter ships" holds for `SpeedMeter`'s timer and its dump, which stay debug only; this log is a different
instrument.

- **Two run-loop observers, no timer.** A timer at 100 Hz would wake the iPad through a sermon; observers cost nothing
  idle and about half a microsecond a pass. The log agreed with `SpeedMeter` stall for stall on one launch.
- **Nothing in the touch path.** No gesture recognizer, no event monitor, so a button with no named action shows as its
  screen. Names are added where the log shows a large unnamed share.
- **Timing and names only.** An action is a `StaticString`, a `FeatureCatalog` case or a `TimingScreen`; a screen is a closed
  enum from an exhaustive switch. No `String` goes in.
- **Each device's file reaches the Mac through the app's iCloud Drive container** (`Timing/<kind>-<id>.jsonl`, the
  container `ReferenceSync` uses); not the study's models, the archive or CloudKit. `wol timing` and MCP `timing` read it.
- **A launch's rows say where its time went** (lane launch-phases, 2026-11-22, after a launch the system ended at 10 s
  and one of 12.6 s that the two launch times couldn't explain). `first-frame` and `first-content` carry the points
  reached (`ph`), what ran and for how long (`sp`, `n`), counts and facts (`c`, `f`, `first`); the launch is timed to
  its end (two seconds without a felt stall after its frame, something he does, leaving, or a minute) and closes with
  `launch-settled`; a window made long after the app began is `window-frame`, `window-content` and `window-settled`; a
  launch the system ends while it is being timed is logged by the next launch as `launch-cut-short`, from a small file
  beside the log. Names are cases in `Model/LaunchPhases.swift`. The
  scene turning active within a minute of a launch, before the text, no longer counts as something he did.
- Only a Release build on a real device, opening the real study, writes the real log. Bounded at 512 KB, written off the
  main thread. An empty `timing-off` file beside the log turns it off at the next launch.

Three neighbours keep their jobs, deliberate exceptions: `SpeedMeter` (the gate's limits and the tours), MetricKit (crashes,
watchdog kills, iOS's own hang reports), `feature_use` (how often; this is how long).

**Would change it:** ink latency needs PencilKit's own numbers, which this can't see. If the unnamed share stays large,
name more actions, or reconsider a passive hook on touches; if `SpeedMeter` and the log keep agreeing, fold the debug timer in.

Tests: `TimingLogTests`, `LaunchPhasesTests`, `tests/test_timing.py`, `test_no_word_of_his_reaches_the_timing_log`, `test_the_timing_log_costs_nothing_idle_and_stays_out_of_the_touch_path`.
Record: docs/verification/real-use-timing.md.
