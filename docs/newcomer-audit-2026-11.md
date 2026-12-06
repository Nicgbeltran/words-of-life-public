# A newcomer's audit, and the roles one person plays (2026-11-27, 0.161.0)

The author asked on 2026-11-27 for a deep roleplay of a brand-new user trying the app on the Mac, iPad and
iPhone for every purpose it has, with suggestions on speed and usability, then research into the roles
he plays himself (casual reader, serious writer, sermon preparer, Bible study preparer, personal study,
topical studies, deep dives into books, books as a whole, theology as a whole) and how each would use
the app.

The earlier walk (docs/newcomer-walkthrough.md, 0.57, 72 ideas, all built in 0.59) was done from
screenshots and code. This one drove the 0.161.0 (221) build itself, 100 releases later.

**How it was made.**
- **iPad and iPhone:** the gate's debug-hooks build of main (f94f51c2), installed fresh on two new
  simulators (iPad Air 13-inch M4 and iPhone 17 Pro, iOS 26.5). NASB95 and the reference files were
  copied in as the gate does, on a blank scratch study, and driven with AXe like a newcomer would.
- **Mac:** a clean Debug build of the same commit, rendered off-screen (`WOL_SNAPSHOT`) on a blank study.
- **Speed:** the real-use timing log from his own devices for the last 5–7 days (`wol timing`).
- **Roles:** a research pass over sermon-prep, small-group, inductive, synthetic and theology methods,
  and how Logos, Accordance, Olive Tree, YouVersion, Dwell, Goodnotes and Obsidian serve them. Sources
  are linked inline.
- Screenshots are in the session's scratch folder, not in Git: they show his vault and copyrighted books.

**Limits.**
- The simulators ran while other sessions' release gates had the load average at 105, so simulator
  timings are only rough. The real-device numbers come from the timing log, not from this run.
- No real Pencil, no real iCloud.
- A debug copy hides first-run tips unless `WOL_HINTS=show`. The first iPad pass was made without them,
  then repeated with them on.
- The Mac render picked up the debug copies' own settings suite (KJV under each verse, Context open), so
  the Mac view isn't exactly a newcomer's.

---

## 1. The five things that matter most

