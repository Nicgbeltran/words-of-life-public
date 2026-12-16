# 264. A Study Board card keeps its shape under zoom and its corner grip sizes it, text and all (2026-12-08)

Status: In force. Area: Notes, ink and writing. Amends 214 (the Study board's cards).

Trial: review by 2027-01-07

The author, 2026-12-07, on the pinned verses: "Why is it that it resizes as I resize? let me size it and it stays
that way", and his choice that day: a corner grip scales the whole card, text included, like a photo, kept in
the card's existing `width`.

- **Zoom scales a card whole** (lane board-card-shape, 0.175.3): a card is laid out at its own size in board
  units, with one set of fixed type sizes on every device, and scaled with the zoom like his ink and photos; its
  words never re-wrap. Its type no longer follows Dynamic Type. Test: `testACardKeepsItsShapeWhenZoomed`.
- **A corner grip sizes it** (lane board-card-grip): a knob at the card's lower right, on the Mac and iPad, scales
  it about its centre from half to two and a half times the usual (width 120 to 600, 240 usual), so it stays in
  its zone. One version row per size; a tap, a cancelled drag or the same width writes nothing. The grip shows
  with the Pen off (and on open board while a zone is written in), not under Book notes' canvas, in Set Up Zones,
  in Connect or on the iPhone. Claude: `resizeStudyBoardCard`, and `width` on `addStudyBoardCard`. Tests:
  `testACardsSizeIsKeptAndWrittenOnce`, `testACardsDrawnSizeIsHeldInRangeAndTheGripDoublesIt`,
  `testClaudeOpsSizeACard`, `testACardsCornerGripSizesItAndItStaysThatSize`.

Chosen over a stored scale beside the width, or type that follows the width: one key every build already keeps,
and the card looks the same at any size. Left for a later lane with his say: a finger moving and sizing cards
with the Pen on (it means touching the Pencil canvas).

What would change it: if `board.card.sized` shows he never sizes a card by the review, the grip goes and cards
stay at 240.

Amended 2026-12-15 by lane board-text-boxes (docs/lanes/board-text-boxes.md): this is for verse, note and clipping cards. A text
card is sized by its sides and corner instead: its words re-wrap at the same type size, and it always shows every word.
