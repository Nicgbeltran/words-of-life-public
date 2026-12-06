# 195. Every sermon its own item and its own tab, grouped by where it comes from (2026-11-06)

Status: In force. Area: Library and books. Amends 194 (a sermon collection was one work).
Lane sermon-items (docs/lanes/sermon-items.md). Tests: SermonItemsTests, LibraryTabTests, BookLaneTests,
BookPenTests, ReadingFinishedTests; `test_catalog.py`, `test_sermons.py`.

The author, 2026-11-06: "I want each sermon as a separate thing, like how each book is separate. not all the
sermons in one big list like you have done with gospel in life"; then "treat each like a book … I want each
separate and able to be independently open in other tabs". He chose: grouped by where they come from,
Spurgeon's too; the printed sermon books stay books.

- **Each sermon is a work.** Every transcribed sermon in his vault (Gospel in Life, Desiring God, Example Chapel
  Bible Chapel, Nils Glenn) and each of Spurgeon's is its own Library work, with its own title (a feed's
  tail, " – Timothy Keller [Sermon]", left out), its preacher spelled once (`shared/library-kinds.json`
  names; a source whose sermons all have one preacher gives him its unnamed ones), its date, subjects and
  passages. Its id is `preached:<source>#<page>` (`vault:Gospel in Life#<path>`,
  `sermons:spurgeon#<id>`): the source and the page, never a vault row id, which a rebuild changes.
- **Folded beside other kinds.** Sermons are listed one by one under Sermons, from a source, for words or a
  passage, and for Up next, Reading, Finished and With my notes; elsewhere (Everything, sorts, Not started,
  In my vault) each source is one card that opens Sermons from it, and "All works" counts it once. An
  author's or a subject's rows show six sermons and All.
- **Sermons grouped by source.** With nothing narrowing it, Sermons shows each source's heading, six of its
  sermons (the one he's reading, then those he wrote in, then the newest) and All N, then Sermon books (the
  printed collections). A From filter, as Covers and Approach sit under Commentaries; Search › Sermons'
  From says the same names.
- **Each its own tab.** A sermon opens in a reader tab of its own, as many side by side as he likes. Its
  session is pinned to the source's own page, so his notes, highlights, ink and page writing read and save
  under the keys they always had (his strokes on "A World of Idols" show there unchanged); the Pen, margin,
  Make room and Aa are the book reader's. It is that sermon alone: no contents, Search This Book, link to
  the Bible or previous/next sermon. Reopened, it opens where he was. Where he left off in a source (the
  sidebar, Today, the Library's cards, Reading a Book) opens the sermon he was on; the source's menu keeps
  Continue Where You Left Off in the whole collection.
- **Finished and Up next per sermon.** Finished on a sermon is its own `ReadingPlace` row (its id, made the
  first time, never deleted), never its source's; it never counts as a place opened. The archive keeps it,
  and `finishBook` and `upNext` take a sermon's id.
- **Spurgeon's ids kept.** `server/sermons.py` refuses to replace sermons.sqlite3 when a rebuild would give
  an existing sermon id to another sermon: notes, ink, Finished and Up next are kept by those ids.
- Left as before (the task tracker): Search › Sermons and the vault browser open a vault sermon's document
  page, and Spurgeon sermons reached from Everything or a passage open his collection's tab.
