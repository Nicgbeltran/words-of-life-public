# 241. A full-size margin on each side, one drag away (lane side-margins) (2026-12-01)

Status: In force. Area: Notes, ink and writing. Shipped in 0.169.0 (238). Amends 95 (4A: the lane 250 pt or half the page),
104 (Study at 0.85; the lane 250 → 170 → off), 131 (the book margin "where the page has room") and 233 (the width
question it left waiting: this is his pick). Lane side-margins (docs/lanes/side-margins.md). Tests: PageMarginsTests
(`testTheMarginsKeepTheirWidthAtEveryTileWidth`, `testAStoredStudyReadsAsTheMarginsOn`), LeafRoutingTests (the left margin:
`testALeftMarginStrokeMakesALeftSectionBesideARightOne`, `testAStrokeGoesIntoItsOwnMarginsSection`,
`testALeftMarginStrokeOntoTheTextIsInkOnTheWords`, `testLeftInkKeepsItsGapToTheTextAtAnySize`), PageWritingTests
(`testALeftSectionKeepsItsSideThroughOpsArchivesAndHistory`), ScriptureInkTests (`testQuickLeftAndRightStrokesAtOneVerseMakeTwoSections`),
ClaudeOpsTests (`testPageWritingAddsASectionInTheLeftMargin`), SideMarginsUITests, PageWritingUITests, `test_page_writing.py`,
`test_the_chapter_keeps_its_sideways_place_when_its_offset_is_set`.

The author, 2026-12-01, after seeing three ways side by side on a canvas: "what if you can always scroll to the side if you have the
bible so that no matter how small, you can scroll left and right and have margin on either side with the writing notes", then
"the behaviour NEEDS to be you always simply move your finger … left and right and it is right there, responsive (with an option
to lock onto bible on the ...) And on mac same thing", then "go with a, build it". He named it "Lock to the Text" and said
"Retire Study".

- **A 300-point margin each side of the text, at every tile width.** Never narrowed or turned off by the room (`PageRoom.marginWidth`,
  `Plan.leftGutter`). The text keeps its line length, never wider than the tile. Where the page is wider than the tile it moves
  sideways: on the iPad under a finger (the text view as wide as the page inside `PageScroller`, which never takes the Pencil; up and
  down stays the text view's own scrolling); on the Mac with two fingers on the trackpad, shift and the wheel, or the scroller (the
  chapter's `NSScrollView`, its document as wide as the page). It opens with the text centred and holds there until moved by hand;
  another chapter, another width or the margins coming on put it back. The iPhone keeps its margin off (its page would always be
  wider than the screen, and the drag would fight the swipe between reading tabs). Readers beside another stay without.
- **A left margin.** Margin sections may sit at the text's left (`PageWriting.side` "left"; "" the right, every older section):
  written the same way, each margin stacking its own, routed by the margin a stroke began in, and kept from the text's edge in the
  text's units (`PageWritings.leftInkReach`, 800 reference units) so left ink keeps its gap to the verses at any type size and its x is
  never below 0. Exported only on left rows; in history; Claude's section op takes `side`. Typed margin lines stay in the right
  margin.
- **Edge bars**: a thin blue bar at the tile's edge beside a verse whose margin writing is out of view, locked or not.
- **Lock to the Text** (kept per device; the reader's ⋯ on the iPad, a book's ⋯, Reader options, View on the Mac): the page goes
  back to the text centred and doesn't move sideways.
- **Retired**: Study (its half-page margin and 0.85 text; a stored "study" reads as On), Note's 250 points, the narrowing to 170
  and off by width. Writing margin is Off / On.

**Amended 2026-12-05, lane scroll-bars: the Mac's scroller is the system's, at the tile's edges.** the author, with a picture of
a bar across the Bible page: "look at this bad glitch of the placement of the scroll bar on macbook fix it". The sideways
scroller's own class (`HandScroller`) hadn't said it could be drawn over the page (`isCompatibleWithOverlayScrollers`), so AppKit
gave the page's whole scroll view the old bars, always drawn, on a Mac set to show them only while scrolling; and the chapter's
end room, a bottom inset, put the sideways one that far up the page. Now the system's rule decides when the bars show (while
scrolling on his Mac; always where that is set), and `ChapterScrollView.setEndRoom` keeps them at the tile's edges: the sideways
bar along the bottom, never across the text. The scroller stays one of the Mac's ways. Tests:
`ReaderNavigationTests.testTheMacChapterKeepsTheSystemsScrollBarsAtTheTilesEdges`,
`test_the_mac_chapter_keeps_the_systems_scroll_bars_at_the_tiles_edges` (every `NSScroller` subclass in the app).

What would change it: the author wanting the margins to fit the tile again (drawn smaller), snapping between the margins, or the
iPhone's margins.
