# 233. Space on the Bible only when he adds it: blank rooms, a margin that never moves the text (lane bible-space) (2026-11-30)

Status: In force. Area: Notes, ink and writing. Shipped in 0.166.0. Amends 102 (a ruled room), 167 (retires S-c, space that followed the
Pencil), 189 (rooms kept their lines) and 198 ("The ruled lines stay").
Lane bible-space (docs/lanes/bible-space.md). Tests: LeafRoutingTests (`testAStrokeUnderAVerseMakesNoRoom`,
`testAMarginStrokePastTheLanesOuterEdgeStaysInTheMargin`, `testAStrokeBesideAPushedDownSectionGoesToTheSectionLevelWithIt`,
`testRoomsAndLeavesDrawNoRuledLines`), LeafMigrationTests (`testARoomIsTheSpaceHeChoseAndWritingNeverGrowsIt`), PageWritingTests
(`testSpacingComesFromRoomsAloneNeverFromTheMargin`), SpeedAuditDTests, MakeRoomUITests, BookPenUITests, `SpeedUITests` (in the gate). Amended by 241 (lane side-margins): the margin's width, left waiting here, is settled: a 300-point margin each side, one drag away.

The author, 2026-11-30: "writing on the bible itself is kinda a nightmare. The self opening slot when I write in the margins does not
work. It is so buggy, slows, covers text … I DO NOT ever want self-opening space on the bible. I choose whenever I add space and I
first add space before anything … No lines when I add space, always just blank space."

- **The Bible's text moves only when he adds space**: Space to write, a room's handle, More room and Less room. Writing never opens,
  grows or previews space. Retired: the room that grew two lines ahead of the Pencil and laid the chapter out again mid-stroke
  (decision 167's S-c; `previewRoom`), the room a stroke opened in the thin gap under a verse (a low underline did it), and margin
  sections pushing the text down by a letter-count guess of their verse's lines (wrong in narrow tiles, and kept as empty gaps when
  the margin was hidden).
- **A room is the space he chose.** The one exception, so ink is never hidden: a stroke made below a room's foot shows the room down
  to that stroke's lowest point, once, on lift, no extra line. Rooms nobody sized (made by writing before this) show as before.
- **The margin is beside the text and never moves it.** A tall section runs beside the next verses; sections still never cover each
  other, and Space to write under a verse gives the margin beside it that height too. A stroke that runs past the lane's outer edge
  stays margin writing (it used to become ink on the nearest word, on the text). One that leaves the lane on the text's side is still
  ink on the words, kept whole (a kept stroke can't hold negative x, and clamping would reshape it).
  Margin writing that runs past the page's end gets exactly that much blank space after the last verse
  (or a book page's last paragraph), measured by the writing layer, so it can always be scrolled to.
- **Space on the Bible is blank paper**: rooms and leaves lose their ruled lines (margins were already plain since 189).
- Writing on the page stays NASB95's (decision 66): other Bibles show highlights and notes by verse, not the handwriting.

What would change it: the author wanting space that follows the Pencil again, or lines back in rooms. The margin's width (it shrinks
with the tile; writing done wide spills or is cut off when it's narrower) is a separate proposal waiting for his pick.
