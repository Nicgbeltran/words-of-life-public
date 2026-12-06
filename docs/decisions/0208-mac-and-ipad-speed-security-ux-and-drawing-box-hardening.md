# 208. Mac and iPad speed, security, UX and drawing-box hardening (2026-11-24)

Status: In force. Area: Foundations: storage, sync and safety.

Consolidated security, privacy, reliability, speed, memory, battery, SQLite, Mac UX, and iPad drawing-box hardening shipped in lane `claude/mac-ipad-fixes` (version `0.157.0`).

## What was decided

- **Security, privacy and data safety:**
  - Validate regular non-symlink files and size caps across `ClaudeOps`, `DraftInbox`, `NoteShareInbox`, and `PrayerShareInbox`; sanitize `report.id` against path traversal and quarantine malformed ops to `Ops/Refused/` (preserving files in place if quarantine fails).
  - Restrict `NoteShareInbox` source URLs to `http`/`https`, restrict `SermonRecordings` imports to approved audio extensions, escape `PassageURL.html` attributes/text, enable macOS Hardened Runtime (`ENABLE_HARDENED_RUNTIME: YES` + `com.apple.security.device.audio-input: true`), and enforce `0o700` on `Store.folder`.
  - Switch `server/app.py` to `ThreadingHTTPServer` with a 15 s socket timeout, retire the `:5173` Vite origin, and serialize `do_POST` mutations, `/api/export`, archive/backup writes, and `/api/vault-refresh` under `WRITE_LOCK`.
  - Harden `native/tools/release.sh` (private `mktemp -d` with `EXIT` trap, probing and backing up `.Study_SUPPORT` on iPad with retry and fail-closed `ok=0`) and `native/tools/speed-nightly.sh` (`umask 077`, AC-power check).
  - Persist `SyncLedger` CloudKit failures across relaunches.
- **Speed, RAM, battery and SQLite hygiene:**
  - Unload `LlamaEmbedder` after 120 s idle and release embedding/meaning/photo caches on memory warning and iOS backgrounding (`releaseMemoryCaches()`).
  - Move `Meaning` and `VaultData` similarity scoring to contiguous `ContiguousArray<Float>` + `vDSP_mmul` under `cacheLock`, and validate `VaultData.daily` cache by file stamp.
  - Deduplicate fetches and eliminate O(M×N) scans in `StudyExport.snapshot()`, write `NativeArchive` off the main actor under generation-ordered `diskLock`, track `StoreStamp` so intervening saves never leave a stale archive certified fresh, skip `FeatureUse` archive re-exports, and run one app-wide `lifecycleMaintenance` loop.
  - Exclude iOS `Documents/Reference` from iCloud Backup (`isExcludedFromBackup = true`), add SHA-256 pre-checks, free-space budgets before iCloud blob download and expansion, orphan `.part` cleanup, and Low Power Mode backoff in `ReferenceSync`.
  - Memoize `TodayView` (`OpenLibraryMemo`), `Catalog` facets and `ReadingState` places, and `AppModel` derived collections; debounce `keepUnsaved()` with app-wide `AppModel.flushAllUnsaved()` on background/quit/window close; batch `OriginalSearchEngine` queries; optimize `HandwritingIndex.catchUp`; set SQLite read-only PRAGMAs + 16 KiB pages + indexes + `ANALYZE`/`VACUUM` in reference builders.
- **Mac & iPad UX, drawing-box stalls and diagnostics:**
  - Replace Mac `PageTabStack`'s nested `NavigationStack` with `ZStack` + `BeneathStep` (propagating `tileFront`), add native `⌘F` Find Bar on Mac and iPad, track active Mac window via `@Environment(\.controlActiveState)` + dynamic window titles, and guard `ChapterTextView` keyboard shortcuts by explicit `isFront` and ancestor opacity/visibility.
  - Optimize iPad drawing box: O(1) tiled `PaperView`, `renderBounds.intersects` gesture pre-filter, incremental `OwnInk` append, `controller.changes`-tracked Zoom Window sync, viewport restoration, off-main generation-ordered `DrawingCheckpoint` writes with `@MainActor` `notifyChanged`, per-window `writingRoomAppHidden` for Stage Manager, quiet floating Bible Pen/Eraser HUD pill, and MetricKit `MXMetricPayload` → iCloud `Timing/` upload.

## Proof and review

- Unit and integration tests: `native/Tests/MacIPadFixesTests.swift`, `tests/test_mac_ipad_fixes.py`, and `tests/test_api.py` (`test_concurrent_export_and_writes_under_threading_server_always_restore`), plus the full `WordsOfLifeTests`, Python, and `land.sh` release-gate suites.
- Three rounds of Codex `/wol-review` (`mac-ipad-fixes-r1`, `r2`, `r3`), reaching verdict **land**.
