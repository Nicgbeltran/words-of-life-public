# 200. A nightly Mac tour compares main with the release before it, only on a settled Mac (2026-11-09)

Status: In force. Area: Look, layout and first use.

The author, 2026-11-09: "Wait for a settled Mac inside `speed-tour-mac.sh`. No more false comparisons after a gate." And:
"A nightly tour of main against the last release. It catches other chats' slowdowns." Lane speed-nightly
(docs/lanes/speed-nightly.md), tools only, no app change; record in docs/verification/speed-nightly.md.

**Decision.** The Mac tour measures only on a settled Mac, and a launchd job the author installs tours main against an
earlier release every night, filing a task for a slowdown he would feel.

- **Settled** is the fifteen-minute load under 15 and no `xcodebuild` (his numbers). `speed-tour-mac.sh` waits up to
  `WOL_TOUR_SETTLE_MINUTES` (60; the nightly 30) and then stops with exit 3, measuring nothing. Never "measure anyway".
- **What's compared:** origin/main's head against the release that was newest at the last finished tour, not the newest
  tag. Every landing is released within minutes, so the newest tag is usually main itself, and four releases in a day
  would hide all but the last. The report and the task say which release and why.
- **Slower** is the median at least 0.1 s and 25% worse (launch, to the Bible's text on screen, 10%), main's median at
  least 0.2 s, and main slower in three of four pairs of runs: Today's freeze is bimodal, so medians alone cried wolf.
  A suspect gets a second round the same night. Seven runs a side, alternating, each build warmed on its own clone.
- **Never his Mac or his study.** 01:00–05:00, no input for 15 minutes (checked again once the Mac settles), no landing
  running; input during the work ends it. Tours run on clones of a read-only copy; his preferences are saved first and
  put back unattended (only logged by hand).
- **Nothing goes quiet.** A real slowdown is a task in the task tracker › Words of Life unless an open one has its title;
  three broken nights are one task, and so is every week of skipped nights in a row (a Mac that never settles at night,
  or asleep at 01:30), because the first hand run waited six hours and the Mac never settled.

Proof: `tests/test_speed_nightly.py` (35 tests: the tour launches nothing on load or on a build and fails on the old
script; the comparison on a bimodal step and a real shift; the baseline's pick; the study copy; preferences; the skip
count; the lock screen).

**Would change it:** a pinned third build to catch creep (the baseline moves up with each finished tour, so 10% a night
is never flagged); the iPad's tour (`SpeedTourUITests`) nightly too; a different settled rule if the Mac is never under
15 at night.
