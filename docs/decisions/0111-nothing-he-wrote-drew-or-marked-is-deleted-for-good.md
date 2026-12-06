# 111. Nothing he wrote, drew or marked is deleted for good (2026-10-17)

Status: In force. Area: Foundations: storage, sync and safety.

AGENTS.md and docs/claude-ops.md said "nothing can be deleted for good", but the code deletes some
records outright (found drafting ARCHITECTURE.md, 2026-10-17). The author chose what the rule covers.

**The rule.** Nothing the author wrote, drew or marked is ever deleted for good by the app or by
Claude: notes and their revisions, highlights and other marks (underlines, loops, brackets), ink on
the Bible, page writing and its earlier versions, drawings, prayers and their history, sermons he
heard, and the introductions he writes for notebooks and tags. Taking one away tombstones it, and
Restore (or Undo) brings it back, on every device.

**What may still be deleted outright.** Records that are settings, not writing: bookmarks, saved
filters, highlight styles, reading places, recent passages. And what the author himself chooses to
delete for good from the Trash; that is his act, never the app's on its own or Claude's. No Claude
op deletes for good, of either kind.

**Where the code doesn't follow it yet** (the task tracker, Words of Life):
- A highlight taken off is deleted; only an undo snapshot stays, for the session
  (Highlights.swift:102-272). It should become a tombstone. That is Notes and Ink work, so it
  waits its turn behind the notes rewrite's lanes.
- ~~Page writing's earlier versions beyond `PageWritings.earlierKept` are pruned
  (PageWriting.swift:692-700).~~ Closed by lane ni-fixes (W1-01, 2026-10-22), ahead of N2: every
  earlier version is kept and goes out in `page_writing.earlier`. Until every device runs a build
  with it, an older build still prunes when it erases (CloudKit carries its deletes), so it
  reaches the Mac, the iPad and the iPhone in one release. Versions already pruned can't come
  back except from a backup made before (`PageWritings.importEarlier`). Each version is a whole
  copy of the drawing; N2's add-never-edit pieces are the answer to that growth, never pruning.
- Daily.swift:511 and UnfinishedWork.swift:310 delete records; check whether either holds his
  writing.

The data-safety reviewer's checklist (`.claude/agents/data-safety-reviewer.md`, item 1) checks every
plan and branch against this rule.
