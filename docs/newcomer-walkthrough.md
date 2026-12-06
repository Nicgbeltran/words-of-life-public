# A newcomer's walk through the app: Mac, iPad, and both

The author asked on 2026-10-06 for Codex (gpt-6.1-sol, reasoning xhigh) to roleplay a real user who knows nothing about the app, on the iPad, on the MacBook, and as someone who uses both, and to turn it into a big list of ideas. His iPad is mainly for handwritten notes during sermons, so the iPad roleplay is a Sunday service with an Apple Pencil.

**How it was made.** 30 screenshots of the 0.57.0 build (62b6c01) on a blank scratch study (NASB95 and the reference library, no notes): 18 real screens from an iPad Air 13-inch simulator and 12 renders of the Mac window, set up by `DebugScene`. Codex read them with `native/`, README, the plan and BACKLOG (read-only, no access to the real study), then played three people: a Mac student of Romans 8, an iPad note-taker at a sermon on Romans 8, and the same person over Sunday (iPad), Monday (Mac) and Wednesday (iPad). Each friction point is numbered F1–F55 and each idea names the ones it answers. The raw report and its log are `.local/codex-review/2026-10-06-newcomer-roleplay-gpt-6.1-sol-xhigh.*`, the screenshots and their index `.local/newcomer/shots/` (neither in Git).

**Limits.** A roleplay from code and screenshots, not a usability test: nothing ran on a real iPad, with a real Pencil, or through real iCloud. The Mac renders leave out the toolbar, the sidebar and sheets, so those were judged from the code. File and line references are as of 62b6c01; 0.58.0 (books) has moved some lines since.

**Built (2026-10-06, 0.59.0):** every idea below is in the native app, in lanes recorded in docs/native-plan.md decisions 51–60; what's left is in BACKLOG.md › From a newcomer's walk through the app.

## Checked against the code (Claude, 2026-10-06)

These are things the roleplay hit that were plain bugs, each confirmed in the code. **All six were fixed in 0.58.2** (docs/native-plan.md decision 50):

- **Raw markup in a word's Meanings** (F14, idea 41). The UBS dictionary's comments show codes such as `{L:ἀγαπάω<SDBG:ἀγαπάω:000000>}` and `{S:04302101500046 …}` as plain text: `WordMeaningsSection` in `Views/LibraryViews.swift` draws `s.comments` as it comes. Seen in the Mac render of the word study for G26 (agapē); the iPad shares the view.
- **Go drops a typed verse** (F30, idea 62). In the passage picker, Return on "John 3:16" opens 3:16, but the green Go button opens John 3: `go(_:)` in `Views/PassagePicker.swift` opens the chapter by design ("not the verses typed").
- **All notes' passage search misses notes that mention the verse** (F43, idea 54). The filter in `AppModel` tests only the note's anchor (`passage.overlaps(note.book, …)`), while the chapter's list already shows notes that mention a verse there.
- **The sidebar's book list skips Back** (F16, idea 66). Choosing a book there sets `model.location` directly (`Views/RootView.swift`), so it never goes into the Back history.
- **The iPad's first-launch text is out of date** (F20, idea 8). "Once iCloud sync is on, Scripture arrives from your Mac" (`EmptyLibraryView` in `Views/ReaderView.swift`), though sync has been on since 2026-10-05.
- **Words in a drawing's text boxes aren't searched** by All notes (F39, idea 55): the word filter reads the note's typed body only.

Also confirmed as the roleplay describes: Write by hand always starts a new note (`handwrite()`), so adding handwriting to an existing note is its editor's Draw button; the drawing's recovery copy is written after a one-second pause in writing, and on going to the background; dark paper is off unless turned on in the drawing box's paper options.

## Codex's report

### 1. Three newcomer roleplays

These are **source-backed roleplays, not live usability tests**. “I click” or “I tap” describes the person’s attempt; the resulting behavior comes from the implementation. Cloud delivery is conditional on sync completing.

I inspected the supplied screenshots and the requested repository documentation and native code. The people below know only what the screen tells them.

Evidence paths in brackets are relative to `native/WordsOfLife/`. Screenshot names refer to `.local/newcomer/shots/INDEX.md` (not in Git). I do **not** count the Mac renderer’s blank sidebar, omitted toolbar, missing popovers or yellow unsupported-symbol placeholders as app defects. The iPad window-size screenshots’ black margins are also expected.

#### Person 1: MacBook, weekday evening — “I want to understand Romans 8”

**1. I open the app and settle down to read.**

I see Romans 8 in a large, calm serif typeface. This feels like something I can read slowly. The chapter heading and the NASB95 label tell me where I am.

The right side says “This chapter” and “All notes.” There are no notes yet. Below that, I see a map and a long list of hymns. I like having related material, but I came looking for a commentary. “Is all this under Notes? Where do I start studying?”

**[F1]** The toolbar contains several book-shaped symbols with different jobs. I cannot distinguish reader settings, commentary and opening a book from their shapes alone. **[F2]** The initial Notes pane gives maps and hymns substantial space while the verse-specific research tools require a selection and further scrolling.  
[Views/ReaderView.swift:69; Views/ReaderView.swift:90; Views/ReaderView.swift:92; Views/ReaderView.swift:96; Views/NotesPane.swift:73; Views/NotesPane.swift:99; Views/StudyPanels.swift:133]

**2. I work out how to move to a passage.**

I click “Romans 8” because of the little downward arrow. A passage picker opens. “Books, Contents, Recent, Bookmarks”—those make sense. I type “Rom 8” and press Return. I am back in the chapter.

That is pleasant: I do not have to learn the app’s preferred spelling of every book. Later, looking through the Go menu, I find “Go to Passage…” with ⌘K. That is a shortcut I can remember.  
[Views/ReaderView.swift:115; Views/PassagePicker.swift:21; Views/PassagePicker.swift:102; Views/PassagePicker.swift:162; App/StudyCommands.swift:22]

**3. I read, then try to mark a phrase.**

The words “no condemnation” strike me. I drag across them as I would select text in another Mac app. A bar appears with “Add note,” “Write by hand,” colored circles and “Styles.” Now I understand how to begin.

I click a yellow circle. The app records a highlight on those exact words. I do not have to save the highlight separately.

I also notice the verse numbers. I eventually discover that clicking a number selects its verse, and Shift-clicking another extends the selection. “That would have been useful before I carefully dragged across three lines.”

**[F3]** The simple verse-number selection gesture is not taught by the initial screen. **[F4]** The colors are convenient, but nothing explains whether they have a meaning or are just my choice. I hesitate before establishing a marking system I will want to keep.  
[Views/ChapterText.swift:689; Views/ReaderView.swift:249; Views/ReaderView.swift:294; Views/ReaderView.swift:306; Model/StudyActions.swift:4; App/AppModel.swift:1313]

**4. I write my first note.**

I click “Add note.” The editor shows the passage, my selected words and “Anchored to these exact words · NASB95.” That reassures me: this is attached to what I mean, not vaguely to the whole chapter.

I type a short observation. I select one word and click **B**. Asterisks appear around it. “Have I formatted it, or have I put punctuation into my note?” I click “Preview” and see the formatting.

**[F5]** The formatting buttons operate on markup in the editor; the rendered result is a separate preview. That is an extra concept for an ordinary note taker to learn.  
[Views/NotesPane.swift:424; Views/NotesPane.swift:432; Views/NotesPane.swift:472; Views/NotesPane.swift:481; Views/NotesPane.swift:750; Views/DrawingPicture.swift:111]

**5. I try to give the note a name and a home.**

The heading says “New note,” but I do not see a title field. I put a heading in the body instead.

There is “No notebook” and “New notebook…”. I create a notebook called “Romans 8.” I enter “assurance” in “Add tag,” then pause. “Is that tag added already?” It is committed when I submit the field.

**[F6]** Notes have an anchor and body, but no separate title. Naming and filing my work depends on conventions I invent. **[F7]** The tag field’s submit-to-add behavior is easy to miss.  
[Views/NotesPane.swift:628; Views/NotesPane.swift:641; Views/NotesPane.swift:651; Model/Models.swift:83]

**6. I make sure it is saved.**

I see “Unsaved changes” and “Save note.” That is clear. I click Save, and the status becomes Saved. I learn that ⌘Return does the same thing.

If I try closing an unsaved note with the ×, the app refuses to throw my words away and tells me to save or discard them. I appreciate the protection, although I expected the × to offer those choices right there.

**[F8]** Ordinary typed notes require an explicit save. Closing or replacing an unsaved note produces a blocking instruction, rather than a direct save-and-continue choice.  
[Views/NotesPane.swift:403; Views/NotesPane.swift:409; Views/NotesPane.swift:427; App/AppModel.swift:774; App/AppModel.swift:1128]

**7. I go looking for a commentary.**

I open the sidebar and choose “Open library.” I see a broad catalog of resources. It is impressive, but it is not immediately “what does a commentary say about these words?”

I return to Romans 8, select a verse, and scroll down the right pane. There are cross-references, then Greek, then the library’s tabs, including “Commentary.” Now I find the commentary picker.

On the Mac, hovering over the toolbar’s `text.book.closed` button also gives me a useful explanation: it opens commentary beside the text. I click it. Matthew Henry is the default beside source.

