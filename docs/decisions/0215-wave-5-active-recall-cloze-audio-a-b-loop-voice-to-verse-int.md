# 215. Wave 5: Active Recall Cloze, Audio A-B Loop, Voice-to-Verse, Interactive Widget, Topical Plans, and 66-Book Heatmap

- **Date:** 2026-11-27
- **Status:** Active
- **Area:** Memory
- **Lane:** `docs/lanes/wave5-memory-iphone-plans.md`

## Context

The author approved Wave 5 of the post-`0.157.0` build queue covering Scripture memory upgrades, auditory looping on iPhone/iPad/Mac, voice-to-verse capture, interactive Today widget links, dynamic topical reading plans, and a 66-book study heatmap.

## Decision

- **Active Recall Cloze & Whole-Passage Memory (`Model/MemoryCloze.swift`, `Views/MemoryPage.swift`):** Deterministic cloze levels (`25%`, `50%`, `75%`, `Key Words`, `First Letters`, `Full Blank`) with tap-to-peek blanks and verse-by-verse whole-passage recitation inside `MemoryRecallView`.
- **Audio A–B Passage & Chapter Repeat Loop (`App/AudioPlayer.swift`, `Views/AudioViews.swift`):** `loopStart`, `loopEnd`, and `loopChapter` integrated directly into `AudioPlayer`'s periodic time & end observers with compact controls in `ChapterAudioBar`.
- **Voice-to-Verse Quick Capture (`Model/VoiceToVerse.swift`, `Views/VoiceCaptureViews.swift`):** Strictly on-device speech recognition (`requiresOnDeviceRecognition = true`) + spoken Scripture reference normalization (`"Romans chapter 8 verse 28"`, `"First John 4:8"`) with editable preview before saving through `StudyActions.newNote`.
- **Interactive Today Widget & Deep Links (`Model/StudyRoutes.swift`, `native/SystemExtensions/TodayWidget.swift`):** Adds `wordsoflife://memory`, `wordsoflife://voice-capture`, and `wordsoflife://heatmap` routes plus quick-action links (**Listen**, **Memory**, **Voice**) on the medium Today widget without storing any private note text in widget snapshots.
- **Dynamic Topical Reading Plans (`Model/TopicalReadingPlan.swift`, `Views/TopicalPlanViews.swift`, `Model/Daily.swift`):** Adds `"topical"` to `Daily.calendars` so plans generated from Subjects (`subjects.sqlite3`) or curated Book Groups save into the existing CloudKit-synced `ReadingPlan` model with zero schema changes.
- **66-Book Study Heatmap (`Model/StudyHeatmap.swift`, `Views/StudyHeatmapViews.swift`):** Computes density across all 1,189 chapters using `StudyActions.liveMarks()`, notes, ink, and reading logs off the main actor, letting the author expand any book and tap any chapter into the reader.

## Consequences

- Zero SwiftData schema changes and zero Archive format changes.
- Works across Mac, iPad, and iPhone with full CloudKit sync for topical plans and voice-captured notes.
