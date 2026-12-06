# 143. Books and commentaries open where meant and follow as chosen (2026-10-29)

Status: In force. Area: Library and reference data. Lane: docs/lanes/book.md (built 2026-10-29 on
claude/wave-books-c17368, the books worker of the next-wave build run). Amends 115 (the iPhone's
book Contents; Finished across a book's copies), 117 (the iPhone's book head), 118 (a book tab's
link) and 69 (a scanned book's page).

The author, 2026-10-29, marking all 91 remaining next-wave items Build: "I want this done asap,
organize all parallel needed for it". The run's picks he took (wave-run DECISIONS.md entry 6): D2,
the iPhone opens a book as the whole page with The Bible Below the Book kept as an option; D26, an
explicit Follow the Bible beside two-way Linked. Reviewed before code and on the branch by Claude
(ux-integrator, data-safety-reviewer).

- **The iPhone reads a book as the whole page (W1-06).** The Bible below it only when chosen (a
  kept choice stays). Its Contents is a sheet, half then full height, as a scanned book's at compact
  width, here and wherever the drawer would lie over the text (a tile under 720 points); the drawer
  beside the text stays where there's room for both.
- **A book's link has three settings (W1-72).** Each Follows the Other (as Linked was), Follows the
  Bible (it turns with the Bible; reading, searching or a reference in it never moves the Bible), and
  Unlinked; in the book's link menu, its tab menu, the iPhone's ⋯ (with a mark in the head) and
  Claude's `open` (`link`). Each tab keeps its own; the last one chosen is how that work opens next on
  this device. A commentary opens Follows the Bible (the author, 2026-10-29: "default commentaries to
  Follows the Bible"); a book that follows Scripture page by page opens Each Follows the Other. Column tabs keep their two states (they only ever follow). Names are his
  to change.
- **A search opens where its result is (W1-28).** A book search result opens at the words its
  excerpt shows, and says whether opening it moves the Bible. A work picked in the Library while its
  search is a passage opens at that passage.
- **The Bible tab reads its own Bible (W1-85).** A book holding the selection no longer turns the
  Bible's page back to NASB95; marking still goes on the book's words, or on NASB95's whole verses.
- **The iPhone compares two commentaries one under the other (W1-91)**, in a sheet, at once, from
  either Compare; it never changes the column's tabs, and says nothing of sides.
- **A scanned book opens where it was last read (W1-29)**, on any device: its page is a reading place
  (`facsimile:<id>`, the existing fields), kept two seconds after it settles; a page asked for still
  wins; an archive carries it.
- **One book across its copies (W1-65).** The Library's and his vault's copy of a book are one row on
  the reading lists; Finished and reopening act on every copy; twin tabs are told apart whatever the
  case; a chapter of one of his vault's books opens in that book's tab. No study rows are merged.
- **A commentary says when it has nothing on the book read (W1-61)**, and offers its series' work
  that has (the Expositor's, Cambridge, Ryle and Utley pairs), never swapping the tab's work itself.

Tests: BookLaneTests (six of them failed on main e8332aa first), StudyExportTests (a scanned book's
place through export and restore), tests/test_native_export.py.
