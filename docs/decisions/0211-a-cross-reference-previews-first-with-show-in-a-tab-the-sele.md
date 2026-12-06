# 211. A cross reference previews first, with Show in a Tab; the selection bar names the book (2026-11-27)

Status: In force. Area: Reader and the text. Amends 130 (a cross reference opened as a tab on the first tap) and 93
(the verse named once, by chapter and verse: the head named the book).

## What was decided

Lane xref-popup (docs/lanes/xref-popup.md), shipped in 0.161.0. The author, 2026-11-27, on the iPad with
the Bible in its narrowest slim tile, Every work below it and his sermon page at the right:

1. **The selection bar names the whole reference** ("It should say Lamentations 5:22, but it doesn't. I
   think it's incredibly important that that always stays there in some way, regardless of the
   shrink"). `SelectionBar.info` shows `anchor.reference` on every row; the bar's actions go into More
   before the book does; only when even the leanest row can't hold it, the book's short name
   (`Anchor.shortReference`, "Lam 5:22", the passage picker's), then the two-line row with the whole
   name. A slim tile's one-row head doesn't name the book, so "5:22" alone (decision 93) left no way to
   see which book a verse was in.
2. **A cross reference previews first** ("When I click on the verse cross-references, it opens it
   instantly in a new tab. What I first want you to do is just do a little window pop-up … Then, if I
   want to open that in a new tab, I just simply show in tab"). The commentary tab's band (its folded
   line and its rows) and the Treasury's lines show the reference preview (`PassagePreview`, section
   mode), never a tab at once; the preview's **Show in a Tab** (the word card's name and icon) opens the
   passage tab. On the Mac a click previews (⌘- or ⇧-click still a new window); on the iPad a finger or
   the pointer; the iPhone's preview has no Show in a Tab.
3. **Show in a Tab has one rule** (`AppModel.tilesShowing`, the Word tab's of decision 201, generalized):
   in front where it's open and drawn; for a passage tab, in front in the column's tile (Every work's,
   the commentary's: decision 130's tile in the usual tiles); else a tile of its own where it shows and
   folds no other; else the tile beside the Bible; **never in front of a sermon's writing**. With no such
   place the button is off, its reason in its tip and said when pressed (`passageTabRefusal`). In his
   layout decision 130's tile beside the Bible was his sermon page, which the first tap covered.

`PassageLinkActions.beside` is retired for `tab`; `openPassageBeside` stays only for the debug scene's
`passagetab=` step and its tests.

## Why

His words above. The word study popup (decision 139) is the full study; a quick look at a reference is
the reference preview, the one preview every reference has, so no second kind of popup was added
(the integrator's review).

## Proof

- TabsLaneTests: `testTheSelectionNamesItsBook`, `testShowInATabNeverCoversTheSermonBesideTheBible`
  (his layout: `passageTile` is the sermon's; the tab goes to Every work's tile, the sermon still in
  front, the Bible's tile active), `testShowInATabWithNoPlaceSaysWhy`,
  `testShowInATabGoesBesideTheBibleInTheUsualTiles`.
- Source guards: `XrefPopupSourceTests` (no cross reference calls `openPassageBeside`, no `beside`,
  one name, the shared rule, the bar's `Self.label`); `TilesSlimSourceTests` (the short-name rows last).
- iPad UI: `ColumnCrossRefsUITests.testACrossReferencePreviewsFirstThenShowsInATab`,
  `TilesSlimUITests.testANarrowTileStillNamesTheVerse` (a 500-point tile: one row, "Isaiah 53:4").