**[F9]** “Open library,” the selected-verse Commentary tab, “Open a book,” and commentary beside Scripture are different entrances. I have to discover which one suits my immediate question. The commentary feature exists; my difficulty is finding it.  
[Views/RootView.swift:182; Views/LibraryViews.swift:712; Views/LibraryViews.swift:50; Views/LibraryViews.swift:73; Views/LibraryViews.swift:210; Views/ReaderView.swift:92; Views/BesideViews.swift:30]

**8. I read Scripture and commentary together.**

This is the first moment the app feels especially useful. I can keep the Bible in view while reading an explanation.

As I scroll through Scripture, the commentary follows my reading. That is helpful—until I am halfway through a paragraph and wonder why the emphasized entry changes. The location-arrow button controls following, but I do not know that until I inspect it.

I try the two-column comparison button. It adds another commentary automatically. “Which one did it choose? I wanted to compare two particular writers.” I can change each source afterward through its picker.

**[F10]** Following the reading is useful but needs a visible explanation and state. **[F11]** Comparing starts by adding another source automatically; choosing my second commentary is a subsequent step. Short source names and counts also need context.  
[Views/BesideViews.swift:40; Views/BesideViews.swift:44; Views/BesideViews.swift:147; Views/BesideViews.swift:173]

**9. I look up a Greek word.**

I select the verse I am considering and find “Greek.” There is “Greek order” and “English order (BSB).” I am reading NASB95. “Why does this say BSB? Is this the Greek behind the particular English word I selected?”

The chips show Greek, transliteration and an English gloss. I can tap a chip to open its word study. I like not having to type Greek myself.

The word-study page has a lemma, a Strong’s identifier, grammatical information, translation renderings, lexicons, meanings and occurrences. Some of it is useful; some feels like a specialist’s reference desk. I want to begin with a simple answer to “what can this word mean here?”

The supplied agapē screenshot illustrates this destination, but its debug hook opens G26 directly. I do not treat that screenshot as proof that selecting a particular NASB English word maps to G26.

**[F12]** The Greek panel is a verse-level word list, with an explicitly BSB-based English order. The connection to my selected NASB words is not self-evident. **[F13]** The word-study page offers depth before establishing a simple reading path for a beginner.  
[Views/StudyPanels.swift:83; Views/StudyPanels.swift:92; Views/StudyPanels.swift:113; Views/StudyPanels.swift:121; Views/StudyPanels.swift:243; Views/StudyPanels.swift:276; Views/StudyPanels.swift:286]

**10. I encounter something that looks broken.**

In the supplied Mac meanings panel, the explanatory paragraph contains strings such as `@SDBG` and `{S:…}`. “Am I supposed to understand these?”

Those are different from the renderer’s missing-symbol placeholders: the native view really displays the source’s comments as plain text.

**[F14]** Unprocessed reference markup reaches the meanings explanation. This interrupts trust in an otherwise useful dictionary.  
[Views/LibraryViews.swift:1050; Views/LibraryViews.swift:1069; screenshot `mac/09-word-study/word-meanings.png`]

**11. I follow a cross-reference and try to return.**

I select Romans 8:28. The right pane lists related passages, including Genesis 50:20. I click one. A passage preview opens before I leave Romans. That is excellent: I can read enough to decide whether to go there.

The preview offers “Open,” “Copy,” and, while my note is open, “Add to note.” I can also open a new window where supported. I choose Open.

Now I want to go back. My first instinct is the toolbar’s left arrow. But that means **previous chapter**, not the passage I just left. The actual history return is a separate labeled button near the chapter heading, and a “Back to …” item in Go.

**[F15]** Two different kinds of backward movement use similar arrows. **[F16]** History restores the previous chapter and selection, rather than a saved exact scroll position; sidebar chapter changes also do not go through the same history-recording path.  
[Views/StudyPanels.swift:60; Views/PassagePeek.swift:43; Views/PassagePeek.swift:55; Views/PassagePeek.swift:62; Views/ReaderView.swift:70; Views/ReaderView.swift:143; App/StudyCommands.swift:26; App/AppModel.swift:731; Views/RootView.swift:279]

**12. I collect what I learn into my note.**

I return to Romans, reopen my note and use a passage preview’s “Add to note.” The app inserts the Scripture and its reference. If I select different Scripture words while the editor is open, a prominent “Add to note” button appears too.

This is better than I expected. One note can include other passages and appear as mentioning those passages.

For a commentary observation or dictionary explanation, I can select and copy reference text, but I do not find a similarly obvious “Add this quotation with its source to my note” action. I paste what I need and type the source name myself.

**[F17]** Scripture capture has a clear note action; capturing a sourced research excerpt requires more manual assembly.  
[Views/ReaderView.swift:229; Views/PassagePeek.swift:62; App/AppModel.swift:640; App/AppModel.swift:653; App/AppModel.swift:534; Views/LibraryViews.swift:257; Views/StudyPanels.swift:284]

**13. I prepare to find this work next week.**

I choose “All notes.” There are counts, a search field, book and date filters, notebook and tag filters, ordering and a Saved menu. This is powerful.

I type a phrase from my note and find it. Clicking the result opens the note and its passage together. Good.

I notice that “Search the Bible…” in the Study menu is a separate search from this field. “If I remember my own wording, I need All notes—not Search the Bible.”

I choose a date filter and discover another control: “Last edited” versus “Written.” The card itself shows the current revision’s date. If I revise the note next week, its prominent date changes.

**[F18]** Bible search and personal-note search have separate entrances, and “Saved” is an ambiguous label for saved filters. **[F19]** The visible note date and default date filtering emphasize editing time; the original writing date is available but less obvious.  
[Views/NotesPane.swift:184; Views/NotesPane.swift:209; Views/NotesPane.swift:212; Views/NotesPane.swift:247; Views/NotesPane.swift:369; App/StudyCommands.swift:73; App/AppModel.swift:864; App/AppModel.swift:799]

---

#### Person 2: iPad at church, Apple Pencil — “I need to keep listening”

**1. I open the app on Sunday morning.**

If this is the untouched first launch, I see “Bring in Scripture.” The text tells me about iCloud, a NASB95 folder, Documents/Import and Finder.

“Where is the Bible? Is there a switch I missed?”

“Import from Documents/Import” reads files already placed there; it does not obtain Scripture for me. “Choose a folder…” opens the folder picker. Neither is something I want to solve on my lap as the service begins.

The phrase “Once iCloud sync is on” is particularly confusing: the current app targets enable CloudKit sync, while scratch launches deliberately disable it. This screenshot does not establish that the owner’s real sync is off.

**[F20]** First launch does not clearly distinguish “waiting for Scripture,” “sync unavailable,” and “manual import needed.” The copy describes setup mechanics instead of giving me a clear readiness state.

For the rest of this Sunday, I continue from the supplied after-import screen: Scripture is available.  
[Views/ReaderView.swift:444; Views/ReaderView.swift:459; App/AppModel.swift:1818; Model/Store.swift:10; `native/project.yml:79`; screenshot `ipad/i01-first-launch-empty.png`]

**2. I try to start writing.**

The pastor announces Romans 8. I see the chapter, but no pen in the main toolbar.

“Where’s the pen?”

The Notes pane says, “Select words in the chapter, then Add note or Write by hand.” I hold a few words and adjust the selection. Now “Write by hand” appears at the bottom. Tapping a verse number would also select a verse, but I do not know that yet.

I tap “Write by hand.” The app starts a new note on those words and opens the writing page beside Scripture.

**[F21]** Starting handwriting requires finding and making a Scripture selection. There is no visible Sunday-sermon entry point that starts a page immediately.  
[Views/NotesPane.swift:80; Views/ChapterText.swift:803; Views/ChapterText.swift:953; Views/ReaderView.swift:254; App/AppModel.swift:1122]

**3. I write the sermon heading.**

I write “Held by God,” the speaker’s name and today’s date at the top of the lined page. Then I begin:

- First main point.
- Second main point.
- A verse the pastor mentions.
- A question I want to investigate.

I can write these freely as ink. But the app’s heading still identifies the selected Romans words. There are no separate fields for sermon title, speaker or sermon date.

There is a small typed-note area above the drawing. I could type my heading there so it becomes searchable body text. Right now I want to keep using the Pencil.

**[F22]** A sermon is stored as an ordinary anchored note with a drawing, not as a named occasion with its own metadata. The app does not know that my handwritten first line is a title or that the next line is the speaker.  
[Views/DrawingSheet.swift:872; Views/DrawingSheet.swift:912; Model/Models.swift:83; Model/Models.swift:274]

**4. I realize the pastor’s wording is different.**

The pastor reads another translation. I can follow the passage, but the words on my iPad differ from what I hear.

There are translation comparisons in the selected-verse research tabs, and reader options can put an available translation beside NASB95. I do not find those quickly enough during the sermon. They also depend on which reference sources have reached this device.

**[F23]** Comparison exists, but reaching it mid-sermon requires navigating study controls. There is no quick way to record “the pastor is reading this translation” without changing my NASB study text.  
[Views/LibraryViews.swift:27; Views/LibraryViews.swift:296; Views/LibraryViews.swift:309; Views/ReaderView.swift:514]

**5. I choose a pen and try not to fiddle.**

The page has pen symbols, a highlighter, eraser, lasso, “Aa,” colors and thickness dots. I recognize enough to start.

Two pen-shaped buttons look similar. One is a pressure-sensitive fountain pen; the other is a uniform ballpoint. I only want a reliable dark pen and an eraser for now.

I begin writing with the Pencil. On a real device, detecting the Pencil switches the canvas to Pencil-only writing so fingers can scroll. The app can explain this in its footer—but that hint may disappear when space is tight.

