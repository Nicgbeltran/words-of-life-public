# 118. Tabs in tiles, moved anywhere, and layouts; no row above the tabs (2026-10-19)

Status: In force. Area: Look, layout and first use. Lane: docs/lanes/tiles.md. Shipped in 0.91.0. Amended by 125: the lines between tiles stop at each tile's least and drag from the strips' band on the Mac; Hide Other Tiles. Amended by 134: tabs keep a readable width and every strip scrolls when they don't fit; Hide Other Tiles on the active strip only. Amended by 177: a held tab rides in its strip, a neighbour gives way after half a tab, and it settles where it's let go.

The author, 2026-10-19, with screenshots of Logos's Layouts menu and three panels: "I don't need the
bible open when reading other books too… see how in logos you can move tabs around SO WELL, and
choose what is in them. Add this mechanism fully… the absolute ease of moving things into different
layouts I 100% need to see and the fact that ALL is modular", "logos does SUCH a good job with
modularity and that is really missing from this app", and "the space on top that is for no purpose
now, above the tabs". He chose Today, Prayer and Memory as tabs, the study column as a tile in this
lane, and one Bible page for now (Compare for two wordings).

**Tiles.** Right of the sidebar the window is one or more tiles, side by side or stacked (at most
six), each a strip of tabs over the page of the one in front (`Model/Tiles.swift`,
`Views/TilesView.swift`). Any tab goes in any tile: the Bible (its Bible tabs together on one page,
decision 116), any work, the Library, Notes (the study column), Today, Prayer and Memory. The Bible
isn't required: a tile of books alone is fine, and the Bible's tab closes (the sidebar's Bible, ⌘K, a
passage or + brings it back).

