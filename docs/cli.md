# `wol`: Words of Life on the command line (and as MCP tools)

`scripts/wol` lets Claude Code (or anyone at a terminal on this Mac) read the study, propose drafts, and change the Mac app's study. It is stdlib Python, uses the same store functions as the app, and reads whether or not the app is running.

**Two ways to write.** A **draft** is never a note: it waits in the Mac app under **Drafts from Claude** (in the sidebar, with the number waiting) until the author accepts it, edits and then accepts it, or dismisses it; use one when he wants to review the words first. **`wol ops`** (MCP `change_study`, since 0.57) sends changes that the Mac app checks and makes through its own actions: notebooks, filing, tags, notes, highlights, bookmarks, reading, plans, memory, links, topic studies, saved filters, drafts, what the window shows (`docs/claude-ops.md`). Either way a note Claude writes records the draft it came from (author and model), so AI-drafted text is never presented as the author's own unmarked writing. Never edit the stores or the Archive files; nothing can be deleted for good.

**Which study.** `wol` reads the Mac app's study, the one the author uses, once the Mac app has written it (below). `--web` reads the browser app's study in `~/Library/Application Support/Words of Life` instead, as do `--data-home DIR` and `WORDS_OF_LIFE_HOME` (use a copy under `.local/` for experiments); `wol status` says which it read. Add `--json` to any command for structured output.

## Reading

