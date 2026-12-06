# 225. Study tools in the head, methods for every role, studies that end in a document (2026-11-28)

Status: In force. Area: Search and organizing. Amends 85 (saved study workflows): eight built-in methods, twelve step tools, the Study document from a study.
Lane w1-studies (docs/lanes/w1-studies.md). Wave 1 of the newcomer audit (docs/newcomer-audit-2026-11.md), built as eleven lanes at once and merged on branch claude/w1-wave (.local/w1/CROSS-LANE.md settled the overlaps).
Tests: StudyWorkflowsRolesTests; `test_study_workflows.py` (StudyToolsSourceGuards).

Answers the newcomer audit's S18–S22.

Study tools (Back to the study, Respond in prayer, Carry into practice, Prepare for Sunday, Start a study, Saved studies) is in the reader head on every device: a button on the iPad and the iPhone, a menu in a condensed Mac head, a row under a wide Mac page's head. The study column keeps it only where the column stands alone (the iPhone's Notes tab, a compact iPad window) or no Bible tab is in front beside it. At the merge it gained Prepare a sermon… (under Prepare for Sunday…), Group lessons…, Book Overview (the open book) and Doctrine….

Eight built-in methods join Read closely, After the sermon and One word, one for each role in the newcomer audit § 5: `builtin:sermon-prep` (Sermon preparation), `group-lesson`, `whole-book`, `book-deep-dive`, `topical` (Study a topic), `trace-theme`, `doctrine`, `inductive`. They are static, never stored, under headings in Start a study; a daily reading method was dropped (the iPhone's end card is the daily habit).

Where a page holds a role's work, the method is its guide: `StudyRoleHooks` maps a method to its page (Open, Finish into). Registered at the merge: sermon-prep → Sermon preparation, group-lesson → a Group lesson on the run's passage, whole-book → Book Overview's Whole Book, book-deep-dive → Book Overview, topical and trace-theme → the topic study (summary, headings, Study order · Bible order), doctrine → the Doctrine page. Hooked methods keep no summary note of their own. Every step before the first step with `opens:` is an observing step (decision 231's Observe first).

A step can open twelve tools: the four before, plus topics, a book's introduction, the Topic Guide, confessions, Search, the clause outline, Compare translations and Search Sermons, each the existing screen for the run's passage; a tool that can't open says why. Reads and exports accept any well-formed tool name so a newer method never stops an older device's archive; saving stays strict.

A study can be made into a Study document (Outline or Summary) from its saved answers in step order, through Study document's own sheet, with nothing stored. Prepare for Sunday's date is a date picker with the coming Sunday filled in; the saved format is unchanged.

Retired: the column's Study tools capsule where the head is beside it, the condensed Mac head's hands menu, the Respond row as its own set, the typed date field, and the panel's fall-through to the commentaries for an unknown tool. Because an older build's archive export refuses a tool it doesn't know, this lands with `release.sh latest --all`, the iPhone confirmed on it before any study of a new method is started.