1. **The iPad stalls while he writes.** His iPad logged 1,356 felt stalls in 5 days, totalling 418 s.
   92% of them were in the drawing box. A pen stroke's stall has a median of 0.10 s, and one in twenty
   is over 1.7 s. A stall over 0.1 s on ink is felt (Nielsen's limit), and the iPad is where he
   takes sermon notes. Nothing else on this list matters as much.
2. **There's no front door.** A newcomer opens straight onto Romans 8 with nine head buttons, margin
   notes from "Henry", a Notes column offering four ways to start a note, and a tip about verse numbers.
   Nothing asks what they came to do. Every app in the research that handles this well starts from the
   task: Logos's Get Started wizard and QuickStart layouts, Accordance's do-it-for-me tutorial, Notion's
   template gallery. Words of Life already has the parts: starting-point layouts, guided studies, Today.
   Nothing ties them to a purpose.
3. **The guided studies are the right idea, and hidden and too few.** `StudyWorkflows` runs studies of
   1 to 30 steps, each step able to open a tool. It ships three: Read closely, After the sermon and One
   word. On the iPad they sit behind a small "Study tools" button in the Notes column. None covers
   sermon preparation, a group lesson, a book overview, a topical study or a doctrine, which are most of
   his roles.
4. **Sermon capture starts well and ends badly.** One tap starts a dated sermon page, and that is
   excellent. But no title, speaker or passage is asked for, the column beside stays empty for the
   whole sermon, and two buttons (End sermon, Close/Done) seem to do the same thing. End sermon dropped
   the newcomer on whatever tab was next door (Clippings) with no word of where the sermon went. The
   research's single best habit, reviewing within 24 hours, has a guided study (After the sermon) that
   nothing offers him the next day.
5. **Names a newcomer can't read.** Make room, This Verse's Story, Every work · 62, +61, Context 22,
   "follows the selection", Clippings, My words, Memory, Topic Guide next to Topic studies. Each is
   defined in docs/glossary.md, but on screen most are an icon or a word with no hint.

---

## 2. Speed, measured on his devices (the timing log, 2026-11-22 to 11-27)

| Device | What | Measured | Feels right at |
|---|---|---|---|
| iPad | felt stalls | 1,356 in 5 days, 418 s; 1,246 of them in the drawing box | — |
| iPad | a pen stroke in the drawing box | 359 stalls: median 0.10 s, 95th 1.70 s, longest 1.86 s | under 0.1 s every time |
| iPad | changing tool in the box | 95th 1.21 s | under 0.1 s |
| iPad | opening sermon writing | median 0.26 s, 95th 4.43 s | under 1 s |
| iPad | selecting a verse | 95th 4.46 s (9 stalls) | under 0.1 s |
| iPad | launch to first frame | 7.4 s; "box" (restoring the drawing box) alone took 1.0–5.5 s in three launches | about 2 s |
| iPad | launch until the last stall | 20.5 s | about 5 s |
| iPad | Bible text on a build's first launch | 15–25 s | about 3 s |
| iPhone | felt stalls | 838 in 6 days, 232 s; 693 on the Bible page (95th 0.87 s), longest 7.1 s on 0.161.0 | — |
| iPhone | launch to first frame | median 1.9 s | fine |
| iPhone | launch until the last stall | median 5.4 s, longest 13 s | about 3 s |
| Mac | felt stalls in front | none | — |
| Mac | Bible text at launch | 2.0–3.2 s | fine |

What this suggests:

- **The stroke.** Find which work runs on each lift of the Pencil in the box (save, mentions, leaves,
  surfaces) and move all of it off the stroke. The test is the 95th percentile, not the median.
- **iPad launch.** Don't build the drawing box at launch: show the Bible, and build the box when it's
  tapped. In the launch rows the box costs up to 5.5 s, and it held the first frame in the 7.4 s launch.
- **First launch of a build** is 3 to 8 times slower than later launches ("cold words", the index). Warm
  what it needs before the release swaps the app in, or don't show a blocking page while it warms.
- The nightly speed tour (decision 200) only catches these if its launchd job is installed. Memory says
  it was waiting on the author.

---

## 3. The walk, device by device

Each friction point has an F number, and the suggestions in § 4 name the ones they answer.

### First run (all three)

- **F1.** No welcome, and nothing asks what the newcomer wants to do. The app opens on Romans 8.
- **F2.** Tips teach one gesture at a time: verse numbers, button names, dragging tabs, Try one verse.
  The dragging-tabs tip is drawn as a tab in the strip, so it looks like a real tab.
- **F3.** The iPad's head has nine controls. Four of them are icons alone: Bookmark, Pen's icon,
  Listen, and "Commentary linked to the Bible". Button names are off until a tip offers them.
- **F4.** "Henry" glosses in the margin, with a title in quotes, are never introduced. A newcomer can't
  tell commentary from their own writing until they've written something.
- **F5.** With nothing selected, the Notes column offers four ways to start a note: + Note, the pen
  button, Attach a Note Here, and Note on Romans 8. Then the selection bar has Note and Write by hand.
- **F6.** The sidebar starts with Clippings, which is empty and unexplained, before Today and the
  Bible. Study places and housekeeping are mixed together; on the Mac that's Ready for Sunday, Trash,
  Export study, Import and On this Mac only.
- **F7.** Every sidebar tap opens another tab in the tile. After three taps the newcomer had Bible,
  Clippings, Today and Library tabs, none of which they'd asked to keep.
- **F8.** Empty pages describe without helping. Clippings says only "Your excerpts, with where they
  came from.", with no way to make one and no hint of where.
- **F9.** Today is rich (where you left off, three devotionals, Memory, Daily review, Open questions,
  prayer, unreached people, actions). But for someone new it opens on setup chores: Review prayer
  setup, and "Bring in your notes from Obsidian (12)". I didn't see a reading plan offered there, though
  the app has M'Cheyne, five-day and Horner plans.

### iPad

- **F10.** In the passage picker, the box wasn't focused when the picker opened (so typing went
  nowhere). After typing "jn 3:16" the header said John 3, but the contents list under it showed John
  8–11's headings. Return opened John 3:16 correctly and highlighted it.