**Moving.** A tab dragged onto another strip moves there; onto a tile's outer quarter on a side it
makes a new tile there (the zone is drawn); along its strip it reorders; the Bibles move together.
The line between tiles drags to resize (shares of the room offered, decision 99); a tile left empty
closes; tiles without their room fold into a neighbour's strip (a tab clicked there comes forward)
and come back when there's room; a compact window shows the active tile alone. The tab menu: New
Tab, Close Tab (⌃W), Close Other Tabs, Close All Tabs, Undo Close Tab, Move to a New Tile ▸, Move to
Tile ▸, Finished, Show All Tabs. On the iPad tabs drag with the app's own gesture. On the Mac
(amended in 0.91.2) a tab's drag is a system drag session begun on the press, with the window
unmovable while the pointer is on a tab: the strips stand in the title bar's height, where in 0.91.1
the window server took every mouse drag for a move of the window, so no tab ever moved (the author,
2026-10-19: "how do I drag and drop different tabs"). Its pasteboard holds only the app's own type,
so nothing else on screen (a note being typed, the column beside the text and Clippings, which take
strings) can take the drop. A drop on a strip goes between the tabs either side of the pointer,
drawn as a caret; the zones over a page are named ("New tile on the right", "Add to this tile's
tabs"). A one-time tip in the active strip teaches the drag.

*Amended by lane Tab drop zones (docs/lanes/tab-drop-zones.md; the author, 2026-10-19: "I hover over
areas and it is easy to drop down").* Where a tab lands is one pure answer (`Tiles.drop`,
Model/TileDrop.swift): in a corner the nearer side wins; in a compact window the page only adds to
its tabs. The zone shows the result and slides from place to place (70 ms; 150 ms to fade in;
Reduce Motion: none), and the place holds 14 points past its border with a mouse, 40 with a finger,
so it never flickers. A place that can't take the tab is grey and says why before the drop (six
tiles; a tile's only tab at its own edge). The caret is gone: the strip's tabs slide apart to open a
gap. A tick marks each new place (the Mac trackpad's alignment haptic, the iPad's selection
feedback). What reads leaves, what holds writing stays: a work or the Library let go outside every
Words of Life window (the Mac) opens in a window of its own and leaves this one, and the tab menu's
Open in New Window does the same on the Mac and the iPad; over another of its windows nothing
happens. On the iPad a drag that starts downward lifts a tab, and one that starts sideways moves it
along its strip or scrolls a strip whose tabs don't fit. A guide of targets and bands along the
window's edge were weighed and left out (one way to aim at each place).

*Amended by [179](0179-a-held-tab-rides-in-its-strip-and-settles-where-it-is-let-go.md) (lane Tab
drag; the author, 2026-11-01: "I hold the tab and then I can drag it into place").* The tab itself
rides in a strip's row under the pointer, its own place closed up; a drop on a strip goes to the
slot nearest the face's leading edge (half a tab of travel), no longer between the tabs either side
of the pointer. It slides into its slot when let go, and home on a cancel. On the Mac the system
drag image shows only off this window's tiles. On the iPad a quick swipe scrolls a strip whose tabs
don't fit, and a short hold then a move, or a pull down, lifts a tab from it.

**The active tile** is tinted; works and pages open in it (never into Notes' tile while another tile
reads), passages go to the Bible's tab (brought forward, or opened when closed), one tab each for the
Library, Notes, Today, Prayer and Memory, and ⌃W, Next/Previous Tab act on it. Notes follows the
tile read last ("This page" of a book stays when Notes is clicked). While the Bible is behind or
closed, a pill at the active strip's end shows a sermon in progress or Writing into; with no Bible
tab, Sermon.

**Layouts.** View › Arrange deals the open tabs into one to four tiles. The sidebar's Layouts row and
View › Layouts hold the starting points (Bible and Notes; Bible, Commentary and Notes; Reading a
Book; Two Books Side by Side; Bible, Commentary over a Book, and Notes), his layouts (Save Layout…,
on every device: the study arrangements, renamed, their setup carrying the tiles in a new optional
field, its Bible the first Bible tab's) and As It Was Last Closed. Closed layouts compare without
sizes. A starting point opens only the works it shows.

**No row above the tabs.** The Mac window has no title row (`.hiddenTitleBar`) and the iPad's bar
goes: the strips are the window's top; the sidebar's button sits at the first strip's start when the
sidebar is closed. The Bible's toolbar moved into its page's head (its chapter arrows, Library and
Notes buttons retired: the head's ‹ ›, every strip's +, the sidebar's Notes and ⌥⌘N do those).

**Kept built.** Every tab is drawn once, in one layer, at its tile's frame, so a moved tab isn't
built again; pages that hold writing (the Bible, Notes, Today, Prayer, Memory) stay built for the
window's life, so nothing typed in them is lost by a close or a layout; closing a tab never saves
(no revision written, no draft accepted). Since 0.92.0 the pages that were sheets are tabs too
(decision 119); they aren't kept built, and keep what's typed in them as it's typed instead. A page behind another tab doesn't lead linked works or
save a reading place.

**The iPad held upright** puts the column beside the text below the text, as before tiles
(the author, 2026-10-19, in 0.91.1): the Bible's tile is 70% of the window, room for both by width,
but the text beside the column came to about 340 points. Turned, the width rule applies again;
the Mac and the iPhone go by width (`ReaderLayout.below(…, upright:)`, `tilesUpright`).

**The iPhone** keeps decision 117's tab bar: its Bible tab shows one page, the front of the tile read
last, under its row of the Bibles and works; the tiles and Layouts are the iPad's and the Mac's.

**Retired:** ReadingPane on the iPad and the Mac and the Bible forced beside a book (`bibleBeside`,
the iPhone's The Bible Below the Book aside); books in the column beside the text (Open Beside the
Bible, A Book…, ⌥⌘O, Claude's `beside` op with a book, 0.89's saved ones and the book options become
a tile to the Bible's right); the fixed study column and the three columns; the Mac's toolbar row
and the iPad's bar; Today, Prayer and Memory taking over the reading column; Study Arrangements
(Layouts). Amends decisions 93 (the head holds the toolbar's buttons), 99 (⌃W is the active tile's;
the column loses books), 115 (its room at the top) and 56 (layouts carry tiles between devices).

Would change it: a Bible page per tile (the next lane), and the column beside the text folded into
tiles that follow the Bible verse by verse.

**Proof:** `TilesTests` (moves, splits, folding, the most tiles, the signature, decoding), `TilesModelTests` (Today/Prayer/Memory as tabs, Notes revealed, the Bible closed and back, layouts and per-window slots, nothing saved or accepted by closing, the iPhone's tabs), `LibraryTabTests`, `BesideTabsTests`, and `TilesUITests` in the release gate (a tab dragged to an edge and onto a strip, a starting point, turned, relaunched). Codex reviewed the plan twice and the branch three times; the ux-integrator the pitch twice and the branch once (docs/lanes/tiles.md › Review).
