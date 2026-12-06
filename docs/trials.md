# Trials: what was added, and whether he uses it

A feature that lands is on trial, not finished. Until 2026-12 nothing asked afterwards whether a
feature was used, so the app only grew: seven features landed in the first week of December and
not one of them is counted. From 2026-12-08 a feature the author can use or not use lands with three
things: **a counter** (a fixed ID in `FeatureCatalog`, `native/WordsOfLife/Model/FeatureUse.swift`,
counted where he uses it), **a row here**, and **a review date** about 30 days on.

On the review date the counts are read (`scripts/wol usage --since 30d`, or the MCP tool
`feature_use`) and put in front of the author with one question: keep it, change it, or remove it.
His answer goes in Outcome ("kept", "changed, decision N", "removed, decision N"), or the trial
gets a new date and the reason. The choice and the date are his; an agent never fills Outcome or
moves a date without his answer.

What holds it (`tests/test_trials.py`, in the Python suite `land.sh` runs):

- A trial past its date with no Outcome fails the suite, as a Labs setting past its date does
  (docs/labs.md).
- A row landed on or after 2026-12-08 names a counter that exists in `FeatureCatalog`. The rows
  before that say "none yet" until a counter is added.
- A decision dated on or after 2026-12-08 says which it is, on a line of its own:
  `Trial: review by 2027-01-15` with a row here under its number, or `Trial: none (why)` for work
  he can't use or not use (a fix, a speed-up, a tool, a rule). `scripts/decisions.py new` writes
  the line to fill in.

A counter counts that a thing was done, on which kind of device, in which week. It never holds a
passage, a note, a title or a word (decision 112).

| Decision | Feature | Landed | Counter | Review by | Outcome |
|---|---|---|---|---|---|
| 234 | Add a Book: his own PDF, EPUB or text read into a book | 2026-12-01 | none yet | 2027-01-05 | |
| 235 | Read aloud: a Bible or book page read by the voice on the device | 2026-12-01 | none yet | 2027-01-05 | |
| 237 | Zones on the Study board | 2026-12-02 | none yet | 2027-01-05 | |
| 238 | All days: every day of a calendar plan from its row on Today | 2026-12-02 | none yet | 2027-01-05 | |
| 239 | Listen links on BibleProject episodes | 2026-12-02 | none yet | 2027-01-05 | |
| 241 | A full-size margin on each side, one drag away | 2026-12-02 | none yet | 2027-01-05 | |
| 247 | The journal: a page for every day, SWORD and the FASTER check-in | 2026-12-05 | none yet | 2027-01-05 | |