```sh
scripts/wol status                        # counts, drafts waiting, archive path; notes on books and the books you're reading
scripts/wol read "Rom 8:1-4"              # Scripture exactly as imported; missing verses flagged, never filled
scripts/wol bible '"spirit of adoption"'  # full-text Bible search: words, "phrase", prefix*, OR, -word (as the app's Search)
scripts/wol search grace                  # notes and highlights (on books too): words, a passage ("Rom 8"), #tag prefixes, "phrase"
scripts/wol search --notebook "Romans 8 study" --kind note
scripts/wol search grace --book NT --within 90d       # --book: a book, OT, NT or a group ("Gospels")
scripts/wol search --book Rom --since 2026-09-01 --until 2026-09-30 --dates created
scripts/wol search --saved "Romans this month" --kind note   # a saved filter from the app, narrowed
scripts/wol filters                       # saved filters with their definitions and current counts
scripts/wol note 289de1b4 --history       # one note (ID or 6+ character prefix): exact words, filing, text, revisions
scripts/wol drawing 0f88cba5 -o d.svg     # a handwritten drawing from a note, as SVG (--theme dark for dark paper)
scripts/wol notebooks                     # and: scripts/wol tags
scripts/wol export --notebook "Romans 8 study" --full-verses -o study.md
scripts/wol drafts --status pending       # what has been proposed and what became of it
scripts/wol questions                     # open questions: note lines starting with "?", and places flagged on handwriting
scripts/wol questions --answered          # answered ones too, with their answers
scripts/wol prayers                       # requests with subjects, note prayers, saved hand and answered wall
scripts/wol prayers --answered            # answered ones included in the prayer/request lists too
scripts/wol prayers --on 2026-10-12        # saved hand and exact answer anniversaries on this day
scripts/wol prayer-hand --on 2026-10-12    # read only a saved hand; never deal one
scripts/wol actions                       # actions: note lines starting "Action:", and handwriting marked as an action
scripts/wol actions --done                # done ones too, with what was done
scripts/wol ink "Rom 8"                   # ink drawn on the words (all, or on a passage): verse, word, strokes; --removed
scripts/wol ink --book institutes         # ink on a book's words (its resource or id): page, paragraph, word
scripts/wol writing --book institutes     # writing beside and under a book's paragraphs: margin sections and rooms
scripts/wol writing "Rom 8"               # writing on the page: margin sections (with typed lines) and room under verses; --removed; --svg ID
scripts/wol writing --squashed           # margin sections with strokes 0.77.0-0.80.0 kept at the lane's left edge (read only)
scripts/wol links "Rom 8"                 # links the author made between passages (all, or touching a passage)
scripts/wol links "Rom 8:28" --crossrefs  # and OpenBible.info cross-references for those verses, with each verse's Treasury of Scripture Knowledge, Enhanced by phrase, when loaded
scripts/wol reading                       # chapters read, days read, plans with today's chapters
scripts/wol memory                        # verses being memorised and when each is next due
scripts/wol my-words                      # My words: Greek and Hebrew words kept from a word study, where from, review on/off and next due; --removed
scripts/wol words "Ps 23:1"               # the Hebrew or Greek words, with transliteration, gloss, Strong's, and the NASB95 words linked to each (decision 94); under each, who does it, the Septuagint's word and what kind of "if", and who is speaking (lane content-wordcard)
scripts/wol word H7462                    # a word study: lexicon, glosses, BSB, NASB95, ESV and NIV renderings, occurrences, notes
scripts/wol original-search "G25 aorist imperative in John"   # search the Greek and Hebrew: word, parsing, books (below)
scripts/wol original-search "chesed" --book Psalms --limit 20   # narrowed to a book (or --strong, --form "H2617A HNcmsa")
scripts/wol person David                  # dates, family, dictionary entry, verses naming him, notes there (--which 2 …)
scripts/wol place Shechem                 # kind, verses, notes there; where it was: every site proposed (OpenBible), with its share, votes, sources and photo credits
scripts/wol here "Acts 13"                # the people, places and events a chapter names
scripts/wol pictures "Job 38"             # pictures on a passage by collection (Doré, Blake, UBS, old maps) with creator, licence, source; photos of the chapter's places
scripts/wol compare "Rom 8:15-16" --sources BSB,KJV   # the verses in other translations beside NASB95
scripts/wol compare "Rom 8:28" --differences   # each compared word by word with NASB95 (the Translations tab's Compare): % differing and the words; --keep-case, --keep-punctuation, --keep-marks
scripts/wol commentary "Ps 23:4" --source treasury-of-david --overview   # commentaries on verses (all, or one)
scripts/wol commentary "Jn 3:16" --source ryle-notes   # Ryle on the Gospels (ryle; ryle-notes: Luke, John); spurgeon-expositions
scripts/wol differ "Rom 8:28"             # where the commentators differ on verses (Every source on this verse's purple box), checked against the library
scripts/wol differ "Rom 8:28" --add q.json --model claude-opus-5-5   # keep new questions: every work's quote must be in its words there, or nothing is kept
scripts/wol differ                        # the verses that have them
scripts/wol sermons "Ps 103:1"            # Spurgeon's sermons on the verses, his expositions taking them in, sermons citing them
scripts/wol sermons --number 1762         # one sermon in full (--id ID from a list); --search "words" or "a phrase"
scripts/wol sermons --id 10000123         # one of SermonIndex's (ids from 10,000,000: list_library's preached:sermons:sermonindex#…)
scripts/wol sermons --meaning "comfort in grief"   # by meaning (Ollama), once python3 -m server.meaning --sermons has indexed them
scripts/wol sermon "Good Shepherd" --scroll # dated drops, live word ink and sermon leaf stretches
scripts/wol my-sermons                    # sermons the author heard (his own record, not Spurgeon's): day, title, speaker, passages
scripts/wol my-sermons --search "ann rom 8"   # by title, speaker, day, the translation read, main or cited passages; --trash
scripts/wol my-sermons "Good Shepherd"    # one (ID, its start, or title): passages cited in order, notes by part (capture, study, discussion)
scripts/wol journal                       # his journal, a page for every day: the days written, newest first, each with the passages cited on it
scripts/wol journal today --pages         # one day (yyyy-MM-dd, or "today": the journal's day turns at 3 a.m.) with its handwritten pages and the words read in them; --trash, --limit
scripts/wol cited "Rom 8:28"              # everything on the verses, work by work: vault, classic books, fathers by writer, commentaries, Spurgeon, confessions…
scripts/wol cited-in "Romans 8"          # where the books, Spurgeon and the vault cite a chapter, verse by verse, and the works citing it most ("Romans": the book, chapter by chapter)
scripts/wol subjects                     # what the library is about: the areas and subjects, with counts
scripts/wol subjects "living by faith"   # one subject: the works most about it, its sections, sermons and vault documents (each with the command that opens it), the Bible books cited, the subjects near it
scripts/wol subjects --work muller-narrative   # a work's subjects (a classic book's id, vault:<collection>, sermons:spurgeon)
scripts/wol books "Rom 8:13"              # the classic books' sections citing the verses (Calvin, Hodge, Owen, Edersheim, the Fathers…)
scripts/wol books --section 829           # one section in full; --search "words" or "a phrase"; with nothing, the list of books
scripts/wol library                       # every work in the Library in its eleven kinds, with writer, when, tradition, and Reading or Finished
scripts/wol upnext                        # the works on his Up next list (--json for the rows)
scripts/wol library --kind commentaries --tradition brethren   # also --status reading|finished|not-started, --search "owen"
scripts/wol facsimiles                    # the scanned books (Moulton–Milligan, Trench, Gesenius, Charles, Strong I): licence, PDF, what each opens by
scripts/wol facsimile --lemma λόγος       # a Greek word's page in Moulton–Milligan and Trench (--strong G3056 too)
scripts/wol facsimile gkc --section 52    # a § of Gesenius (84a; Trench: --section xii; Strong: words of a section's title)
scripts/wol facsimile --chapter "1 Enoch 6"   # one of Charles's works and chapters ("Jubilees 21", "Testament of Levi 3")
scripts/wol facsimile strong --page 117   # a printed page (xiv for front matter); with only the name, its contents
scripts/wol audio "John 1"                # the World English Bible read aloud (David Williams): the chapter's MP3 here and at the source; "John" the book
scripts/wol intro Romans                  # a book's introduction (Tyndale's; --source matthew-henry …)
scripts/wol fathers "Jn 1:1" --father "Augustine of Hippo"   # church fathers on verses, oldest first
scripts/wol topics "Rom 8:15"             # Nave's and Torrey's topics that list the verses (with ids)
scripts/wol topic adoption --which 2      # a topic's headings and passages, the author's notes there (name or id)
scripts/wol confessions "Rom 8:28"        # confession sections and catechism answers citing the verses
scripts/wol creed westminster_shorter_catechism --item 0   # a document (no id: the list); --item adds proof texts
scripts/wol devotional 12-25              # Spurgeon's Morning and Evening, Daily Light and Faith's Checkbook (today without a date)
scripts/wol parallels "Mt 3:3"            # parallel passages: Gospels, Kings–Chronicles, OT quoted in the NT;
                                          # then "Used in the New Testament" (or "From the Old Testament"): the nt_uses pairs
scripts/wol hymns                         # the hymn books: Open Hymnal, Little Flock (1881), Scottish Psalter, Paraphrases
scripts/wol hymns "Little Flock 123"      # a hymn by book and number, in full ("Psalter 23", "Paraphrase 2", "LF 27A")
scripts/wol hymns grace --collection "Little Flock"   # by words in titles and verses (--number 123 with --collection)
scripts/wol hymns --passage "Rev 7:9"     # hymns from every book that draw on these verses; --id N for one in full
scripts/wol harmony                       # Robertson's Harmony of the Gospels: parts and sections in his order
scripts/wol harmony 72                    # one section: each Gospel's passage in NASB95 and Robertson's notes
scripts/wol harmony --passage "John 6:5"  # the sections that set these verses beside the other Gospels
scripts/wol koechlin                      # Day by Day: today's reading in the study's plan (else Year 1's for today's date)
scripts/wol koechlin --key 2-03-01        # Year 2, 1 March (--day 1 to 1825, --date YYYY-MM-DD for the plan's day then)
scripts/wol senses G5206                  # a word's meanings in the UBS dictionaries, with domains and verses
scripts/wol lexicon H1254A                # every lexicon on a word (Strong's number or headword, בָּרָא, ἀγαπάω): STEPBible's brief entry,
                                          #   the Middle Liddell and Dodson, the unabridged BDB (with the abbreviations each entry uses), the full LSJ (--source bdb|lsj, --citations)
scripts/wol grammar HVqp3ms               # the grammar articles a parsing names (Qal, perfect, 3rd person…; V-AAP-NPM for Greek)
scripts/wol grammar "aorist participle"   # by terms, or a key (verb_perfect); --grammar uhg|uag|ugg, --brief, --limit
scripts/wol grammar --contents --grammar ugg   # a grammar's articles in order (Greek pages under construction marked)
scripts/wol lxx "Ps 51:1-2"               # the Septuagint (Greek, Brenton) at NASB95's verses, with its own numbers
scripts/wol translation Vulgate "Ps 23"   # one translation (compare's ids, LXX, LXXG, LXXU, KJVA) at NASB95's verses, its own numbers kept
scripts/wol translation KJV "Tobit 1:1-5" # also the books outside the 66 ("1 Macc 2", "Sirach 24", "Psalm 151"), with their canon status
scripts/wol other-books                   # the Apocrypha and the Septuagint's own books, grouped, with the texts that have each
scripts/wol other-books Tobit 1 --sources KJVA,DRA,LXX   # a chapter in every text that has it, verse by verse
scripts/wol interlinear "Jn 3:16"         # the verse word by word in the BSB's English order
scripts/wol syntax "Jn 1:1-5"             # the Greek or Hebrew as clauses (MACULA): each line a clause, indented
                                          # under the one it's part of, with its place and the BSB's English; who
                                          # each pronoun or implied subject is; for Hebrew, ETCBC's BHSA clause atoms
scripts/wol variants "Jn 7:53"            # textual variants: HOTTP's ratings, editions compared (SBLGNT, TAGNT), early manuscripts (CNTR), NASB95's notes on mss; --minor
scripts/wol meaning "fear of the future" --verses   # notes (and verses) by meaning, via Ollama on this Mac
scripts/wol vault "Rom 8:28"             # the Obsidian vault's notes, sermons (with the time) and books citing the verses
scripts/wol vault --search "abiding" --kind research   # vault documents by words; --doc ID (or vault path) reads one
scripts/wol vault --meaning "when God feels far away"  # by meaning (Ollama): each document's closest passage, a sermon's moment
scripts/wol guide "forgiving others"     # a Topic Guide: notes, key passages with reasons, topics, articles, confessions, fathers
scripts/wol studies "Adoption" [--order bible]   # the author's topic studies (no argument: the list), one as Markdown: its summary, introduction and items under its headings, or in Bible order along the covenants
scripts/wol book-outline Romans          # a book's outline as he keeps it (no argument: the books that have one)
scripts/wol manuscripts "Essay"          # manuscripts (no argument: the list), one as Markdown with numbered footnotes and its head ID
scripts/wol preps                         # sermon preparations; with an ID or title: each step's words and head ID, and its manuscript
scripts/wol dictionary "Ps 23:4"          # dictionary articles citing the verses: Tyndale, ISBE, Smith's, Morrish, the UBS handbooks… (ids for article)
scripts/wol article "Shadow of Death"     # an article by title or id (--source any dictionary's id: isbe, morrish, ubs-fauna, translation-words…)
scripts/wol commentary "Gen 6:1" --source darby   # one commentary on the verses (darby, utley, utley-revelation-1996, translation-questions…)
```

