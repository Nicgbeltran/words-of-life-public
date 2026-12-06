# What would make Words of Life 10× better for long-term study

Researched 2026-10-04 (web search and Parallel search). Words of Life already does capture well: exact-word notes and 70 highlight styles, notebooks, tags, saved filters, study documents, handwriting, Claude drafts. Serious apps add three other things: **context** (cross-references, original languages, people and places), **retention** (bringing back what you wrote and memorised), and **habit** (reading plans and a reading log). This page ranks what to add, keeping the app's rules: local first, no Scripture in git, nothing generated as Scripture, licences checked before any data comes in.

**Built on 2026-10-04 (web app 0.10–0.13.1):** the off-disk backup, #1 Daily Review and On this day, #2 cross-references (344,799 from OpenBible.info, loaded 2026-10-04) and your own passage links, #4 reading log, plans and Bible map, #5 Scripture memory, #6 topic introductions, #7 study prompts and open questions, and prayers. Also Related notes, a local first step towards #10. #3 word study (STEPBible) and #9 people, places and events (Theographic) followed the same day (0.14). Still to come: the rest of #10, #11, and these features in the native app.

## Ranked recommendations

| # | Feature | Why it matters over years | Data and licence | Size |
|---|---|---|---|---|
| 1 | **Daily Review** of your own notes and highlights, plus **On this day** | Notes written years ago stop being found. Readwise built a business on bringing back highlights at the right time; a few cards a day keeps your study alive. Actions per card: keep, less often, never again, open, edit. | Your own data only | Small |
| 2 | **Cross-references in the margin**, plus your **own passage-to-passage links** | Blue Letter Bible users single out the Treasury of Scripture Knowledge as what makes study deep. Show the strongest few per verse with a peek at the text, follow chains, and save links you discover with a sentence on why. | OpenBible.info: about 340,000 links ranked by votes, from the public-domain TSK. **CC BY**: credit "Cross-references from OpenBible.info". | Small–medium |
| 3 | **Hebrew and Greek word study** | Tap a verse to see its original words with gloss, Strong's number and morphology, then every place a word occurs and your own notes on those verses. This is what Accordance and Logos are chosen for. | STEPBible TAHOT/TAGNT plus the TBESH/TBESG lexicons, **CC BY 4.0** (Tyndale House). Or the Berean interlinear and BSB text, **public domain** since 2023, word-aligned in English, which also gives a free second translation to compare with. NASB95 isn't word-aligned, so with it this is a panel per verse. | Medium–large |
| 4 | **Reading log and plans** | Mark chapters read (or detect it), a heat map of the whole Bible over the years (what you've never read or written on), and plans such as M'Cheyne, chronological or NT in 90 days. Logos rebuilt its plans in 2026 to be forgiving: you reshape a plan without losing what you've read. | Plans are lists of references; your log is your own data | Small |
| 5 | **Scripture memory** | Type the first letters, cloze, and reviews scheduled by FSRS (the open algorithm Anki uses), in the same daily session as #1. On iPhone, a lock-screen widget with today's verse. | MIT-licensed Swift FSRS packages exist (`4rays/swift-fsrs`, `bootuz/SwiftFSRS`); verses stay local | Medium |
| 6 | **Topic pages** (your own chain study) | One page per theme (Adoption, Holiness), with your summary at the top and everything tagged or linked to it in Bible order below. It grows over decades. It builds on tags and study documents; notebook introductions are already in BACKLOG. | Your own data | Medium |
| 7 | **Study prompts in notes**: observation, interpretation, application, and open questions | Inductive study made easy, with a list of the questions you haven't answered yet, by passage. | None | Small |
| 8 | **Prayer and sermon notes tied to passages** | Prayer items with verses and an answered date; sermon notes with date, speaker and passages, quick to start on iPhone in church. | Your own data | Small (after the native app is on the iPhone) |
| 9 | **People, places, timeline** | See who and where the chapter mentions, a map, a timeline of events, and "everything I've written about David". | Theographic (people, places, events), **CC BY-SA 4.0** (corrected 2026-10-07: its repository and the LICENSE.txt in its data say Attribution-ShareAlike, not CC BY); OpenBible geocoding, **CC BY 4.0** | Medium–large |
| 10 | **Private AI** | On the device: Apple's Foundation Models (macOS/iOS 26, so this Mac's 26.3 qualifies) can summarise your notes on a passage or tag, suggest tags and write review questions, with nothing leaving the Mac. On-device embeddings (`NLContextualEmbedding`) find "notes about fear" when you wrote "anxious". In the cloud: Lockman's AI policy (page dated 2026-09-22) lets AI systems, Claude among them, quote up to 1,000 NASB95 verses per answer for retrieval and citation, marked "(NASB 1995)", but never for training. So an in-app "Ask" grounded in your notes fits the licence if it keeps the drafts-to-accept rule. | Licence confirmed for retrieval and citation | Medium |
| 11 | **Search your handwriting** | PencilKit's `PKStrokeRecognizer` reads handwriting on the device in iOS, iPadOS and macOS 27. That closes the BACKLOG item "handwriting isn't searchable". | Needs OS 27 and Xcode 27; this Mac runs 26.3 | Small, once on 27 |

