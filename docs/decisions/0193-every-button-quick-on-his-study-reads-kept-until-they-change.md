# 193. Every button quick on his study: reads kept until they change, the archive off the main actor (2026-11-06)

Status: In force. Shipped in 0.137.0 (181), bbdaeb2, 2026-11-06. Area: Look, layout and first use.

The author, 2026-11-05: "make this app super duper sleek, no slowness anywhere for any button. Do a massive
audit, keeping in mind what is being pushed out from other chats and do not stop until all slowness is
removed on the most recent push the other chats make. do all in claude."

**Decision.** A read of the study or the library is made once and kept until what it reads changes;
nothing that holds the main actor for longer than a frame runs on it after a tap. In particular:

- The Mac's archive for Claude copies the writing's rows off the models and builds, sorts and
  serializes them on a worker (`WritingArchive.Capture`, `rows(from:iso:)`), waits for a pause in his
  input (never with the drawing box open, a minute at most), is written at quit, and makes the day's
  first backup from its own snapshot. Before: 1.4–2.3 s of the main actor a second after every change,
  and again every minute of use, and a second whole pass of the study for the day's copy.
- The page's rooms and sections are keyed on the writing and their own records, the leaves on their
  own key; a highlight or a note's save rebuilds neither. A leaf's own save patches the writing caches
  (`LeafMigrationCache.announce`/`patch`) instead of dropping them; every kept read of the study follows
  every save in any context (`LeafMigrationCache.saves`), so nothing kept is ever served after a removal,
  a restore or an arrival.
- Only a note holding a prayer line (before or after), a merged head, or a dropped drawing reference is
  a prayer change; the prayer screens key on the prayer revision; one read of the prayer graph serves the
  screens and the surface.
- Reference data is read once per chapter, entry, word or file (`OpenLibraryMemo`, `CommentTextMemo`,
  `KeptReaders`, the lexicon index), the word study's queries range the index (`strongMatch`), and Every
  work, Everything, the catalog, pictures and the vault's documents are built on workers.
- A PencilKit page's strokes are interpolated once (`LoadedStrokes`), the sermon page's save is decided
  off the main actor from the snapshot it saves, a stroke in a room reads its place once, the room's
  preview lays the chapter out at most every 0.15 s, and selecting verses hands the gloss column its
  selection.
- The notes' editor, All notes' search, the cards' previews, Today's summary, the sidebar, the menu
  bar's validation and the sermon cards each read once per change.

**Measured** (docs/lanes/speed-audit.md): on the Mac at a low load, a highlight 2.2 s → 0.5 s, a second
one 3.1 s → 0.5 s, opening Today 14.6 s → 4.1 s then lower, a new typed note 10.3 s → 0.2 s; on the iPad
simulator a highlight 2.0 s → 0.9 s, a verse tap 1.1 s → 0.5 s, opening Search 3.2 s → 0.7 s.

**Checks.** `SpeedAuditTests`, `SpeedAuditNotesTests`, `SpeedAuditLibraryTests`, `SpeedAuditDTests`
count each loop; `SpeedTourUITests` and `tools/speed-tour-mac.sh` time every button on a copy of his
study; the gate's `SpeedUITests` limits stand (decision 185). Data-safety reviews: two rounds (Claude).

**Follow-up (lane speed-audit-2, 2026-11-06).** The Mac tour on main's head, with its attribution fixed
(a stall belongs to the step whose mark it holds), still had a typed note's save at 9.5–10.6 s: every
Note or NoteRevision save dropped the kept reads of the writing. A save of plain notes (no change of a
note's trash state against the kept reading, no deletion, no revision naming a drawing or a leaf or of a
note the index tracks) now keeps them, and the arrivals check expects its rows and compares the trashed
notes themselves; the review queue's order is hashed once per card; the Trash is read once per change. Shipped in
0.138.0 (183), 2026-11-06: the save 9.5–10.6 s → 3.1 s on the same copy (docs/verification/speed-audit-2.md).

