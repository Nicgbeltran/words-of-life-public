# 240. Timing is measured after the push and guards the release, not the landing (2026-12-02)

Status: In force. Area: Look, layout and first use. Amends 185. Lane gate-repair (docs/lanes/gate-repair.md). Tools only, no app
version. Tests: `tests/test_gate_tools.py` (TimingOutOfTheGateTests, MacSuiteSecondTryTests, FlakyLedgerTests).

The author, 2026-12-02, on the audit of how the app is built: "adopt the whole proposal, go M1". Of 262 landing gates up to that
day, 119 failed, and the gate's median had gone from 37 minutes to 81. Timing classes were the only failure of 22 gates, with
the Mac's load over 20 in 21 of the 22 whose report gave it. The Mac logic suite was the only failure of 26, on one to three
tests of about 3,700, different ones each time. 418 items passed only on their second try, and nothing counted them.

**Decision.**

- **Timing no longer stops a landing.** `PerformanceBaselineUITests`, `SpeedUITests` and the Mac's timing baselines are the
  gate's `timing` step. `land.sh` leaves it running after it has pushed main; `land.sh --timing` measures main's head by hand.
- **It measures on a settled Mac or not at all.** A step that couldn't settle, was swamped by its end, lost its builds to
  another landing, or couldn't run a class, writes NOT MEASURED. Only a measured miss is FAILED.
- **A measured miss stops the next release.** `release.sh` refuses a build on or after it until it is fixed and landed,
  measured again on a quiet Mac, or accepted with its reason (`--timing-accepted "<why>"`, the author's call).
- **The limits don't move.** Decision 185's fixed limits and its private copy of his study stand, and he still owns them.
- **The Mac suite's failed tests get one second try, alone**, as an iPad item does: ten at most, never after a crash.
- **Second-try passes and failures are counted**, and every gate names the items with three or more in fourteen days.

**What this gives up.** A slow build can reach main, and a release made straight after a landing goes out before its own
verdict exists. A day when the Mac is never quiet measures nothing (five in a row are a warning in every release). What he
feels on his devices is still read from `wol timing` at each release.

**Not decided here.** Taking flaky items out of the gate (the worst are the ink and reliability classes, and no nightly run
exists to hold them); the gate in tiers; the nightly tour (decision 200), whose launchd job last ran on 2026-11-09.

See docs/verification.md › "Timing, after the push" and "Flaky items". What would change it: timing misses reaching his
devices that a landing-time check would have caught.