The typed area above the page and the two toolbar rows take some of the writing room. I wish I could tuck them away without losing them.

**[F24]** The full drawing toolset is capable, but choosing tools and understanding finger behavior asks for attention I want to give the sermon.  
[Views/DrawingSheet.swift:191; Views/DrawingSheet.swift:223; Views/DrawingSheet.swift:554; Views/DrawingSheet.swift:568; Views/DrawingSheet.swift:653; iOS/PencilCanvas.swift:107; iOS/PencilCanvas.swift:114; Views/DrawingSheet.swift:967]

**6. The room dims.**

The Bible supports a dark appearance, but drawing paper stays white by default. “This page is bright on my lap.”

There is a “Dark Paper in Dark Mode” switch, but it is under drawing paper options, accessible through the more menu. I do not want to browse settings while the pastor continues.

**[F25]** A suitable dim-room option exists, but it is hidden behind drawing options and is off by default.  
[Views/DrawingSheet.swift:350; Views/DrawingSheet.swift:692; Views/DrawingSheet.swift:704; Views/DrawingPicture.swift:7]

**7. I try to circle a phrase in Scripture.**

I want to circle something the pastor emphasizes and draw an arrow to my explanation.

I can circle and draw arrows **on the note’s canvas**. The Bible itself is a selectable text view, not the drawing surface. The existing Scripture marking route is selecting words and choosing a highlight or style.

“Ah. I can write beside the Bible, but I cannot write on this Bible page.”

**[F26]** Freehand ink attached directly to Scripture is missing. Native source searches find no Scripture ink-overlay or margin-ink implementation; the relevant text view and drawing surface are separate.  
[Views/ChapterText.swift:794; Views/ReaderView.swift:294; Views/DrawingBeside.swift:31; iOS/PencilCanvas.swift:99; verified with `rg` across `native/`]

**8. My notes get longer.**

I keep writing down the page. The canvas grows below my writing, which is a relief. I do not have to create a new page every few minutes.

Then I want to return to the first point and add something. I scroll upward, find it, then scroll back down. On a long sermon page, there is no obvious outline of my points or named places to jump between.

The four “More room” arrows also look like movement controls at first; they actually extend the page above, below, left or right.

**[F27]** The page can grow, but navigating a long handwritten sermon and understanding the room arrows need more guidance.  
[iOS/PencilCanvas.swift:317; Views/DrawingSheet.swift:1021; Views/DrawingSheet.swift:1040]

**9. I want larger writing without sacrificing the whole page.**

There is a Zoom Window that offers a magnified writing strip. Its controls include moving backward, forward and to the next line.

That sounds useful on my lap. But it is another feature I have to uncover in drawing controls. Advancing to the next line is a button action; it is not a self-explanatory writing flow.

**[F28]** The magnified writing tool exists, but discovering it and learning its movement controls are separate hurdles.  
[Views/DrawingSheet.swift:336; Views/DrawingSheet.swift:355; iOS/CanvasTools.swift:1438; iOS/CanvasTools.swift:1471]

**10. The pastor jumps to John 3:16.**

I tap the chapter title. The picker opens over the chapter.

Without a keyboard attached, tapping the title does not automatically focus the search field. I tap the field, type the reference, or use Books → John → chapter 3 → verse 16.

Before I finish, the pastor is talking about Psalm 23.

“I am looking up the last verse while he is already on the next one.”

**[F29]** The passage picker is usable, but repeated navigation and keyboard presentation cost too much during a fast sermon. The book/chapter/verse grids are better for deliberate browsing than keeping up with spoken references.  
[Views/PassagePicker.swift:65; Views/PassagePicker.swift:102; Views/PassagePicker.swift:221; Views/PassagePicker.swift:261; Views/PassagePicker.swift:310; screenshots `ipad/i11-passage-picker.png`, `ipad/i12-picker-typed.png`]

**11. I try the green Go button.**

I type a reference with a verse and tap Go, expecting that verse.

The Go button deliberately opens the chapter; submitting the text with Return uses the parsed reference, including its verse.

“Why did it accept my verse but send me to the chapter?”

**[F30]** Go and Return have different meanings for the same typed verse reference. This is an implemented inconsistency, not an uncertain interaction result.  
[Views/PassagePicker.swift:142; Views/PassagePicker.swift:162; Views/PassagePicker.swift:171]

**12. I continue writing while moving through passages.**

The drawing stays open as I navigate Scripture. That is very good. I do not have to insert the drawing every time the pastor changes passages.

But the note’s original anchor remains Romans 8 while the reader can be at John, Psalms or Galatians. That is sensible for one sermon, although I need clearer reassurance:

“Am I still adding to the same page? Is this now a note on John?”

**[F31]** The distinction between the passage currently being read and the passage anchoring the open note is easy to lose during rapid jumps.  
[Views/DrawingBeside.swift:31; App/AppModel.swift:750; Views/DrawingSheet.swift:872; App/AppModel.swift:774]

**13. I record the other verses.**

My quickest response is to handwrite “John 3:16,” “Psalm 23” and “Galatians 4:6.”

The app keeps those strokes, but does not interpret them as passage references.

There is a better existing route: I select the cited verse in the reader, and “Add to note” appears even while the drawing is open. It adds Scripture with its reference to the same note. Typed references and text boxes within saved drawings can also contribute to passage mentions.

That is excellent once I discover it. I simply do not discover it before I have already written several references as ink.

**[F32]** Multi-passage notes already exist, but handwritten citations alone do not establish those associations.  
[Views/ReaderView.swift:169; Views/ReaderView.swift:229; App/AppModel.swift:653; App/AppModel.swift:534; App/AppModel.swift:553; Model/StudyActions.swift:93]

**14. I flag a question.**

I write a big “?” beside “What does ‘called’ mean here?” I expect to find that question when I study later.

The Today page can collect open questions, but it looks for typed note-body lines beginning with `?`. It does not interpret my handwritten question mark.

“Unless I remember where I wrote it, this is only a mark on the page.”

**[F33]** Open questions are an existing typed-text convention, not a visible flag I can attach to handwriting during a sermon.  
[Model/Daily.swift:405; Model/Daily.swift:426; Views/TodayView.swift:574]

**15. I switch to the church app for the outline.**

In a narrower Words of Life window, the writing page remains, but Scripture is no longer beside it. I see a “Chapter” button at the top.

Tapping Chapter brings Scripture over the writing page. Done, tapping outside, or tapping the button again returns me to my ink. The canvas stays mounted underneath, preserving its current working state.

That is thoughtful. “Chapter” still sounds like it might navigate somewhere, rather than temporarily reveal the Bible over my notes.

**[F34]** Narrow-window behavior is supported, but the Chapter overlay and adjustable divider need an introduction.  
[Views/DrawingBeside.swift:21; Views/DrawingBeside.swift:88; Views/DrawingBeside.swift:142; Views/DrawingSheet.swift:886; screenshot `ipad/i07-write-by-hand-half-screen.png`]

**16. I paste part of the outline.**

The drawing tools support pasted text as text boxes. I can place the outline on the page and write around it.

After pasting, the app switches to the lasso so I can position the pasted material. That makes sense, but when I resume writing, I have to choose the pen again.

“Why am I selecting things instead of writing?”

**[F35]** Pasting changes the active tool. The placement banner explains the next step, but continuing ink needs an explicit return to the pen.  
[Views/DrawingSheet.swift:727; Views/DrawingSheet.swift:760; Views/DrawingSheet.swift:769; Views/ObjectMenu.swift:463]

**17. I close the cover for a moment.**

“Did that save?”

While the drawing is open, the app writes a local recovery checkpoint after a one-second quiet period following changes. It also checkpoints when the scene becomes inactive or goes into the background.

That is valuable protection. But I do not see a persistent checkpoint timestamp on the page. Write errors in this checkpoint path are ignored, so the existence of that code is not proof that every checkpoint succeeds.

**[F36]** Recovery exists, but its success is not communicated, and the debounce waits for a pause in continuous writing.  
[Views/DrawingSheet.swift:156; Views/DrawingSheet.swift:1011; Model/DrawingRecovery.swift:27]

**18. I wonder whether my Mac can already see this.**

Not yet merely because I have written ink. The unfinished drawing is in a local checkpoint file, not the synced study. If the app stops, it can reopen that drawing on this iPad.

Saved drawings are different: they become study records linked from the saved note.

**[F37]** “Recoverable on this iPad” and “saved into my synced study” are different states, but the writing experience does not make the boundary obvious.  
[Model/DrawingRecovery.swift:17; Model/DrawingRecovery.swift:64; Model/Models.swift:274; App/AppModel.swift:1280]

**19. The sermon ends, and I tap Insert.**

The button says “Insert,” or “Insert drawing” with more room. I think it may just place the drawing into a note that still needs saving.

For an ordinary note without a pending draft or conflicting versions, it actually saves the drawing, puts its reference in the note and saves the note too. The transient message says that the drawing was added and the note saved.

“Good—but I would have been more confident if the button had said what it was keeping.”

**[F38]** Insert is also the normal save-to-study boundary; its label understates that important effect.  
[Views/DrawingSheet.swift:985; App/AppModel.swift:1280; App/AppModel.swift:1290; Views/RootView.swift:55]

**20. I stand in the foyer and try to find what I wrote.**

I open the chapter’s notes, or All notes if I am no longer in Romans. The note is identified by its verse and quote.

