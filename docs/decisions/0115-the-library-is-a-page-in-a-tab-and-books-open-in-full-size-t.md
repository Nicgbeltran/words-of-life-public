# 115. The Library is a page in a tab, and books open in full-size tabs (2026-10-18)

Status: In force. Area: Library and reference data. Amended by 134: the iPad's strips have no tab count (a tab's
menu has Show All Tabs).

The author, 2026-10-18: opening every book "in a small tab is not really making it easy to switch
between books", and the sidebar's Open Library categories were confusing. The library had nine
sidebar rows of different sorts, six names for the book shelf, four sheets and four ways of
grouping the same writers. After a design board built from Logos's own Library (read with REA, read
only) he took every pick: "Do all your picks I agree with them and get this all 100% done and
shipped". Then, on the board: "too much room at the top… I really want to maximally use all the
space possible".

**One Library, a page in a tab.** ⇧⌘L, ⌘O, the sidebar's one Library row, the toolbar's Library
button, More › Library and the tab strip's + open it. Picking a work that reads in the reader turns
that tab into the work, as a browser's new tab page does; Open in New Tab keeps it. Bibles open in the
Bible's tab; confessions, dictionaries, devotionals, hymns, maps, the Harmony and the Apocrypha open
their page inside the Library tab, with Back. The look-ups opened from the study column (Context,
At a glance, clippings) keep their sheet.

**One catalog** (`Model/Catalog.swift`): every work in one list, with nine kinds (Bibles, Study
Bibles, Commentaries, Books, Sermon collections, Dictionaries and lexicons, Confessions, Devotionals
and hymns, Pictures and maps), a tradition from `shared/library-traditions.json` (Church fathers,
Reformation, Puritans, 18th–19th century, Brethren and dispensational, 20th century and today), what
it covers, an approach for commentaries and a subject for books. A vault book that is also a classic
book is one row with both names. The page has one search (titles, authors, "Hodge Romans", a
passage), filters with counts in a column (chips when narrow), Covers or List, four sorts, and the
works he's reading on top.

**Books in full-size tabs.** Real tabs of equal width across the reader, the Bible's first, dragged
to reorder, closed with ×; Go › Next/Previous Tab (⌃⌘] ⌃⌘[), and on the iPad a tab count opening a
tab overview. A book's head is one row; its contents open in a drawer. A commentary's name is a menu
of every commentary on the verse it's at (his usual ones first, then by tradition), and Go ›
Previous/Next Commentary steps through them at the same verse: a deliberate second chooser beside
the column's Commentary… (decisions 54, 99), which chooses what goes beside. A commentary opens at
the passage being read.

**Room at the top.** The Mac's toolbar is compact (`.unifiedCompact`, no title) with the tabs under
it; on the iPad the bar is hidden while a book or the Library is in front and the sidebar's button
joins the tabs. ⌘K lists works under the Bible's grid.

**Finished, not removed.** A work comes off Reading with Finished, which keeps its place
(`ReadingPlace.finishedAt` against `reopenedAt`, merged across copies, never deleted; opening it again
reopens it). Remove from Reading is gone.

**Retired:** Books to read (`BookShelfSheet`), the toolbar's and More's Books, the Open library
page (`LibraryBrowsePage`), opening a reader work first in a sheet, `ReadingTabs`' capsules, the
Contents popover in a full tab, eight of the sidebar's nine Library rows (Topic Guide moved beside
Search), and the two groupings for one writer.

Would change it: the author wanting works pinned in the sidebar (they'd be bookmarks on a work), or
the Covers filter wanting Old/New Testament and one book (waiting).

Lane Lib (docs/lanes/library.md), 0.88.0. Tests: LibraryTabTests, ReadingFinishedTests,
LibraryTabUITests (iPad, in the release gate), `test_one_library_and_books_in_tabs` and the
glossary ratchet.

**iPhone (decision 117, 2026-10-19):** on the iPhone the Library is a tab of the app's tab bar, not a reader tab; every way to it (the tabs' +, ⌘O, Claude's open) shows that tab.

Amended 2026-10-19 by decision 118: its room at the top goes further. The Mac window has no title or toolbar row, the tiles' strips are the window's top, and the Library opens as a tab in the active tile (or the tile whose + was used).
