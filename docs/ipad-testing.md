# Testing the iPad app: tools and what to adopt next (2026-10-16)

How an agent checks the iPad app by hand from the shell, and what the best teams do that this
project doesn't yet. The machine-wide tool notes (install paths, Xcode 27 traps, the Command Line
Tools problem) are in `~/.claude/shared/agent-common.md` › "Driving the iOS simulator from the
shell". The release gate stays the verdict (`native/tools/release-gate.sh`, docs/verification.md);
this is for looking at one thing quickly, and for finding out why a test failed.

## Driving the app by hand (AXe, devicectl, the debug dump)

Quick start: build the debug-hooks app (step 2), then `native/tools/sim-try.sh up` makes the simulator,
installs, imports NASB95 and launches on a fresh study in landscape, printing `UDID` and `STORE`;
`relaunch` starts again on a fresh study, `down` deletes the simulator. The steps it runs:


1. A simulator like the gate's: `xcrun simctl create … com.apple.CoreSimulator.SimDeviceType.iPad-Air-13-inch-M4
   com.apple.CoreSimulator.SimRuntime.iOS-26-5`, boot, `bootstatus -b`, then
   `xcrun simctl spawn <udid> launchctl setenv WOL_LOCAL_ONLY 1` (a Release build starts CloudKit otherwise).
2. The gate's debug-hooks build (Release, 1 MB stack, DEBUG hooks):
   `xcodebuild -scheme WordsOfLifeUITests -configuration Release -destination 'generic/platform=iOS Simulator'
   -derivedDataPath native/build/gate-hooks ONLY_ACTIVE_ARCH=YES ARCHS=arm64
   'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG CLOUD_SYNC' build-for-testing 2>&1 | xcsift`, under the shared lock.
   Install `…/Release-iphonesimulator/WordsOfLife.app`, and copy the vault's NASB95 folder into the app's
   `Documents/Import` (`xcrun simctl get_app_container <udid> com.example.WordsOfLife data`).
3. Launch as a UI test would, with a scratch store on the Mac: `SIMCTL_CHILD_WOL_STORE_DIR=<dir>
   SIMCTL_CHILD_WOL_DEMO_PLACE="Romans 8" SIMCTL_CHILD_WOL_DEMO="wait,select=2,reveal"
   SIMCTL_CHILD_WOL_PAGE_WRITING_DUMP=<dir>/page-writing.json SIMCTL_CHILD_WOL_WRITING_MARGIN=note …
   xcrun simctl launch <udid> com.example.WordsOfLife -besideOpen NO -fontSize 20`.
   Sermon notes' `WOL_DEMO` steps (lane w1-launch-sermon, `App/DebugSermonExtras.swift`, beside lane H's `h-…`
   steps listed there): `h-w1-speaker=NAME` (a sermon last week by NAME, so the start line suggests it),
   `h-w1-main=REF` (the start line's passage typed and Return pressed), `h-w1-go=REF` (a passage typed in Go to & cite;
   the passage beside turns to it), `h-w1-skip` (the start line's Skip), `h-w1-end` (the page closed and End sermon:
   the end card), `h-w1-restore` (a sermon's tab in front during the launch's hold, since a debug copy keeps no tabs),
   `h-w1-yesterday` (a sermon held yesterday with a main point: Today offers "After …'s sermon").
4. Turn it: `xcrun devicectl device orientation set --device <udid> landscapeLeft`.
5. Look and act:
   - `axe describe-ui --udid <udid>` lists every control with its id, label, frame and value.
     The chapter's text view is one element, so its parts come from the app's debug dumps:
     the page-writing dump gives the lane, sections, rooms and verse positions in screen points.
   - `axe tap --id inkOnText`, `axe tap --id inkDrawWithFinger` (a finger writes only while the ink bar shows), and `axe swipe --start-x 480
     --start-y 430 --end-x 640 --end-y 440 --duration 0.6` writes in the margin beside Romans 8:4
     (verse 4's y from the dump, plus 12).
   - Read the result three ways: the dump, `xcrun simctl io <udid> screenshot <file>` (cropped with `sips`),
     and the scratch store itself (`sqlite3 "file:<dir>/Study.store?mode=ro" "select … from ZPAGEWRITING"`).
6. Delete the simulator afterwards.

What this found on its first use (0.80.1): margin writing in the lane's empty space was saved with
every point at x 0, a tick at the section's edge, since the lane was built (0.77.0). The UI tests had
only counted strokes. The saved record showed it in one query. It also showed the eraser leaving words
highlighted between a fast stroke's samples.

A simulator can stop taking touches and answering accessibility while other sessions' gates make
and delete simulators (2026-10-17): every AXe tap "completed successfully" and changed nothing, and
`axe describe-ui` gave an Application with a zero frame and no children, while the app's main thread
sat idle (`sample` showed it waiting in `mach_msg`) and screenshots still updated. That's the
simulator, not a hang: `xcrun simctl shutdown`, `boot` and `bootstatus -b`, then relaunch, and taps and
the tree came back. Check `describe-ui` returns a tree before blaming the app.

Limits: no tool injects Apple Pencil touches (pressure, tilt, hover, squeeze) from outside the app;
use the debug finger-is-Pencil switch, built `PKStroke`s and recorded drawings, and the physical iPad.
A switch tapped with AXe should be checked by its `AXValue` ("0"/"1"); one tap on Draw with Finger
(`inkDrawWithFinger`) didn't take. The ink bar's Eraser is a toggle: tapping it twice turns it off.

Two more limits, found 2026-10-27 (lane word-study-popup): XCUITest's Escape (`typeKey(.escape, …)`)
never reached a `UIKeyCommand` on the iOS 26.5 simulator, even one with
`wantsPriorityOverSystemBehavior` on a first-responder view (a trace in `perform` never fired), so an
iPad Escape shortcut can't be proved by a UI test; check it by hand with a keyboard. And
`xcrun simctl io <udid> screenshot` returned the same stale frame across relaunches; read live state
with `axe describe-ui` instead, and trust a screenshot only after it changes when the screen does.

A reused simulator can run an old UI test runner (lane N6, 2026-10-30). `xcodebuild
test-without-building` on an iPad simulator kept running a runner left from an earlier build for
three rounds: its failures named assertions that were no longer in the source (line 92 had become a
closing brace), while an iPhone simulator ran the same build's new tests and passed. Before trusting
a UI run on a simulator you've used before, `xcrun simctl erase <udid>` it and build the UI tests
into a fresh `-derivedDataPath`; when a failure's line doesn't match the source, suspect the runner
first. N6's UI tests write a line into each test's result naming the runner they were built from, so
a stale one shows.

## What the best teams do that this project doesn't yet

From the research of 2026-10-16 (sources in that session's report: Xcode 26/27 release notes, WWDC25
344, WWDC26 222/268, Shopify, Slack, Uber, Spotify engineering posts). Ranked by value here. None of
it is adopted yet; each is a separate piece of work.

1. **Test-plan diagnostics as failures.** Xcode 27 lets a test plan make an app crash during a UI test a
   fatal failure, and Xcode 26 can turn runtime issues (Main Thread Checker, Thread Performance Checker)
   into failures. Config only, in the gate.
2. **iPad split-width snapshot tests** (pointfreeco swift-snapshot-testing 1.19.6:
   `.iPadPro12_9(.landscape(splitView: .oneThird))` and the other widths, both orientations, dark mode,
   large Dynamic Type) of the reader head, selection bar, Every source on this verse and the pad head. Catches clipping
   like the three-pane Bible without booting a UI test. Pin the simulator, OS and Xcode.
3. **`XCTHitchMetric` and `XCTApplicationLaunchMetric(waitUntilResponsive: true)`** in Release around
   opening the pad, turning the iPad and opening a chapter, with baselines.
4. **Real-Pencil fixtures**: `PKDrawing` data recorded on the author's iPad, kept in `.local/`, replayed in
   Mac unit tests and iPad UI tests, plus built strokes that vary force and tilt.
5. ~~**New MetricKit (iOS 27) with StateReporting**: hang and memory reports from the real iPad, tagged by
   reader, pad, Today and Memory.~~ Replaced by the timing log (lane real-use-timing, `wol timing`).
6. **xctrace in fixes**: `--recording-options`, export by time range, Run Comparisons before and after,
   the Swift Executors and SwiftUI layout-cache detail.
7. **Xcode 27's launch-test template** (`runsForEachTargetApplicationUIConfiguration`): a launch in every
   orientation × appearance for free.
8. **`performAccessibilityAudit`** for clipped text and too-small hit regions on populated wide and narrow
   screens (the clipped Bible and the misrouted taps were both these).
9. **Flaky-test discipline**: a new reliability class runs `-test-iterations 20 -run-tests-until-failure`
   before it joins the gate; a quarantine list the gate reports without blocking.
10. **Named test-plan configurations** (`-only-test-configuration`) in place of the `TEST_RUNNER_WOL_*`
    switches, and `xcresulttool get test-results summary` for the gate's counts.

Not worth it here: cloud device farms (re-signing, private library data leaving the Mac, no Pencil),
hosted snapshot services, and private XCTest event injection. Unattended UI tests on the real iPad need
its passcode off ("Enable UI Automation" asks again otherwise), so they'd need a spare iPad.
