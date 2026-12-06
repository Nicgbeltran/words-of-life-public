# 256. A page of his own writing is saved without building the writing index (2026-12-05)

Status: In force. Area: Notes, ink and writing. Shipped in 0.173.0 (243). Lane page-move-freeze (docs/lanes/page-move-freeze.md); the
incident: docs/reliability/a-sermons-first-save-built-the-writing-index-three-times-2026-12-05.md. Tests:
`PageMoveFreezeTests`; the measure is `SpeedUITests.testMovingThePageAfterWriting` ("page move freeze", 0.5 s).
Trial: none (a speed fix).

The author, 2026-11-04, of the sermon page: "it freezes before it lets me move". The gate's measure of that was over
its 0.5 s limit in three of the four landings whose timing was measured before this one (0.475, 0.642/0.675,
0.517/0.527, 0.512/0.670 s). The
stall was the save of the page he had just written on, and about 90% of that save was the writing index
(`LeafMigrationCache.index`), built from every writing piece and note revision in the study, three times in a new
sermon's first save. After: 0.06–0.09 s in every run of two landings' timing steps. Numbered 256 because 245, 246 and 248 to 255 were held by landings queued that day.

- **The index is asked only by rows it could refuse.** `Coverage.accepts` can refuse only a note's piece, or a
  change, that came from the move of its old handwriting (a `leaf-revision/` source). `Coverage.asksTheIndex` is
  that test, and `accepts` begins with it. `acceptedLeafPieces` and `acceptedLeafChanges` return a page's rows as
  they are when none of them asks: a sermon's page, and a note's page first handwritten after the move. Same rows
  shown and saved as before; the index is neither built nor read for them.
- **What the build did besides answering is kept.** The check for writing arrived from another device still runs at
  the same moment of a save (`LeafMigrationCache.of` is called first), and when no build has counted the study's
  writing rows, the short way round counts them (`countIfUncounted`), so the first check after the save has
  something to compare. Where a held count could be stale, the check errs toward dropping what is kept.
- **The limit and the measure are as they were.** 0.5 s, three runs, the longest stall from ink to the end of the
  drags. Nothing was moved off the main thread, delayed or skipped; the autosave's 1.5 s pause stays.
- **The build names itself after the launch too** (`TimingWork.index`): a stall it runs in says "index" in the
  timing log, so his devices show who pays for it now that a page's save doesn't.

Not decided here: a moved note's page still asks the index at each save after a drop; the iPad's half-second saves
under `leases` on pages with marks are another cause and their own lane.

What would change it: a new way for the index to refuse a row (then `asksTheIndex` must say so, and
`testWhatAsksNothingOfTheIndexIsWhatEveryIndexAccepts` fails until it does); or timing logs showing the `index`
span as stalls somewhere he feels, in which case the build goes to a worker or is patched in place of rebuilt.