I search “Held by God,” the title I wrote at the top of the canvas. That handwriting is not searchable text. Even text-box words in a drawing are not included in the normal All notes word-search body.

The card shows only a small drawing preview. “Which page is mine? I know the shape of my first heading, but I can barely read this.”

I can reopen the note and edit its drawing. There is a way back to it, but finding it by the sermon itself is much harder than finding it by its original verse.

**[F39]** Foyer retrieval depends on remembering the anchor, typing searchable words earlier, or recognizing a small thumbnail. There is no native handwriting recognition/search implementation in the inspected source.  
[Views/NotesPane.swift:359; Views/DrawingPicture.swift:100; App/AppModel.swift:864; App/AppModel.swift:893; Views/NotesPane.swift:483; verified with `rg` across `native/`]

---

#### Person 3: iPad Sunday → Mac Monday → iPad Wednesday — “This is one piece of work”

**1. Sunday, I save my sermon note on the iPad.**

I use the same drawing workflow, add some cited passages through “Add to note,” and tap Insert. This is an ordinary saved note, so its handwriting and note revision are now in the study.

For the rest of this walkthrough, I assume those saved records eventually reach the other device. I am not assuming a particular delivery time.  
[Views/ReaderView.swift:232; App/AppModel.swift:1280; Model/Store.swift:43]

**2. Monday, I open the Mac expecting Sunday’s place.**

“I should be looking at Romans 8 and my sermon.”

Instead, the Mac opens its own last Bible chapter. Bible location, recent chapters and last chapter per book are saved in this device’s preferences. My Sunday writing can sync without bringing Sunday’s reading position along.

**[F40]** Saved study content and Bible continuity have different storage routes. There is no automatic “resume Sunday’s sermon” arrival experience.  
[App/AppModel.swift:74; App/AppModel.swift:82; App/AppModel.swift:313; App/AppModel.swift:355]

**3. I check whether the handwriting arrived.**

Once the note and drawing arrive, the Mac can render the same strokes and text boxes. If the note arrives before its drawing can be read, the card can say “Drawing not here yet.”

“Is it downloading? Should I wait? Is the drawing missing?”

The general sync state lives in the sidebar. A successful CloudKit event can update it to “Synced,” but that is not a per-note confirmation that the other device has received every asset.

**[F41]** Delayed drawing availability has a placeholder, but no specific arrival explanation or trustworthy other-device receipt.  
[Views/DrawingPicture.swift:100; Views/RootView.swift:202; App/AppModel.swift:1842; App/AppModel.swift:1858; App/AppModel.swift:1863]

**4. I search by the sermon name and speaker.**

I choose All notes and search the handwritten title. Nothing in that search interprets the strokes.

If I typed the title in the body on Sunday, I can find it. If I only wrote it on the page, I have to remember the verse or notebook. There is no separate sermon title or speaker to search.

**[F42]** A sermon is not a searchable named object. Its discoverability depends on what I happened to type.  
[Views/NotesPane.swift:209; App/AppModel.swift:893; Model/Models.swift:83]

**5. I try finding it by Galatians 4:6.**

I know I added that passage to the sermon note. In the chapter’s notes, the app can show notes that mention passages elsewhere.

But when I type a passage reference into All notes, the passage-search path tests the note’s original anchor. It does not test the additional passage mentions.

“So the app knows this note mentions Galatians here, but its reference search does not find it?”

**[F43]** Chapter Mentions and All notes’ passage search disagree about which verses belong to a note.  
[App/AppModel.swift:534; App/AppModel.swift:579; Views/NotesPane.swift:86; App/AppModel.swift:886]

**6. I read my handwriting beside Romans 8.**

I find the original note and click it. The reader returns to the anchored words. That connection is useful.

The list thumbnail is limited to 80 points high. In the editor, drawing previews are limited to 240 points. A long page scales down. Tapping the drawing opens its editing surface, which can zoom, but I want to read my handwriting comfortably without entering a drawing-editing task.

**[F44]** The Mac can display and edit iPad handwriting; a large, comfortable reading-only handwriting view is less obvious.  
[App/AppModel.swift:799; Views/DrawingPicture.swift:102; Views/NotesPane.swift:483; Views/NotesPane.swift:488; App/AppModel.swift:1300; Mac/MouseCanvas.swift:199]

**7. I type a cleaner summary.**

I open the same note and add a summary before or after the drawing. The editor represents the drawing as `[✎ drawing N]` in its text. The actual drawing is preserved separately and rendered below.

“I need to leave that marker alone.”

I can keep handwriting and typed explanation together. What I do not get is a natural distinction between “what I caught on Sunday,” “what I concluded on Monday,” and “what we added at small group.”

**[F45]** Mixed notes are supported, but source capture and later interpretation share one body, with drawing markers exposed during editing.  
[App/AppModel.swift:1166; Views/NotesPane.swift:472; Views/NotesPane.swift:483; Views/DrawingPicture.swift:86]

**8. I investigate the things I flagged.**

I read commentary beside Scripture and open word study. When I navigate to another passage, the note retains its original anchor.

There is a return-to-the-note’s-words control when I move away. That helps. But the Bible’s current heading, the note’s anchor and commentary following can all represent different contexts.

“I am looking at John now, but I am still editing my Romans sermon note.”

**[F46]** The app preserves the right note, but the relationships among current passage, note anchor and following research need clearer presentation.  
[Views/NotesPane.swift:445; Views/NotesPane.swift:454; App/AppModel.swift:750; Views/BesideViews.swift:40]

**9. I organize the work.**

I choose a Sermons notebook and add tags. Those organizational records belong to the synced study. I can use them on both devices.

After Monday’s edit, the note card prominently shows Monday’s revision date. “I want to remember this as Sunday’s sermon, not Monday’s editing session.” Written-date filtering can still recover the original creation date, but there is no independent sermon-occurrence date.

**[F47]** Filing syncs, but the note’s visible date does not represent the occasion that produced the note.  
[Model/Models.swift:199; Model/Models.swift:230; Views/NotesPane.swift:369; Views/NotesPane.swift:628; App/AppModel.swift:882]

**10. I worry about editing before the other device catches up.**

If I revise the same note on both devices before their changes meet, the app preserves revision branches. A card can say “Edited on two devices,” and the editor shows the competing versions.

I am glad one device does not silently erase the other’s words. But I need a clearer invitation to keep both sets of useful material or compare them.

**[F48]** Conflict preservation is strong; resolving the preserved versions is a more technical task than writing the note.  
[Model/StudyActions.swift:65; Views/NotesPane.swift:355; Views/NotesPane.swift:598]

**11. Wednesday, I return to the iPad for small group.**

Monday’s saved typed summary, Sunday’s saved ink and the filing can appear together once sync completes.

But the iPad’s Recent list contains its own reading history. Monday’s Mac passage jumps are not there. The iPad also does not automatically return to the exact verse I studied on the Mac.

**[F49]** Recent passages and Bible location are device-local, despite being useful parts of the shared study rhythm.  
[App/AppModel.swift:82; App/AppModel.swift:355]

**12. I discover the difference between a saved note and unfinished work.**

If I leave Monday’s typed summary unsaved, it is kept in that Mac’s preferences for local recovery. Wednesday’s iPad does not receive those unfinished words.

Likewise, an unfinished Sunday drawing checkpoint does not travel to the Mac. The app protects against a local interruption, but I must cross the save boundary to continue elsewhere.

**[F50]** Unfinished typed work is locally recoverable but not shared. Together with unfinished ink, it creates a continuity gap around the moment I naturally switch devices.  
[App/AppModel.swift:1248; App/AppModel.swift:1257; Model/DrawingRecovery.swift:17]

**13. I check my pens and workspace.**

My saved handwriting keeps its colors and stroke widths. That is part of the drawing.

The active pen, favorite pen colors, thickness choices and dark-paper preference are local settings. So are open panels, commentary choices and column dimensions.

I do not necessarily want the Mac’s wide layout copied onto my iPad. But I do want a distinction between “this device’s current view” and a pen set or named study arrangement I deliberately make for future use.

**[F51]** Saved ink appearance syncs; pen presets and current pen choices do not. **[F52]** Local layouts are reasonable, but the app offers no explicit shared named workspace or resume choice for this study.  
[Model/Models.swift:274; Model/DrawingTools.swift:220; Model/DrawingTools.swift:225; Views/DrawingSheet.swift:131; App/AppModel.swift:230; Views/BesideViews.swift:19; Views/BesideViews.swift:21; Views/LibraryViews.swift:21]

**14. I add Wednesday’s handwriting.**

I select words and tap “Write by hand,” expecting to append to my existing sermon note.

That action starts a **new** note on the selection. To add handwriting to my existing note, I need to open that note and use its “Draw” button, or edit an existing drawing.

“Those sound like the same action, but they put my writing in different places.”

**[F53]** “Write by hand” and the editor’s “Draw” have different destinations. The continuation route exists but is easy to miss.  
[App/AppModel.swift:1122; Views/NotesPane.swift:385; Views/NotesPane.swift:492]

**15. I look for my outstanding question and readiness information.**

Today can show typed questions, but my ink question remains something I must remember. Today also replaces the central reader while the right Notes pane can retain the current chapter’s material. “Are these notes for today, or for the chapter I left?”

If commentary or word study is unavailable on the iPad, that is a different delivery route from my notes: reference files arrive through iCloud Drive, are staged and checked, and are installed at the next launch.

