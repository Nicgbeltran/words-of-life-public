# 163. Highlights keep a meaning, named as it was when marked (2026-10-30)

Status: In force. Area: Notes, ink and writing. Lane: docs/lanes/n5-meanings.md (notes rewrite lane
N5, item W2-03), built on lane N2's mark versions. Tests: MeaningVersionsTests, HighlightMeaningsTests,
MeaningReviewTests, MeaningFilterTests, MeaningArchiveTests, ClaudeOpsTests, HighlightMeaningsUITests,
HighlightStylesUITests, tests/test_highlight_meanings.py.

The author, 2026-10-29: "your picks" on every N5 question, with the names as pitched (DECISIONS.md entry
11); built by Codex gpt-6.1-sol at xhigh, driven and tested by the daily worker (entry 12).

- **Meanings in the highlighter.** Named meaning chips sit above the colour swatches (in the one
  highlight button's popover where the row is narrow and on the iPhone); the swatches stay as
  **Just colour**. Four to begin with, seeded on first use with frozen content dated 2000-01-01: Holy
  (gold), Sin (gray), Christ (red), Promise (green). H repeats the last meaning or colour. The ink bar's
  highlighter takes no meaning.
- **Kept as they were.** A meaning is a `MeaningVersion` chain (never changed once saved); a highlight
  keeps `meaningUID` (in N2's `MarkSnapshot` too). It shows the name its meaning had at the mark version
  that first gave it that meaning, so a rename, filing, Undo or a late-arriving version never moves it.
  Renames on two devices keep both heads. A removal wins over any concurrent change (N2's rule); every
  meaning change copies "removed" from the highlight.
- **Meanings…** replaces My styles… in the styles finder: add, rename, recolour, reorder, remove,
  restore, and **What your colours mean**, which offers each colour and saved style in use for a
  meaning, a new one or Just colour. Answers add versions to live highlights only, dated the day he
  answers; saved styles fold into meanings there. Nothing is inferred.
- **Search and filters.** `highlight: Holy` finds a meaning under every name it has had; the Notes
  list's Meaning filter replaces palette (colour stays); saved filters with a palette still find
  their highlights.
- **Archive and Claude.** `meaning_versions` keeps every version once; highlights (Bible and books)
  carry `meaning`; the import is additive; the web app's restore leaves both alone. The `meaning` op
  (add, rename, recolour, reorder, remove, restore) and `highlight` with `meaning`; `wol meanings` and
  the MCP `meanings` read. Nothing is deleted for good.