- **F11.** The selection bar (Note, Write by hand, Make room, Cross refs, ⋯, colour) is clear apart
  from Make room. The column's Commentary tab carries "Every work · 62", "Tyndale" and "+61" as chips.
  A newcomer can't tell what these filter.
- **F12.** The note editor puts notebook and tags above the writing (organising before writing, which
  Obsidian's community calls the beginner's trap). It shows "Saved" beside a "Save note" button.
- **F13.** Sermon: one tap gives "Sermon, 27 November 2026" with every pen, which is excellent. The
  finger wrote at once. Then:
  - Nothing asked for a title, speaker or passage; "Main passage" is a small chip.
  - The column beside reads "The column comes back when it's closed" for the whole sermon.
  - Close becomes Done after writing, beside End sermon.
  - End sermon landed on the Clippings tab next door, with nothing saying it was kept in Sermons I
    heard. The store had it.
- **F14.** The sermon's Points, Questions, Prayer and Actions tabs open panels that push the page down,
  with two lines of instructions, in the middle of a sermon.
- **F15.** Study tools, a small button in the column, holds the best guidance in the app: Respond in
  prayer, Carry into practice, Prepare for Sunday, Start a study (Read closely, After the sermon, One
  word) and Saved studies. On the Mac its first three are a row under the head, which is better.
- **F16.** Prepare for Sunday asks for "Planned Sunday (yyyy-MM-dd)" as typed text.
- **F17.** The Library shows 609 works as identical pink covers. Sorted by "Recently opened" with
  nothing opened, it starts with "Books outside the 66" and Robertson's Harmony. Nothing says where a
  newcomer should start.
- **F18.** His own copyrighted works show to anyone using his library ("Compare with MacArthur",
  "Devotionals in your vault"). That's right for him; it matters only when the app goes to someone else.

### iPhone

- **F19.** Tapping a word in Romans 8 showed nothing. The screenshot didn't change, and a stale
  simulator frame can't be ruled out. A long press selected the word, with an edit menu ("This Verse's
  Story", "Greek Under Verse 3") and an icon-only bar (note, cross refs, copy, ⋯, colour).
- **F20.** The Notes tab isn't his notes. It's the study column (Your writing, then Cross refs,
  Commentary, Context and Words) for what is selected on the Bible tab. Using it means switching tabs
  back and forth, and the tab labels are cut off ("Greek, Hebr…").
- **F21.** Browse repeats the sidebar. Its Library group was empty and collapsed.
- **F22.** The simulator stopped taking touches once under load (the known simulator fault in
  docs/ipad-testing.md); the app sat idle. Restarting the simulator fixed it.

### Mac

- **F23.** The Respond row (Respond in prayer…, Carry into practice…, Prepare for Sunday…) under the
  head is the clearest entry to guidance on any device. The iPad and iPhone hide it.
- **F24.** The sidebar runs long: 14 places, then sermons, Library, topic studies, notebooks, 66 books,
  and five housekeeping rows. The Context tab's "Everything" chart ("9,322 places in 300 works") is
  impressive and has no meaning to a newcomer.

---

## 4. Suggestions

The size beside each is a rough guess: S is under a day, M a lane, L several lanes.

### A. A front door (answers F1–F9)

- **S1. "What are you here to do?" (M).** On first launch, and from Today's top row afterwards, show six
  cards:
  - Read today
  - Take sermon notes
  - Study a passage
  - Prepare a sermon or lesson
  - Study a topic or doctrine
  - Understand a whole book

  Each opens a starting-point layout (they exist), sets up its first step, and offers its guided study.
  This replaces the Try one verse offer. It's Logos's Get Started wizard, using parts the app already
  has.
- **S2. Button names on for a newcomer (S).** On by default until the study has, say, 10 notes, or until
  he turns them off. That removes F3 without a tip.
