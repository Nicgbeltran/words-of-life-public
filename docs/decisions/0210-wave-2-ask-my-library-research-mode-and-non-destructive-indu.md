# 210. Wave 2: Ask My Library Research Mode and Non-Destructive Inductive Lenses

- **Date:** 2026-11-26
- **Status:** Active
- **Area:** Reader and the text
- **Lane:** `docs/lanes/wave2-ask-library-lenses.md`

## Context

The author approved Wave 2 of the post-`0.157.0` build queue:

1. **Ask My Library (Research Mode):** Extend `AskMyNotes` so the author can ask questions over his notes alone, his notes plus chosen offline library shelves (commentaries, classic books, Spurgeon's sermons, Obsidian vault documents, confessions/dictionaries), or the offline library alone, while keeping strict numbered `[n]` citations that open the cited work and highlighting where commentators agree or differ.
2. **Non-Destructive Inductive Word & Theme Lenses:** Temporary visual overlays over a Bible chapter (repeated Greek/Hebrew lemmas with solo-lemma focus, logical discourse connectors, MACULA direct speakers, and NT Old Testament quotations) that never create or modify any `Mark` rows in SwiftData.

## Decision

- **Ask My Library (`Model/AskLibrarySearch.swift`, `Model/AskMyNotes.swift`, `Views/AskMyNotesViews.swift`):**
  - `AskScope` (`.notesOnly`, `.notesAndLibrary`, `.libraryOnly`) defaults to `.notesOnly` so existing notes-only behavior and UI tests remain unchanged until Research Mode is chosen.
  - `AskLibraryFilter` (persisted per device in `AppModel.viewDefaults` under `ask.libraryFilter`) lets the author enable/disable Commentaries, Classic Books, Sermons, Obsidian Vault, and Confessions/Dictionaries.
  - `AskMyNotes.librarySchema` enforces grounded sentences with `minimum: 1` source IDs plus optional `agreements` and `differences` arrays, filtered strictly by `AskMyNotes.compose` so bogus source IDs and uncited claims are dropped.
  - Every new `AskSource.Target` case (`.commentary`, `.classicSection`, `.sermon`, `.vaultDoc`, `.article`, `.confession`) navigates directly to its work via `AskMyNotes.open(_:in:)`.
- **Non-Destructive Inductive Lenses (`Model/InductiveLenses.swift`, `Views/InductiveLensBar.swift`, `Views/ChapterText.swift`, `Views/ReadingLookViews.swift`, `Views/ReaderView.swift`, `App/AppModel.swift`):**
  - `InductiveLens` (`OptionSet`) stores active toggles only in `AppModel.viewDefaults` (`reader.inductiveLenses`); zero SwiftData `Mark` rows are ever created or touched.
  - `ChapterLayout` paints `extras.lensOverlay.spans` **before** `for mark in marks`, so the author's own highlights always take visual precedence.
  - `InductiveLensBar` lets the author toggle lenses, tap a repeated Greek/Hebrew lemma chip to solo-focus that lemma across the chapter (automatically reset on chapter navigation), or turn lenses off in one tap.

## Consequences

- Zero SwiftData schema changes, zero CloudKit migration risk, zero Archive format changes.
- Both Mac and iPad/iPhone share the exact same model, overlay renderer, and SwiftUI controls.
- Verified by `WaveTwoAskLibraryLensesTests` + `AskMyNotesTests` (23/23 passing) and both `WordsOfLifeMac` + `WordsOfLife` iOS builds.
