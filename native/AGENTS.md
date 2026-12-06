# Native app (Mac, iPad, iPhone): working rules

Read with the root AGENTS.md. Claude Code loads this file by itself once it reads a file under
`native/`; Codex loads it when started in `native/` (`codex exec -C native …`), otherwise tell it
to read this file first. The reliability rules at the end are the short form of
`docs/ipad-reliability.md`, whose index lists the evidence, one incident per file in `docs/reliability/`:
read the matching one before changing drawing, startup, storage, sync or iPad layout, and add a file
(and its line in the index) when a repair lands.

## Building and checking

- Run `bash native/tools/fetch-llama.sh` once (llama.cpp's framework for search by meaning on iPhone and iPad, checked by SHA-256, kept out of the repository), then `xcodegen generate` in `native/` before building (the .xcodeproj is not in git), and again after adding a file: the project lists files, so a new UI test class built without it runs "Executed 0 tests" and looks like a pass (lane S1, 2026-10-24). Debug builds take `WOL_STORE_DIR` (a scratch store), `WOL_WEB_ARCHIVE`, `WOL_DEMO` and `WOL_SNAPSHOT` (see `DebugScene.swift`) so they can be checked without the real study. `/wol-sim-scratch` has the steps.
- **A run that executes 0 tests fails.** After any `xcodebuild test` with `-only-testing`, run `bash native/tools/tests-ran.sh <its .log or .xcresult> <Class>`: it exits 1 naming the class and saying to run `xcodegen generate` when nothing ran (SystemExtensionsUITests, 2026-11-01). The release gate runs it on every run and fails such a class without a rerun (tests/test_gate_tools.py).
- **A folder reachable from two targets' sources must sit in one group.** Xcode 27.2 (installed 2026-10-30) refuses a project where one group has two parents ("The reference \"Model\" is a member of more than one group"): the tests target lists `WordsOfLife/Model` on its own while the apps take all of `WordsOfLife`, and without `options.createIntermediateGroups: true` in `project.yml` XcodeGen hung the same Model group from the root and from WordsOfLife. Keep that option on; when adding a source path to a target, check `xcodebuild -list` with the newest Xcode opens the regenerated project. Xcode 27.0 stays at `/Applications/Xcode-27.app` (`DEVELOPER_DIR=…/Xcode-27.app/Contents/Developer`) as the fallback.
- **The tests target lists `App/` and most `Views/` files one by one in `project.yml`** (only `WordsOfLife/Model` comes whole). A new file there builds in the apps and fails the tests with "cannot find … in scope" until it has its own `- path:` line (lane sermon-items, 2026-11-06); run `xcodegen generate` after adding it.
- **His team, bundle ids, containers, groups and devices are written once**, in `native/Identity.xcconfig` (docs/identity.md, lane identity-file). A new target, bundle id or entitlement uses `$(WOL_…)` from it; Swift uses `AppIdentity`; a shell tool sources `native/tools/identity.sh` (bash only, after setting `NATIVE` from its own folder); Python reads `server/identity.py`. `tests/test_identity.py` fails on a literal written anywhere else.
- When several chats or lanes build at once, wrap every compile (`build`, `build-for-testing`, and a Mac `xcodebuild test` that builds) in the shared lock, `/usr/bin/lockf /tmp/wol-xcodebuild.lock xcodebuild …`, with `-derivedDataPath native/build/<lane>` and `COMPILER_INDEX_STORE_ENABLE=NO` (2026-10-07: nine content lanes and four chats took the load average to 160 on 12 cores, the old M3 Pro). Running tests stays outside the lock: iPad UI tests (next point), and the Mac logic suite as `build-for-testing` under the lock, then `test-without-building` outside it with `-test-timeouts-enabled YES -default-test-execution-time-allowance 120` (the whole suite takes about two minutes). On 2026-10-24 a looping test run inside the lock held it 36 minutes with four lanes' builds queued behind it.
- **iPad UI tests as fast as this Mac allows** (the author, 2026-10-12: as many simulators as help, to get results quickly). This Mac (M5 Pro, 64 GB) runs up to 4 iPad simulators at once in the gate, about 5 GB each, as free memory allows (the author, 2026-11-08: eight filled the swap and slowed the Mac for hours; the gate counts them, and caps a number set by hand too; one on an 18 GB Mac). Build once per worktree with `build-for-testing` (locked), then run each class with its own `test-without-building -destination 'platform=iOS Simulator,id=<udid>' -only-testing:WordsOfLifeUITests/<Class>`, its own fresh `TEST_RUNNER_WOL_QA_STORE` copy and its own `-resultBundlePath`, with classes that don't depend on each other on different simulators at the same time. Keep `-parallel-testing-enabled NO`: the classes take their store as a path on the Mac (`WOL_QA_STORE` → `WOL_STORE_DIR`), and Xcode's clones would all write the same one. Boot and prepare the next simulator (reference files where a class needs them, docs/verification.md) while the build runs. Investigating a failing test reruns one guess at a time, so give independent guesses their own simulators at once: on 2026-10-12 lane D's 30 or so runs took 45 minutes back to back while the other lanes' simulators sat idle.
- Run `test-without-building` only when that `build-for-testing` said `** TEST BUILD SUCCEEDED **`
  (`grep -q` its log first): after a failed build it runs the previous bundle and passes on the old
  code. Lane my-words (2026-10-29) saw 117 of 117 pass with a syntax error in the tree.
- To look at the iPad app by hand (AXe, `devicectl device orientation`, the debug dumps, the scratch store), see [docs/ipad-testing.md](../docs/ipad-testing.md). Check results in the app's state or the store, never a tool's "completed successfully". You never need to ask permission for the iPad simulator.
- In the iPad simulator, a `WOL_DEMO=note` or `drawing` run after another one reopens the last run's unsaved note (`recoverUnsavedNote` keeps it in the app's preferences, which a fresh `WOL_STORE_DIR` doesn't reset and `simctl spawn … defaults delete` doesn't reach), and its "Save or discard" alert keeps the drawing box from opening. Uninstall and reinstall the simulator copy before each run, then copy the NASB95 folder into its `Documents/Import` again. `select=N` alone doesn't bring up the selection bar: follow it with `reveal` (2026-10-05).
- To see the Mac window without bringing anything forward (the author in Zoom or typing), a debug run with `WOL_SNAPSHOT=<dir> WOL_MAC_WINDOW=<w>x<h>` draws the whole window off-screen into `window.png` and `window-dark.png`, AppKit's text views included (ImageRenderer leaves them blank). The split columns get their default widths, not his saved ones. With `WOL_MAC_TOOLBAR=1` (the title bar and toolbar, compact as the app has them since decision 115) it draws a pale band over the top 30 points of the content: the toolbar's glass as `cacheDisplay` draws it, not the app. Before calling the top of a column washed out, render once without `WOL_MAC_TOOLBAR` and compare (2026-10-18).
- `tests/fixtures/native-export.json` is written by the native test suite and restored by `tests/test_native_export.py`: change both sides together.

