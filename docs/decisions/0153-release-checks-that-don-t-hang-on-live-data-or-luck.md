# 153. Release checks that don't hang on live data or luck (2026-10-29)

Status: In force. Area: Foundations: storage, sync and safety. Lane: docs/lanes/gate-evidence.md
(W1-52, built 2026-10-29 on Claude on `claude/gate-evidence`; reviewed before code and on its
branch).

The author, 2026-10-29, marking W1-52 Build. Only tests, guards and test-facing seams changed; the
gate's own logs chose the slice.

- **SermonWayBack** types over its selected Passage field (⌘A) and checks the field before going on:
  its first attempt failed in nearly every landing ("Romans 8:31–3939").
- **The Apple model test** skips, with ⚠️ in the log, only when the system refuses (Foundation
  Models' own error, or generation stopped); the app's reading of an answer (schema, unreadable,
  context, parse) still fails. Page-photos' gate failed on such a refusal on 2026-10-29.
- **The app model's device keys** (`location`, `recent`, `lastChapters`, `recentVerses`) go through
  the defaults it is given: `.standard` in the app (nothing moves for the author), a suite of its own in a
  test, so another test process can't move a test's answer; a source guard holds it.
- Left with their owners in the task tracker: the measured layouts (WordStudyViews, NotesPane), the
  store writes outside StudyActions, N1's stroke and accessibility hitches, the tiles' `readingTabs`
  keys, ThreePane, the resize test's 626-point stop (not reproduced alone). Already done on main:
  Today's second ⇧⌘T, Where they differ by opening not wording, test_geo without Pillow.
