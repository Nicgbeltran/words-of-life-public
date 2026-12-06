# 178. A verse's cross references are in the commentary tab, not beside the verses (2026-11-01)

Status: In force. Area: Reader and the text. Lane: docs/lanes/xrefs-in-column.md (Cross refs in the
column), on Claude while Codex was out. Amends 105 (cross references beside every verse; the study
column opening on Cross refs), 107 (the margin's labels as links), 126 (the margin's strong count) and
130 (the margin as a doorway to the passage tab).

The author, 2026-11-01: "the cross references are blocking my ability to write and read, maybe make it a
part of the commentary column, alongside the commentary notes (whichever are there) so that it is more
organized all in that tab." On 0.128.0 a study with few notes had a cross-reference gloss beside nearly
every verse, the writing margin drawn over them (a margin section beside Romans 8:1 cut its gloss in
half; a note's gloss carried "16 cross refs" folded in).

- **Off the page.** The margin no longer holds cross references (`GlossReading` doesn't read them;
  `MarginGloss.Kind.crossReferences`, its label links and `GlossLinks` are gone). It keeps his own
  glosses (notes, the words they're on, maps, his key word), a commentary's line over a passage and the
  key word when asked for. **Its width is unchanged** (the gloss column and the lane keep their room,
  `PageMarginsTests.testTheMarginKeepsItsWidthWithNoGlosses`), so no ink, margin writing or room moved.
  Where a gloss was, a Mac click in the empty lane now starts margin typing and an iPad finger dot (Draw
  with Finger) is kept as a stroke rather than taken as a gloss tap.
- **The band** (`Views/ColumnCrossRefs.swift`): at the top of a commentary's tab and Every work's on the
  Mac and the iPad, outside their scroll, on the verse the tab follows (the selection, else the verse
  being read). Folded, "Cross refs · 8:28 · 47" and a line of the strongest (decision 126's) as links,
  the count being all of them; open, every one with its words (`CrossReferencesSection`: By phrase,
  Strongest first, Select into a topic study, Show all) and his linked passages in the chapter, in at
  most half the tab. Open or folded is kept on the device (`columnCrossRefs.open`, view defaults). A
  reference opens as decision 130 has it: a passage tab in the tile beside the Bible (the band's own, so
  it comes in front of the commentary), else the preview.
- **Doorways.** The selection bar's Cross refs, the words' menu's Cross References and a study method's
  Read alongside (`opens: "crossrefs"`, stored methods unchanged) open the band: a commentary tab open
  is brought forward; with none, the usual commentary opens in the tile beside the Bible (behind it,
  Notes if it's there: a third tile folded the window's tiles at 1440 points and hid the band), else as
  ⌥⌘C opens it. The Bible keeps the keys (`AppModel.showCrossReferences`).
- **Retired on the Mac and the iPad:** the Notes column's Cross refs tab (its tabs are Commentary,
  Context, Words; a kept Cross refs opens Commentary). At a glance lost its cross references on every
  device (its list and count tile). The Glosses switch stays (it serves his own glosses); its help no
  longer names cross references.
- **The iPhone** never had the margin's cross references and has no commentary tab: Notes › Cross refs
  stays its one list, reached from the bar's Cross refs as before.
- **No marker on the verse** (the author, 2026-11-01, "none", of: none, a faint dot after the verse
  number, a small count in the margin): the page is the text and his writing. The cost he accepted:
  with no commentary tab open, nothing shows a verse's cross references until the bar's Cross refs
  opens it.

Reviewed before code by Claude's ux-integrator (go with changes, all taken) and data-safety-reviewer
(land; two P2s taken). Tests: PlainStudyFlowTests `testTheMarginHoldsNoCrossReferences` (failed on the
old code), ColumnCrossRefsTests (the doorway opens or brings forward the commentary tab with the band
open; the place it follows; which tabs have it), StudyColumnTests `testCrossRefsAreTheIPhonesTabAndTheBandElsewhere`,
PageMarginsTests `testTheMarginKeepsItsWidthWithNoGlosses`, EveryWorkTests (At a glance's tiles),
BackgroundAndTreasuryTests `testTheBandNamesTheStrongOnesAndListsEveryOne`, CrossReferencePreviewTests
`testEachLabelOfTheBandsLineIsALinkToItsPassage`; UI: ColumnCrossRefsUITests, BackgroundTreasuryUITests,
PassageLinksUITests, PassagePeekUITests.

What would change it: the author wanting a marker after all, or the band in the iPhone's column below the
text.
