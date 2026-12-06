# 120. The column beside the text as tabs, linked to the Bible (2026-10-19)

Status: In force; amended by 201 (the Word tab opens where it shows: a tile of its own only where every tile still shows, else a tab in
the tile beside the Bible, else the card stays). Area: Look, layout and first use. Lane: docs/lanes/every-tab.md (E3a and E3b).
Shipped in 0.93.0. Decision 119 made the pages that were sheets tabs; this is the column's turn.

The author, 2026-10-19: "2 notes is now just a tab that can be opened and moved like ALL of the
features of the app", then "Go: build Every tab E0 → E1 → E2 → E3a → E3b now with your picks for
choices 2–6".

**On the Mac and the iPad the column beside the text is gone**: what it held is a tab of its own in
the tiles (decision 118), moved and kept in layouts like any (`TabPage.column`, by the column's id;
App/ColumnTabs.swift). A commentary's column (a library commentary, Spurgeon's, the vault's) and
Every work on the verse follow the Bible (linked), their tab menu saying Link to the Bible / Unlink
from the Bible and their mark showing the link; his handwriting and a sermon's outline are tabs that
follow nothing (one of each at a time, as the column showed them). ⌥⌘C (View › Commentary Linked to
the Bible) and the head's Commentary open the usual commentary's tab at the Bible's right, or below
it on the iPad held upright (decision 118's 0.91.1 rule), the Bible keeping the keys; off, the
column's tabs close and come back as they were. A commentary tab's head ends with the column's +
(Commentary…, Compare with a Second Commentary…, which opens the second in a tile of its own at
the first's right, Every Work on the Verse); a strip's + menu lists Commentary and Every Work on the
Verse too. The reader follows the verse at the top for a linked column tab in front, as for a book.

**The word beside the text (choice 5)** is the Word tab: the word card's Show in a Tab opens it
where the column's tabs are, and it follows each tap until its × (cards again).

**The iPhone keeps the column below the text** in the Bible's tab (choice 6), as before.

**Layouts (data safety 4).** A layout keeps the column's things in its own fields (beside, tabs,
unlinked), which every version reads and writes, and its tiles a place for each tile that held some
(`linked:1`, `linked:2`); applying it puts them there (the first place takes all but the second
showing). A layout from before tabs shows its columns at the Bible's right and leaves the tabs open
here; one with the column put away opens none. This device's own column (the first window's, never
synced) is brought into the tiles once, under a key, never again from a tab being missing.

**Where it departs from the pitch.** The pitch said a commentary in the column opens as its work tab
(`commentary:…`, the book reader). It opens as a tab showing the column's own view instead: the work
tab lacks the column's quotes into a note with their source, CommentGreek's links, article chips,
the chooser by what each has here, sermon and vault links and the current entry's bar, and
Spurgeon's notes and the vault's have no book form at all. So there are two kinds of commentary tab
until E4 (the linked column view, and a commentary read through as a work, which "Read this
commentary as a book" opens in the linked tab's tile; its tab then reads "… · as a book").
Commentaries keep three homes until E4: the linked commentary tab (the column's view), its work tab
(Read this commentary as a book) and Notes › Commentary. Compare with a Second Commentary… is kept,
opening the second in a tile at the first's right. "Commentary" means the linked tab everywhere: the
head's Commentary, ⌥⌘C, the strip's + menu and the starting points (Bible, Commentary and Notes;
Bible, Commentary over a Book, and Notes); ⌥⌘C counts a commentary's or Every work's tab only, never
his handwriting or an outline. "Linked" looks and works the same on a book's tab and a commentary's:
a link on its mark, Link to the Bible / Unlink from the Bible in its menu. The Word tab opens in a
tile of its own under the commentary's, so a tap never sends the commentary behind it; turned, the
iPad moves the commentary's tiles (a second at the first's right, the Word's under it) with the
Bible. Beside the iPad's pad, where the tiles give way, the column's tabs show in the Bible's pane as
the column did (the integrator's review of E3). Retired with the column on the Mac and the iPad: its strip, its
tilings (⋯), ⌃Tab and its Close Tab, its first-window-only saving, its resize and split handles.

Tests: BesideTabsTests (the column's API as tabs, put away and back, links, handwriting, layouts
with places, the device's column brought once, the Word tab); SermonExtrasTests (an outline's tab);
TilesModelTests (a book from an older column keeps its link); UI: BesideTabsUITests (⌥⌘C, +,
compare, upright below, relaunch), GreekSentenceUITests (Show in a Tab), PassageLinksUITests and
the reliability runs with a commentary and Every work; source guard
`test_the_columns_things_are_tabs_on_the_mac_and_the_ipad`.

What would change it: E4 folding the two commentary tabs into one (the work tab gaining the
column's quoting and links), or the author wanting the column back beside the text on the iPad.
