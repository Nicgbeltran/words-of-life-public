# iPad reliability: required project knowledge

This is shared knowledge for humans, Codex and Claude. Read it before changing
native layouts, drawing tools, startup, persistence, sync or iPad tests. Keep it
current when a reliability fix lands. Evidence and release results are in
[verification.md](verification.md); design decisions are in
[decisions/](decisions/README.md), especially decision 11.

The short rules that came from these incidents are in `native/AGENTS.md` (Claude reads it by
itself for native work; Codex when started in native/). Each incident is its own file in
[reliability/](reliability/); read the one that matches the code you are changing, and add a
file (and a line below) when a repair lands.

## Incidents and audits

- [Confirmed failures and fixes](reliability/confirmed-failures-and-fixes.md)
- [Wider audit, 2026-10-12](reliability/wider-audit-2026-10-12.md)
- [Sustained-session checks](reliability/sustained-session-checks.md)
- [Research clippings release checks (Release-verified 2026-10-15; multi-window checks open)](reliability/research-clippings-release-checks-release-verified-2026-10-1.md)
- [Memory page round 2 (Release-verified 2026-10-15)](reliability/memory-page-round-2-release-verified-2026-10-15.md)
- [Memory whole-passage writing (Release-verified 2026-10-15; Pencil and calibration manual)](reliability/memory-whole-passage-writing-release-verified-2026-10-15-pen.md)
- [Every work and At a glance beside the text, 0.74.0 (82)](reliability/every-work-and-at-a-glance-beside-the-text-0-74-0-82.md)
- [The condensed layout, 0.76.0 (85)](reliability/the-condensed-layout-0-76-0-85.md)
- [The word card, decision 94 (2026-10-16)](reliability/the-word-card-decision-94-2026-10-16.md)
- [Tabs beside the text (lane beside-tabs, 2026-10-16; not released)](reliability/tabs-beside-the-text-lane-beside-tabs-2026-10-16-not-release.md)
- [Written on the Page, 0.77.0 (86): two crashes found and fixed in the lanes, and open checks](reliability/written-on-the-page-0-77-0-86-two-crashes-found-and-fixed-in.md)
- [PencilKit on macOS 27: a moved stroke's ranges (found 2026-10-16, fixed in 0.78.0)](reliability/pencilkit-on-macos-27-a-moved-stroke-s-ranges-found-2026-10.md)
- [The Pencil on the Bible and Make room, 0.79.0 (88)](reliability/the-pencil-on-the-bible-and-make-room-0-79-0-88.md)
- [Verse blocks and one canvas, lane N1 (2026-10-17): a hit test can't tell the Pencil from a finger](reliability/verse-blocks-and-one-canvas-lane-n1-2026-10-17.md)
- [A lasso move lost its strokes to a mid-drag save, and an Undo mid-drag crashed (lane S2, 2026-10-24)](reliability/a-lasso-move-lost-its-strokes-to-a-mid-drag-save-lane-s2-2026-10-24.md)
- [A selection set inside the text view's update hung the iPad beside the drawing box (lane S1, 2026-10-24)](reliability/a-selection-set-inside-the-text-views-update-lane-s1-2026-10-24.md)
- [The iPad stayed black at launch and was killed: every leaf fetched every writing change (0.125.0, 2026-11-01)](reliability/leaf-elements-replay-at-launch-2026-11-01.md)
- [The iPad crawled: whole reads of the handwriting piled up, and each save rebuilt the writing index (0.132.0, 2026-11-02)](reliability/ipad-handwriting-reads-piled-up-2026-11-02.md)
- [Every stroke on the iPad froze the app for 1.7 s (0.133.0, 2026-11-03)](reliability/ipad-every-stroke-froze-2026-11-03.md)
- [The app took over 5 seconds to open, on a black screen (0.133.0, 2026-11-03)](reliability/slow-launch-on-black-2026-11-03.md)
- [Why sermon tools were removed, and why slowness reached him unmeasured, 2026-11-04](reliability/why-tools-went-and-slowness-shipped-2026-11-04.md)
- [Turning the iPad upright and back rebuilt his landscape tiles (lane turn-keeps-tiles, 2026-11-16)](reliability/turn-back-rebuilt-the-tiles-2026-11-16.md)
- [A lasso round verses and writing froze the page: the page read once per chosen stroke, and the stroke-body cache emptied mid put-down (2026-11-21)](reliability/a-lasso-round-verses-and-writing-froze-the-page-2026-11-21.md)
- [Moved ink stayed where it had been for 2 seconds (PencilKit given the page as it was, then as moved), and saves froze past 4,000 strokes (2026-11-21)](reliability/moved-ink-stayed-where-it-was-and-big-pages-2026-11-21.md)
- [A rebuilt reference file left a book blank until the app was reopened (2026-11-21)](reliability/a-rebuilt-reference-file-left-a-book-blank-2026-11-21.md)
- [Every save of a page with a question or action mark read the whole study: 1.6 s on the iPad at each autosave (2026-11-22)](reliability/every-save-of-a-page-with-a-mark-read-the-whole-study-2026-11-22.md)
- [A page four times as long: what 6,000 was holding up, PencilKit's abort past the largest texture, and what a long page costs (lane tall-pages, 2026-11-22)](reliability/a-page-four-times-as-long-2026-11-22.md)
- [A launch read the study's writing before its first frame for a chapter that didn't need it; a failed missing-file scan was kept as "none missing" (lane launch-speed, 2026-11-23)](reliability/a-launch-read-the-studys-writing-before-its-first-frame-2026-11-23.md)
- [Ink at a tenth of a second: each stroke worked out the whole drawing box, and the timing log couldn't say what work ran (lane w1-ink, 2026-11-27)](reliability/ink-at-a-tenth-of-a-second-2026-11-27.md)
- [The iPad's 3 s and 8 s stalls while he wrote: every note's handwriting read again inside the chapter's layout, one fetch of every writing piece per handwritten note (lane ipad-freezes, 2026-12-05)](reliability/the-ipads-3-s-and-8-s-stalls-2026-12-05.md)
- [The page froze for half a second before it would move: a sermon's first save built the writing index three times, to be told yes (lane page-move-freeze, 2026-12-05)](reliability/a-sermons-first-save-built-the-writing-index-three-times-2026-12-05.md)
- [The "fixed" 6-second freeze was the menu on selected words, and 0.180.0 made each Pencil pause slower (lane ipad-2x, 2026-12-12)](reliability/the-six-second-freeze-was-the-selection-menu-2026-12-12.md)
- [A change on the Mac waited 50 minutes to go to iCloud: macOS counted a cancelled send job as running, and refused every one after it (lane sync-now, 2026-12-13)](reliability/a-change-waited-behind-a-send-job-that-never-ended-2026-12-13.md)
- The box at launch held the first frame (0.160.0–0.161.0, box 1.0–5.5 s; one launch ended at 13.9 s with no frame): no drawing box before the first frame (lane w1-launch-sermon, `M/LaunchBox.swift`; decision 221)

## Diagnose what actually happened

- A watchdog termination looks like a crash. `0x8BADF00D` with a scene-update
  limit means the main thread did not finish a window update; scene-create means
  launch/window creation; failure to terminate gracefully means it could not quit.
  A stack-guard `EXC_BAD_ACCESS` in Swift generic metadata is a different failure.
- `wol timing --device ipad` shows the iPad's stalls and launches from real use (decision 197).
  Fetch system crash reports with `devicectl` and MetricKit reports from the app's
  `Documents/Diagnostics`. MetricKit arrives later, so use the system report when
  available. Record version, build, trigger, exception, termination and main stack.
- "Timed out while evaluating UI query" after XCUITest waited long for the app to go idle can be
  the main thread blocked writing stderr: an AttributeGraph cycle reported over and over until the
  pipe filled. Read the spindump XCUITest attaches (`xcrun xcresulttool export attachments`): a
  main thread in `__write_nocancel` under a model setter called from `updateUIView` is that
  (lane S1, docs/reliability/a-selection-set-inside-the-text-views-update-lane-s1-2026-10-24.md).
- A running process is not evidence of responsiveness. XCUITest must query a real
  control after each risky action. A stuck simulator process can be sampled with
  `sample <pid> 3 -file <private-output>`. Do not stop it before capturing evidence.
- Match the user's preferences, populated library, study size, recovery state,
  orientation, split width and Release configuration. Debug-only/empty-store
  checks can miss real failures. Keep reports, studies and screenshots in ignored
  `.local/`, outside Git, and copy device files one at a time.
- `Task {}` and `async` do not by themselves move work off the main actor. Profile
  synchronous work and inherited actor context before calling it background work.
  [Apple's responsiveness guidance](https://developer.apple.com/documentation/xcode/improving-app-responsiveness)
  explains the main-thread requirement.

## Release and test requirements

1. Reproduce the old failure and capture its stack before fixing it. Add a test
   that fails with the old code and passes with the fix. Keep distinct causes and
   their evidence separate; do not claim every freeze is solved by one fix.
2. Test iPad Release with the 1 MB simulator stack, a populated reference library,
   commentary on/off, portrait/landscape, real window resizing, saved drawing
   recovery and the Sermon button's tools (`DrawingLaunchUITests`,
   `TodayNavigationUITests`, `SermonToolsLaunchUITests`, `IPadReliabilityUITests`).
   Query controls after each action. Test the installed Mac too.
   `bash native/tools/release-gate.sh` runs all of these, the pending-runtime
   classes and the launch/chapter-open baselines (verification.md › "The release
   gate"). Under its `TEST_RUNNER_WOL_RELEASE_GATE=1` every reliability switch counts
   as set, a skip is a failure that names what's missing, and each class checks the
   installed app really has the 1 MB stack: a forgotten switch or a Debug build can
   no longer pass silently. A new reliability class takes its switch through
   `ReleaseGate.isOn`, throws `ReleaseGate.skip(…)` instead of `XCTSkip`, calls
   `ReleaseGate.requireIPadStack()`, and joins the gate's queue.
3. Restore portrait and full-screen multitasking in test teardown. Avoid drawing
   across a split divider, which saves a new split. Use launch-argument preferences
   for each test. Do not use a normal production launch to run a scratch experiment.
4. Scratch studies need `Study.store` and its WAL/SHM when copying a live store,
   `Library.sqlite`, `Study.schema` and hidden `.Study_SUPPORT/_EXTERNAL_DATA`.
   Use SQLite backups for consistent snapshots. Do not copy all data-home databases
   indiscriminately. Disable sync in test copies. Device/simulator containers move
   on installation, so resolve their paths again after each install.
5. Back up the complete study and preferences before release. Compare SQLite
   integrity and note/revision/drawing counts. Replace the app while retaining
   its data container; do not uninstall the real iPad app to clear a symptom.
6. Use the shared `wol-xcodebuild.lock`. When the checkout contains another
   session's edits, install from a clean worktree of the tested commit. Unregister
   test Mac apps from LaunchServices, register the installed app and delete only
   simulators/worktrees this investigation created.
7. Probe `devicectl device info details`: paired + connected tunnel is the install
   requirement. Do not wait for a particular wording in the device-list display.
8. Commit and push the fix, regression, verification and these lessons. Record the
   repair in the task tracker. State any remaining physical-device, Pencil, sync or
   performance checks explicitly; never turn an untested inference into a fact.

### Backup and export pauses, repaired in 0.66.5 (71)

Automatic launch backups and the Mac's automatic archive mirror decoded and
validated every referenced drawing, then serialized the complete study on the
main actor. A delayed Task in AppModel.changed inherited that same actor;
waiting before an export did not move the export off the thread handling taps.
An explicit Export study used the same synchronous work.

On a private copy of the author's study (57 notes, 114 revisions, 46 drawings),
complete exports occupied the main actor for 535–755 ms in the original
measurement. The new implementation captures immutable metadata and drawing
bytes on the model's actor, then decodes, validates and serializes on a detached
worker. The final capture measurement was 32.16–32.49 ms on this Mac. These are
copied-study XCTest timings, not physical iPad latency or a guarantee for every
study size. Complete processing still takes time; taps can be handled while it
runs. A local date formatter avoids hundreds of redundant formatter creations.

Keep SwiftData models and contexts on their actor. Only the Sendable snapshot
crosses to the worker. Keep automatic archive commits ordered on the main actor:
a generation check prevents an old worker from replacing a newer synchronous
Claude ops result. Ops retain their synchronous archive path because their
report and subsequent reads require the completed result. Backups suppress
duplicate workers for the same day. Missing or corrupt drawings stop the export
and preserve prior good copies. Manual exports suppress duplicate preparation.
Do not weaken these safeguards to improve a timing number.

ResponsivenessAuditTests covers off-main processing with a blocked worker
while the main actor answers, immutable snapshots after edits, late-worker
ordering, and preservation of prior backups/archives after corrupt drawing data.
Its optional private-study timing probe requires WOL_RESPONSIVENESS_AUDIT=1
and a WOL_STORE_DIR under .local/.
