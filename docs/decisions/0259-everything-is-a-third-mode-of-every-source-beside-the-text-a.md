# 259. Everything is a third mode of Every Source beside the text, and both names stay with a line under the verse (2026-12-06)

Status: In force. Area: Look, layout and first use.

Trial: review by 2027-01-05 (and a row in docs/trials.md)

The author asked how, from the commentary tab, he could see every book and library resource that
cites the verse he is on (2026-12-05). Lane Everything beside (docs/lanes/everything-beside.md),
shipped in 0.174.0.

- **Everything is a mode, not a band.** Beside the text, Every Source on This Verse has three modes:
  At a glance, Every source and Everything. Everything is Notes › Context's Everything list (the
  same `EverythingTab`, with Verses · Chapter · Book) in the tab's place, following the reading. A
  commentary tab's head has an Everything chip that turns the tab into it; Verse by verse's opens it
  alongside. Chosen over a band above the commentary (like Cross refs), which would give a
  page-sized list half a tile. The author, after the mock-ups: "lets do your picks for both".
- **Both names stay.** "Every source" is commentaries only; "Everything" is every kind of work. The
  line under the verse tells the modes apart: "the first of each kind", "N commentaries · M read",
  "the whole library · N works". Not renamed to "Every commentary".
- **All N** at the foot of an At a glance card with more than its lines opens that kind whole in
  Everything (in the study column, Notes › Context's Everything, opened). The study column has no
  Everything mode: Context's is one tab over.
- **Narrow heads** keep each choice one tap wherever it fits: the modes' short names
  (Glance · Every · Everything · One), then one menu; on a commentary tab, the name cut shorter,
  then Everything alone in Show, then all three in Show (the screen walk, 2026-12-06).

What would change it: if the counter `everywork.everything` shows he rarely turns Everything on by
the review date, or he asks for the commentary to stay in view while it shows.

Tests: EveryWorkTests (the modes, count lines, All N, short names); EveryWorkUITests
(`testEverythingFromACommentaryTab`, `testTheStudyColumnsAllNOpensContextsEverything`, the narrow
head beside the pad); TilesSlimUITests.
