# 131. The Pen writes on every book page the reader opens, as on the Bible (2026-10-22)

Status: In force. Area: Notes, ink and writing. Lane: docs/lanes/pen-on-books.md (steps 1 and 2).
Shipped in 0.102.0. Amends 59 (ink on Scripture), 95 (the margin and room), 105 (the Bible's Pen)
and 114 (the eraser's Undo). Amended by 241 (lane side-margins): a book's page has the same two 300-point margins at every width, moving sideways, not a margin "where the page has room".

The author, 2026-10-22: "So for ALL texts, not just the bible I should have the exact same ability to
write notes on it like I do in the bible right now, directly with pen on page."

- **One Pen for every page.** The Bible's Pen button (now one shared view, `PenButton`) is in a
  book page's head too, just left of its text-size menu; on the iPhone, Pen is first in the book's
  ⋯. It is the window's one Pen: on in a book is on for the Bible and the other way round. Pressed
  from a book it never turns the Bible's tile to NASB95.
- **What it writes on:** every page the book reader opens, which is a classic book, his books and
  sermon collections in the vault, a commentary read through, or Spurgeon's sermons, in a tile.
  The ink on the words is kept as written on the word nearest its middle (a `ScriptureInk` whose
  `resource` names the book). The highlighter's stroke makes a highlight on the book. The eraser
  takes ink and highlights. On the iPad, Apple Pencil writes on a book's words any time.
- **A bar above each page that takes ink.** Its count and Undo are that page's. A book's Undo never
  takes a Bible stroke, nor the Bible's a book's. Each step names its page, and the highlighter's
  and the eraser's highlight changes are taken back by their own IDs. A book's bar has no Glosses.
  On the iPhone the Bible's bar also serves the book in the column below it.
- **Nothing drawn on a book joins the note being written into.** Nothing on a book's page shows
  that note, and a mark would attach it there (the notes rewrite's foundation 3). Since 0.102.1
  neither does a highlight made from a book's selection bar (the author, 2026-10-22: "highlights made
  from a book's selection bar should stop joining the note being written into, like the Pen's
  marks on books"; BookPenTests `testABooksSelectionBarHighlightsJoinNoNote`).
- **A book's text can change** (a rebuild). Ink keeps the words either side (new
  `contextBefore`/`contextAfter`) and is drawn on a changed page only where they agree exactly
  and only once (`Reading.locateExactly`). Ink made where its words are on the page twice keeps
  none. Ink that can't be placed isn't drawn, and is kept.
- **Kept apart from the Bible's.** The archive carries book ink in `book_study.ink`, so
  `scripture_ink` and `wol ink` stay the Bible's; `wol ink --book` and the MCP `scripture_ink`'s
  `book` read a book's. A source guard holds every query over ink or page writing by place to
  name its `resource`.
- **Margin and room on a book's page** (step 2). Make room under a book's paragraph (its selection
  bar, the words' menu, the menu bar's Make Room Under Selection ⌥⌘R and Make Room of a Size), and
  the writing margin beside its text where the page has room (Reader options › Writing margin, the
  same setting; `PageRoom.plan`), written in with the Pen and the Pencil, typed on the Mac with the
  Pen off; the Bible's menus (fold, headings, more or less room, bring back earlier writing,
  remove). Each record names the book and keeps the page's hash, its paragraph's words and 32
  letters of each neighbour (`WritingAnchor`): on a changed page it stands at the one paragraph
  with its words (neighbours deciding between copies, `Reading.paragraph`); a paragraph that was on
  the page twice keeps no words. Writing whose paragraph is gone stands after the page's last,
  labelled "Its paragraph changed". Rooms under one paragraph stack. A book page measures rooms in
  its body size. A typed margin line keeps the page it was begun on. Book writing is in
  `book_study.writing` and `earlier_writing`; `wol writing --book`, the MCP `page_writing`'s
  `book`.
- **Renamed:** Reader options' "Apple Pencil writes on the Bible" is "Apple Pencil writes on the
  text" (same setting).
- **Not yet:** the commentary's linked tab, Every work, vault documents opened from the vault, dictionary articles, confessions, hymns,
  the Fathers and passage previews (their text isn't in the reader's text view); another Bible's
  page (its ink stays NASB95's, decision 116).

Reviews: integrator go with changes; Codex's plan review went three rounds (fix first, 7 P1 then
3 then 1, each fixed, or disputed as inherited from the Bible's own margin, room and highlight
eraser and logged for N2); the branch review went two for step 1 (four P2s, then land) and two
for step 2 (a P1 and two P2s, then land). Tests: BookPenTests
(19), the ScriptureInkTests highlight-erase change, BookPenUITests (the iPad, Pencil by
finger, the bar, highlighter, eraser, Undo, turned; Make room and the margin on a book), test_native_cli `wol ink --book`,
test_native_source (queries name `resource`); the Mac by `macbookpen` (a mouse stroke kept on
its word, a book highlight, a stroke in the book's margin and in a room under a paragraph).
