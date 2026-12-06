# 237. Zones on the Study board (lane study-board-zones, slice 1) (2026-12-01)

Status: In force; amended by 245 (2026-12-05: Write Here Instead over a leaf's page puts that page behind with its tab kept). Area: Notes, ink and writing. Shipped in 0.169.0 (235). Amends 214 (the Study Board: a book's
board, zones, Book notes, writing on the board) and 206 (a zone's page never grows by itself). Lane study-board-zones
(docs/lanes/study-board-zones.md, slice 1). Tests: StudyBoardZonesTests, StudyBoardZonesSafetyTests, StudyBoardZoneOpsTests,
BoardInkTests, BoardWritingTests, MassiveBoardTests (`TEST_RUNNER_WOL_MASSIVE=1` for the whole 107,068-stroke board),
StudyExportTests (`testExportIsTheWebArchiveFormat`: board_writing in the fixture), StudyBoardZonesUITests (iPad, Debug and
Release), Python test_study_boards, test_leaves, test_native_export, test_drawings.

The author, 2026-11-30, for reading the New Testament through Advent: one Pencil whiteboard per book, on the existing Study Board,
in zones he makes, names, moves and sizes himself before writing; "I DO NOT ever want self-opening space"; "Keep all tools";
"Resize it bigger"; any chapters he picks; the open area is Book notes.

- **A board for a book.** New Board asks for a book (or None) and a title; Board › Name and Book… changes either (a book once
  given is changed, never emptied). A board of no book has Board notes and no zones.
- **Zones.** Set Up Zones (Done or Esc leaves): a drag on empty board makes a zone, a sheet asks its name and chapters; a zone
  drags to move, its corner handle sizes it, its menu has Name and Chapters… and Remove Zone. Nothing grows or opens by itself.
- **A stroke belongs to the zone where it touched down** (the topmost where zones overlap), or to Book notes outside every zone.
  Ink past a zone's edge stays where it was drawn, never clamped. Each zone is a leaf (kind `zone`, `board:` resource) with its
  own pages (paper `zone`, `zone-lined`, `zone-grid`, `zone-dotted`, so older builds show them read-only); Book notes is the
  board's own leaf (kind `board`) on the 6000 × 24,000 sheet.
- **Writing is the app's one drawing box, hosted by the board**: its head and tools along the board's top, its canvas over the
  zone written in at the board's zoom (iPad: on unless Done or Pen; Mac: the board's Pen). Every tool of the box: Add room on
  every side grows the zone with it (above and on the left by moving its corner, the ink staying put on the board), Zone
  Pages › New Page, Paper, the Zoom Window along the foot of the zone's part in view. Write Here Instead while the box is open
  elsewhere. The first stroke in another zone is kept there (saved before this page's save; on a full zone it goes on that
  zone's canvas as unsaved ink); a tap only moves the writing. A board's page is no note: no typed words, and the Notes column
  is never taken over.
- **Speed on a massive board** (107,068 strokes): only what is near the view is read; the ink is drawn as bitmap tiles off the
  main thread; a save at a lift with only new strokes writes just those. Measured: opening 0.28–0.40 s on the Mac and 0.54 s on
  the iPad simulator; a save in a 9,350-stroke zone 0.014–0.063 s; no pan stall felt and zoom stalls of 0.07 s.
- **The archive** carries the board's writing in `board_writing` and the board's book and zones in `study_boards`; an older
  build's additive import ignores `board_writing` and its verified fresh restore refuses it (so the iPhone is updated before his
  first zone). Claude's ops: `createStudyBoard` with `book`, `renameStudyBoard`, `setStudyBoardBook`, `studyBoardZone`; reads in
  `wol boards` / `study_boards` and `leaves`.

Cut from slice 1, to slice 2: groups (topic studies holding boards, the grouped picker), small passage cards, search by chapter,
book and word, the zone's fold on the Bible, Connect to zones and across boards, export of a zone, the iPhone's read-only board
beyond today's. Known limits: the first stroke kept in another zone isn't in the box's Undo (the eraser takes it); while writing in
Book notes, cards and arrow labels under it can't be touched and a pinch doesn't zoom (the zoom buttons do). What would change it:
The author finding zones slower than one page per book, or writing on the iPhone board.
