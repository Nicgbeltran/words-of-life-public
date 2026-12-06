# 185. The gate times what he feels, on a copy of his study, with fixed limits (2026-11-04)

Status: In force, amended by 240 (2026-12-02): a failed check stops the next release, not the landing. Area: Look, layout and first use.

The author, 2026-11-03: "why you are so terrible at knowing before release how slow the app is". Asked whether to add the checks next, 2026-11-04: "Yes, add them".

**Decision.** The release gate times what he feels, on a private copy of his real study, against fixed limits. A failed check stops the landing. A limit is what he can bear; it never follows the app's own past time, and only he moves it.

- `SpeedUITests`: first frame, the freeze after it, the Sermon tap, the longest freeze across strokes and their save, to the Bible's tab and back. Three cold runs, the median, in landscape with three tiles, alone after the queue on a Mac under load 40 if that comes within 10 minutes.
- `SpeedMeter` (debug builds only) measures a freeze from inside the app.
- His study stays out of the results: copy, recording and log live in `.local/private-study/<pid>/` and go after each attempt with the simulator erased.

**Not decided here.** The real iPad, a plain list of what a lane retires, a guard on tests asserting a tool is gone, a count per tool: the post-mortem's other checks, each logged. `PerformanceBaselineUITests` stays for chapter open on the small study.

See docs/lanes/speed-checks.md and docs/verification.md › Speed limits. What would change it: a real-iPad timing good enough to replace the simulator's.
