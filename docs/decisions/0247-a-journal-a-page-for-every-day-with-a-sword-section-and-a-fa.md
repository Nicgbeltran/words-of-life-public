# 247. A journal: a page for every day, with a SWORD section and a FASTER Scale check-in (2026-12-05)

Status: In force. Area: Notes, ink and writing. Lane journal (docs/lanes/journal.md). Shipped in 0.170.0. Tests:
`JournalDaysTests`, `JournalSpeedTests`, `JournalBoxTests`, `JournalPageTests`, `ClaudeOpsJournalTests`,
`JournalUITests`, tests/test_journal.py, `JournalSourceTests` in tests/test_native_source.py.

The author, 2026-12-02: "Build a daily journal section into the app where 1. A new journal entry comes every single day
2. The enry is an empty whiteboard (like a sermon page) but starts a bit bigger and I can use it like I would a sermon,
same tools and such such as adding verses,etc … the app MUST be blazing fast". Then the SWORD drill "as part of the
template" (Scripture, Wait, Observe, Request, Dedicate), "a sword SECTION only and … a larger whiteboard for more
thoughts as the day goes on", and "add one faster scale to journal, template is in my obsidian".

- **A journal day is a sermon's record whose uid is the day**, `journal-<yyyy-MM-dd>` (`JournalDays`). No model and
  no attribute of its own: the sermon's drawing box, leaf, pieces, cited passages, marks, recovery and archive hold it
  unchanged, and CloudKit's schema doesn't change. Two devices that each start a day before they sync make the same
  record, the same leaf and the same first page, and every reader takes one winner among copies of one uid
  (`JournalDays.resolved`, in Swift, the export and Python).
- **It is never a sermon to the rest of the app.** `JournalDays.isJournal` is the one test, asked at every door:
  `sermons()` leaves journal days out in the fetch, a day is never "the sermon you're in", has no main passage (which
  is what puts a sermon's page on a chapter), and Claude's sermon ops refuse one. Its box shows the day where a sermon
  shows speaker, title and passage, with no End sermon and no microphone.
- **The page** starts 1900 × 6000, twice a new sermon page, and grows by itself. Printed on it: the five SWORD headings
  on its top half, 600 units apart from 160 down (clear of the box's floating tools), and under them, on his own
  edition, the FASTER Scale check-in from his Obsidian daily note template (seven stages, then Today's Summary's three
  lines). Each printed line is a small unlocked text box with an id from its place, kept in one piece, so two devices
  print each once. No panel behind them: a text box takes every tap on it.
- **A dropdown beside each FASTER stage opens its behaviours** (amended 2026-12-05; the author, shown the built page
  beside one with the lists printed: "do B redesign with a dropdown to see the symptoms, so it can open up to see
  it"). A count and a chevron after the stage's words open a list over the page, to read. It is a layer over the
  page, never on it: nothing saved, exported or searched, and nothing moved. Apple Pencil writes through a
  button (a finger's tap opens it), so nothing is in the way of writing beside a stage. The lists are a published work's, so
  the code and Git hold none of their words; they come from `faster-scale.json` among the reference files, written
  from his own daily note template by `scripts/faster_scale.py`. No file, no dropdowns.
- **A tap on a behaviour in the list adds it to the page** (amended 2026-12-05; the author: "build it as drawn, tap to
  add"). It lands under its stage as a plain text box of his, in rows that keep clear of what is written there; the
  list stays open and ticks what is under its stage. From then on it is his writing: saved, searched, moved by the
  lasso, taken off with Undo. The list never takes anything off the page, nothing on the page moves for one, and
  when the stage's room has no clear place left nothing is added and the list says so: it never lands on his
  writing.
- **A verse lands under Scripture** as a folded card while that spot is empty, then under his own latest writing. A
  page reopens at its latest writing. The journal's day turns at 3 a.m.
- **Speed**: the journal's pieces are out of every study-wide read (the leaf index, the launch reading, the sermon
  marks, the warm reads), a day's page is read from its own rows, and a save takes only the new strokes (the study
  board's quick save, never from a recovered box).
- **Where**: Journal, a row after Notes in the sidebar (and the iPhone's Browse); one line under Today's date; Today's
  Journal, ⌥⌘J. The Journal page lists the days written, newest first, with a month grid (a week's strip when narrow)
  and In Trash at its foot. `wol journal` and the `journal` MCP tool read it.

Shipped with two limits he chose (2026-12-02), each with a task: handwriting search holds the newest 31 journal days
(`wol-1202-journal-search-all-days`), and a day's page has no Earlier Versions (`wol-1202-journal-earlier-versions`).

What would change it: a journal that needs a field a sermon's record hasn't (then its own model, and every site that
asks `isJournal` is where it would branch); the piece table needing an index (a read of one day's rows scans it in
SQLite; unmeasured at years of days); the day turning at another hour (only `JournalDays.today(now:)` changes, the
uids stay).
