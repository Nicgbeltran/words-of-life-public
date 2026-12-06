# 125. The Mac's Pen writes on the whole page; Hide Other Tiles; lines that drag; Glosses from the ink bar (2026-10-20)

Status: In force. Area: Notes, ink and writing. Lane: docs/lanes/write-on-the-bible.md. Shipped in 0.99.1. Amends decisions 114 (the Mac writes on the page) and 118 (the lines between tiles).

The author, 2026-10-19, with a screenshot of the Mac window (an NIV Romans 7 tile beside a word study
and Notes): "now that the app has been revamped with tabs, I ALSO want to implement the revamp of
being able to draw on the bible itself too + the cross commentaries section has to be easily turned
on, off, removed since I need space to write on bible + ability to resize is not that easy, in this
screenshot I could not resize." Pitch and reviews: docs/lanes/write-on-the-bible.md.

**The Mac's Pen writes on the whole page.** With the Pen on, a mouse or trackpad stroke begun in the
writing margin is writing there (the section it's on, or a new section at the verse level with its
top, the iPad's rule), and one begun in a room is writing in the room, through the same StrokeOps the
iPad's pens use; the eraser takes margin and room writing too, Undo bringing it back. The glosses
and the margin's typing step aside while the Pen is on (only a room's handle and ⋯ and the fold
buttons keep their clicks); with the Pen off a click types a margin line as before. A stroke keeps
the page's writing as it was when it began (`Begun.spec`), so a margin gone before the lift still
keeps it; on the Mac a stroke cut short (the Pen off, the window closing, the app quitting) is kept
at once, and the mouse-up after it keeps nothing more. A margin line being typed is kept before the
Pen writes there. Ink stays on NASB95's words: on another Bible's tab the Pen brings NASB95's forward.

**Hide Other Tiles.** The ⤢ at a strip's end (two or more tiles) or View › Hide Other Tiles (⇧⌘↩)
shows that tile alone; its strip ends with a "Show N Tiles" pill that brings the others back as
they were (their tabs and sizes). A tab of a hidden tile brought forward on purpose (Notes, a
cross reference's list, Show in a Tab) brings them back; a word tapped while its tab is hidden shows
the word's card instead. Never saved (`Tiles.alone` isn't encoded): not at relaunch, not in a layout.
Arrange › One Tile stays (it deals every tab into one tile for good).

**Glosses beside the verses** has one switch under one name in three places: Reader options, the
ink bar ("Glosses"; not the iPhone's) and View (⌥⌘X). Turning it off now takes the glosses off the
page at once with the writing margin on (the empty lane had kept the glosses' view until the
chapter changed).

**The lines between tiles drag.** Drawn above the pages with a handle; a drag stops each side at
what that tile needs (the Bible's 440, Notes' 300, a stack's widest: `Tiles.dragged`), so tiles never
fold mid-drag; on the Mac a double-click shares the room evenly (the iPad's double-tap was cut). On the Mac the press on a line is
taken by TileClickWatcher (the window unmovable over a line, the pointer read until the button
lifts), so the strips' band drags the line too; on the iPad a finger drags a 28-point band below
the strips. In 0.97 the front pages covered all but the line's middle point, and a drag past the
Bible's 440 folded the tiles, lost the line and kept the narrow share.

Tests: TilesTests (`testADraggedLineStopsAtEachTilesLeastAndNeverFolds`,
`testHideOtherTilesShowsOneTileAndBringsTheOthersBackAsTheyWere`), ScriptureInkTests
(`testAMarginStrokeIsKeptWhereItBeganWhenTheMarginGoesBeforeTheLift`,
`testThePenTurnedOffMidStrokeKeepsTheStrokeOnce`, `testTheEmptyLaneNeverKeepsTheGlossesView`), each
failing on the old code first; the iPad simulator (finger drags of the line to each least, Hide Other
Tiles and back, the ink bar's Glosses); the Mac's margin by events through the window (`macpen`).
Not yet seen with a real mouse on the Mac (the Mac was locked): the line in the strips' band.
