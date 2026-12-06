# 245. A leaf he writes on is its own tab, as a sermon's page is (2026-12-05)

Status: In force. Area: Look, layout and first use. Shipped in 0.173.0 (243). Lane leaf-tabs (docs/lanes/leaf-tabs.md). Tests:
`LeafTabsTests`, `LeafTabsUITests`, `WholeAppBesideBoxUITests`, the source guard
`test_a_leaf_he_writes_on_is_its_own_tab` (tests/test_native_source.py).
Amends 135 (the pane beside the iPad's app, and "the Mac's box is a sheet", are now for a page that is no leaf),
184 and 186 (what was a sermon's tab alone holds for a leaf's tab too: one live box, Undo doesn't survive
parking, the Notes tab gives its place back), 138 (Page only in a tab folds the head and floats the pens, and
doesn't take the window), 139 (the word study popup lies over a leaf's tile as over a sermon's), 221 (a leaf's
tab kept at relaunch waits as a sermon's does, and builds no box before the first frame), 237 (Write Here
Instead from a board, over a leaf's page, puts that page behind with its tab kept), 119 (a leaf's page is one
more tab) and docs/notes-rewrite.md ("a leaf opens full screen" is the iPhone's alone).

The author, 2026-12-05: "When I take notes by hand, leaves should act like independent tabs, just like sermons do
right now, because there's a huge issue of them having this weird function where they're not independent tabs
but need to be their own standalone thing." He was shown what goes with the old box, eleven changes, and
answered "Yes, all eleven" the same day.

**Decision.** On the Mac and iPad a leaf he opens to write on (a note's page, a leaf on the Bible) is its own
tab, `page:leaf/<uid>` (`TabPage.leaf`, `Views/LeafBoxTab.swift`, `Model/BoxTabs.swift`), placed as a sermon's
tab is: a tile of its own beside the Bible where every tile showing still shows (below it on an iPad held
upright), else a tab in the tile beside the Bible. The iPhone keeps the full-screen box: it has no tiles.

- **One live box in a window, as before.** `AppModel.drawing` is still the one page being written. A tab that
  goes behind **parks**: its page is saved first, and only then does the box go. A park that can't save
  (typed words not yet in the note, a page still opening, a failed save) is refused in the page's own words,
  and the page stays in front.
- **Another page opens over a live one.** A second leaf, Write by hand, the Sermon button and Write Here
  Instead save the open leaf's or sermon's page and put it behind with its tab kept. A board's page closes,
  as it did. A page with no tab to park in (a note with no passage, Memory, prayer) is finished from a
  sermon's tab and refused from a board or a leaf's tab with "Finish the page that's open with Done first".
- **A page's tab stays until Done or ×**, and comes back at relaunch, waiting until its tile is in front. A
  new page not yet written on closes when it goes behind (no empty note), and New Note With No Passage
  finishes the page first. A window that closes with a live page saves it; its tab doesn't reopen by itself
  in another window.
- **The page's keys** (⌘Z, ⇧⌘Z, ⌘V, ⌘C, ⌘X, ⌘D, Delete, ⌘S, zoom) work while its tile is the active one. Esc
  is not Done in a tab. While a page is live beside the Bible on the Mac, the Bible rests as it does on the
  iPad (its own keys, Add note; the Notes tab is one line).
- **A late save lands on the leaf it was taken from**, two tabs never hold a live canvas for one leaf, and
  recovery of unsaved ink finds its leaf by its slot in the study's own folder (`continuity.folder`).

**What went with the old box, as he approved it.** (1) iPad: the page is one tile among the tiles, not a pane
beside all of them. (2) iPad: Show Bible no longer slides the app over the live page; where the page and the
Bible share one strip the Bible's tab saves and parks the page, and held upright with room for both
(700 × 1300) the page is a tile below the Bible at about half the height. (3) iPad: the pane's remembered
width, snap and double-tap go. (4) iPad: the word study popup lies over the page's tile, so he can't write
until it closes. (5) No sheet on the Mac; Esc no longer finishes the page there or on the iPad with a
keyboard. (6) A note with no passage, Memory and prayer pages open the old way, in the sheet and the pane.
(7) iPad: Page only no longer takes the whole window in the same tap; Hide Other Tiles does. (8) The page's
keys need its tile active. (9) Mac: the page is as big as its tile, about 415 points in a 1400-point window,
with the tools past the colours reached by scrolling the toolbar; Hide Other Tiles gives it the window.
(10) Mac: the Bible rests beside a live page. (11) The tab stays until Done or × and returns at relaunch.

**Retired.** The Mac's sheet and the iPad's pane for a leaf's page; "Close the drawing box first (Done)" for a
second leaf; a sermon's opening finishing and closing a leaf's box; the sermon's waiting face "Another page is
open. Finish it with Done, and this sermon opens here." (now "Writing in … · Write Here Instead"). No host is
retired: the sheet and the pane stay for pages that are no leaf.

**What would change it.** The notes rewrite giving every note's page a leaf (docs/notes-rewrite.md): then the
sheet and the pane retire with their last pages, and item 6 goes. Or the author finding half a page too little
to write on with the iPad upright (item 2), or the Mac's tile too narrow for the toolbar (item 9): then the
page's tile takes the window when it opens, or Page only does (item 7, the other way he was offered).

Not seen on a device before it shipped: real Pencil, a real tab drag, a real Mac window closing with a live
page, a narrow Mac window, and the Mac toolbar's sideways scroll in a narrow tile. They are lines in the one
by-hand task. See docs/verification/2026-12-05-leaf-tabs.md.
