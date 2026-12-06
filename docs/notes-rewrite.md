# Notes, rewritten: one place for every stroke (design, chosen 2026-10-17)

Status: **chosen, not built.** the author picked this on 2026-10-17 from the design canvas
(link withheld) (Round 2), with the line
**Way 3 · S-c · K-c · L-a · F-b · V-b**. It replaces the note layer of decision 95 (Written on
the Page): the note strip, "Writing into", the facing page and the separate margin, room and
Bible-ink canvases. Decision numbers are taken by each lane when it lands (AGENTS.md).

Research behind it (private, in `.local/research/reports/`): *Book writing tools and iPad apps*
(how book, ink and annotation tools keep long writing) and *Organizing Claude for Words of Life*
(how to build it without repeating today's bugs).

## Why

- **Six places to write and a hidden switch.** Ink on the words, the margin lane, room under a
  verse, the facing page, the drawing box and typed notes each have their own canvas and save.
  "Writing into" quietly filed every mark into the last note opened: the Jonah 2:1–2 note took
  12 marks from Ephesians, 1 Peter and John over two days.
- **Lag.** Every ink, room or margin save bumps the study's revision, and the reader rebuilds and
  re-lays out the whole chapter (the task tracker `wol-1017-chapter-rebuild-on-save`).
- **Data loss between canvases.** Writing saved at x 0 for four releases, lost on a page turn,
  overwritten by a second canvas, duplicated by a merge (docs/ipad-reliability.md).
- **Ten years.** His views will change, his highlights are mostly colour only (112 of 155), his
  cross references live only in handwriting (`passage_links` has 0 rows), and earlier writing was
  pruned after 90 days (no longer, since lane ni-fixes).

## The five foundations (no visible feature lands before these)

1. **Laid out one verse at a time.** The chapter is a stack of verse blocks, each laid out once
   for the page's width. Opening space changes one gap; the blocks below slide. A save touches one
   block and redraws only it. The chapter is never laid out again because of writing.
   *Check:* a Time Profiler trace before and after; a test that a save doesn't rebuild the
   chapter's layout.
2. **One page, one pen, layers.** One PencilKit canvas the size of the screen, over text, margin
   and leaves, moving with the scroll. Ink on the words, margin writing, gap writing and leaf
   writing are layers of it. The eraser can take one layer or kind only. Saved when the Pencil
   lifts, off the main thread, by stroke id (add or remove), never by rewriting a whole drawing.
3. **Writing belongs where it was written.** Every stroke belongs to a place (verse and word range,
   or a leaf) and records its moment. A sermon or study is an ordered list over those pieces,
   gathered by time; it never owns them. No setting decides where ink goes.
4. **Added, never overwritten.** A change is a new dated row (`revises`, `supersededAt`); a
   removal is a tombstone. Earlier writing is never pruned (it may be compacted). Highlight
   changes keep the old state too.
5. **Three anchors on every mark:** verse and word offsets, the quote with about 32 characters
   either side, and the source text's hash. Marks that can't be placed after a text correction wait
   on an "Unanchored marks" shelf; none moves silently.

CloudKit is still in its Development environment, so the model can change freely now; once
promoted it can only grow. Settle foundations 3–5 in the model first.

## What the author sees

- **(Amended 2026-11-03, decision 184: he went back to the drawing box, in a tab, with every tool. The scroll below is retired from sight.) Way 3 · Sermon now, then the Bible.** One tap on **Sermon now** opens a scroll (full screen on
  the iPhone; a tab where he is on the Mac and, since decision 181 by his word of 2026-11-02, the iPad)
  for the lap: the passage printed at the top, the date and start time in the header. **Go to**
  ("rom 8 28") drops the verse where he's writing. Ink on a printed verse is ink on that verse.
  **Done** returns to the Bible: the writing appears as a *Sermon* leaf after the verse it began
  at, with a matching tab at every verse it touched. The scroll stays, by date, and opens from any
  tab. Studying (Mac or iPad) happens on the Bible page with leaves.
- **Leaves.** A leaf is a blank page glued in after a verse, as wide as the Bible and as long as he
  writes; it holds handwriting and verse cards from anywhere, folds to one line, and opens full
  screen. Leaves open only between verses and never rewrap a verse's lines (the Kindle Scribe
  lesson).
  **Amended 2026-12-05, decision 245:** on the Mac and iPad a leaf he writes on opens as its own tab,
  as a sermon's page does; full screen is the iPhone's.
