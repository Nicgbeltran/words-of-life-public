# 227. A book's own page: Book Overview, Whole Book and Book Chart (2026-11-28)

Status: In force. Area: Library and reference data. Uses 211's rule (`tilesShowing`) for what opens beside the Bible.
Lane w1-bookpage (docs/lanes/w1-bookpage.md). Wave 1 of the newcomer audit (docs/newcomer-audit-2026-11.md), built as eleven lanes at once and merged on branch claude/w1-wave (.local/w1/CROSS-LANE.md settled the overlaps).
Tests: BookPageOutlineTests, BookPageTests, WholeBookTextTests, BookChartTests, ClaudeOpsBookPageTests; `test_book_outline.py`, `test_native_source.py` BookPageSourceTests.

Answers the newcomer audit's § 5.4 and § 5.5.

Each of the 66 books gets its own page, a Library page in three parts, each its own tab ("Romans · Book Overview", "Romans · Whole Book", "Romans · Book Chart"; the page sheet on the iPhone), opened by `openBookOverview(_:part:)`: one tab per book and part, by decision 211's rule for what opens beside the Bible, never over a sermon's writing. Ways in: the passage picker's line over a book's chapters, an introduction's page, the Mac's Study menu, and since the merge Study tools › Book Overview (the open book), the front door's Understand a whole book, and the `builtin:whole-book` / `builtin:book-deep-dive` guides through the same call.

- **Book Overview** gathers what was spread over six places: the introductions (the existing `IntroductionPage`), his outline, his NASB95 notes chapter by chapter and the open questions in them (summaries ending in the existing All notes and question lists), chapters read and studied (the Bible map's row), the purpose and key verses, and Open my layout (the existing Layouts menu plus "Use for Romans", a pointer).
- **The outline** is his: outline paragraphs start at a verse and default to NASB95's section headings until he titles them; divisions group them. It is kept as append-only `BookOutlineEntry` versions: a removal is a version, every earlier title stays, two devices never overwrite each other, nothing is deleted for good.
- **Whole Book** reads the NASB95 book without chapter breaks, paragraph titles beside the text, with its reading time at 200 words a minute. Read-only, built from the reader's `ChapterLayout`, not a second reader; decision 231's words highlighted through a book show there through the same marks.
- **Book Chart** lays his paragraphs out as columns he groups into divisions by selecting them (no dragging, which competes with tab drags), and prints or exports as PDF.
- **Claude** changes the outline only through `bookOutline` (a stale `base` refused) and reads it with `wol book-outline` / MCP `book_outline`; the archive carries it as `book_outline`.
