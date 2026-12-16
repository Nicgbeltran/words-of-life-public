# Claude ops: changing the study from a file

Added 2026-10-06 (0.57). The author asked for Claude to have "full API to all tools in the app", to
help development and to use Claude as an interface for the app. Claude reads the study through
`wol` and the MCP tools as before; to change it, Claude sends an **ops file** that the Mac app
checks and makes through its own actions, as the task tracker's ops files do (`~/10 Personal/TaskTracker/docs/claude-ops.md`).

| Who writes | How | Where it goes |
|---|---|---|
| Claude Code | MCP tool `change_study`, or `scripts/wol ops` | `~/Library/Application Support/Words of Life/Native/Ops/<id>.json` |
| the Mac app | ClaudeOps.swift, on launch and whenever a file arrives | `Native/Ops/Reports/<id>.json` (kept 30 days) |

## How a file runs

1. **Check.** Every op is checked against the study, and against what earlier ops in the file
   will make (a notebook made by op 1 can be filed into by op 2). Nothing changes.
2. **Run.** Only with no problems (and no `"dryRun": true`), each op runs through StudyActions,
   as if the author had made the change: logged in History (a `claude-ops` event names the model
   and the request), synced to iPhone and iPad, in the archive `wol` reads. If an op still
   fails while running, the ops before it stay done and none after it run; the report says so.
