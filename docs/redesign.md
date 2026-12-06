# The redesign: The Annotated Study (2026-10-09)

The author looked at seven directions for how the Mac and iPad app could look (the redesign board,
(link withheld): six design studios redrew the Mac reader on
Romans 8, Today, the word study for "foreknew" and the iPad in church, and Codex mixed the best of
them as a seventh) and chose **7, The Annotated Study**. His notes on the board, as he wrote them:

> 5. illumated barnes in full is super cool. The 2. lectern sidebar on the macreader I really like,
> I also like the top one for 7 so maybe make it so I can choose to open the side one to replace the
> top at certain screen size of bible. So I want to make sure, the questions . and prayer, s NOT just
> for sermons but for any note I open up. Make that the case. Also, amke it so I can simply handwrite
> these onto the actual main note section and just mark them as questions/prayers and they show up in
> those sections.

Read as:

1. **Barnes in full** (Illuminated's "inspector"): a commentary read in full in the study column,
   under a serif heading of the verse ("◆ Romans 8:28"), with the writer and work, Compare, and a
   foot that steps to the verse before and after ("‹ 8:27 · Barnes (1798–1870) · public domain ·
   Barnes on 8:29 ›").
2. **The chapter on top, or down the side**: 7's chapter strip across the top of the page, or
   Lectern's chapter thread down the page's left (sections, his highlights' words, his notes, where
   he is), chosen by him once the page is wide enough for it, and back on top when it isn't.
3. **Questions and prayers on any note**, not only a sermon's page: every note he opens lists its
   questions and its prayers.
4. **Marked by hand**: he writes a question or a prayer by hand in a note's handwriting and marks it
   (the lasso, then Question or Prayer), and it shows in those lists (the note's, the sermon's,
   Today's), with its words read from the ink.

## What 7 is

The Study's calm three-zone workspace with glosses beside each verse, research tabs that remember
their place, and Lectern's candlelit colours for dark and its notebook for the iPad (Codex's
combination, the board's "The one it would build for you"):

| Part | From |
| --- | --- |
| Layout | The Study: three zones, a ~600-point Scripture measure, the research column full height |
| Study column | "Your writing" on top, research tabs below (Commentary, Words, Cross refs, Context), one source filling the rest |
| Light colours | The Study, with a darker sidebar and research column |
| Dark colours | Lectern's candlelit palette, without the glow |
| Typefaces | Charter for Scripture, Seravek for sources, SF Pro for controls; Greek in Palatino (Gentium Plus would need bundling: not done) |
| Sidebar | The Study: labelled, quiet, notebooks grouped |
| Today | Two columns ("Read today", "Practise and think") under Illuminated's calendar heading |
| Word study | Index's concordance with Illuminated's lexicon header |
| iPad sermon | Lectern's notebook with The Study's sermon header and a tool dock outside the page |
| Signature | Glosses beside the verse, opening in full in the research column |

## Colours, type and marks: `Views/Theme.swift`

Never write a colour in a view again: use `Theme` and `ContentKind`. Every colour follows the
window's appearance (Light, Dark or the device's; decision 62), so views don't ask which it is.

- **Surfaces**: `Theme.window` (behind everything), `Theme.rail` (sidebar: sage #cdd5ca, dark
  #120e0b), `Theme.page` (Scripture: ivory #fffdf6, candlelit #1c1914), `Theme.desk` (the study
  column: #e9e5db, #2b241f), `Theme.sheet` (a source read in full, and cards on the desk),
  `Theme.card`, `Theme.rule`, `Theme.pageEdge`, `Theme.railSelection`.
- **Ink**: `Theme.ink`, `Theme.muted`, `Theme.faint`.
- **Accent** (actions, "you are here"): `Theme.accent` (#315e4a, #9fcaae), `Theme.onAccent`,
  `Theme.accentWash`. The app's tint is the accent (StudyWindow).
- **The content grammar**: `ContentKind` gives each kind of thing one colour (`color`), soft fill
  (`wash`), mark (`symbol`, or `glyph` α for the Greek and Hebrew) and name, everywhere:
  his writing green (note, handwriting, question, prayer, memory), sources copper (commentary,
  book), cross references blue, Greek and Hebrew plum, context teal (people and places, hymns,
  pictures), Today and reading gold, sermons brown, Claude purple.
- **Pieces**: `KindIcon`, `KindTile`, `ZoneHeading("Your writing", detail: "2 on 8:28", kind:)`,
  `.studyCard(kind)` (a card with its kind's colour down its left edge), `.kindEdge(kind)` (a
  gloss's thin bar), `.buttonStyle(.prominentPill)` (the one main action: "+ Note"), `.pill`,
  `.pill(kind)` ("Sermon" in brown), `CountBadge`.
- **Type**: `Theme.zoneTitle` (15 semibold), `Theme.cardTitle`, `Theme.label`, `Theme.small`,
  `Theme.display(size)` (the reading face, for big titles: a chapter, a date, a sermon, a word),
  `Theme.original(size)` (Greek, Hebrew). Scripture keeps `Font.reading`, sources `Font.study`.
- **The page's own text** (drawn by AppKit and UIKit): `ReadingPalette` (Model/ReadingLook.swift),
  now ivory and candlelit. `Theme.platform(light, dark)` makes a platform colour that follows the
  appearance.

## The screens

What each lane builds (see "Lanes" for who owns which files). The board's screenshots are in its
published files (`shots/annotated/…`, `shots/lectern/…`, `shots/illuminated/inspector-…`); they
use the BSB and made-up notes, and stay out of Git.

### The window and the sidebar (Mac and iPad)

- Three zones you can tell apart at a glance: the sage rail, the ivory page standing as a card
  (rounded corners, a hairline edge) on the window's colour, the desk for the study column.
- The sidebar, labelled and quiet: Today (its waiting count in a gold capsule), Bible · the book
  and chapter you're in, Notes (count), Search (⌘F), Drafts from Claude (a purple capsule); then
  Sermons I heard (New sermon, recent sermons with dates), Library (Open library, Classic books,
  Hymns, Topic Guide, Obsidian vault, and the rest the app has), Reading (books and where he is),
  Notebooks (with counts), Tags (as chips), Recent (as chips), Bookmarks ›, Books of the Bible ›
  (folded: no longer 66 rows). Sections fold. Export, Import, Trash, Readiness and the sync lines
  stay reachable, quietly, at the foot.
- The toolbar as grouped pills: back and forward; the passage ("Romans 8 ⌄ ⌘K"); Sermon (brown);
  mark read, bookmark, ink; reader options (Aa), beside the text, library.

### The reader page

- The page's head: the chapter in the reading face ("Romans 8 ⌄"), ‹ › for chapters, the
  **chapter strip** (a tick per verse, longer ticks where sections start, his notes and highlights
  as dots in their colours, the verses in view outlined in the accent, 1 and the last verse
  numbered; a click goes to a verse) and which Bible ("BSB ⌄").
- **The chapter thread** (Lectern): a line down the page's left margin with each section's first
  verse and heading, the words of his highlights (a square of the highlight's colour and the words
  in italic), a capsule with the count of his notes, and a ringed dot where he is; a click goes
  there. He chooses it in place of the strip (a button on the strip, and Reader options' "Chapter
  map: On top / Down the side"), kept on this device; it shows only while the page has room for the
  text's measure and the thread (else the strip comes back by itself, and the thread returns when
  the room does).
- **Glosses beside the verse** (the signature): a narrow column at the text's right, inside the
  page, each gloss starting on its verse's first line: his notes ("✎ 2 Your notes › Not all things
  are good · Barnes · 2 more"), cross references ("Mt 10:20 · Eph 6:18"), a Greek word ("α
  προέγνω foreknew ✎ 1"), a line from a commentary ("Matthew Henry: 'a golden chain…'"). Firm
  rules: one gloss per verse, the rest folded into it ("2 more"); a gloss never overlaps the one
  above (pushed down, and folded into a "8:24 · 2 sources" row when it would run past its verse);
  quiet: a thin bar of its kind's colour, small type. A click opens it in full in the study
  column (its tab, that source, that verse). Reader options: Glosses on or off; hidden when the
  page is too narrow (iPad portrait, a narrow window).
- **The selection bar** under the selected words: the verse ("8:28"), Note (prominent), Write by
  hand, Word study (α), Cross references, copy, memorise, and the highlight colours.
- Scripture keeps everything it has: exact words, small capitals, headings, notes, italics, ink.

### The word a verse turns on

The automatic Greek or Hebrew gloss ("α προέγνω foreknew") needs one word per verse that no note or
highlight picks out. The author chose the rule (2026-10-12, "D, combined"); the data is built
(`server/verse_words.py`, table `verse_words` in `library.sqlite3`), and the native app shows it
(the display, below).

1. **The commentators' word** (New Testament). Seven Greek word-study commentaries in the library
   (Vincent, Robertson, the Expositor's Greek Testament, the Cambridge Greek Testament, Alford,
   Bengel, Meyer) each have an entry on the verse. A word of the verse counts as discussed by one
   when its form appears in that entry: diacritics stripped, lower case, final sigma folded, forms
   of four letters or more. A content word at least **3** of them discuss is the verse's word: the
   one most of them discuss, the rarer word (fewer verses in the Bible) on a tie. Words in more than
   2 % of all verses (θεός, κύριος) don't count, as in rule 2: commentaries quote them in passing
   everywhere, and Romans 8:27 and 8:33 came out as "God" (2026-10-12).
2. **Otherwise, the passage's key word.** A content word of the verse that the verses around it
   repeat (6 either side, same chapter) and that is uncommon in the Bible: score = nearby verses
   with its Strong's number × ln(verses in the Bible ÷ verses with it). It needs **2** nearby
   verses, a score of at least **10**, and to be in no more than **2 %** of all verses.
3. **Otherwise, nothing.**

Content words are nouns, verbs, adjectives and adverbs by the BSB tables' parsing (a Hebrew
word's own part, without its prefixes and suffixes), less:

- proper names: Hebrew parsings say "proper"; for Greek, Dodson's (else the UBS dictionary's)
  headword has a capital ("Παῦλος", "Ἰουδαῖος", not "θεός"), and Christ (Χριστός) is counted as a
  name;
- Hebrew `Adv-NegPrt`, and a stop list by Strong's number (`STOP`): negatives (οὐ, μή, οὐδείς,
  אַל, אַיִן…), adverbs and adjectives that work as particles or pronouns (ὡς, οὕτως, νῦν, πᾶς,
  ἄλλος, שָׁם, כֵּן, עַתָּה, כֹּל, פָּנִים…), the commonest verbs ("to be", "to become", "to say",
  "to have", "to do", "to come", "behold"; היה, אמר, דבר, עשה, בוא, הלך and the Aramaic הוה, אמר),
  the formulas "declares the LORD" and "LORD of Hosts", and the Aramaic for God.

Checked on the library of 2026-10-08: 15,394 verses get a word, 90 % of the New Testament's
(6,407 by the commentators, 706 by key word) and 36 % of the Old Testament's (8,281 by key word),
in about 10 seconds. Romans 8:28 συνεργεῖ, 8:29 προέγνω, John 3:16 κόσμον, Ephesians 2:8 δῶρον,
Leviticus 17:11 "blood", Ecclesiastes 3:1 "time"; Psalm 23:1, Genesis 1:1 and Micah 6:8 have
none (nothing in them repeats nearby). The key word favours a narrative's or a list's subject
("the ark", "pasturelands", "was the father of" in genealogies).

Each row: `book`, `chapter`, `verse`, `strong`, `original` (the form in the verse), `position`
(its `bsb_words` position, so the app finds it), `english` (the BSB's, brackets and braces gone;
null where the BSB renders it with another word), `gloss` (the UBS dictionaries' meaning that
lists this verse, else one sharing a word with the English, else Dodson for Greek or BDB for
Hebrew), `why` (`commentators` or `keyword`), `agree` (commentaries; 0 for a key word) and `score`
(commentaries or nearby verses × the rarity above). Not a source, so not in `sources`. A rebuild of
the library makes it; `python3 -m server.verse_words --data-home DIR` refreshes it alone.

**The display** (2026-10-12; `OpenLibrary.keyWords`, `VerseKeyWord` and `MarginGloss.keyWord` in
`Model/PageMargins.swift`, `GlossStore`/`GlossCard` in `MarginGlosses.swift`, `KeyWordGlossTests`):

- `GlossReading` reads the chapter's rows with its other library reads, off the main thread, and
  finds each word among the verse's words as the word study numbers them (the same Strong's
  number nearest the BSB's place, `GlossLayout.wordPosition`). A library built before the table
  (or none on the device) gives no rows, and the margin is as it was.
- The gloss: the word in the reading face and the original words' plum, "α προέγνω", with the
  BSB's English under it in small italic ("God foreknew"; the lexicon's sense where another word
  renders it). It has no ✎ count, which is what sets it apart from a word his notes or highlights
  pick ("α προέγνω / He foreknew ✎ 1"). The board's one line ("α προέγνω · foreknew") cut the
  English to a few letters in the margin's 140 points, so the English has its own row. The tip
  says why: "The word this verse turns on: 6 of 7 word-study commentaries discuss it", or
  "repeated in the verses around it", with the lexicon's sense; VoiceOver reads "Key word,
  προέγνω, God foreknew". A click opens its word study at that verse and word, as his words' do.
- Its rank (`GlossLayout.fold`): his notes and the words his notes or highlights pick, then the key
  word, then a commentary's line and the cross references; one gloss a verse, the rest folded
  ("συνεργεῖ · 2 more"). Where his own word for the verse is the same Strong's number (however
  either table writes it, `GlossLayout.strongKey`), only his shows.
- Reader options › **Key word of each verse**, under Glosses beside the verses: on unless turned
  off, kept on the device (`@AppStorage("marginKeyWords")`); `WOL_KEYWORDS=0|1` sets it for a debug
  run. Turned off, the margin is as it was before.
- Checked on the Mac (Romans 8, John 3, Leviticus 17, light and dark, off-screen window renders on
  a clone of the library with the table, `WOL_REFERENCE_DIR`) and in an iPad Air 13-inch simulator
  (Romans 8 light, Leviticus 17 dark, in a landscape-sized window; in portrait the glosses are
  hidden, as before). The real library gets the table at its next rebuild (or `python3 -m
  server.verse_words --data-home DIR` alone), and the iPad by `ReferenceSync` after that. Not seen: the Reader options
  switch itself (the panel's render stops above it), and a click opening the word study by hand.

### The study column (the desk)

- Its head: "◉ Romans 8:28 · follows the selection" (or the chapter when nothing is selected),
  with lock (stay on this verse), search, and the column's own views (This chapter, All notes,
  Sermon) kept within reach.
- **Your writing**, folding: "Your writing 2 on 8:28" with **+ Note** (prominent) and **Write by
  hand**; his notes on the selection as cards (a typed note: title, the first lines, notebook, tag,
  date; a handwritten one: its picture, the sermon's name, "By hand · Oct 5 · 2 pages"), each card
  with the green edge.
- **Research tabs** below, each with its count and what it holds, and each **remembering its own
  source and place** (going to Words and back keeps Barnes where it was):
  - **Commentary** "Barnes · 8:28": the commentaries as chips (Barnes, JFB, Vincent, Henry,
    Calvin, +42), Compare (two side by side) and Open as a book; the chosen one **in full**
    (Illuminated's "Barnes in full"): the verse as a serif heading, "Albert Barnes · Notes on the
    Bible" with "on 8:28" in a copper capsule, the text in the study face with its lemma heads in
    bold and its references as blue links, and the foot: Quote in a note, Compare with JFB, ‹ 8:27
    and Barnes on 8:29 ›, and "Barnes (1798–1870) · public domain".
  - **Words** "προέγνω +2": the selected verses' Greek or Hebrew words, each with its gloss and
    his notes on it; one opens its word study here, with a breadcrumb back (συνεργεῖ › προγινώσκω).
  - **Cross refs** "Gen 50:20 +4": the references with their words.
  - **Context** with counts (people, places, hymns, pictures): people and places and the map,
    events, hymns, pictures, and the rest of the library (translations, sermons, books, fathers,
    topics, dictionary, confessions, parallels, links out, the vault).

### Today

- The heading as a calendar: the day's number large in gold in the reading face, the weekday in
  italic, "OCTOBER · 2026" in spaced small capitals, and a line: the streak, the day of the plan,
  how many are waiting.
- **Where you left off**: up to three cards (the chapter and verse with its notes, the last sermon
  page, the book he's reading), the first with a go arrow.
- Two columns: **Read today** (the devotionals, morning and evening, a quotation card and the
  text with a drop capital; today's reading with each chapter as a tick box, the streak and the
  year's chapters) and **Practise and think** (Memory, Daily review with Again / Sooner / Later /
  Not again, Open questions, Prayers), each card with its kind's tile and edge.

### The word study

- The header: the lemma large in plum (the reading face), its transliteration in italic, part of
  speech in small capitals, the Strong's number in a chip, the gloss in the reading face, the
  counts ("5 uses · 5 verses · 4 books · NT only"), where it's from, and a "Here · Romans 8:29"
  card (the form, its English, its parsing).
- Two columns: **Every use** (a concordance: reference, the form, its English, the verse with the
  English word underlined, "Here" marked; book order or other orders) and **What the sources say**
  (the lexicons, Vincent, Robertson…); beside them the translation's renderings as a ring, the
  forms, the books as bars, and **Your notes** on the word.
- On the Mac it opens in the study column's Words tab (the Bible stays wide); the verse's words in
  a "Word by word" box under it on the page when asked.

### The iPad in church (the sermon page)

- The passage on the left on its own paper, the sermon's verses marked.
- The header: a microphone tile, the sermon's title in the reading face, the passage as a chip,
  "Saved"; the preacher, the church and the day; the recording's time in a red capsule; **End
  sermon** (prominent).
- Tabs: **Text**, **Points** (its count), **Questions** (its count), **Prayer**; the paper's ruling
  (Lined) at the end.
- The notebook: ruled cream paper with a margin line, the recording's time beside each point, a
  pasted verse as a card, the tools in a dock outside the page on the right (pens, colours, undo,
  Dim).

### Questions and prayers, on any note

- Every note he opens shows **Questions** and **Prayers** under its words (both typed and marked
  by hand), each with Open, Answer… and Mark Answered (or Answered for a prayer), as the sermon page
  and Today do.
- **Typed**: a line ending "?" is a question (as now); a line starting "Prayer:" is a prayer and
  "Answered:" an answered one (as now). The editor gets **Mark as Question** and **Mark as Prayer**
  for the line the cursor is in (they add the "?" or "Prayer:").
- **By hand**: in the drawing box, the lasso round handwriting, then **Question** or **Prayer**
  (the Object Menu and the lasso's bar): it's flagged on the page as a question is now (decision
  59), as a question or a prayer, and its words are read from the ink by the device's own
  handwriting recognition (as Convert to Text does) so the lists show them; he can correct them.
- The same lists everywhere: the note's, the sermon's tabs, Today's Open questions and Prayers.
- Claude: the ops and reads cover prayers marked by hand as they cover questions.

## Lanes

Each lane works in its own worktree and commits there; the lanes are merged into one branch.
Files are owned by one lane each where possible; a lane that must touch another's file keeps the
change small and says so in its commit.

| Lane | Owns |
| --- | --- |
| 1. Window, sidebar, Today | `RootView.swift` (LibrarySidebar, columns), `TodayView.swift`, `OrganizeViews.swift` (the sidebar's notebook and tag sections), `SermonPage.swift`'s `SermonsSidebarSection` only, `AcrossDevicesViews.swift`, `ReadingAcrossDevices` rows, `QuestionViews.swift` (Today's list look only) |
| 2. Reader page | `ReaderView.swift`, `ChapterText.swift`, `ReadingLookViews.swift`, `ScriptureInkView.swift`, the selection bar, new `ChapterMap.swift` and `MarginGlosses.swift`, `PassagePicker.swift` |
| 3. Study column | `NotesPane.swift`, `StudyPanels.swift` (ChapterStudySections), `LibraryViews.swift`, `BesideViews.swift`, `PictureViews.swift`, `VerseStudyStrip.swift`, new `ResearchTabs.swift` |
| 4. Word study | `WordStudyViews.swift`, `LanguageViews.swift`, `StudyPanels.swift`'s `ReferenceSheet`/`ReferencePage` and `wordSections`, `SyntaxViews.swift` |
| 5. Questions and prayers | `Model/Questions.swift`, `Model/Daily.swift` (prayers), `QuestionViews.swift` (the lists, and two new views the other lanes call: `SermonPrayers(sermonUID:)` beside the existing `SermonQuestions(sermonUID:)`, and `NoteQuestionsAndPrayers(note:)` under a note's words), the drawing box's Question button and lasso menu (`QuestionMarks.swift`, `ObjectMenu.swift`, `DrawingSheet.swift`'s question parts only), the note editor's Mark as Question / Mark as Prayer and the one line in `NotesPane.swift`'s editor that shows the lists, TodayView's prayers data only, `ClaudeOps.swift`, `server/` and `tests/` for prayers by hand, docs/claude-ops.md |
| 6. The sermon page | `SermonPage.swift` (but `SermonsSidebarSection`), `SermonCapture.swift`, `SermonOutlineViews.swift`, `SermonTemplateViews`, `DrawingBeside.swift`, the drawing box's look around the page (`DrawingSheet.swift`'s toolbar and paper chrome, not its tools' logic) |

## Rules for the Swift written here

The redesign was written in a Linux cloud container: no Xcode, no SDK, so nothing here was
compiled. Each lane:

- reads the definition of every type, function and property it uses before using it (no
  guessing at an API), and keeps to APIs of macOS 14 and iOS 18 (the deployment targets) and Swift
  5 mode;
- runs `bash native/tools/parse-check.sh` (SWIFTC set to a Linux Swift's `swiftc`) on what it
  changed: that catches syntax only;
- keeps every feature reachable (nothing the app does now disappears; a control may move);
- keeps view settings on the device (`@AppStorage`, which the windows point at
  `AppModel.viewDefaults`), never in the study, and the study's data CloudKit-safe (decision 5,
  AGENTS.md);
- builds for the Mac and the iPad alike (`#if os(macOS)` only where the platforms differ);
- leaves `DebugScene` able to render its scenes, and adds a step or a `WOL_…` setting for what it
  adds, so the Mac session can see it.

## Left for a Mac

The Mac finishing pass is recorded in docs/native-plan.md decision 80, with the exact checks and
release state in `.local/redesign-progress.md` on this Mac. It fixes the native test fixtures,
Mac text reflow and the reader's stale width, dark review highlights, clipped review button
names and the sermon shelf's List-row buttons. All five study columns and the board screens
are compared in both appearances. The author's answers below replace the cloud paper and clock.
The lane deferrals are in BACKLOG.md and the task tracker (Words of Life).

## Lane 1: what was built

The window's zones, the sidebar and Today (written in the cloud, checked on the Mac in decision 80).

- **The zones** (`RootView.swift`): the sidebar's List on `Theme.rail` (its own background hidden,
  so the Mac's vibrancy and the iPad's sidebar colour don't show), the content column on
  `Theme.window`, the notes column on `Theme.desk`; each colour runs up under its toolbar. The
  sidebar's ideal width is 230 (its counts and chips). The iPad still starts with it hidden.
- **The sidebar** (`LibrarySidebar`, `Views/SidebarParts.swift`): rows (`RailRow`: a muted mark,
  the name, a short note or a `CountBadge` at the end, the place showing on `Theme.railSelection`)
  and section names (`RailHeading`), each section folding with `Section(isExpanded:)`, remembered
  on the device (`@AppStorage` "rail…" keys in `AppModel.viewDefaults`). Order: Today (waiting
  count in gold), Bible · the chapter (back to the Bible, as Go › The Bible), Notes (count; opens
  All notes with no narrowing, as a notebook's row does), Search (⇧⌘F, its real keys, on the
  Mac), Drafts from Claude (purple, while there are drafts); Sermons I heard (New sermon, the
  latest five with their day, the shelf); Library (only what's on the device, as before); Reading;
  Topic studies; Saved filters, Notebooks (counts) and Tags (chips with counts) from
  `OrganizeSidebarSections`; Recent (this device's chapters, then the other devices', as chips);
  Bookmarks (folded, with its count); Books of the Bible (folded: the Old Testament, then the
  New); then at the foot, small and muted: the study's sync line, the library's, Ready for
  Sunday?, Trash, Export study…, Import study… (its file panel still on its own row).
- **Today** (`TodayView.swift`, `Views/TodayPage.swift`, `Views/TodayDevotional.swift`): the
  calendar heading (`TodayCalendarHeading`; its words in `Model/TodayHeading.swift`, tested in
  `TodayHeadingTests`): the day in gold in the reading face, the weekday in italic, the month and
  year spaced, and the streak · the day of the plan under way · how many are waiting, each only
  when there's one. "Where you left off" (`LeftOffCards`): the chapter in the reader (its verse,
  its notes), the sermon you're in or wrote in last, the book read last; the first with the go
  arrow. Then "Read today" (the devotional, today's reading, the vault's devotional books) and
  "Practise and think" (memory, Daily review, open questions, prayers, On this day), side by side
  from 720 points inside the margins, else one column. Every card has its kind's tile and edge
  (`TodayCardHeader`, `.studyCard`), its buttons pills.
  - The devotional card moved from `LibraryViews.swift` to `TodayDevotional.swift` (same name and
    behaviour): a band with Morning / Evening, the verse (NASB95) as a quotation card, the reading
    with a raised gold initial (`Text` can't wrap round a dropped one), the devotionals as chips.
  - Daily review shows one card at a time ("4 more today" shows the rest), its buttons Keep
    (the main one), Sooner, Much later, Not again: the board's "Again / Sooner / Later" would have
    renamed what they do.
  - Memory: Practise at the head, the first verse due as a cue (its reference and first words,
    not the verse to read off).
  - Today's reading: each chapter a box to tick, a ring of today's readings ticked, the plan's
    progress; at the foot the streak, the chapters read and the Bible map. The board's times read
    ("read 6:40") aren't kept by the study, so they aren't shown.
  - The questions and prayers lists are whole subviews in their cards: `TodayQuestions`
    (QuestionViews.swift, untouched) and `LinesCard` (now the prayers alone; its data lines as
    they were), for lane 5's change to merge.
- **Moving between devices** (`AcrossDevicesViews.swift`): the offer banner as a card with pills;
  Recent from other devices as chips; the readiness and sync lines as the rail's foot rows.
- **To see it**: `WOL_DEMO=today WOL_SNAPSHOT=<dir> WOL_MAC_WINDOW=1440x900` (the window);
  `WOL_DEMO=today-page,rail WOL_SNAPSHOT=<dir>` draws Today wide and narrow (today-page.png,
  today-page-narrow.png) and, on the Mac, the sidebar alone (rail.png), light and dark
  (DebugScene+Daily.swift). On the iPad, `WOL_SIDEBAR=1` starts with the sidebar showing and
  keeps it, for `xcrun simctl io … screenshot`.
- Completed by the other lanes: the toolbar uses grouped pills (lane 2), and the question/prayer lists use the same zone headings as the other Today cards (lane 5).

## Lane 2: what was built

The reader page (`ReaderView.swift`, `ChapterText.swift`, `ScriptureInkView.swift`,
`ReadingLookViews.swift`, new `ChapterMap.swift`, `MarginGlosses.swift` and `Model/PageMargins.swift`).

- **The page as a card**: `Theme.page` with a `Theme.pageEdge` hairline and rounded corners, 8
  points in from the window (`Theme.window`); beside a book (`embedded`) it stays a plain page. The
  head: the chapter in the reading face ("Romans 8 ⌄", the passage picker as before), ‹ › for
  chapters, the strip, Back, and the Bible as a chip (Reader options' panel still opens under it).
  Narrower than 620 points, the strip goes under the name. The Mac's toolbar items are grouped in
  `ControlGroup`s (chapters; read, bookmark, ink; listen, Aa, commentary, books); the iPad's stay a
  flat row (its overflow menu and UI tests depend on it). Every item and its menu key is kept.
- **The chapter map** (`ChapterMap.swift`): `@AppStorage("chapterMap")` On top / Down the side /
  Off (Reader options, the strip's sidebar button, the thread's ↑ button). The strip: a tick a
  verse (longer at NASB's sections), highlight dots in their colours, note dots, the verses on
  screen outlined (`ReaderVisible`, from the text view's `onVisible`, now always on), the selection
  underlined; click or drag scrolls there (`AppModel.goToVerse`, the existing `bibleScrollVerse`).
  The thread: the line with ticks, each section's verse and heading, two highlights' words per
  section, note-count capsules, the visible verses as a capsule and a ringed dot at his place.
  `PageRoom.plan` decides: the thread only while the page holds it beside the text's measure (and
  the glosses), else the strip, the choice kept; with the thread the text view keeps to its
  measure so the thread stands by it.
- **Glosses** (`MarginGlosses.swift`): drawn *inside* the text view, as the ink is: the text
  container leaves a right gutter (the Mac's container width is now set by `fitMeasure`, no longer
  tracked; the iPad's right inset), and `MarginLayer` hosts one SwiftUI column there, made from
  `InkGeometry.verseSpans()` (each verse's first line top and last line foot) and placed again on a
  reflow, a new text or new glosses. Rules in `GlossLayout` (tested): one per verse, the rest folded
  ("Barnes · 2 more"); never overlapping (pushed down); pushed past its verse's last line it becomes
  a compact row ("8:24 · 2 sources"). Data (`GlossStore`, per chapter and revision): his notes (on
  the main thread), and in a background task each verse's three strongest cross references (shown
  where they're among the chapter's strongest third), the beside-commentary's (else his last, else
  Henry's) first sentence where an entry starts a passage, and the Greek or Hebrew word his notes or
  highlights on exact words may render (WordMatch); a verse whose notes are all on that word shows
  the word with ✎ n. A click selects the verse and opens it in the study column (`notesJump` to the
  note, "study-library" with the Commentary tab, "study-crossrefs", or the word study).
  `@AppStorage("marginGlosses")`; hidden where the text would be under 380 points.
- **The selection bar**: a card at the page's foot: "8:28" (VoiceOver and UI tests read "Romans
  8:28"), Note (prominent; still "Add note" to VoiceOver), Write by hand, the word study, Cross
  references (new: jumps the study column there), copy and memorize as icons, More (everything it
  had), the colours (the current mark's ringed), Styles.
- **Headings**: a section heading has a short muted rule before it ("— God Works in All Things"),
  outside every verse's words (its small capitals shifted to match).
- **Debug**: `WOL_CHAPTER_MAP=top|side|off`, `WOL_GLOSSES=0|1` (PageChoices) for a render or a
  simulator run, without touching what's kept.
- Came later: "a word the verse turns on" (2026-10-12, The word a verse turns on above), the
  strip's section names and the pinned compact row ("Follow-ups built").

## Lane 3: what was built

The study column, the desk beside the chapter (NotesPane, on `Theme.desk`; written in the Linux
container, then built and checked on the Mac in decision 80).

- **The head** (`StudyColumnHead`, NotesPane.swift): "◉ Romans 8:28 · follows the selection" (the
  chapter with nothing selected; the book page with a book showing), a capsule that brings the
  verses into view (on an iPhone or a narrow iPad window, back to the reader); the **lock**, new
  state in `StudyColumnState.pinned` (per window, never the study), which keeps the column on
  those verses while others are selected (`AppModel.columnPlace`); search (All notes with its
  filter); and the column's views, the same segmented control as before (This chapter, All notes,
  Sermon; Note and This chapter while a note is open) made small, beside the capsule where the
  column is wide and under it where not. The labels the UI tests tap are unchanged.
- **Your writing** (Views/YourWriting.swift): `ZoneHeading("Your writing", detail: "2 on 8:28")`
  folding (`@AppStorage("studyColumnWritingFolded")`), the folder (File new notes & highlights in),
  **+ Note** (`.prominentPill`) and **Write by hand** (`.pill`), which start a note on the column's
  verses (or the whole chapter) as the selection bar and the empty chapter's buttons do. Notes as
  `WritingCard`s in an adaptive grid (side by side from about 430 points): typed ones with their
  title in `Theme.cardTitle`, first lines in `Font.study`, then verses · notebook · tags · date; by
  hand, the top of the page (`DrawingPreview`/`DrawingCard`), the sermon's name, "By hand · 8:28 ·
  Oct 5 · 2 pages" (a page is a drawing). Notes on the verses first, "All 5 in Romans 8, in verse
  order" for the chapter's list as it was; your notes elsewhere naming the verses after them; the
  empty chapter's actions; each card's menu (read the handwriting, put it in the sermon). The cards
  stand at most 42% of the column's height, then scroll.
- **Research tabs** (Views/ResearchTabs.swift; state in Model/StudyColumn.swift): Commentary ·
  Words · Cross refs · Context, each with its mark, count and what it holds ("Barnes · 8:28",
  "Οἴδαμεν +15" or the word open, "Gen 50:20 +4", people/places/hymns/pictures with their marks),
  the chosen one on the sheet with its kind's colour along its top; they keep the study strip's
  identifiers (`strip-commentary`, `strip-words`, `strip-crossrefs`), and VerseStudyStrip is now
  this bar. The chosen tab is kept on this device (`studyColumnTab` in `AppModel.viewDefaults`);
  a tab once shown stays alive, hidden, so each keeps its scroll, its commentary and its word study.
  - **Commentary** (Views/CommentaryInFull.swift): the commentaries with a note on the verses as
    chips (chosen, then chosen lately, then the library's order; as many as fit), "+42" opening the
    grouped chooser with what each has; Compare (a second one beside the text) and Open as a book.
    The chosen one in full: "◆ Romans 8:28" in `Theme.display`, the work, "on 8:28" in the
    commentary's wash, the text in `Font.study` with its lemma heads bold and its references blue
    links into the reader (Model/CommentaryText.swift: a head is found only when it's the verse's
    own words in order, the KJV's or NASB95's; nothing in the text is changed), the Greek linked to
    its word study; the foot: Quote in a note, Compare with <the last compared>, ‹ 8:27 and "Barnes
    on 8:29 ›" (the commentary's own verse, `StudyColumnState.stepped`), and the work's licence line
    ("Barnes · Public domain (1832–1885)": the library has no writer's dates, only the licence's).
    Read in full folds Your writing away.
  - **Words**: the Greek or Hebrew words with gloss and how many of his notes are on verses with
    each (`AppModel.wordNoteCounts`), the word orders and clauses, which may render the selected
    words, and the textual variants. Each word opens the word study popup, including when the
    Words tab was opened by hand. The old word-study-in-tab pane, trail, breadcrumb and arrow are
    retired by lane Word study popup; the list stays in place underneath the popup.
  - **Cross refs**: the cross-references with their words (peek, open, copy, add to note, keep as
    link), then your links touching the chapter.
  - **Context**: titled groups that fold (open ones kept in `studyColumnOpenGroups`): People and
    places (chips, those in the verses first, the map, journeys, events), Pictures, Hymns, then the
    library's Everything, Translations, Sermons, Books, Fathers, Topics, Dictionary, Confessions,
    Parallels (LibrarySections, re-homed), Elsewhere online and the Obsidian vault. The Everything
    group's commentaries open the Commentary tab; its writers, the Fathers group.
- **Colours**: Chip restyled (card fill, rule outline, a kind's wash when chosen); the commentary
  beside the text on `Theme.sheet` in copper (look only); word chips in plum; hymn numbers teal;
  cards with their kind's edge; the editor's chrome (header, title in the reading face, pills, card
  boxes), its body as it was.
- **DebugScene** (App/DebugScene+StudyColumn.swift): `column=TAB`, `commentary=ID`, `infull`, `lock`,
  `step=N` and `columnshots`, which draws the column alone with each tab and Barnes
  in full, light and dark (column-*.png) and writes what the tabs hold into column.txt. For example
  `WOL_DEMO=select=28,reveal,commentary=barnes,columnshots WOL_SNAPSHOT=…`, or the whole window
  with `WOL_MAC_WINDOW=1440x900`.
- Tests: native/Tests/StudyColumnTests.swift (lemma heads, links, the labels, stepping, the research tab state).
- Outside the lane: one property in AppModel.swift (`studyColumn`), the routing in
  WordStudyModel.swift's `study`, two lines in DebugScene.swift. VaultPassageSection and
  TextualVariantsSection are no longer used (their content is drawn in the Context and Words tabs).

## Lane 4: what was built

The word study (`Views/WordStudyViews.swift`, `StudyPanels.swift`'s `ReferenceSheet`/`ReferencePage`,
`LanguageViews.swift`, `SyntaxViews.swift`; the pure parts in `Model/WordConcordance.swift`).

- **A page, not a list.** A word's `ReferencePage` is now a scroll view on the desk (`WordStudyPage`);
  people, places and events keep their list, restyled. `ReferenceSheet(root:)` and
  `ReferencePage(item:at:close:)` are as they were; the sheet's destinations are one modifier,
  `.referenceDestinations(close:)`, for any host (the study column's Words tab can put it on its
  own `NavigationStack`). The Mac's sheet opens 980 wide (ideal size) for the two columns.
- **The header** (Illuminated's): the lemma at 44 points in plum in Palatino or Times (Charter has no
  Greek), the transliteration in italic, the part of speech in spaced small capitals (from
  STEPBible's lexicon code, `WordConcordance.partOfSpeech`; nothing shown for a code it doesn't
  know), the Strong's number in a chip, the gloss at 26 points in the reading face; "5 uses · 5
  verses · 4 books · NT only"; "From STEPBible · Dodson · Vincent · BSB renderings" (the works the
  page draws on); and the **HERE · ROMANS 8:29** card: the form, STEPBible's gloss, the parsing
  in words with its grammar chips (decision 70), the BSB's English there.
- **Two columns from 600 points** (`WordStudyPage.twoColumns`, measured with `onGeometryChange`;
  the side column 206 points, 250 from 860): left **Every use** (the concordance: reference in
  blue, the form in plum, the BSB's rendering, the NASB95 verse with that English underlined only
  where the verse has the very words, `WordConcordance.underline`; Here marked and kept on top
  when further down; Book order, By rendering, or the chosen verse's book first, kept on the
  device as `wordUseOrder`), **What the sources say** (cards with kind edges: Abbott-Smith or the
  abridged BDB, the Middle Liddell and Dodson in plum with their Greek words linked to their own
  studies, Vincent's and Robertson's paragraphs on the word in that verse in copper, found by
  their headings' Greek, the full LSJ or unabridged BDB, Vine's and the other articles, the
  facsimiles), UBS's meanings and the word in its clause; right the **BSB renderings** ring
  (`Circle().trim` arcs in plum, the rendering here deepest; Charts is no longer used here), the
  **Forms** with their parsing, **In books** as bars, **Your notes** as green-edged cards, and
  Grammar, codes and counts. One column below 600 points. A rendering chosen in the ring narrows
  Every use to its verses, with its spellings and the "other" renderings to choose from (what the
  old chart's detail showed).
- **Restyled**: lexicon entries and grammar articles (plum Greek and Hebrew, the source's name in
  small capitals, notes and tables on `Theme.sheet`/`Theme.card`), the grammar chips as plum
  pills, the clause card and outline (role colours from the content grammar's hues, named in the
  key: subject blue, verb copper, object green, predicate gold).
- **Data**: `ReferenceData.uses(_:)` (every time a word is used with its form; an extension at the
  end of ReferenceData.swift, which needs its private reader) feeds the concordance and the forms.
- **Checking**: `WordConcordanceTests` (6), a `uses` case in `ReferenceDataTests`; the UI tests'
  "How it’s translated" is now "BSB renderings", and the sheet is a scroll view. DebugScene's
  `wordstudy` draws `word-study.png` (620, two columns), `word-study-wide.png` (1000) and
  `word-study-narrow.png` (400); `lexicon` draws the cards on the desk.

## Lane 5: what was built

Questions and prayers on any note, marked by hand (the author's notes 3 and 4).

- **The data.** `QuestionFlag.purpose` ("question" | "prayer", defaulted, so CloudKit-safe and every
  existing row a question; `purposeKind` reads it). `QuestionMark.purpose` travels through the
  drawing box, its recovery copy (decoded as a word: a copy from before prayers, or with a purpose
  this build doesn't know, reads as a question) and `recordQuestions`. The archive's
  `question_study` rows carry `"purpose"`; a row without one imports as a question (Swift and
  `server/question_record.py` alike). Typed prayers follow Daily's rules, now one line at a time
  (`Daily.question(inLine:)`, `Daily.prayer(inLine:)`, the same regexes as src/daily.ts):
  "Prayer:" open, "Answered:" answered as written (`QuestionItem.answeredLine`, no record needed).
  Answering a typed prayer from a list makes a record as a question's does, its id
  `typed/<note>/prayer-<digest>` (`Questions.typedID(…, purpose: .prayer)`), so a "?" line and a
  "Prayer:" line with the same words stay two; the line is never rewritten.
- **The drawing box.** Prayer sits beside Question wherever the toolbar has Question
  (`questionButton(label:)` now draws both; a placing mode, `DrawingController.placingPurpose`; the
  other button switches, the same one stops). With the lasso holding something, either marks it at
  once (`DrawingController.flagSelection`), from the toolbar buttons, the lasso's bar (two buttons
  after Take Screenshot) and the Object Menu (beside Convert, and in More: on the iPad's canvas
  and the Mac's, `ObjectMenuBar.flag`). Its words are read off the main thread with Convert to
  Text's recognition (`Questions.words`: HandwritingConversion.read, then any text boxes' words)
  and become the mark's label (`labelMark`), or the study's flag's if Save or closing came first
  (`AppModel.questionWordsRead`, only while it has no words); nothing read leaves it empty and the
  lists show the ink's picture. A region dragged after Question or Prayer reads the pen strokes
  mostly inside it; a tapped spot marks a place and reads nothing. What the lasso holds is taken
  from the canvases' own Convert hand-off (`controller.convert`, borrowed for that one synchronous
  call), so neither canvas changed. Badges are numbered within their kind, in its colour and mark.
- **The lists.** `NoteQuestionsAndPrayers(note:)` (a `Note` or its uid) under every opened note's
  words, in NotesPane's one line: "Questions in this note (2 open)" and "Prayers in this note", each
  with its open ones and its answered ones folded ("Answered (n)"); `NoteQuestions(noteUID:)` stays
  as a wrapper. `SermonPrayers(sermonUID:)` beside `SermonQuestions(sermonUID:)` (now questions
  only). Today: `TodayPrayers()` (typed and marked by hand, `allPrayers()`) in LinesCard's place
  for the old typed-only list; `TodayQuestions` is unchanged and `allQuestions()` now means
  questions. Rows are `studyCard`s in `ContentKind.question`/`.prayer` with pills: Open, Answer…,
  Mark Answered (a prayer's: Answered), Open Again (not for an "Answered:" line, which only its
  words open). Answer…'s sheet corrects the words read from the ink.
- **The note editor.** Mark as Question and Mark as Prayer beside B, I and the highlighter in
  LiveNoteEditor's row (`LiveEditorHandle.mark`, `Questions.marking`): "? " or "Prayer: " at the
  start of the cursor's line, after an indent or list bullet, as one undoable change, the cursor on
  the same words; a line marked as the other has its marker changed; a drawing's chip is never
  marked. Not in "Show markup" (FormattingEditor, lane 3's) nor the Mac's menu bar, which has no
  formatting commands.
- **Claude.** `flagQuestion` takes `purpose`; `answerQuestion`, `reopenQuestion` (refused for an
  "Answered:" line), `labelQuestion`, `unflagQuestion`/`restoreQuestion` find prayers as questions,
  by ID or by note and words (+ `purpose` when both have the words). `wol prayers` (`--answered`) and
  the MCP tool `prayers`; `wol questions` / `open_questions` leave prayers out. docs/claude-ops.md,
  docs/cli.md, the `change_study` description.
- **Tests.** QuestionsTests (purpose round trip and old rows, typed and ink prayers per note and on
  Today, answering a prayer, marking a line, Prayer placed in the box, the lasso's writing marked and
  its words read on the Mac's canvas with a stubbed recognizer), `ClaudeOpsTests.testPrayersByOps`,
  the export test and its fixture (two prayer lines, an "Answered:" line, a prayer marked by hand, a
  typed prayer answered), `tests/test_native_cli.py` (prayers listed, old archives), the export test
  in Python; QuestionsUITests opens the answered fold. The pure parts (marking, typed lines, the
  marks' coding) were compiled and run on Linux from the real sources.
- **To see on the Mac**: `WOL_DEMO=laneg-sermon,laneg-prayers,laneg-page` (the page's Questions
  and Prayers), `…,laneg-today`, `WOL_DRAWING_OPEN=write,flag-prayer` (the words read into the
  badge), `prayer` (the placing banner); renders `sermon-prayers.png`, `note-questions-prayers.png`.
- **Not done** then: a mark's kind couldn't be switched (Remove, then mark again), and the page
  overview's dots were one colour for both. Both built since: Follow-ups built › Handwriting marks.

## Lane 6: what was built

The sermon page and the iPad in church (`Views/SermonNotebook.swift`, new; `Model/SermonTabs.swift`,
new; `SermonPage.swift`, `SermonCapture.swift`, `DrawingSheet.swift`'s header, tabs, paper surround
and dock, `DrawingBeside.swift`).

- **The header.** In the drawing box on a sermon's page (the iPad beside the chapter, the Mac's
  sheet): the sermon's tile, its title in the reading face (28 points wide, 19 narrow) with the
  speaker, the day, the part and what the reader shows under it (a tap: the sermon's details, as
  before; VoiceOver still reads "Writing in …"), the save state ("✓ Saved" in his writing's green),
  Show Bible where the chapter can't stand beside, and **End sermon** (prominent)
  for today's sermon. On the sermon's page in the notes column the same, stacked for the narrow
  column, with the main passage as a chip, export, the shelf, and the close button for a sermon
  that isn't today's.
- **No clock.** the author's answer in the Mac handoff removes the elapsed capsule and the times
  beside points: the app records no sound. The title, passage, saved state and End sermon stay.
- **End sermon** saves the page as Save and close does (a blank page has nothing to keep), closes
  the box, and leaves the sermon (`AppModel.endSermon`: as the page's close button did, so the
  Sermon button starts the next one; a saved page of it closes in the editor, unsaved words stay).
- **Tabs**: Text, Points (count), Questions (open count), Prayer (open typed and handwritten prayers' count), and
  the page's ruling ("Lined", the paper menu) at their end. On the sermon's page, Text is the page
  as it was (fields, passages cited, the outline, the three parts with Write by hand, Type,
  Template and Main point, Trash), Points the main points numbered with + Main point,
  Questions `SermonQuestions`, Prayer lane 5's `SermonPrayers(sermonUID:)`. In the drawing box no
  tab is chosen until tapped; one chosen opens as a card above the page (never by writing): on
  the iPad Text is the page's typed words (the old "Typed words" fold, which a sermon's page no
  longer has), on the Mac the sermon's typed words to read.
- **The notebook.** The page lies on the window's colour, inset, with a hairline edge and a soft
  shadow drawn beside the canvas (no mask or shadow on the canvas, which would slow the ink). The
  paper is white with the baseline rules, as at b929774, and uses the baseline dark/Dim colours
  (`DrawingFormat.nativePaper`, every drawing). The author chose this in the Mac handoff; the cloud
  cream paper and red margin were removed from the canvas and all pictures.
- **The dock.** On the iPad, where the box is 600 points or wider and the simple sermon tools are
  on, they stand in a dock outside the page on its right: Pen, Highlighter, Eraser, Question, the
  colours (or the eraser's choices), the thicknesses, Undo, Redo, Dim, the Zoom Window, Paste, All
  tools. Narrower (iPad portrait beside the chapter, the iPhone) the two-row toolbar stays. The
  dock's switch to All tools moves the page (the full toolbar comes over it and the page takes the
  dock's width); below 600 points simple and all are still the same height (decision 57's rule,
  SermonCaptureUITests' check, run at that width).
- **The passage on the left**: over the chapter beside the box, "⌂ Sermon passage" with the main
  passage (a tap goes back there with its verses chosen) and the verses of the chapter in view
  that the sermon cited ("cited here: 31, 35"). Those verses are marked in the text itself too
  ("Follow-ups built").
- **The reader's strip and the Sermon button** in the sermons' brown; chips brown when they're the
  main passage or being read.
- DebugScene: `h-points` (two points and a prayer line), `h-sermonpage` (the sermon's page
  tab by tab, `sermon-page-*.png`), WOL_DRAWING_OPEN's `tab-text|points|questions|prayer`; the
  summary lists the tabs' counts; its diagnostic point times are not shown in the app.

## Follow-ups built (2026-10-12)

### Strip, pinned row and cited verses

Two of the lanes' deferrals (BACKLOG `wol-1009-redesign-strip-labels`, `wol-1009-redesign-cited-verses`),
built and checked on the Mac (off-screen window renders, light and dark) and in an iPad Air 13-inch
simulator (portrait, and a landscape-sized window).

- **The strip's section names** (`ChapterMap.swift`, `ChapterMapLayout.stripLabels` in
  `Model/PageMargins.swift`, `PageMarginsTests`). The row under the strip, where only "1" and the
  last verse's number stood, now names NASB's sections, each starting at its tick, in the strip's
  small type: the section being read (the selection's, else the verses at the top of the screen)
  always, in the muted ink and a little heavier (cut short only when the strip is narrower than its
  name); then the other sections, nearest first, each only where it fits whole without touching
  another (8 points apart); then the last and first verse numbers where they still fit (a name at
  verse 1 stands where "1" was). A click on a name goes to its section. The row is the numbers'
  old height, so the head is no taller. Narrower than 150 points (beside the drawing box), or with
  no section names (another Bible's page, NASB's notes not on the device), the numbers alone, as
  before.
- **The pinned compact row** (`GlossLayout.pinned`, `PinnedGlossRow` and `GlossHost` in
  `MarginGlosses.swift`). When the text scrolls so a verse's gloss has gone above the top edge
  while the verse still shows (at least 6 points of it), a compact row is pinned at the top of the
  gloss column, as on the board: "8:24 · 2 sources ⌃" (or the one source's name), on the page's
  colour with a hairline under it, so the rest of the gloss slides under it. Of two verses sharing
  the top line, the later. The next gloss coming up pushes it up and away, as a list's sticky
  heading does. A click opens it in the study column like any gloss. The column's host follows the
  text view's scrolling itself (the clip view's bounds on the Mac, the scroll offset on the iPad)
  and only moves the row; it's drawn again only when another gloss is pinned. Where the glosses
  are hidden (iPad portrait, a narrow window) there's no row.
- **Cited verses marked in the text** (`Model/SermonCitations.swift`, `SermonCitationsTests`; a
  small change in `ChapterText.swift`). While a sermon is open, the verses of the chapter showing
  that it cites get a small dot in the sermons' brown before their numbers, at the numbers' height:
  not a highlight, so it never meets a highlight (on the words), a note's pen (after the number), a
  footnote letter or the commentary's dotted line (under the number). It's a small picture in the
  text (an attachment, a `.cited` target) with a word joiner to its number, outside every verse's
  words, so selections, anchors and copying are as they were. "Cites" means the sermon's cited
  passages (its strip's chips, the "cited here" list), not its own passage (the "Sermon passage"
  chip); a chapter cited whole marks every verse, and a passage running across chapters marks its
  part of each. Hovering on the Mac shows "Cited in “Held by God”"; a click, or a tap or long press
  on the iPad, says "Romans 8:28 is cited in “Held by God”" at the foot of the window. VoiceOver:
  an NSTextView doesn't hand an attachment's description to VoiceOver (checked), so the text view
  gets a rotor named "Cited in “Held by God”" that steps through the cited verses ("Verse 28, cited
  in “Held by God”" on the Mac; the verse read on the iPad, whose mark's picture also carries the
  words). With no sermon open there are no marks and no rotor. The marks are in the chapter
  layout's key, so opening or closing a sermon, or citing a passage, sets the page again.
- **Debug**: `topline=V[+O]` (the reader scrolled so that line is at its very top; in `WOL_MAC_THEN`
  for a pinned row), `highlight=N:COLOR`, `sermon-cite=REF` (after `sermon-demo,sermon=Held`).
- Not seen: VoiceOver itself speaking (the rotor and labels are tested, not heard), the Mac's
  hover tip live (the render has no pointer), a tap on the iPad's mark (tested through the model),
  and the pinned row on a real iPad while scrolling by finger.

### Handwriting marks

Two of the follow-ups in BACKLOG.md (`wol-1009-redesign-mark-kind`, `wol-1009-redesign-overview-dots`),
built 2026-10-12 on the Mac and the iPad.

- **Change to Question, Prayer or Action.** A mark on handwriting picked as the wrong kind is
  switched, not removed and marked again: its uid, the words read from the ink, its answer (or
  answered state) and its place on the page all stay. Offered wherever the mark's menu is: its
  badge on the page (the other two kinds, then Remove), the drawing box's Object Menu when the
  lasso holds marked writing (a chip with the mark's badge and a chevron after Question, Prayer and
  Action, and the same items in More; several marks: Change All to …), and each row in the note's,
  the sermon's and Today's lists (a … pill and the context menu, with Take Off the Page). In the
  box it's a change to the page like moving a mark: one step the box's Undo takes back
  (`DrawingController.changeKind`, `DrawingSurface.marksChanged`: the iPad's UndoManager, the Mac's
  own history), saved with the drawing. `recordQuestions` takes a kind only where the box changed
  it since it opened or last saved (its kind differs from the baseline's), so a change made
  elsewhere meanwhile isn't undone by the box's Save. From a list (and Claude's op) it's
  `StudyActions.changeKind`: `QuestionFlag.purpose` changes (already a defaulted string, so nothing
  new for CloudKit), the history says `question-changed-to-prayer`, and changing it back is the
  undo (the message says so); an open box showing that page follows. A typed line says what it is,
  so it's changed by editing the line (`QuestionPurpose.typedRule`; its row's menu says so).
- **Claude**: `changeQuestionKind` {question | note + text, `to`} (docs/claude-ops.md, the
  `change_study` description); refused for a typed one.
- **The iPad's badges take a finger.** The 30-point badge alone never got a tap over the iPad's
  canvas (the tap went to the canvas: in the simulator a dot was drawn, pencil-only nothing), so its
  menu, Remove included, had never opened by touch. The badge now has 44 points of room round it
  on the iPad (the Mac's is unchanged); `QuestionsUITests.testChangingAMarksKindByTouch` opens it.
- **The page overview's marks.** Each mark is its kind's badge (a question's ?, a prayer's heart, an
  action's walker: `OverviewMark`), so the kinds differ by shape; ContentKind gives all three his
  writing's green (decision 80's seven hues), so colour alone wouldn't tell them apart. Answered
  (an action: done) is quiet grey with a tick in the kind's colour, read from the study's flags
  after each change; VoiceOver hears "2 questions (1 answered), 1 prayer".
- **Checking**: QuestionsTests (`testChangingAMarksKindKeepsItAndMovesItsList`,
  `testTheBoxChangesAMarksKindAsOneStepToUndo`), `ClaudeOpsTests.testChangeQuestionKindByOps`,
  `tests/test_native_ops.py`; on the iPad `QuestionsUITests.testChangingAMarksKindByTouch` (badge
  menu, Undo and Redo, Save, the list's … menu). DebugScene (App/DebugScene+MarkKind.swift):
  `marks-demo` (every kind open and answered), `marks-change` (a question changed to an action from
  the list), and in the box `kind-lasso` (the Mac), `kind-question|prayer|action`; renders
  `note-marks.png`, `sermon-actions.png`, `overview-marks.png`.
