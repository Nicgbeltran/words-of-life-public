# 189. Book margin: plain paper, and a margin stroke leaves the leaves alone (2026-11-05)

Status: In force. Area: Look, layout and first use. Amends 125 (margin sections) and 131 (the Pen on
books). Lane book-margin (docs/lanes/book-margin.md). Tests: PageWritingTests, BookPenTests,
BookPenUITests, PageWritingUITests, SpeedUITests.testWritingInABooksMargin.
Amended by 233: rooms and leaves are blank too.

The author, 2026-11-05: writing in a book's side margin was "super duper slow … letter shows up like 3
seconds alter", and the margin "automatically adds lines (which I don't need or care about) I just
want space not lines", then "remove the auto made line on the right margins".

- **Margin sections are plain paper.** `RulesView` draws no lines when the block is a margin section
  (`page == true`), on a book's page and on the Bible's alike. Rooms (Make room) and leaves keep
  their lines, set to the text's lines, since writing there sits under the text it answers.
- **A margin stroke no longer rebuilds the leaves.** A stroke in a margin section bumped
  `writingRevision`, so the Bible's reader kept built behind a book's tab redid `leafBlocks` and
  `sermonMarkBlocks` (which read writing across the study) on every stroke: about 0.5 s frozen per
  stroke on his study. `AppModel.pageOnlyWrites` counts strokes that only change a page's own
  writing; `leavesRevision = writingRevision - pageOnlyWrites` keys a cache of the leaf and sermon
  mark blocks (`PageWritingSession.leaves`, `BookSession.leavesCache`). A leaf's op (`leaf-page/…`)
  is never page only; the key also holds the playing sermon recording and its length.
- **Measured** on a private copy of his study (hooks build): book margin freeze median 0.497 s on
  0.133.1 (174), 0.053 s with this; book words 0.069 s. The gate holds both to 0.25 s.

No model, op or schema change. Retires: the ruled lines drawn in margin sections.