**[F54]** Today and the adjacent chapter Notes pane can imply different contexts. **[F55]** Study sync and reference-library delivery are separate, with different readiness and restart behavior.  
[Views/RootView.swift:99; Views/TodayView.swift:574; Model/ReferenceSync.swift:249; Model/ReferenceSync.swift:307; Model/ReferenceSync.swift:379; Views/ReferenceSyncViews.swift:36]

**What I expect to carry across, and what the implementation carries**

| My expectation | What actually carries |
|---|---|
| “My saved writing is there.” | Saved notes, revisions and referenced drawings are study models in the CloudKit container. Drawing data may become readable later than the note. [Model/Models.swift:83; Model/Models.swift:126; Model/Models.swift:274; Model/Store.swift:45] |
| “My highlights and filing are there.” | Marks, notebooks, tags, filing and bookmarks belong to the study schema. [Model/Models.swift:8] |
| “The words and ink look the same.” | Saved drawing strokes, widths, colors, text boxes and paper kind are retained. Dark-paper presentation is a device preference. [Views/DrawingPicture.swift:7; Views/DrawingPicture.swift:21] |
| “My saved filters and marking styles are available.” | Saved filters and style presets are study models; the currently selected research tab and view choices are local. [Model/Models.swift:8; Views/LibraryViews.swift:21] |
| “It opens where I stopped in the Bible.” | Bible chapter, recent chapters and last chapter per book are local preferences. Selection and Back history are window state. [App/AppModel.swift:74; App/AppModel.swift:82; App/AppModel.swift:731] |
| “My book-reading place carries too.” | Book reading places have a synced `ReadingPlace` model, unlike the Bible’s current chapter. [Model/Models.swift:454; `docs/native-plan.md`, decision 47] |
| “Unfinished work is waiting on the other device.” | Typed recovery is in local preferences; unfinished ink recovery is a local checkpoint file. [App/AppModel.swift:1248; Model/DrawingRecovery.swift:17] |
| “My pen favorites carry.” | The current drawing tool configuration is in local preferences. The marks already made with those tools remain in the saved drawing. [Model/DrawingTools.swift:225; Model/DrawingTools.swift:231] |
| “My useful study setup carries.” | Open commentary state, source choices and sizing are local. Each window has its own passage and panels. [App/AppModel.swift:230; Views/BesideViews.swift:21; App/StudyWindows.swift:26] |
| “If my notes sync, commentary is ready too.” | Reference-library files use a separate iCloud Drive delivery process; staged updates install at launch. [Model/ReferenceSync.swift:307; Model/ReferenceSync.swift:379] |

### 2. The big list of suggested ideas

There are **72 ideas** below. They are alternatives and related improvements, not a recommendation to implement all 72 independently.

Effort: **S** = a focused interface change; **M** = a substantial feature using existing infrastructure; **L** = a new content model or substantial ink/continuity work. Impact is stated separately for a newcomer and the owner’s daily use.

For every content-changing idea, use `StudyActions` and expose the action through native `ClaudeOps`. Register new models in the study schema. Give attributes defaults or make them optional; use no unique constraints. Plain UID references fit the current architecture; any actual relationships must be optional with inverses. Preserve revisions and recoverable deletion.

All files listed below are native files under `native/WordsOfLife/`. No web UI or Python-server changes are proposed.

#### First run and learning the app

**1. Scripture readiness screen.** **Device:** both. **Friction:** F20, F55. **Effort:** M. **Impact:** newcomer high; daily medium. **Build:** replace the undifferentiated empty reader with “Scripture is downloading,” “Waiting for your Mac,” or an actionable sync problem, based on actual state. Show whether offline reading is ready. **Files:** `ReaderView.swift`, `AppModel.swift`, `ReferenceSyncViews.swift`, `Store.swift`. Mostly makes existing import and sync behavior understandable.

**2. Teach verse selection once.** **Device:** both. **Friction:** F3, F21. **Effort:** S. **Impact:** newcomer high; daily medium. **Build:** a dismissible hint beside verse numbers: “Click a number to select a verse” on Mac; “Tap a number; hold another to extend” on iPad. Demonstrate with interface highlighting, without creating study data. **Files:** `ReaderView.swift`, `ChapterText.swift`.

**3. Useful empty-note actions.** **Device:** both. **Friction:** F2, F21. **Effort:** S. **Impact:** newcomer high; daily medium. **Build:** put “Note on this chapter,” “Select a verse,” and, on iPad, “Start sermon notes” in the empty Notes pane. Use the chapter’s real source words for chapter notes. The sermon action uses idea 27’s model. **Files:** `NotesPane.swift`, `AppModel.swift`, `DrawingSheet.swift`. Mostly exposes existing routes.

**4. First-use toolbar explanations.** **Device:** both. **Friction:** F1. **Effort:** S. **Impact:** newcomer high; daily low. **Build:** an optional “Show button names” introduction identifying Previous chapter, Next chapter, Read today, Bookmark, Reader options, Commentary and Books. Keep the ordinary toolbar compact afterward. **Files:** `ReaderView.swift`, `RootView.swift`, `StudyCommands.swift`. Discoverability improvement.

**5. A short study walkthrough.** **Device:** both. **Friction:** F2, F9, F12. **Effort:** M. **Impact:** newcomer high; daily low. **Build:** offer “Try one verse”: select it, mark it, create a note, preview a related passage, open commentary. Let the person use their chosen verse; explain when an action writes study content. **Files:** `ReaderView.swift`, `NotesPane.swift`, `StudyPanels.swift`, `LibraryViews.swift`. Primarily teaches existing features.

**6. Optional note title.** **Device:** both. **Friction:** F6, F42. **Effort:** M. **Impact:** newcomer medium; daily high. **Build:** a small “Title, optional” field above the anchor, with title-first note cards and search. **Model:** add defaulted, encrypted `Note.title`; retain untitled notes unchanged. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `AppModel.swift`, `NotesPane.swift`.

**7. Make tag entry explicit.** **Device:** both. **Friction:** F7. **Effort:** S. **Impact:** newcomer medium; daily medium. **Build:** show an Add button beside the tag field, submit on Return, and turn committed tags into removable chips immediately. Explain comma-separated entry where supported. **Files:** `NotesPane.swift`. Makes existing tagging findable and predictable.

**8. Replace outdated iCloud wording.** **Device:** iPad. **Friction:** F20. **Effort:** S. **Impact:** newcomer high; daily low. **Build:** replace “Once iCloud sync is on” with wording tied to real state: “Your Mac sends Scripture through iCloud. It has not arrived yet.” Keep manual folder import as an explained secondary option. **Files:** `ReaderView.swift`, `AppModel.swift`, `ReferenceSyncViews.swift`.

#### iPad: handwriting during a sermon

**9. A Sermon button in the main toolbar.** **Device:** both, especially iPad. **Friction:** F21, F22. **Effort:** L, shared with idea 27. **Impact:** newcomer high; daily high. **Build:** “Sermon” opens a blank capture page titled with today’s date and optional Title / Speaker / Passage fields. Start writing before choosing a verse. **Model:** `SermonSession` and `SermonEntry`, rather than a fabricated empty Scripture anchor. **Files:** `ReaderView.swift`, `DrawingSheet.swift`, `AppModel.swift`, `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`.

**10. A simple sermon toolbar.** **Device:** iPad. **Friction:** F24. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** offer a capture layout with Pen, Highlighter, Eraser, Undo, Passage and Question. Keep advanced drawing tools under More and allow the full toolbar to return immediately. **Files:** `DrawingSheet.swift`, `DrawingTools.swift`, `CanvasTools.swift`. Reuses existing drawing tools.

**11. Teach Pencil and finger behavior on the page.** **Device:** iPad. **Friction:** F24. **Effort:** S. **Impact:** newcomer high; daily medium. **Build:** after first Pencil detection, show a brief page-level message: “Pencil writes. Fingers scroll.” Include an accessible help action that remains available when the footer has no room. **Files:** `PencilCanvas.swift`, `DrawingSheet.swift`. Existing behavior, better explanation.

**12. Persistent saving status while writing.** **Device:** both. **Friction:** F36, F37, F38. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** display separate states such as “Recovery copy kept on this iPad” and “Saved to your study.” Show the last successful save time and keep failures visible. Do not label a local checkpoint “Synced.” **Files:** `DrawingSheet.swift`, `DrawingRecovery.swift`, `AppModel.swift`.

**13. Save and continue writing.** **Device:** both. **Friction:** F36, F38. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** add “Save now” that commits the current drawing and note while leaving the canvas open. Track a new base so later saves preserve immutable drawing revisions. **Files:** `DrawingSheet.swift`, `AppModel.swift`, `StudyActions.swift`. Uses the existing saved study models.

**14. Bound the checkpoint interval.** **Device:** both. **Friction:** F36. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** retain quiet-period saving, but also checkpoint at a bounded interval during continuous writing. Report failure, retry appropriately, and retain the previous valid checkpoint. Keep immediate background saving. **Files:** `DrawingSheet.swift`, `DrawingRecovery.swift`, `PencilCanvas.swift`, `MouseCanvas.swift`.

**15. Explain that the page grows.** **Device:** both. **Friction:** F27. **Effort:** S. **Impact:** newcomer medium; daily medium. **Build:** near the page’s lower edge, briefly show “Keep writing—the page grows.” Label the four extra-room actions as adding space, not moving the view. **Files:** `DrawingSheet.swift`, `PencilCanvas.swift`, `MouseCanvas.swift`. Page growth already exists.

