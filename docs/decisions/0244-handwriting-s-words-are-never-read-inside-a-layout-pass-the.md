# 244. Handwriting's words are never read inside a layout pass: the last read stands in until a paced check (2026-12-05)

Status: In force. Area: Look, layout and first use. Shipped in 0.169.0 (240). Lane ipad-freezes
(docs/lanes/ipad-freezes.md); the incident: docs/reliability/the-ipads-3-s-and-8-s-stalls-2026-12-05.md. Tests:
`MentionsSpeedTests`, `LaunchHoldTests`, the source guards in `IPadFreezesSourceTests` (tests/test_native_source.py).

Testers: The iPad no longer freezes for seconds at a time on pages with mentions.

The author, 2026-12-05: the iPad was slow "opening up things" the day before. Its timing log for 2026-12-04 had 21
stalls of about 3 s and about 8 s under `mentions` (109 s) while he wrote: every note's handwriting read again on
the main thread inside the chapter's layout, after every change that followed a saved stroke.

- **A question asked once per note never fetches the study.** `StudyActions.noteHandwritingMoved` asks the note's
  own revisions whether any named an old drawing before it fetches every writing piece. Same answers; the order is
  the fix (1,930 ms to 37 ms on a copy of his study).
- **Handwriting's words are never read inside a layout pass after the launch.** When a change drops the kept words,
  `noteMentions()` goes on with the words as last read (`holdDroppedWords`, the launch's `mentionWords` stand-in) and
  `settleMentionWords` reads them again 1.5 s later, only notes with handwriting, a note a step of the main thread,
  each leaf worked out on a worker. Every reader of the mentions follows `mentionWordsSettled`, which moves only if a
  note turns out to name other verses.
- **What that costs him:** what the handwriting on a page names is 3 to 5 s behind after writing is added or arrives
  (a verse just pasted on a handwritten page doesn't yet count, one just taken off still does), where it used to
  count at once, after the stall. Typed words are never behind. Nothing is written from the stand-in, and a note's
  own words in search, the archive, exports and Claude's reads never come from it.
- **Every study-wide read names itself in the timing log**: `writing pieces`, `handwriting words`, `questions`, and
  `handwriting index` on the inventory's build, which now goes a stage at a time after a change.

Not decided here: the stall of a fixed 6.1–6.9 s with no named work (15 that day) has no cause yet. The new names
are there to catch it; if the next logs show it still unnamed, the next step is a sampler of the main thread's
stack for stalls of 1 s or more.

What would change it: a reader of the mentions that must be right in the same turn as a save (then that reader asks
`drawingWords` for its one note, never the stand-in); or the check itself showing as stalls in the log (`mentions`
steps of 0.1 s or more), in which case it reads fewer notes a step or waits for the pen to lift.
