# 246. A page's Earlier Versions is one row in the top bar, never a mark that appears by itself under the pen (2026-12-05)

Status: In force. Area: Notes, ink and writing. Lane margin-writing (docs/lanes/margin-writing.md), the second
slice of lane ipad-freezes. Shipped in 0.173.0 (243); what was seen is in its record
(docs/verification/2026-12-05-margin-writing.md). Tests:
`MarginWritingTests`, `BookPenTests.testABookPagesEarlierVersionsAreListedByParagraph`,
`LeafHistoryTests.testALeafsVersionsOpenFromThePagesRow`, `HistoryUITests`' room test, and the source guard
`test_no_history_corner_on_the_page_and_no_history_check_under_the_pen` (tests/test_native_source.py). The number
is 246 because lane leaf-tabs, queued ahead, held 245.

The author, 2026-12-05, after writing on the iPad: "writing on the side margin in the bible is super slow … it auto
puts this circular arrow to allow me to reverse BUT it would be at the top bar for all the chapter and NOT
something just there auto generated. Cause writing on the bible words itself is much faster."

- **Nothing puts a history mark on the page while he writes.** The ↺ at the corner of a margin section, a room and
  a leaf's block is gone, on the Bible's page and on a book's (one layer draws both). It was never an undo: it
  opened Earlier Versions…, and the page showed it by itself once a place had an earlier version, which for a
  margin section is after its second stroke.
- **One row for the whole page.** "Earlier Versions…" sits beside Read Fresh and Show My Bible as in…: Reader
  options (the head's Aa), the View menu (for the page in front, a book's when a book is in front), the iPhone's
  chapter menu, and a book's Book options menu wherever that menu shows. It opens the sheet he knows on a first
  level: the page's margins, rooms and leaves that have an earlier version, in page order, folded and emptied ones
  too, each with how many versions and when it last changed. A row steps into that place's versions (Compare, Bring
  Back, unchanged) with a step back named for the page. The Bible's row is off in Read Fresh and on a past date,
  where no corner showed either; a book's page has no dates, so its row stays live.
- **The list is worked out when it opens, never under the pen.** A stroke kept in a margin or a room used to ask
  which of the page's places have an earlier version (two fetches and the leaves' index) only to decide whether to
  show the arrow. That check is off the stroke's path and off the chapter's opening
  (`ReaderWork` counts `historyPlaceChecks`).
- **A page stroke and Add to note name themselves in the timing log**: the actions `page.stroke` and `note.add`;
  the spans `page ink`, `stroke keep`, `add to note`; and `inputs` and `rooms`, launch phases until now, are counted
  in a stall too.
- **What it costs him:** a place's versions are two taps further than the corner was (Aa, the row, the place). In
  return a leaf on a book's page has a way in, which the corner never gave it.

Kept: the "Edited on an older device" corner button on a leaf's block (a warning with a choice to make, shown only
in that state); a note's ↺ in the note editor; Earlier Versions… in a highlight's and an ink group's menu; This
Verse's History; `StudyActions.bringBackEarlier`, which Claude's `earlier` op uses.

Measured, a copy of his study in an iPad simulator, the Bible alone: a margin stroke stalled 0.073 s before and
0.050 s after; a stroke on the words 0.065 s and 0.067 s. Not decided here: his iPad's 0.37 to 0.71 s stalls with
the drawing box beside the page were several times that and carried no named work, and Add to note's 6.7 s on the
iPad is not reproduced (0.4 s in the simulator). Both have names in the log now. `writingRevision` still wakes
every follower on a margin stroke; splitting it waits for a log that says the followers are the cost.

What would change it: a log from his iPad showing margin strokes still stalling under a named span (then that span
is the next cut), or the author wanting a place's versions closer than two taps (then a menu item on the place, which
he opens, never a mark the page shows by itself).