- **S-c · Making space.** Writing in the thin gap under a verse opens space two lines ahead of the
  Pencil; empty space closes again. Two fingers spread between verses stays as the deliberate way.
  **Retired at the author's word on 2026-11-30** (lane bible-space): space on the Bible opens only when
  he adds it with Space to write; writing never opens or grows it.
- **K-c · A key of meanings.** The highlighter offers meanings (Holy, Sin, Christ, Promise, and
  his own), each in its colour, plus "Just colour". A meaning keeps its dates, so renaming it never
  changes what older marks said. A one-time review asks what each existing colour meant.
  Searchable: `highlight: Holy`.
- **L-a · Written references become links.** A faint dotted line appears under a reference read
  in his ink ("Lev 11:44"). One tap links the two verses; both then show it, his links before the
  app's cross references. Nothing is linked without him.
- **F-b · Finding handwriting.** One search page across all years, newest first, filtered by
  margins, leaves and sermons; a result opens the page with the words glowing. N6 reads each visible place together with Vision and attributes its lines to N2 element ids. The
  per-device index can be rebuilt; PencilKit 27's recognizer is left out because it cannot attribute lines.
- **V-b · Changing his mind.** Only the newest note shows; a small ↺ beside it opens earlier
  versions, dated, with Compare (added ink glows, removed ink ghosts) and Bring back.
- **Ten-year views.** "Read fresh" hides everything of his; "Show my Bible as in <year>"; each
  verse's story lists everything marked, written, linked and preached there, newest first.

## Retired

