# 221. No drawing box before the first frame (2026-11-28)

Status: In force; amended by 245 (2026-12-05: a leaf's tab kept at relaunch waits as a sermon's does, and builds no box before the first frame). Area: Foundations: storage, sync and safety. Amends 207 (a launch shows the page before it reads the study's writing): the drawing box waits too.
Lane w1-launch-sermon (docs/lanes/w1-launch-sermon.md). Wave 1 of the newcomer audit (docs/newcomer-audit-2026-11.md), built as eleven lanes at once and merged on branch claude/w1-wave (.local/w1/CROSS-LANE.md settled the overlaps).
Tests: LaunchBoxTests, LaunchHoldTests, LaunchPhasesTests (`testTheAppsOwnWorkAfterTheFrameDoesNotEndTheLaunch`), TimingLogTests (`testAStallInTheAppsOwnWorkNamesIt`); `test_native_source.py` LaunchBoxAndNamedWorkTests.

Answers the newcomer audit's S15–S17 (launch and the iPhone's stalls).

On every device a launch builds no drawing box before its first frame. A sermon's tab restored in front shows its title and a button, "Opening the page…", and opens the box once the first frame and the study's reading are done, or at once when he taps anywhere on that page (a Pencil stroke there opens the page and isn't written: there's no canvas yet). A handwritten page recovered from a crash is read and decided at launch as before ("Reopened a handwritten page you hadn't finished") and shown at the hold's end; until then it is the box, so nothing else opens a box or takes its note. The iPhone shows the Bible at launch; a recovered page comes over it at the hold's end.

Words read from handwriting are kept across builds that don't change how they're read (`MentionWords.readingVersion`, held by a source guard), so a release no longer reads every note's handwriting again on the main thread.

Stalls in the timing log name the reader's scroll, a book's page turn, a selection and the iPhone's tab bar, and the app's own work after a launch and on coming to the front (`app.…`, `TimingLog.ownWork`, which never ends a launch's measure).

Why: on his iPad the box cost 1.0–5.5 s and held the first frame (one first launch of 0.160.0 ended at 13.9 s with no frame), and 519 of the iPhone's felt stalls on the Bible page in a week had no name.