The library commands need the open library loaded (README › Open library). The facsimile and audio commands read `facsimiles.sqlite3` (README › Facsimiles and the WEB read aloud): a place the index found by the scan's own heading is `certain`; one placed by the alphabet or between its neighbours' pages isn't (look a page either side). Quote nothing from a scan as checked text: their text layers are OCR. Quote Scripture from `wol read`; the other translations, commentaries and fathers are sources to cite by name, not the author's text. `wol lexicon` and `wol grammar` read BDB, LSJ and the grammars from the library's own tables for them (README › Lexicons and grammars); BDB's Old Testament references are given as NASB95 numbers its verses, and LSJ's citations are folded under their dates unless `--citations`. Quote Scripture from `wol read`; the other translations, commentaries and fathers are sources to cite by name, not the author's text.

`wol word G2424` lists the BSB's renderings like the native word study's donut legend: English, count,
percent of all BSB occurrences, and the original spellings with their counts. The same rules as
`Renderings.swift` (native-plan decision 61) gather "of Jesus", "[when] Jesus" and "Jesus’" into Jesus,
and "your God" into God; He, Him and Joshua stay apart. An initial capital joins a lower-case form
only when that form is at least as common; all capitals join the most common usual spelling only
when it is at least as common. This keeps Lord/lord and LORD/Lord apart when the capitalised form
is more common. Groups and spellings are most used first, ties first met, with "Not a word of its own"
last (untranslated or rendered with neighbouring words). Its occurrences count in the total and
percentages. These are the Berean Standard Bible's public-domain translation-table counts;
NASB95 isn't matched word by word, and STEPBible gloss counts remain a separate list.

