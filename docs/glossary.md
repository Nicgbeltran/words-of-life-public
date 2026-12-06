# Glossary

One name for each thing and each mode, as the app's own words say it. Use these names in UI text,
docs, tests and replies. Where the code calls a thing something else, the code's name follows in
`code`. Built from the Swift UI strings on 2026-10-17. What each object holds is in
[objects.md](objects.md). The notes rows (*notes*) are being replaced: see
[notes-rewrite.md](notes-rewrite.md).

## Things

| Say | What it is | Code |
|---|---|---|
| study text | the Bible his notes, highlights, ink and reading places are written on: the NASB95 in his build, the Berean Standard Bible in the public edition; every other Bible is "another Bible". Not "study Bible", which is a kind of work in the Library (MacArthur, NIV, RHB) | `StudyBible.id` (`AppModel.studyBible`; the code's name predates this row) |
| public edition | the app as other people get it, through TestFlight: its own app ID, iCloud container and link scheme (`wordsoflife-public://`), the BSB as its study text, only freely licensed reference files inside the app, nothing of his (vault, books, Claude, the task tracker). "His build" is the one on his devices. A word for docs only, never on screen: "edition" in the app means a copy of a work in the Library | `PUBLIC_EDITION`, `PublicEdition`, targets WordsOfLifePublic and WordsOfLifePublicMac, docs/testflight.md |
| a newer library | the public edition's way to take a newer free library without a new build: inside Ready for Sunday's library item, the library's date, **Check for a Newer Library**, then “N files, X MB, needs Y free” with **Download**, its progress with **Stop**, and “Ready: opens at the next launch”. Shown only in a build given a library address (off by default); never in his build. Not “Library updates” or “Check for Updates” (they read as an app update), and never “sync”: his library comes through iCloud Drive, and this is a download | `LibraryPacks`, `LibraryUpdates`, `LibraryUpdatesRow` |
| public tree | the copy of the repository made for the open-source repository: the tracked files of one commit, without what is private, made by `scripts/public_tree.py` and added there as one commit only when someone runs `publish`. A word for docs and tools only. Not the "public edition", which is the TestFlight app; not "clean copy" or "public copy" | `scripts/public_tree.py`, `scripts/public_tree_rules.json`, docs/open-source.md |
| send | to upload a build of the public edition to TestFlight, with `bash native/tools/testflight.sh`; it reaches other people, so always on the author's yes for that send. Each send is recorded by its tag, `testflight-<version>-b<build>`; "the checks before a send" are what it refuses on before building | `testflight.sh`, `scripts/testflight_notes.py`, docs/testflight.md |
| Timing log | each device's file of stalls and launch times from real use; `wol timing` reads them, and no screen shows them | `TimingLog`, `server/timing.py` |
| launched out of sight | in the timing log, a launch whose window was built with the app not in front (a push or an install started it): not a launch he waited for, so it has no launch time, only a row of where its time went; "the app was not in front" in `wol timing` | `LaunchPhases.Fact.background`, `launch-background` |
| stall | a pass of the main run loop of 0.05 s or more: the screen couldn't answer through it. "Freeze" in older records is the same thing. In the timing log, "screen" means the front tab's kind | `TimingLog.felt`, `SpeedMeter` |
| named action | the last button or step the timing log can name; a stall with none within 2 s is reported as its screen's; `drawing box.scroll` and `drawing box.zoom` name moving the box's page; `reader.scroll`, `reader.page turn` (a book's Paged view only; a chapter's turn is `chapter.turn`), `text.select`, `phone tab.switch`; and the app's own work, named `app.…` (`app.reading`, `app.mentions`, `app.upkeep`, `app.surfaces`, `app.warm`, `app.handwriting index`, `app.box`) through `TimingLog.ownWork` (each a `TimingWork` case, one list with lane w1-ink's spans), which never ends a launch's measure (lanes w1-ink, w1-launch-sermon) | `TimingLog.action`, `TimingLog.ownWork` |
| span (timing log) | a named piece of main-thread time: a launch row's "sp" holds a launch's, a stall row's "w" holds a stall's (leaf save, recovery copy, room…; since lane ipad-freezes also `writing pieces`, the fetch of every writing piece in the study, `handwriting words`, a note's handwriting read for its words, and `questions`, the scan of every question, prayer and action; since lane page-move-freeze also `index`, the writing index (`LeafMigrationCache.index`) built from every piece and note revision after the launch as well as in it, which is not `handwriting index`, the Your handwriting inventory); "By span" in `wol timing` (lane w1-ink) | `TimingWork` (one list: every `LaunchPhases.Span` is a TimingWork case by the same name) |
| text size | Scripture: A A is the base, multiplied by the system body-size ratio, 1 at default and capped at accessibility3; Mac ratio 1. Books keep their own size (their Aa menu); verse previews keep their fixed sizes (decision 172). Both step along one ladder, 8 to 20 by a point and 22 to 34 by two (lane Smaller type); View › Larger/Smaller Text (⌘= ⌘−) steps the text being read; a label (heading, verse number, Greek row) is never larger than the text | `ScriptureType`, `ReaderType`, `AppModel.scriptureFontSize`, `bookFontSize` |
| the Bible page | the chapter's text in the reader | `ReaderView`, `ChapterText` |
| the card at a chapter's end | the way on when the chapter's last line is in view: Next: Romans 9 ›, and on one of today's plan readings Mark Read and Next in <plan>: … › (decision 144) | `ChapterEndCard`, `ReaderNavigation.endCard` |
| Back | the place before a jump; Back to Search brings Search forward once after opening a verse from its results, leaving the Bible at that verse; the list says Search: “<query>”; the next Back from the reader goes to the chapter before the search; a closed Search falls back to that chapter (decisions 144, 169) | `AppModel.Place`, `backStack`, `goBack` |
| Forward | where Back left, back again: Forward to … in the head while there's somewhere, Go › Forward (no key); Back's and Forward's list on a hold or right-click | `AppModel.forwardStack`, `goForward` |
| Psalm 23 | a psalm's name on the page's head, Back's face and the card; the book stays Psalms everywhere else (references, the picker, accessibility labels) | `ReaderNavigation.chapterTitle`, `face` |
| the Today widget | the home-screen, desktop and Notification Center widget named Today: today's first unread plan reading (else where he left off), opening Today, Listen on the medium size; passage and plan names only (decision 176) | `TodayWidget`, `TodayWidgetSnapshot` |
| the Prayer widget | the widget named Prayer: Prayer and Add, and with Privacy Destinations' preview on, today's hand with its checks (decision 176 embeds it) | `PrayerEntryWidget` |
| Share › Words of Life | the share target in other apps: Note or Prayer Request; Note becomes a note with No Passage Yet when the app next comes forward ("Saved from Share"), Prayer Request a draft to review (decision 176) | `PrayerShareController`, `NoteShareInbox` |
| Your key word, the Key word style | the word he says a verse turns on: a highlight in the Key word style (one word of one verse), its Greek or Hebrew the verse's margin gloss in place of the library's key word (Reader options › Key word of each verse); not "pivot word" (W2-09) | `HighlightStyle.keyWord`, `MarginGloss.chosen` |
| Clear selection | the × at the end of the iPhone's selection bar: the words unselected, the bar gone | `SelectionBar.clearButton` |
| Share quote… (the selection's) | More › Share quote…: the plain quote, sent with iOS's or macOS's share sheet; on the iPhone and iPad the sheet's Copy is the plain copy; iOS's own edit-menu Share sends the words alone (decision 177; was Share…) | `SelectionBar`, `AppModel.plainQuote` |
| Copy forms | three, each with its job: **Copy with reference** (the row, ⌘C, the edit menu, drag): the study copy, verse numbers, footnotes and headings, which links a note it's pasted into (decision 65); **plain quote**: the words then their reference and edition, as Add to note types them, sent by Share quote… (decision 177); **copy template**: verses fetched by reference into other apps' text (Services, Settings › Copying, the Mac). Not "Copy as Plain Quote" (never built) | `ScriptureCopy`, `NoteMentions.quoted`, `VerseCopyTemplate` |
| selection bar | the row under selected words, named by their whole reference ("Lamentations 5:22", the book's short name only on the leanest row; lane xref-popup): Add to note, Note, Write by hand, Space to write, Cross refs, More; on the iPhone Note, Cross refs, Copy, More, the colour and × (Clear selection) | `SelectionBar`, `SelectionBar.label`, `Anchor.shortReference` |
| note *(notes)* | typed words, handwriting or both on exact words | `Note`, `NoteRevision` |
| No Passage Yet | the choice in Your writing's single + Note menu, also on the iPhone Notes tab's first screen, that opens the ordinary editor without assigning the current chapter | `Anchor.noPassage`, `AppModel.newNoteWithoutPassage` |
| No passage yet | the Book filter for notes without a live attached place, and an empty place's label | `NoteFilter.book == "unplaced"`; internal `thought:` resource is never its UI name |
| Attach to passage… | give an existing note a place, including across a chapter line; words and revisions stay put. An opening stays reserved after removal; Restore brings back that place | `NoteAttachment`, `StudyActions.attach` |
| Restore (a note) | bring a note back from Trash; keeps a restore made on 0.111 after a new-build Trash, even with duplicate copies | `Note.stateVersion`, `Note.stateDeleted`, `StudyActions.trash(restore: true)`, `NoteRows` |
| handwritten page *(notes)* | one page of handwriting in a note | `Drawing` |
| handwriting | writing on the text, in margins and rooms, on leaves and sermon leaves, and on legacy handwritten pages; recognised on this device, with synced corrections | `WritingPiece`, `HandwritingCorrection` |
| Your handwriting | Search’s group for words recognised in visible writing; All N opens the full list | `HandwritingSearchGroup` |
| Not a reference | an answer that hides a written reference’s dotted line; a named take-back shows it again | `ReferenceChoice` |
| On the text | handwriting search filter for ink anchored on words | `words` |
| Margins | handwriting search filter for writing beside verses | `margin` |
| Rooms | handwriting search filter for writing in space under verses | `room` |
| Leaves | handwriting search filter for ordinary leaf pages, including moved notes | `leaf` |
| Sermons | handwriting search filter for sermon leaves with a session; never a journal day's page | `sermon`, `sessionUID` |
| Journal (handwriting search) | handwriting search filter for journal days' pages, each listed by its day; it covers the newest 31 journal days (lane journal) | `PieceHandwritingStore.facets`, `JournalHandwritingDays` |
| drawing box *(notes)* | where a handwritten page is written; no title shows, only the note's reference. A leaf's page is the box in the leaf's tab on the Mac and iPad; a sermon's in the sermon's tab | `DrawingSheet`, `DrawingBeside`, `LeafBoxTab`, `SermonBoxTab` |
| verse box *(notes)* | a passage's verses put on a handwritten page: Add to note puts them all in one box (the first number in the margin, the others raised in the words), Box per verse and Write by hand a box each; every verse box on a card's parchment, its number and the passage's reference in brown, numbered verses put on before 0.99.5 drawn so too; not a verse card | `VerseBoxLook`, `DrawingData.Text.verseNumber` |
| photo (on a page) *(notes)* | a photo put on a handwritten page with Add Photo (Take Photo, Choose from Photos, Choose File…): a box on the page that moves, resizes keeping its shape, turns, locks, crops (Crop: Rectangle or Freehand) and goes Front or Back as a text box does; its bytes once in the study | `PagePhoto`, `DrawingData.Text.photo`, `DrawingData.Text.crop` |
| Crop, Crop Photo, Reset *(notes)* | Crop (the Object Menu, one photo chosen) opens the Crop Photo sheet: Rectangle (a frame with corner handles) or Freehand (a loop drawn round what to keep); its button Crop keeps that part, Cancel nothing; Reset shows the whole photo again. The photo never changes: the crop is a shape over it (lane photo-crop) | `PhotoCrop`, `PhotoCropSheet` |
| verse card *(notes)* | a pasted verse quote made a card (Verse cards › Turn Pasted Verses into Cards): the library's words with his highlights, the reference on top, a fold | `VerseCards`, `DrawingData.Text.card` |
| highlight | a colour and style on words, with an optional meaning | `Mark`, `MarkVersion` |
| Highlight “Spirit” through Romans… | the Styles menu item and its sheet, for one selected NASB95 word; the word and the book's name stand in. Makes ordinary highlights at every place the word is in the book, one Undo highlight change (lane w1-inductive) | `MarkThroughBookSheet`, `StudyActions.highlightEveryOccurrence` |
| word highlighted through a book | a word he chose to highlight the same way all through one book (Spirit, a purple meaning, Romans); Meanings… lists them under "Words highlighted through a book" with Highlight the rest and Stop offering. Not "key word" (decision 161's) and not "marked word" in the UI | `MarkedWord` |
| Stop offering | puts a word highlighted through a book away; its highlights stay | `MarkedWord.removedAt` |
| unanchored marks | NASB95 highlights or ink groups whose changed chapter hash and saved quote/contexts no longer agree at valid UTF-16 boundaries; hidden and listed in Now, kept without any display write | `UnanchoredMarks`, `UnanchoredMarksView` |
| Place on Selected Words | explicitly place an unlinked unanchored highlight on selected words in its own chapter, with a kept version and Undo; never moves ink or a highlight linked to a note | `StudyActions.placeMark`, Claude `placeMark` |
| removed highlight | a highlight taken off: kept (never deleted), with every change as a version; Undo and Claude's `restoreHighlight` bring it back as itself (lane N2) | `Mark.removedAt`, `MarkVersion` |
| meaning | one entry in the highlight colour key, with its names and colours kept over time; a highlight shows the name in force when assigned. Distinct from search by meaning (semantic search). | `MeaningVersion`, `Mark.meaningUID` |
| Just colour | a highlight with no meaning; an explicit answer, never a guessed meaning | `meaningUID == nil` |
| What your colours mean | the review in Meanings…: explicitly name what each colour or saved style in use means, or choose Just colour; answers hold from that day | `MeaningReviewView`, retained `HistoryEvent` |
| Pen *(notes)* | the button in the Bible's head and a book's (the iPhone's ⋯) for writing on the text's words, with its ink bar; the window's one Pen (lane Pen on books) | `PenButton`, `ScriptureInkBar` |
| ink *(notes)* | what the Pen writes on the words: the Bible's or a book's (`resource` names the book) | `ScriptureInk` |
| margin, margin section *(notes)* | the space either side of the text where writing sits level with a verse (or a book's paragraph), plain paper with no lines, 300 points each side (the left one since lane side-margins); one piece of it, with a heading | `PageWriting` "margin", the "lane" |
| room *(notes)* | the blank space under a verse or book paragraph that Space to write opens; writing never opens or grows it (lane bible-space) | `PageWriting` "room" |
| zone *(boards)* | an area of a book's study board he makes and sizes before writing, for chapters he picks; never grows by itself ("area" is the subjects', "room" the space under a verse; a tab's "drop zone" is a code name only) | `WritingLeaf` kind `zone`, `StudyBoardZone` |
| Book notes *(boards)* | a study board's open area: writing outside every zone ("Matthew · Book notes"; "Board notes" on a board of no book). Not "Whole book", which is the front door's role, the study method and Book Overview's page | `WritingLeaf` kind `board` |
| study board, passage card | a board of cards and arrows (decision 214), a book's with zones; a card holding a passage (only a card can be an arrow's end; a verse box is ink on a zone's page) | `StudyBoard`, `StudyBoardCard` |
| Write Here Instead *(boards, a leaf's tab, a sermon's tab)* | the one line while the drawing box is open elsewhere ("Writing in Romans 8 · Write Here Instead"): saves that page and writes here. A leaf's or a sermon's page goes behind with its tab kept and a board's page closes; a page in the sheet or the pane (a note with no passage, Memory, prayer) is finished from a sermon's tab, and from a board or a leaf's tab is refused with "Finish the page that's open with Done first" (lane leaf-tabs) | `BoardBoxElsewhere`, `writeHereInstead` |
| Zone Pages, Name and Chapters…, Name and Book… *(boards)* | the box's pages menu on a zone (Book Notes Pages on Book notes); a zone's one menu item for its name and chapters; the board's menu item for its title and book | `LeafPagesMenu.title`, `ZoneSheet`, `BoardNameSheet` |
| + Note › Typed / By Hand / Attach a Note Here… / No Passage Yet | the items of Your writing's one + Note menu, titled with its place ("On Romans 8:28"). By Hand is Write by hand from the column (the selection bar's Write by hand stays the selection's own); Attach a Note Here… is the note chooser's one name; the iPhone end card's chapter-note pill is + Note too (lane w1-navigation) | `YourWriting.noteMenu`, `YourWritingStart` |
| Attach a Note Here… | the one name of the note chooser that attaches a note he has to a place: + Note's item in Your writing, This verse's history's and a book page's button | `NoteAttachmentChooser` |
| File in… | the note editor's fold under the words holding its notebook and tags, its label saying where the note is filed ("File in… · Romans · #grace", "File in… · Not in a notebook"); the words come first, and the footer shows Saved alone or Save note (⌘↩) while there are changes | `FilingRow`, `FileIn`, `NoteEditorFooter` |
| writing piece *(notes; a code term, not shown in the app: there a margin "piece" is a section)* | what was written at one place in one go (a Pencil lift, a Pen go), never changed once saved; a removal, or one taken back, is a row too, and what the place shows is worked out from them in any order (lane N2) | `WritingPiece`, `WritingChange`, `WritingRule` |
| Edited on an older device | A moved note has legacy drawing links or revisions outside its accepted first-move snapshot (including a losing peer move). Its N3 leaf stays as saved; this control opens the separate raw drawing in the drawing box. It also appears in sync details, handwriting export and `wol leaves` / MCP reads. | `leaf.olderDevice`, `older_device`, `legacy: true` pages |
| leaf | A titled page after a verse or book paragraph, folded inline or open in the drawing box (in the leaf's tab on the Mac and iPad). A note’s handwriting lives on its leaf. | `WritingLeaf`, `WritingPiece.pageUID` |
| leaf's tab | a leaf he writes on, as a tab of its own on the Mac and iPad: the drawing box in the tab strip, moved to any tile, kept while he's in another tab, closed with Done or × (lane leaf-tabs). Never "the box beside" for a leaf's page, and not a sermon's tab, which is one sermon's pages | `TabPage.leaf`, `LeafBoxTab`, `DrawingRequest.leafTab`, `BoxTabState` |
| parked *(a page)* | code's word for a leaf's or sermon's page saved and behind another tab, its tab still in the strip; on screen it says Opening the page… or Writing in … · Write Here Instead, never "parked" | `parkLeafBox`, `BoxTabState.parked` |
| study column | the tab named "Notes" (in any tile, decision 118): Your writing, then the Commentary, Context and Words tabs (and Cross refs first on the iPhone; on the Mac and the iPad a verse's cross references are the commentary tab's band); the drawing box opens a leaf’s handwriting | `StudyColumnPage`, `NotesPane` |
| column beside the text | the iPhone's: tabs of commentaries, Every source on this verse or handwriting below the chapter; on the Mac and the iPad each is a tab of its own in the tiles (a column tab), linked to the Bible (lane Every tab, E3); the head's Commentary opens it; a commentary's tab and Every source on this verse's have the cross references band at their top | `BesideTabs`, `TabPage.column` |
| Binding | the app's colours, chosen in Reader options (the Aa) only: Oxblood (at first), Oxford blue, Ink and Saffron, Olive; the accent, its wash, the Mac and iPad sidebar's plate and the chapter's numeral follow it; kept on each device (lane Binding). Olive (lane Olive) also brings index tabs, its plate behind the tab strips and round the Bible's page on the Mac and iPad, and a stitched edge on the sidebar; choosing another binding takes all three away | `ReadingStyle.BookBinding` (`indexTabs`, `cover`), `LookChoice`, `Theme.accent`, `Theme.band` |
| index tabs | Olive's tabs: each tab tinted in its kind's colour with that colour along its top edge, the front tab the page's paper; the older bindings keep the tabs they had (lane Olive) | `BookBinding.indexTabs`, `Theme.indexTint`, `TabFaceLook` |
| Background | what the pages sit on behind the tiles, chosen in Reader options (the Aa) only: Parchment (at first), Old paper, Plain, Stone; kept on each device (lane Binding). It is the paper of Today, the Library, Prayer and Memory under every binding; under Olive the tab strips and the Bible's margin sit on the binding's plate instead (lane Olive) | `ReadingStyle.Backdrop`, `Theme.window`, `Theme.band` |
| linked (a tab) | follows the Bible's reading: a book, a commentary's or Every source on this verse's tab. A book's tab has three settings (lane BOOK): **Each Follows the Other** (the book turns with the Bible and reading it moves the Bible), **Follows the Bible** (it turns with the Bible and never moves it), **Unlinked**; its link menu and tab menu show them, the iPhone's head a small mark; a commentary opens Follows the Bible. A column tab only ever follows (Link to the Bible / Unlink from the Bible) | `BookSession.follow`, `BookFollow`, `AppModel.unlinkedColumns` |
| has nothing on | a following commentary's line while the Bible is in a book it lacks ("Darby has nothing on Genesis"), with "Read <work> on <book>" where its series has a work that does (lane BOOK) | `AppModel.missingHere`, `CommentarySeries` |
| Greek Under | the selected verses' whole Greek (or Hebrew) shown under them in its own order, first in their right-click menu, while the interlinear is off (decision 121) | `AppModel.greekUnder` |
| word study popup | the Greek or Hebrew study over this window on the Mac and regular-width iPad, the Bible dimmed in place, confined to the app side beside the iPad drawing box's pane and above it when it covers the app (over a leaf's or a sermon's tab like any tile: lane leaf-tabs); a ReferenceSheet at compact width; Close, Back and Open in New Tab in its head; that head is its only title at regular iPad width; destinations outside it dismiss it first; iPad Escape follows the popup or drawing side used last; distinct from the word card and linked Word tab | `WordStudyPopupHost`, `WordStudyPopupContent`, `WordStudyPopupState` |
| Word tab | the word tapped in the Bible with its Greek or Hebrew sentence, following each tap (Mac and iPad; the word card's Show in a Tab). It opens where it shows: a tile of its own under the commentary's or at the Bible's right (below the Bible only on the iPad held upright) where every tile still shows, else a tab in the tile already beside the Bible, never in front of a sermon's tab; with no such place the card stays and Show in a Tab is off with its reason. A word tapped while it doesn't show gets its card (decision 201) | `TabPage.word`, `openWordTab`, `wordTabShows` |
| passage tab | a cross reference opened from its preview's Show in a Tab (lane xref-popup; the first tap previews, never opens a tab), by the Word tab's rule (in front in Every source on this verse's or the commentary's tile, else a tile of its own, else the tile beside the Bible, never in front of a sermon's tab; Show in a Tab off with its reason where none shows): its chapter, the reference washed and scrolled to, named by the reference ("Romans 8:23–25"). It reads on (lane TABS): its own ‹ › turn its chapter (Go's keys and ⌘K stay with the Bible), its Bible menu sets its own Bible, kept in it; a Bible tab's Open Chapter in a New Tile opens the chapter being read as one in a tile of its own. Reading only: the Pen, marks and notes stay on the Bible. Not a Bible tab (every Bible tab reads the same passage) | `TabPage.passage`, `AppModel.showPassageInTab`, `passageTabRefusal`, `turnPassageTab`, `openChapterInNewTile` |
| Show in a Tab | one name and one rule (`AppModel.tilesShowing`) for putting something beside the Bible as a tab: the word card's (the Word tab) and a cross reference's preview (a passage tab). Never in front of a sermon's writing; off, saying why, where it wouldn't show. Not "Open in New Tab" (a new tab on purpose: the word study popup, the Library, and a sidebar place's row: its context menu, ⌘-click on the Mac; a tab of its own, never taken by the next place), not "Show in Tab" | `tilesShowing`, `wordTabRefusal`, `passageTabRefusal` |
| renderings (NASB95, ESV, NIV, BSB renderings) | how one Bible translates a Greek or Hebrew word across the Bible, the word study's ring; the Bible the study was opened from by default, another from the pill in its heading | `Renderings`, `RenderingsRing`, `renderings.sqlite3` |
| Side by side | up to three Bibles' renderings of the word studied, in columns, and each verse's words in them under Where else it's used and Every use; opened from the line under the ring ("ESV here: …"), closed by Hide side by side; "Only where the English differs" narrows the verses; three at most (with three on, the add pills dim and say "Three at most: turn one off"). Not Compare (the Library's translations) | `SideBySideChooser`, `SideBySideColumns`, `Renderings.SideBySide` |
| Compare (translations) | the selected verses in the other translations (BSB, KJV, ASV, YLT, ESV… and Greek texts: "versions"), each version's words that differ from the base coloured, in Context › Translations' Compare; opened from the selection's More › Compare translations (W1-32). The base is NASB95, or the page's Bible while it follows the page. Not Side by side (a word study's Bibles), not Compare with a Second Commentary (two commentaries), not the ink history's Compare (notes-rewrite.md), and never the name for two Bible tiles side by side (W1-71) | `TranslationsTab`, `TextComparisonView`, `AppModel.compareSelection` |
| Where (Search's) | the menu under Search's field narrowing the Bible and Your notes: All books, Old Testament, New Testament, a group of books or one book (the notes list's Book choices). Not the Search tab's scope (the Bible and your notes, the Greek and Hebrew, or Sermons: `search.scope`) | `SearchSheet.whereRow`, `Library.Scope` |
| Your notes (in Search) | Search's first group: the notes and highlights holding every word of the search, in Where, as All notes would list them; All N in Notes opens them there | `AppModel.searchNotes` (App/SearchNotes.swift) |
| Sermons (Search's) | Search's third scope: every sermon by topic, from Sermons I heard, the vault's transcribed sermons, Spurgeon's and SermonIndex's (not the handwriting filter called Sermons). Study › Search Sermons…, ⌥⇧⌘F | `SermonSearchPage`, `AppModel.sermonSearch` |
| Inside the sermons | Search's group: up to three sermons with the words together, and All N in Sermons | `SermonsSearchGroup` |
| From | the Sermons scope's menu: All sermons, Sermons I heard, one collection, Spurgeon or SermonIndex (each searching its own file; no By meaning for Spurgeon's or SermonIndex's). Not Where, which is the Bible's and your notes' | `SermonSearchPage.from` |
| Words together, Words further apart | the Sermons scope's groups: the phrase or within 12 words; within 60 or anywhere in the sermon | `SermonSearch.Closeness` |
| By book | the chart of how many uses or verses each book has, a tap narrowing to one book, All books back: in the Greek and Hebrew search and in Search's Bible group | `OriginalBooksChart` |
| Select (Cross refs) | the cross references list's mode (the commentary tab's band on the Mac and the iPad, Notes › Cross refs on the iPhone) with a tick on each reference, to add them as a set to a topic study (Add N to a topic study…); Done selecting leaves it. Not All notes' Select (filing) | `CrossReferencesSection.selecting` |
| Covers | the Library's one choice of what a commentary covers: Any, Whole Bible, Old Testament, New Testament, Has <book>, Has <chapter>. Not Show as Covers (the covers-or-list display) | `Catalog.Covers` |
| cover image | a work's printed cover on its cover in Show as Covers (lane library-covers), fitted to the cover with its whole title on two lines under it; one image for a set (the MacArthur Study Bible's notes, articles and charts) and for a sermon source's card; the drawn label where none was found, and always for Mine and single sermons. Not Covers (the filter), not a picture (the Pictures page's) | `CoverImages`, `LibraryCoverImage`, `Catalog.Work.coverImage`, coverimages.sqlite3 |
| cover (a work's) | a work drawn as a book in the Library, in its kind's colours: the kind's line down the spine, for the author (large, at the top) and the kind label, on the kind's ground; the title in ink under the author; Bibles follow the binding. A work with a printed cover image (decision 217) shows the image instead, and the image's placeholder is the kind's ground. Not "Covers" (the filter for what a commentary covers). A kind is one colour app-wide: the column and Today use the same lines (`ContentKind`) | `Catalog.Kind.coverLine`, `coverGround`, `LibraryCover` |
| Built from | the word card's and the word study's row of a Greek word's parts in plain words ("ἀ- not + ὑποκρίνομαι to feign, pretend"), up to two steps back ("ἐκτενής earnest ← ἐκτείνω to stretch out"); each part with an entry opens its study. Greek only; never "etymology" or "root" in the app | `WordParts`, `WordPartsRow` |
| Who does it / Whom or what / To or for whom | the word card's and the word study's line of a verb's roles (MACULA's semantic frames A0, A1, A2; a Hebrew causer is who does it), each named by the verse's own words in quotation marks; never "agent", "patient" or "argument" in the app | `WordCardFacts.Role`, `frame` labels |
| This “if” | the word card's line on a Greek conditional's "if": the speaker's stance (takes it as true, very likely, likely, leaves it open, unlikely, very unlikely, not true) and what it does (a warning, a promise…), from CanIL; never "first-class condition" in the app | `WordCardFacts.ifSentence` |
| The Greek Old Testament (Septuagint) | on a Hebrew word's card, the Greek word MACULA gives as the Septuagint's equivalent, opening its study. Not Brenton's text, which is what "Septuagint" (LXX) means elsewhere in the app | `WordCardFacts.septuagint` |
| … speaking | after the verse on the word card (NASB95's page only) and in the word study: who speaks the words, by NASB95's quotation marks ("Jesus speaking", "God speaking (or Ezekiel)", "Quoting Scripture") | `WordCardFacts.speaker` |
| Parts fit | Built from's tag on a checked word whose use still carries what its parts say; a tap says why | `WordParts.Verdict.fit` |
| Memory aid only | Built from's tag on a checked word whose parts only help remember it (ὑπηρέτης, "under-rower", is a servant); a tap says why. Not "picture only" (a picture is the Library's art) | `WordParts.Verdict.aid` |
| Means here | the word study's and the word card's first line: the UBS dictionary's meaning listing the verse ("Possibly means here" on a guessed link; "It can mean" when the dictionary doesn't say which); one wording on both | `WordMeaning.Here` |
| What it's getting at | the first lines of a word's Translation Words article, under Means here | `OpenLibrary.plainArticle` |
| Grammar terms | opens a word's parsing and its grammar articles in the word study's In this verse; the form itself is said in plain words (PlainGrammar) | `PlainGrammar`, `GrammarTermsRow` |
| Every use | every verse with a Greek or Hebrew word, in the word study ("Every use (34)" opens it); not "See all" | `WordUsesSection` |
| Go deeper | the word study's fold for the lexicons (What the sources say), forms, books, clause and codes; was "Grammar, codes and counts" | `WordGoDeeperSection` |
| Careful | a one-line warning in the word study (the aorist, one meaning per verse, a word's parts: when a source argues from them or Built from shows parts not checked "Parts fit"), kept until Got it | `WordMeaning.Careful` |
| cross references | passages that speak to a verse; "Cross refs" where a row has no room (the selection bar, the band, the iPhone's tab) |
| cross references band (Cross refs band) | the cross references at the top of a commentary's tab and Every source on this verse's on the Mac and the iPad, on the verse the tab follows: folded, one row: where the New Testament uses the verse first (Used in the New Testament), then the strongest of the rest, none twice; open, that line first, then every one with its words, By phrase or Strongest first, Select, his links in the chapter (lane Cross refs in the column). Not in the margin, not on the iPhone | `ColumnCrossRefs`, `WithColumnCrossRefs` | `crossrefs` |
| Used in the New Testament, From the Old Testament | the Cross refs band's line (and the iPhone's Cross refs' first row): on an Old Testament verse where the New Testament uses it, on a New Testament verse the Old Testament texts it uses, from Beale and Carson's commentary and UBS's sets (the `nt_uses` table); "Beale–Carson" opens the book at its discussion. "Used in", never "Quoted in" (allusions too). Not Parallels (Context › Parallels keeps the passages side by side with the Septuagint), not the word card's Quoting Scripture (who speaks, from the quotation marks) | `NTUsesLine`, `NTUsesRow`, `OpenLibrary.ntUses` | `crossrefs` |
| another place | the same note shown at more words, a book or a sermon; the buttons say Attach | `NoteAttachment` |
| notebook, tag, bookmark | as the sidebar names them; a tag shows as #name; New notebook is the + on the sidebar's Notebooks heading | `Notebook`, `Tag`, `Filing`, `Bookmark` |
| Trash | where notes, sermons, studies and clippings go until restored; the Trash page also lists sermon preparations, manuscripts and books you added (each restorable there); a journal day's is In Trash on the Journal page | `deletedAt`, `removedAt` |
| Drafts from Claude | notes and edits Claude proposed, waiting for review | `Draft` |
| question, prayer, action | a line or a marked place in a note, answered or done | `QuestionFlag` |
| prayer request | a prayer on the Prayer page | `QuestionFlag` and `Prayer*` |
| people group, unreached people group | one people in one country from Joshua Project's data, shown at the foot of Pray for (one a prayer day, "Data provided by Joshua Project" beside it); never "people" alone, which is the Bible's people (people tabs) and the persons he prays for | `PeopleGroup`, `UnreachedPeopleGroupSection`, `people_groups` |
| Prayed (the check) | the round check beside a request, and Pray for's Prayed: the day's prayer record, on and off again | `PrayedTodayCheck`, `StudyActions.setPrayed` |
| sync, backup | sync: iCloud keeping your study the same on your devices; backup: the daily copy kept on this device (the 30 newest, and one a month for the 12 months before). Ready for Sunday's Backups line says which is which; Export study is a third thing, a copy you put somewhere yourself | `SyncLedger`, `Backups`, `LifecycleBackups`, `Readiness.backup` |
| Pray for | the Prayer page's and Today's card of today's requests: For others (ten, one per person) then For you (four), with Show all requests for the rest, and at its foot one unreached people group (never one of the fourteen); the one place to review today's selection and tick Prayed; it stays the same all day, and a request added today joins it only through Add to today’s session | `PrayerHandCard` |
| More prayer tools (⋯) | the Prayer page's one menu beside Add a request: History, Person prayer cards, Add to today’s session, Week preview, Unfinished drafts, Paste requests, Guided starters, Retention review, Continue reading together… (lane prayer-plain) | `PrayerPageContent.more` |
| Continue reading together | People agreements' study writing (Read Together): from Prayer's ⋯ and People's link only, since lane prayer-plain | `SharedReadingPanel` |
| daily rotation | the requests Pray for deals from, ten for others (one per person) and four for him a day (decision 187); Include in daily rotation is the one switch (Add to daily prayers on a note's prayer) | `PrayerDetails.dailyEnabled`, `PrayerDailyToggle` |
| people link | The task tracker's roster read here and the open-request counts written back, one device at a time | `PeopleLink` |
| sermon, Sermons I heard | a sermon he heard; the shelf of them | `SermonSession` |
| start line | the one optional line in a new sermon's box head: Speaker · Title · Passage · Skip; its Passage is the row's Go to & cite field; not "header form" (lane w1-launch-sermon) | `SermonStartLine`, `SermonStart` |
| passage beside | the Notes tab beside a sermon's box (Mac, iPad), showing its main passage or the last passage gone to from the box, with Open in the Bible; not the **column beside the text** (the reader's own column) | `SermonCaptureBeside` |
| end card | what End sermon shows: "Kept under Sermons I heard", the main point, the passage; about a sermon he heard, never sermon preparation | `SermonEndCard` |
| After Sunday's sermon | Today's offer (first in its one offer slot), the day named from the sermon's date, to start After the sermon on it, for six days after; not "review" (that's note review) | `SermonReviewCard`, `SermonReview` |
| drawer (sermon tabs) | Points, Questions, Prayer, Actions (and the Mac's Text) over the page's trailing edge, with ×; never "panel" | `DrawingSheet.sermonDrawer`, `SermonTab.drawerHint` |
| Opening the page… | the sermon's tab at launch until its box opens (after the first frame and the study's reading, or at once on a tap); a button (tap, VoiceOver, keyboard) | `SermonBoxTab`, `LaunchBox.swift` |
| main passage, the sermon's passages | the passage a sermon is on and those it cited; the box's main-passage chip or Sermon's Page opens the passage editor: the first passage typed is the main one, the rest are cited, and a main passage replaced or cleared stays cited | `SermonSession.mainPassage`, `SermonPassage`, `SermonPassagesEditor` |
| Recording | a sermon's chosen audio, YouTube or vault address, with its alignment; no audio stored in the study | `SermonRecording.choiceJSON` |
| Starts at | the recording's time at the sermon's start (N4 supplies that start); Listen begins here in part 1 | `Choice.startsAt` |
| Listen | on the Bible's head (and the Mac's ⋯, the chapter actions): the chapter on the page **read aloud**, at once; in a book's options menu: that page read aloud from the paragraph at its top; lit only while its own chapter or page is read, when it reads Close the Player (lane read-aloud). On a sermon's Recording row: play its audio in the existing bar, or open YouTube at Starts at. At the top of a BibleProject episode: **Listen on bibleproject.com** (or **The series on bibleproject.com**) opens its page there, BibleProject's own player, in the browser; never the app's voice (lane listen-links) | `AppModel.toggleBibleListening`, `AppModel.toggleBookListening`, `AppModel.listenToSermon` |
| Listen from 12:34 | the Mac's right-click on a stretch of sermon writing (on the scroll, its ▶︎, or its sermon mark): plays the recording from that stretch's moment (decision 175) | `ListeningMoments.listenTitle`, `AppModel.listenToSermon` |
| the ▶︎ "12:34" | the small play button with its time above each stretch on the scroll and beside each sermon mark, once the sermon has a recording; a tap plays from the moment that stretch was written | `StretchListenButton`, `StudyActions.listeningStretches` |
| Remove Recording | tombstone the choice, keeping it for Restore and in the archive | `SermonRecording.removedAt` |
| Spurgeon's sermons | Spurgeon's 3,541 sermons and expositions, by verse (one of the library's preached sermons with SermonIndex's) | `Sermons` |
| SermonIndex | a source of preached sermons from SermonIndex.net, for chosen preachers (William MacDonald, H. A. Ironside, Robert Murray M‘Cheyne): each its own sermon from "SermonIndex", its preacher the author; a transcript's page says "Transcribed from the recording by SermonIndex." Never a book with contents (lane content-sermonindex) | `SermonIndex`, `sermonindex.sqlite3` |
| Journal | the place and its page (lane journal): the row under Write in the sidebar, right after Notes (on the iPhone's Browse too), ending with the day the journal is on ("Wed 2 Dec"), and the Journal page it opens, the list of journal days: today on top, a calendar to find a day by, the days written, In Trash at its foot. It counts nothing: a dot says a day has writing, never a number of days. Also the word under the day in a day's box, and Your handwriting's filter for journal pages | `SidebarPlace.journal`, `TabPage.journal`, `JournalPage`, `JournalRow` |
| journal day, the day's page | a journal day is one day's record, named by its day: "Journal, 2 December 2026" in lists and messages, "Journal, Wed 2 Dec" on its tab, "Wednesday, 2 December" in its box's head and on the Journal page; a file exported from it is "Journal 2026-12-02". The day's page is its whiteboard in the drawing box ("journal page" where a line has no day to name). Never called a sermon, though it is kept as a sermon's record and written in the sermon's box; never "entry". The journal's day turns at 3 a.m. on the device's clock, so at 00:30 "today's" is still last night's | `SermonSession` whose uid is `journal-<day>`, `JournalDays`, `JournalBox`, `TabPage.sermonScroll` |
| FASTER Scale check-in | the second printed part of a journal day's first page, under the SWORD section (lane journal; his Obsidian daily note template's): the title "FASTER Scale", its seven stages (Restoration to Relapsed / Moral Failure), then "Today’s Summary" and its three lines. Printed lines he writes beside; on his own edition only. Not the template's lists of behaviours, which are not printed (a Stage dropdown opens them) |
| Stage dropdown | the small button after each printed stage of the FASTER Scale check-in, with how many behaviours the stage has: it opens them in a list over the page, to read (the author, 2026-12-05). Not on the page: never saved, exported or searched. With Apple Pencil in use the Pencil writes through it and a finger's tap opens it. There only when `faster-scale.json` is among the reference files (`scripts/faster_scale.py` writes it from his daily note template) |
| Today’s Journal; Write in today’s journal; Write today’s page, Keep writing | the three ways to today's journal day, each named whole: the Study menu's item (⌥⌘J), Today's line (then "Journal · <passage> · keep writing"), the Journal page's one button (Keep writing once today has writing). No button is a bare "Today": on the Journal page "Today" is only the small label over today's card, above the day | `StudyCommands`, `JournalTodayLine`, `JournalWords` |
| SWORD section | the five headings printed on the top half of a journal day's first page: Scripture, Wait, Observe, Request, Dedicate (his "SWORD drill"). A word for docs and Claude's tools only: the app shows nothing but the five headings, and "section" in the app stays a margin section. "SWORD" by itself also names CrossWire's module format (the Library's credits, "free SWORD modules"; server/books.py), so the journal's is always "the SWORD section". Not a template: every journal day starts with it | `JournalDays.headings`, `headingBoxes`, `sectionPiece` |
| In Trash (the Trash on the Journal page) | where a journal day goes with Move to Trash (a day's menu on the Journal page) and comes back from with Restore: the fold named In Trash at that page's foot, there only while it holds a day. Messages say "the Trash on the Journal page". Not the Trash page, which lists no journal day | `journalTrash`, `trashJournalDay`, `restoreJournalDay`, `JournalBox.inTrash` |
| This journal day's passages, Change the Passages… | the passage editor on a journal day's page, opened from a cited chip's menu: every passage typed is cited and none is a main passage (a sermon's is "This sermon's passages", opened from its main-passage chip) | `JournalBox.passagesLabel`, `JournalBox.changePassages` |
| Simple Tools | Simple Sermon Tools' name on a journal day's page: the same simple toolbar, on a page that is no sermon's | `DrawingSheet.simpleToolsName` |
| memory verse, Memory | verses to learn; the page to practise them | `MemoryVerse`, `MemoryPage` |
| Today | the day's page: review, readings, memory | `TodayView` |
| front door | "What are you here to do?": six roles on first launch and at Today's top, each a starting point and a guided study offered above the chapter; nothing is written until Start | `FrontDoorPanel`, `FrontDoor` |
| role | one of the front door's six cards (Read today, Take sermon notes, Study a passage, Prepare a sermon or lesson, Study a topic or doctrine, Understand a whole book) | `FrontDoor.Role` |
| Today's reading | the iPhone's one button to the day's chapter (the first unread plan reading, else where he left off), whose end offers Mark Read · + Note · Respond in prayer… | `TodaysReadingButton`, `FrontDoor.todaysReading` |
| button names | the toolbar's names beside its icons: his choice (Reader options › Button names, View › Show Button Names), else on by themselves while a study has fewer than 10 notes, off for good at 10 with one line saying how to bring them back; an established study keeps its setting (lane w1-frontdoor) | `Hints.buttonNames`, `Hints.countNotes` |
| days read | days a chapter was marked read, this month and in all; never a run of days | `Daily.daysRead`, `days_read` |
| the player | what's heard: the Bible on the page or a book page **read aloud**, the World English Bible recording ("read by David Williams", offered only while the page shows the WEB), or a sermon recording. The Bible's bar sits under the chapter; a book page's or a sermon recording's at the window's foot. Its header says what's heard ("NASB95, read aloud") and is the Source menu when there's a choice. Listen opens it playing; its ✕ and Close the Player turn it off and pause it (decision 157; lane read-aloud). The app map's "The player" | `ChapterAudioBar`, `AudioPlayer` |
| read aloud | the app's own voice (Phonon 31m's Easton, on the device, no internet) reading the Bible on the page or a book page, sentence by sentence; never the WEB recording (that's "read by David Williams") and never Say it (one Greek or Hebrew word) | `SpokenText`, `SpeechScript`, `ReadAloudVoice` |
| Source (the player's) | the player's header as a menu, only when there's a choice: the Bible on the page read aloud, the World English Bible read by David Williams (while the page shows the WEB), a sermon recording once heard | `ChapterAudioBar.sourceItems` |
| sleep timer | the player's ⋯ › Sleep Timer: Off, 5–60 Minutes, End of Chapter (End of Page for a book page); its line "Stops in…" | `SleepTimer` |
| Words of Life link | a `wordsoflife://` URL from another app: a passage link (`ref/`), Today (`today`), a note on a passage (`note/`), a chapter read aloud in the Bible on the page (`listen/`), or a prayer route | `PassageURL`, `StudyRoute` |
| Open Today, Add Note, Listen to a Chapter | the Shortcuts and Siri actions that follow those links (beside Open Prayer, Add Prayer Request, Update Prayer Request); Listen to a Chapter reads it aloud in the Bible on the page | `StudyIntents.swift` |
| clipping, collection | words kept with their source; a group of them | `Clipping`, `ClippingCollection` |
| My words, Keep in My words, In My words | the Greek and Hebrew words he chose to keep from word studies (not a clipping: no text is copied); the word study's Keep in My words keeps one, In My words says it's kept, Remove from My words takes it out (Restore brings it back); the ★ means kept, never "seen" or "known" | `StudiedWord`, `MyWords`, `MyWordsPage` |
| study, study method | one time through a method's steps; the saved steps. Built-in methods: Read closely, After the sermon, One word, Sermon preparation, Group lesson, Whole book, Book deep dive, Study a topic, Trace a theme, Doctrine, Inductive marking (not "Topical study": a topic study is the Topic Guide's object). Where a page holds a role's work the method is its guide (`StudyRoleHooks`): Whole book opens Book Overview's Whole Book (the two share the name on purpose), Book deep dive Book Overview, Sermon preparation the Sermon preparation page, Group lesson a Group lesson, Study a topic and Trace a theme the topic study, Doctrine the Doctrine page | `StudyRun`, `StudyMethod` (the code's "workflow") |
| Study tools | the one menu (the reader head's button, the Mac's row under a wide page's head, the column's capsule where it stands alone): Back to the study, Respond in prayer…, Carry into practice…, Prepare for Sunday…, Prepare a sermon…, Start a study, Saved studies…, Group lessons…, Book Overview (the open book), Doctrine…. Not "Study button", not "Respond", not "Respond row" (lane w1-studies) | `StudyToolsMenu` |
| Outline / Summary | the two shapes of a Study document made from a study (Make a study document…). Not "export", not "report"; not "Handout" (a Group lesson's) | `StudyRunDocument` |
| Prepare for Sunday | getting ready to **hear** a sermon (the listener's page; its date a date picker). Not "sermon preparation"; Ready for Sunday stays the devices' check | `SundayPreparation` |
| sermon preparation, Prepare a Sermon… | getting ready to **preach** one text: the preacher's page (Text, Exegesis notes, Main point, shown as Big idea with Subject and Complement, Fallen-condition focus, Exegetical outline, Homiletical outline, Illustrations, Manuscript, Cut; Gathered beside it), and `builtin:sermon-prep`, its guide. Not Prepare for Sunday (the listener's questions), not a sermon (one he heard), not "sermon builder" (lane w1-writing) | `SermonPrep`, `SermonPrepRevision`, `SermonPrepPage`, `SermonPrepStep` |
| Gathered | beside a sermon preparation: the passage's NASB95 verses, his notes and highlights on it, clippings, Sermons I heard, Spurgeon, with Search Sermons and Every source on this verse buttons; each item Add to Manuscript and Open | `SermonPrepGathered`, `SermonPrepGatheredPanel` |
| Preach | a mode: the homiletical outline a point a screen, or the manuscript a part a screen, in large type with a timer; Done or Escape leaves; the screen stays awake; writes nothing | `PreachMode`, `PreachAwake`, `SermonPrepPreach` |
| manuscript | his long typed writing in a tab of its own: Markdown headings, an outline, block quotes, footnotes that carry their sources; each save an immutable revision; a sermon preparation's Manuscript step is one (lane w1-writing) | `Manuscript`, `ManuscriptRevision`, `ManuscriptPage`, `ManuscriptEditor` |
| footnote (a manuscript's) | the source of words put into a manuscript (a verse, a clipping, a commentary or book quote, a note), kept with the words; [^n] in Markdown, real footnotes in Word, "Footnotes" at the end of a PDF | `ManuscriptFootnote`, `ManuscriptFootnotes` |
| Add to Manuscript | a clipping card's menu, Keep as clipping's "Keep and Add to Manuscript", Gathered and the research tray ("Add"): the words at the showing editor's cursor, else at the end, with their footnote; names its target; hidden until a manuscript exists | `AddToManuscriptMenu`, `AppModel.addToManuscript` |
| research tray, Gather… | a manuscript's pane of a notebook's, tag's or clipping collection's notes and clippings, each with Add | `ManuscriptTray`, `ManuscriptTraySource` |
| Main point | the one-sentence summary of a passage or sermon everywhere: the sermon end card (After the sermon's first answer), a Group lesson's, Sermon preparation's (its step shows as Big idea: Subject and Complement). Not "big idea" in new words, not "main idea" | `keepSermonMainPoint`, `Lesson.mainPoint`, `SermonPrepStep` |
| Group lesson | a lesson he writes for a group on one passage: one main point, observation, interpretation and application questions each tied to a verse, Let them find / Tell them, leader's notes; may come from a sermon heard. Not the vault's Lesson kind under Mine, and not a guided study (lane w1-lesson) | `Lesson`, `LessonQuestion`, `LessonWriting` |
| Handout (a group lesson's) | the group's one-page PDF of a group lesson, with no leader's notes. Not a sermon's handout: the church's PDF kept with a sermon stays its "outline" | `LessonHandout` |
| Leader's copy | a group lesson's PDF with the main point, leader's notes and Let them find / Tell them. For group lessons only | `LessonHandout` (leader) |
| Observation / Interpretation / Application question | a group lesson's three kinds of question. They are not Questions (a `QuestionFlag` line that gets answered): never in Questions or Pray for, never answered | `LessonQuestion.kind` |
| Let them find / Tell them | per group-lesson question: whether the group finds the answer or the leader tells it | `LessonQuestion.tell` |
| topic | one entry in a topical index: Nave's, Torrey's, Thompson, OpenBible or Manser's Dictionary of Bible Themes ("Manser" for short); its passages under its headings, and Manser's short definition atop its page. Never "theme" or "subject" | `OpenLibrary.Topic`, `TopicPage` |
| topic study | passages, notes and library entries kept together with a title, an introduction, a summary written last and headings to group them; each passage shows the verse before and after; chosen from the Topic Guide, from Cross refs' Select (lane library-fixes), from a Doctrine page's proof texts, or begun empty with the sidebar's + (New topic study); added only after what it holds | `TopicStudy`, `StudyActions.addToStudy` |
| subject | a place in the library's subjects (`shared/subjects.json`), grouped in **areas**; the Library's About filter, the Topic Guide's first page and In the library. Never "topic": a topic is a Nave's, Torrey's, Thompson or Manser entry | `Subjects`, `SubjectAreasView`, `InTheLibrary` |
| Doctrine page | a subject's own page: what the confessions in the library say on it (their articles side by side, matched by their own headings and words; "None of the N confessions in your library has an article on this subject." when none match), the proof texts they cite in NASB95 (tick to keep: Save N as a topic study / Add N to a topic study…), the books in the library most about it and Strong's contents on it, and his own writing there. A look-up tab, titled "<subject> · Doctrine" (the subject list: "Doctrine"). Opened by Doctrine page in the Topic Guide's In the library, Study › Doctrine… on the Mac and Study tools › Doctrine…. Not the Doctrine method, whose step opens this page. Never "theology guide" (lane w1-doctrine) | `DoctrinePage`, `Doctrine`, `OpenLibrary.Page.doctrine` |
| heading (in a topic study) | a name he groups a topic study's items under (+ Heading, Put under ▸, rename, move, remove; Removed headings keeps removed ones to Restore). The word means this only inside a topic study: not a topic's Nave's headings, the Bible's section headings or a margin section's heading | `TopicStudyHeading` |
| summary (topic study) | what he writes last at the top of a topic study, above the introduction: "Write a summary" until it holds words. The introduction comes first in the writing, the summary last | `TopicStudy.summary` |
| Study order · Bible order | a topic study's two views: Study order (his own order under his headings: the data) and Bible order (Genesis to Revelation in bands where each covenant begins: Creation to the flood, Noah, Abraham, Moses at Sinai, David, the new covenant; books where the Bible puts them, not by date). Bible order is a view only, never saved, and hides headings, ↑ ↓ and Put under. Not "Your order", which is the commentary order | `TopicStudies.bibleOrder`, `TopicStudies.bands`, `TopicStudyItems` |
| area | one of the subjects' 19 groups (God, Salvation, the Church, Faith in daily life…) | `Subjects.Area` |
| sits (on the app map) | where a place is in the app, one answer for each device it is on: a window of its own; a part of the window that is always there (the sidebar, the tiles, a tile's strip, the iPhone's bottom bar); a menu of the menu bar; a main tab (the six the app starts with: the Bible, the Library, Notes, Today, Prayer, Memory; on the iPhone the bottom bar's six); a tab (any other tab in a tile's strip); a column tab; one of the Notes tab's own tabs and views; drawn on a page; opening over a page (a sheet, popover or menu); pushed over a tab with Back (iPhone); standing beside the whole app (the iPad's drawing box); or outside the app. A part that shows by itself (a banner, a status bar) is marked `byItself`: no way passes through it. A link whose control is there only sometimes says when in `onlyWhen` (a way uses it only when there is no other), and the iPad's menu bar, which needs a keyboard, counts the same. With `inside` (the place or places it is drawn in), it replaced the map's `parent`, which meant both "drawn inside" and "opened from" (lane map-window). A word for docs and the map, never in the app | `docs/app-map.json` (`sits`, `inside`), `scripts/app_map.py` (`SITS_WORDS`, `show`, `route`, `find`) |
| place (on the app map) | one entry of the app map: a window, page, pane, sheet, popover, menu, toolbar, bar or settings pane (its shape, `kind`), with what it is for, where it sits (see "sits"), the ways into it and the ways out. The map files its places under eight areas of its own (The reader, The study column, Library and books…; not the subjects' areas) and says which build a place is in when it isn't both (his build, the public edition). A word for docs and the map's page, never in the app. Not "section" (the map's file keeps that as its key) and not "screen", which is only some of them | `docs/app-map.json` (`sections`, `areas`, `builds`), `scripts/app_map.py` (`show`, `touching`) |
| Verses · Chapter · Book | the Everything group's scope: the works on the verses, or where the library cites the chapter (a bar a verse) or the book (a bar a chapter) | `CitationSpread`, `CitationSpreadView` |
| Every source on this verse, At a glance | every commentary on one verse; its summary | `EveryWork`, `VerseGlance` |
| Verse by verse | Your works read down the chapter together: each verse's comments from the works he picked, in his order (lane Verse by verse). Not Every source on this verse (one verse, every work, as cards) and not Box per verse (decision 140, the drawing box's verses) | `VerseByVerse`, `VerseByVerseColumn` |
| Your works, Your order | the commentaries he picked, top first (only Every source on this verse's works, not every Library work); they lead Every source on this verse, At a glance and the commentary chips in place of recent picks, Every source on this verse's Your works shows only them, and Your order is his works then the rest in the library's order; picked in Choose Your Works… (lane Commentary order) | `CommentaryOrder`, `EveryWork.Order.mine` |
| Zoom Window | the drawing box's strip for writing large (iPad) | `WritingStrip` |
| another Bible | a translation on the page, in a Bible tab of its own, or under each verse; "Bible on the page". One without the chapter shows NASB95 and says "JPS has no Romans · NASB95 here" | `BibleSwitcher`, `ReaderTab.bibleTab`, `BibleCoverage` |
| poetry lines | the Psalms and other poetry set as lines, as NASB's e-book sets them: each verse begins its own line, each line its own paragraph, its wrapped remainder hanging; layout only (offsets, no text) | `NasbChapter.lines`, `NasbPieces.Piece.line` |
| Library | the tab of every work, with its search and filters; opened by the sidebar's Library row, ⇧⌘L, ⌘O and a strip's + (into that tile), one per window (decisions 115, 118); on the iPhone a tab of the bottom bar; a sidebar-opened Library tab turns into the next sidebar place unless kept | `LibraryPage`, `Catalog` |
| Book Overview | one book's own tab ("Romans · Book Overview"): introductions, outline, notes chapter by chapter, open questions, read and studied, purpose, key verses, Open my layout. Not a page of a book in the reader, not the tab overview (lane w1-bookpage) | `BookOverviewView`, `OpenLibrary.Page.bookOverview` |
| Whole Book | the NASB95 book read without chapter breaks, chapter numbers small inline, paragraph titles beside the text (above it when narrow), its reading time; read-only | `WholeBookPage` |
| Book Chart | his outline paragraphs as columns grouped into divisions, with the purpose and key verses; Select › Group as Division, Ungroup; Print or Export PDF | `BookChartPage` |
| outline paragraph, paragraph title, division | in a book's outline: a run of verses from one start to the next, his title for it (NASB95's section heading, muted, until he writes one), and a group of them. Not a book reader's "book paragraph" | `BookOutlineEntry` |
| reading time | "about N minutes to read", NASB95's words at 200 a minute | `BookOverview.readingTime` |
| Start here | the Library's shelf for a newcomer: up to five free works to begin with, each under its slot caption (Study Bible notes, A commentary on every book, A reading for each day, What the church confesses, Topics through the Bible), chosen from what is installed and never a copyrighted work. It sits above All works until five works have been opened, or until No thanks (Help › Show Tips Again brings it back while fewer than five have been opened). Recently opened with nothing opened lists its works first. Not "Where you left off" (his places), not the front door's roles. The five captions are **slot captions**, never "roles" (lane w1-library) | `Catalog.StartHere`, `Catalog.StartHere.Tip`, `LibraryStartHere` |
| Reader (the iPhone's tab) | the iPhone's second tab: the reader, one page at a time, swiped left and right through every open reading tab (Bibles, commentaries, books, sermons) in the order he dragged them into on Tabs (decision 255), with the column beside the text below the chapter. Named Bible until 2026-12-05 (the author: "in there I can move between other tabs which are not bibles"). Not a **Bible tab**, which is one Bible's tab in a strip on the Mac and the iPad | `PhoneRoot`, `PhoneBottomBar`, `PhoneTab.bible` |
| Browse | the iPhone's sixth tab: the sidebar's places, grouped as the sidebar's are (Read, Write, Practice, Find, Housekeeping), less the rows the other tabs are. Not "More", which is the selection bar's and the head's menu | `PhoneRoot`, `LibrarySidebar` |
| Read, Write, Practice, Find, Housekeeping | the sidebar's groups, by purpose, the same on the iPhone's Browse (less the rows that are its tabs). Read: Today, the Bible, the Library and the books being read, recent chapters, bookmarks, the books of the Bible. Write: Notes, the Journal, Drafts from Claude, Sermons I heard, Sermon preparation, Group lessons, Manuscripts, topic studies, saved filters, notebooks, tags. Practice: Memory, Prayer, My words. Find: Search, the Topic Guide. Housekeeping is folded at the foot (Clippings, Layouts, Ready for Sunday?, the study's and the library's sync lines, Trash, Export study…, Import or restore study…); a sync line in trouble shows above it and marks its heading. American spelling: Practice (lane w1-navigation) | `SidebarPlan`, `LibrarySidebar` |
| passing place tab *(code term, not shown in the app)* | a place's tab the sidebar opened and nobody kept: the next sidebar place in that tile takes its spot (Undo Close Tab brings it back). Kept by Open in New Tab (a place row's menu; ⌘-click on the Mac), the tab menu's Keep This Tab, or by doing something in it (a search run, a page opened in the Library, a change he makes to the study while it's in front after its first 2 seconds; Claude's ops, a note shared in and a sermon's listening don't count). A tab read back at launch gets the same 2 seconds. On a kept place tab the menu's opposite is **Let the Next Place Use This Tab** (never the look-up's "Let the Next Look-up Use This Tab") | `passingPlaces`, `openPlace`, `App/PlaceTabs.swift` |
| work | anything the Library lists: a Bible, study Bible, commentary, reference work, book, life and letters, sermon (each one its own; lane sermon-items), devotional, confession, hymnbook, or a document of his own ("Every source on this verse" stays the name of the one-verse list) | `Catalog.Work` |
| edition, Editions | one copy of a work that exists twice (his vault's copy of Mere Christianity, Faith's Checkbook read by the day or as a book); a work's menu lists them under Editions, and the work opens the copy he has written in (lane reshelving) | `Catalog.Edition`, `Catalog.Kinds.editions` |
| Up next | his list of works to read next, under Yours in the Library; Add to Up Next and Remove from Up Next in a work's menu (lane reshelving) | `UpNextEntry`, `Catalog.Status.upNext` |
| Add a Book… | the Library's command (its head, the iPhone's Options, the Study menu, or a file dropped on it) that reads the person's own PDF, EPUB or text file into a book in their study, after a check; pairs with Open a Book… (lane own-books) | `AddBookSheet`, `AppModel.addBook(from:)` |
| Added by me | Yours' filter for books the person added and works with their copy among the editions; the cover's "added by you" tag | `Catalog.Status.addedByMe`, `Work.addedByMe` |
| Own book | code and docs only, never on screen: a book added with Add a Book… | `OwnBook`, `OwnBookFile` |
| Mine | the Library's kind for his own writing in the vault (research, lessons, topic hubs, reference, verse notes, step studies), and Everything's first group; was "Your study notes" (lane reshelving) | `Catalog.Kind.mine`, `Citations.mine` |
| Authors | the Library's list of every writer under When and who (the Author chip at narrow widths); one chosen shows that writer's works in rows by kind | `Catalog.authorCounts`, `Catalog.Filter.author` |
| In my vault | the Library's filter, under Yours, for his vault's books and sermons (what the From my vault switch showed) | `Catalog.Status.inVault` |
| From | where a sermon comes from (Gospel in Life, Desiring God, Example Bible Chapel, Spurgeon’s sermons, SermonIndex): the Sermons kind's filter, a source's card and heading, and Search › Sermons' menu | `Catalog.Filter.from`, `Catalog.SermonSource` |
| Sermon books | the printed collections of sermons (Edwards's, Wesley's, Whitefield's…), books in the Sermons kind, under their own heading | `LibrarySermonShelf` |
| kind; When and who | the Library's two filters for every work: what it is (the eleven kinds: Bibles, Study Bibles, Commentaries, Reference, Books, Lives and letters, Sermons, Devotionals, Confessions, Hymns, Mine; a kind is never a subject or a tradition), and its era or movement (Church fathers, Reformation, Puritans, 18th–19th century, Brethren and dispensational, 20th century and today), with Authors. "Reference" the kind is the Library's word; objects.md's "Reference" storage column is the code's | `Catalog.Kind`, `Catalog.Tradition` |
| tab (the reader's) | a Bible's, a book's, a sermon's (each sermon its own, on its source's page; lane sermon-items), the Library's, Notes', Today's, Prayer's or Memory's, or a page's (Search, Clippings, Drafts from Claude, Sermons I heard, Trash, Ready for Sunday, Ask my notes, the Obsidian vault, a vault document, a Library page, an About page, a scanned book, Manuscripts and a manuscript, Sermon preparations and a sermon preparation, Group lessons and a group lesson, the Journal and a journal day's page, a book's Book Overview, Whole Book and Book Chart: what were sheets, decision 119; the iPhone keeps them as sheets), in a tile's strip; not the column beside the text's tabs. A book in the Library and in his vault, both open, the vault's reads "· your vault"; a tab a newer Words of Life made reads "Needs a newer Words of Life" | `ReaderTab`, `TabPage`, `TileStrip` |
| your vault | his Obsidian vault's study layer, read in read-only: a cover's "your vault" tag, "Sermons in your vault", In my vault; a tab keeps "· your vault" only when both copies of a work are open at once | `VaultData`, `Reading.Kind.vault` |
| Books outside the 66 | the Apocrypha and the Septuagint's own books: the list page and its tab, Study › Books Outside the 66… and the Bible menu's; each book in each text is a book of its own in the books' reader ("Tobit · Douay"), a chapter a page, a verse a paragraph at the KJV Apocrypha's numbers, its place read as "Tobit 3:2 · Douay"; a text’s Open in a New Tile opens it beside another on Mac and iPad (decision 164) | `OtherBooksPage`, `Reading.Kind.otherBook` |
| tab overview | every open tab as a card: a tab's menu › Show All Tabs, View › Show All Tabs (Mac/iPad sheet), or the iPhone's bottom-bar Tabs tab (one grid, dragged into any order, which is Reader's swipe order; the iPad's strips lost their count in lane Tidy strips) | `TabOverview`, `PhoneTabsView` |
| glosses (Glosses beside the verses) | the short lines beside each verse in the page's margin: a commentary's line (a chapter's first names its work in full; copper is a commentary's, green his own; what the note says, never the verse its work prints again before it), his notes' first lines, the Greek of words his notes are on; no cross references since lane Cross refs in the column (they're the commentary tab's band); one switch under one name in Reader options, the ink bar (Glosses) and View (⌥⌘X) | `ChapterMargin`, `MarginLayer`, `GlossReading`, `marginGlosses` |
| tile | one of the window's tiles right of the sidebar, side by side or stacked: a strip of tabs over the page of the one in front; a tab dragged onto a tile's edge quarter makes a new one there, the nearest side in a corner (decision 118, lane Tab drop zones), or onto the band along the window's own left, right or bottom side a new one along that whole side, where more than one tile touches it (lane TABS); a tile closed gives its room to the Bible's tile beside it | `Tiles.Tile`, `TilesView`, `Tiles.Drop.window` |
| the active tile | the tile ⌘K's works, the sidebar's rows, +, Next/Previous Tab and ⌃W act on; its front tab hangs a ribbon (lane Binding) | `Tiles.active` |
| layout | the window's tiles and what's in them, kept by name on every device (Save Layout…), set from a starting point, or as each device last closed; the sidebar's Layouts row, View › Layouts and a strip's + (right-click, or touch and hold) › Layouts | `StudyArrangement` (its setup's `tiles`), `LayoutsMenu` |
| look-up tab | a tab holding a person, place, event, dictionary article, topic, journey, picture, word domain or a subject's Doctrine page looked up; the next look-up opened into its tile turns it into that one (Back to the one before), unless it was kept (its tab menu's Keep This Tab) or opened in a new tab (⌘-click on the Mac); pages he keeps (Clippings, a topic study, the Topic Guide, a confession) are never look-up tabs (lane TABS). Keep This Tab is also on a place's tab the sidebar opened (lane w1-navigation); its opposite there is Let the Next Place Use This Tab | `TabPage.isLookUp`, `AppModel.reuseLookUp`, `keptLookUps` |
| reading days, skipped day | a reading plan's reading days are the weekdays chosen for it in its ⋯'s Reading days… (every day until then; Keep the end date gives more a reading day, Keep the pace a later end); a skipped day (Skip a day…) isn't a reading day and is never behind, and reading done on it still counts; a calendar plan's day with no readings (the Five Day schedule's weekends, M‘Cheyne's 29 February) isn't one either; Today says Not a reading day on a day off (lane Plan reading days) | `ReadingSchedule`, `ReadingPlanSkip` |
| All days | a calendar plan's every day and its readings, opened from All days on its row in Today's reading: a sheet opening on today, each day's readings as the row's ticks, a day gone by saying how many are left to read; not Reading days… (the weekdays a sequence plan is read on). Day by Day keeps its own box (lane plan-all-days) | `PlanDaysSheet`, `PlanTick`, `Daily.planDays` |
| Arrange | View › Arrange: the open tabs dealt into one to four tiles (the column beside the text keeps its own tilings in its ⋯) | `Tiles.Arrangement` |
| starting point | a layout set in one click: Bible and Notes; Bible, Commentary and Notes; Reading a Book; Two Books Side by Side; Bible, Commentary over a Book, and Notes. It keeps the open tabs it doesn't hold (a page's tabs, works, Today, Prayer, Memory) behind its first reading tile and says which; Notes and the column's tabs are its own choice. Its shares are fitted to the room, so each tile shows where the window has room for them all; a saved layout keeps its own (lane old-findings) | `StartingPoint`, `applyTiles` |
| Reading | the books he's in: under Library in the sidebar, and Today's and the Library's Where you left off | `ReadingPlace` |
| Finished | a book taken off Reading with its place kept; opening it again puts it back | `ReadingPlace.finishedAt`, `reopenedAt` |
| Previous/Next Commentary | a commentary tab turned to another commentary at the same verse (its name is their menu) | `stepCommentary`, `CommentaryMenu` |
| Journeys | the UBS Bible Routes listed by number, the Routes cover's page in the Library; one journey opens on its map with where it is told | `JourneysPage`, `JourneyList`, `OpenLibrary.Page.journeys` |
| look-up sheet | the iPhone's sheet a topic, article, confession item, journey or picture opens in from the study column; on the Mac and the iPad they open as tabs (decision 119), inside the Library in its tab | `LibrarySheet` |
| Sermon | the Sermon button: back to writing in today's sermon, or a new one with its page open; held, its menu | `sermonButton` |
| Scroll | one sermon’s native writing surface, dated drops and stretches derived from pieces, with the pens over its page (Pen in its head; Pen, Highlighter, Eraser, Lasso) as in the drawing box | `SermonScrollView`, `SermonScrollPens` |
| Sermon’s Page | the sermon’s typed notes, outline, passages and recording; Back to writing returns to its handwriting; its Sermon capture shows the pages written in the drawing box, numbered as the box’s Pages menu, each with Write on this page | `HeardSermonPage`, `SermonBoxPageRow` |
| As printed | the small button at the end of a commentary note's verses row (a row of its own where a note has none: one note in the Commentary tab, a card's note in full in Every source), only on a note whose work prints the verse again before it: it opens the verse as the work prints it (Calvin's Latin, a writer's own translation, Geneva's keys) in a quiet block over the note, and closes it; closed at first, never saved. Not "Show verse", not a setting | `AsPrintedRow` |
| reprinted verse | the verse an older commentary prints again before its note (Geneva, Matthew Henry, Calvin, Trapp and others: `PrintedVerse.works`), known by the verse's own words in the old translations; folded behind As printed wherever a commentary's note is shown, with Geneva's notes each beside the words its key marks. The book reader, search, Where they differ and `wol` keep the work's text whole. Not "printed verse" (a sermon page's) | `PrintedVerse`, `PrintedVerseMemo` |
| Sermon leaf | writing below a printed verse, shared by all stretches under that verse in the sermon | `WritingLeaf.kind = "sermon"` |
| Sermon mark | the dated mark at a Bible verse touched by a sermon; opens that page in the sermon's tab | `SermonMarkButton` |

## Modes

Each mode: how he gets in, how he can tell, how he gets out, and where the choice is kept.


- **Sleep timer** *(player)*. In: the player's ⋯ › Sleep Timer. Tell: its line under the
  controls, "Stops in 14:32" or "Stops when Psalm 23 ends" (a book page: when that page ends). Out: Cancel, Off, closing the player,
  or when due. Kept: nowhere (playback state, gone on quit).

- **Set Up Zones** *(boards)*. In: Set Up Zones in a book board's toolbar. Tell: the button reads Done,
  orange, and the bar says "Setting up zones"; a drag on empty board makes a zone. Out: Done (Esc on the
  Mac), Pen or Connect. Kept: nowhere.

- **The board's Pen** *(boards)*. In: Pen in a study board's toolbar (on the iPad writing is on whenever no
  mode is on). Tell: Pen fills, orange, and the drawing box's head and tools show along the board's top.
  Out: Done in the box's head, or Pen again; Set Up Zones and Connect save and leave it. Kept: nowhere
  (the Mac opens a board with Pen off).

- **The Pen** *(notes)*. In: the Pen in the Bible's head or a book's (`PenButton`; the iPhone's ⋯). Tell: the ink
  bar shows above the chapter, and above each book page in front of its tile (its count and Undo that
  page's; a book's bar has no Glosses), and the Pen's icon fills. Out: Done in any ink bar, or Pen
  again in any head. Nothing drawn on a book joins the note being written into (lane Pen on books). On the Mac
  the mouse draws only while the bar shows, on the words, in the margin and in a room (lane Write
  on the Bible; the margin's glosses and typing step aside while it does); on the iPad a finger does too with the bar's Draw with
  Finger on (on the words, in a room, in the margin and on a leaf). With it off a finger's hold selects words on the Bible and a
  book's page, and taps rest; for a second after the Pencil's last touch a finger selects nothing (the resting hand). With the bar
  hidden a finger scrolls and taps, and only the Pencil writes. With the Eraser chosen, its Erases menu stands where the colours were
  and says what it takes (Everything, or one kind only). Kept: the bar per window; pen, colour and
  size per device; Draw with Finger not kept (off at each launch on a device, on in the simulator);
  what the eraser takes until Done, which puts it back to Everything.
- **Apple Pencil writes on the text** *(notes, iPad)*. In: on by default (Reader options,
  ReadingLookViews.swift:164). Tell: nothing; the Pencil writes on the Bible's words and a book's
  whenever it touches them, with the last pen chosen. A Pencil double-tap or squeeze switches to the eraser with no sign
  until the ink bar opens (ScriptureInkView.swift:1261). Out: turn the option off. The Pencil still
  writes in the margin and in room either way.
- **Writing margin** *(notes)*. In: Reader options › Writing margin: Off or On (On by default; Note
  and Study retired with lane side-margins). On: a 300-point margin each side of the text at every
  tile width; where the page is wider than the tile it moves sideways under a finger (two fingers on
  the Mac's trackpad, shift and the wheel, or the scroller), opening with the text centred. Tell:
  nothing while it's empty; sections show once written, and a blue bar at the tile's edge marks a
  verse whose writing is out of view. Out: Off. On the iPad the Pencil writes in either margin; on the
  Mac the Pen writes there while it's on, and with it off a click in the right margin types a margin
  line. Kept: per device. The same setting gives a book's page its margins; the iPhone has none.
- **Lock to the Text** *(notes)*. In: the reader's ⋯ (iPad), a book's ⋯, Reader options beside Writing
  margin, View (Mac). Tell: the check, and the page stays with the text centred. Out: the same check.
  Kept: per device. The edge bars still show while locked.
- **Space to write** *(notes)* isn't a mode: it makes a room under the last selected verse, or a book's
  last selected paragraph (lane Pen on books), (ruled lines,
  a grab handle, a ⋯ menu). Out: ⋯ › Remove room (kept, with its writing): Space to write's hold menu,
  or the words' edit menu, on that verse restores it (Restore Removed Room; lane ni-ink). The Mac
  writes in it with the Pen on.
- **Page only** *(notes)*. In: Page only (a chevron) at the trailing end of the drawing box's head
  (a sermon's page and a note's alike; Mac, iPad, iPhone). Tell: the head folds to one slim line
  (the name, where the ink is, Pen, Done and Page only lit); the passage row, tabs, typed words and
  the toolbar's rows are folded away, the pens float over the page and it fills the box (on the
  iPad the pane beside the app takes the whole window; a leaf's or a sermon's tab keeps its tile, and
  Hide Other Tiles gives it the window). Out: Page only (lit), or All tools in the pens. Kept: per
  device (the windows' store, `writingFocus`). Lane S2 (steps 1 and 3).
  On the iPhone a sermon's page opens in Page only in that box until Page only has been chosen on
  the device; the choice isn't kept from that start (lane ni-ink).
- **The pens over the page** *(notes)*. In: Pen in the drawing box's head, where the toolbar's
  rows aren't shown (a sermon's page with Simple Sermon Tools, or Page only). Tell: one row floats
  over the page's top edge: Pen, Highlighter, Eraser, Lasso; Question, Prayer, Action; colours (or
  the eraser's choices) and thicknesses; Add room, Dim, the Zoom Window, Paste, All tools; Undo and
  Redo are a small pill at the page's top left. Out: Pen again (the pen in hand stays in hand).
  Kept: open or closed per device (`drawingPaletteOpen`). Lane S2 step 3; it took the sermon dock's
  place.
- **Hide Other Tiles** *(window)*. In: the ⤢ at a strip's end (two or more tiles), or View › Hide
  Other Tiles (⇧⌘↩); the ⤢ is on the active strip only since lane Tidy strips. Tell: one tile fills the window; its strip ends with a "Show N Tiles" pill and
  View's item is checked. Out: the pill or ⇧⌘↩; a tab of a hidden tile brought forward on purpose
  (Notes, a cross reference's list, Show in a Tab; a word tapped shows its card instead); a tab
  moved, a tile made or closed. Kept: not at all (not at relaunch, not in a layout). Lane Write on
  the Bible.
- **Leaf** *(notes)*. In: New Leaf After, or handwriting moved from a note. Tell: a named page
  after a verse; Fold Leaf closes it to its heading. Open Leaf opens its named page in the
  drawing box, in the leaf's own tab on the Mac and iPad; Done or the tab's × leaves the box. Folded state stays on this device; the leaf and its
  writing sync. The former page beside the Bible is retired.
- **A page behind another tab** *(notes)*. In: with a leaf's page open in its tab, another tab in
  front in its tile, Write by hand on another verse, another leaf, or a sermon. Tell: the page is saved
  as it goes behind and its tab stays in the strip; in front again it says Opening the page… and opens,
  or "Writing in … · Write Here Instead" while another page is live. Undo doesn't carry across. Out: its
  tab in front once no other page is live, Write Here Instead, or the tab's × (already saved). Kept: the
  tab, in the window's layout (per device). Lane leaf-tabs.
- **The drawing box** *(notes)*. In: Write by hand, Draw, Edit drawing, a tap on a handwritten
  page, Write on a page (the full list is in objects.md). Tell: a leaf's page is in the leaf's own tab
  on the Mac and iPad, and a sermon's in the sermon's tab; for a note with no passage, Memory and
  prayer pages, a sheet on the Mac; on the iPad it
  stands beside the app, whose sidebar, tiles and tabs work as usual (the Notes tab shows only "Writing
  on … in the drawing box"; showing a sermon's page, it's named for the sermon, and "· Page" with the sermon's tab open too), or over it with Page only or in a narrow window (Show Bible
  slides the app in); full screen on the iPhone. Out: Done (Close when nothing's new, but a sermon's page always says Done; Put in note
  while the note waits for its own Accept or choice), which saves the page in its note as it
  closes. The page also saves itself as writing pauses (lane S2 step 2), so there's no Save button
  (⌘S saves at once); what Cancel did is Discard Changes Since… in the save status's popover.
  Kept: the tools per device, the page in the study.
  On a journal day's page (lane journal) it is the sermon's box in a tab named for the day: In: Today's line,
  the Journal page's button or a day on it, Study › Today’s Journal. Tell: the head is the day with
  "Journal" under it. Out: Done, which never ends a sermon (no End sermon there). A journal day is
  never the sermon he's in.
- **Placing a question, prayer or action.** In: the drawing box's Question, Prayer or Action. Tell:
  the button fills and a banner says "Tap where your question is, or draw a loop round it". Out: one
  tap or loop, Cancel, or the button again.
- **The sermon scroll.** A tab where he is on the Mac and the iPad, full screen on the iPhone. In:
  Sermon now (Study › Sermon Now, ⌥⌘S), New Sermon, Open the Scroll, a dated sermon mark or Continue. Tell: the sermon's date and start time, printed passages and the pens
  over the page (Pen in its head, one setting with the box's; Page only folds its head to one line); Mac Text makes boxes. Out: Done (or its tab's ×) returns to the Bible with folded sermon leaves; Sermon's Page
  opens its typed notes. Kept: immutable writing pieces and drops in the synced study. The former
  Simple Sermon Tools remain only for legacy pages held from migration, in their drawing box.
- **Prayer presentation (the Focus filter).** In: the system's Settings › Focus › Focus Filters
  only (PrayerIntents.swift:55). Tell: one line in the Prayer page's status strip. Quiet also hides
  every first-use tip and the across-devices offer with no sign elsewhere. Out: the Focus ends.
- **Labs.** In: Settings › Labs on the Mac; the reader's More › Labs on the iPad. Each feature
  (Ask my notes) is off until turned on, per device.
- **Another Bible on the page.** In: the chip at the page's head (shows the Bible's short name; its
  Open in New Tab ▸ puts any Bible in a tab of its own), or a Bible picked in the Library (its own
  tab). Tell: the chip and the tab's title ("NIV · John 3"); a Bible without the chapter shows NASB95,
  and its menu line, toast and tab say so ("JPS has no Romans · NASB95 here"). On that page the bracket, the margin,
  room, Space to write and the word card are off, and nothing says why; the Pen stays and brings NASB95's
  tab to the front before it writes. Out: choose NASB95, the NASB95 tab, close the tab, or the Pen.
- **Greek and Hebrew under the text.** Reader options › Greek and Hebrew: Off, Original order,
  English order. Tell: rows under the verses. Kept per device.
- **Condensed head.** Automatic under 760 points (iPad) or 620 (Mac); no name, no sign. A narrow
  tile puts the Bible's head in it more often; its tools then fold into the Pen, Sermon and ⋯.
- **Slim tile.** Automatic when a tile's page is offered under 560 points (tiles stacked on an iPad; lane tiles-slim); no name, no sign. The Bible's head, the selection bar, Every source on this verse's head and, wide enough, a sermon's box each take one row; the sermon bar folds into the head's Back to writing. "Reference" on the slim selection bar is Add reference only's short face, not the Library's kind.
- **The active tile.** In: a click or tap anywhere in a tile, choosing verses or a book's words, or a
  tab chosen. Tell: its front tab hangs a swallowtail ribbon in its kind's colour (only with more than one tile; lane Binding); under Olive the ribbon at the strip's start shows its pale side on the plate (lane Olive). Out: another tile. Kept: per
  window, with the tiles.
- **Preview, Show markup.** Toggles in the note editor (NotesPane.swift:789). Without Show markup
  the editor hides the `**` and `==` markers.
- **Observe first** *(guided study)*. In: a guided study's step before its first tool step (Read closely: Notice, Ask; After the sermon: Main point; One word: Choose a word). Tell: "Commentaries wait while you notice what the text says yourself (Read closely · Notice)." where the commentary would be, and Show anyway; Cross refs, Words, Context and his vault stay. Out: Show anyway, or moving to the step that opens a tool. Kept: that study, in memory only (gone at relaunch); never a default (lane w1-inductive).
- **Try one verse.** Help › Try One Verse, or the front door's foot line (its offer tip retired, lane w1-frontdoor); a card over the chapter with Skip and End.
- **Selecting requests.** In: Select requests… under the Prayer page's Requests heading. Tell: a switch
  replaces each request's Prayed check, and a bar says how many are selected with Review changes… and
  Selected export…. Out: Done selecting, which clears the selection. Kept: nowhere (the page's state).
- **Prayer session.** Start prayer session; a strip stays at the window's foot; End session.
- **Study column locked.** Stay on these verses / Follow the selection again; a lock and "locked
  here" show. Per window.



### Earlier writing and dates (N7, unlanded)

- **Earlier Versions…**: the sheet of a note's, a place's, a highlight's or an ink group's earlier versions, with Compare and Bring Back. Opened by ↺ on a note, by the same named item in a highlight's or ink group's menu, and for what is written on a page (its margin sections, rooms and leaves) by the Earlier Versions… row beside Read Fresh (Reader options, the View menu, the iPhone's chapter menu; a book's Book options), which lists those places first (lane margin-writing; until then each put a ↺ at its own corner by itself). Replaces Revision history, BranchNotice and Bring Back Earlier Writing.
- **Compare**: an immutable comparison; added ink glows, removed ink ghosts, added words are marked and removed words struck through.
- **Bring Back**: add new rows choosing an earlier version. Never replace or delete old history. A place restores blockers and adds selective history-remove rows for later elements; replacements arriving later remain visible. Held legacy pictures explain why they cannot be restored yet.
- **This verse's history**: the captured verse's kept events, newest first. Replaces Notes on a verse. A tab on Mac/iPad, a sheet on iPhone. New Note on Verse N and Attach a Note Here stay at the top.

Modes:

| Mode | Enter | Tell | Leave | Kept |
| --- | --- | --- | --- | --- |
| Read fresh | Read Fresh in Reader options, View or iPhone ⋯ | Reading fresh · Show My Marks | Show My Marks, relaunch; Pen/highlighter/H/Sermon now first return to Now | This window only, never defaults |
| Show My Bible as in | Show My Bible as in…; any date and a shortcut per year | Your Bible as in … · Back to Now; read only | Back to Now, relaunch; Pen/highlighter/H/Sermon now first return to Now | This window only, never defaults |


## One word, several things

- **action:** the Question, Prayer and Action items in a note; in the timing log, a **named action** (the last button or step it can name, `TimingLog.action`), and, prefixed `app.`, the app's own work it names (`TimingLog.ownWork`).
- **area:** one of the subjects' 19 groups (the only one the app shows); on the app map, one of its eight groups of places; the gate's **area tier** (the UI test classes `docs/code-map.md` lists for the files a change touched; docs/verification.md › The gate in tiers).
- **source:** the player's Source (what's heard: read aloud, the WEB recording, a sermon recording); Search's From; Every source on this verse.
- **footnote:** the NASB95 footnotes in the Bible's text; a manuscript's footnote (its source, lane w1-writing).
- **Main point:** one sentence everywhere: the sermon end card's (After the sermon's first answer), a Group lesson's, Sermon preparation's (the step shown as Big idea: Subject and Complement).
- **sermon:** a sermon he heard (`SermonSession`, the shelf Sermons I heard); a transcribed sermon in
  his vault; one of Spurgeon's. Search's Sermons scope searches all three. A journal day is kept as a
  `SermonSession` too and is never a sermon in the app's words (`JournalDays.isJournal`).
- **today:** Today, the day's page, turns at midnight; the journal's today turns at 3 a.m.
  (`JournalDays.today`), so between midnight and 3 a.m. Today is a day ahead of the journal.
- **Journal:** the place (the sidebar's row and the Journal page); the word under the day in a day's
  box; Your handwriting's filter; "your journal" in the across-devices Continue line.
- **section:** a margin section (a piece of the margin, with its heading); NASB95's section headings;
  a sidebar's folding section. The journal's SWORD section is a docs word: the page shows five
  headings and no word "section".
- **SWORD:** CrossWire's module format (the Library's credits); the journal's SWORD section.
- **link:** a Words of Life link (a `wordsoflife://` URL into the app); a passage link, that URL's
  `ref/` kind; and the `PassageLink` object, two passages linked in the study (objects.md).
- **room:** the gap under a verse, without a title or fold; a leaf is the titled page after a verse. The drawing box’s Add room,
  which grows the page; memory practice's More room.
- **Pen:** the toolbar's Pen for the Bible; the drawing box's one pen, an even line ("Pen (an
  even line)" in its toolbar, Pen in the ink bar, Pen Settings and the pens over the page; the
  ball pen in the code, `.ball`, since lane S2 took the fountain pen away); the drawing box head's
  Pen, which opens and closes the pens over the page, as the Bible's head's Pen opens its ink bar;
  memory practice's Pen.
- **Note:** a note; a commentary's note on a verse. (Until lane side-margins, also the Writing margin's middle width.)
- **Commentary:** the head's button (⌥⌘C, View › Commentary Linked to the Bible) that opens the
  commentary as a tab linked to the Bible on the Mac and the iPad, the column below the text on the
  iPhone; the study column's Commentary tab; a commentary read through as a work (its book tab).
- **the note:** "the open note" is the one in the editor. Add to note and Title from these words
  explicitly use that note; opening one never sends new margin writing or marks into it.
- **strip:** a tile's strip of tabs; the Zoom Window (`WritingStrip`); the chapter map across the
  page's head. The note strip and Writing into bar retired with N4.
- **lift:** the Pencil lifted between strokes (a writing piece ends at a pause); a tab lifted off
  its strip while dragged (it rides in a strip's row and lifts out over a page; on the iPad a hold
  of a moment raises it where it is and any move after that, however long the hold, carries it, in every strip; a quick swipe
  never does; held still half a second its menu shows, and a move closes it and carries the tab; lane tab-hold-drag, amending
  decisions 179, 181).
- **Background:** Reader options' Background (Parchment, Old paper, Plain, Stone); the Library's
  Background group of works (decision 64); the IVP Bible Background Commentary's name.
- **photo, picture:** a photo is what Add Photo puts on a handwritten page (`PagePhoto`); a picture is
  the Library's art (the Pictures page, `PictureViews.swift`) or a sermon outline's file ("Picture ·
  2.1 MB", `SermonAttachment`), which stays beside the page, never on it.
- **card, map, study, page, marks:** a card is a clipping, a verse card, a review card or the word
  card (a verse box looks like card paper but is a text box, never a card); a map is a verse-card map, the chapter map, the Bible map or the atlas; a study is a study
  run, a topic study or the whole study; marks are highlights and also ink strokes.

## Words not to use

Two names for one thing, found in the UI strings. Say the right-hand name.

| Don't say | Say | Why |
|---|---|---|
| Connect Cards | Connect | It joins zones too (lane study-board-zones); still Cancel Arrow while on |
| verse chip | passage card | One name for a passage on a study board (lane study-board-zones) |
| Import a book, Upload | Add a Book… | one command; pairs with Open a Book… (lane own-books) |
| Remove from Library | Move to Trash | decision 115 retired "Remove from…" on works; Restore is on the Trash page (lane own-books) |
| Original (for a PDF's pages) | PDF Pages | "Original" is Reader options' Original order and Original word (lane own-books; PDF Pages itself waits) |
| journal entry | journal day | One name for a day of the journal; its whiteboard is "the day's page" (lane journal) |
| sermon (for a journal day or its page) | journal day, the day's page | A journal day is kept as a sermon's record and is never called one: its box says "the day's", "this journal day" (`JournalBox`, lane journal) |
| Today (as a button's whole name, for the journal) | Write today’s page, Today’s Journal, Write in today’s journal | "Today" is the day's page; the journal's buttons say what they open (lane journal) |
| section (on a journal day's page, in the app) | (nothing: the five headings) | "section" stays a margin section; docs say "the SWORD section" (lane journal) |
| Trash page (for a journal day) | the Trash on the Journal page, In Trash | Journal days come back from In Trash at the Journal page's foot, not from the Trash page (lane journal) |
| streak | days read | Today counted a broken chain; a missed day takes nothing away; the Journal page counts no days at all (lanes w1-frontdoor, journal) |
| Listen (World English Bible) | Listen | Listen reads the Bible on the page aloud now; the recording is a Source while the page shows the WEB (lane read-aloud) |
| text to speech, TTS, AI voice, narration | read aloud | One name for the app's voice (lane read-aloud) |
| section (a book's unit, in the player) | page | The book reader says The page before, The next page (lane read-aloud) |
| days in a row | days read | The reading card's old footer (lane w1-frontdoor) |
| No readings today. | Not a reading day · next: … | A calendar plan's day with no readings is a day off like any other (lane content-plans) |
| A people today, peoples (for Joshua Project's) | Unreached people group, people group | "People" is the Bible's people and the persons he prays for (lane content-plans) |
| Apocrypha and Other Books | Books outside the 66 | The page, its tab and the menus had three names until decision 164 |
| Apocrypha and other books | Books outside the 66 | The former page name; plain “other books” remains ordinary prose |
| hasn't Romans, has nothing on Song of Solomon (a known gap) | has no Romans, has no Song of Solomon in this edition | One wording for a source with no text there (BibleCoverage, lane Data honest); "has nothing on" stays for a commentary that simply wrote nothing on a chapter it covers; TextComparisonView.swift:197 still says "hasn't" |
| Fountain, Fountain pen, Ballpoint | Pen | One pen since lane S2 (the author, 2026-10-23: "I hate fountain"): the fountain pen went; the ball pen is called Pen everywhere |
| Insert, Save and close | Done | The drawing box's one button since lane S2 step 2 (the page saves itself); two messages still say Insert (AppModel.swift:1272, StudyActions.swift:122); a sermon page's Done is never Close; its menu holds End sermon |
| drawing | handwritten page | The editor says "✎ drawing 1", "Edit drawing", "Discard this drawing?" for what the note's page and search call a page or handwriting; "drawing box" stays the tool's name |
| Photo Library | Choose from Photos | "Library" is the Library tab (decision 115); Add Photo's item says Choose from Photos (lane page-photos) |
| cross-references | cross references | 14 strings say cross references; the hyphen is in StudyWorkflowViews.swift:312, 433, NotesPane.swift:66, Walkthrough.swift:86 |
| Mark Chapter Read, Mark read | Mark Read | Study (⇧⌘R), every iPad/iPhone ⋯, the condensed Mac menu and the plan-reading card use Mark Read; the head has no button (decision 172) |
| Take Back “Read Today” | Read Today (Take Back) | One spelling for the take-back in Study and every reader menu (decision 172) |
| Ink button | Pen | The button's face says Pen (PenButton, ReaderView.swift); the option's tooltip says "The Pen" since lane Pen on books |
| Apple Pencil writes on the Bible | Apple Pencil writes on the text | The option's name until lane Pen on books; it covers a book's words too (the bar's own title is Ink on the text) |
| Finger draws | Draw with Finger | The ink bar's toggle (ScriptureInkView.swift:1653) and the drawing box's (PenGestureViews.swift:117), both named Draw with Finger since 2026-10-18. A finger draws only while its tool shows (off, on the Bible and a book's page a finger's hold selects words with the Pen on): on the Bible (the words, a room, the margin, a leaf) while the ink bar shows; in the drawing box while it's open. Two settings: the ink bar's is off at each launch on a device, the drawing box's is kept per device |
| Thickness preset | Finest, Extra Fine, Fine, Medium, Bold | A writing pen's five thicknesses, named from the thickest down (Pen, Brush, Pencil, since lane bible-ink-speed: `DrawingSheet.sizeName`). The Highlighter and Eraser have three: Fine, Medium, Bold. |
| The Eraser Takes | Erases | The ink bar's eraser menu and the drawing box's eraser filter are one control, named Erases in both (lane N1's follow-up) |
| Finger ink | Draw with Finger | Memory practice's toggle (MemoryWritingPracticeView.swift:209), the same thing again |
| these marks | these highlights | "Start a note from these marks" meant highlights (marks are also ink strokes); the iPhone chip's label says "these highlights" since lane Tidy strips, and the Mac and iPad offer is gone |
| Room to write | room | The untitled, unfolded blank space under a verse that he opens with Space to write; its handle, More and Less resize it. Writing never opens or grows it; a stroke made below its foot stays in sight (lane bible-space). |
| notes column | study column | Walkthrough.swift:86; help strings and docs say study column |
| In the books | Inside the books | Search's group and the Library's toggle name it Inside the books (lane search); still in SubjectViews.swift:155 ("In the books, close in meaning") and GuideViews.swift:162 |
| Close in meaning | By meaning | MeaningResults' header, and the vault's and Library's "by words or by meaning"; still in MeaningViews.swift:31, VaultViews.swift:440 and SubjectViews.swift:155 |
| All the Bible | All books | Where's first choice, as the notes list's Book picker and the Greek search's chart say it (no UI string says All the Bible) |
| commentary column | column beside the text | The column holds books and handwriting too; the word card's iPhone help said it until W1-13 removed Show beside the text there |
| Fold the page | Fold Leaf | A device view choice. Open Leaf opens the existing drawing box; Done leaves it. |
| Flag | Mark as | Buttons say Mark as Question, Prayer, Action; two tips say Flag (QuestionViews.swift:404, 453) |
| Memorise | Memorize | Memorize Selection and Memorize these verses; three messages spell it Memorise (Daily.swift:608, MemoryPractice.swift:96, ClaudeOps.swift:1354) |
| Put back | Restore | A cited passage and an outline say Restore since lane sermon-passages. Put back as built, for a built-in template, is a different action |
| Taken off | Removed | The sermon page's lists say "Removed (n)" since lane sermon-passages, as plans, methods and attachments do |
| Sermon collections, Dictionaries and lexicons, Devotionals and hymns, Pictures and maps | Sermons, Reference, Devotionals and Hymns, Reference | The nine kinds' names until lane reshelving |
| From my vault | Mine (his writing), In my vault (his vault's books and sermons), Search Your Vault… | The Library's switch until lane reshelving |
| Your study notes, Your books and notes (Obsidian) | Mine; Everything's Books and Sermons | The vault group's names until lane reshelving; the Context tab's "Obsidian vault" group keeps its wording |
| Daily readings (a Library kind) | Devotionals | Reading plans and Today have daily readings; the kind is Devotionals (lane reshelving) |
| Open the Scroll, Sermon now | Back to writing, Sermon | Retired with the scroll, decision 184. |
| Today’s, Another Sermon | (nothing) | The question between the Sermon button and the page, retired in decision 184; Start Another Sermon is in the button's menu. |
| Sermon passage | Main passage | The pill over the chapter beside the drawing box said Sermon passage until lane sermon-passages |
| Done (ending a sermon) | End sermon | Done closes the box and stays in the sermon (decision 184). End sermon is in Done's menu in the box (`doneMenu`), and on the sermon's page header. |
| Writing into bar, note strip | Add to note | Explicit Add to note uses the open note. Title from these words stays in the selection's More menu. |
| Open library | Library | The page of everything became the Library tab (decision 115) |
| Books to read | Library | The book shelf's sheet (and its five other names) became the Library tab (decision 115) |
| Remove from Reading | Finished | It deleted the reading place; Finished keeps it (decision 115) |
| Study Arrangements | Layouts | One name for the window's kept layout, now its tiles too (decision 118) |
| Save This Arrangement… | Save Layout… | The same (decision 118) |
| arrangement | layout | The window's kept tiles and what's in them; the column beside the text's own are its tilings (decision 118; the iPhone's only since lane Every tab, E3) |
| Beside the Bible | Open in a New Tile | A book is a tile of its own (decision 118); a commentary's tab is "linked to the Bible" (lane Every tab, E3) |
| panel | tile | Logos says panel; here one of the window's tiles (decision 118) |
| desk | tile | Decision 80's desk is the study column's colour, not a tile |
| Study Column (a tab's name) | Notes | The tab, the sidebar's row and ⌥⌘N say Notes |
| Make room | Space to write | The newcomer audit's plain names (S9, decision 232); code keeps `makeRoom` |
| This Verse's Story | This verse's history | The same (decision 232); code keeps `VerseStory` |
| Every work | Every source on this verse | The same (decision 232); code keeps `EveryWork` |
| follows the selection | Following your selection | The study column's place button (decision 232) |
| Attach One I Have | Attach a Note Here… | The note chooser's one name (lane w1-navigation) |
| draft (for his long writing) | manuscript | A Draft is a Draft from Claude (lane w1-writing) |
| document (for a manuscript) | manuscript | The Study document is the notes list's export |
| Insert (in Gathered or the tray) | Add to Manuscript / Add | Insert is the drawing box's old button |
| book page (for Book Overview) | Book Overview | A book page is a page of a book in the reader (lane w1-bookpage) |
| book study | Book Overview | The same |
| Read whole | Whole Book | The same |
| Romans chart, synthetic chart, Traina chart | Book Chart | The same |
| section (for his outline paragraphs) | outline paragraph | "section heading" stays NASB95's |
| margin (for where Whole Book's titles stand) | beside the text | The margin is the page's own (Glosses, writing) |
| teacher's notes | leader's notes | A group lesson's (lane w1-lesson) |
| worksheet | Handout | A group lesson's one-page PDF |
| Start from Sunday's sermon | Start from a sermon I heard… | Any of his last eight sermons |
| theology guide | Doctrine page | A subject's own page (lane w1-doctrine) |
