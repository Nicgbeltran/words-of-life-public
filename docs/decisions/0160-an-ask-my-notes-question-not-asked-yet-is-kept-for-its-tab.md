# 160. An Ask my notes question not asked yet is kept for its tab (lane ask-unfinished-question) (2026-10-29)

Status: In force. Area: Labs (Ask my notes). Lane: docs/lanes/ask-unfinished-question.md (item W2-06 of the
next-wave list). Amends 91 (Ask my notes). Number taken on the branch; the merger renumbers it as needed.

The author, 2026-10-29 (DECISIONS.md entry 11): a draft file per tab, not synced versions. Reviewed before code
by Claude's ux-integrator and data-safety-reviewer. No model change.

- **Kept as it's typed.** The question in Ask my notes' field goes into a small file for that window and tab
  (`StudyDrafts.ask`, beside the Topic Guide's unsaved study), written whole on every change. Closing the tab,
  applying a layout or the iPad's window going away leaves it there.
- **Back when it opens again.** Ask My Notes in that window, with nothing typed and nothing asked, puts the
  question back in the field.
- **Gone once asked.** An answer to the question in the field removes the file, and so does emptying the
  field; a failed ask keeps it (the question stays, with Try again). Nothing of a question is kept once asked.
- **Known limit.** It's this device's and this window's only: a question begun on the Mac doesn't continue on
  the iPad (that was the synced choice, not taken). It never goes to preferences or the study (a source guard).