- **S3. One tab per place (S).** A sidebar place that's already open in the tile comes to the front; it
  doesn't open another tab. Look-up tabs already replace each other unless kept, so use the same rule.
  (F7)
- **S4. Sidebar by purpose (S).**
  - Read: Today, Bible, Library
  - Write: Notes, Sermons I heard, Topic studies, Notebooks
  - Practise: Memory, Prayer, My words
  - Find: Search, Topic Guide
  - Housekeeping folded at the foot: Clippings, Layouts, Ready for Sunday, Trash, Export, Import

  (F6, F24)
- **S5. Every empty page does its first action (S).** One sentence of why, and one button. For
  example, Clippings: "Select words in any book and choose Keep as clipping", with Open the Library.
  (F8)
- **S6. Say who's speaking in the margin (S).** The first gloss reads "Matthew Henry · commentary", and
  a one-time line says commentary shows in brown and his own notes in blue. (F4)
- **S7. One way to start a note in the column (S).** + Note opens a menu: Typed, By hand, or Attach one
  I have. Note on Romans 8 folds into it. (F5)
- **S8. Write first, file after (S).** The editor opens with the cursor in the words, and notebook and
  tags go below under "File in…". Show "Saved" alone, or "Done", not both. (F12)
- **S9. Plain names for a newcomer (Decide).** Candidates:
  - Make room → Space to write
  - This Verse's Story → This verse's history
  - Every work → Every source on this verse
  - "follows the selection" → Following your selection

  Names are his call; docs/glossary.md would carry whichever he picks.

### B. Sermon notes (answers F13, F14)

- **S10. A one-line start (S).** Speaker (remembered from last week), title and passage, typed with
  autocomplete. All optional, and Skip writes at once.
- **S11. The passage beside the page (M).** While a sermon is open, the column shows its main passage,
  and turns to any reference he writes or types. The empty column is wasted on the iPad.
- **S12. Ending (S).** One Done; End sermon goes in its menu. Ending shows a card: "Kept in Sermons I
  heard · add the main point in one sentence · passage", then returns to the tab he came from. The next
  morning Today offers "Review Sunday's sermon" (After the sermon). That builds the research's 24-hour
  review into the app.
- **S13. Points, Questions, Prayer and Actions as a drawer (S).** They slide over the column rather than
  push the page down, with the instructions in a single line.

### C. Speed (answers § 2)

- **S14. Ink first (M, highest priority).** Get every stroke under 0.1 s at the 95th percentile on a
  full page. The timing log names `drawing box.stroke` and `.tool`; add which work ran to each row.
- **S15. Bible first, box later at iPad launch (M).** Don't build the drawing box until it's shown.
- **S16. Warm a new build before it's opened (S–M).** Or show the Bible while it warms.
- **S17. iPhone Bible page (M).** 693 stalls in 6 days on the Bible page, longest 7.1 s on 0.161.0.
  The log has no named action for most of them; add names, as the iPad has.

### D. Guided studies for every role (answers F15, F16)

- **S18. A Study button in the head on the iPad and iPhone (S),** as the Mac's Respond row is.
- **S19. Built-in methods for his roles (M).** The engine is there; this is content and a few more tools
  `opens:` can reach. The research for each method is in § 5.
  - Sermon preparation (Robinson's big idea plus Chapell's fallen-condition focus)
  - Group lesson (observation, interpretation and application questions, then a handout)
  - Whole book (synthetic reading)
  - Book, deep dive
  - Topical study
  - Trace a theme (biblical theology)
  - Doctrine (systematic: confessions and their proofs)
  - Inductive marking
  - Daily reading (read, one line, pray, mark read)
- **S20. More places a step can open (S–M).** Today a step opens only cross refs, words, commentary or
  citations. Add the Topic Guide, a book's introduction, the subjects map, confessions, Search, clause
  outline, Compare translations, and Search Sermons.
- **S21. Every study ends in something (M).** A finished study becomes a document (Study document can
  already print, PDF and Markdown): an outline, a handout, a topical summary.
