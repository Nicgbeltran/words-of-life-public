# 12. The web app's later features, natively (added 2026-10-04).

Status: In force. Area: Search and organizing.

Daily study follows the web app's rules exactly (`Model/Daily.swift` ports `server/daily.py`; `DailyTests` check the same intervals, portions, SM-2 steps and recall as `tests/test_daily.py`), stored as five new synced models (`ReviewState`, `ReadingEntry`, `ReadingPlan`, `MemoryVerse`, `PassageLink`) under CloudKit's rules, plus `introduction` on notebooks and tags. Export and import carry them as archive 8, and `tests/fixtures/native-export.json` now includes them, so `tests/test_native_export.py` proves a native study restores into the web store. Reference data (cross-references, STEPBible, Theographic) is not synced: on the Mac the app reads the web app's databases in place, read only (`Model/ReferenceData.swift`); an iPhone or iPad reads copies in `Documents/Reference` (file sharing), until a sync-friendly way is chosen. Related notes port `src/related.ts`.
