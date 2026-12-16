# 172. Scripture follows system text size; Mark Read leaves the head (2026-10-31)

Status: In force. Shipped in 0.124.0 (157), landed 2026-11-01 in 0c6de3ab (was "Accepted; building, not landed or released"). Area: Reader and the text.

Lane Reader type and Mark Read answers the two questions parked in decision 144's last
paragraph (the author, 2026-10-31: yes and yes). This amends that paragraph, preserving its other
reader behavior and the CORE contract's Study ⇧⌘R.

- Scripture uses the reader's A A base multiplied by the system's current preferred body size
  divided by its preferred body size at the default category (`large`). The ratio is exactly 1
  at default and capped at `accessibility3` (the system body's 40/17 ratio on today's iOS).
  `ScriptureType.size` owns the calculation; `RootView` supplies the category through
  `ScriptureTypeEnvironment` to transient `AppModel.scriptureTypeMetrics`.
- Chapter layout and its key, page measures, facing-page ems, room spacing, reverse interlinear
  and sermon citation marks all derive from the resulting `scriptureFontSize`. A category change
  re-lays the chapter through the same key mechanism as A A. Nothing new is stored.
- macOS uses the approved ratio-1 fallback. AppKit's preferred-body API has no category input;
  following the Mac Text Size setting has not been established here. This lane does not claim
  the Mac follows that setting.
- `Font.reading`, `ReadingStyle.font`, book readers and `bookFontSize` keep their sizes. Fixed-size
  previews (PassagePreview, PassagePeek, Today and Memory) keep theirs too.
- The head's Mark Read button goes. Study's action is **Mark Read**, retaining ⇧⌘R. Its take-back,
  and every reader menu's, is **Read Today (Take Back)**. The condensed Mac menu, iPhone menu and
  condensed iPad menu retain the action; the wide iPad menu gains this one item. The plan-only
  chapter-end card remains as it was (Mark Read only marks; it never takes back).

Proof: `ReaderTypeTests` (ratio, hosted accessibility chapter, book isolation and re-layout),
`test_reader_type_and_mark_read_contract`, and
`ReaderNavUITests.testTheWideIPadMoreMenuMarksANonPlanChapterRead`.
See `docs/verification/2026-10-31-reader-type-and-mark-read.md` for the old-code assertions,
Mac results and unrun device checks. The merger may renumber this decision.