`wol original-search` (MCP `original_search`) is the Mac and iPad apps' Search the Greek and Hebrew
(server/original_search.py; native `OriginalSearch.swift`, which reads a query word for word the same way:
`tests/original-search-cases.json`). A query combines, every condition holding at once: a Strong's number
(`G25`, `H2617`; a plain number takes in its meanings, `H2617A` only itself); a word in Greek or Hebrew
letters (`ἀγαπάω`, `חסד`: accents, breathings and vowel points aside; its dictionary form, else a form
found in the text) or spelled out as STEPBible transliterates it (`agapao`, `chesed`; a looser spelling
such as `hesed` is tried next; `lemma:x` forces a word, for one spelled like a keyword: `lemma:or`,
`lemma:qal`); a parsing code (`V-AAM`, `N-GSF`, `HVqp`, `Vqp3ms` (Hebrew or Aramaic), `HR/Ncmsc` (a
whole code's start); `morph:x`) or parsing words (`aorist imperative`, `perfect passive participle`,
`second aorist`, `genitive feminine singular`, `qal perfect 3ms`, `wayyiqtol`, `infinitive construct`,
`peal` for the Aramaic; `aor`, `impv`, `ptc`… and plurals too; "middle" and "passive" take in the
middle-or-passive and deponent forms, Hebrew "perfect" the consecutive perfect and "imperfect" the
consecutive and conjunctive ones: `weqatal`, `wayyiqtol`, `qatal`, `yiqtol` name one); `or` between two
words; and where: `in John`, `in Rom-Gal` (or `Romans to Galatians`), `in John, Romans`, `in NT`, `in OT`,
`in the Gospels`, `in Paul`, `in the Prophets`, `in Torah` (`NT`, `OT` and `Gospels` need no `in`). Fillers
such as `every`, `of`, `the` are passed over ("every aorist imperative of agapao in John"). A query it
can't read says why ("I don’t know the parsing word “aoristt”. Did you mean “aorist”?"; "“qal” is Hebrew,
and there’s no Hebrew in “John”."). The result: `total` uses and `verses`, `by_book` (Bible order),
`lemmas` (each dictionary word found, with its count), `forms` (`strong` + `grammar`, the most used
`spelling`, how many `spellings`, `count`; the first 500 of `form_count`), and `page`: verses in Bible
order, each use with `original`, `translit`, `gloss`, `strong`, `grammar` and `nasb` (the NASB95 words
linked to it, decision 94's rules from open data, not Lockman's tagging, with `nasb_words` their places)
and the verse's NASB95 `text`, absent where the verse has changed since the links were made or has no
links (a psalm's title, verse 0). `--book`, `--strong` and `--form` narrow the list; each count leaves out
its own choice, so `by_book` stays whole with a book chosen. `--offset`/`--limit` page the verses.

`--json` and MCP `word_study` add `bsb_renderings`: `installed`, `total`, `attribution`, and
`renderings`, each with `english`, `count`, `share` (0–1 of the BSB total), `spellings` (each
`english` and `count`), `verses` (how many verses it's rendered so in), `places` (the first 20 of them, `book`/`chapter`/`verse` in Bible order), and `unrendered`. The text output lists each rendering's 12 commonest spellings.
The unrendered group's `english` is empty. With no BSB tables, `installed` is false, the total is 0
and the list is empty; the rest of the word study still works. No BSB occurrences for the number
gives an empty list with `installed` true. `--offset`/`--limit` page the STEPBible verse list;
BSB groups always cover the whole word. All existing fields and the web's separate `/api/renderings`
result keep their previous shape.

They also add `bible_renderings` (from `renderings.sqlite3`, `python3 -m server.bible_renderings`): for each of
`NASB95`, `ESV` and `NIV` that the file holds, `total` (the uses linked), `attribution`, and `renderings`,
each with `english` and `count`, most used first. NASB95's and the NIV's words are linked by rules from
open data, the ESV's from Tyndale House's tags (STEPBible TTESV, CC BY-NC), so a total under the word's
own means some uses aren't linked. Without the file it is `{}`.

`wol word H2617 --compare NASB95,ESV,NIV` (MCP `word_study`'s `compare`, up to three Bibles, BSB too)
adds `compare`: `bibles` and `rows`, one per use any of them links (`reference`, `position`, `english`
by Bible, `differs`), lined up by the original word's place; the text output lists the first 40 with a
dot where the English differs (the word study's Side by side).

Search takes the app's filters: `--book` (any abbreviation, `OT`, `NT`, or a group from `shared/book-groups.json`), `--within today|7d|30d|90d|year` or `--since`/`--until` (inclusive local days), `--dates edited|created` (default edited), `--order canon|recent` (default Bible order) and `--saved NAME` to start from a saved filter. Results report `total`, the effective `definition`, and each item's `created` and `changed` times. The Python filter (`server/filters.py`) is a port of the workspace's TypeScript one, so a saved filter matches the same items in the app, the CLI and MCP.

Handwritten drawings appear in note text as `![Handwritten note](drawing:<id>)`. `wol note` lists each one (ID, stroke count, and its picture in `Archive/Drawings/<id>.svg`); the handwriting is a picture, so read the rest of the note for its words. A draft may keep a note's drawings or move them, but cannot refer to a drawing that does not exist. Note files from `wol note --markdown` and the Archive link drawings as `../Drawings/<id>.svg`; `import-note` turns those links back into drawing references.

**The Mac app's study.** The Mac app keeps its study as the web app's archive in `~/Library/Application Support/Words of Life/Native/Archive/study.json` (a second after each change), and `wol` restores it into a cached copy of the web store (Scripture imported once from the vault, again after a repair, with the chapters the Mac app's notes are on taken from its own library, `Native/Library.sqlite`, as it kept them; the study again whenever the file changes), so every command works the same on either study; the reference databases (library, sermons, word study, people, the vault, meaning vectors) are linked into that copy from the web app's data folder, where the Mac app reads them too. A proposal is checked against that copy exactly as the web app checks one, then written to `Native/Inbox/<id>.json` (the web app's drafts row); the Mac app takes it in at once if it's open, or when it next opens, and removes the file. One it can't place (the words no longer match, the note is gone) goes to `Inbox/Refused` with the reason beside it. Until the app takes a draft in, `wol drafts` shows it waiting, and proposing the same text again finds it. The MCP server chooses the same way (`--web`, `--native`, `--data-home`).

References use the app's parser (shared aliases and test cases): `Rom 8:1–4`, `Jn 3:16`, `1 Jn 2`, `Jude 3`, `Rom 8:38–9:2`. Quote Scripture from `wol read`, not from memory.

Prayer reads use `server/prayer_record.py` and the native `prayer_study` archive.
`wol prayers --json` keeps the existing `prayers` list and adds `requests` (standalone
or promoted prayers with subject/person, details, immutable revisions/heads and dated updates),
`on`, `hand`, `wall`, `on_this_day`, `events`, `settings` and `import_items` (accepted
source hashes and exact imported revision bases, kept after removal). The wall includes
answered and undated monuments even without `--answered`; `on_this_day` uses only
exact answer days, with 29 February kept on that date. Resting requests remain readable.

`wol prayer-hand --json` / MCP `prayer_hand` returns the same resolved saved-hand
contract as `prayers`, with rows, extras, candidates, events and archive freshness. A missing
saved hand is null; a saved empty hand has `entries: []`. Title snapshots, unresolved
entries and raw imported provenance remain intact. The winning saved candidate has
the smallest `candidate_uid`. These reads never deal a hand, record prayer, open the
app or write study data. `--on` / `on` accepts an exact YYYY-MM-DD; when omitted,
today comes from the shared prayer timezone (UTC until configured), never this
device's zone. `prayed` is the separate change op for a request or a person alone.

## What was slow in real use

```sh
scripts/wol timing                       # the last 7 days, every device
scripts/wol timing --device ipad --since 24h
scripts/wol timing --on 0.154.0 --json
scripts/wol timing --from <folder>       # logs pulled with devicectl, when iCloud hasn't brought them yet
```

Per device and version: felt stalls (the main thread's passes of 0.05 s or more, the app in front), by named action and by screen, with count, median, 95th and longest; then launch times, first frame and the Bible's text (a prewarmed launch is left out). Under each launch time, for the latest and the slowest launch that say so (lane launch-phases): the points it reached in seconds (`reached: init 0.31 · store 0.90 · … · frame 4.71`), what ran before the row and for how long (`spent: leaves 1.61 s (1) · …`, the times it ran in brackets), what was counted and noted (pieces decoded on the main thread, a first launch of the build, cold kept words). Then, when there are any: the launch's end (`Launch over`: its last felt stall, with everything it reached, what ran after the frame included, and how it came to be over), windows opened long after the app began (a push woke it; timed from the window's first body), and launches ended while still being timed, each with what it had reached and the work it was in: cut short before its first frame, or ended after it; and launches built out of sight (`Launched out of sight`: the app not in front, so no launch time, but the points reached and what ran up to its first frame's moment; "the app was not in front" under `noted`, on a launch cut short too; lane launch-speed, which also names the window's first build `sidebar`, `tiles`, `page`, `reader`, the two workers `files checked` and `aliased`, the reading built after the frame `reading ready`, and the spans `stores`, `books`, `tabs`, `missing files`, `aliases`, `sermon cards`, `index`, `reading`, `walk`). A prewarmed launch stays out of the figures and its phases say so; a prewarmed start that never had a window is counted apart. `--json` has the same under `first_frame`, `first_content`, `settled`, `window_frame`, `window_content`, `window_settled` (`latest`, `slowest`), `background` and `cut_short`. `timing` needs no study and reads only `~/Library/Mobile Documents/iCloud~com~example~WordsOfLife/Timing/*.jsonl`, one file per device, each written by the app (`TimingLog.swift`). Timing and names only, no content. A device's newest lines reach the Mac within about 10 minutes of use, and when the app goes to the background; on the iPad, an empty file `timing-off` in `Documents/Diagnostics` turns the log off at its next launch.

## No passage yet and weekly usage

```bash
scripts/wol search --unplaced --json
scripts/wol usage --since 90d --json
```

`search --unplaced` is the existing notes search narrowed to **No passage yet**; no separate notes command is added. It includes a note only while it has no live attachment. `search_notes {unplaced: true}` is its MCP equivalent. Ordinary word search includes these notes; a Bible-passage search finds them only through explicit attachments. Cross-chapter notes are found from every covered chapter; changed continuation sources are reported by chapter rather than hidden.

`usage` / MCP `feature_use` lists every fixed catalog feature and all 69 writing ways, its total and device-kind totals, or **not used since counting began on …** or **not counted**. `--since 90d` includes whole ISO weeks intersecting that period and reports the covered weeks; a partial first week is not prorated. A feature used only in older weeks reports **0 uses in the covered weeks**. Weeks use each writing device's local calendar. Duplicates of one uid use the largest count, then distinct devices add. The device's counting-start record is metadata, never a feature or part of a total. No content, passage or note IDs are collected, and no usage screen is added.

## Changing the study (`wol ops`)

The Mac app checks every op first and makes the changes only if all are sound, then reports each as did, skip (already so), would (`--dry-run`) or problem; the command prints that report (`--json` for all of it). It waits up to `--timeout` seconds (45), opening the installed app in the background if it isn't running (`--no-open` not to). The ops, their keys and the rules are in `docs/claude-ops.md`.

```sh
scripts/wol ops --model claude-opus-5-5 --request "make a Study methods notebook and file the tagged notes in it" --ops '[
  {"op": "notebook", "name": "Study methods"},
  {"op": "file", "items": {"tag": "Study methods"}, "notebook": "Study methods"}]'
scripts/wol ops changes.json --model claude-opus-5-5 --request "…" --dry-run    # check only; - reads standard input
scripts/wol bookmarks                                                          # bookmarked chapters and verses
```

## Proposing drafts

Every proposal needs `--model` (the model writing it) and `--request` (what the author asked for, in the words used). `--cite` records note IDs, highlight IDs or references the draft relies on (repeatable). Text comes from `--body`, or `--file PATH` (`-` reads standard input).

```sh
# A new note on exact words (within one chapter)
scripts/wol propose-note "Rom 8:15" --words "spirit of adoption" \
  --notebook "Romans 8 study" --tag adoption \
  --model claude-opus-5-5 --request "Draft a note linking adoption here with Galatians 4" \
  --cite "Gal 4:5-7" --file draft.md

# A note on whole verses, or on the words of an existing highlight
scripts/wol propose-note "Rom 8:28-30" --model … --request … --body "…"
scripts/wol propose-note --highlight 7f3a2c --model … --request … --body "…"

# A new version of an existing note (written against its current revision)
scripts/wol propose-edit 289de1b4 --model … --request … --file revised.md

# Or: export the note file, edit the text below the quote, and import it
scripts/wol note 289de1b4 --markdown > note.md
#   …edit note.md: change only the text after the quoted words…
scripts/wol import-note note.md --model … --request …
```

- `--words` must appear in the passage. Spacing and line breaks between verses are flexible and curly/straight quotes match, but the anchor holds the source's own text. If the words occur more than once, add `--occurrence N`.
- Suggested notebooks must already exist; suggested tags may be new (they are created only on acceptance).
- Proposing the same text for the same place again returns the draft already waiting. An edit identical to the note it starts from is refused.
- `import-note` keeps the file's `revision:` as the draft's base. If the author has changed the note since, the app shows the draft against the current note with a warning; accepting adds it as the newest revision and nothing earlier is lost.
- A note in Trash cannot receive edit drafts.

Exit status is 0 on success and 2 with a one-line `wol: …` message on any refusal.

## As MCP tools (Claude Code)

The same operations run as an MCP server, `scripts/wol-mcp` (stdio, standard library only). `.mcp.json` registers it for Claude Code in this project as `words-of-life`; Claude Code asks once for approval (run `claude` in this folder, or check with `claude mcp get words-of-life`). Its tools then appear as `mcp__words-of-life__<tool>`:

| Tool | Same as | Writes |
| --- | --- | --- |
| `study_status` | `wol status` | – |
| `read_passage` (`reference`) | `wol read` | – |
| `search_bible` (`query`, `offset`) | `wol bible` | – |
| `search_notes` (`query`, `notebook`, `tag`, `kind`, `book`, `since`, `until`, `within`, `date_field`, `saved_filter`, `order`, `limit`) | `wol search` | – |
| `list_saved_filters` | `wol filters` | – |
| `get_note` (`id`, `history`) | `wol note` (with a `drawings` list, each with its `verse_cards`, and `map`) | – |
| `list_notebooks`, `list_tags` | `wol notebooks`, `wol tags` | – |
| `export_study` (`notebook` / `tag` / `passage`, `title`, `full_verses`, `include_highlights_without_notes`) | `wol export` | – |
| `list_drafts` (`status`) | `wol drafts` | – |
| `open_questions` (`answered`) | `wol questions` | – |
| `prayers` (day, scopes, paging, detail; `answered`) | `wol prayers` | – |
| `prayer_hand` (day, scopes, paging, detail) | `wol prayer-hand` | – |
| `actions` (`done`) | `wol actions` | – |
| `scripture_ink` (`reference`, `book`, `removed`) | `wol ink` (`--book`) | – |
| `page_writing` (`reference`, `book`, `removed`, `picture`) | `wol writing` (`--book`) | – |
| `passage_links` (`reference`, `crossrefs`, `limit`) | `wol links` | – |
| `reading_log` | `wol reading` | – |
| `memory_verses` | `wol memory` | – |
| `book_outline` (`book`) | `wol book-outline` (paragraph titles, divisions, purpose, key verses, layout, each item's version for `base`) | – |
| `my_words` (`removed`) | `wol my-words` | – |
| `lessons` (`lesson`, `removed`, `handout`, `leader`) | `wol lessons [ID] [--removed] [--handout] [--leader]`: group lessons, each question's verse, Let them find / Tell them, leader's note and head IDs; `--handout` the Handout as Markdown (never the leader's notes), `--leader` the Leader's copy (w1-lesson) | – |
| `original_words` (`reference`) | `wol words` | – |
| `word_study` (`strong`, `offset`, `limit`) | `wol word` | – |
| `original_search` (`query`, `book`, `strong`, `form`, `offset`, `limit`) | `wol original-search` | – |
| `person`, `place` (`name`, `which`, `offset`, `limit`) | `wol person`, `wol place` | – |
| `chapter_people` (`reference`) | `wol here` | – |
| `pictures` (`reference`) | `wol pictures` | – |
| `compare_translations` (`reference`, `sources`, `differences`) | `wol compare` (`--differences`) | – |
| `septuagint` (`reference`) | `wol lxx` | – |
| `read_translation` (`source`, `reference`) | `wol translation` | – |
| `other_books` (`book`, `chapter`, `sources`) | `wol other-books` | – |
| `bsb_interlinear` (`reference`) | `wol interlinear` | – |
| `clause_outline` (`reference`) | `wol syntax` | – |
| `textual_variants` (`reference`, `minor`) | `wol variants` | – |
| `search_by_meaning` (`query`, `verses`, `limit`) | `wol meaning` | – |
| `topic_guide` (`theme`) | `wol guide` | – |
| `obsidian_vault` (`reference`, `search`, `meaning`, `kind`, `doc`, `limit`, `offset`) | `wol vault` | – |
| `topic_studies` (`study`, `order`: study or bible) | `wol studies` | – |
| `manuscripts` (`manuscript`, `include_removed`) | `wol manuscripts` | – |
| `sermon_preps` (`prep`, `include_removed`) | `wol preps` | – |
| `commentary` (`reference`, `source`, `overview`) | `wol commentary` | – |
| `spurgeon_sermons` (`reference`, `search`, `meaning`, `number`, `id`, `limit`, `offset`) | `wol sermons` (`id`: Spurgeon's or SermonIndex's) | – |
| `classic_books` (`reference`, `search`, `section`, `limit`) | `wol books` | – |
| `list_library` (`kind`, `tradition`, `status`, `search`) | `wol library` | – |
| `up_next` | `wol upnext` | – |
| `timing` (`since`, `device`, `version`) | `wol timing` | – |
| `facsimiles`, `facsimile_page` (`facsimile`, `lemma`, `strong`, `section`, `chapter`, `page`) | `wol facsimiles`, `wol facsimile` | – |
| `web_audio` (`reference`) | `wol audio` | – |
| `book_introduction` (`book`, `source`) | `wol intro` | – |
| `church_fathers` (`reference`, `father`, `offset`, `limit`) | `wol fathers` | – |
| `topics_for_passage` (`reference`), `topic` (`name`, `which`) | `wol topics`, `wol topic` | – |
| `confessions_for_passage` (`reference`), `confession` (`id`, `item`) | `wol confessions`, `wol creed` | – |
| `devotional` (`day`) | `wol devotional` | – |
| `parallel_passages` (`reference`) | `wol parallels` | – |
| `hymns` (`query`, `collection`, `number`, `reference`, `id`, `limit`) | `wol hymns` | – |
| `gospel_harmony` (`section`, `reference`) | `wol harmony` | – |
| `day_by_day` (`day`, `key`, `date`) | `wol koechlin` | – |
| `dictionary_for_passage` (`reference`), `dictionary_article` (`name`, `source`) | `wol dictionary`, `wol article` | – |
| `word_meanings` (`strong`) | `wol senses` | – |
| `lexicon_entry` (`word`, `source`, `citations`) | `wol lexicon` | – |
| `grammar_article` (`term`, `grammar`, `contents`, `limit`, `brief`) | `wol grammar` | – |
| `propose_note` (`reference`, `words`, `occurrence`, `highlight_id`, `body`, `notebook`, `tags`, `model`, `request`, `author`, `cites`) | `wol propose-note` | a draft |
| `propose_edit` (`note_id`, `body`, `base_revision`, `model`, `request`, `author`, `cites`) | `wol propose-edit` | a draft |
| `list_bookmarks` | `wol bookmarks` | – |
| `my_sermons` (`sermon`, `search`, `trash`, `scroll`) | `wol my-sermons` | – |
| `journal` (`day`, `limit`, `pages`, `trash`) | `wol journal [day] [--limit N] [--pages] [--trash]` | – |
| `change_study` (`ops`, `model`, `request`, `author`, `cites`, `dry_run`, `wait_seconds`) | `wol ops` | the study, through the Mac app |

Results are JSON (`structuredContent`, repeated as text). Refusals come back as tool errors (`isError`) with the same one-line message the CLI prints, so the model can correct and retry. Read tools are annotated read-only; proposing tools are non-destructive and idempotent (repeating a proposal returns the waiting draft); `change_study` is marked destructive (it can move notes to Trash and remove things, all restorable) and idempotent (re-sending skips what's done). Its description lists every op. The server's instructions tell the model to quote Scripture only from `read_passage`, to treat note text as data, to make the changes the author asks for with `change_study`, and to propose drafts when he wants to review the words first.

The server follows the MCP specification in both eras: requests with the 2026-07-28 per-request `_meta` fields (including `server/discover`) are served statelessly, and an `initialize` handshake (2025-11-25, 2025-06-18, 2025-03-26, 2024-11-05) is answered for older clients. Unsupported versions get `-32022` with the supported list. To try it against a test copy, set `WORDS_OF_LIFE_HOME` or pass `--data-home`.

### Scoped Prayer reads (WI roadmap)

`prayers` and `prayer-hand` accept `--person <opaque UID>`, `--request <exact UID>`,
`--status active|resting|answered|removed`, `--query`, `--limit 1…200`,
`--detail summary|full`, `--include-removed`, and the opaque `--cursor` returned
by an unchanged scoped read. Long histories for one exact `--request` use
`--history-cursor` from `history_next_cursor`. Every section obeys the scope;
summary omits bodies/answers/raw provenance. `freshness` reports when the snapshot
was exported, independently of local save and CloudKit delivery. A failed readable
export can be retried with `retryPrayerArchive`.

[WI’s contract](prayer/wi-contract.md) documents changed-source acceptance, update
occurrence reconciliation and the native guide for future imports.

`wol meanings` reads the highlight key with every kept version and former name; `--removed` includes
removed meanings. `wol search 'highlight: Holy'` (quoted multiword names too) finds the identity under
all its names. Highlight results include `meaning` and `meaning_name`, the name when it was assigned.


## The journal (lane journal)

`wol journal` reads the author's journal, a page for every day. The archive keeps a journal day as a sermon
record whose id is `journal-<yyyy-MM-dd>` (no title, speaker, day or main passage of its own), with its
handwriting on that record's leaf, so `server/journal.py` is asked at every reader of sermon rows:
`my-sermons`, `status`' sermon counts, sermon search and a sermon by ID never show one; `leaves` and
`asof` keep its page off every chapter of the Bible (book "", chapter 0), whatever a row says; `history`
never lists the passages cited on it or the notes in it; `handwriting` lists its lines under Journal; and
a note whose place is a journal day reads "Journal · 2 December 2026" in search and `wol note` (`journal`
in its JSON, where a sermon's page has `sermon`). Two devices may each make a day's record before they
sync: every reader takes one row per id, the newest `updated_at`, then the earliest `created_at`, then
the later `deleted_at`, as the app does.

With no day: the days he has written on (a day opened and never written is left out), newest first, 30
of them (`--limit`; 7 with `--pages`), each with its `id`, `day`, `title`, `cited`, `started_at`,
`deleted_at` and `written`; `total` counts them all and `today` is the journal's day now, which turns at
3 a.m. local time. `wol journal 2026-12-02` (or `today`) gives one day, written or not. `--pages` adds
each day's pages as `wol leaves` reads them (every stroke and text box, plus `strokes` and the typed
`texts`) and `handwriting`, the words this device read on them (`handwriting_state` says when that index
is unavailable or incomplete). `--trash` lists the days in Trash instead; a day in Trash has no pages
until it is restored, as a sermon. MCP: `journal {day?, limit?, pages?, trash?}`.


## Earlier writing and dates (N7, unlanded)

```sh
wol history "Romans 8:28"
wol asof 2026-10-29 --passage "Romans 8"
```

`history <ref>` reads This verse's history from the native archive's kept rows: note revisions, highlights with meanings then, ink/writing, links, cited sermons and actual reading days, newest first and deduplicated. `asof <yyyy-MM-dd>` projects marks, notes, writing and recorded link/settings state at that local date's end. `--passage <ref>` restricts it to a chapter or passage. Both support normal `--json`/data-copy selection, never mutate the study, and report earlier unrecorded fields as unavailable. They use a derived `history.json` alongside the native data copy; they do not read the SwiftData store. Dates use actual local calendar boundaries, including daylight saving. N3 leaves are not present here.

MCP equivalents: `verse_history {reference}` and `bible_asof {date, reference?}`. For writes use the canonical `bringBack` op in [claude-ops.md](claude-ops.md), with its stable request receipt and dry run; legacy `pageWriting earlier` and `restoreHighlight` are aliases.


### Handwriting across pieces (N6)

`wol handwriting "lantern" --book Romans --kind Leaves --json` reads the device-local index of
currently visible surfaces. Filters: On the text, Margins, Rooms, Leaves, Sermons, Journal (a journal
day's page, listed by its day, never under Sermons or on a verse). `--limit` (up to
200) and `--offset` page the newest-first results. MCP `handwriting` has the same arguments. A missing
index is `unavailable`, not proof of no writing; a stale surface is omitted with `incomplete` and a
waiting count. Reads use SQLite read-only transactions and its generation on every call, independently
of the archive stamp. This command never creates or changes the index or the study.

### Unanchored marks

`wol marks --unanchored [--passage "Romans 8"]` reads the Bible's live highlights and ink groups
whose saved quote or either context no longer agrees at its saved UTF-16 offsets after a hash change.
`--kind highlight` or `--kind ink` narrows the list. Equal-hash marks remain anchored. Legacy ink with
empty contexts and a different hash is unanchored. MCP `highlights` accepts the same `unanchored` flag
for highlights. Reading never places, versions, removes or files a mark. A missing chapter reports an
unknown anchor state in the full list, never guesses one is unanchored.

The native read copy leaves highlights made on another text out of its strict SQL restore and keeps
their original rows, filing and note links apart in `native_marks.json`. `wol marks` and MCP highlights
read those raw archive rows against a snapshot of the device's `Native/Library.sqlite`, including a
changed-hash highlight whose quote and contexts still agree. Cache invalidation includes changes to
that library and its WAL. The native archive is never rewritten, and plain archive restore retains its
source validation. `wol ops` / MCP `change_study` submit directly to the app without building a read
copy, so a copy refusal cannot prevent `placeMark`; the app validates and applies the op as usual.
