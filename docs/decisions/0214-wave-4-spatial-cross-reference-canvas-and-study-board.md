# 214. Wave 4: Spatial Cross-Reference Canvas and Study Board

- **Date:** 2026-11-27
- **Status:** Active
- **Area:** Notes, ink and writing
- **Lane:** `docs/lanes/wave4-study-board.md`

## Context

The author approved Wave 4 of the post-`0.157.0` build queue: a zoomable, pannable Spatial Study Board where he can pin Bible passages, notes, and freeform cards across books and draw labeled arrows between passages that create real CloudKit-synced `PassageLink`s.

## Decision

- **CloudKit-safe `@Model final class StudyBoard` (`Model/StudyBoard.swift`, `StudySchema.models`):**
  - Every attribute defaulted or optional, `@Attribute(.allowsCloudEncryption)` on `title`, `summary`, `cardsJSON`, and `arrowsJSON`, no `.unique` constraints, and tombstone-only soft deletion (`deletedAt`).
  - Connecting two distinct passage cards via `StudyActions.connectStudyBoardCards(...)` automatically creates (or updates) a real synced `PassageLink` via `StudyActions.link(...)` and records its `passageLinkUID`.
- **Archive v8 round-trip (`StudyExport.swift`, `Importers.swift`, `PrayerStudyImportContract.swift`, `DailyPlain.swift`):**
  - Exported under top-level `"study_boards"` (deduplicated by `uid`, newest `updatedAt` wins) and restored idempotently on import.
- **Full Claude API & CLI/MCP reads (`Model/ClaudeOps+StudyBoards.swift`, `Model/ClaudeOps.swift`, `server/native.py`, `server/cli.py`, `server/mcp.py`, `docs/claude-ops.md`):**
  - Non-destructive ops: `createStudyBoard`, `addStudyBoardCard`, `connectStudyBoardCards`.
  - Read-only `wol boards` and MCP `study_boards`.
- **Interactive Spatial Canvas (`Views/StudyBoardViews.swift`, `OpenLibrary.Page.studyBoard(String?)`):**
  - Reachable via `Study › Study Board…` (`⌥⌘B`) and `OpenLibrary.Page.studyBoard` across Mac, iPad, and iPhone.

## Consequences

- Additive CloudKit entity auto-migrates in Development with zero risk to existing study records.
- Full Archive v8, `ClaudeOps`, and `wol`/MCP parity verified by `WaveFourStudyBoardTests` and `tests/test_study_boards.py`.
