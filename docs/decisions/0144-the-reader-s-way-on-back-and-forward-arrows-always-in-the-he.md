# 144. The reader's way on, back and forward: arrows always in the head, a card at each chapter's end, keys in the scrolling reader (2026-10-29)

Status: In force. Area: Reader and the text. Lane: docs/lanes/reader-nav.md (built 2026-10-29 on Claude,
reviewed before code and on its branch by the ux-integrator and data-safety-reviewer subagents).
Amends 93 (the condensed head) and 118 (no toolbar row: the head holds what it did).

The author, 2026-10-29, marking the remaining next-wave items Build: "I want this done asap". His
picks that apply: 3a (arrows that are always there and a Next card at each chapter's end, no
horizontal swipe) and 4a (← → turn chapters and Space pages down in the scrolling reader whenever no
text field has focus, iPad and Mac); the synthesis picks D3 (the picker reads from the current place)
and D9 (⌘[ ⌘] stay the chapters'; Forward in Go with no key) taken as written.

- **‹ › never leave the head (W1-74).** In the condensed head Back's words, then the Bible's chip go
  first and the chapter's name shrinks before anything else; on the Mac and the wide iPad head,
  Button names go, then Back's and Forward's words, then the strip and the tools take a second row,
  so the title never slides off. A psalm is "Psalm 23" on the head, Back's face and the card; the
  book stays Psalms elsewhere, accessibility labels included. A source guard holds the condensed
  head to it.
- **The card at a chapter's end (W1-75).** When the last line is in view: "Next: Romans 9 ›"; on one
  of today's plan readings Mark Read (it only marks; "Read Today" once read) and "Next in <plan>:
  … ›". The text keeps room under its last line (a bottom content inset, never the text container's,
  which places the ink and writing; none in the paged reader). Hidden while the Pen is out or words
  are selected.
- **Keys (4a).** In the scrolling reader ← → turn chapters and Space / ⇧Space page down and up while
  the chapter (or, on the Mac, nothing) has the keyboard, never with a text field focused, a word
  card open, the drawing box beside the reader or the word study popup; the paged reader keeps its
  page keys; a book's page is unchanged.
- **Finger targets (W1-79).** On the iPad and iPhone a tap within a 44-point square of a verse
  number, footnote letter or the marks after a number takes it before the word card.
- **The verse read is the chapter's own (W1-09).** Reproduced first: `readingVerse` was carried from
  one chapter into the next and set only while a column followed, so a reading place (synced) could
  name Romans 9:28 from Romans 8's scroll. It is cleared on a chapter change and set from the line
  at the top, clamped to the chapter; a late measure taken across a chapter change is dropped. A
  Recent chip (the sidebar's, the picker's) reopens at the line the chapter was left at
  (`recentVerses`, this device only, written only when view settings are kept).
- **The picker reads a bare verse against the chapter (W1-10, D3).** "28" in Romans 8 is 8:28,
  "9:1-5" Romans 9:1-5; a verse the chapter hasn't is that chapter of the book, else a search; "1",
  "2", "3" still begin a book's name; "Search the Bible for “28”" stays a row at the foot. The field
  takes the keyboard on the Mac, from ⌘K and on an iPad with a keyboard attached, never on an iPhone
  without one.
- **Forward (W1-26, D9).** Back keeps a Forward list (cleared by a new jump, kept by reading on);
  Forward to … shows in the head while there's somewhere; holding or right-clicking either lists the
  places back and forward; Go › Forward has no key.
- **Modes (W1-47).** Reader options is presented from the head, which every layout keeps (Aa opened
  nothing once the head dropped the Bible's chip). Another Bible on the page says, under the head,
  that highlights and notes go on NASB95's verses. (Pen and eraser labels are the Notes/Ink lane's.)
- **Appearance (W1-93).** Reader options' panel takes Light, Dark or Match the Device at once (the
  panel is given the chosen scheme by name; a presentation kept the one it opened with).
- **Text size (W1-62).** The head's title and arrows grow with Dynamic Type (to half as big again),
  ⋯ and Back's pill only to extra large; the iPad's ‹ › are 36 by 44 points.

Parked for the author: whether Scripture itself should follow Dynamic Type (the item makes it his
choice; my pick: yes, as a ratio on his own reader size, so nothing changes at the default size), and
whether the head's own Mark Read button goes now that the card holds it (my pick: yes, it frees head
width with Button names on).
