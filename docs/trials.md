# Trials: what was added, and whether he uses it

A feature that lands is on trial, not finished. Until 2026-12 nothing asked afterwards whether a
feature was used, so the app only grew: seven features landed in the first week of December and
not one of them is counted. From 2026-12-08 a feature the author can use or not use lands with three
things: **a counter** (a fixed ID in `FeatureCatalog`, `native/WordsOfLife/Model/FeatureUse.swift`,
counted where he uses it), **a row here**, and **a review date** about 30 days on.

Most features have no decision: a decision is written only when a choice was made between real
alternatives or a rule changes (docs/decisions/README.md). The trial doesn't depend on one. A
feature's row is under its decision's number when it has one, and otherwise under its lane, written
`lane <name>` as its pitch is named (`lane journal` for docs/lanes/journal.md). Either way the
feature needs its row.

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
- A row under a lane names a pitch that exists, and is held to the same dates, counter and
  Outcome as a row under a decision.
- A decision dated on or after 2026-12-08 says which it is, on a line of its own:
  `Trial: review by 2027-01-15` with a row here under its number, or `Trial: none (why)` for work
  he can't use or not use (a fix, a speed-up, a tool, a rule). `scripts/decisions.py new` writes
  the line to fill in.

A counter counts that a thing was done, on which kind of device, in which week. It never holds a
passage, a note, a title or a word (decision 112).

| Decision or lane | Feature | Landed | Counter | Review by | Outcome |
|---|---|---|---|---|---|
| 234 | Add a Book: his own PDF, EPUB or text read into a book | 2026-12-01 | `ownBook.add` | 2027-01-05 | |
| 235 | Read aloud: a Bible or book page read by the voice on the device | 2026-12-01 | `readAloud.start` | 2027-01-05 | |
| 237 | Zones on the Study board | 2026-12-02 | `board.zone.add` | 2027-01-05 | |
| 238 | All days: every day of a calendar plan from its row on Today | 2026-12-02 | `plan.allDays` | 2027-01-05 | |
| 239 | Listen links on BibleProject episodes | 2026-12-02 | `bibleProject.listen` | 2027-01-05 | |
| 241 | A full-size margin on each side, one drag away | 2026-12-02 | `margin.side.open` | 2027-01-05 | |
| 247 | The journal: a page for every day, SWORD and the FASTER check-in | 2026-12-05 | `journal.day.open` | 2027-01-05 | |
| 255 | The iPhone's open tabs in any order he drags them into | 2026-12-05 | `phone.tabs.reorder` | 2027-01-05 | |
| 259 | Everything beside the text: the whole library on the verse as Every Source's third mode, its chips and All N | 2026-12-06 | `everywork.everything` | 2027-01-05 | |
| 260 | FASTER Scale Statistics: figures from the journal's check-ins | 2026-12-06 | none yet | 2027-01-05 | |
| 261 | A tapped photo's Goodnotes handles: corners resize, sides crop, Rotate | 2026-12-06 | `photo.resize`, `photo.cropEdge`, `photo.rotate` | 2027-01-05 | |
| 262 | Pin from the selection bar into the chapter's zone on a Study Board | 2026-12-06 | `board.pin.fromBar` | 2027-01-05 | |
| 262 | A tap or a small drag in Set Up Zones makes a zone of the least size | 2026-12-06 | `board.zone.tap` | 2027-01-05 | |
| 263 | Commentary templates: every work in his order, dragged in Every source, several named orders | 2026-12-07 | `everywork.drag`, `everywork.template` | 2027-01-06 | |
| 264 | A Study Board card's corner grip sizes it, text and all, and it stays that size | 2026-12-08 | `board.card.sized` | 2027-01-07 | |
| lane everything-blurbs | A few lines of each work in Everything, a tap opening it there (a commentary's line too, lane Everything commentary card) | 2026-12-08 | `everything.blurb.open` | 2027-01-07 | |
| lane board-add-verses | The Study board's Pin field: verses typed or Scribbled pin as cards, landing where he last tapped the board | 2026-12-08 | `board.pin.typed`, `board.placed.atTap` | 2027-01-07 | |
| 265 | With the Pen on, a finger moves a Study Board card (and sizes it by its corner grip, counted as `board.card.sized`) | 2026-12-10 | `board.card.moved.pen` | 2027-01-09 | |
| lane board-text-boxes | A text card typed on the Study Board (double-click, or Text Card): Markdown, sized by its sides, no title needed | 2026-12-15 | `board.textcard.made` | 2027-01-14 | |

The counters for 234 to 247 came in 0.174.0 (246), landed 2026-12-06 (lane trial-counters), so they count only from the day
that build is on his devices; read their numbers on the review date with that in mind.
