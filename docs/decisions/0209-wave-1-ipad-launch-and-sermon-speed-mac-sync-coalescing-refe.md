# 209. Wave 1: iPad launch and sermon speed, Mac sync coalescing, reference DB optimization, on-device Search by Meaning, and pre-stamped archive publish (2026-11-26)

Status: In force. Area: Foundations: storage, sync and safety.

## What was decided

Lane `wave1-speed-meaning` (shipped in `0.158.0`) delivers five foundational speed, offline capability, and data-safety upgrades across Mac, iPad, and iPhone without changing SwiftData models or the Archive v8 schema:

1. **iPad sermon-open & cold-launch speed**:
   - `StudyActions.buildLeafPagePlan`, `leafPageUIDs`, `leafPage`, and `leafHasPage` (`Model/WritingLeaves.swift`) share canonical metadata-only page eligibility, continuation parent-chain, and cycle checks (`WritingLeaves.orderedPages`), so `openSermonBox`, `parkSermonBox`, and `sermonLastWritten` (`Model/SermonBox.swift`) decode only the single sermon page being opened rather than every page of a multi-page sermon leaf. `SermonBoxTab` memoizes `olderItems` per `(sermonUID, model.revision)`.
   - `BookSession` (`App/BookSession.swift`, `App/SermonItemTabs.swift`, `App/LibraryTab.swift`, `Views/BookReader.swift`) supports `lazy: true` + `ensureLoaded()` and batches `ReadingPlace` fetches once in `restoreTabs()`, avoiding eager SQLite reads for hidden tabs on cold launch.
   - `TilesView.builtPages` (`Views/TilesView.swift`) tracks `visitedPages` so cold launch builds only front pages and keeps recently visited pages warm once opened.
2. **Mac tab-switch, book layout & non-front CloudKit coalescing**:
   - `BookSession.layout` keys `bookLayouts[session.id]` on the page's actual marks, notes (including word offsets), and room spacing rather than global `model.revision`, and `BookReader` guards hidden layout work with `KeptWhileHidden`.
   - `AppModel.handleSuccessfulSyncImport` / `flushPendingSyncImportIfNeeded` (`App/AppModel.swift`, `WordsOfLifeApp.swift`) coalesces bursts of macOS CloudKit `.import` events arriving while `!NSApp.isActive` and flushes immediately on `NSApplication.didBecomeActiveNotification`, on `willTerminateNotification`, or after a 30 s background ceiling.
3. **Coordinated reference SQLite optimization**:
   - Added `server/ref_lock.py` (`reference_db_lock` + `atomic_publish_db`) across all 18 reference DB publishers/writers and `scripts/optimize_reference_dbs.py`, which snapshots via SQLite's online `backup()` API, applies 16 KiB pages, missing builder indexes, FTS5 `'optimize'`, `VACUUM`, and `ANALYZE`, verifies `quick_check == ok`, `page_size == 16384`, and exact row counts, closes all source connections before atomic replacement, and refuses live-written server DBs when `127.0.0.1:4317` is running.
4. **Full on-device Search by Meaning on iPad & iPhone**:
   - `LlamaEmbedder.contextTokens` is `512` on iOS/iPadOS (keeping Metal compute buffers ~16× smaller to avoid jetsam spikes) while remaining `2048` on macOS.
   - `Meaning.available` on iOS/iPadOS requires only `EmbeddingModel.isAvailable` (enabling on-device note search immediately while `Meaning.hasVectors` tracks `meaning.sqlite3`), adds an 8-entry query-embedding LRU cache, surfaces indexed classic book `section` matches in `MeaningResults`, and adds whole-sermon `sermondoc` fallback (`Sermons.byDocumentMeaning`, `AppModel.sermonsByMeaning`, `SermonViews`) when passage-level `sermon` vectors aren't present.
5. **Pre-stamped atomic `Archive/study.json` publish (Codex F12)**:
   - `NativeArchive.writeAtomically` (`Model/StudyExport.swift`) writes to a hidden sibling temp file, stamps freshness `.modificationDate` before POSIX `rename`, re-checks freshness after replacement, and switches `storeStamp` and `isFresh` from cached `URL.resourceValues` to `FileManager.attributesOfItem` so intervening store saves are always detected.

## Why

Real-use `0.157.0` timing logs (`scripts/wol timing --on 0.157.0`) showed the iPad drawing box stroke/tool stalls dropped to zero while exposing remaining cold-launch (`tabs` 1.09 s), sermon-open (`open sermon writing` 4.34 s), and Mac tab-switch/book/non-front background stalls. At the same time, iOS Search by Meaning risked Metal compute-buffer jetsam at 2048 context tokens and left 3,541 indexed Spurgeon sermons (`sermondoc`) and 47,884 book sections (`section`) unexposed.

## Proof

- Swift tests: `WaveOneSpeedMeaningTests` (8 tests), `SermonBoxTests` (including empty-cache `testAPageStillArrivingIsNotOpenedBlank`), `SermonScrollTests`, `MacIPadFixesTests`, `MeaningTests`, `BookPenTests`, `ReadinessTests`, `SpeedAuditSevenTests`, `SpeedAuditFifteenTests`, `TimingLogTests`.
- Python tests: `tests/test_wave1.py` (12 tests covering WAL backup, producer-lock serialization, concurrent write/replace aborts, `meaning.rank()` locking, direct CLI invocation) and the full `tests/test_*.py` suite (1,384+ tests).
- Codex `/wol-review`: 5 rounds ending in verdict **land**.