**16. Navigate a long sermon page.** **Device:** both. **Friction:** F27, F44. **Effort:** M. **Impact:** newcomer medium; daily high. **Build:** a collapsible page overview showing the current region, with “Back to top” and “Return to latest writing.” Named section jumps should use synced sermon entries; ordinary scroll state may stay local. **Files:** `DrawingSheet.swift`, `CanvasTools.swift`, `MouseCanvas.swift`, `DrawingPicture.swift`.

**17. Make Zoom Window visible.** **Device:** iPad. **Friction:** F28. **Effort:** S. **Impact:** newcomer medium; daily high. **Build:** a labeled “Writing zoom” button in the simple sermon toolbar, with a one-time demonstration of the magnified strip and next-line control. **Files:** `DrawingSheet.swift`, `CanvasTools.swift`. Makes an existing feature findable.

**18. Optional automatic writing-strip advance.** **Device:** iPad. **Friction:** F28. **Effort:** M. **Impact:** newcomer medium; daily high. **Build:** allow the Zoom Window to advance when writing reaches a marked edge, with an easy manual override and visible next-line destination. Test carefully with real handwriting. **Files:** `CanvasTools.swift`, `PencilCanvas.swift`, `DrawingSheet.swift`.

**19. A passage field that stays available during writing.** **Device:** iPad. **Friction:** F29, F30. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** “Go to verse” in the writing header, using the existing reference parser. Submit a full reference directly without reopening the book grid; keep the canvas and current writing position mounted. **Files:** `DrawingSheet.swift`, `DrawingBeside.swift`, `PassagePicker.swift`, `AppModel.swift`.

**20. This sermon’s passage strip.** **Device:** both. **Friction:** F29, F31, F32. **Effort:** M after idea 27. **Impact:** newcomer high; daily high. **Build:** show chips for the main passage and cited passages in order. One tap opens a cited passage; “Main passage” returns home. **Model:** ordered `SermonPassage` records from idea 29. **Files:** `DrawingSheet.swift`, `ReaderView.swift`, `AppModel.swift`, `Models.swift`.

**21. Add a citation without inserting a long quotation.** **Device:** both. **Friction:** F32. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** beside existing “Add to note,” offer “Add reference only.” In a sermon, save a passage chip without disrupting the handwritten page with a large text block. **Model:** use `SermonPassage`; ordinary notes can use explicit note-passage associations. **Files:** `ReaderView.swift`, `PassagePeek.swift`, `AppModel.swift`, `StudyActions.swift`, `ClaudeOps.swift`.

**22. A Question button for handwriting.** **Device:** both. **Friction:** F33. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** tap Question, then mark a spot or selected ink region. Allow an optional typed label later. **Model:** defaulted `QuestionFlag` fields linking note/session, drawing and region; optional answered date. **Files:** `DrawingSheet.swift`, `ObjectMenu.swift`, `TodayView.swift`, `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`.

**23. Pencil circles and arrows attached to Scripture.** **Device:** both, creation especially iPad. **Friction:** F26. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** an explicit Scripture-ink mode with a safe scroll/write distinction. Reposition ink against source-word anchors when text size changes. **Model:** synced `ScriptureInk` with source anchor and drawing data; preserve edits and recoverable removal. **Files:** `ChapterText.swift`, `ReaderView.swift`, `PencilCanvas.swift`, `MouseCanvas.swift`, `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`.

**24. A quick dim-room paper switch.** **Device:** iPad. **Friction:** F25. **Effort:** S. **Impact:** newcomer high; daily high. **Build:** expose “Dim paper” in the capture toolbar when the system appearance is dark. Explain that it changes this device’s presentation, not the saved ink colors. **Files:** `DrawingSheet.swift`, `DrawingPicture.swift`, `DrawingTools.swift`. Existing capability.

**25. Collapse typed words while writing.** **Device:** iPad. **Friction:** F24. **Effort:** S. **Impact:** newcomer medium; daily high. **Build:** replace the always-open typed area with a one-line heading and “Typed words” disclosure while capturing ink. Expand when tapped or when text entry begins. **Files:** `DrawingSheet.swift`. Keeps the existing mixed-note functionality.

**26. Teach the divider and Bible overlay.** **Device:** iPad. **Friction:** F34. **Effort:** S. **Impact:** newcomer high; daily medium. **Build:** briefly label the divider “Drag for more writing room.” In narrow windows, label the overlay action “Show Bible,” then “Back to writing.” **Files:** `DrawingBeside.swift`, `DrawingSheet.swift`. Makes existing responsive behavior understandable.

#### Sermon notes as a kind of note

**27. Give sermons a synced identity.** **Device:** both. **Friction:** F22, F42, F47. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** a sermon page with Title, Speaker, Date and Main passage. **Models:** `SermonSession` plus `SermonEntry`; defaulted strings/UIDs, optional dates and passage association. Existing anchored notes can optionally reference a session. Preserve Note’s source validation. **Files:** `Models.swift`, `Store.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `AppModel.swift`, `NotesPane.swift`.

**28. A usable sermon outline.** **Device:** both. **Friction:** F22, F27, F45. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** optional numbered main-point sections, each accepting ink and typed words. Reorder sections without rewriting their content. **Model:** ordered `SermonEntry` records with defaulted kind and position fields. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `DrawingSheet.swift`, `NotesPane.swift`.

**29. Store cited passages explicitly.** **Device:** both. **Friction:** F32, F43. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** a “Passages cited” list that is searchable, ordered and usable from any device. **Model:** `SermonPassage` or shared `NotePassage` with defaulted reference fields, owner UID and order. Keep parsed text mentions as an additional route. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `AppModel.swift`, `NotesPane.swift`, `DrawingSheet.swift`.

**30. A Sermons shelf for my own work.** **Device:** both. **Friction:** F39, F42. **Effort:** M after idea 27. **Impact:** newcomer high; daily high. **Build:** a sidebar item listing recent sermon sessions by title, speaker, date and passage, with a handwriting thumbnail. Distinguish this from reference-library sermons. **Files:** `RootView.swift`, `OrganizeViews.swift`, `NotesPane.swift`, `AppModel.swift`.

**31. Reusable sermon templates.** **Device:** both. **Friction:** F22, F33, F45. **Effort:** L. **Impact:** newcomer medium; daily high. **Build:** “Blank,” “Outline,” and “Points / Questions / Application” capture templates. **Model:** synced `NoteTemplate` for templates the owner creates or edits; built-in templates remain reference configuration. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `DrawingSheet.swift`, `NotesPane.swift`.

**32. Attach the church outline.** **Device:** both. **Friction:** F35, F45. **Effort:** L. **Impact:** newcomer medium; daily high. **Build:** “Attach outline” accepts a file or pasted outline, shows it beside capture, and keeps the original with the sermon. **Model:** synced `SermonAttachment` with defaulted metadata and optional/external asset data. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `DrawingSheet.swift`, `NotesPane.swift`.

**33. Record the speaker’s translation.** **Device:** both. **Friction:** F23. **Effort:** M. **Impact:** newcomer medium; daily medium. **Build:** an optional sermon field “Speaker reads…” and a comparison shortcut when that source is available. **Model:** defaulted translation-label metadata on `SermonSession`. Keep NASB95 as the study text; never fill Scripture from this label. **Files:** `Models.swift`, `DrawingSheet.swift`, `LibraryViews.swift`, `ReaderView.swift`.

**34. A sermon’s questions and follow-ups.** **Device:** both. **Friction:** F33, F45. **Effort:** M after idea 22. **Impact:** newcomer high; daily high. **Build:** a Questions section on the sermon page, showing typed questions and explicit ink flags. Opening one reveals its original location; “Answered” retains the question and its answer history. **Files:** `NotesPane.swift`, `TodayView.swift`, `DrawingPicture.swift`, `AppModel.swift`, `StudyActions.swift`.

**35. Keep capture, summary and discussion together.** **Device:** both. **Friction:** F45, F53. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** three sections on a sermon page: “Sermon capture,” “My study,” and “Discussion.” Add dated entries without replacing Sunday’s ink. **Model:** `SermonEntry.kind` and timestamp, with revision-preserving content. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `NotesPane.swift`, `DrawingSheet.swift`.

#### Mac: studying a passage

**36. A visible study strip for selected verses.** **Device:** both, especially Mac. **Friction:** F2, F9, F12. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** place Notes / Commentary / Greek / Cross-references near the top of the selected-verse pane. Preserve the current sections underneath, but jump directly to the requested tool. **Files:** `NotesPane.swift`, `StudyPanels.swift`, `LibraryViews.swift`. Existing features, clearer entrance.

**37. Explain commentary choices.** **Device:** both. **Friction:** F9, F11. **Effort:** M. **Impact:** newcomer high; daily medium. **Build:** the source picker shows full title, author, category and whether it covers this verse or only the chapter overview. Retain short names where space is tight. **Files:** `BesideViews.swift`, `LibraryViews.swift`, `OpenLibrary.swift`. Primarily improves existing selection.

**38. Choose the second commentary before adding it.** **Device:** both. **Friction:** F11. **Effort:** S. **Impact:** newcomer medium; daily high. **Build:** the Compare button opens a small source chooser with coverage information instead of adding the next source immediately. Remember the choice per device. **Files:** `BesideViews.swift`, `AppModel.swift`.

**39. Start word study with a readable overview.** **Device:** both. **Friction:** F13. **Effort:** M. **Impact:** newcomer high; daily medium. **Build:** show the word, transliteration, sourced short gloss and passage context first. Put morphology, domain codes and occurrence statistics in clearly labeled expandable sections. Do not generate a contextual definition. **Files:** `StudyPanels.swift`, `LibraryViews.swift`, `ReferenceData.swift`.

**40. Help connect an English selection to the Greek list.** **Device:** both. **Friction:** F12. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** “Words in this verse” opens the existing chips near the selection and identifies possible gloss matches. Clearly state when the data does not establish a one-to-one NASB alignment; never present a guessed mapping as certain. **Files:** `ReaderView.swift`, `StudyPanels.swift`, `ReferenceData.swift`.

**41. Render dictionary reference markup.** **Device:** both. **Friction:** F14. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** format recognized dictionary links and Scripture-reference tokens into readable text/actions. Preserve unknown material with a restrained fallback and access to the original. **Files:** `LibraryViews.swift`, `OpenLibrary.swift`; a new native reference-markup formatter.

**42. Add research excerpts with their source.** **Device:** both. **Friction:** F17. **Effort:** M. **Impact:** newcomer medium; daily high. **Build:** “Add quotation to open note” carries the selected excerpt, work title, author and section/reference. Save through the normal note revision path; let the user review the insertion. **Files:** `LibraryViews.swift`, `StudyPanels.swift`, `BesideViews.swift`, `AppModel.swift`, `StudyActions.swift`, `ClaudeOps.swift`.

**43. A large handwriting reader beside Scripture.** **Device:** both, especially Mac. **Friction:** F44. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** “Read handwriting” opens a zoomable, pannable viewing pane with an explicit Edit button. Let it sit beside the passage and typed summary without entering drawing mode. **Files:** `DrawingPicture.swift`, `NotesPane.swift`, `RootView.swift`, `StudyWindows.swift`.

**44. A formatted typing mode.** **Device:** both. **Friction:** F5, F45. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** allow ordinary bold/italic/highlight editing with formatted text visible while typing, alongside an optional source mode. Keep the existing body representation compatible and protect embedded drawing references. **Files:** `NotesPane.swift`, `DrawingPicture.swift`, `AppModel.swift`.

#### Moving between Mac and iPad

**45. Put unfinished work in the synced study.** **Device:** both. **Friction:** F37, F50. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** resumable typed and ink work should be saved continuously as explicit unfinished content, while retaining local checkpoints as a recovery backstop. **Model:** `WorkInProgress` or unfinished `SermonEntry` with revision/base information and drawing references; preserve concurrent branches. **Files:** `Models.swift`, `Store.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `AppModel.swift`, `DrawingRecovery.swift`, `DrawingSheet.swift`.