## Landing and releasing

- **Land and release the fast way** (the author, 2026-10-17: "my priority is only speed"; docs/verification.md › "Fast releases"; `/wol-release`). Land work on main only with `bash native/tools/land.sh <branch>`: it merges onto the current origin/main, runs the release gate for a change to the apps, at the tier its size gives it (smoke, area or full, read from the files by `scripts/ask_track.py`; docs/verification.md › "The gate in tiers"; the Python suite for server/scripts/tests, nothing for docs), and pushes main only when that passes, keeping the signed Mac and iPad apps as main's green build. A release is then `bash native/tools/release.sh`, which installs the newest green build on the Mac and the iPad at once (backups first) in about 5 minutes and tags the commit `v<version>-b<build>`; no release branches, no gate at release time. A push to main some other way gets its green build from `bash native/tools/land.sh --main`. Rebuild reference data in the data home before releasing work that needs it. When something on main has to stay out of a release, say so to the author: a green build is all of main. On 2026-10-17 three releases cut from the previous release branch missed four ink-loss fixes already on main; this is why.
- **A landing that fails only on timing under load** (PerformanceBaselineUITests' launch, a UI test
  that can't find a control in time) while other sessions' simulators load the Mac (load average in
  the hundreds): don't change the test. Land again once `sysctl -n vm.loadavg` is under about 40, with
  `WOL_GATE_SIMULATORS=1`; on the same app inputs the gate resumes and reruns only what failed (lane
  Pen on books, 2026-10-22: the launch failed at 6–8 s twice, then passed alone in about 2 minutes).
- **A speed test of writing asks the app nothing while it writes.** XCUITest's accessibility pass reads every stroke on a
  `PKCanvasView` (`-[PKCanvasView drawing]`), seconds on a full page: lane full-page-writing's first test read 3.9 s where the app's
  freeze was 0.67 s. Touch through SpringBoard coordinates, read the numbers from `SpeedMeter`, and write on a page as full as his
  (442 strokes), not an empty one (`SpeedUITests.testWritingOnAFullPage`).
- **A landing started from a chat dies with that chat.** A `land.sh` run with the Bash tool's `run_in_background` is a child of the Claude process: when the chat restarted on 2026-11-27, lane xref-popup's landing, queued an hour and then waiting on the build lock, stopped with no `LANDED` or `NOT LANDED` line (its gate log ends at "waiting for the shared lock"), and it took another 68 minutes from the start. Start a landing that has to wait or run long in a Terminal panel tab (`run_in_terminal`), which outlives the chat, with its output to a log you read. After any restart, check before saying where a landing stands: `pgrep -lf native/tools/land.sh`, the log's last line, and `git log origin/main`; no process and no `LANDED` line means land again.
- **A landing stopped mid-gate leaves its simulators booted.** Closing land.sh's tab (or Ctrl-C) ends the
  gate but not the `WOL gate A/B/C/D <run stamp>` simulators it booted, about 5 GB each. On 2026-11-29 three
  stopped landings left seven, the swap filled (57.6 of 58 GB) and the next gate's build service hung for 50
  minutes with every worker idle. After stopping one, delete that run's simulators
  (`xcrun simctl list devices booted | grep "WOL gate"`, then `xcrun simctl shutdown` and `delete` each one
  whose stamp is the stopped run's), and check `pgrep -lf wol-landing` shows no xcodebuild left.
- One release at a time: when two chats release close together, the second waits for the first install to finish on the Mac and the iPad (2026-10-14: two iPad watchers fired together and installed 0.71.1 then 0.72.0 seconds apart).
- `native/tools/run-mac.sh` builds whatever is in the checkout, other sessions' unfinished edits included (2026-10-06: a release build picked up another session's half-made drawing changes). Use it only for a local check from a clean worktree of a commit (`git worktree add --detach <tmp> <commit>`, copy `native/Packages/Llama/llama.xcframework` in, run it, then remove the worktree); installs for the author go through `release.sh`.
- A lane takes its decision number when it lands, after merging origin/main, not when it starts (five lanes once claimed the same number): `python3 scripts/decisions.py new "<title>"` writes `docs/decisions/NNNN-<slug>.md`.
- Milestones and later goals are in `docs/roadmap.md`; finish one milestone end to end before starting the next.

## Debug copies and the real study

- A debug copy shares the installed app's preferences (one bundle ID), even with a scratch store. Keep anything about a store's contents in the store's folder, never in `UserDefaults` (a shared vault stamp once hid the NASB95 repair from the real store), and don't let `DebugScene` steps save reader options or other settings. Since 0.58.1 a debug copy with `WOL_STORE_DIR` writes no location, recent chapters, tabs or book settings (`AppModel.keepsViewSettings`): a test run's tabs left in them once opened in the author's app and recorded a reading place in a book he never read. Since the fixes-logic lane (2026-10-06) the app model's other view settings (text size, the column beside the text, highlight colour, filing) aren't written either, and its `defaults` and the windows' `@AppStorage` go to a suite of debug copies' own (`AppModel.viewDefaults`, `com.example.WordsOfLife.debug-scratch`). Still, as a precaution before running one on the Mac, `defaults export com.example.WordsOfLife <file>`; afterwards put back the keys it changed and `defaults delete` the keys it added: `defaults import` merges and leaves added keys in place (2026-10-06).
- A copy of the study for checking (a simulator, or `WOL_STORE_DIR`) needs the store's hidden `.Study_SUPPORT` folder beside `Study.store` and `Library.sqlite` (`sqlite3 … ".backup '…'"` for the two files, `cp -R` for the folder): drawings keep their data there (external storage). Without it the app trapped at launch in the backup's export (2026-10-06); since the fixes-logic lane those drawings read as not here, the archive and backup stop, and the app says so at launch (`DrawingFiles.swift`), but the copy is still incomplete.

## Reliability rules (each stopped a real hang, crash or data loss)

**Layout**
- Choose a layout from the space the parent offers, never from a size the view measured of
  itself. Use an outer `GeometryReader`, a `.frame(minWidth: 0, maxWidth: .infinity)` before
  `onGeometryChange`, a `Layout` that decides from the proposal, or `ViewThatFits`. Measured
  state feeding back into layout looped forever (drawing box 0.66.1, Today 0.66.4).
- Join big `ViewBuilder` branches through `AnyView` (tool rows, toolbars, column sections).
  Deep generic view types overflowed the 1 MB main stack in Release (0.66.3 lasso, 0.71.1
  sermon tools).
- A control's `contentShape` is `Rectangle()` or `Capsule()`, never a rounded rectangle:
  taps landed on the wrong control.

**Threads and state**
- A launch's first `.task` or queued main-actor block runs before Core Animation's commit, so heavy work there holds the first
  frame (black for 5 s, 2026-11-03). What the first window doesn't draw waits in `afterLaunchHold` (Model/LaunchHold.swift).
- `Task {}` and `async` don't leave the main actor by themselves. Heavy work runs on a detached
  worker with a `Sendable` snapshot; SwiftData models and contexts stay on their actor.
- A short sleep or `Task.yield()` doesn't give the window a turn: tasks that wake together all run in one drain of the main
  queue, so many small steps become one long freeze (Today's first open, 2.7 s, lane speed-audit-13). Pace main-actor work
  through `MainSteps`. A page's `frontTask`s already go through it.
- Nothing kept for display is read again inside a layout pass when it is dropped: the last value stands in, the read goes
  a step at a time after a pause, and what shows it follows a counter that moves only if the value changed
  (`AppModel.holdDroppedWords`, `settleMentionWords`). And a question asked once per note never fetches the study: the
  note's own rows first, then the kept index, then every piece. Every note's handwriting read again in the chapter's
  layout was the iPad's 3 s and 8 s stalls (2026-12-04, lane ipad-freezes; source guards in `IPadFreezesSourceTests`).
- `ImageRenderer` only runs on the main actor; draw files with Core Graphics.
- After an `await` whose result changes state, check `Task.isCancelled` (or use
  `LatestSearch.run`).
- Never change first-responder state (`isSelectable`, `resignFirstResponder`) or the study
  synchronously inside `updateUIView`; do it on the next main-queue turn.
- SwiftData predicates and sort descriptors go on concrete model types, never `#Predicate<T>`
  or `SortDescriptor(\T.…)` in generic code: it crashed only in Release (0.69.0).
- New models and attributes are CloudKit-safe: optional or defaulted, no `.unique`,
  relationships optional with inverses.
- A Focus filter's defaults must leave the app as usual.

**Ink and PencilKit**
- Never make a `PKCanvasView` its own delegate (stack overflow on the first stroke).
- Give a `PKStroke` its path while its transform is `.identity`, then move it; never trust a
  moved stroke's `maskedPathRanges` (PencilKit 27 keeps them from when the path was set).
- Whatever takes strokes off the canvas for a while (the iPad lasso's lift) leaves the page's reads
  seeing them (`liftedFrom`), and ends any other change to the page before putting them back
  (`cancelDrag`): a mid-drag recovery copy lost the lifted strokes, and an Undo mid-drag crashed.
- PencilKit draws a page given to it whole a while after it is given (about 2 s on his iPad for a
  full page), and what moves at once beside it (verse boxes, which are views) gets ahead of the ink.
  Never give it the page as it was and then the page as moved: it draws the first and leaves the ink
  there. Give the moved page alone, hide the old ink at once (`InkCutOut`, a mask on the canvas's
  layer) and keep a picture of the ink in its place until `canvasViewDidFinishRendering`
  (`CanvasTools.settling`). A layer of your own fades for a quarter of a second when shown, hidden or
  given contents: set those inside a transaction with actions off. Check what the canvas shows, not
  only its data (`inkShownError` in the lasso bench): the data was right all along (2026-11-21).
- No view body in the drawing box reads or compares the page: Done and the save status take
  `DrawingController.inkChecked`; only actions (Done, Save, the autosave, a window closing) compare
  the whole page. Only the stroke watcher, Done and the save status (`BoxStrokeScope`) read
  `controller.changes`; a new reaction to each stroke goes in `strokeHappened`, never the box's head.
  A save waits for the stroke under way (`DrawingSaving.leafSaveWaits`). Match pieces by `BodyKey`,
  never by whole-body strings. The Zoom Window's strip is given the whole page: it writes its whole
  drawing back, so it must never drift (lane w1-ink; source guards in `InkSpeedSourceTests`).
- A canvas inside the chapter's text view takes its frame from the view's bounds and only the
  touches it writes; a canvas on the page takes its tool from the ink bar, never a fixed pen.
- Decide a touch's type in a gesture recognizer (`shouldReceive`, `touchesBegan`), never in
  `hitTest`: a new touch isn't in its event yet, so a hit test by type refused every first touch
  and PencilKit never wrote on the Bible from 0.81 to lane N1. The page's one canvas
  (`PageCanvas`) is never the hit view; its drawing recognizer sits on the text view behind a
  gate, and every gesture inside the text view waits for a stroke the gate took to fail.
- No SwiftUI gesture (not even a `simultaneousGesture` tap) on a view that holds the page's
  UIKit views: over the canvas, the margin's glosses and the text's links it took or delayed
  their touches, and the eraser and a gloss's tap failed (lane Tiles' first gate, 2026-10-19;
  `test_native_source` holds TilesView's pages to it). Watch passively instead, as the Mac's
  `TileClickWatcher` does.
- Two things take the Pencil in the chapter (the page's canvas for PencilKit's pens, the ink
  recognizer for the eraser, highlighter, brush and dashed pens), and the drawing box a third.
  Change one only with the others in mind.
- Writing on the Bible's page is kept as an op the moment the Pencil lifts (`StrokeOps`), carrying
  where it was written; a save never builds the chapter's text again (`ChapterSplice`, the
  reader's counters in `ReaderWork`). The facing page still saves later: it carries where it
  belongs and the copy it was made from, and merges three ways. Whatever removes a view keeps its
  pending work first.

**The Mac window**
- The strips stand in the title bar's height (no title row, decision 118). There the window server
  takes a mouse drag for a move of the window before any view hears of it, whatever
  `mouseDownCanMoveWindow`, a hosting view of its own or a SwiftUI button says; with the window
  unmovable it still keeps the drag's events. A drag there is a system drag session begun on the
  press itself, with the window unmovable while the pointer is over what drags (TilesView's
  `TileClickWatcher`, 0.91.2). Check such drags with real input: `native/tools/mac-drag.swift` on a
  debug copy run with `WOL_DEMO=…,macwait=12` (DebugScene+TabDrag.swift). Events posted inside the
  app never reach SwiftUI in that band, and the copy's window first slides onto Stage Manager's
  stage: bring it forward by its pid and let it settle before dragging.

- **Nothing of the title bar's reaches the strips, and a tile's page stays cut to its frame** (checked
  2026-11-19, after the task tracker's view tabs turned to a blur under its toolbar's scroll pocket). On macOS 26
  and 27 a scroll view under a bar has a pocket (`NSScrollPocket`, with a `PocketBlur` backdrop layer
  that blurs what is under it), and each `NavigationSplitView` column has one for the window's toolbar
  in its `NSTitlebarBackgroundView`. Measured on a debug copy in the background: this window has no
  `NSToolbar` at all (the title bar is 32 points, `contentLayoutRect` starts at 32), both columns'
  backings are hidden and empty, with or without `.toolbarBackgroundVisibility(.hidden)`, and the only
  pocket at rest is the sidebar's own (210 by 42, over its rows). But every page built on a scroll
  view (Today, the Library, Notes, a look-up) has one too: SwiftUI runs the scroll view up into the
  title bar's safe area, so its frame starts at the window's top with a 32-point inset and a 32-point
  pocket lying exactly on the tile's strip, the page in front of the strip (zIndex 1 over 0). The page's
  cut to its frame (`TilePageClip` in TilesView.swift, once a bare `.clipped()`) is all that keeps it
  off the tabs: with the cut the pocket shows 0 points and scrolled content stops at the strip's
  edge; without it the page covers the strip. So keep the cut, never let a page or the columns add a
  toolbar item, and nothing here needs the task tracker's repair (a hidden copy for the place, the control drawn in
  an overlay on the split view). The across-devices banner is inside the tiles' column, not over the
  split view: it moves the strips down 64 points and no pocket follows them. Check with
  `bash native/tools/mac-pocket-probe.sh <Debug Words of Life.app>` (`macpocket` in
  DebugScene+ToolbarPocket.swift; background only, PASS on five stages); `--unclipped` must FAIL. A
  pocket's parts are hidden while the app isn't active, so a background run says where things are and
  what is clipped, not whether a blur is drawn: `--front` opens the copy in front and takes it into
  full screen and back, with a picture of its window (by window number) at each stage. It takes the
  screen, so only with the author's OK and never during a call. Run with his OK on 2026-11-19: active and
  key, windowed with Today scrolled and in full screen with Today and the Library scrolled, the tabs
  were sharp in every capture. In full screen there is no title bar in the window at all
  (`contentLayoutRect` from 0, no backing in the split view, unlike the task tracker's 85 points), the pages'
  scroll views start under their strips and their pockets are 0 by 0. A copy opened with `open -g`
  can't bring itself forward (`NSApp.activate` left it inactive through every stage), so `--front`
  opens it without `-g`.
- **A page pushed in a tab's own stack takes the whole tiles column on the Mac** (found by the same
  probe, 2026-11-19; not repaired). A nested `NavigationStack`'s push (`PageTabStack`, a link in a
  Library page, `pushIntoFrontPage`) replaces everything in the split view's detail: the strips and
  the other tiles go, the window gets a toolbar row (the title bar 52 points) with the system's Back,
  and the page's own Back row (`page.back`) never shows. `mac-pocket-probe.sh --pushed` reads EXPOSED
  on it. The off-screen window picture (`WOL_MAC_WINDOW`) can't show this: it isn't the app's window.

**Tests and releases**
- A regression test fails on the old code first. Tests of writing check where the ink is
  (bounds and width), not just how many strokes were kept.
- In UI tests, query a real control after every risky step; a live process isn't proof the app
  answers. Wait for non-existence to assert a dismissal. Restore portrait and full-screen in
  teardown. Don't pass a setting as a launch argument when the test means to change it. A test
  that changes a kept setting puts it back before it ends (and the app model's device keys,
  `location`, `recent`, `lastChapters`, `recentVerses`, go through the defaults it's given, so a Mac
  logic test passes a suite of its own and never reads `.standard`, which other test processes write;
  a source guard holds it, lane gate-evidence): on 2026-10-24 Page only
  (`writingFocus`), left on by one test, came back after `simctl uninstall` and reinstall on that
  simulator, and seven tests in other classes found no `saveAndClose`. When a control goes, grep
  native/UITests for its identifier and its label first: step 2's Save chip (`saveDrawingNow`) was
  still awaited by five tests in three classes, found only by the release gate (2026-10-24).
- Test the stack in Release with `-stack_size 0x100000` (kept in `native/project.yml`); a Debug
  build with that stack is not a stand-in. Unsigned Release builds need `WOL_LOCAL_ONLY=1`.
- New reliability UI classes use `ReleaseGate.isOn`, `ReleaseGate.skip(…)` and
  `ReleaseGate.requireIPadStack()`, and join `native/tools/release-gate.sh`'s queue.
- Scratch studies copy `Study.store` (with WAL/SHM), `Library.sqlite`, `Study.schema` and the
  hidden `.Study_SUPPORT` folder, with sync off. Never test against the real study.
- A rule here that a source check can enforce belongs in `tests/test_native_source.py` too
  (the Stop hook runs it); prose is a request, a check is a rule.
