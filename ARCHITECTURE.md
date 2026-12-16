# Architecture

Where things are in Words of Life and what has to stay true. It points to the docs that say more
and doesn't repeat them. The objects and their names are in [docs/objects.md](docs/objects.md)
and [docs/glossary.md](docs/glossary.md); which files hold each feature, in
[docs/code-map.md](docs/code-map.md).

## Bird's-eye view

Words of Life is the author's private Bible study app. The study text is NASB95.

- **The native app is the product** (`native/`): SwiftUI and SwiftData, made by XcodeGen from
  `native/project.yml` into two apps, `WordsOfLifeMac` and `WordsOfLife` (iPad and iPhone). The
  Mac comes first, the iPad keeps step with it (AGENTS.md), the iPhone gets what fits a phone.
- **The study** is everything the author makes: notes, highlights, ink, sermons, prayers, plans. Each
  device keeps it in a SwiftData store, and CloudKit's private database syncs it.
- **Python** (`server/`, `scripts/`) builds the reference data, the `*.sqlite3` files the app reads,
  from `~/Downloads/Words of Life data` and the Obsidian vault. It also gives Claude its tools:
  `scripts/wol` ([docs/cli.md](docs/cli.md)) and the MCP server `scripts/wol-mcp`.
- **The web app** (`src/`, `server/app.py`) serves http://127.0.0.1:4317. Its browser UI is retired
  (2026-10-28): no features or fixes. Its server still builds the vault and meaning data the Mac
  app reads.

```
~/Downloads/Words of Life data ─┐
Obsidian vault (read only) ─────┴─▶ Python builders ─▶ reference *.sqlite3 (data home on the Mac)
                                                          │ read in place      │ ReferenceSync,
                                                          ▼                    ▼ iCloud Drive
                                                       Mac app ◀─ CloudKit ─▶ iPad, iPhone
                                    Native/Archive/study.json │ ▲ Native/Ops, Native/Inbox
                                                          ▼   │
                                              wol, MCP (server/native.py, ops.py) ◀── Claude
```

## The native app, layer by layer

| Layer | Where | What it does |
|---|---|---|
| App and windows | `WordsOfLifeApp.swift`, `App/StudyWindows.swift`, `App/StudyCommands.swift` | Opens the store and the library, imports Scripture, starts the watchers. Each window has its own `AppModel`. The menu bar's Go, Study and View menus. |
| View model | `App/AppModel.swift` and the rest of `App/` | Per window: the passage, the selection, the note in the editor, the drawing box, the panels. `StudyPulse` is what the windows share; a change bumps its `revision` and every window redraws. |
| Views | `Views/` (both platforms), `iOS/` (the PencilKit canvases), `Mac/` (the mouse canvas) | The screens. |
| The study | `Model/Models.swift`, `StudySchema.models` | The `@Model` classes, including weekly `FeatureUse` tallies, all synced. |
| Changing the study | `Model/StudyActions.swift` and its extensions in `Model/` (`Highlights`, `Organizing`, `PageWriting`, `ScriptureInk`, `SermonRecord`, `PrayerActions`, `PrayerSchemaAPI`, …) | Checks each change, saves it, logs a `HistoryEvent`. Most writes go here. The importers, ClaudeOps' drafts, `App/BookSession.swift`'s reading places and two introduction editors (`OrganizeViews.swift`, `NotesPane.swift`) write the context themselves. |
| Scripture | `Model/Importers.swift` (`ScriptureImport`), `Model/Scripture.swift`, `Model/Library.swift` | Chapter files become `SourceChapter` records (synced, with their SHA-256), and each device builds its own `Library.sqlite` from them (text and FTS5 search): a cache, never synced. |
| Reference data | `Model/ReferenceData.swift`, `OpenLibrary.swift`, `VaultData.swift`, `Books.swift`, `Sermons.swift`, `Meaning.swift`, … | Read in place, read only. On the Mac from `~/Library/Application Support/Words of Life`; on iPad and iPhone from `Documents/Reference`. |
| ReferenceSync | `Model/ReferenceSync.swift` | The Mac sends the reference files to the app's iCloud Drive folder; iPad and iPhone take a new version in at the next launch. |
| Timing log | `Model/TimingLog.swift` | Every shipping build logs stalls and launch times, off the main thread, and copies its file to `Timing/` in the same iCloud Drive folder; the Mac reads them (`wol timing`). Not the study. |
| Claude's ops and drafts | `Model/ClaudeOps*.swift`, `Model/Drafts.swift`, `AppModel.takeOps` and `watchOps` | The Mac app reads ops files from `Native/Ops` and drafts from `Native/Inbox`, checks every op, runs them, writes a report ([docs/claude-ops.md](docs/claude-ops.md)). |
| Archive and backups | `Model/StudyExport.swift`, `Model/Importers.swift` (`WebImport`) | The study as the web app's archive JSON: `Native/Archive/study.json` a second after each change (what `wol` reads), daily copies in `Native/Backups`, Export study…; the import reads archives back. |
| Store and sync | `Model/Store.swift`, `Model/StoreStartup.swift`, `Model/SyncLedger.swift`, `Model/SyncPriority.swift`, `Model/SyncNudge.swift` | Where the store is, whether it syncs, the copy before a schema change, what sync has done, and (his Mac only) a held change sent now. |