**46. Sync meaningful Bible reading places.** **Device:** both. **Friction:** F40, F49. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** record the last meaningful verse position and offer continuation on another device. **Model:** defaulted `BibleReadingPlace` fields for resource, book, chapter, verse, source-aware position and timestamp. Do not force a device to jump while it is in use. **Files:** `Models.swift`, `StudyActions.swift`, `AppModel.swift`, `ChapterText.swift`, `ReaderView.swift`.

**47. Shared recent passages, with device context.** **Device:** both. **Friction:** F49. **Effort:** L. **Impact:** newcomer medium; daily high. **Build:** Recent can show “On this iPad” and “Across my devices.” **Model:** synced `PassageVisit` records with defaulted passage/device fields and visit time; deduplicate repeated visits sensibly. **Files:** `Models.swift`, `StudyActions.swift`, `AppModel.swift`, `PassagePicker.swift`, `RootView.swift`.

**48. A gentle resume card.** **Device:** both. **Friction:** F40, F52. **Effort:** M after ideas 27/46. **Impact:** newcomer high; daily high. **Build:** “Continue Sunday’s ‘Held by God’ from iPad” opens the relevant sermon and passage. Offer “Keep this device’s place” beside it. Use synced content references, not copied window geometry. **Files:** `RootView.swift`, `TodayView.swift`, `AppModel.swift`, `StudyWindows.swift`.

**49. Honest sync and asset status.** **Device:** both. **Friction:** F41. **Effort:** M, L for device receipts. **Impact:** newcomer high; daily high. **Build:** distinguish “Saved on this device,” study-wide upload status and “Drawing still arriving.” Never infer Mac receipt from a generic successful event. **Model:** add synced device acknowledgments only if the UI promises actual other-device receipt. **Files:** `ReferenceSyncViews.swift`, `DrawingPicture.swift`, `AppModel.swift`, `Models.swift`, `StudyActions.swift`.

**50. Check church readiness before Sunday.** **Device:** both. **Friction:** F20, F23, F55. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** a readiness page reports Scripture available offline, study sync state and commentary/word-study files available. Explain “Update ready—reopen to install” when appropriate. **Files:** `ReferenceSyncViews.swift`, `ReferenceSync.swift`, `RootView.swift`, `AppModel.swift`. Uses existing delivery information.

**51. Share named pen sets.** **Device:** both. **Friction:** F51. **Effort:** L. **Impact:** newcomer medium; daily medium. **Build:** let the owner save “Sermon pens” or “Study colors” and choose that set on another device. **Model:** synced `PenPreset`/`PenSet`; current active tool and pressure behavior remain device-local. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `DrawingTools.swift`, `DrawingSheet.swift`.

**52. Shared named study arrangements.** **Device:** both. **Friction:** F52. **Effort:** L. **Impact:** newcomer medium; daily medium. **Build:** “Save study arrangement” records chosen resources and content references; each device adapts presentation to its screen. **Model:** `WorkspacePreset` with defaulted configuration fields. Current panel widths and temporary open/closed state may remain local. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `RootView.swift`, `BesideViews.swift`, `AppModel.swift`.

#### Finding things later

**53. Search sermons by title, speaker and date.** **Device:** both. **Friction:** F39, F42. **Effort:** M after idea 27. **Impact:** newcomer high; daily high. **Build:** search the sermon shelf and All notes using sermon metadata, with results grouped under the session. Include its main and cited passages. **Files:** `NotesPane.swift`, `OrganizeViews.swift`, `AppModel.swift`; the sermon models from idea 27.

**54. Include passage mentions in reference search.** **Device:** both. **Friction:** F43. **Effort:** M. **Impact:** newcomer high; daily high. **Build:** searching Galatians 4:6 finds both anchored notes and notes mentioning it. Label results “Anchored here” or “Cites this passage”; offer an anchor-only filter. **Files:** `AppModel.swift`, `NotesPane.swift`, `NoteMentions.swift`. Extends existing mention information.

**55. Search text boxes inside drawings.** **Device:** both. **Friction:** F39, F42. **Effort:** M. **Impact:** newcomer medium; daily high. **Build:** include saved drawing text-box words in All notes text search, identifying the matched drawing. Reuse existing text extraction instead of treating drawing placeholders as the whole searchable body. **Files:** `AppModel.swift`, `StudyActions.swift`, `NotesPane.swift`, `DrawingPicture.swift`.

**56. Search handwriting with reviewable recognition.** **Device:** both. **Friction:** F39, F42. **Effort:** L. **Impact:** newcomer high; daily high. **Build:** optional on-device handwriting recognition supplies searchable text, with correction and an obvious “recognized text” label. **Model:** synced `DrawingTranscript` linked to immutable drawing UID, with recognized/corrected text and revision history. Preserve the ink unchanged; never use recognition to fill Scripture. **Files:** `Models.swift`, `StudyActions.swift`, `ClaudeOps.swift`, `DrawingPicture.swift`, `NotesPane.swift`, `AppModel.swift`; a native recognition component.

**57. Recognizable handwriting cards.** **Device:** both. **Friction:** F39, F44. **Effort:** S. **Impact:** newcomer high; daily medium. **Build:** allow larger previews and show the top written region rather than shrinking the entire long page to an unreadable thumbnail. Keep verse, title and date visible. **Files:** `DrawingPicture.swift`, `NotesPane.swift`.

**58. Filter typed, handwritten and mixed notes.** **Device:** both. **Friction:** F39. **Effort:** M. **Impact:** newcomer medium; daily high. **Build:** content-type filter chips in All notes, derived from saved body/drawing content. Combine them with existing notebook, tag, book and date filters. **Files:** `NotesPane.swift`, `AppModel.swift`, `OrganizeViews.swift`. No new content model is necessary.

**59. Show occasion, written and edited dates distinctly.** **Device:** both. **Friction:** F19, F47. **Effort:** M. **Impact:** newcomer medium; daily high. **Build:** sermon cards show the sermon date first; ordinary notes can show “Written … · Edited …”. Make date-filter meaning visible before applying it. **Model:** sermon occurrence date comes from `SermonSession`; existing note dates remain intact. **Files:** `NotesPane.swift`, `AppModel.swift`, `Models.swift`.

**60. A visual question index.** **Device:** both. **Friction:** F33, F45. **Effort:** M after idea 22. **Impact:** newcomer high; daily high. **Build:** Today and the sermon page show question text or an ink-region thumbnail, with Open, Answer and Mark answered actions. Retain the original question and answer context. **Files:** `TodayView.swift`, `NotesPane.swift`, `DrawingPicture.swift`, `AppModel.swift`, `StudyActions.swift`.

#### Navigation and getting lost