3. **Report.** Each op is `did`, `skip` (already so), `would` (a dry run's) or `problem`, with
   `made` IDs (a new note, notebook, highlight, plan…). The archive is written before the
   report, so `wol` reads the changes as soon as the report is there.

`wol ops` and `change_study` wait for the report (45 seconds by default), opening the installed
app (`~/Applications/Words of Life.app`, never a build elsewhere) in the background if it isn't
running. Running a file twice changes nothing the second time: every op skips what's already so,
and `addNote` finds a note with the same words and text.
Submission goes directly to the app's Ops folder; it does not build the Python read copy. A
foreign-text highlight therefore cannot block its own `placeMark` submission. The app still checks
the operation against its current study before applying it.

**Notes Claude writes are kept as Claude's.** `addNote` and `editNote` make a draft from the
file's author, model and request and accept it at once, so the note's revision records the
draft, and the draft stays under Drafts › Earlier drafts as "accepted · Claude". Organizing
(notebooks, filing, tags, bookmarks, reading) carries no authored words and is logged in History.

**Nothing he wrote, drew or marked is deleted for good** (decision 111). There is no op for
emptying the Trash or deleting a notebook or tag for good. Notes go to Trash (`restoreNote`);
notebooks, tags, links, plans and studies are removed and can be restored; a highlight taken off
can be put back with Undo in the reader (to become a tombstone, decision 111). Settings, not
writing, are removed outright: `removeBookmark` and `removeFilter` delete the record.

## The file

```json
{ "id": "20261006T190000-1a2b3c4d", "author": "Claude", "model": "claude-opus-5-5",
  "request": "make a Study methods notebook and file the tagged notes in it",
  "cites": [], "dryRun": false,
  "ops": [ { "op": "notebook", "name": "Study methods" },
           { "op": "file", "items": { "tag": "Study methods" }, "notebook": "Study methods" } ] }
```

`model` and `request` (the author's words) are required, as for a draft. Up to 500 ops.
An optional top-level `assumeUIDs: ["earlier-batch-uid", ...]` seeds dependencies only
in a check-only file. It writes no placeholders or provenance. A real apply ignores
it in both preflight and execution; earlier batches must actually have been saved.
It cannot authorize `recordImportItem`. The CLI transport preserves this field.

- **Passages:** `"Rom 8:28"`, `"Rom 8:28-30"`, `"Romans 8"`, `"Gen 1-3"` (chapters, for
  `markRead`), parsed as the reader's passage box parses them.
- **Words:** `addNote` and `highlight` take `words` within the passage (and `occurrence` when
  they appear more than once): spacing, line breaks, curly and straight quotes and letter case
  all match; the note keeps the source's own words.
- **Notes** are named by ID, a unique start of one (6+ characters), or `"@name"` for a note this
  file made with `"as": "name"`.
- **Items** (for `file`, `tag`, `untag`): a list of note or highlight IDs, or a selection:
  `{"tag": "Study methods"}`, `{"notebook": "Romans"}` or `{"notebook": "unfiled"}`,
  `{"passage": "Rom 8"}`, combined as wanted, with `"kind": "note"` or `"highlight"` to narrow.
  Notes in Trash only when named by ID. A passage means the Bible's verses: notes on a book's,
  commentary's or sermon's pages are named by ID.
- **Notebooks and tags** are found by name (any case) or ID.

## Ops

| op | keys |
|---|---|
| `notebook` | `name` (or `notebook`); `rename`, `introduction`, `remove`: true, `restore`: true. Made if missing |
| `tagEdit` | `tag`; `rename`, `introduction`, `remove`, `restore`. Made if missing |
| `file` | `items`, `notebook` (a name, or `none` for unfiled) |
| `tag` / `untag` | `items`, `tag` (or `tags`, a list) |
| `addNote` | optional `passage` (including a cross-chapter range such as `Romans 7:24–8:2`), or `book` and `page`, below; no passage/book/sermon creates No Passage Yet; `words`, `occurrence`, `paragraph`, `body`, `title` (the note's name, optional), `notebook`, `tags`, `highlight` (a colour: also highlights the words), `style`, `as`; `sermon` (+ `part`, `kind`, `at`): in a sermon, or with no passage or book a page of the sermon itself (below) |
| `editNote` | `note`, and `body` (the whole new text) or `append` (a new paragraph), and/or `title` (the note's name; `""` takes it off; a title alone makes no revision, as the app's title field) |
| `quote` | `note`, `source` (a commentary by name or short name: "Matthew Henry", "JFB"), `passage` (the verses its note is on), `words` (part of that note, matched as `words` on Scripture are; all of it if left out). Adds the library's own words in quotation marks with a line naming the work and the place ("— Matthew Henry's Commentary, on Romans 8:28"), as the app's Quote in note does |
| `trashNote` / `restoreNote` | `note` |
| `correctHandwriting` | `note`, `drawing` (its number in the note from 1, or its ID; the first if left out), `text`: the words search finds in that page's handwriting instead of what the Mac recognized (`""` goes back to the recognized words). The ink is never changed; earlier words stay in its history. `wol note` shows each drawing's `handwriting` and whether it's `recognized` or `his words` |
| `convertHandwriting` | `note`, `drawing` (its number in the note from 1, or its ID; the first if left out), `region` (`[x, y, width, height]` in the drawing's units; the whole page if left out), `text` (the words to put there; if left out, what this Mac has read of the page in the background, as search reads it: a page it hasn't read yet is refused until it has), `join` (`true` runs the lines into one paragraph). The drawing box's Convert to Text: the pen's strokes in the region (a stroke counts when most of it is inside; the highlighter and text boxes stay) become a text box in their place, as tall as the writing, in its colour and the Text tool's font. A new drawing and a new revision of the note (an accepted draft from you), so the page as written stays in the note's history; the page's questions move to the new drawing. The page grows to take words that run below its foot. Several in one file each work on the page the one before made. Refused, with the ink kept, when the region holds no handwriting, nothing has been read there and no `text` is given, the words are longer than a text box holds (5,000 characters), or they would run past the foot of the longest page |
| `addToPage` | `note`, `passage` (verses within one chapter), `drawing` (its number in the note from 1, or its ID; the last if left out). Add to note on a handwritten note: the verses at the end of the page (under everything on it, from the left margin), each its own text box of their NASB95 words with its number beside them, black at 14 points in the Text tool's font, 580 units wide, the passage's reference under the last (decision 109). A new drawing and a new revision of the note (an accepted draft from you), so the page before stays in the note's history; its questions move to the new drawing, and the note links to the verses. The page grows to take the box. Skipped when the page has those boxes on it already; refused when the note has no handwriting (`quote` or `appendNote` add typed words), the page can't hold another box for each verse (200 at most), or there's no room at the foot of the longest page |
| `highlight` | `passage` (or `book` and `page`), `words`, `occurrence`, `paragraph`, `color` (gold, green, blue, rose, purple, orange, red, gray, brown; gold if none), `style` (`fill` or another of the 71 styles; `keyword`, the Key word style, takes one word of one verse and is refused on more), `notebook`, `note` (a note's ID, ID prefix or `@name`: the highlight goes into that note, as Add to note files it in the reader: the mark carries the note, and the note is attached at those words unless it shows there already). Without `note` it goes into no note: since lane ni-editor (decision 1a) a highlight made in the reader joins the note written into only through Add to note |
| `placeMark` | `highlight` (ID/prefix), `passage` and required `words`, optional `occurrence`. Explicitly places an unlinked NASB95 highlight in its own chapter; keeps one new version and existing Undo. Refuses a highlight linked in either direction to a note; ink cannot be placed. An unchanged destination skips. |
| `removeHighlight` | `highlight`. A highlight that went into a note takes its words out of the note too (the attachment on exactly those words is removed), unless another of the note's highlights still covers them |
| `restoreHighlight` | `highlight` (a removed highlight's ID). Brings it back as the same highlight, with a new version (lane N2: highlights are kept when removed, never deleted); also one an older build deleted outright, from the versions it left |
| `highlightEveryOccurrence` | The word: `passage` and `words` (one word of one verse; its Greek or Hebrew comes from there), or `book` and `word` (and `strong`, such as `G4151`; without it, the Greek or Hebrew word most often behind that English word in the book). `match`: `greek`, `hebrew` or `original` (the default when the word has a link) or `english` (the same word, any case, plus or minus a plural "s"; never "spiritual" for "Spirit"). The look: `meaning`, or `color` and `style` (not `keyword`, decision 161's one-word style). `from` (`"8:9"`: from there on), `skip` (verses to leave alone, e.g. `["Rom 8:16"]`), `keep` (default true: also keeps the word, as `highlightThroughBook`; false highlights without keeping it), `notebook`. Lane w1-inductive: an ordinary highlight at every place the word is in that Bible book, found by the original word through `nasb_align` and by the English word in verses with no links (the detail says how many); all in one Highlight change, so one Undo highlight change takes the batch back, and each can be removed on its own. A highlight already there is never restyled: the new one stacks beside it; a place already highlighted this way is skipped. At most 400 still to do at once (places already highlighted this way don't count, so a rerun goes on with the rest; give `from` to go by chapters). With the file's `dry_run` it lists the places and changes nothing. NASB95 only |
| `highlightThroughBook` | The same word fields and look, or `stop: true`. Keeps a word highlighted through a book (no highlight is made): the Styles popover then offers it first wherever that word is selected in the book, and Meanings… lists it with Highlight the rest. A second keep of the same word and book changes its look. `stop` puts it away (Stop offering); every highlight it made stays. The `meanings` read lists kept words as `marked_words` |
| `titleFromWords` | `passage`, `words`, `occurrence`; `note` (ID, prefix or `@name`): names the note after the words (one line, up to 120 characters) and underlines them in blue as its title (a highlight with the role `title` that goes into the note). Without `note`, starts a note titled with the words, on them, its first words the quoted words with their reference; `as` names it for later ops. Skipped when the note has that title already with those words underlined |
| `verseCards` | `note`, `drawing` (its number in the note from 1, or its ID; every page if left out), `cards` (true, the default; `false` turns cards back into plain text boxes), `fold` (true folds every card to its reference, false opens them). The drawing box's More › Turn Pasted Verses into Cards: each verse pasted on the page (its words with "Book c:v (NASB95)" under them, as Add to note and Copy write it) shows as a verse card, the Bible's words now with his highlights on them, under its reference; only the boxes' `card`/`folded` flags change, never a stroke or a box's place. A new drawing and a new revision of the note (an accepted draft from you); the page before stays in the note's history and its questions move. Skipped when the cards are so already; refused when the pages have no pasted verse. `get_note` and `wol note` list each page's `verse_cards` (reference, card, folded) and `map` (whether the pages quote verses from 3 or more books, the note's own verse's book counting, and which) |
| `bookOutline` | `action` (`title`, `split`, `join`, `divide`, `ungroup`, `purpose`, `keyVerse`, `unkeyVerse`, `layout`, `restore`), `book`, and its place: `chapter`, `verse`, `endChapter`, `endVerse`, `title`, `text`, `division`, `layout`, `entry`, optional `base`. Changes a book's outline as Book Overview and Book Chart do (lane w1-bookpage; section below). Every action is a new version; nothing deletes |
| `createStudyBoard` | `title` (1–160 chars) or `book` (a book of the Bible; the title starts as its name), optional `summary`, optional `as` alias. Creates a spatial Study Board (skipped if one with the same title, or asked for by its book alone, one for that book, already exists). |
| `renameStudyBoard` | `board`, `title`. Retitles a board (a book's board keeps its book under the title). |
| `setStudyBoardBook` | `board`, `book`. Changes a board's book; never empties it. |
| `studyBoardZone` | `board`, then either a new zone (`title`, `chapters`, `x`, `y`, `width`, `height`) or `zone` (id, name or alias) with any of `title`, `chapters`, `x`, `y`, `width`, `height`, `remove: true`, `restore: true`; optional `as`. Makes, renames, re-chapters, moves, sizes, removes or restores a zone on a book's board (lane study-board-zones). |
| `addStudyBoardCard` | `board` (ID, title, or `as` alias), `kind` (`passage`, `note`, `clipping`, or `text`; default `passage`), optional `title`, `body`, `book`, `chapter`, `start`, `end`, `x`, `y`, `width` (120–600 board units, 240 the usual; not with `place`), `height` (a text card's least height, 40–4000), `color`, `as` alias, `place`. Pins a card onto the Study Board. `place: "chapter"` (a passage, with no `x` or `y`) pins it as the selection bar's Pin does: into its chapter's zone on a book's board, down the zone's right edge clear of its ink; when the chapter has no zone, it makes one, "<Book> <chapter>", the least that holds the card (280 by 150), at the first free place (decision 262 amended), and in Book notes only while a zone is still arriving from another device or the board has no room; on the grid for a board of no book or another book. |
| `moveStudyBoardCard` | `board`, `card` (ID or alias), `x`, `y`. Moves a live card's centre to that point on the board. |
| `resizeStudyBoardCard` | `board`, `card` (ID or alias), `width` (120–600 board units; 240 the usual). Sizes a live card as its corner grip does (lane board-card-grip): the whole card scales, text included, about its centre, so it stays in its zone. A text card (lane board-text-boxes) keeps its type size and re-wraps to the width, and takes `height` too: the least it stands, with or without `width`. The same size changes nothing. |
| `editStudyBoardCard` | `board`, `card` (ID or alias), `title`, `body`, `color`, `expected`, `expectedTitle`. Changes a text card's words (Markdown) or any card's colour. `expected`, the body as last read, is required with `title` or `body`, and `expectedTitle` too when the card has a title: the op is refused when either has changed since. Never leaves a card empty. |
| `connectStudyBoardCards` | `board`, `from` (card ID or alias), `to` (card ID or alias), optional `label`. Draws a directional arrow between the two cards and automatically creates a synced `PassageLink` when both cards are distinct Bible passages. |
| `createDiscourseArc` | `book`, `chapter`, `start`, optional `end`, optional `title`, optional `as` alias. Creates a phrasing & discourse arcing diagram seeded from NASB95 clauses and MACULA syntax depth. |
| `addDiscourseArcRelation` | `arc` (ID, title, or `as` alias), `from` and `to` (distinct 0-based proposition indexes), `kind` (`ground`, `inference`, `purpose`, `result`, `contrast`, `concession`, `series`, `progression`, `conditional`, etc.), optional `main` (`first`/`second`/`equal`), optional `note`. Adds a logical arc to the diagram. |
| `bookmark` / `removeBookmark` | `passage` (a chapter, or verses within one); `label` |
| `markRead` / `unmarkRead` | `passage` (chapters), `on` (`2026-10-06`; today if none) |
| `markCommentaryRead` / `unmarkCommentaryRead` | `passage` (verses within one chapter, as Every source on this verse is on them: `Romans 8:28`), `work` (the commentary's id, `john-calvin`, or its short or full name, `Calvin`). Every source on this verse's read tick (decision 90); the record is changed, never removed |
| `setCommentaryOrder` | `works` (commentaries by id or name, top first; `[]` for none), `others` (the other commentaries in his order; left out, the template's are kept), `template` (a commentary template by name or id; left out, Your order; a name no kept template has makes a new template, and a removed template's name never brings it back; a name two kept templates share is refused: give its id; a removed template's id is refused (restore it first); "Your order" names the first template even once renamed; two ops in one file naming the same new template make it once). Your works (lane Commentary order) and every other work's place (lane Commentary templates): Every source on this verse shows the works with a note on the verses in the template's order, Your works leading it, At a glance and the commentary chips, and Verse by verse (`beside` tab `verse-by-verse`) mixes Your works through the chapter, for the template each device shows (its own choice). Replaces the template's works; the record is changed, never removed |
| `renameCommentaryTemplate` | `template` (name or id), `name`. Your order's too. Skipped when it's so already |
| `removeCommentaryTemplate` | `template` (name or id). Off the list and kept: every record of it gets `deleted_at`, in the archive too; a device showing it falls back to Your order. Your order can't be removed |
| `restoreCommentaryTemplate` | `template` (a removed template's name or id). Back on the list; the only way a removed template comes back |
| `finishBook` | `book` (a work read in the reader, by its resource: `book:institutes`, `commentary:john-calvin`, `vault:Mere Christianity (Lewis)`, `sermons:spurgeon`, or one sermon's `preached:…` (lane sermon-items: that sermon alone, its own row made the first time, its source and its neighbours untouched); `wol library` lists them), `finished` (`true`, the default; `false` takes it up again). The Library's Finished (lane Lib): every copy of the work's reading place is marked, and its place kept either way; nothing is deleted. Finished is the latest of Finished and taken up again across the copies, so a later scroll on another device never undoes it. A place on any copy of the work counts (his vault's copy of a classic). Marking it Finished also takes the work off Up next, once for the work (lane reshelving). Skipped when it's so already (or, with `false`, when he has no place in it); refused when he hasn't opened the work yet (it has no reading place), or `book` isn't a reader work |
| `upNext` | `work` (the work's id or any edition's resource: `book:institutes`, `source:nave`, `vault:…`, one sermon's `preached:…`; `wol library` lists them), `on` (`true`, the default, puts it on Up next; `false` takes it off). Up next (lane reshelving): the hand-made list of works to read next, read with `up_next` / `wol upnext`. Kept under the work's id whichever edition is given; each device writes only its own copy, one generation past every copy it has seen across the work's editions (the highest generation decides, on winning a tie; clocks play no part), and nothing is deleted. Skipped when it's so already; refused when `work` isn't in the library (taking off any id that is on works) |
| `startPlan` | `kind`: `bible-year`, `two-track-year`, `nt-90`, `gospels-30`, `psalms-proverbs-60`, `mcheyne` (from today's readings), `mcheyne-january`, `koechlin` (Day by Day: Koechlin's 1,825 days from Year 1, 1 January, beginning on `start`; skipped while one is under way), `fiveday` (the Five Day Bible Reading Schedule from week 1: its 260 readings Monday to Friday from `start`, none at weekends), `horner` (Horner's ten lists: 365 days of ten chapters, each list starting again when it ends; needs all 66 books), `custom` (with `books`, `days`), `days` (his own days as written: `name` and `readings`, a list a day of whole chapters, "Luke 3", or verses of one chapter, "Acts 18:1-18"; kept as a calendar plan, the topical kind; refused whole if a reading isn't in the library; the same name again skips); `start` |
| `changePlan` | `plan` (name or ID); `extend` (days), `remove`, `restore`; or `readingDays` (`"mon,tue,wed,thu,fri"`, a list, or `"every day"`; sequence plans only) with `keep`: `"end"` (the end date stays, more a reading day) or `"pace"` (the portion stays, a later end). Lane Plan reading days |
| `skipPlanDay` | `plan`, `day` (yyyy-MM-dd, within the plan): a day skipped on purpose, not a reading day and never behind; a reading logged that day still counts read. Any plan |
| `undoSkip` | `plan`, `day`: the skip taken back (kept as a tombstone, never deleted) |
| `memorize` | `passage` (up to 5 verses) |
| `keepWord` | `strong` (`G26`, `G0026`, `H2617`: made four digits, and it must be in the word study's data on the Mac), `passage` (the verse it was kept from, `1 Cor 13:4`; the first verse of a longer passage). Keeps the word in My words (below); a removed one comes back. Skipped when it's there already |
| `removeWord` / `restoreWord` | `strong`. Removing keeps the word, where it was kept from and its review schedule; Restore brings it back. Skipped when it's so already |
| `reviewWord` | `strong`, `on` (`true` or `false`). Its review in Memory on or off; the first time on, it's due today; off keeps the schedule. Claude never grades a review |
| `link` | `from`, `to` (passages), `note` |
| `unlink` / `restoreLink` | `from` and `to`, or `link` (ID) |
| `study` | `title` (made if missing) or `study` (title or ID); `rename`, `introduction`, `items` (replaces) or `addItems`: passages, or `{"note": ID}`; `remove`, `restore` |
| `saveFilter` / `removeFilter` | `name`; `query`, `book`, `notebook`, `tag`, `sort` (`canon`, `recent`), `view`, `content` (`typed`, `handwritten`, `mixed`: notes by what they hold) |
| `acceptDraft` / `dismissDraft` / `restoreDraft` | `draft` (ID, or `all`) |
| `sermon` | Opening with `scroll: true` opens its tab, the drawing box (decision 184). `startedAt` is an ISO 8601 date, fill-once and never cleared or replaced. With a sermon ID, `drop: "Romans 8:28"` prints another dated occurrence and cites once; `removeDrop: DROP_ID` dims its heading, preserving its stretch; `restoreDrop: REMOVAL_ID` restores it. Read with `wol sermon ID --scroll` or `my_sermons(scroll: true)`. Without `sermon`: starts one, with `title`, `speaker`, `date` (`2026-10-05` or `today`), `passage` (the main one), `speakerReads` (a translation label), `as`; the same title, speaker and day again skips. With `sermon` (ID, title or `"@name"`): changes those keys (`date` or `passage` null or `"none"` clears). The main passage replaced or cleared stays cited, first (unless it's cited already or was taken off the list). `passages` (a list, or one string split at `;`), instead of `passage`: the first is the main passage, the rest are cited after those cited already; checked first, all or nothing (lane sermon-passages) |
| `trashSermon` / `restoreSermon` | `sermon` |
| `cite` | `sermon`, `passage` (or `passages`, a list), `at` (1 for first; last if none), `note` (the note it was cited from). Every cite, including an already cited passage, records `citedAt` now on that same row; repeating `cite` is intentionally a fresh citation time. |
| `uncite` | `sermon`, `passage` (citing it again brings the same one back) |
| `moveCitation` | `sermon`, `passage`, `to` (1 for first) |
| `putInSermon` | `sermon`, `note`, `part` (`capture`, `study`, `discussion`; capture if none), `kind` (`note`, or `point`: a main point of the outline), `at` (1 for first in its part). Also moves a note already in it |
| `takeOutOfSermon` | `sermon`, `note` (the note is untouched; a page written in the sermon can only go to Trash) |
| `outline` | `sermon` (ID, title or `"@name"`) and `text` (the outline's words, pasted: kept as text) or `file` (a PDF, picture or text file on this Mac, up to 10 MB: kept as it came; a text file's words become text), `name`. Keeps the church's outline with the sermon; the same file or words again is the one kept already. Or `outline` (its ID) with `rename`, `remove` (taken off, restorable) or `restore` |
| `sermonRecording` | `sermon` (ID, title or `@name`), `action`: `set` / `nudge` / `remove` / `restore`. Set takes `kind` (`audio`, `youtube`, `vault`; default audio), `link`, optional `vaultDocument` (indexed path), `startsAt` (finite seconds ≥ 0; default 0). Nudge takes `seconds` (signed, finite; resulting Starts at ≥ 0). Remove Recording tombstones; Restore retains the whole choice. No deletion. `wol sermon <id>` and MCP `my_sermons` report the choice, Starts at and removal. |
| `journalCite` / `journalUncite` | `day` (`today`, or a day such as `2026-12-02`), `passage` (or `passages`, a list). A passage cited on a journal day, or taken off (citing it again brings the same one back). Journal, below |
| `trashJournalDay` / `restoreJournalDay` | `day`. The journal day to Trash and back, its page and passages kept. Journal, below |
| `sermonTemplate` | `name`; `headings` (up to 12, each up to 80 characters: printed on a sermon's first page with room under each, or a typed page's first lines), `paper` (`plain`, `lined`, `grid`, or `""` for the device's own). Makes a page template, or changes the one of that name (any case); a built-in's name (`Blank`, `Outline`, `Points / Questions / Application`) changes the built-in, kept as his edit. Or `rename`, `remove` (his own: restorable; a built-in's edit: the built-in comes back as built; a built-in itself can't be removed), `restore` |
| `penSet` | `name`; `pen`, `ball`, `brush`, `pencil`, `marker` (each `{"colors": [up to 12: ink, blue, red, green, gold, purple or #rrggbb], "sizes": [three to five], "color": n, "size": n, "styles": [one each of solid, dashed, dotted]}`, `styles` for the pen, ball and brush thickness presets; three sizes given for `ball`, `brush` or `pencil` are kept with its two finer ones below them, and three `styles` with no `sizes` apply to the three thickest; a tool not given keeps the set's, or the defaults for a new set, and a set without `brush` or `pencil` leaves a device's own), `eraser` (three sizes). Makes the set, or changes the one of that name (any case). Or `rename`, `remove` (restorable), `restore` |
| `arrangement` | `name`; `beside` (the one or two columns showing: commentary IDs such as `matthew-henry`, `every-work`, `verse-by-verse`, or books as `book:institutes`), `tabs` (every tab open beside the text, up to 24, in order; those in `beside` show, else the first), `unlinked` (tabs that stay where they are rather than follow the reading), `below` (one tab below the text whatever the room), `open` (beside the text or not; true when `beside` or `tabs` is given), `follow` (every column showing linked, or none), `parallel` (a translation's ID, or `""` for NASB95 only), `interlinear` (true or false, or `"off"`, `"original"`: the words under each verse in their order, `"english"`: under each English word), `books` (resources open in the reader's tabs), `bible` (the Bible on the page, or `NASB95`). Makes it, or changes the one of that name. A layout saved in the app also keeps this device's sizes as shares of the room. Or `rename`, `remove` (restorable), `restore` A layout kept with its tiles (decision 118) keeps them through this op unchanged; a book in `beside` or `tabs` opens as a tile to the Bible's right when the layout is used. |
| `beside` | The tabs beside the text (the window's view; nothing in the study changes): `tab` (a commentary's ID or short name, `every-work`, `verse-by-verse` (Your works mixed through the chapter, verse by verse), or a book's resource) opens it as a tab and shows it, with `split: true` beside the one showing (two side by side); with `close: true` closes it (opening it again brings it back); with `linked` (false: it stays where it is; true: it follows the Bible's reading). Or `tile`: `bible` (the Bible alone; the tabs put away), `beside` (one tab beside the text), `two` (two side by side; needs two tabs open), `below` (one tab below the text) — re-tiles what's open, closing nothing Its `tile` is the column's own arrangement (one, two, below), not the window's tiles; a `tab` naming a book (`book:…`) opens that book as a tile to the Bible's right (decision 118). On the Mac and the iPad the column's things are tabs in the tiles (decision 120): `tab` opens a commentary's or Every source on this verse's tab linked to the Bible, at its right (below it on the iPad held upright), `split` a second in a tile of its own at its right, and `tile: bible` closes them (they come back as they were; `beside` and `below` open them again, `below` setting only the iPhone's column below the text); the iPhone keeps the column. |
| `flagQuestion` | `note`, `drawing` (1 for the note's first; 1 if none), `outline` (`[[x, y], …]`: a loop round the writing, three points or more), `region` (`[x, y, width, height]`) or `at` (`[x, y]`: a spot), in the drawing's units, `label` (its words, optional), `purpose` (`question`, `prayer` or `action`; a question if none). Marks a place on his handwriting as a question, a prayer or an action. For moved or new leaf notes, `drawing` selects the current live leaf page, and the flag follows its element IDs; held notes use their legacy drawing. The same place again, for the same purpose, skips |
| `labelQuestion` | `question`, `label` (`""` takes the words off); labels supplied here are protected user words, including an unchanged confirmation or an empty correction. Or `question`, `reread: true`, or `reread: true, all: true`: request local recognition of machine labels and untouched empty marks. Completion is asynchronous; the receipt says requested, not read/saved. Corrections and nonempty legacy labels with unknown origin stay. `label` and `reread` together are refused. Ones marked on handwriting only: a typed one's words are its line in the note (`editNote`) |
| `answerQuestion` | `question` (or `note` and `text`, the words of a `?`, `Prayer:`, `Answered:` or `Action:` line or of a flag, with `purpose` when two kinds have those words), `answer` (its words; an action's: what he did), `answerNote` (a note that answers it). Marks it answered (an action: done); it stays, and a typed one's line stays as he wrote it |
| `reopenQuestion` | `question` (or `note` and `text`, `purpose`); the answer's words stay. An `Answered:` line is answered by its words: only changing the line (`editNote`) opens it again |
| `unflagQuestion` / `restoreQuestion` | `question` (ones marked on handwriting only: questions, prayers or actions) |
| `changeQuestionKind` | `question` (or `note` and `text`, with `purpose` when two kinds have those words), `to` (`question`, `prayer` or `action`). Switches a mark on his handwriting to another kind (marked as a question when he meant a prayer): the same mark, so its ID, its words, its answer (or done) and its place on the page stay, and it moves to that kind's lists. The history keeps each change (`question-changed-to-prayer`); changing it back is the undo. Skipped when it's that kind already. Refused for a typed one, whose line says what it is (`editNote` changes its `?`, `Prayer:` or `Action:`), and for one off the page (`restoreQuestion` first) |
| `eraseInk` / `restoreInk` | `ink` (an ID from `wol ink`) |
| `pageWriting` | Writing on the Bible's page (lane 4; the iPad's margin lane and room under verses). `writing` (an ID from `wol writing`) with `fold` (true or false; margin sections only), `title` (its heading, up to 120 characters, `""` for none), `text` (its typed lines, the Mac's margin lines, up to 600 characters, `""` for none; margin sections only, as he asks), `remove` or `restore` (removing is restorable); or `writing` (a room's ID) with `lines` alone (1-60): the room set to that many ruled lines, never below what its writing reaches (the reply says when it kept more); or `foldAll` (true or false) with `passage` (the chapter); or `openRoom` (a passage in one chapter) with `lines` (1-60, 3 if none): ruled room under its last verse, kept open while empty until he removes it, as the selection bar's Space to write makes it; room already under that verse is set to `lines` (never below its writing); or `section` (a passage) with `title` and/or `text`: a margin section with that heading or typed lines (with `side`: `"left"`, in the left margin; `"right"` or left out, the right; lane side-margins); or `writing` with `earlier` (true) alone: the compatibility alias for `bringBack` described under Earlier versions below (including leaf places). Claude never writes strokes: the ink is the author's |
| `exportHandwriting` | `note` (and `drawing`: its number in the note from 1, or its page ID; all its pages if left out; moved and leaf-only notes export live leaf pages plus separate later old-device drawings, held notes their legacy drawings) or `sermon` (every page's handwriting, in order) or `journal` (a journal day, `today` or `2026-12-02`: its pages, the file named `Journal 2026-12-02` unless `name` is given); `format` (`letter`, `a4`, `onePage`: each page whole as one PDF page to zoom, or `picture`: a PNG; `letter` if none), `fit` (`width`: the paper's width, more sheets; `sheet`: each page on one sheet), `landscape`, `trim` (leave out the empty paper; true), `lines` (the paper's lines; true), `heading` (name, day and page numbers; true), `revealTape` (show what the Tape tool's strips cover, faintly tinted; false: the tape hides it, as on the page), `sharpness` (`standard` or `high`, for a picture), `name` (the file's name). Saves the file in `Native/Exports/` (replacing one of that name) and reports it as `made.file`; the study is unchanged |
| `open` | `passage`, `bible` (the Bible on the page: a translation's ID such as `ESV` or `DRA`, the Septuagint's `LXX`, `LXXG` or `LXXU`, or `NASB95`; with or without `passage`; with `tab`: true, in a Bible tab of its own, the others kept, decision 116), `under` (a translation under each verse, `NASB95` under another Bible, or `""` for none), `note`, `book` (with `page`, and `beside`: true for the column beside the Bible, and `link`: `"both"` (each follows the other), `"follow"` (it follows the Bible and never moves it) or `"off"`, kept as how that work opens on this device, lane BOOK), `sermon` (ID, title or `"@name"`: its typed page; `scroll: true` opens its scroll), `journal` (`today` or a day such as `2026-12-02`: that journal day's page in the drawing box; Journal, below), `outline` (an outline's ID: shown in the column beside the text on the iPhone, as a tab of its own on the Mac and the iPad, its sermon open), `arrangement` (a study arrangement's name: what it holds opens in the window), or `view`: `today`, `memory` (the memory practice page), `notes`, `drafts`, `sermons` (the shelf of sermons he heard), `search`, `clippings`, `guide` (the Topic Guide), `studies` (his topic studies), `readiness` (Ready for Sunday), `mywords` (My words), `trash` (what the window shows; each page that was a sheet opens as its tab, lane Every tab) With `beside`, a book opens as a tile of its own to the Bible's right; with `arrangement`, a layout kept with tiles opens its tabs into its tiles (decision 118). |
| `leaf` | `action`: `add`, `retitle`, `move`, `remove`, `restore`. Add: `passage` (after its last verse), or `book`, `page`, `paragraph`; optional `title`. Other actions: `leaf` ID or unique prefix; retitle needs `title`, move needs the destination and optional finite `order`. Removing tombstones only the leaf; all writing is kept. A journal day's page is refused (the day goes to Trash whole, `trashJournalDay`). Read with `wol leaves [passage] --book resource --removed --leaf ID` or MCP `leaves`. |
| `showNotePage` | `note` (ID, prefix or `@name`; default the explicit open editor), `open` (true by default; false closes a saved box; actual canvas edits and pending per-window recovery keep it open until Done succeeds). Opens an ordinary note’s leaf in the existing drawing box; a moved sermon page opens its scroll. It never targets later marks or margin writing. A note whose legacy handwriting is held, or edited after its first move on an older device, opens its separate original drawing there. An unsaved box must be saved or closed first. |

**On a book** (the reader's books, native-plan decision 47: the author's own in the Obsidian vault,
the classics, a commentary read through): in place of `passage`, `book` names it (its title, a
commentary's short name such as "JFB", or its resource, `book:institutes`), `page` the page (a
classic's section by words of its title or its number in the contents, a chapter of his own books
by words of its title, a commentary's chapter as "John 3"), and `words` the exact words on it
(`occurrence` when they come more than once, `paragraph` to look in one paragraph). The note or
highlight is on those words in the book, as one made in the reader; `wol search` finds it with
its book and page.

**Sermons he heard** (native-plan decision 51; his own record, not Spurgeon's sermons): a sermon
can be started before any verse is chosen. `addNote` with `sermon` and no `passage` or `book`
writes a page of the sermon itself (a note anchored on the sermon, with no Scripture words); with
a `passage` or `book` it is a note on those words that is in the sermon as well. Either takes
`part`, `kind` and `at` as `putInSermon` does. Cited passages are references only, never
quotations; NASB95 stays the study text whatever the speaker reads. `wol my-sermons` (MCP
`my_sermons`) reads them back, with the church's outlines kept with each (`outline`: a pasted
outline's words in full, a file by name), and `wol my-sermons --templates` (MCP `my_sermons` with
`templates`) the page templates. A template only sets up the first page of a sermon started in the
app (its paper and printed headings); ops write pages with their own words, so `addNote` takes none.
A journal day (Journal, below) is not a sermon, though it is kept as a sermon's record with the ID
`journal-<day>`: every op that names a sermon refuses one, by its ID, a start of its ID or a title.

**Pen sets and study arrangements** (native-plan, "Moving between the Mac and the iPad"): made to
choose by name on any device. A pen set gives the drawing box's pens their colours and thicknesses
(the tool in hand and the paper stay the device's own); an arrangement opens what's beside the
text, the translation under it and the books in tabs (each device lays them out for its own
screen). Since the tabs beside the text (docs/lanes/beside-tabs.md) one saved in the app keeps
every tab, which are linked and the sizes as shares of the room, and comes back exactly; each
device also keeps the layout it last closed on (its newest five, named by device and time, offered
in the layouts menu), which `wol setups` lists apart under "As each device last closed" (MCP
`study_setups`: `closed_layouts`). `wol setups` (MCP `study_setups`) reads them back.

**Questions and prayers** (native-plan decision 59; docs/redesign.md "Questions and prayers, on
any note"): a question is a `?` line in a note's words (typed) or a place on a note's handwriting
flagged with the drawing box's Question button (ink); a prayer is a `Prayer:` line (`Answered:`
when it's answered) or a place marked with Prayer. On the handwriting, the lasso round the writing
and then Question or Prayer marks it and reads its words from the ink (the device's own
recognition, as Convert to Text); he can correct them. `wol questions` (MCP `open_questions`) and
`wol prayers` (MCP `prayers`) list the open ones, each with its ID (`--answered` / `answered: true`
for answered ones and their answers, and `Answered:` lines). A typed question's ID is
`typed/<note>/<…>`, a typed prayer's `typed/<note>/prayer-<…>`; either can also be named by its
note and words (`note`, `text`, and `purpose` if both have them). The same ops change both:
`flagQuestion` takes `purpose`, the rest find a prayer as they find a question. Answering keeps the
question or prayer, marked answered, and its line in the note as he wrote it. The archive's
`question_study` gives each record its `purpose`; one from before prayers has none and is a question.

**Prayer requests and daily prayer** ([prayer-plan.md](prayer-plan.md)). `prayer`
uses an `action`; `prayer` names an existing request or note prayer by exact UID or
unique 6+ character prefix. No prayer op deletes for good.

- `add`: `title`, `body`, optional `uid`, `subject: {kind: person|self|topic,
  personUID?, personName?}`, `category` (family/church/world/personal), `priority`
  (high/normal/low), `prayOn` (weekday, exact day or null), `created` (exact day or
  null), `dealKey`, `isMonument`, `dailyEnabled`. Defaults are topic, personal,
  normal, no pin and daily enabled. A person keeps a name with their optional UID.
  With no UID the same complete op has a stable generated UID; supply one when
  subsequent ops will use it. Re-adding an existing UID never rewrites or restores it.
- `edit`: `prayer`, `body` and/or metadata above, optional `base` (the exact
  revision seen) and `resolving` (revision UIDs explicitly merged). Request words
  are immutable revisions attributed to the file's author. A stale base keeps
  later WoL writing as another head. A conflicted request requires a base. An
  edit saves its revision, metadata and label together, even when another head
  is dated ahead of this device; replaying its surviving branch adds no revision.
  `title` changes a standalone request or ink label. A typed prayer's source title
  changes through `editNote`; requesting another title here refuses the file.
  An unpromoted note prayer's source words also change through `editNote`.
- `attach`: `prayer`, `personUID`, `personName`. Keeps the canonical UID and history,
  promotes an unflagged typed prayer without answering it, and enables daily prayer.
  Person names are trimmed before planning and replay checks. Long source lines keep
  their full words; validation uses the shared action's 300-character title prefix.
- `update`: `prayer`, `on` (exact YYYY-MM-DD), `text`, optional `updateUID`.
  The default ID is stable for the request/day/text. Reusing an update ID with
  different words, target or day is refused; removed updates stay removed.
- `answer`: `prayer`, optional `answer` and `on`. The default day is today in the
  shared prayer time zone for a newly answered prayer; existing answer precision
  is kept on replay. `on: null` explicitly makes an undated answer. The answer
  story stays when reopened.
- `rest` / `reopen`: `prayer`. Rest accepts optional `until` (exact resume day);
  omitting it keeps the indefinite-rest route. An ended request must be reopened
  before resting. Reopen clears the current answer state/day while retaining every
  answer episode and its writing.

`prayed {prayer | personUID, on}` records actual prayer for exactly one target on
an exact day. It upgrades imported evidence to tapped evidence and changes no hand.
`prayerSettings {timeZoneID?, quota?, perCategory?}` saves shared settings; omitted
fields keep theirs, the timezone must be valid, and both limits are whole numbers
1–100. Answering, updating and reading do not record prayer.

```json
{"ops": [
  {"op": "prayer", "action": "add", "uid": "example-request", "title": "Recovery",
   "body": "A made-up request.", "subject": {"kind": "person", "personUID": "example-person", "personName": "Ari"}},
  {"op": "prayed", "prayer": "example-request", "on": "2026-10-12"}
]}
```

**Versioned prayer features (WU2A, pending integration).** These routes call the
same checked transactional actions as the native forms on Mac, iPad and iPhone.
All version ops require `observed`: every head ID compared, or `[]` for a new
record. Existing records require `base`, chosen from those heads. Concurrent heads
require `resolving` naming all compared heads. `versionUID` is optional; the complete
op otherwise supplies a stable retry ID. Replaying that ID with different writing,
parents or target refuses. Tombstones stay until an explicit new restored version.
The `payload` is the complete native schema value, including nonoptional defaults;
read it and its IDs in `prayers --json` / MCP `prayers` (`detail: full`) → `records`.
No route deletes for good or records prayer as a side effect.

- `prayerPerson`: payload `{personUID, name, dailyEnabled, category, priority,
  removed}`. Person IDs are canonical lowercase UUIDs; names never infer an identity.
  `removed: true/false` removes/restores the card. `prayed {personUID,on}` is separate
  person-only evidence, and never creates a request or a conversation.
- `prayerSession`: payload `{on, prayerUID | personUID, title, removed}`. An addition
  overlays the session with its saved title and preserves the original hand.
  A typed note prayer is materialized inside the transaction without enrolling it
  in rotation. The `title` is bounded to 300 characters. Removed/restored additions
  are new compared versions.
- `prayerSchedule`: `prayer` (exact UID), payload `{weekdays, everyDays?, startsOn?,
  endsOn?, dailyFrom?, dailyThrough?}`. Weekdays use Gregorian Sunday=1 to Saturday=7.
  Recurrences need `startsOn`; start/end bounds are independent and inclusive.
  Adding scheduled days deliberately enrolls the request in rotation, including
  note-only prayers. Clearing with `{weekdays: []}` preserves enrollment and the
  original single weekday/date pin. Matching extras augment that pin.
- `prayerView`: `uid`, payload `{name, definition, removed}`. The definition's keys
  are query/status/category/priority/personUID/schedule/source/sort/group. The
  native UI's JSON `group` preserves grouping and name-only filters without making
  a People identity. Save/remove/restore all compare the version graph.
- `prayerDevelopment`: `update` (original update UID), payload `{on,text,removed}`.
  Corrections, removal and restoration append amendments; the original words/day
  remain. The import-compatible `editUpdate`, `removeUpdate` and `restoreUpdate`
  routes use the same graph, with hashes checked against the current amended
  words/day. They refuse competing heads until reviewed here.
- `prayerAnswer`: `episode` (original episode UID), payload `{prayerUID,on?,text,
  noteUID?}`. The first base/observed head is the episode UID, later ones are
  revision IDs. `on: null` preserves Unknown day. Earlier-episode correction does
  not reopen a prayer or replace its later answer. Retries use the stable version ID.
- `prayerDraft`: `uid`, `action: save`, payload `{kind,writing,observedBaseUID?,
  sourceUID?,disposition}`. Kind is request/update/answer/sunday/review; disposition
  is pending or dismissed. `writing` keeps the native editor's complete JSON envelope
  for cross-device continuation; a legacy/unknown format remains recoverable writing.
  Restoring a dismissed draft explicitly saves a pending version from its head.
  `action: apply` instead takes `uid,base,observed,versionUID?,change` (an explicitly
  reviewed prayer/prayerAnswer/prayerDevelopment/prayerEnding/prayerThanksgiving op).
  It requires a supported single-record native envelope and preserves its original
  request/base/episode identity. Paste, passage and association continuations use
  their native editors; their save/dismiss/read APIs remain available. It saves
  the reviewed change and its applied receipt
  atomically, and retains the original fields plus `appliedChange`. No automatic
  interpretation or application occurs. A disposition-only applied payload refuses.
- `prayerEnding`: `prayer` (exact UID), `observed` (state heads), payload `{state,
  on,explanation}`. State is situation-changed or no-longer-current; explanation can
  be empty. Earlier answers remain, these endings stay off the wall, and Reopen is
  explicit. An unresolved state conflict must be reviewed first. If an earlier op
  changes this request's state, read its new heads before preparing an ending or
  thanksgiving op in a later file. Preflight refuses that unseen future graph.
- `prayerThanksgiving`: `prayer` (answered source UID), `title,body`, optional
  subject/category/priority and `draftUID`, and `observed` (state heads). Creates an
  ordinary linked request, preserves all source episodes and saves a durable receipt
  with the card. A repeat creates no second card; the same receipt with changed
  writing refuses. Pins and monument metadata are not inherited.

Full reads project append-only event cancellations (any unresolved cancellation
wins), restorations, corrected days, developments, answer episodes/revisions,
state/resume histories, atomic recipient/requester/pin values and thanksgiving links.
`people`, `person_events`, `session_additions` and `hand.manual_rows` remain separate
from request prayer evidence. `records` exposes every new version collection with
original payloads and independent bounded pagination; `record_heads` supplies
current target/version IDs. Both include views, drafts,
permissions and other schema records. Selected-request histories retain redirected
source IDs and have `history_totals` and `history_next_cursor`; the current listing's
`next_cursor` advances its separate collections. Scoped reads keep unrelated names
and writing out. A malformed decision payload refuses rather than inventing a live
prayer event. These are readable archive snapshots, not CloudKit delivery receipts.

**Reviewed Obsidian import.** `importPrayer`, `importPrayerUpdate`,
`importPrayerEvent`, `importPrayerHand` and `recordImportItem` use exactly the
payloads in [prayer/import-ops.md](prayer/import-ops.md). Native checking verifies
payload hashes, immutable identities, parent dependencies, days and hand provenance.
Each mutation saves its record, accepted hash and exact imported revision base
in one context save; a failure rolls both back. The following tracker verifies
that acceptance. It can repair a renamed source lookup from a durable accepted
receipt, retaining the original receipt and revision base. Identity or current
writing without an accepted hash is refused as repair evidence.

Unchanged imports skip, including tombstones. Changed accepted hashes are refused
for review against `lastImportedRevisionUID`, never against the current WoL head;
use the reviewed `prayer edit` with that base to retain concurrent writing. Do not
advance an import receipt to that edit. Changed immutable updates/events/hands
cannot replace accepted records. Imported events use `prayed/<uid>/<day>` and
never downgrade tapped evidence. Imported hands save the ordered display entries
and exact raw-entry/block arrays separately in `PrayerHand.provenanceJSON`, including
duplicates, unresolved entries, empty fences and their line endings. No journal
prose outside those supplied prayer fences is imported, and no historical hand is dealt.
Source paths, fragments, labels, names, UID references and fence identities use
Unicode NFC for comparison and storage. Composed and decomposed spellings have
one identity, so a composition-only replay or source repair skips. Payload hashes
use NFC canonical JSON, including verbatim fence text for hashing only; the stored
fence text is unchanged. Import plans use NFC string keys and retain aliases for
actual path renames without discarding the original path's provenance.

**Actions** (decision 81) are the third kind, what he means to do about a sermon: an `Action:` line,
or a place marked with the drawing box's Action button. `wol actions` (MCP `actions`; `--done` /
`done: true` for the done ones) lists them; a typed action's ID is `typed/<note>/action-<…>`. The
same ops change them (`flagQuestion` with `purpose: "action"`; `answerQuestion` marks one done, its
`answer` what he did). Marks drawn by hand since then are free-form loops round the writing, as the
lasso draws them: the record's `outline` (`"x,y x,y …"` in the archive, `[[x, y], …]` from `wol` and
MCP) is the loop and its region the loop's box; marks from before loops have none and show their box.

**A mark's kind** (2026-10-12, docs/redesign.md › Follow-ups built › Handwriting marks): a mark on
the handwriting can be switched between question, prayer and action without losing it. In the app,
Change to … on its badge's menu, the drawing box's Object Menu (the lasso round marked writing) and
each list row's … menu; for you, `changeQuestionKind` with `to`. It's the same record (its `purpose`
changes, nothing else), logged in the history, and changed back the same way. A typed line is
changed by editing it.

**Ink on the text** (decision 59): circles and arrows he draws with the Pen on the Bible's words,
and on a book's (lane Pen on books). `wol ink [passage]` (MCP `scripture_ink`) lists the Bible's,
`wol ink --book <resource>` (MCP `book`) a book's; Claude can erase one or bring it back by ID
(`eraseInk`, `restoreInk`, a book's too), never draw one.

Not ops, on purpose: emptying the Trash and deleting for good; drawing handwriting or ink on the
text (ink is the author's hand); grading his own reviews and memory verses; per-device view settings
(the template a device's Sermon button starts with is one); unfinished work, reading places and
sermon visits (each device writes only its own records of those, as he works).

## From Claude Code

```sh
scripts/wol ops --model claude-opus-5-5 --request "…" --ops '[{"op": "notebook", "name": "Study methods"}]'
scripts/wol ops changes.json --model claude-opus-5-5 --request "…" --dry-run   # check only
scripts/wol bookmarks                                                          # and every other read in docs/cli.md
```

MCP: `change_study` (`ops`, `model`, `request`, `author`, `cites`, `assumeUIDs`, `dry_run`, `wait_seconds`) and
`list_bookmarks`. Reads stay as they were (`search_notes`, `get_note`, `list_notebooks`, …).

## Where the code is

`native/WordsOfLife/Model/ClaudeOps.swift` and `ClaudeOps+Prayer.swift` (checking and running, the report),
`PrayerImportActions.swift` (atomic import saves and provenance repair),
`AppModel.takeOps`/`watchOps` (the folder, on launch and as files arrive, the Mac only),
`server/ops.py` (writing the file, opening the app, waiting), `server/cli.py` (`wol ops`,
`wol bookmarks`), `server/mcp.py` (`change_study`, `list_bookmarks`). Tests:
`native/Tests/ClaudeOpsTests.swift` and `ClaudePrayerOpsTests.swift`, `tests/test_native_ops.py`,
`tests/test_prayer_ops_reads.py` (transport and read-only stdio MCP in both protocol eras).

### Prayer roadmap adapter additions (WI, pending integration)

[The WI contract](prayer/wi-contract.md) defines archive delivery status and Retry,
`acceptPrayerImport` against the exact accepted imported base, recoverable
`prayer remove|restore|editUpdate|removeUpdate|restoreUpdate|relink|keepSeparate`,
and `prayerEvent remove|restore|correct`. Source changes are explicitly reviewed;
earlier receipts and writing remain. Full scoped prayer reads provide observed
update hashes and request review tokens. No op deals a hand or deletes for good.

### Reviewed roles, passages, boundaries and shared study (WJ2)

These local ops call the same reviewed actions as the Mac/iPad/iPhone editors.
They name **exact saved parent UIDs**; they do not resolve a prefix or assume a
parent an earlier op will create. `prayerCapture` includes initial roles and its
passage in one save. Each reviewed target may occur once per ops file. Dry runs
check without creating temporary models; saves repeat the checks transactionally.

- `prayerRoles {prayer, roles, base, resolving?}` changes only recipient,
  requester and topic associations. `roles` is `{subjectKind: person|self|topic,
  personUID?: UUID, personName, requestedByUID?: UUID, requestedByName, topicName}`.
  `base` is the exact resolved roles object from a full prayer read, or explicit
  `null` for an unjoined note prayer. Optional `resolving` is the complete array
  of `role_alternatives` the caller compared. Changes to those alternatives
  refuse the save. Joining a note prayer retains its canonical parent without
  enabling daily rotation, changing its words, or recording prayer.
- `prayerCapture {uid, title, body, subject?, requestedBy?, topicName?, passage,
  category?, priority?, dailyEnabled?, …}` uses the same request fields as
  `prayer add`, plus a structured passage. `requestedBy` is
  `{personUID?: UUID, personName?}`. All three subject kinds are supported. `uid`
  is required and must be new; request and attachment save together or both
  roll back. Body contains only the supplied request words.
- `prayerPassage {prayer, passage, base, observed, resolving?}` attaches a
  reference or explicitly accepts its refreshed source. `passage` is
  `{resource: "NASB95", book, chapter, start, end, sourceHash}`; it must exactly
  match this device's current, complete, single-chapter reference. `base` is
  the reviewed version UID or explicit `null` for a new reference; `observed`
  contains every current head UID (empty for new). `resolving: true` explicitly
  resolves those shown branches. An earlier source remains in version history.
- `prayerBoundary {target, value, base, observed, resolving?, parent?}` saves one
  independent statement. `value` is `{personUID?: UUID, statement, on,
  expiresOn?: YYYY-MM-DD, kinds: [sharing|invitation|text-discussion|contact],
  removed?: false}`. Days are exact YYYY-MM-DD; expiry includes its last day.
  A person-scoped statement applies only to that person, including older rows
  whose target happened to be a request ID. It never also applies to the request.
  New request scopes use target `boundary/request/<new UUID>/<base64 UTF-8
  prayer UID>` with no `personUID`; new person scopes use
  `boundary/person/<new UUID>` with `value.personUID`. Copy an existing target
  from the full read when editing it. The same statement keeps its scope;
  another scope needs another statement ID. Optional `parent` retains the note
  prayer from which a person statement was created. Request statements retain
  their parent automatically. `base`, `observed` and boolean `resolving` have
  the same exact-head rules as passage ops. `removed: true` appends recoverable
  removal; `false` restores through another reviewed version.
- `sharedReading {value, base, observed, resolving?}` saves WoL study writing.
  `value` is `{agreementUID, personUIDs: [UUID], passage, writing,
  nextMeetingURL?: tasktracker://person|task|event/<UID>, removed?: false}`. Use an
  existing agreement ID and its participants from People, not an invented
  agreement or conversation. Duplicate participants, changed passage sources,
  arbitrary destination/query links and stale heads refuse. People owns the
  agreement, actual sessions and meetings; this op creates none. Removal and
  restoration keep every earlier version.

`wol prayers --detail full` / MCP `prayers` return `roles` and
`role_alternatives` per request, plus bounded `passages`, `boundaries` and
`shared_reading` collections. Each feature row includes `target_uid`, `id`,
decoded `value` and the exact `observed` head UIDs; boundaries also include
explicit `scope`. Normal cursors page these collections. Request/person/query
scopes carry through them; requester identities count in person reads. Shared
reading has no prayer UID, so it appears only in unscoped or exact-person full
reads, not request/status/query scopes that would require inferring a link. Summary
reads omit these private feature values. Use `include_removed` to edit a sole
removed head; conflicting removed/live heads are both shown for comparison.

The manual contact and selected-word copy UI freeze the reviewed request words
and associated identities. Saving/reassociating the request invalidates that
review. Open/Copy checks the actual draft recipient, current statements and
exact overridden versions at action time. These ops neither copy outward nor
override a boundary for future contact or sharing.


## One note on several places

Attachments give an existing note another place without moving its original anchor, copying its
words or drawings, or changing its revision. They sync and appear in the native archive's own
`note_attachments` list. Removal is recoverable, including after a backup restore.

| Op | Fields | What happens |
| --- | --- | --- |
| `attach` | `note`, `passage` | Attach a saved note to a NASB95 passage within one chapter. `words` and `occurrence` may narrow it. |
| `attach` | `note`, `book`, `page`, optional `paragraph` or `words` | Attach to a paragraph in a book, commentary, library sermon or vault document. Without a paragraph or words, use the first paragraph. |
| `attach` | `note`, `sermon` | Attach to a saved sermon heard, by ID. Refused for a note already in that sermon (one of its pages, or put in it): “This note is already in this sermon”; a dry run says so. A note an earlier op in the same file put in the sermon is a skip, and the ops after it still run. |
| `detach` | `attachment` | Remove that place; keep the note and all its words. |
| `restoreAttachment` | `attachment` | Restore a removed place; restore its note from Trash first if needed. |

`note` accepts a full ID, a unique six-character-or-longer prefix, or `@name` for a note an earlier
`addNote` in the file made with `as`. `attachment` accepts a full ID or a unique prefix; `attach`
returns it under `made.attachment`, alongside `made.note`. Give exactly one destination. Repeated
attachments to the same note and exact anchor reuse the live record or restore its removed record.
Identity includes resource, book/page, range, source hash, quote, exact offsets and before/after
context. Two word selections in one verse or paragraph are distinct attachments and remove
independently. The same attachment made on two devices is displayed once; remove/restore advances
its logical state generation above known copies. A late initial duplicate cannot revive a removed
place, and an older removal kept as its own copy cannot undo a later restore. Two devices changing
the same record offline still meet CloudKit's last writer: the later upload wins. The archive keeps this state and the full
relocation context. Vanished quoted book text remains unresolved, without a marker on unrelated
paragraphs. A removal never removes a reference still named in the note's words.

Read places and IDs with `wol attachments --note ID`, `wol attachments --passage "Gen 50:20"`,
or `note_attachments` in MCP (`note`, `passage`, `removed`). `wol search "Gen 50:20"` includes
attached notes, once each, with their original reference and current words. `wol note ID` includes
its saved attachment rows. `--removed` lists recoverable removals. Notes in Trash are hidden from
passage reads. Book attachments do not count as Bible attachments even when their book/chapter
numbers happen to match.

## Saved study workflows

`studyMethod` makes or edits a saved method, or copies a built-in. Built-ins are
`builtin:read-closely`, `builtin:after-sermon`, `builtin:one-word`, and the role
methods (lane w1-studies) `builtin:sermon-prep` (Sermon preparation),
`builtin:group-lesson` (Group lesson), `builtin:whole-book` (Whole book),
`builtin:book-deep-dive` (Book deep dive), `builtin:topical` (Study a topic),
`builtin:trace-theme` (Trace a theme), `builtin:doctrine` (Doctrine), and
`builtin:inductive` (Inductive marking); editing one means making a copy. A copy
keeps its origin but never replaces the built-in.

- `action: "make"` (default): `title`, optional `summary`, `steps`, optional `uid`, `as`.
- `action: "copy"`: `method` (full ID), optional `title`, `summary`, `steps`, `uid`, `as`.
- `action: "edit"`: `method` (saved ID), optional `title`, `summary`, `steps`.
- `action: "trash"` or `"restore"`: `method` (saved ID). Runs and answer notes stay.

`steps` is an ordered list of `{id, title, instruction, opens?}`: 1–30 steps,
unique IDs up to 80 characters without `/`, titles up to 200 characters, and
instructions up to 4,000 characters. `opens` is one of the twelve tools:
`crossrefs`, `words`, `commentary`, `citations`, `topics`, `intro`, `subjects`,
`confessions`, `search`, `clauses`, `compare`, `sermonSearch` (the passage's topics,
the book's introduction, the Topic Guide, the confessions on the verses, Search, the
clause outline, Compare translations, Search Sermons). It opens the existing tool on
the study's passage; it saves no source text. Saving a method checks the tool; an
archive or synced run naming a tool this app doesn't know is still read and kept.
Removing or rearranging steps in a method never changes runs already started.

`studyRun` uses these actions:

- `start` (default): `method`, either `passage` (ordinary passage syntax, optional
  exact `words`) or `sermon` (an existing sermon ID), optional `title`, `uid`, `as`.
- `answer`: `run`, optional `step` (current by default), `body`, optional `base`
  (the answer note's revision ID). Words become an ordinary note and immutable
  revision, with an accepted Claude draft recording author, model and request.
  A stale valid base keeps a second head instead of overwriting the other words.
- `skip`: `run`, optional `step`; keeps any existing answer and advances if there
  is another step. Skipping the last step leaves it selected until Finish.
- `go`: `run`, `step`; go back to any step without changing answers.
- `finish`, `reopen`, `trash`, `restore`: `run`. Nothing deletes answer notes.

Use `@name` for a method or run made earlier in the same file with `as: "name"`.
Use full IDs otherwise. Reusing a `uid` for a new method or run is refused; use
edit or the existing run. The transport's stable request ID still makes a resend
safe. Dry runs and invalid batches write nothing. A run in Trash must be
restored, and a finished run reopened, before answering or changing steps.
An answer note in Trash must be restored from the notes list first; one still
arriving from sync cannot be replaced with a blank answer.

The sermon's end card (lane w1-launch-sermon) adds no op: its main point is the
answer to After the sermon's `main` step on that sermon, the same as `studyRun`
`start` with `method: "builtin:after-sermon"` and `sermon`, then `answer` with
`step: "main"`, then `go` to `passages`. Its start line's speaker, title and
passage are the `sermon` op's fields. So a main point Claude keeps for him and one
he types on the card land in one run and one answer note.

`trashSermon` and `restoreSermon` keep the sermon ID resolved during preflight,
so trashing and restoring a uniquely titled sermon in one batch works. A sermon
created earlier in that batch must use its `@alias`; a newly assigned title
that cannot yet be resolved needs the sermon's full ID or alias instead.

```json
{"ops": [
  {"op": "studyMethod", "action": "copy", "method": "builtin:read-closely", "title": "My reading", "as": "method"},
  {"op": "studyRun", "method": "@method", "passage": "Rom 8:1-4", "as": "study"},
  {"op": "studyRun", "action": "answer", "run": "@study", "step": "observe", "body": "My own observations"},
  {"op": "studyRun", "action": "go", "run": "@study", "step": "questions"}
]}
```

Read with MCP `study_runs` (`run?`, `removed?`) or `wol study-runs [full-id]
[--removed] [--json]` (`study_runs` is also accepted by the CLI). The result gives
each run's frozen instructions, tool links, progress, skips and current answer
note words. Missing notes and notes in Trash are identified separately. The
native archive's `study_workflows` section keeps methods, runs and answer links;
notes and revisions stay in their existing Bible or sermon sections.

## Topic studies: summary and headings (lane w1-doctrine)

A topic study (the `study` op makes and fills one) also has a **summary** he writes last, shown
above the introduction, and **headings** its items are grouped under. Three ops change them; each
goes through StudyActions as the study page's buttons do, and none deletes anything for good.

- `studySummary {study, summary, expected?}` writes the summary (`""` clears it). Over a summary
  already written, `expected` must be its words as saved, or the op is refused, so his words are
  never written over unseen.
- `studyHeading {study, heading, rename?, expected?, move?: "up"|"down", remove?: true, restore?: true}`
  adds the heading when the study has none of that name (no other field), or makes one change to it:
  `rename` (with `expected`, its name now, refused if it changed), `move` among the live headings,
  `remove` (kept under Removed headings with its items' grouping, to restore) or `restore` (back in
  place, leaving out items grouped under another heading since). Names are 1–120 characters, one of
  each name per study.
- `studyGroup {study, heading: name | null, passages?: [...], notes?: [IDs or @alias]}` puts items
  already in the study under the heading and out of any other; `null` takes them out of every heading.
  An item the study doesn't hold is refused when the op runs.

`study` is the study's ID or title; a study or heading made earlier in the same file is found by its
name. Grouping refers to items by their key, so taking an item out of the study leaves its heading
alone and adding it back puts it under that heading again.

```json
{"ops": [
  {"op": "study", "title": "Grace", "addItems": ["Eph 2:8-9", "Rom 3:24"]},
  {"op": "studyHeading", "study": "Grace", "heading": "Given freely"},
  {"op": "studyGroup", "study": "Grace", "heading": "Given freely", "passages": ["Eph 2:8-9"]},
  {"op": "studySummary", "study": "Grace", "summary": "Grace is God's gift, not wages."}
]}
```

Read with MCP `topic_studies` (`study`, `order: "bible"`) or `wol studies <study> [--order bible]`:
the summary first, then the introduction, then the items under their headings (removed headings
listed apart); Bible order sorts passages and notes on NASB95 passages Genesis to Revelation under
the covenant bands (Creation to the flood, Noah, Abraham, Moses at Sinai, David, the new covenant),
other items after. The native archive keeps the summary and headings inside each study's
`topic_studies` row (`summary`, `headings`).

## Group lessons (w1-lesson)

A group lesson is a lesson he writes for a group on one passage: one main point, then
observation, interpretation and application questions, each maybe tied to a verse, with
Let them find / Tell them and a leader's note. Its words (title, main point, a
question's words, its leader's note) are immutable versions: an edit is a new version
written from `base`, the head ID `lessons` (or `wol lessons`) shows. A missing or
stale `base` where words exist is refused ("The question changed; read its latest
version before saving"). A group lesson's questions are not Questions: they never
appear in Questions or Pray for. Nothing is deleted for good.

`lesson`:

- `action: "make"` (default): `passage`, optional `title`, `point`, `as`.
- `action: "seed"`: `sermon` (a sermon he heard: ID or title), optional `as`. The
  passage is its main passage (else its first cited one), the main point its first
  point's first line, and each open typed question becomes an interpretation question
  (with its verse when its note is on the Bible's NASB95 inside the passage).
  Handwritten questions without words are counted, not brought in. The sermon is never
  changed and its questions stay open there.
- `action: "edit"`: `lesson`, and one of `title` or `point` (with `base`: the head ID,
  or `null` when there are no words yet), or `passage`.
- `action: "print"`: `lesson`, `printMainPoint` and/or `printPassage` (the Handout's options).
- `action: "trash"` or `"restore"`: `lesson`.

`lessonQuestion`:

- `action: "add"` (default): `lesson` (ID or `@name`), `kind` (`observation` by
  default, `interpretation`, `application`), optional `text`, `verse` (`"3"`, or
  `"3:16"` across chapters; it must be in the passage), `tell` (true: Tell them),
  `leader`, `as`.
- `action: "edit"`: `question`, one of `text` or `leader`, and `base`.
- `action: "move"`: `question`, `direction` (`up` or `down`, within its kind).
- `action: "kind"`, `"verse"` (`null` takes it off) or `"tell"`: `question` and the value.
- `action: "remove"` or `"restore"`: `question`.

`open` takes `{"view": "lessons"}` (Group lessons) or `{"lesson": ID}` (one group lesson,
brought forward if its tab is open). Claude's lessons, questions and versions carry
`made_by: "claude:<model>"`, and the page marks them "Written by Claude" until he edits.

```json
{"op": "lesson", "passage": "John 3:1-8", "title": "A night visit", "point": "A made-up main point.", "as": "l"}
{"op": "lessonQuestion", "lesson": "@l", "kind": "observation", "text": "Who comes to Jesus, and when?", "verse": "2"}
{"op": "lessonQuestion", "lesson": "@l", "kind": "application", "text": "Where do we lean on what we can do?", "leader": "Let the quiet sit."}
```

The archive keeps them in the versioned `lessons` section (`lessons`, `questions`,
`writing` with `parent_id` and `also_from`); the web app's restore leaves it alone and
`server/native.py` writes it to `lessons.json` for `wol lessons`.

## Research clippings

`wol clippings` (MCP `clippings`) lists collections. `wol clippings <UID-or-title>
--json` reads one collection's cards in rank order, including the saved excerpt,
source locator, related passage, comment and comment head IDs. Use
`--include-removed` for recoverable Trash, and `--limit 100 --offset 100` for
another page (MCP: `include_removed`, `limit`, `offset`). A name matching more
than one collection refuses; use its complete UID. Reads are archive snapshots,
not receipts proving delivery to another device. Comments edited on two devices
retain both heads in `comment_versions`.
Duplicate physical rows received after offline imports resolve to one logical
UID. Competing immutable excerpts/comments keep stable additional UIDs;
collection `versions`, when present, retains introductions and tombstones from
physical duplicates. Ordinary collection edits retain the previous displayed
snapshot too, without overwriting competing introductions. Reads and archive
restores keep those snapshots.
New card IDs include an immutable excerpt/source fingerprint from creation.
The supplied UID is a short alias while it names only one card; use the full
`made.clipping` receipt ID or the ID from `wol clippings` for later operations.
If offline devices reuse a short alias for different excerpts, that alias
refuses instead of choosing a card. Old archive IDs remain readable and retain
their comment ownership. Already conflicting literal IDs from older archives
have no reliable owner for their comments: reads/mutations/export stop with an
explicit recovery error and leave all records and local draft files intact.

- `clippings {uid, action?, title?, introduction?, rank?}`: action is `add`
  (default), `edit`, `rank`, `trash` or `restore`. Add needs a new stable UID
  and a title. Trash preserves the cards and comments; restore brings them back.
- `clipping {uid, action?, collection?, excerpt?, source?, comment?, base?, preserveBranch?, rank?}`:
  action is `add` (default), `edit`, `move`, `rank`, `trash` or `restore`. Add
  needs a new stable UID, live collection UID, nonempty excerpt and source.
  Move names a live destination; omitting rank puts it at the end. Rank changes
  only its order. An excerpt and its source stay as captured; keep another card
  for different words. Edit a comment with its current head UID as `base`;
  the first comment uses absent/null base. A stale base refuses. Editing one
  conflicting head keeps the other head; there is no automatic text merge.
  After reviewing newer heads, an explicit `edit` with `preserveBranch: true`
  keeps recovered writing as another branch from an existing older base (or
  null for an independent comment). It preserves the remote head and refuses
  an unknown base. Ordinary edits still reject stale bases.

Each target appears once per ops file. A collection created or restored earlier
in a file may receive a later new card; one trashed earlier cannot. All ops are
checked before any save. Retrying a new UID already used refuses rather than
creating a duplicate. Nothing is deleted for good. These are private excerpts;
never put the author's copyrighted sources in tests, documentation or Git.

Source object fields: `kind`, `resource`, `title`, `place`, optional `author`,
`anchor`, `key`, `number`, `paragraph`, `related`. `related`, when present, is
`{book, chapter, start, end}` within one chapter. Locator kinds:

- `anchor`: the complete Anchor from the reader, with its resource, page,
  source hash, quote and UTF-16 offsets (`sourceHash`, `startOffset`, `endOffset`, `contextBefore`, `contextAfter` use the native Anchor names). Resource is NASB95, another available
  translation, `book:<id>`, `vault:<collection>`, `commentary:<id>` or
  `sermons:<id>`; it must agree with the Anchor's resource.
- `commentary`: `resource: commentary:<work-id>`, `key` is the Bible book,
  `number` its chapter, `paragraph` the starting verse. These select the
  commentary entry in the unified reader.
- `vault`: `resource: vault:<collection>`, `key` is the document's durable path,
  `paragraph` its zero-based block. It does not repurpose a transcript time.
- `sermon`: `resource: sermons:spurgeon`, `key` is its printed number with any
  suffix (for example a made-up `123A`), or `title:<exact title>` for an unnumbered sermon; `paragraph` is its zero-based block.
- `article`: `resource: library:<source-id>`, `key` is the dictionary's durable
  entry key. `language` uses the grammar/lexicon's durable entry key similarly.
- `lexicon`: `resource: library:<work-id>`, `key` is the Strong's number;
  reopening brings up that word at the exact source card with the entry unfolded.

Example, using invented words and a made-up reference work:

```json
[
  {"op":"clippings","uid":"research-example","title":"Writers on hope"},
  {"op":"clipping","uid":"excerpt-example","collection":"research-example",
   "excerpt":"An invented sentence for this example.",
   "source":{"kind":"article","resource":"library:invented","title":"Invented Dictionary",
             "author":"A. Writer","place":"Hope","key":"HOPE"},
   "comment":"Compare this with the next paragraph."}
]
```

Leaves use `writing_leaves` and `book_study.leaves` in archives, `page_id` and `drawing-1000` on pieces, and `leaf_id`, `page_id`, `element_ids_json` on flags. Notes’ legacy drawing links stay frozen; leaves reads resolve pieces and standing erases. A held first move is returned with `held: true`. A completed note never replays later legacy
revisions: `older_device: true` means "Edited on an older device", with its raw drawing pages listed
beside the unchanged N3 pages as `legacy: true` (and `unavailable: true` if still arriving). Native
handwriting exports include those raw pages too. The completion piece preserves first-move coverage
in `leaf_move_raw` (required on a completion, optional on other pieces); revision rows preserve
`leaf_version` (old builds: zero, N3: one). Completion IDs address the full snapshot, including
`firstPages`, and remain unchanged in storage, export, import and verified restore. There is no
conversion for intermediate, unlanded N3 marker formats.
Actual readable migration content must cover expected piece IDs; proof pieces and undrawn seeds cannot
suppress a raw page with missing ink. Competing first moves elect the snapshot with the fewest
covered revisions, then the lowest canonical snapshot content address. Only its migration piece IDs
and covered change steps affect ink/layout; losing rows stay archived. Revisions outside that winner
are older-device edits. Late shared-Drawing proof adds first-change copy seeds/edges through the
bulk index, without legacy replay. Completed leaves read durable pieces/seeds even before their old
Drawings/revisions arrive. None of these keys is an op input.

A leaf page's optional `WritingPiece.pageGeometryJSON` travels on a piece as
`page_geometry: {"width":1300,"height":700,"paper":"grid"}`. It keeps the source page's coordinate
space, original height and paper after an ordinary save or Save as a New Note, without another
frozen drawing link. Settings-only saves append a piece without elements; older pieces stay
immutable. The latest metadata by creation time, then UID, supplies the page space.
A newly created overflow page also carries `continuationOf: "source-page-uid"` in
`page_geometry`. This immutable parent pointer inserts it immediately after its source (before
unrelated later pages), with its width, paper and scale: at 6000 units for a source page that was never
grown past them (every continuation stored before lane tall-pages, 2026-11-21), or at the source page's
own height once it has been grown past 6000 (a page is at most 24,000 units long now). Overflow splits
at the same place: 6000 for a page that never grew, a grown page's own height when it has a
continuation, 24,000 when it has none (the page is then kept 24,000 long in the same save); the bands
after it are 6000 each.
Inline mouse strokes, Pencil lifts and Mac text boxes use this same rule before bounded encoding;
paths are split without clamping or rescaling. Display padding is omitted at that join. Independent
continuations share their source's actual origin, so another overflow lift cannot displace earlier
ink. `wol leaves` / MCP `leaves` expose that pointer as `continuation_of` on resolved pages.
It is archive metadata, not an op input: `leaf`, `addToPage`, `verseCards` and
`convertHandwriting` take no geometry field. Those writing ops use the existing live page's
space; `wol leaves` / MCP `leaves` return its resolved width, height and paper. Native import
preserves future geometry, leaving the whole page undrawn when any piece has unsupported geometry.
Unreadable geometry is exported verbatim in the optional `page_geometry_raw` string and imported
unchanged. It withholds that whole page, including later ink, without stopping the archive or other
pages. Ordinary and readable future geometry retain the existing `page_geometry` object.
Web restore ignores
both geometry keys with the native writing-piece sections and keeps the frozen Drawing data.

Writing changes may remove several `element_ids` in one row. A `restore` takes back that whole
removal UID. Migration groups only elements that share a page and effective return, and ordinary
saves keep standing erases separate from replacement removals. Readers must treat these as lists.

After a note moves, `addToPage`, `verseCards` and `convertHandwriting` use its leaf pages and keep replacements as pieces. Page numbers are resolved when drawn; a legacy drawing ID still selects its lineage. Conversion without supplied text starts a local background reading of the current leaf page and asks for a retry until that exact page has been read. A cached reading must match the current shown-element hash and the raw inputs that produced it. The op checks again before writing; new or erased ink asks for a retry instead of converting with older words.

### N6 handwriting pieces and reference answers

`correctHandwriting {piece, text}` corrects a WritingPiece without a Drawing. `text: ""` explicitly
returns to recognition; every correction stays. The existing `{note, drawing?, text}` contract stays.
`referenceChoice {piece, reference, elements: [element IDs], action: "notReference"}` keeps an answer.
`referenceChoice {action: "takeBack", undoes: answer ID}` takes back only that named answer. Neither
operation links anything, edits ink, or deletes a record. Confirmation uses the existing `link` action
with keepNote internally; `link` and `restoreLink` payloads and link-note updates remain unchanged.
The archive carries `reference_choices` and correction `piece_id`; the derived index is excluded.

## Manuscripts and sermon preparations (lane w1-writing)

A **manuscript** is the author's long writing (never called a draft): Markdown with `#`–`###` headings,
`**bold**`, `*italic*` and `>` block quotes, whose footnotes carry their sources. Each save is an
immutable revision from the revision it was typed on; two devices make two heads, both kept. A
**sermon preparation** is a page for one text whose typed steps are each their own revision chain;
its Manuscript step is an ordinary manuscript whose ID is `prep-<preparation ID>`.

Read first: `wol manuscripts [<ID-or-title>]` (MCP `manuscripts`) gives the list, or one manuscript's
words as Markdown with numbered footnotes, its `head_id`, and every head when two devices wrote;
`wol preps [<ID-or-title>]` (MCP `sermon_preps`) gives each step's words and `head_id`, linked notes
and the manuscript. `--include-removed` (MCP `include_removed`) adds what's in Trash.

- `manuscript {uid, action?, title?, body?, footnotes?, base?, tray?}`: action is `add` (default; a
  new uid and a title, with an optional body and footnotes), `edit` (the whole `body`, and `base` =
  the current head ID; with two heads, or a stale base, it refuses with "Read the manuscript and
  supply its current head ID as “base”"; footnotes left out keep the head's), `title`, `tray`
  (`[{kind: notebook|tag|collection, uid}]`, each live), `trash` or `restore`.
  `footnotes` is `[{key, words, source, noteUID?}]`: `key` is the `[^key]` marker's (1–40 letters,
  digits, - or _), `source` a clipping source (`ClippingSource`, checked as `clipping` checks it), or
  `noteUID` a note's. A NASB95 verse's source must match its chapter's hash, and its words must be the
  verse's own. Footnotes whose marker isn't in the body are dropped; numbering is done on export.
- `sermonPrep {uid, action?, title?, passage?, minutes?, step?, text?, base?, note?}`: action is `add`
  (default; optional `passage` such as "Rom 8:28-30" and `title`), `edit` (one `step`: `text`,
  `exegesis`, `subject`, `complement`, `focus`, `exegetical`, `homiletical`, `illustrations` or
  `cut`, its whole `text`, and `base` = that step's current head ID, absent for a step with no words
  yet), `title`, `passage`, `target` (`minutes`, 0–600), `link` / `unlink` (`note` and a page step
  such as `exegesis` or `illustrations`; unlinking leaves the note), `trash` or `restore` (its
  manuscript follows it to Trash and back). The Manuscript step is a `manuscript` op on
  `prep-<uid>`: `edit` writes it (with no `base` while it has no words; the app makes it, linked to
  the preparation, if its step hasn't been shown yet), or `add` makes it with its first words (the
  title is optional there). Either is refused while the preparation is in Trash or not on this Mac.
- A list field given as `null` (`footnotes`, `tray`) counts as left out; anything but a list is
  refused with "“footnotes” is a list".

Each target appears once per ops file; every op is checked before any is made; neither op deletes
anything for good. Revisions Claude writes say so (`author: claude`, the model and his request), and
Earlier Versions… shows them.

## My words

My words (lane my-words) are the Greek and Hebrew words the author kept from a word study, one synced
`StudiedWord` per Strong's number (id `word/G0026`), with the verse it was kept from and, when he
turns it on, a review in Memory on the memory verses' schedule.

- `keepWord {strong, passage}`: keeps the word; the lemma is taken from the word study's data on the
  Mac, so a number it doesn't have is refused. Keeping a removed word restores it.
- `removeWord {strong}` / `restoreWord {strong}`: removing is a tombstone; the word, its place and its
  review schedule stay, and Restore brings it back. Nothing is deleted for good.
- `reviewWord {strong, on}`: review in Memory on or off. Grading (again, hard, good, easy) is his
  alone in Memory's practice; there is no op for it.

```json
{"ops": [
  {"op": "keepWord", "strong": "G26", "passage": "1 Cor 13:4"},
  {"op": "reviewWord", "strong": "G26", "on": true}
]}
```

Read with MCP `my_words` (`removed?`) or `wol my-words [--removed] [--json]` (`my_words` is also
accepted by the CLI): each word's id, lemma, Strong's number, where and when it was kept, and its
review (on or off, next due day, due today), never a lexicon's words (`wol word` reads those). The
native archive's `studied_words` section holds one row per word; `server/native.py` writes it beside
its copy of the study as `my_words.json`, and the web app's restore leaves it alone.

## Schema wave: places and usage (decision 165)

`attach {note, passage}` accepts a forward range within one book, including chapter lines. All chapters, hashes, verses and offsets are checked before running. A cross-chapter `addNote` keeps a first-chapter provenance draft linked as accepted and gives the resulting note the full checked anchor; it never leaves a pending cross-chapter proposal. `words` is for one-chapter selections; for a cross-chapter operation give the whole range.

Attach and restoreAttachment refuse a different continuation with identical first-chapter attributes, including when the earlier attachment is removed. They report "This note is already attached at Romans 7:24–25…" and explain whether that is the note's own place or an existing attachment. Only a removed attachment points to Removed attachments → Restore: an older app would revive both tails. Offline collisions show one deterministically reserved tail with the whole legacy group's ordered state; Remove/Restore changes every known row in that group. Every raw tail remains archived (decision 165 records the limits while 0.111 syncs).

`addNote` without passage, book or sermon creates an ordinary note with **No passage yet**. Its internal resource is `thought:<its own uid>`, with book empty and chapter/start/end 1. `attach` adds a place; detach and restoreAttachment keep their existing generation rules and never change the note's resource, words or revisions. A sermon with no passage keeps its existing sermon-page behavior. Pending and accepted no-passage proposals, and edits to those notes, travel only in `book_study.drafts`; other book draft kinds are not added in this lane.

Read them with `wol search --unplaced` or `search_notes {unplaced: true}`. A quoted passage is a suggested explicit attachment, never silent filing. `wol usage [--since 90d]` and `feature_use {since: "90d"}` read weekly counts; successful Claude operations count only as fixed `claude.*` catalog entries. Dry runs and skipped operations do not count. There is no operation that deletes counts or writing for good.

## Highlight meanings (N5)

`meaning` adds immutable versions; nothing deletes. Its `action` is `add`, `rename`, `recolour`,
`reorder`, `remove` or `restore`. Identify an existing meaning by `meaning` (identity UID, current or
former name, or an `as` alias from an earlier op). Ambiguous names need the identity UID. `add` takes
`name` (1–40 characters), `color`, optional `style` (default `fill`), `order` and `as`; an existing name
or identity is repeat-safe. Rename takes `name`; recolour takes `color` and optional `style`; reorder
takes finite `order`. Remove/restore retain all names and versions. Dry runs check the entire batch
and aliases without writing or seeding the key.

```json
[{"op":"meaning","action":"add","name":"Mercy","color":"blue","as":"mercy"},
 {"op":"highlight","passage":"Rom 8:1","meaning":"mercy"},
 {"op":"meaning","action":"rename","meaning":"mercy","name":"His mercy"}]
```

`highlight` accepts optional `meaning`; it supplies the current colour/style and the mark keeps its
identity. Without it, the existing colour/style operation remains available as Just colour. Earlier
highlights retain their own colour/style and the meaning's name at assignment, including after filing.
The ink bars assign no meaning. `wol meanings` / MCP `meanings` read the key, all immutable versions,
former names and alternate heads; `--removed` includes removed entries. Highlight reads return
`meaning` (identity or null) and `meaning_name` (its name then). `highlight: Holy` and
`highlight: "His mercy"` search by identity under every name it has had.

Archives carry every immutable version in `meaning_versions` (one row per version UID), including
removed entries and alternate heads. Bible and `book_study` highlights carry `meaning`. Import adds
versions by UID then reconciles highlight identities. Legacy missing snapshot fields stay unknown and
inherit ancestry; explicit null means Just colour. Review first-offer/answer records are encrypted
HistoryEvent rows in `retained_study_context`. The web restore continues to ignore these extra fields.

Mark-version rows may include `meaning_assigned_at`, the original assignment time, and
`meaning_source_id`, Undo's reference to the restored version. The reference keeps its original
assignment when older history arrives later. Both are optional metadata outside the immutable
snapshot and its hash. Older snapshots without a meaning field resolve from the version graph; explicit null remains
Just colour. Review answers may use several bounded retained receipts with the same timestamp and
answer-ID prefix, so large reviews can be restored without dropping bookkeeping.


## Earlier versions (N7, unlanded)

One canonical `bringBack` op adds kept rows, with exactly one target:

```json
{"op":"bringBack","note":"<note id>","revision":"<revision id>"}
{"op":"bringBack","highlight":"<highlight id>","version":"<mark version id>"}
{"op":"bringBack","writing":"<place id>","moment":"<piece or change id>"}
```

IDs may be exact or a unique prefix of at least six characters. Dry runs validate without writing. Use a stable request ID: each op's receipt is saved atomically with its rows; retries skip the same action and reject different content using that receipt. A note creates a new revision from current heads through StudyActions.edit. The revision and log are staged, then saved through the checked history save; a failed save rolls back both. A highlight copies the chosen removed state and meaning lineage; incomplete meaning identity waits. A place simulates the exact target, restores blocking standing removals, then adds N2 `history-remove` rows for elements added since (including extras exposed by the restores). These selective removals never hide a later replacement. The whole group and its retained Undo receipt save once; failure rolls them back. Undo restores those selective removals and compensates the restores with their original removal action and `byPieceUID`, keeping moves moved. Held legacy pictures and missing/unreadable rows give a reason; nothing changes. A removed place is explicitly refused: restore the place itself before bringing back its writing. Bring Back does not restore the place lifecycle.

`{"op":"pageWriting","writing":"<id>","earlier":true}` and `{"op":"restoreHighlight","highlight":"<id>"}` normalize into `bringBack`; the first chooses the moment before the newest removal run, the second chooses the removed highlight with `removed=false`, including a kept version whose identity was deleted by an older build. Recovery preserves unknown meaning rather than inventing Just colour; Undo tombstones the recreated identity. Explicit highlight Bring Back settles every current head. New consumers use `bringBack`. Reading is through `wol history <ref>` / MCP `verse_history` and `wol asof <date>` / MCP `bible_asof`; no mode/default is changed by these reads. Leaves are places too: `writing` accepts a leaf ID; date/Compare projections retain each named page, its `page_id`, drawing geometry, paper and continuation origin. They use the same held-page, unsupported-space and cross-note erase rules as the live reader. A `history-remove` hides exactly its named elements, never their replacements and never copies in another note; only an ordinary standing erase crosses notes. Leaf settings are retained prospectively in existing history-field events; unknown earlier settings are reported as unavailable.

While the owning app window is in Read Fresh or Show My Bible as in…, the entire ops batch (including dry runs) refuses up front with “Back to Now before running ops.” This happens before validation, draining pending work, adding an audit event or saving any row. Return that window to Now and resubmit the same request. Maintenance, sync reconciliation, archive restore and previously accepted background saves continue independently of the window mode.

N7 review fixes: `wol asof` / MCP `bible_asof` include notes attached to the requested passage, deduplicating logical attachments and applying their retained lifecycle at the cutoff. Notes keep their original anchor; attached placement does not copy their words. Direct actions from a window reading fresh or by date must return to Now through its checked model transition or refuse before writing. This gate belongs to the window, so another window in Now stays writable. The reader's Undo Bring Back uses one chronological stack across notes, highlights and places; stale note edits refuse Undo instead of replacing later writing.

## A book's outline (lane w1-bookpage)

A book's outline (Book Overview, Book Chart) is kept as append-only `BookOutlineEntry` versions: every change
is a new row, the newest version of each item shows (ties by id), and a removal is a version with `removed`.
Two devices never overwrite each other: the older title stays as an earlier title. `bookOutline {action, book, …}`:

- `title {chapter, verse, title, base?}`: a paragraph's title (the paragraph must start there, or a `split`
  earlier in the same call starts it; `""` goes back to NASB95's heading). With `division` (its id or title),
  that division's title. A title on an item removed meanwhile keeps it removed; `restore` brings the title back.
- `split {chapter, verse, title?}`: an outline paragraph starts at the verse (its last title, if it had one).
- `join {chapter, verse}`: the paragraph starting there joins the one before (a removal; `restore` brings it
  back). The book's first paragraph can't be joined.
- `divide {chapter, verse, endChapter, endVerse, title?}`: the paragraphs starting in that range as one division;
  a division wholly inside is ungrouped, one partly inside trimmed, and one running past both ends kept on both
  sides (its tail a new division with its title), all as new versions.
- `ungroup {division | chapter+verse}`: a removal; `restore` brings it back.
- `purpose {text, base?}`: the book's purpose in one line (400 characters at most).
- `keyVerse` / `unkeyVerse {chapter, verse, endChapter?, endVerse?}`.
- `layout {layout}`: which of his layouts (name or id) is the book's; `""` for none. A pointer, never a new layout.
- `restore {entry | chapter+verse}`: a removed item back, with its last title. A division hidden under a newer one
  (listed under Removed) is restorable too; a restored division ungroups the divisions it overlaps.

`base` is the version id `wol book-outline` / MCP `book_outline` showed: if the item changed since, the op is
refused ("changed since it was read"). Ops are marked as Claude's (`byClaude`; a sparkle beside the title).
Places are NASB95 verses of the 66 books. Archives carry every version in `book_outline`.

## Spatial Study Boards (Wave 4)

Study boards (`StudyBoard`) are CloudKit-synced infinite canvases holding passage, note, clipping, and text cards plus directional arrows. Cards, arrows, and boards use tombstone-only removal (`deletedAt`) and per-item timestamp merging so nothing is ever deleted for good and concurrent device edits merge additively.

- `createStudyBoard {title, summary?, as?}` — creates a new board (repeat-safe by live title, including within a single batch).
- `addStudyBoardCard {board (id, title or alias), kind? (passage|note|clipping|text), title?, body?, book?, chapter?, start?, end?, x?, y?, color?, as?, place? ("chapter")}` — pins a card onto the board; `place: "chapter"` puts a passage in its chapter's zone (making the zone when it has none), taking no x or y.
- `moveStudyBoardCard {board, card (id or alias), x, y}` — repositions a card on the board.
- `resizeStudyBoardCard {board, card (id or alias), width}` — sizes a card (120–600, 240 the usual), the whole card scaling about its centre.
- `editStudyBoardCard {board, card (id or alias), title?, body?, color?, expected, expectedTitle?}` — a text card's words or any card's colour; refused when the words no longer match `expected` and `expectedTitle`.
- `removeStudyBoardCard {board, card}` / `restoreStudyBoardCard {board, card}` — soft-removes (tombstones) or restores a card without deleting data.
- `connectStudyBoardCards {board, from, to, label?, as?}` — connects two cards with a directional arrow (label up to 2,000 characters) and creates a synced `PassageLink` when both endpoints are passages.
- `removeStudyBoardArrow {board, arrow}` / `restoreStudyBoardArrow {board, arrow}` — soft-removes or restores an arrow.

**A board for a book, and its zones** (lane study-board-zones, docs/lanes/study-board-zones.md). A board can
belong to a book (`StudyBoard.book`, read as the newest non-empty value across its version rows, so an older
build's row never empties it). A book's board holds **zones**: areas the author makes and sizes before writing,
each belonging to chapters of the book he picks. A zone is a leaf of kind `zone` (resource `board:<board>`,
its chapters on the leaf), its place on the board in the board's `zonesJSON` (board units; one unit is one
unit of the zone's page). Writing outside every zone belongs to the board's open area, **Book notes** (a leaf
of kind `board`, one uid per board). Ink belongs to the zone where the Pencil first touched down and is kept
past the zone's edge where it went (zone paper `"zone"`, never clamped). No op writes ink.

- `createStudyBoard {book: "Matthew"}` — a book's board, titled "Matthew".
- `renameStudyBoard {board, title}` — e.g. "The King Has Come"; the book stays under the title.
- `setStudyBoardBook {board, book}` — changes the book (its zones' chapters must exist in the new book); never
  empties it.
- `studyBoardZone {board, title, chapters, x, y, width, height, as?}` — makes a zone: chapters as `"5-7"`,
  `"5, 7, 9"` or `[5, 7, 9]`, in the board's book; a place 200–6000 wide and 100–24,000 tall, wholly on the
  6000 by 24,000 board (refused, never clamped, otherwise). A zone of the same name already on the board is
  skipped.
- `studyBoardZone {board, zone, title?, chapters?, x?, y?, width?, height?}` — renames, re-chapters, moves or
  sizes it (moving carries its ink; sizing never touches a point).
- `studyBoardZone {board, zone, remove: true}` / `{…, restore: true}` — removes the zone (its leaf
  tombstoned; its pages, ink and the arrows ending on it come back with restore).

Archives carry zones and the book in `study_boards` (`book`, `zones_json`), and the zones' and open area's
leaves, pieces and changes in `board_writing` (`leaves`, `pieces`, `piece_changes`). A build before the lane
ignores `board_writing` in an additive import and refuses it in a verified fresh restore.

Read boards with `wol boards [board] [--include-removed]` or MCP `study_boards {board?, include_removed?}`. Archives export boards in `study_boards` (Archive v8).

## Visual Phrasing & Discourse Arcing (Wave 6)

Discourse arcs (`DiscourseArc`) use append-only immutable CloudKit version rows (`versionUID`) and tombstone-only relation removal (`deletedAt`) so concurrent edits merge without overwriting user work and nothing is ever deleted for good. Ranges are capped explicitly at 40 verses (`DiscourseArcs.maxVerseSpan`) so diagrams are never silently truncated.

- `createDiscourseArc {book, chapter, start, end?, title?, as?}` — seeds a phrasing/arcing diagram from NASB95/MACULA clauses (up to 40 verses).
- `indentDiscourseArcProposition {arc, index, indent}` — sets indentation (`0...6`) on a proposition line.
- `splitDiscourseArcProposition {arc, index, atWord?}` / `mergeDiscourseArcPropositions {arc, index}` — atomically splits or merges clauses while remapping every relation's endpoints.
- `addDiscourseArcRelation {arc, from, to, kind, main? (first|second|equal), note?, as?}` — adds a curved logical arc with explicit main-point direction.
- `updateDiscourseArcRelation {arc, relation, kind?, main?, note?}` — updates a live relation's kind, main-point direction, or note.
- `removeDiscourseArcRelation {arc, relation}` / `restoreDiscourseArcRelation {arc, relation}` — soft-removes or restores a logical arc.

Read arcs with `wol arcs [arc] [--include-removed]` or MCP `discourse_arcs {arc?, include_removed?}`. Archives export arcs in `discourse_arcs` (Archive v8).

## Books you added (lane own-books)

A book the person added with Add a Book… (their own PDF, EPUB or text file, read on the device into
a book: `OwnBook`) can be renamed, moved to Trash and restored. Each acts on every copy of the book
(two devices that added the same file before syncing), and nothing is deleted for good: a book in
Trash keeps every note, highlight and ink on it, and comes back with them. There is no op that adds
a book: Claude adds books to the library with `scripts/add_book.py`. The book is named by its id
(`own-…`, with or without `book:`), as `list_library` gives it.

    {"op": "ownBook", "action": "rename", "book": "own-1f2e3d4c5b6a7980", "title": "The Pilgrim's Progress", "author": "John Bunyan"}
    {"op": "ownBook", "action": "trash", "book": "own-1f2e3d4c5b6a7980"}
    {"op": "ownBook", "action": "restore", "book": "book:own-1f2e3d4c5b6a7980"}

A title is 1 to 300 characters. Trash on a book already there, restore on one that isn't, and a
rename to the same title are skipped; an id no book has is a problem and changes nothing.

## Journal (lane journal)

The journal is a page for every day: a whiteboard he writes on by hand in the drawing box, its top
half a SWORD section (Scripture, Wait, Observe, Request, Dedicate). A journal day is kept as a
sermon's record whose ID is `journal-<yyyy-MM-dd>`, and it is not a sermon: `sermon`, `trashSermon`,
`restoreSermon`, `cite`, `uncite`, `moveCitation`, `putInSermon`, `takeOutOfSermon`, `addNote` with
`sermon`, `attach` with `sermon`, `outline`, `sermonRecording`, `open` and `exportHandwriting` with
`sermon`, a lesson's `seed` and `studyRun` with `sermon` all answer "That is a journal day; use the
journal ops" and change nothing. So a day never gets a title, a speaker, a date or a main passage
(a main passage is what puts a sermon's page on a chapter of the Bible; a journal page is on none).

The journal's ops name a day: `today`, or a day such as `2026-12-02` (its ID, `journal-2026-12-02`,
is taken too). `today` is the journal's day, which turns at 3 a.m. on the Mac's clock: at 00:30 it
is still last night's. Anything that isn't a day is a problem. Each reports the day as the app names
it ("Journal, 2 December 2026") with `made.journal` (the ID) and `made.day`.

- `open {journal}`: the day's page in the drawing box, in its own tab, as tapping the day opens it.
  Opening a day makes its record (one small row) and nothing else until he writes. A day after
  today's is refused; so is a day in Trash. `journal` is the op's only field.
- `journalCite {day, passage}` (or `passages`, a list): cites the passage on the day, a reference
  only, as `cite` does on a sermon. The first thing on a day makes its record. A passage cited there
  already is skipped, and nothing changes. A day after today's, or one in Trash, is refused.
- `journalUncite {day, passage}`: takes it off the day's passages (a tombstone: citing it again
  brings the same one back). Skipped when it isn't cited there.
- `trashJournalDay {day}` / `restoreJournalDay {day}`: the day to Trash and back, with its page, its
  writing and its passages. Nothing is deleted. Already so is skipped; a day with no record is a
  problem; a day whose page is open in the drawing box is refused until he presses Done there.
- `exportHandwriting {journal}`: the day's pages as a file (the fields of `exportHandwriting`
  above), named `Journal 2026-12-02` unless `name` is given.

```json
{"ops": [
  {"op": "open", "journal": "today"},
  {"op": "journalCite", "day": "today", "passage": "John 3:16"},
  {"op": "journalUncite", "day": "2026-12-01", "passage": "Psalm 23"},
  {"op": "trashJournalDay", "day": "2026-11-30"},
  {"op": "restoreJournalDay", "day": "2026-11-30"},
  {"op": "exportHandwriting", "journal": "2026-12-02", "format": "onePage"}
]}
```

No op writes on a journal day's page. A page's pieces carry no author, so words put there by an op
would read as his own in his journal, and a page's first save belongs to the box (it prints the
SWORD section and marks the day written). `addToPage`, `verseCards` and `convertHandwriting` refuse
a note on a journal day's page, and `leaf` refuses the day's leaf (moved after a verse, a private
page would show on that chapter). A passage he wants on the page he places with Add to note; an op
can cite it (`journalCite`).

Read with MCP `journal` or `wol journal`: the days written, one day (`today` or a date), its cited
passages and, when asked, its pages. `my_sermons` never lists a journal day. Code:
`native/WordsOfLife/Model/ClaudeOps+Journal.swift` (the ops, the day's parsing), `ClaudeOps.swift`
(`sermon(_:plan:)`, which refuses a journal day), `Model/JournalDays.swift` (the uid rule, the day's
turn, `ensureJournalDay`); tests in `native/Tests/ClaudeOpsJournalTests.swift`.
