# 220. Ink at a tenth of a second: a stroke runs none of the drawing box, and the log names the work (2026-11-28)

Status: In force. Area: Notes, ink and writing. Amends nothing; builds on 192 (the save encodes only new strokes) and 198 (writing on the page reads less).
Lane w1-ink (docs/lanes/w1-ink.md). Wave 1 of the newcomer audit (docs/newcomer-audit-2026-11.md), built as eleven lanes at once and merged on branch claude/w1-wave (.local/w1/CROSS-LANE.md settled the overlaps).
Tests: InkSpeedTests, InkSpeedSourceTests, TimingLogTests (`testAStallNamesTheWorkThatRanInIt`, `testEveryLaunchSpanIsATimingSpanByTheSameName`), SpeedUITests (`testInkOnAFullPage`, `testChangingToolOnAFullPage`); `test_timing.py`.

Answers the newcomer audit's S14 (the drawing box's stroke and tool stalls).

- A stroke in the drawing box runs only the stroke watcher, Done and the save status (`BoxStrokeScope`), never the box's whole body.
- What's shown takes the last comparison made off the main thread (`DrawingController.inkChecked`). Every action still compares the whole page.
- The room check takes the one stroke just written; anything else takes the whole page. The Zoom Window's strip is still given the whole page (it writes back onto it).
- The leaf's save waits for a stroke under way (Pencil, finger or mouse), at most 10 s.
- A save matches its pieces by `BodyKey` (equal as before, hashed on 96 sampled bytes), not by whole bodies.
- The timing log names the main-thread spans in each stall (`TimingWork`, the `w` field, "By span" in `wol timing`; one list, LaunchPhases' spans mapped onto it), so the next slowdown names itself.
- Measured on the simulator, on a page of 450 strokes: no box body at a stroke (from one each), stroke 95th 0.021–0.025 s, the save about half its time.
- The pause after a save is not yet at the aim of 0.1 s on his iPad: half of what's left is the window behind the box, worked out again because the save assigns `model.drawing` (Parked: `wol-1128-drawing-assign-rerenders-window`).
- Nothing he sees or uses changes, and nothing saved changes.

What would change it: his iPad's timing log after the release showing strokes still over 0.1 s, or a narrow observable for what the window reads making the save's reassignment free.
