# Logos, taken apart: what Words of Life learned (2026-10-16)

The author asked to look at Logos and see how Words of Life could become far more by learning how
Logos does five things: its original-language translations (the reverse interlinear), moving tabs
about on Mac, iPad and iPhone, the content it offers, references that are blue everywhere (hover to
see the verse, click to go), and how it handles Bibles.

How this was found:
- **Logos 54.2 as installed on this Mac**, read only: the app bundle, its assemblies' names, and the
  schemas of its SQLite stores in `~/Library/Application Support/Logos4` (copied first, since Logos
  was running). Its books, Bibles and datasets are encrypted; nothing was decrypted, and no text or
  data of Logos's went into Words of Life. Only how it's built.
- **Logos's help pages, forum and wiki**, and **RefTagger's own script** (Faithlife's reference
  tagger for web pages).
- **Words of Life's own code and decisions**, for what it already had.

What came of it is decisions 96–100 in [native-plan.md](native-plan.md) (built 2026-10-16 in five
lanes; each lane's notes are in [lanes/](lanes/)). What's left is at the end.

## How Logos is built

- A .NET 10 core (about 400 C# assemblies) holds every view model, shared with the Windows build.
  The Mac draws its own AppKit views over them through a bridge of about 5,900 wrapper classes; a
  C++ engine ("Sinai") lays out text, indexes and opens the encrypted books; newer tools (Notes,
  Home, Search, Reading Plans, Sermon Builder) are React pages inside an embedded Chromium. It's
  1.7 GB, three UI technologies, and caches 4.3 GB of thumbnails. **Lesson: stay native SwiftUI and
  TextKit, as Words of Life is.**
- Each kind of thing has its own SQLite file with a version table and backups before migrating;
  rebuildable indexes and caches (`Data/`) are kept apart from his own synced documents
  (`Documents/`). Words of Life already does this: the study in SwiftData, reference files rebuilt
  by Python.

## 1. Original languages: the reverse interlinear

**Logos.**
- Every English word of a reverse-interlinear Bible is joined to one token of the Greek or Hebrew
  (by hand, Rick Brannan for the LEB). The tagging (lemma, morphology, Strong's, sense) lives once,
  on the original text, and everything travels through that join: hover, selection, search, notes,
  "sympathetic highlighting" (the same word lit in every open pane).
- Rows under each English word: Surface, Manuscript, Lemma, Root, Morphology, Strong's,
  Transliteration, Louw-Nida/Sense, chosen by right-clicking a row label. Inline (⌘I), or a ribbon
  under the text (⌘⇧R) that scrolls with it. On mobile there's no interlinear, only a Word Info
  card on long-press.
- A bullet on the English row marks a Greek word not translated; a bullet on the lemma row an
  English word added.
- Morph search: `@` after a word picks a form; results in Passages, Aligned and Analysis views.
- Highlight anchors keep "word numbers" (`gnt/123153`), so a mark follows its word across versions.

**Words of Life now** (decisions 94, 97, 98):
- NASB95's words are joined to STEPBible's Greek and Hebrew from open data (decision 94, 92% right
  on its hand-checked set; Lockman's tagged NASB95 asked for on 2026-10-15).
- **English order** under each NASB95 word, the rows he chooses, inline as real text (selection,
  marks, notes, ink untouched), a ribbon when the page is narrow, a tap opening the word study.
- **Sympathetic highlighting**: one focus lights a word's partners in the English, its column, the
  original-order chips, the Greek NT on the page or under the verse, and the notes pane.
- **Search the Greek and Hebrew** by Strong's, word, transliteration or parsing in words ("aorist
  imperative in John"), counted by book, word and form, each hit's English marked in NASB95.

## 2. Panels, tabs and layouts

**Logos.**
- Desktop: a grid of tiles, each a tab group; drag a tab and an outline shows where it lands
  (Shift-drag moves the whole tile, ⌘-drag duplicates); floating windows for other screens; each tab
  has its own history and text size. Its saved layout is XML of tiles on a 24×24 grid, each panel a
  pipe-delimited settings string that the same app also uses for history, favorites and links.
- **Link sets A/B/C** scroll panels together; a linked commentary series changes volume with the book.
- **Layouts** keep everything with sizes; one is saved by itself on quit ("Application Closed", the
  last ten kept, synced); six stock tile arrangements re-tile without closing anything.
- Mobile (v54): tabs and layouts are a switch; the phone splits a tab in two with a divider; the
  tablet shows up to four tiles; a Tabs view, swipe between tabs, a link letter under each tab;
  mobile layouts are JSON (columns → rows with percentages) and sync only within a device class.

**Words of Life now** (decision 99): the column beside the text is a tab group (up to 24 tabs, one
or two showing side by side, or below the text), with a strip, drag to reorder or onto a side, a
menu per tab, linked or not to the Bible's reading, sizes kept as shares of the room, ⌃Tab/⌃W,
View › Arrange, layouts that keep tabs, links and sizes, and each device's last five "when I last
closed" layouts. The iPhone gets the same tabs below the text with a swipe between them.

## 3. References: blue everywhere, hover to see, click to go

**Logos.**
- In its books, references are tagged when the book is made (a bare "12:3" resolved to the last book
  named). Hover shows the verse in your preferred Bible; click opens it there (or in the panel
  marked "Send hyperlinks here"); Shift-click opens another copy; a footnote letter opens a list of
  its references, each previewed on hover.
- References typed in a note become links once a space follows.
- **RefTagger** (read from its script): book + chapter + verse with suffixes a–z/ff, ranges with any
  dash including across chapters, continuations (`; 4:5`, `, 8`, `and 9`, `cf. v. 5`), a version
  after a reference applying to it, single-chapter books, chapters alone off by default, chapters
  over 155 refused. Tooltip after 250 ms, gone 300 ms after leaving; on touch the first tap
  previews and the second follows.
- Logos's mobile popups are its weak spot: no scrolling past the cited verses, no links inside.
- One grammar for every reference: `<datatype>.<book>.<chapter>.<verse>` (`bible+esv.64.3.16`,
  Matthew = 61), stored with two sortable keys so "notes on this passage" is a range query. URL
  schemes `logosref:`, `logosres:`, `ref.ly`; Mac Services "Copy Bible Verses" and "Replace with
  Passage".

**Words of Life now** (decisions 96, 100): one scanner reads what RefTagger reads, plus "v. 5",
"ch. 4" and a bare "12:3" against the page's own passage, and chapters alone in his notes and
lists; every surface that shows prose links them (commentaries, Every work, dictionaries, lexicons,
word studies, sermons, books, the vault, Today, fathers, topics, creeds, people and places, hymns,
clippings, Ask my notes, prayer, NASB95 footnotes, and his own notes, coloured as he types). Hover
previews after 250 ms; click goes there with Back; ⌘-click a new window; on touch the first tap
previews. The preview scrolls with context, follows its own links, and is in the version the text
names or his chosen preview Bible. `wordsoflife://ref/…` links take Logos's numbering too, and the
Mac has Services to copy verses, replace a reference with its passage, or open it.

## 4. Bibles

**Logos.**
- Each Bible's versification is its datatype (`bible+esv`, `bible+lxx`…), about 300 schemes with
  maps between them, so a link written in one numbering opens at the right verse in another, and a
  note on a reference shows in every Bible ("corresponding text").
- A ranked list of preferred Bibles ("like golf, lower is higher") picks which opens for "Jn 3:16"
  and which previews.
- Parallel resource sets: ← → cycles the panel through every Bible with the verse.
- **Text Comparison**: differing words in blue, red dots to see the base's words, % difference per
  verse, base text inline with missing words struck through, ignore case/punctuation, follow the
  active Bible.
- Notes anchored to a reference show in every Bible; highlights belong to one version.

**Words of Life** already had: NASB95 as the study text, 19 translations placed at NASB95's numbers by
STEPBible's TVTMS (decision 73), any Bible as the page's text (decision 66), one under each verse
(decision 28), notes and marks on NASB95 verses, marks made on another Bible landing on NASB95's
whole verses. **Now also** (decision 100): Compare in the Translations tab as Logos's Text
Comparison does it, ⌥⌘← / ⌥⌘→ stepping the page's Bible, links and Services.

## 5. Content

Logos's library on this Mac: 597 catalogue records (563 downloaded), 103 commentaries, 83 reverse
interlinears, 16 Bibles, 7 lexicons, 151 datasets (people, places, things, events; "All the…"
series: prayers, miracles, parables, covenants…; NT use of the OT; reported speech; pericopes;
timeline; Bible Sense Lexicon). Words of Life's open library already covers most categories with
openly licensed or public-domain equivalents (64 commentaries, 18 dictionaries, five lexicons,
Louw–Nida and SDBH from UBS, TSK cross-references, Theographic people and places, OpenBible
geocoding and topics, MACULA and BHSA syntax, HOTTP and SBLGNT variants, 160 classic books,
Spurgeon's sermons, church fathers by verse, creeds).

| Logos | Open equivalent | In Words of Life |
|---|---|---|
| Reverse interlinears | Own NASB95 alignment from STEPBible/BSB; Clear Bible's hand-corrected BSB↔SBLGNT/WLC alignments (CC BY 4.0) | NASB95 (decision 94); Clear's not stored |
| BDAG, HALOT | Abbott-Smith (TEI, public domain), Dodson, TBESG/TBESH, full LSJ, BDB | All but Abbott-Smith |
| Bible Sense Lexicon / Louw-Nida | UBS Dictionary of NT Greek and SDBH (CC BY-SA 4.0) | Yes |
| Lexham Syntactic GNT, Cascadia | MACULA Greek and Hebrew (CC BY 4.0) | Yes (decision 72) |
| Factbook, Biblical People/Places/Events | Theographic, STEPBible TIPNR (CC BY 4.0) | Theographic; TIPNR not yet |
| Cross references | TSK, OpenBible votes, UBS Parallel Passages | Yes |
| "All the…" datasets, Propositional Outlines, Discourse GNT, Cultural Concepts | Nothing open found (Nave's and Torrey's topics come nearest) | Topics only |

## What's left (not built in this push)

Worth building next, roughly in order of what the author would use:
1. **Preferred Bibles as a ranked list** (Logos's Prioritize): one list deciding the preview Bible,
   Compare's versions and which Bible a link opens, in place of three separate settings.
2. **Notes and marks that follow a word across Bibles** by original-language word (Logos's word
   numbers): a mark made on the ESV landing on NASB95's word, not its whole verse.
3. **A Factbook-style page** for a person, place, word or theme: everything the library has on it in
   one place (Theographic, dictionaries, topics, the word study, maps, sermons, his notes).
4. **Passage Guide / Exegetical Guide**: Every work and At a glance (decision 90) are most of the
   Passage Guide; a Word by Word section with a "lemmas used N times or fewer" filter would make
   English order a vocabulary drill.
5. **Link sets beyond "follow the Bible"**: two books linked to each other; a commentary series
   changing volume with the book.
6. **Floating windows on the Mac** for a second screen (windows exist; dragging a tab out to make
   one doesn't).
7. **Reading plans' markers in the text**, "Skip to latest" and "Mark as if read on time".
8. **Content**: Abbott-Smith, STEPBible TIPNR names, Clear's BSB alignments as a check on NASB95's.

Every lane's "Not seen" list is in its notes; the ones that matter most: real pointer hover on the
Mac and the iPad, dragging a tab by finger, VoiceOver over the interlinear rows, and the Mac
Services from another app's menu.
