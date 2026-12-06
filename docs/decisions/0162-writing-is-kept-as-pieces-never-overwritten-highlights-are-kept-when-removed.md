# 162. Writing is kept as pieces, never overwritten; highlights are kept when removed (2026-10-29)

Status: In force. Area: Notes and ink, storage, sync. Lane: docs/lanes/n2-writing-pieces.md (N2 of
docs/notes-rewrite.md; approved in the next-wave DECISIONS entry 8). Amends 111 (nothing deleted for
good: removals are rows now), 102 and 131 (margin, room and ink saves) and the N1 follow-up's
earlier-version-per-eraser-go.

- **Pieces.** What is written at one place in one go (a Pencil lift, a Pen go) is a `WritingPiece`,
  never changed once saved; a removal, or one taken back, is a `WritingChange`. What a margin
  section, room or ink group shows is worked out from its rows by an order-free rule
  (`WritingRule.shown`), so two devices writing to one place both keep their strokes, and every
  order of the same rows shows the same page. A lasso move never brings back a stroke erased
  elsewhere. Rows are never deleted.
- **Saving.** Ink on the words, margin sections and rooms save as pieces and removals; the legacy
  blobs (`ScriptureInk.strokes`, `PageWriting.drawing`) stay as each record was and aren't written
  again; the records stay as the place (anchor, kind, title, fold, height, order, removal). The
  eraser's earlier copy per go is retired, and so is refusing a big erase: each stroke taken off is a
  removal that comes back on its own: Undo, or Bring Back Earlier Writing, which takes back the newest
  erasing (removals each under 3 seconds apart, so a whole eraser go).
- **Moving existing writing.** A record moves into pieces before its first edit on an N2 build and in
  a background pass (launch, each CloudKit import): content-addressed rows (the same state makes the
  same rows on every device), its earlier versions replayed as removals, an older build's changes
  since adopted as rows, a blob that can't be read never read as empty, an empty blob after the move
  never read as erasing everything, and nothing moved twice. Only once a whole copy of the study is
  kept in `Backups/before-n2-pieces-<time>` (marker `Study.n2-backup`, written after the copy is
  checked); without it nothing moves in the background and the sidebar's sync line says so.
- **Unknown pieces and changes.** A piece of a kind, space or later lane's attribute this build doesn't
  know (N3's leaves, N4's scroll, a page id) is kept and exported, and drawn nowhere; a change whose
  action it doesn't know is kept and exported and hides nothing. Besides "remove" and "restore" it
  knows "history-remove": a removal that hides only the elements it names, not what replaces them
  (for lane N7's Bring Back of a place to a moment, so a move made on a device not yet synced stays
  shown), built into N2 so no released build misreads it.
- **Highlights kept when removed.** Removing or erasing a highlight sets `removedAt` and writes a
  `MarkVersion`; Undo takes the same row back. Every change is a version; an older build's change is
  adopted as one after each import, and each row follows its newest version. A removal wins over a
  change of any kind made on another device before it heard of it; only a restore brings the
  highlight back. Every highlight gets a first version, so one an older build deletes outright
  keeps its versions: the archive carries it as removed, and Claude's `restoreHighlight` brings it
  (or any removed one) back. The one reader of shown highlights is `liveMarks`
  (a source guard).
- **The archive.** `scripture_ink` and `page_writing` keep their shape, written as what shows, for
  `wol` and the web restore. New: `writing_pieces`, `writing_changes`, `legacy_writing` (unmoved
  records' real blobs), `mark_versions`, `removed_highlights`, `removed_highlight_items`, and
  book_study's `pieces`, `piece_changes`, `legacy_writing`, `mark_versions`, `removed_highlights`.
  Import brings each record back once: with its legacy blob, or as its place only when its pieces
  came with it, or as before for an older archive.

Older builds keep working on the legacy blobs but don't see what N2 builds write; every device should
run an N2 build. Not built: lane F (Unanchored marks), adopting an older build's delete of a
highlight row from persistent history as a removal in the app (the versions it leaves keep it
recoverable, above), holding a record on its legacy picture, and retiring the occurrence matching (canvases
still hand over whole stroke lists, so `setShownStrokes` matches strokes by occurrence until N3's leaves
carry element ids). The backup's message is a quiet line in the sync details, never the iCloud problem.

Tests: WritingPiecesTests (the rule, a seeded property test over three devices), WritingMigrationTests
(the move, replay, adoption, never twice, unreadable blobs, the archive round trip with a verified
restore, the copy before the move), MarkVersionsTests, ClaudeOpsTests (`restoreHighlight`), and the
earlier classes rewritten from earlier copies to removals (StrokeOpsTests, PageWritingTests,
ChapterSpliceTests, FacingPageTests, InkLaneTests, BookPenTests, ScriptureInkTests).
