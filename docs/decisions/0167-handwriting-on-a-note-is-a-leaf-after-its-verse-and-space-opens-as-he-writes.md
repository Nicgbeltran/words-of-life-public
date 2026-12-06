# 167. Handwriting on a note is a leaf after its verse, and space opens as he writes (2026-10-30)

Status: In force. Area: Notes and ink, storage, sync, the reader. Lane: docs/lanes/n3-leaves.md (N3 of
docs/notes-rewrite.md; approved with every pick in the next-wave DECISIONS entry 11). Builds on 162
(writing kept as pieces). Retires the facing page (95, 109) and Make Room of a Size (102); amends 105
(one-tap Make room) and 140 (Box per verse).
Amended by 233: S-c is retired at the author's word (2026-11-30); space opens only with Space to write.

- **Leaves.** A note's handwriting is a `WritingLeaf` after its anchor's last verse (or a book's
  paragraph): titled, folded inline, opened full screen in the existing drawing box, and made from a
  verse's menu or the selection's More (New Leaf After 8:28). Its pages are N2 pieces with
  `placeKind` "leaf", space "drawing-1000" and `pageUID` = the page's lineage root, never a number.
  Page order is worked out when drawn and never stored. A leaf shows only while its note is live
  (`note.deletedAt`), so a note restored on an older build brings it back; Remove Leaf only tombstones
  the leaf ("The note's words stay"), and Removed (n) under the chapter brings it back.
- **Width and size.** A page's drawn width is the largest of 1000, its moved drawing's width and its
  writing's rightmost point, scaled to the text width. A page keeps its own size and paper
  (`WritingPiece.pageGeometryJSON`, optional, archived as `page_geometry`; it also records
  `continuationOf`). Writing or typing that runs past a page's limit continues on a new page straight
  after it, at the source page's width, paper and scale; nothing is clipped.
- **The move.** Existing note drawings move into leaves continuously, per note, add-only, after a
  checked backup (`Study.n3-backup`): lineage roots followed back through parent revisions; a revision
  moves only once its parents have arrived; changes per lineage as set differences across all parents;
  replacements paired by place in the text; a re-appended page continues the dropped lineage sharing
  the most elements, and a tie holds the note. Save as a New Note copies a page under the new note's
  ids, keeps source ancestry for real erases, and never carries an older build's page drop. Notes,
  revisions and `Drawing` records stay byte for byte. A note not moved yet, or held, still opens in the
  drawing box as before. Its first move checks complete revision coverage; completion is an
  immutable fact carried by a content-addressed empty piece in sync/archives. Once moved it never
  falls back as a whole note: late foreign erases or incomplete legacy sync cannot hide its N3
  additions. Every later legacy drawing stays readable, openable and writable in the old box
  beside the leaf, with "Edited on an older device" on the leaf and in sync details. Completed
  notes never replay, reconcile aliases, resolve late ties or wait on later legacy graphs.
  MOVE removals remain one deterministic row per dropped element per revision, with per-element
  returns. Migration batching/refinement/regrouping is removed (driver decision after round 16);
  only LIVE edits group removals from one action, retaining local partial Undo. A 0.111 fresh-UUID copy needs stored provenance (a retained foreign work base plus
  a unique canonical page match, retained as source element edges). Without proof, a first page
  matching erased writing is held intact in the old box, never treated as permission to erase an
  independent note. This ambiguity hold applies only before the first completed move.
  Page geometry, first-move coverage (`leafMoveJSON` / archive `leaf_move_raw`) and undrawn copied
  seed ancestry travel with the pieces for cold-cache reads. Coverage needs actual readable page
  elements; proof metadata never suppresses a missing drawing. N3 revisions set `leafVersion = 1`
  (`leaf_version` in archives); old builds leave zero. One invalidated bulk index detects later
  legacy revisions/links without per-note replay in list or search paths.
  Save as a New Note keeps the canvas and defers if frozen links cannot be reconciled with the
  selected leaf page. Archive piece/change dates keep their full sub-millisecond fractions to
  preserve drawing order and exact restored rows. See rule 3 and round 17 in the N3 build report.
- **After the move, the leaf is N3's** (the author, 2026-10-30, DECISIONS entry 13: "y1 chose the best
  one"). Notes not yet moved move on each pass; once a note has moved, an older build's later edit to
  its drawing is never merged into the leaf. The note shows "Edited on an older device", the leaf stays
  as it is, and the old drawing opens beside it in the drawing box, so nothing is lost or guessed.
- **Space as he writes (S-c).** A room's height is the largest of its deliberate height (kept),
  its visible writing plus one line, and the Pencil's point plus two lines, with legacy ink counted;
  only Make room and its handle set the deliberate height, and the handle, menu and VoiceOver step
  from the shown height.
- **Flags.** `QuestionFlag` gains `leafUID`, `pageUID` and `elementIDsJSON`, resolved forward through
  replacements; Undo, Redo, lasso moves, page shifts and handwriting-to-text keep each element's
  identity, so a flag and another device's erase still reach it. Today opens the leaf at the flag.
- **Claude and the archive.** The `leaf` op (add, retitle, move, remove, restore); `showNotePage`
  opens the note's leaf; `flagQuestion` and `exportHandwriting` read live leaf pages. Archive keys
  `writing_leaves` and `book_study.leaves`; `wol leaves` and MCP `leaves` read them. The web restore
  ignores them.

Retired: FacingPage.swift, FacingPageView.swift, ClaudeOps+FacingPage.swift and their callers; Make
Room of a Size, `MakeRoomItems`, `roomAmounts`, `roomStep`, `PageWritings.grown`.

Checked by ten Codex branch-review rounds (findings 7, 4, 5, 8, 5, 3, 3, 3, 1, then land), each fix
with a failing-first test. Tests: LeafMigrationTests, LeafEditingTests, N3ContractTests, the leaf cases
in AutosaveTests, ClaudeOpsTests, QuestionsTests, PageWritingTests, StrokeOpsTests, ScriptureInkTests,
MarkReadingReviewTests and ModelTests; tests/test_leaves.py, test_native_export.py and the fixture;
LeavesUITests (iPad and iPhone 402 pt), with PageWritingUITests, MakeRoomUITests, WritingRoomUITests,
DrawingSavingUITests (adapted: leaf writing saves at the lift), QuestionsUITests and the conversion test.
Not built: timing the move on a study-sized copy; checking by hand with a real Pencil and mouse.


## Competing first moves and late copy proof (round 19, 2026-10-30)

A peer may complete a different first-move prefix before either completion reaches the other.
Resolve solely from immutable snapshot content: fewest covered revisions, then smallest canonical
snapshot content address. Completion IDs hash `['leaf-moved', note, canonical snapshot JSON]`;
storage, export, import and verified restore all keep that same ID. Completion requires full
coverage including first-page identities. Formats from this branch's unlanded intermediate commits
have no compatibility conversion (the author's round-20 decision).
The winner's manifest selects migration additions/geometry, and its covered steps select migration
removals/restores. Losing rows remain stored and archived; their additional legacy revisions belong
to “Edited on an older device”. N3 live actions remain independent of that filtering.

Late source evidence may prove the first-change copy relation after a copy has already moved.
The invalidated bulk index supplies undrawn seeds and actual source-ID edges from frozen first-page
identities and durable migration pieces, without reading legacy Drawing bytes or replaying a graph.
Retained losing snapshots remain ownership proof: changing the elected coverage never forgets a
proved shared Drawing. Matching independent Drawing bodies never establishes this relation. Completed reads must tolerate
missing original Drawings/revisions and use durable pieces/seeds for ancestry.