## The foundation comes first: decades of notes have to survive

- **An independent backup.** The Archive and the native Backups folder are on the same disk as the database, and this disk is 98% full (12 GB free on 2026-10-04). A daily copy to iCloud Drive or Google Drive, with a monthly restore test, matters more than any feature here.
- **Finish native parity and iCloud sync** (waiting on the Xcode sign-in). Review, memory, reading plans, prayer and sermon notes are phone-shaped. Building them twice, on the web and natively, doubles the work, so: put datasets (cross-references, lexicons, plans) in one shared resource database both apps read, and build new UI in the native app once it's the daily driver.
- **Crash safety** (done 2026-10-04, `docs/native-plan.md` decision 11): unsaved notes survive a crash, the store never stops the app at launch, and a store copy is taken before model changes.

## Suggested order

1. Independent backup, then iCloud sync on real devices.
2. Daily Review and On this day (#1): small, and every note you've already written becomes more valuable.
3. Cross-references and your own links (#2).
4. Reading log and plans (#4), then memory (#5) in the same daily session.
5. Word study (#3) on STEPBible or Berean data, with BSB as a free comparison text.
6. Topic pages (#6), then private AI (#10) over everything above.

## Left out on purpose

Social features and group sharing (the app is private), paid commentary libraries (licensing, and Logos already does that well), and AI writing for you (drafts stay drafts until you accept them).

## Sources

- OpenBible.info cross-references, CC BY: [Learn of Christ review of OpenBible](https://learnofchrist.com/resources/openbible), [KJVStudy data sources](https://git.kennethreitz.org/kennethreitz/kjvstudy.org/src/commit/0a3edf9df2c262a4aee92e2b5a06b075fba2475b/DATA_SOURCES.md)
- STEPBible data, CC BY 4.0: [STEPBible-Data on GitHub](https://github.com/STEPBible/STEPBible-Data)
- Berean Bible public domain: [berean.bible terms](https://berean.bible/terms.htm), [interlinearbible.com](https://interlinearbible.com/)
- Theographic, CC BY-SA 4.0 (corrected 2026-10-07; earlier written here as CC BY 4.0): [Theographic Bible Metadata on GitHub](https://github.com/robertrouse/theographic-bible-metadata), [viz.bible Bible data](https://viz.bible/bible-data/), [About Theographic](https://theographic.notion.site/About-Theographic-bb40cb93b1ac43bd98252abce225d530)
- OpenBible geocoding, CC BY 4.0: [Bible-Geocoding-Data](https://github.com/openbibleinfo/Bible-Geocoding-Data)
- Lockman NASB permissions, including AI usage: [Permission to Quote](https://www.lockman.org/permission-to-quote-copyright-trademark-information/)
- Readwise Daily Review: [readwise.io](https://readwise.io/), [Andy Matuschak on Readwise](https://notes.andymatuschak.org/zAt1K9ARQYguinoHH8cfaqQ?stackedNotes=z8QSUyNdq3CMK79KSnCW7QTR1MPHEFi4Q2LY8)
- Scripture memory: [The Bible Memory App](https://apps.apple.com/us/app/bible-memory-scripture-typer/id496790833); FSRS: [open-spaced-repetition](https://github.com/open-spaced-repetition), [swift-fsrs](https://swiftpackageregistry.com/4rays/swift-fsrs)
- Logos 2025–26 (Study Assistant, reading plans): [August 2026 release](https://www.logos.com/grow/release-august-2026/), [release notes](https://logos.com/release-notes)
- App comparisons: [Logos vs Accordance vs Olive Tree](https://learnofchrist.com/resources/compare/logos-vs-accordance-vs-olive-tree), [Blue Letter Bible reviews](https://apps.apple.com/gb/app/blue-letter-bible/id365547505), [Pencil Bible](https://pencilbible.com/)
- Apple on-device AI: [Foundation Models overview](https://www.cultofmac.com/news/apple-foundation-models-framework), [PencilKit handwriting recognition](https://developer.apple.com/documentation/pencilkit/recognizing-handwriting-and-converting-to-text.md), [NaturalLanguage embeddings](https://swiftpackageregistry.com/buh/NaturalLanguageEmbeddings)
- Inductive method: [Logos: 7 steps of inductive study](https://www.logos.com/grow/how-to-inductive-bible-study)

## Open library (researched and built 2026-10-04, release 0.15)

Asked for open resources that would multiply the app's value, with GPT (Codex, extra-high reasoning, live web search) asked independently for ideas. Both arrived at the same core: a modern study note beside the passage, a second translation, parallel passages and sense-level word meanings. GPT's top five were Tyndale Open Study Notes, the Berean Standard Bible with its alignment tables, UBS Parallel Passages and the two UBS semantic dictionaries; Nave's and Torrey's, the Tyndale Bible Dictionary, JFB, the Catena Aurea, Brenton's Septuagint, the Westminster standards, an offline atlas and local embeddings followed.

**Built in 0.15**, every source's licence checked at the source:

| Resource | What it gives | Licence | From |
|---|---|---|---|
| BSB, KJV, ASV, WEB, YLT, LSV, Darby, Geneva 1599, JPS 1917 | Compare any verses; read one beside NASB95 | Public domain; LSV CC BY-SA 4.0 | Free Use Bible API (bible.helloao.org), from eBible.org and berean.bible |
| Tyndale Open Study Notes | Modern verse-by-verse notes and book introductions | CC BY-SA 4.0 (Tyndale House) | helloao |
| Matthew Henry, JFB, Gill, Clarke, Keil & Delitzsch, Calvin | Historic commentary voices | Public domain | helloao |
| Church fathers by verse (72,440 excerpts, 135 writers) | The early and medieval church on each verse | Public-domain dedication; **only** excerpts from public-domain sources dated before 1930 are loaded | HistoricalChristianFaith Commentaries-Database |
| Nave's (4,673 topics) and Torrey's (623) | Topics for a verse; topic pages with your notes | Public domain (CCEL editions) | CCEL ThML |
| 35 confessions and catechisms (15,550 proof texts) | Where the confessions cite a verse; read them whole | Unlicense, leaving out the 8 documents Creeds.json lists as copyrighted | Creeds.json |
| Spurgeon, Morning and Evening | A daily reading on Today | Public domain (CCEL) | CCEL ThML |
| UBS Parallel Passages (2,190 sets) | Gospel parallels, Kings–Chronicles, OT quoted in NT | CC BY-SA 4.0 | ubsicap/ubs-open-license |
| UBS Greek NT dictionary (Louw–Nida) and SDBH Hebrew dictionary | Meanings by sense with semantic domains and verses | CC BY-SA 4.0 | ubsicap/ubs-open-license |

**Decisions.**

- *One reference database* (`library.sqlite3`, about 420 MB) beside the others, never exported; downloads stay in `~/Downloads/Words of Life data` so it can be rebuilt. The helloao full database (11–13 GB) was refused for disk space; only chosen works are fetched, chapter by chapter, once.
- *Church fathers*: GPT advised against the whole database because its licence keeps fair-use excerpts of copyrighted translations. Those are the unlinked excerpts (17,000, mostly from modern anthologies) and modern writers; the loader keeps only rows linked to public-domain collections (CCEL, New Advent, historicalchristian.faith's PD texts, archive.org and similar) and written before 1930. Some medieval texts in that collection were machine-translated by its editors; the panel says so.
- *Versification*: the UBS parallels and Hebrew dictionary number the Old Testament as the Hebrew does; both are renumbered to English with STEPBible's TAHOT table, so Psalm 18:2–3 (Hebrew) opens Psalm 18:1–2. Brenton's Septuagint was left out of verse-by-verse comparison because its numbering differs throughout (Psalms, Jeremiah's order); a mapping would be needed first.
- *Never NASB95 by alignment*: the other translations sit beside NASB95; nothing is aligned to NASB95's words, and missing NASB95 verses are never filled from another translation.
- *Commentary ranges*: Henry, Keil & Delitzsch and Calvin write by sections, so a verse inside a section shows that section; verse-by-verse commentaries show their nearest earlier note only when they have none on the verse, labelled as such.

**Next, in order** (each checked for licence; none needs a service at reading time):

1. ~~*CrossWire SWORD modules*~~ — built in 0.16: Treasury of David, Barnes, Daily Light, ISBE, Smith's, and the complete Henry and Clarke (`server/sword.py` reads zCom/zCom4, RawLD and zLD; every module "Public Domain" in its `.conf`). JFB's module is an abridgement, so the helloao JFB stays (it lacks Song of Solomon).
2. ~~*Tyndale Open Bible Dictionary* and Tyndale's official study-notes XML~~ — built in 0.17 from Tyndale's own zips (no need for Aquifer's adaptation): notes, introductions, profiles, theme articles, dictionary.
3. ~~*BSB translation tables*~~ — built in 0.19 (`server/bsb.py`): the English-order view in Hebrew/Greek and "The BSB renders it" in word studies.
4. ~~*Offline atlas*~~ — built in 0.18 (`server/atlas.py`, `src/Atlas.tsx`): Natural Earth land, lakes and rivers, Theographic places, the UBS routes.
5. ~~*Local meaning search*~~ — built in 0.19 (`server/meaning.py`) with qwen3-embedding:0.6b in Ollama, already on this Mac. Apple's built-in NaturalLanguage embeddings were tried first and ranked poorly ("the genealogy of Noah" above "Do not fear" for "anxious about the future"); qwen3 ranked all three test queries right.
6. ~~*Septuagint* with a verse mapping~~ — built in 0.19 (`server/septuagint.py`). STEPBible's TVTMS versification table (CC BY) was considered, but choosing its columns needs its 430 sections of tests; aligning Brenton's English with the KJV by content gave the same results on every checked case (Psalms, Malachi 4, Joel 2:28, Jeremiah 31:31, Exodus 20:13, Daniel 3:24) and is checkable. Still open: MACULA syntax (CC BY 4.0 parts only) for clause-level study; HOTTP textual notes (CC BY-SA 4.0).

Sources: [Free Use Bible API](https://bible.helloao.org/docs/), [Tyndale Open Resources](https://tyndaleopenresources.com/), [berean.bible terms](https://berean.bible/terms.htm), [eBible.org](https://ebible.org/), [UBS open licence resources](https://github.com/ubsicap/ubs-open-license), [Creeds.json](https://github.com/NonlinearFruit/Creeds.json), [Commentaries-Database and its licence](https://github.com/HistoricalChristianFaith/Commentaries-Database), [CCEL Nave's](https://ccel.org/ccel/nave/bible.html), [CCEL Torrey's](https://www.ccel.org/ccel/torrey/ttt.html), [CrossWire modules](https://www.crosswire.org/ftpmirror/pub/sword/raw/mods.d/), [Aquifer Open Bible Dictionary](https://github.com/BibleAquifer/AquiferOpenBibleDictionary), [MACULA Greek](https://github.com/Clear-Bible/macula-greek), [Natural Earth terms](https://www.naturalearthdata.com/about/terms-of-use/), [all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2).

## Topic Guide (researched and built 2026-10-04, release 0.20)

After 0.19 the question was what would make the library and the author's own study most useful together. GPT (extra-high reasoning, with web search) ranked six candidates; Claude's own pass agreed on the first:

| Rank | Candidate | Value now | Effort / risk |
|---|---|---|---|
| 1 | **Topic Guide**: one theme across notes, passages and the library, saved as a study | High: connects what's loaded with the author's own notes | Medium; retrieval quality and saving need care |
| 2 | Semantic related notes and verses | Medium–high; improves an existing panel | Small |
| 3 | ~~Logos notes import~~ Done 2026-10-13 (`scripts/logos_import.py`, README › Your Logos study): notes, highlights, notebooks and passage lists from Logos's local databases, on whole verses | Possibly very high; depends on what Logos exports keep | Medium–large; unknown export fidelity |
| 4 | Cross-chapter annotations | High for passages across a chapter break | Large; touches every anchor invariant |
| 5 | Native library parity | Valuable once native is the daily app | Medium |
| 6 | Ask your study (local LLM) | Promising; Claude drafts already cover it | Large; grounding and evaluation |

User evidence behind it (forum posts, qualitative): an Accordance user with 16 years of notes they can't search well; Logos users relying on guides that gather resources and personal notes; a 2026 Accordance request for AI answers that link their sources and show disagreement. Sources: [Accordance: search user notes](https://support.accordancebible.com/hc/en-us/community/posts/38587618331547-Search-User-Notes), [Logos: notes, clippings and workflows](https://community.logos.com/forums/topic/148340-notes-clippings-and-workflows/), [Olive Tree review](https://exegeticaltools.com/2022/03/02/review-of-olive-tree-bible-software/), [Accordance: AI research assistant](https://support.accordancebible.com/hc/en-us/community/posts/51263265744539-AI-Research-Assistant-Not-just-smarter-search).

**Decisions.**

- *Reasons, not a score*: each passage shows why it's there (close in meaning, and each index listing it, counted once per source). A passage needs closeness in meaning or several sources; agreement is retrieval overlap, not proof, and the page says to read in context.
- *Your notes first, and labelled*: notes about the theme are kept apart from notes that merely sit on a key passage.
- *No new model, no generated text*: the same qwen3-embedding in Ollama; library items are embedded by their names, headings and opening text (about 24,000 items, 25 minutes once). Without Ollama the guide uses names, words and the indexes' own passages, and says so.
- *Durable keys*: library rows get new ids on every rebuild, so vectors and saved items use `source|name` (topics, `|n` for repeats), `source|key` (articles) and `creed|ord` (confession sections).
- *Saved studies are study data*: their own tables (schema 9), each item a locator plus a snapshot of what it said; notes resolve to their current revision with a "revised since" flag; Trash keeps the snapshot. Exported as an extra archive section, so the archive stays version 8 (the native app ignores the section rather than rejecting the file).
- Left for later: ambiguous themes offering several meanings to choose from; refreshing a saved study against a new guide as reviewable changes; the native app reading topic studies.

## More commentaries and reading them beside the text (built 2026-10-04, release 0.21)

Asked for "a couple more commentaries" and an easy way to read commentary side by side. CrossWire's module list (427 `.conf` files, read 2026-10-04) has 27 English commentaries; their licences decided the choice:

| Module | Licence in its `.conf` | Decision |
|---|---|---|
| Wesley's Notes on the Bible | Public Domain | **Added**: the whole Bible, short notes, a Methodist voice beside Henry, Gill and Calvin |
| Catena Aurea (Aquinas) | Public Domain | **Added**: the fathers on the Gospels, section by section |
| Luther's Commentary on Selected Passages | Public Domain | **Added**: Galatians, the Sermon on the Mount, Genesis 4–9, sermons, prefaces |
| Robertson's Word Pictures | "Copyrighted; Free non-commercial distribution" | Left out: not public domain (1930–33) |
| Geneva Bible Translation Notes, Family Bible Notes | none given | Left out for now: public domain by age, but the modules don't say |
| Scofield (1917), People's NT, Burkitt, Lightfoot, Abbott, Henry's Concise, TSK | Public Domain | Not added: Scofield and Henry's Concise overlap what's loaded; the others are narrower. Each is one line in `server/opendata.py` and `server/library.py` if wanted |

**Decisions.**

- *Each module's text where it first appears*: Wesley's index points some verses (265) at the previous chapter's last note, and Luther's repeats a placeholder ("No Commentary on these verses is yet included") on hundreds of chapters and each book's preface on every chapter of the book. The loader keeps a text only at its first position; Luther's prefaces become book introductions.
- *The Catena's sections*: its index marks where each section starts ("Ver. 3-6."), so each runs to the next, as Henry's sections do.
- *A chapter at a time*: the column asks for one commentary on one chapter (`/api/chapter-commentary`, about 8 ms), with every commentary's count on that chapter for the menu, instead of the verse panel's all-at-once answer.
- *Checked over and over*: `scripts/check_commentary.py` read all 12 commentaries on all 1,189 chapters three times (46,371 answers, median 8 ms) and found Matthew Henry's characters escaped twice (`&#226;`) and Calvin's CCEL footnote numbers (`[[415]`), both now cleaned when loading; `scripts/fuzz-beside.mjs` drives the column in a headless Chrome (a hidden window pauses timers, so the in-app browser couldn't); its batches found a note left below the top after the selection bar shrank the column, a note marked before any note began, and a reopened column marking the top verse instead of the selection, all fixed.

