# 130. A cross reference opens as a passage tab in the tile beside the Bible (2026-10-21)

Status: Partly superseded by 211 (a cross reference previews first; its preview's Show in a Tab opens the passage tab, by the Word tab's rule, never over a sermon page); amended by 178 (the margin's labels no longer a doorway; the commentary tab's band is). Area: Look, layout and first use. Amends 107 (the cross reference's preview) and 118 (tiles).

The author, 2026-10-21, with Notes and a word's tab in a tile at the Bible's right: "When I click any
[references], it doesn't open them in the other tab I have open on the side. I want it to, by
default, open a new tab and, by default, open it in any right tab if there is one. If not, just
make a little pop-up window."

- **The passage tab** (`TabPage.passage`, `page:passage/<the reference's wol-passage link>`): the
  reference's whole chapter in the preview's view (`PassagePreview` with `inTab`), its verses
  washed and scrolled to, its NASB section named, with the preview's Bible menu, highlight colours,
  Open (the Bible goes there, Back returns), New window, Copy, Add to note and Add reference only.
  Named by the reference ("2 Corinthians 5:2–4"). Not a Bible tab: every Bible tab reads the same
  passage (decision 116). References inside it open as passage tabs in its own tile.
- **Where.** A cross reference clicked or tapped (the margin's labels, the Cross refs tab's rows,
  At a glance, the Treasury's lines) opens in the tile beside the Bible's tile by the column's one
  rule (`columnEdge`): at its right, or below it on the iPad held upright (then at its right). One
  tab a reference: again brings it forward, moved where it shows if its tile is folded. The
  Bible's tile keeps the keys. Decided on the tiles as drawn (`tilesRoom`, `tilesSingle`,
  `Tiles.shown(in:)`, `Tiles.tile(beside:edge:in:)`).
- **Otherwise the preview**, as decision 107 had it: no tile beside, a tile folded for room, a
  compact window, Hide Other Tiles, the iPad's drawing box or facing page in the tiles' place, no
  Bible open, the iPhone. Other references (in books, notes, commentaries) are unchanged.
- **Not added:** a setting to turn it off, a Bible tab at another passage (two Bibles in tiles is
  its own lane), a cap on how many passage tabs pile up.

Lane Cross-reference tabs (docs/lanes/xref-tabs.md), shipped in 0.101.0 (130); integrator go with changes; Codex round 1 fix
first (two P2s, fixed), round 2 land. Tests: TilesTests
`testTheTileBesideIsAtItsRightOrBelowAndNoneWhenAlone`, TilesModelTests
`testACrossReferenceOpensAsATabInTheTileAtTheBiblesRight`,
`testAPassageTabInAFoldedTileComesWhereItShows`.