**61. Separate history Back from chapter navigation.** **Device:** both. **Friction:** F15. **Effort:** S. **Impact:** newcomer high; daily high. **Build:** visibly label history “Back to Romans 8:28”; group previous/next chapter separately and supply names on touch devices. Keep existing menu commands. **Files:** `ReaderView.swift`, `StudyCommands.swift`.

**62. Make Go honor the typed reference.** **Device:** both. **Friction:** F30. **Effort:** S. **Impact:** newcomer high; daily high. **Build:** make Go use the same parsed action as Return. If a chapter-only action is still desirable, label it “Open chapter” separately. **Files:** `PassagePicker.swift`.

**63. Show reading context and writing context together.** **Device:** both. **Friction:** F31, F46. **Effort:** S. **Impact:** newcomer high; daily high. **Build:** “Reading: John 3:16” and “Writing in: Sunday sermon · Romans 8” appear together while navigation differs from the note anchor. Provide one-click return to the anchor. **Files:** `DrawingSheet.swift`, `NotesPane.swift`, `ReaderView.swift`, `AppModel.swift`. Existing state, clearer presentation.

**64. Keep a Main passage return action.** **Device:** both. **Friction:** F29, F31. **Effort:** M after idea 27. **Impact:** newcomer high; daily high. **Build:** the sermon’s original/main passage remains a persistent return chip, independent of temporary navigation history. Save the main-passage association in the session. **Files:** `DrawingSheet.swift`, `ReaderView.swift`, `AppModel.swift`; `SermonSession`.

**65. Restore the reading spot on Back.** **Device:** both. **Friction:** F16. **Effort:** M. **Impact:** newcomer medium; daily high. **Build:** preserve a source-aware top visible verse and within-verse position with each history entry, restoring it after a jump. This temporary Back-stack view state can stay local. **Files:** `AppModel.swift`, `ChapterText.swift`, `ReaderView.swift`.

**66. Use one passage-jump history path.** **Device:** both. **Friction:** F16. **Effort:** S. **Impact:** newcomer medium; daily high. **Build:** route sidebar passage selections through the same navigation action as picker/search/reference jumps. Define chapter-stepping history separately so Back behaves consistently. **Files:** `RootView.swift`, `AppModel.swift`, `ReaderView.swift`.

**67. Give Today’s side pane a clear context.** **Device:** both. **Friction:** F54. **Effort:** M. **Impact:** newcomer medium; daily medium. **Build:** when Today is open, show “Recent study / Questions / Sermons” or explicitly label the adjacent notes with their retained passage. Offer a direct return to that passage. **Files:** `RootView.swift`, `TodayView.swift`, `NotesPane.swift`.

#### Wording, icons and small polish

**68. Name the drawing save boundary.** **Device:** both. **Friction:** F38. **Effort:** S. **Impact:** newcomer high; daily high. **Build:** replace Insert with “Save drawing” or “Save and close.” For drafts/conflicts that still need a separate decision, say so explicitly and keep that decision visible. **Files:** `DrawingSheet.swift`, `AppModel.swift`. Clarifies existing save behavior.

**69. Label the two iPad pens.** **Device:** iPad. **Friction:** F24. **Effort:** S. **Impact:** newcomer medium; daily medium. **Build:** provide short “Fountain” and “Ballpoint” names on first use and in an accessible tool chooser, with “pressure varies width” versus “steady width.” **Files:** `DrawingSheet.swift`, `DrawingTools.swift`. Existing tools.

**70. Say Saved filters.** **Device:** both. **Friction:** F18. **Effort:** S. **Impact:** newcomer medium; daily low. **Build:** rename the generic Saved menu to “Saved filters,” and show the active filter name with a clear reset action. **Files:** `NotesPane.swift`, `OrganizeViews.swift`. Existing functionality.

**71. Distinguish the three book-shaped controls.** **Device:** both. **Friction:** F1, F9. **Effort:** S. **Impact:** newcomer high; daily medium. **Build:** visible or optionally expanded labels “Reader options,” “Commentary,” and “Books.” Use consistent wording in toolbar, menu and accessibility labels. **Files:** `ReaderView.swift`, `StudyCommands.swift`, `BesideViews.swift`, `LibraryViews.swift`.

**72. Continue writing after paste placement.** **Device:** both. **Friction:** F35. **Effort:** S. **Impact:** newcomer high; daily high. **Build:** the paste banner gets a “Continue writing” button that commits placement and restores the previous writing tool. Keep lasso available for people who want further adjustment. **Files:** `DrawingSheet.swift`, `CanvasTools.swift`, `MouseCanvas.swift`, `ObjectMenu.swift`.

### 3. Top 15

1. **Sermon button plus synced sermon identity — ideas 9/27.** Gives Sunday’s capture a clear beginning, name and destination on every device.
2. **Synced unfinished work — idea 45.** Removes the largest gap between “I wrote it” and “I can continue on my Mac.”
3. **Persistent saving status — idea 12.** Answers “Did that save?” throughout the sermon, without confusing local recovery with sync.
4. **Always-available passage entry — idea 19.** Helps keep up with spoken jumps while leaving the drawing untouched.
5. **Explicit cited passages — idea 29.** Makes a sermon genuinely available by all its passages.
6. **Capture, study and discussion sections — idea 35.** Supports the actual Sunday → Monday → Wednesday rhythm while preserving the original.
7. **Large handwriting reader — idea 43.** Makes the Mac a useful place to study what was written on the iPad.
8. **Search includes passage mentions — idea 54.** Fixes a concrete inconsistency in existing retrieval.
9. **Search sermons by metadata — idea 53.** Lets the person find “Sunday’s sermon” without remembering its first anchor.
10. **Question flags on ink — idea 22.** Carries questions from listening into deliberate study without requiring typing at church.
11. **Scripture ink annotations — idea 23.** Meets the natural Pencil expectation of circling and drawing arrows on the passage.
12. **Meaningful Bible reading continuity — idea 46.** Makes switching devices feel like continuing the same study.
13. **Honest sync and drawing-arrival status — idea 49.** Separates a delivery delay from apparent data loss.
14. **Visible verse study strip — idea 36.** Makes commentary, Greek and cross-references easy to reach on Monday.
15. **Quick dim-room paper — idea 24.** A small change with immediate value during Sunday capture.

### 4. What already worked

- **The Scripture presentation is calm and readable.** Keep its typography, restrained color and clear passage heading.
- **Exact-word anchoring reassures the note taker.** The selected quote and reference explain where a note belongs.
- **The passage picker accepts familiar abbreviations.** Its grids, Contents, Recent, Bookmarks and legends support deliberate navigation.
- **Highlights save without a separate ceremony.** Keep quick colors, repeat-style behavior and highlight undo.
- **Cross-reference previews prevent unnecessary navigation.** Open, Copy, Add to note and new-window options are useful.
- **Commentary beside Scripture supports serious study.** Following, resizing, source choice and comparison are already valuable.
- **The iPad can keep handwriting open while Scripture changes.** Preserve that mounted-canvas behavior.
- **Add to note works during handwriting.** This is a particularly good existing foundation for multi-passage sermons.
- **The canvas grows and offers substantial editing tools.** Lasso inclusion filters, resizing/rotation, text boxes, paper options and Zoom Window already exist; they should not be proposed as missing.
- **Narrow-window Scripture overlays are thoughtful.** They preserve the canvas instead of forcing a save-and-reopen cycle.
- **Local recovery protects unfinished work.** Strengthen its communication and continuity rather than discarding it.
- **Drawing insertion normally saves the ordinary note too.** Keep that helpful behavior and clarify the label.
- **Typed words and handwriting can live in one note.** Build the sermon workflow around that capability.
- **Notes, drawings and filing use a shared study model.** The underlying foundation supports the intended device rhythm.
- **Revision branches and recoverable note deletion protect work.** Keep history, conflict preservation and Trash restoration. [Views/NotesPane.swift:565; Views/NotesPane.swift:598; Views/RootView.swift:320]

### 5. Checks I couldn’t make

1. **Real Pencil feel.** Pressure, latency, palm rejection, finger/Pencil switching, double-tap and sustained writing comfort require a physical iPad. Simulator strokes and screenshots cannot establish these.
2. **Real interruption survival.** Check continuous writing followed by cover closure, sleep, switching to the church app, app termination and reopening. The recovery paths exist; their real-device reliability was not exercised.
3. **Live CloudKit delivery and conflicts.** I did not verify upload/import timing, drawing-asset arrival, offline edits meeting later, or what the installed devices currently hold.
4. **Real first-run readiness.** The scratch screenshot establishes its empty state, not the owner’s account status. Current targets enable sync; the old empty-state sentence should not be read as proof that sync is off.
5. **Reference-library delivery end to end.** Staging, validation and next-launch installation are implemented, but actual iCloud Drive download timing was not tested.
6. **Mac controls omitted by rendering.** Toolbar, menu placement, hover help, popovers, sheets and canvas interaction were checked from source, not a live Mac window. Blank render areas and unsupported-symbol placeholders were excluded from findings.
7. **Physical split-window and keyboard behavior.** The supplied layouts demonstrate responsive rendering. They do not prove actual window resizing, touch accuracy, focus behavior or keyboard ergonomics.
8. **Dim-room appearance and contrast.** Dark screenshots and paper options exist, but comfort and readability at church brightness need a physical-device check.
9. **Screenshot-to-checkout version parity.** The index identifies screenshot build `62b6c01`. Source can explain newer behavior that those images do not show; I did not rebuild either platform.
