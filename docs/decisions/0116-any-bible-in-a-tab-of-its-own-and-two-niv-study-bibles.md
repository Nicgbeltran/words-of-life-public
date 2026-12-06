# 116. Any Bible in a tab of its own, and two NIV study Bibles (2026-10-18)

Status: In force. Area: Library and reference data. Lane: docs/lanes/niv-study-bibles.md.

The author, 2026-10-18, sending the NIV Life Application Study Bible (Third Edition, the e-book) and
the NIV Quest Study Bible (the print PDF): "Add both of these bibles into the app. The NIV plus the
commentaries for both. Make it easy to read any bible as primary too", then "not just nasb 95 as
primarly only", and "it seems I can't just open a tab with any other bible other than nasb95 and
just have that bible in the tab. The others have to go under nasb95."

**Bible tabs.** Beside the first Bible tab, any Bible can be in a reader tab of its own
(`ReaderTab.bibleTab`, App/LibraryTab.swift): the Bible menu at the page's head and a Bible tab's
right-click have **Open in New Tab ▸** (every Bible), a Bible picked in the Library or with ⌘K opens
in its own tab (the Library tab turning into it, as a book does; this amends decision 115's "Bibles
open in the Bible's tab"), and Claude's `open {bible, tab: true}` does the same. A Bible already in
a tab is chosen, not opened twice. Each tab is named by its Bible ("NIV · John 3"); every Bible tab
but the first closes with ×. All Bible tabs read the same passage, as Logos's linked panels do;
comparing wordings side by side stays the Translations tab's Compare (decision 100).

- The Bible menu's picker, Previous/Next Bible (⌥⌘← ⌥⌘→), a `wordsoflife://…?bible=` link, an
  arrangement's Bible and Claude's `open {bible}` change the Bible of the tab in front; a tab never
  holds the same Bible as another Bible tab after the first.
- The first tab's Bible is the device's reader setting (`readerOptions.bible`, saved as the first
  tab's even while another Bible tab is in front); the other tabs and the one in front are kept per
  window with the books' tabs (`readingTabs….bibles`, `….frontBible`). View settings only: nothing
  enters the study, its sync or its exports.
- Reader options (Aa) no longer has its own copies of "Bible on the page" and "Under each verse":
  the Bible menu is the one place for them (a second way to do one thing, retired).
- **The Pen** from another Bible's page brings NASB95's tab to the front (ink sits on NASB95's words,
  decision 66); with no tab holding NASB95, the first tab turns to NASB95 and the other Bible's tab
  stays open. Marks made reading another Bible still go on NASB95's whole verses (decision 66).

**The NIV and its study Bibles** (reference data in library.sqlite3, never exported):

- **NIV** (2011) as a translation: 31,086 verses with their headings, psalm titles, the Psalter's
  books, Psalm 119's stanzas and 3,361 footnotes, from the Life Application e-book's markup
  (`scripts/lasb_epub.py`, `server/lasb.py`). The 14 verses the NIV leaves out (Matthew 17:21…) have
  no row; their footnote is on the verse before.
- **Life Application notes** (`lasb`, Study notes): 9,413 notes and 391 notes from the book's outline
  and psalms' themes, introductions to all 66 books, 148 profiles, 280 charts and 6 articles in the
  Dictionary tab, 220 maps under Pictures.
- **Quest Study Bible notes** (`quest`, Study notes): its questions with their answers and its Link
  notes, with its book introductions (`scripts/quest_pdf.py`, `server/quest.py`).

Proof: `LibraryTabTests` (Bible tabs open from the Library, are chosen not reopened, change with the
Bible menu, close back to the tab before, the Pen goes to NASB95's tab, they come back after a
relaunch with the setting kept as the first tab's), `BibleSwitcherTests.testClaudeOpensAPassageInABible`,
`tests/test_lasb.py`, `tests/test_quest.py`.

What would change it: a Bible tab with a passage of its own (unlinked), or marks on another Bible's
own words (decision 66's option B).
