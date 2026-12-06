# 216. Wave 6: Tap-Your-Handwriting Sermon Audio Replay and Visual Phrasing, Arcing & Discourse Flow

- **Date:** 2026-11-27
- **Status:** Active
- **Area:** Sermons he heard
- **Lane:** `docs/lanes/wave6-audio-replay-arcing.md`

## Context

The author approved Design 1 and Design 2 as Wave 6 of the post-`0.157.0` build queue:

1. **Design 1 — Tap-Your-Handwriting Sermon Audio Replay:** Live `.m4a` recording into iCloud Drive `Recordings/`, stroke-level audio timestamps (`recordedAtOffset` / `"t"`), tap-to-play replay with progressive ink dimming, and live on-device spoken Scripture reference chips.
2. **Design 2 — Visual Phrasing, Arcing & Discourse Flow:** CloudKit-safe `@Model final class DiscourseArc`, NASB95 clause splitting + optional MACULA depth seeding, 20 standard Bible-arcing logical relationships rendered as curved margin arcs, Archive v8 round-trip, `ClaudeOps`, `wol arcs` / MCP `discourse_arcs`, and one-tap **Export Outline to Note**.

## Decision

- **Stroke timestamping (`Model/DrawingFormat.swift`, `server/drawings.py`):** Added optional `recordedAtOffset: Double?` encoded under `"t"` only when non-nil, validated cleanly (`0..86400s`) in both Swift and Python so existing drawings remain byte-identical.
- **Sermon Audio Replay (`Model/SermonAudioReplay.swift`, `Views/SermonAudioReplayViews.swift`):** Saves AAC `.m4a` files in iCloud Drive `Recordings/` (with local fallback), enforces `requiresOnDeviceRecognition = true` for live spoken Scripture chips, and uses `StrokeReplayMath` for hit-testing and progressive ink dimming (`0.22` after playhead, `1.0` at/before playhead).
- **Discourse Arcing (`Model/DiscourseArc.swift`, `Model/ClaudeOps+DiscourseArcs.swift`, `Views/DiscourseArcViews.swift`):** CloudKit-safe `@Model` with `.allowsCloudEncryption` and tombstone-only `deletedAt`, exported under Archive v8 `"discourse_arcs"`, exposed via `ClaudeOps` (`createDiscourseArc`, `addDiscourseArcRelation`) and `wol arcs` / MCP `discourse_arcs`.

## Consequences

- Completes all 6 approved waves of the 2026-11-26 roadmap across Mac, iPad, and iPhone.