The note strip, "Writing into" and its per-window setting, the facing page, the separate margin
lane, room and section canvases, the Bible-ink sheet as its own canvas, delayed saves, and the
pruning in `PageWritings.earlierKept` (retired early, by lane ni-fixes on 2026-10-22: every earlier
version is kept now, a whole copy each, until N2's pieces). Existing writing moves over unchanged: ScriptureInk and
PageWriting become pieces at their verses; handwritten notes become leaves at their verse.

## The kept-versions convention (W2-06 and N5 follow it)

From lane N2 (docs/lanes/n2-writing-pieces.md, decision 162).

It changes one detail of the chosen design: foundation 4 names `revises` and
`supersededAt`; this stores no `supersededAt` and works out what is current from the rows, since a
stored flag is a field two devices can disagree about (question 5).

1. **What he writes is added, never edited.** A change is a new immutable row that names what it
   came from: `baseUID`, plus `mergeUIDsJSON` when it settles two heads (the prayer records' names,
   PrayerSchemaRecords.swift; `NoteRevision`'s `parentUID`/`merges` is the same shape, and
   `StudyActions.heads` finds its heads). The heads are the versions no other version names; the one
   shown is the newest by `createdAt`, then `uid`. Fetch predicates are written on concrete models,
   never generic over a protocol (the Release-only `#Predicate` crash).
2. **A removal is a row too**: a version with `removed` true, or a `WritingChange` "remove". Bringing
   back is another row. Nothing is deleted for good (decision 111).
3. **Two heads are both kept.** The newest shows; the other is never dropped, the next change names
   both, and until N7's versions view it is listed where the thing is ("Also written on iPad, 4 Nov"
   beside a note's words; `wol` lists every head).
4. **The identity-row pattern.** Where a fast current row is needed (`Mark`), it is a cache of the
   newest head: rebuilt from the heads after every CloudKit import and every archive import, and
   never trusted over them. The row keeps the hash of the snapshot it was built from (`builtFrom`).
   A row whose fields differ from that hash was changed by a build that doesn't know the versions (or
   field-merged by CloudKit with such a change) and is **adopted** first: its state becomes a version
   (`adopted`) whose `uid` is a hash of the mark's uid and the snapshot, dated the row's `updatedAt`,
   naming every head it saw (base plus merges), so two devices adopting the same change make one
   version. Clocks decide nothing here. A row without `builtFrom` (made before N2, or whose versions
   haven't arrived) is never adopted; it gets a first version only if it has none once versions have
   synced, by the same content-addressed rule. A delete is adopted only from persistent history (a
   `Mark` delete in a transaction from the CloudKit import, its `uid` kept with
   `.preserveValueOnDeletion`): it becomes a `removed` version, and no row is put back (a removed mark
   needs no row; the archive writes it from its versions). A row that hasn't arrived yet is never
   read as a delete.
5. **Keep-lists and settings may tombstone in place** (`removedAt` set and cleared, as notebooks,
   tags and filings do): things he chose (My words, a plan's skipped days), not words he wrote.
   Duplicate rows of one fixed `uid` are read as one with a stated, same-everywhere tie-break, and the
   export writes one row per `uid`.
6. **A pointer names an identity, never a version.** A record that refers to a versioned thing
   stores the thing's `uid`; what it was at a moment is the version in force then (newest `createdAt`
   at or before it). N5: a mark's snapshot names its meaning's `meaningUID`, and what that meaning was
   called when marked is its version in force at the mark version's date.
7. **Every family reaches the archive** with its removed rows and every version, `wol` and MCP read
   it, and `ClaudeOps` has its add, revise, remove and restore ops; none deletes.

W2-06 (an unfinished Ask my notes question): its words are a version family under rules 1–3, shown
on reopening Ask my notes, with any second head beside it under rule 3.

## Build order

One lane at a time on Notes and Ink until the save layer is unified. Each lane starts from a
one-page pitch (problem, appetite, what it adds, **what it retires**, objects and screens touched),
gets a Codex review of its written data-safety plan before code, and lands only with tests that
fail on the old code first. Every lane builds for the Mac and the iPad.

| Lane | Delivers | Proves it with |
|---|---|---|
| N1 | Foundations 1–2: verse blocks, one layered canvas, save on lift | Profiler before/after; existing ink and room UI tests; a test that a save doesn't relayout |
| N2 | Foundations 3–5: piece model, add-never-edit, three anchors, migration of ScriptureInk and PageWriting (the earlier versions, all kept since lane ni-fixes, replayed as removals; notes' drawings deferred to N3). Built: decision 162 | Round-trip and property tests (export → restore is identity; merges never lose or resurrect a stroke); migration run on a copy of the real study |
| N3 | Leaves and S-c making space | XCUITests at wide and narrow widths, both orientations, 1 MB Release stack |
| N4 | Way 3: Sermon now scroll, Go to, Done → leaves and tabs | UI test from tap to tabs; nothing written lands anywhere but its place |
| N5 | K-c key of meanings and the colour review | Renaming a meaning leaves old marks' meaning intact |
| N6 | L-a links and F-b handwriting search | Vision on supported OS versions; visible place reads and N2 element ids, no PencilKit recognizer dependency |
| N7 | V-b versions, Read fresh, as-of-a-year, verse story | Views are filters on dates; nothing copied |

## Not verified yet

- PencilKit 27's stable stroke IDs surviving `dataRepresentation()` and CloudKit, and which
  iPadOS the iPad runs.
- How CloudKit settles two devices editing one record (no Apple document says). Foundation 4
  avoids depending on it.
- Real Apple Pencil latency and palm rejection on the new single canvas.
