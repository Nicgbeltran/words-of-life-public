# 262. Zones never fail on size, and Pin from the selection bar puts the verses in their chapter's zone (2026-12-06)

Status: In force. Area: Notes, ink and writing. Amends 237 (zones) and 214 (the Study board's Pin).

Trial: review by 2027-01-05 (and a row in docs/trials.md)

Amended 2026-12-06 (the author, "Y2 your pick", picking the auto zone after both were shown): a pin of a chapter with
no zone makes that zone itself, "<Book> <chapter>", the least that holds the card (280 by 150; a 200 by 100 zone
can't hold a card 240 wide), at the first free place in reading order, clear of the zones and cards, the card in it.
Book notes with Make Zone stays only while a zone is still arriving from the other device, or when the board has no
room. Made zones count as `board.zone.add` (docs/lanes/trial-counters.md says so for the 237 review). Test: `testAChapterWithNoZoneGetsTheLeastZoneWithTheCardInIt`.

The author, reading Galatians, wanted a space for every chapter and to add notes and verses to it easily
(2026-12-06): "making a zone is hard since it must be certain size which I want you to default to smallest
possible size and allow me to easily scale instead", and "I don't see from the bar when I highlight a verse an
easy way to add to the study board". Lane board-zones-pin (docs/lanes/board-zones-pin.md).

- **A zone never fails on size.** In Set Up Zones a tap or a small drag makes a zone of the least size (200 by
  100); a drag under it is raised to it, never refused. The zone sheet suggests the first chapter of the book no
  zone has ("Matthew 3", chapters "3"). `checkedFrame` stays strict for ops and imports; only the view raises.
- **Eight handles size it**, drawn as the photo handles are (white corner squares, blue round sides, sides only
  when the zone shows 64 points or more). Each side stops at the least and most size and the sheet's edge. On a
  zone with writing the top and left handles are dimmed, move nothing and say "A zone with writing grows up or
  left from Add room in the box" when taken (they would carry its ink across the board). The right and bottom
  ones never cut off ink the zone covers now; ink that already ran past its edge pushes no drag on. A resize
  never touches the zone's pages.
- **Moving a zone carries the cards lying on it** (the author: yes, 2026-12-06).
- **Pin, from the board or the selection bar, goes into the chapter's zone**, down its right edge clear of its
  ink; past the columns that fit, a pin cascades 40 down rather than covering an earlier card. The bar shows Pin
  while a board of the book is on screen; More has Pin to <board> (several boards of the book) and Pin to a New
  Board for <Book> with none. One path (`pinNow`, `StudyActions.pinPassage`); Claude's `change_study` takes
  `addStudyBoardCard` with `place: "chapter"` for the same, keeping its title and colour.
- **A chapter with no zone: Book notes, then an offer** (as first landed, in 0.175.0; amended above). The card goes in Book notes, and the line it leaves
  offers Make Zone for <Book> <chapter>: the zone at its place under the zones and their Book notes pins, the
  card moved into it, the board opened if it isn't on screen. A zone for the chapter made meanwhile takes the
  card instead, and while a zone is still arriving from the other device Make Zone waits. Chosen over making the
  zone by itself, which the coordinating chat had picked; the author named Book notes + offer here and hasn't
  changed it (2026-12-06). Switching is small: `pinPassage` would call `makeZoneForPin` itself.

What would change it: if the counters `board.pin.fromBar` and `board.zone.tap` show he rarely uses them by the
review date, or he asks for the zone to be made by itself on a pin.

Tests: BoardZonesPinTests and BoardZonesPinOpsTests (least zone, next chapter, handles' stops and ink, pins into
the zone, clear of its ink and cascading, Book notes then Make Zone, once only, off other pins, waiting for an
arriving zone, the grid for another book, a full board, moving a zone carries its cards, the op's title and
colour); StudyBoardZonesUITests (`testATapInSetUpZonesMakesTheLeastZoneForTheNextChapter`,
`testASideHandleSizesOneSideAndAnInkedZonesTopLeftStays`, `testTheBarsPinPutsTheVerseInItsChaptersZone`, the
corner handle, and the massive board's zone 27, whose ink fills it: it grows, and a drag back stops at its ink),
all in the gate. Screen walk 2026-12-06 (iPad landscape, before on main's build): nothing lost; Mac after only.
