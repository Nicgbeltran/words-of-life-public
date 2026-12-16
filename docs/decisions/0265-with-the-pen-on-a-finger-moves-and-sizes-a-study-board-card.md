# 265. With the Pen on, a finger moves and sizes a Study Board card; the Pencil never does (2026-12-10)

Status: In force. Area: Notes, ink and writing. Amends 264 (its "later lane": a finger moving and sizing cards with
the Pen on).

Trial: review by 2027-01-09

The author, 2026-12-10 ("y1 yes"): on the Study Board with the Pen on, a finger moves and sizes cards, the corner grip
too, as in the sermon box, where a finger pans while the Pencil writes. His standing rules hold: ink stays exactly
as drawn, no tool is dropped or buried, and the Pencil keeps writing everywhere.

- **Where a finger takes a card** (lane board-finger-cards, iPad): under Book notes' canvas, past 10 pt on a card's
  body or 4 pt on its grip, which now shows there; and on a card inside another zone, in Book notes or while writing
  in a zone. One write at the lift through `moveStudyBoardCard` / `resizeStudyBoardCard`, as with the Pen off. A tap
  keeps its meaning (the landing point under Book notes, the writing moved on another zone). Cards in the zone being
  written in stay under its paper, where a finger pans. Test: `testAFingerMovesACardUnderBookNotes`,
  `testAFingerSizesACardWithThePenOn`, `testAFingerMovesACardInAnotherZone`.
- **Only a lone fingertip, never a hand that writes:** both routes are UIKit recognizers that accept only direct
  touches, deciding in the recognizer, never in a hit test (the N1 rule). A card is refused, or put back unwritten,
  while any Pencil touch is in the event, for one second after a Pencil lifts, for a second finger, for a contact of
  palm size (50 pt, checked on every move; the pitch's 30 refused ordinary fingertips, which iPadOS reports at 31 pt), while the board slides or zooms, while the Pencil hovers anywhere over the board (the canvas or any zone), and where
  the page's own text box, photo, verse card, tape, lasso selection or held loop lies under the touch-down (a card
  dragged across one later keeps going). One rule, `BoardCardTouch.mayTake`, unit-tested.
- **Touches on the zone catchers are routed by touch** (`ZoneTouchRouter`): a finger's points never join a Pencil
  stroke, and a stroke started while a palm rests on another zone, or on the same one, is kept whole. This fixes an ink bug found by
  reading (not seen on a device). With Draw with Finger on, the Pencil takes the ink over from a finger; a real stroke
  the finger drew is kept on its own zone's page once the Pencil lifts, the writing not moved.
- **Left as they are, chosen:** a card's title and × stay out of a finger's reach under the Pen-on canvas; a finger
  held on a card opens no menu (as on a text box); the Pencil or a palm moving a card on open board while a zone is
  written in (SwiftUI's drag, which can't tell the Pencil from a finger) is a finding for its own lane.

Chosen over lifting the cards above the canvas (a SwiftUI drag would let the Pencil move cards and lose ink started
on one), over a hit test by touch type (refuses every first touch, the N1 incident), and over a card mode he would
switch to (one more control, when a finger on the board already means "not writing"). What he gave up: a finger held
on a card under Book notes no longer opens the page's menu, and a one-finger pan can't start on a card.

What would change it: if `board.card.moved.pen` shows he never moves a card by finger with the Pen on by the review,
the finger route goes and cards move with the Pen off only; a card moved by a resting hand on his iPad brings the
palm rule back first; if the by-hand check shows a Pencil hovering in his hand blocks card moves, hover leaves
`mayTake` and the one-second rule stays.

Amended 2026-12-15 by lane board-text-boxes: a finger on a text card's corner re-wraps its words; it no longer scales them.