**Follow-up 2 (lane speed-audit-3, 2026-11-06/07).** The four Mac buttons still freezing: each kept read
follows the saves of the entities it reads (`AppModel.stamp(of:)`, `LeafMigrationCache.savesByEntity`),
not every save, so a highlight or a reading place no longer drops Today's questions, the mark vocabulary,
Prayer's hand-card data or the Library's reading state; those reads are made again in a quiet moment
after a change (five seconds, idle, never while a page is written on, never under XCTest); the question
scan fetches each leaf once; Today's columns keep the cards' heights per width; a card's and a question's
picture of its page is painted once on a worker (`PreviewPictures`); the inventory's build and the place
and sermon-visit saves wait for a pause, and the Mac's quit writes a waiting place. Shipped in 0.140.0
(185): on the Mac alone Today 2.9 → 1.2 s, All notes 0.75 → 0.60 s, the Library tab 2.4 → 1.8 s (0.7 s
alone after launch: the visible covers' own SwiftUI building, logged), the sermon box 0.72 → 0.53 s
(docs/verification/speed-audit-3.md).
The save fell to 3.1 s (the archive, Today's summary and the questions, still per change). What is left
on the Mac (the Library tab 2–6.5 s, Today 1.6–5 s, the sermon box 1.6 s, All notes 2.5 s) is SwiftUI
display-list and toolbar-preference work with no app frames, logged for a lane of its own.

**Follow-up 3 (lane speed-audit-4, 2026-11-07).** The Mac Library tab keeps its pushed pages itself
(`AppModel.libraryStack`, every page beneath kept alive, unseen and disabled, so Back returns to it as it
was; `PushLink` is SwiftUI's `NavigationLink` everywhere else, the iPad and iPhone included): SwiftUI's
navigation stack was half of the tab's open. After a change of the writing alone, Today's questions, the
related index, the sermon marks' visible set and a shown search's inventory are served as kept until
the quiet moment; the search's own answers (a correction, a reference choice) read fresh. Shipped in
0.141.0 (186): the Library tab's longest freeze 4.4 → 1.1 s, Open note 1.06 → 0.48 s, the sermon box
6.2 → 3.9 s on a copy of his study (docs/verification/speed-audit-4.md).

**Follow-up 4 (lane speed-audit-5, 2026-11-07).** A page's own patched save clears what's worked out
across places (lane 4's sermon-marks set, which it had kept); each handwritten question's region is kept
with the leaf cache; a brand-new sermon's own save keeps the cache (announced by `startSermon`, matched
by its saved row), and the Sermon button's sermon begins in that save, so its box opens without
replaying the study's writing; the archive waits for 8 s without input. Shipped in 0.142.0 (187): the
sermon box 0.85 → 0.52 s, Save 0.64 → 0.51 s on a copy of his study; every toured step under a second
(docs/verification/speed-audit-5.md).

**Follow-up 5 (lane speed-audit-6, 2026-11-07).** The sermon marks take a sermon leaf's place from its main
passage, not from the chapter's source parsed per piece, and keep their shown pieces with the leaf cache;
the chapter's notes are kept until a note is saved; undo's button counts; the Sermon button restarts a
reused untouched sermon only when it began it. Shipped in 0.143.0 (188) (docs/verification/speed-audit-6.md).
The Mac runs 3–4× slower right after a release gate (swap left full by its simulators), whatever the
code: tours compare builds only on a settled Mac.

**Follow-up 6 (lane speed-audit-7, 2026-11-08).** The archive's snapshot after a change reads in steps
with the main actor let go between them (`snapshotPaced`): the writing's rows, their copies in chunks and
five sections that read on their own, then the rest of the body at once with them; any save, store change
notice or unsaved change between steps starts it over, a missing writing file reads at once (which refuses
it), and the archive is the at-once archive field by field. Its longest hold on a copy of his study 0.14 s,
where at once was 0.44–0.51 s; in the tour the highlights 0.46 → 0.2 s, Today 1.85 → 0.65 s, Save 1.87 →
1.09 s. Shipped in 0.144.0 (189) (docs/verification/speed-audit-7.md). This settles most of what
`wol-1106-archive-sqlite-worker` was for; a worker read stays possible for the 0.14 s left.

**Follow-up 7 (lane speed-audit-8, 2026-11-08).** A page a tile keeps built behind its front waits with its
reads (`frontTask`): it holds the id it last ran with while hidden and runs once when it comes forward.
Thirteen tasks on Today, the question lists and the Prayer tab use it. The Mac tour's steps now count as
input in debug builds, so the warm-up and the archive wait in the tour as they do for his clicks.
Shipped in 0.145.0 (190): Save 1.63–1.74 → 0.93–1.33 s in the realistic tour after a gate
(docs/verification/speed-audit-8.md). What's left is SwiftUI's own building of big views (All notes'
cards, Today's columns, the sermon box), which a change to how they look would cut: the author's call.

**Follow-up 8 (lane speed-audit-9, 2026-11-08).** Today's question lists prepare the leaves their handwritten
questions are on one leaf a step before the scan (a cancelled run never scans in one block); the word
study popup's room is a model value, not a root preference. Shipped in 0.146.0 (191): Today's worst first
open 5.0 → 2.2 s, and All notes, Save and the sermon box find the leaves prepared
(docs/verification/speed-audit-9.md). The leaves' pages from a cold cache: 3.1 s on his study (the move
index 0.6 s, the median leaf 0.04 s); a pass over them before his first five-second pause would land on the
gate's timed checks, so it stays with the quiet moment.

**Follow-up 9 (lane speed-audit-11, 2026-11-08).** The rule's study-wide inputs (every piece as the rule reads
it, each element's owners, the erases outside a note) are worked out once per reading and kept with it, patched
with a page's own writing and dropped with the reading, not again for each leaf. Every leaf's cold build on his
study 3.16 → 2.18 s, the median leaf 0.036 → 0.018 s; All notes 2.6–3.1 → 2.0 s in the realistic tour
(docs/verification/speed-audit-11.md). Lane 10 (a card's preview in its own task) measured no gain and wasn't landed.

**Follow-up 10 (lane speed-audit-12, 2026-11-08).** A page hidden behind its tile's front keeps what it last read
(`KeptWhileHidden`) and is drawn from fresh reads in the pass that brings it forward. The sidebar's counts and its count
of missing drawings are read a moment after a change, its sermons stand through a note's save, the drawing box takes the
last mark vocabulary, and the photo library is made on a worker. Save 1.40 → 0.93–1.14 s in the realistic tour
(docs/verification/speed-audit-12.md); coming back to the Bible or Today after a save measured no slower.

**Follow-up 11 (lane speed-audit-13, 2026-11-08).** Today's question lists wait while Today isn't in front, and main-actor work
done in steps goes through `MainSteps` (16 ms between steps): tasks that sleep a moment and wake together run in one drain of the main
queue, so short pauses give the window nothing. A card's first drawing is read in its own step (lane 10's change, which only paid
once the lists stopped running behind it); the editor's first related index is built on a worker; after a launch's first reading the
handwriting inventory waits for a 15-second pause. Today's first open 1.6–2.9 → 0.63 s, All notes 1.4–2.1 → 1.0–1.6 s in the
realistic tour (docs/verification/speed-audit-13.md).

**Follow-up 12 (lane speed-audit-14, 2026-11-08).** The quiet moment's reads and a page's `frontTask`s go through `MainSteps` too, so
a page's tasks don't run as one block. Today's first open: the median of eight 0.75 → 0.55 s, the worst 2.9 → 2.1 s
(docs/verification/speed-audit-14.md).

**Follow-up 13 (lane speed-audit-15, 2026-11-08).** A leaf's shown elements are worked out on a worker and strokes decoded ahead, the word study's
article is read on a worker, and the handwriting inventory is read in stages. The gate runs at most 4 simulators (the author, 2026-11-08). On a calm Mac every step of the
realistic tour is under 0.6 s except launch; a Mac with its swap full runs about three times slower on some runs, on either build
(docs/verification/speed-audit-15.md).

**Follow-up 14 (lane speed-audit-16, 2026-11-08).** A launch's text-box read, mention words and daily copy no longer hold the main thread in one block. The tour's All notes step now opens All notes
as the sidebar does; before, it drew nothing with the column shut, so follow-up 13's calm-Mac figures and its "Mac's state" reason don't stand. Measured with that fixed, every press is 0.6 s or less, All notes 0.28 s, Save 0.23 s and
the sermon box 0.32 s (medians of four); the first frame after launch is about 2.2 s (docs/verification/speed-audit-16.md).

**Follow-up 15 (lane speed-audit-17, 2026-11-08).** With a Bible to show, the chapter records, the vault check and the writing's move wait for the first frame. Measured from process start to the Bible's text on screen (`first-content`, since `first-frame` is a timer's and can land before the first layout): 2.55 → 1.60 s, the median of eight (docs/verification/speed-audit-17.md).

**Not decided here.** The archive's remaining main-actor part (the fetch of the change rows: a SQLite
read on the worker is the next step), the Mac mouse canvas, the Zoom Window, photos decoded on the
main thread, a `#Index` on the writing's place (needs the Mac target at macOS 15). Logged in the task
tracker. What would change it: a real-iPad timing good enough to replace the simulator's.
