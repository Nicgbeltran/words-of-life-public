# 213. Wave 3: Gospel Harmony Word-Diff, OT-in-NT Synopsis, and Interactive Biblical Timeline

- **Date:** 2026-11-27
- **Status:** Active
- **Area:** Library and reference data
- **Lane:** `docs/lanes/wave3-harmony-timeline.md`

## Context

The author approved Wave 3 of the post-`0.157.0` build queue:

1. **Side-by-Side Gospel Harmony & OT-in-NT Synopsis:** Highlight shared vs. distinctive wording across parallel Gospel accounts in Robertson's Harmony, and open a dedicated side-by-side Synopsis comparing NT (NASB95), parallel/OT (NASB95), and Brenton's Septuagint (English + Greek) with 3-way word-diff highlighting (including where the NT follows the LXX over MT/NASB95).
2. **Interactive Offline Biblical Timeline:** Provide an offline chronological timeline from Theographic Bible Metadata (`people.sqlite3`, CC BY-SA 4.0) automatically synced to the Bible chapter the author is currently reading, with era filters, horizontal track + vertical chronological modes, keyword search, and an event inspector linking directly to passages, people, and places.

## Decision

- **Word-Diff & OT-in-NT Synopsis (`Model/HarmonySynopsis.swift`, `Views/SynopsisViews.swift`, `Views/HarmonyViews.swift`, `Views/LibraryViews.swift`):**
  - `SynopsisDiff` classifies content words (leaving common function words neutral) as `.shared`, `.unique`, or `.matchesLXX`.
  - `HarmonySectionPage` gains a **Compare wording** toggle highlighting shared vs. unique wording across Gospel columns.
  - `OpenLibrary.Page.synopsis(book:chapter:start:end:)` (`SynopsisPage`), reachable from `ParallelsTab` and `Study › Side-by-Side Synopsis…`, loads parallels and Brenton LXX off the main actor via `OTInNTSynopsis.load(...)`.
- **Interactive Offline Biblical Timeline (`Model/BiblicalTimeline.swift`, `Views/BiblicalTimelineViews.swift`):**
  - `BiblicalTimeline.loadAll(reference:)` loads `events`, `people`, `places`, and `mentions` in 4 batch indexed SQLite queries off the main actor (zero N+1 queries), formatting Theographic astronomical years consistently with `ReferenceData.year` (`0 == 1 BC`, `-1999 == 2000 BC`, `30 == AD 30`).
  - `OpenLibrary.Page.timeline` (`BiblicalTimelinePage`), reachable from `Study › Biblical Timeline…` (`⌥⌘T`) and the People/Places/Events study panel, tracks `model.location` and lets the author jump straight to the current chapter's events or open any event's Scripture passages, people, or places.

## Consequences

- Zero SwiftData schema changes, zero Archive changes, and 100% read-only over `library.sqlite3` and `people.sqlite3`.
- Works across Mac, iPad, and iPhone through `OpenLibrary.Page` / `TabPage`.
- Verified by `WaveThreeHarmonyTimelineTests`, Mac + iOS builds, Codex `/wol-review`, and `land.sh`.