- **S22. A real date in Prepare for Sunday (S),** with next Sunday filled in. (F16)

### E. Library and reading (answers F17)

- **S23. Covers that differ (S).** Colour by kind (the dot colours already exist), with the author's
  name large.
- **S24. A "Start here" shelf for a newcomer (S):** one good study Bible's notes, one commentary set,
  one devotional and one confession. "Recently opened" with nothing opened falls back to that shelf.

---

## 5. The roles, and how each would use the app

For each role: what it's for, how good practice does it, what the app has today, and what's missing. The
research sources are linked once each.

### 5.1 Casual and daily reader

- **What it's for:** a daily habit of 10–20 minutes, often on the iPhone, often by ear.
- **Good practice:** a plan, today's reading, a line jotted, a prayer, marked done. YouVersion finds
  short plans get finished and streaks keep people coming
  ([churchleaders](https://churchleaders.com/news/516606-bobby-gruenewald-gods-word-life-bible-app-billion-downloads.html/3)).
  Guilt over missed days is the main reason people quit; the cures are "start from today" or "spread
  the rest" ([TGC](https://ca.thegospelcoalition.org/?p=61039)).
- **The app today:**
  - Today has devotionals, where he left off, and Mark Read.
  - Reading plans (M'Cheyne, five-day, Horner) with reading days, Keep the end date and Keep the pace.
  - Chapter audio, but in the World English Bible.
- **Missing:**
  - A plan offered on Today's front for a newcomer.
  - A gentle streak: a count of days, never a broken chain.
  - Audio that says plainly it isn't NASB95.
  - On the iPhone, a single "Today's reading" button that opens the chapter, then shows "Mark read ·
    jot a line · pray" at its end.

### 5.2 Sermon listener (taking notes in church)

- **What it's for:** catch the main idea and one response, and remember it.
- **Good practice:**
  - A header with date, speaker, title and passage.
  - The points as the preacher marks them, cross references jotted, one application.
  - A one-sentence summary within 24 hours, and the application revisited during the week.

  Sources: [Crossway](https://www.crossway.org/articles/8-tips-for-taking-good-sermon-notes/),
  [BLB](https://blogs.blueletterbible.org/blb/2015/10/23/three-keys-to-sermon-listening-and-note-taking/).
- **The app today:**
  - One-tap sermon with every pen.
  - Questions, Prayer and Actions flagged by loop.
  - Templates, the church's outline beside, Sermons I heard, and the After the sermon study.
- **Missing:** S10–S13; ink speed (S14); the next-day review prompt; "this week's action" on Today.

### 5.3 Personal study (observe, interpret, apply)

- **What it's for:** see for himself what the text says, means and asks.
- **Good practice (Precept and Hendricks):**
  - Read repeatedly and mark key words with consistent symbols.
  - Lists, contrasts, time words, and the 5 W's.
  - Then cross references and word meanings.
  - Commentaries last.
  - One application.

  Sources: [Precept](https://www.precept.org/wp-content/uploads/2021/04/Precept-Bible-Study-Method-Overview.pdf),
  [Hendricks](https://www.crosswalk.com/faith/bible-study/howard-hendricks-4-bible-study-steps.html).
- **The app today:**
  - Read closely already orders the steps rightly (Notice, Ask, First readers, Read alongside, This
    week, Pray).
  - Highlight meanings, ink on the Bible, cross refs, word card, clause outline.
- **Missing:**
  - Key-word marking that carries through a book: choose a symbol or colour for "Spirit", and every
    later occurrence in Romans offers it.
  - A "commentaries hidden until I've observed" switch while a study's first steps run.
  - An Inductive method beside Read closely, with lists and contrasts as steps.

### 5.4 Deep dive into one book (verse by verse)

- **What it's for:** know one book thoroughly, over weeks.
- **Good practice:**
  - The book's introduction.
  - Read it whole.
  - Outline it.
  - Work paragraph by paragraph with questions.
  - Then commentaries, scrolling with the text.

  Logos's Passage Guide and Exegetical Guide, and Olive Tree's Resource Guide, are the models
  ([Logos](https://community.logos.com/kb/articles/897),
  [Olive Tree](https://help.olivetree.com/hc/en-us/articles/115005333463)).
- **The app today:**
  - Linked commentaries and Every work.
  - Verse by Verse (his works through the chapter).
  - Book introductions in the library.
  - The study map by chapter.
  - Open questions, and layouts kept by name.
- **Missing: a book's own page.** One place holding:
  - its introductions
  - an outline from the section headings, where he can rename and regroup
  - his notes chapter by chapter
  - open questions in the book
  - chapters read and studied
  - the layout he uses for it

  Today that page is spread over six places.

### 5.5 Understanding a book as a whole (synthetic)

- **What it's for:** see a book's shape and argument, not its verses.
- **Good practice (Traina's methodical study):**
  - Read the book at a sitting, several times.
  - Title each paragraph.
  - Group the titles into divisions on a book chart.
  - Trace the repeated words and turns.
  - Write its purpose in one line.

  BibleProject's posters show a book's design
  ([BibleProject](https://bibleproject.com/videos/new-testament-overview/)).
- **The app today:** section headings, the chapter map slider, book introductions, the drawing box.
- **Missing (the biggest gap among his roles):**
  - A **whole-book reading mode:** no chapter breaks, paragraph titles in the margin, and reading time
    shown ("Romans, 62 minutes").
  - A **book chart:** his paragraph titles laid out as columns he can group into divisions, kept as a
    study in the book's page.
  - A **Whole book** guided study that leads through those steps.

  No app in the research does this well. It would be one of Words of Life's own.

### 5.6 Topical and word study

- **What it's for:** everything Scripture says on a topic or word.
- **Good practice:**
  - Gather the passages from Nave's or Torrey's, a concordance, cross-reference chains, or the Greek
    or Hebrew number.
  - Read each in context.
  - Group them.
  - Summarise.

  Strong's lists need checking against a lexicon
  ([Guthrie](https://georgehguthrie.com/new-blog/2016/7/15/4-simple-steps-for-doing-word-studies)).
- **The app today:**
  - Topic Guide and topic studies (passages, notes and library entries, with title and introduction;
    add from Cross refs' Select).
  - Word study, My words, Search the Greek and Hebrew.
  - One word study.
- **Missing:**
  - In a topic study, each passage shown in its context (a line before and after).
  - Headings to group the passages under.
  - A summary at the top that he writes last.
  - A Topical method that walks gather, read, group and summarise.

### 5.7 Theology as a whole (biblical and systematic)

- **What it's for:** two lenses.
  - Biblical theology follows a theme along the story, a line.
  - Systematic theology gathers the whole Bible on a doctrine, a circle.

  Sources: [RBC](https://reformationbiblecollege.org/blog/new-to-biblical-theology-heres-where-to-begin),
  [Crossway](https://crossway.org/articles/what-is-the-difference-between-systematic-theology-and-biblical-theology).
- **The app today:**
  - The subjects map (193 subjects in 19 areas).
  - 35 confessions with proof texts.
  - Fathers, the Reformation and Puritans by era.
  - Strong's Systematic Theology in Facsimiles.
  - Topics.
- **Missing:**
  - **A doctrine page** for each subject: what the confessions say (their articles side by side), the
    proof texts opened in place, the systematic works on it in his library, and his notes and topic
    studies there. Logos's Theology Guide is the model
    ([Logos](https://www.logos.com/product/182947/theology-guide)).
  - **A theme followed in canon order:** a topic study's passages sorted Genesis to Revelation along
    the covenants, as a timeline.
  - Methods for both: Trace a theme, and Doctrine.

### 5.8 Sermon preparer

- **What it's for:** a faithful, clear sermon from one text. That's 10–18 hours a week; Keller spent
  about 4 hours on the text, 4 drafting and 6 cutting
  ([Preaching Today](https://www.PreachingToday.com/skills/2009/november/timkelleronhowhepreparessermons.html)).
- **Good practice:**
  - Exegesis.
  - The big idea, as a subject and its complement
    ([Robinson](https://www.christianitytoday.com/pastors/?p=25661)).
  - The fallen-condition focus
    ([Chapell](https://www.9marks.org/review/book-review-christ-centered-preaching-by-bryan-chapell/)).
  - An exegetical outline, then a homiletical one.
  - Illustrations, then the manuscript, then cutting it.

  Logos ships these methods as workflows that feed its Sermon Builder
  ([Logos](https://support.logos.com/hc/en-us/articles/360018035692-Workflows)), and preachers complain
  Sermon Builder is "template-ish" and slow on long manuscripts.
- **The app today:** commentaries, Every work, word study, clause outline, Spurgeon's sermons (4,776),
  Search Sermons (86,026 passages), Keller's *Preaching*, clippings and notes. But nothing to write a
  sermon in, and "Prepare for Sunday" is for a listener.
- **Missing:** a **sermon preparation page** for one text:
  - The guided steps: text, big idea, focus, outline, manuscript.
  - Beside it, what he already has on the text: his notes, clippings, sermons heard on it, and
    Spurgeon on it.
  - A manuscript editor where a quote carries its source.
  - A **preach mode** on the iPad: large type, a timer, and a tap to move on.

### 5.9 Bible study or small-group preparer

- **What it's for:** a guide that helps a group find the text, not a lecture.
- **Good practice:**
  - Study the passage yourself.
  - Settle its main point.
  - Write the questions backwards from it: observation, interpretation, application, about two to one
    ([Logos](https://www.logos.com/grow/min-how-to-ask-excellent-bible-study-discussion-questions/),
    [Cru](https://cru.org/tt/en/train-and-grow/help-others-grow/leading-small-groups/small-group-lesson-template.html)).
  - Print a handout.
  - Often build it from Sunday's sermon.
- **The app today:** everything to study, sermons he heard, and Study document to print.
- **Missing:** a **lesson** for a passage:
  - Its main point.
  - Questions in the three kinds, each tied to a verse.
  - Leader's notes.
  - Export to a clean one-page handout (PDF).
  - "Start from Sunday's sermon" to seed it.

### 5.10 Serious writer

- **What it's for:** turn study into prose with true citations.
- **Good practice:**
  - Capture excerpts as you go, tagged by idea.
  - Outline.
  - Draft, usually in Word or Scrivener.
  - Footnotes come in with each quote.

  Logos's citations fire only on a copy, and scholars use Zotero
  ([Stark](https://jdavidstark.com/how-to-cite-resources-from-your-logos-library)).
- **The app today:**
  - Clippings keep their source.
  - Quote in a note.
  - Notes in notebooks with tags.
  - Study document to Markdown or PDF.
  - Copy with reference, and Services.
- **Missing:**
  - **A draft:** a long note with headings and an outline pane, where a dropped clipping or verse
    becomes a footnote.
  - Export to Markdown or Word with those footnotes.
  - "Gather" a notebook or tag into the draft's research tray.

### 5.11 Other roles that showed up

- **Memorizer:** Memory, with first letters, full words and handwriting, already matches the best apps.
- **Prayer:** the daily hand, requests and the answered wall are deeper than any rival.
- **Family devotions and children:** not served. This is a later option, not a gap he named.

---

## 6. A suggested order

1. **Speed and the front door:**
   - S14 ink at 0.1 s
   - S15 iPad launch
   - S1 "What are you here to do?"
   - S2 button names
   - S3 one tab per place
   - S12 sermon ending and the next-day review
2. **Roles through guided studies:**
   - S18 Study in the head
   - S19 the nine methods
   - S20 more places a step opens
   - S21 studies end in a document
   - the book's own page (§ 5.4)
3. **New surfaces for his biggest gaps:**
   - the sermon preparation page and preach mode (§ 5.8)
   - whole-book mode and the book chart (§ 5.5)
   - doctrine pages (§ 5.7)
   - the lesson and handout (§ 5.9)
   - the writer's draft (§ 5.10)

Each goes through `/wol-lane` as usual. Every lane says what it retires; the front door retires the
Try one verse offer and three of the four note entry points.