The Mac's study is in `~/Library/Application Support/Words of Life/Native` (beside the web app's
data, never inside its store); iPad and iPhone keep theirs in the app's own Application Support.

## Python and the web app

- **Reference builders:** `server/opendata.py` (cross references, word study, people and places),
  `server/library.py` (`library.sqlite3`: commentaries, translations, fathers, dictionaries…),
  `server/vault.py` (`vault.sqlite3`, the vault's Bible study layer only), `server/sermons.py`,
  `server/books.py`, `server/meaning.py` (`meaning.sqlite3`, through Ollama), and others named in
  AGENTS.md › Rules for the data.
- **Claude's side:** `server/cli.py` (`wol`), `server/mcp.py` (the MCP tools), `server/native.py`
  (reads `Native/Archive/study.json`), `server/ops.py` (writes an ops file, opens the installed app,
  waits for the report), `server/drafts.py`.
- **The web app:** `server/app.py` and `server/store.py` (its own study, `study.sqlite3`), `src/`
  (TypeScript, built into `dist/`; retired, left as it is). Start and restart with `scripts/launch.py`.
- **Tests:** `tests/test_*.py` (`tests/*.test.ts` cover the retired browser UI and aren't run); the native tests are XCTest in
  `native/Tests` and XCUITest in `native/UITests` ([docs/verification.md](docs/verification.md)).

## Invariants

Each was checked against the code on 2026-10-17. They are written as what never happens. When a
change makes one false, fix the change, or fix this list in the same commit.

- **No SwiftData relationships and no unique constraints.** Records name each other by `uid`
  (Models.swift:4-6; there is no `@Relationship` or `.unique` in the app). CloudKit's rules,
  decision 5.
- **No note is ever deleted.** Trash sets `deletedAt` (StudyActions.swift:245). Nothing calls
  `delete` on a `Note` or a `NoteRevision`.
- **No revision changes once saved.** An edit adds a `NoteRevision` that names its parent; edits on
  two devices are two heads and both stay (StudyActions.swift:69, 160). A `Drawing` is never changed
  either: an edit saves a new one (Models.swift:322-335).
- **No prayer record is ever deleted.** No `Prayer*.swift` file calls `delete`; removal is a state
  or a date ([docs/prayer-plan.md](docs/prayer-plan.md)).
- **No Claude op deletes a note, a notebook or a tag, or empties the Trash.** `deleteForGood` is
  called only from the Trash list in `Views/OrganizeViews.swift:166,170`, and no `ClaudeOps*.swift`
  file calls `delete`.
- **Reference files never hold the study.** They open read only (`SQLiteReader`,
  ReferenceData.swift:439). The only SQLite file the app writes is `Library.sqlite`, its Scripture
  cache (Library.swift). ReferenceSync sends reference files only.
- **No Scripture is filled in.** A missing verse stays missing and flagged (Scripture.swift:6, 87);
  a synced chapter whose bytes don't match its SHA-256 is refused (Importers.swift:146); an anchor on
  a missing verse is refused (StudyActions.swift:24-31).
- **The Swift app never writes the Obsidian vault or the web app's store.** It reads the vault's
  NASB95 chapter files (Importers.swift:8) and never opens `study.sqlite3`.
- **A QA launch never opens the real study** (lane safety, 2026-10-22; StoreStartup.swift). Only a
  Debug build's `WOL_STORE_DIR` apart from the study's folder opens a scratch study, and it never
  syncs unless `WOL_SYNC=1`. Refused instead, with a blank scratch study in a temporary folder, sync
  off and a notice: a Release build given `WOL_STORE_DIR` (the installed app too), a Debug
  `WOL_STORE_DIR` that is the study's folder, inside it or above it (links followed), and on the Mac
  any copy outside /Applications and ~/Applications without such a store, whatever `WOL_*`
  variables it has (`WOL_GREEN` and `WOL_IPAD` are shell settings, not QA intent). A simulator's
  Debug run without a scratch store keeps sync off. The installed app without `WOL_STORE_DIR`, and
  the release gate's Release launches (sync switches, no store), open their study as before.
- **An owner's identifier is never written outside the identity files.** The team id, bundle ids, iCloud containers, app groups and device ids live in `native/Identity.xcconfig` and, for Swift, `Model/AppIdentity.swift` (docs/identity.md); `tests/test_identity.py` fails on one written anywhere else and when the two disagree.
- **Cross-chapter notes keep a valid first-chapter range.** Their continuation is separate optional data; old readers never receive a reversed `start...end`. Notes without a passage use a separate resource and enter Bible lists only through an explicit attachment.
- **Usage never includes study content.** Fixed catalog cases only, weekly per-device tallies in their own context; duplicate counts take the maximum.
- **The archive is never half-written.** Only a whole export replaces it; if any read fails the last
  good one stays (StudyExport.swift:369-382).
- **A store that won't open is never thrown away.** It is set aside and a new one started
  (Store.swift:69-80), and a build with changed models copies the store to Backups before it
  migrates (Store.swift:102-123).
- **Notes on books and a sermon's own pages never go in the archive's `notes` or `highlights`**
  (StudyExport.swift:67-75): the web app's restore, and so `wol`, would refuse the archive.
- **No iPad or iPhone runs Claude's ops or drafts.** Only the Mac takes them
  (WordsOfLifeApp.swift:66-74).
- **A note Claude writes is never a plain note.** `addNote` makes a draft from the ops file's author,
  model and request and accepts it, so the note's history says Claude wrote it (ClaudeOps.swift:871-882).

The rule is decision 111: nothing the author wrote, drew or marked is deleted for good; settings may be.
Records that are deleted today, so nobody counts on them staying: a highlight taken off (an undo snapshot
stays in `HighlightAction`), a bookmark, a saved filter, a highlight style, a notebook or tag deleted
for good from the Trash, and duplicate `SourceChapter`s (StudyActions.swift:273-378,
Highlights.swift:102-272, Organizing.swift:80-95). The highlight breaks decision 111 and is logged to be
fixed. Page writing's earlier versions are all kept since lane ni-fixes (2026-10-22): `keepEarlier` only
adds (PageWriting.swift), each version a whole Drawing that goes out in `page_writing.earlier`; pruning
(`PageWritings.earlierKept`) was retired ahead of the notes rewrite's N2, whose add-never-edit pieces are
the answer to their growth, never a rule that deletes them (docs/notes-rewrite.md › Retired). A build from
before then still prunes when it erases, until every device runs one after it.

The data rules that are followed by care rather than enforced in one place (a Bible query filters
`resource == "NASB95"`, new models are CloudKit-safe, the MacArthur text stays out of Git) are in
AGENTS.md › Rules for the data.

## Where to read more

- [docs/decisions/](docs/decisions/README.md): every native decision, one file each, grouped by area
  with its status (docs/native-plan.md keeps the plan's goal and phases).
- [docs/architecture.md](docs/architecture.md): the web app's storage and its first decisions.
- [docs/claude-ops.md](docs/claude-ops.md) and [docs/cli.md](docs/cli.md): Claude's writes and reads.
- [docs/ipad-reliability.md](docs/ipad-reliability.md), [docs/ipad-testing.md](docs/ipad-testing.md),
  [docs/verification.md](docs/verification.md): what has broken on the iPad, how to test, release gates.
- [docs/notes-rewrite.md](docs/notes-rewrite.md): the notes rewrite being built now.
- README.md: what the app does, and Data and recovery.
