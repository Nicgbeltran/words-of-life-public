# 231. A word can be highlighted through a book, and commentaries wait while you observe (2026-11-28)

Status: In force. Area: Reader and the text. Beside 161 (the Key word style, which can't be carried through a book) and 210 (inductive lenses, which write nothing).
Lane w1-inductive (docs/lanes/w1-inductive.md). Wave 1 of the newcomer audit (docs/newcomer-audit-2026-11.md), built as eleven lanes at once and merged on branch claude/w1-wave (.local/w1/CROSS-LANE.md settled the overlaps).
Tests: KeyWordsMarkingTests, KeyWordsObserveFirstTests, ClaudeOpsKeyWordsTests; `test_marked_words.py`.

Answers the newcomer audit's § 5.3. Precept and Hendricks's first step is reading and marking key words the same way every time, with the commentaries last.

- **Highlight “Spirit” through Romans…** in the Styles menu, for one selected NASB95 word, opens a sheet of every place the word is in the book.
  - Places are matched by the Greek or Hebrew word through `nasb_align` (96% of its links are its surest kind; πνεῦμα's 34 places in Romans were all found), and by the exact English word where a verse has no links (none, or its text changed since they were made). The sheet says how many.
  - He chooses a meaning (or a colour and style), unticks any place, and Highlight makes ordinary highlights, one per place, all in one Highlight change (one Undo) and each removable.
  - Highlights he already has are never restyled; a new one stacks beside. The Key word style (decision 161) can't be carried through a book.
  - At most 400 places still to do at once, for CloudKit's record size; more is done in runs of 400 (places already highlighted that way don't count, so Highlight again goes on with the rest).
- **The choice is kept** (`MarkedWord`, synced, in the archive's `marked_words`): the Styles popover leads with it where a matching word is selected later in that book; Meanings… lists each with how many are highlighted, Highlight the rest and Stop offering, which keeps every highlight.
- **No marker is drawn on unhighlighted places:** the page draws highlights as text attributes only.
- **Observe first** is a mode: while a guided study's steps before its first tool step run, the column's commentaries, Every source on this verse and Verse by verse show one line and **Show anyway** (that study, in memory). Cross references, Words, Context and his vault stay. Commentary lines in the margin (Glosses) are not held back yet (cut from this lane); the front door's glosses tip hides while observing. No Reader options switch (Read fresh already is that mode).
- **Claude:** ops `highlightEveryOccurrence` and `highlightThroughBook`; the `meanings` read lists kept words.
- **Names:** "highlight", never "mark", in the UI (the glossary's rule); never "key word".
