import SwiftUI

/// The menu bar's Go, Study and View menus, on the Mac and in iPadOS's menu bar (and the list a
/// held ⌘ shows on an iPad keyboard). The keyboard shortcuts used to sit on the sidebar's and the
/// reader's own buttons, so on the iPad they worked only while those were on screen: the sidebar
/// is hidden in portrait and in Split View (Codex's iPad review, 2026-10-06).
///
/// ⌘Z (a highlight change) and H (the last style again) are not here: they belong to the reader's
/// text while it has the keyboard (ChapterText), so the drawing box's own ⌘Z, the note editor's
/// and a text field's keep theirs.
struct StudyCommands: Commands {
    /// The first window's model, when no window is in front.
    let first: AppModel
    /// The window in front's model: each window has its own passage, note and panels.
    @FocusedValue(\.studyModel) private var focused: AppModel?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var multipleWindows
    @AppStorage(Labs.askMyNotesKey, store: AppModel.viewDefaults) private var askMyNotes = false
    /// Reader options' glosses beside the verses (cross references, a commentary's line): View's
    /// switch for them (lane Write on the Bible), the same setting.
    @AppStorage("marginGlosses", store: AppModel.viewDefaults) private var marginGlosses = true
    /// Lock to the Text (lane side-margins): the same setting as the reader's ⋯ and Reader options'.
    @AppStorage(MarginLane.lockKey, store: AppModel.viewDefaults) private var lockedToText = false
    @AppStorage(MarginLane.key, store: AppModel.viewDefaults) private var writingMargin = MarginLane.note.rawValue
    private var model: AppModel { focused ?? first }

    var body: some Commands {
        CommandMenu("Go") {
            Button("Go to Passage…") { model.pickPassage(fromKeyboard: true) }
                .keyboardShortcut("k", modifiers: .command)  // as the web app's go-to box
            Button("Today") { model.showToday() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Memory") { model.showMemory() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Prayer") { model.showPrayer() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Button(model.backStack.last.map { "Back to \($0.label)" } ?? "Back") { model.goBack() }
                .disabled(model.backStack.isEmpty)
            // Where Back left (lane reader-nav, W1-26). No key yet (decision D9: ⌘[ ⌘] stay the
            // chapters'; ⌘W the window's).
            Button(model.forwardStack.last.map { "Forward to \($0.label)" } ?? "Forward") { model.goForward() }
                .disabled(model.forwardStack.isEmpty)
            Divider()
            // With a book showing in the reader, its pages.
            if let book = model.currentBook, !model.showingToday && !model.showingPrayer && !model.showingMemory {
                Button("Previous Page") { if let p = book.page?.previous { book.go(to: p) } }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(book.page?.previous == nil)
                Button("Next Page") { if let p = book.page?.next { book.go(to: p) } }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(book.page?.next == nil)
                Button("Back in the Book") { book.goBack() }
                    .disabled(book.back.isEmpty)
            } else {
                Button("Previous Chapter") { model.goChapter(-1) }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(model.chapter == nil)
                Button("Next Chapter") { model.goChapter(1) }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(model.chapter == nil)
            }
            Button("Previous Book") { model.goBook(-1) }
                .keyboardShortcut("[", modifiers: [.command, .option])
            Button("Next Book") { model.goBook(1) }
                .keyboardShortcut("]", modifiers: [.command, .option])
            // The page through every Bible that has the chapter, keeping the verse (BibleSwitcher.swift).
            Button("Previous Bible") { model.stepBible(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(model.chapter == nil || model.surface != nil)
            Button("Next Bible") { model.stepBible(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(model.chapter == nil || model.surface != nil)
            // A commentary tab steps to another commentary at the same verse (decision 115, beside
            // decision 100's Previous/Next Bible); no keys until he asks for them.
            Button("Previous Commentary") { model.stepCommentary(-1) }
                .disabled(!model.canStepCommentary)
            Button("Next Commentary") { model.stepCommentary(1) }
                .disabled(!model.canStepCommentary)
            Divider()
            Button("The Bible") { model.showBible() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(model.bibleOnScreen && model.tiles.activeFront.map(Tiles.Tab.isBible) == true)
            ForEach(Array(model.openBooks.prefix(9).enumerated()), id: \.element.id) { i, session in
                Button(session.info?.title ?? session.book.id) { model.select(.book(session.book)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
            // The active tile's tabs (decision 118): ⌃⌘] and ⌃⌘[ (⇧⌘] and ⇧⌘[ were the column's, the
            // iPhone's only since lane Every tab, E3). ⌘W is the window's Close, so a tab closes with
            // ⌃W: the active tile's front tab (decision 99 amended).
            Button("Next Tab") { model.stepTab(1) }
                .keyboardShortcut("]", modifiers: [.command, .control])
                .disabled((model.tiles.activeTile?.tabs.count ?? 0) < 2)
            Button("Previous Tab") { model.stepTab(-1) }
                .keyboardShortcut("[", modifiers: [.command, .control])
                .disabled((model.tiles.activeTile?.tabs.count ?? 0) < 2)
            Button("Close Tab") { if let front = model.tiles.activeFront, let tab = ReaderTab(id: front) { model.close(tab) } }
                .keyboardShortcut("w", modifiers: .control)
                .disabled(model.tiles.activeFront == nil)
            Button("Undo Close Tab") { model.undoCloseTab() }
                .disabled(model.closedTabs.isEmpty)
            Button("Show All Tabs") { model.showingTabOverview = true }
                .keyboardShortcut("\\", modifiers: [.command, .shift])
            Divider()
            // (The column's own tabs, ⌃Tab and its Close Tab, went with the column on the Mac and the
            // iPad: its things are tabs in the tiles, stepped with ⌃⌘] and ⌃⌘[, lane Every tab E3.)
            Button("Notes") { model.showNotes() }
                .keyboardShortcut("n", modifiers: [.command, .option])
            if multipleWindows {
                Button("Open in New Window") { openWindow(value: model.windowPlace) }
                    .disabled(model.chapter == nil)
            }
        }
        CommandMenu("Study") {
            Button("New Prayer Request…") {
                #if DEBUG && os(iOS)
                PrayerCommandFocus.trace("new-request-command")
                #endif
                model.beginPrayerCapture()
            }
                .keyboardShortcut("n", modifiers: [.command, .control])
            Button("Privacy Destinations…") { model.showingPrivacyDestinations = true }
            Divider()
            // The Library tab (decision 115): every way of choosing a book opens it.
            Button("Library") { model.openLibrary() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Open a Book…") { model.openLibrary() }
                .keyboardShortcut("o", modifiers: .command)
            Button("Open a Book in a New Tile…") { model.openLibrary(placement: .beside) }
                .keyboardShortcut("o", modifiers: [.command, .option])
            // Your own PDF, EPUB or text file, put in the Library (lane own-books).
            Button("Add a Book…") {
                model.openLibrary()
                model.addBookAsked = true
            }
            Divider()
            Button("Search the Bible…") { model.searching = true }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Search Sermons…") { model.sermonSearch = .init(query: "") }
                .keyboardShortcut("f", modifiers: [.command, .shift, .option])
            // A Labs feature, once Settings › Labs turns it on (Views/AskMyNotesViews.swift).
            if askMyNotes {
                Button("Ask My Notes…") { model.askingNotes = true }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
            }
            if model.openLibrary.isAvailable {
                Button("Topic Guide…") { model.libraryOpening = .guide("") }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                // w1-doctrine: a subject's confessions side by side; w1-wave review: its own tab, as
                // Study tools and the front door open it (never pushed into the Library page in front).
                Button("Doctrine…") { model.openRolePage(library: .doctrine("")) }
            }
            // The shortcuts these had open the Library already filtered, or the work's page in it
            // (a deliberate exception to one way in: the keys he knows; decision 115).
            if model.vault.isAvailable {
                // The vault browser itself: search by words or meaning, Import (lane reshelving).
                Button("Obsidian Vault…") { model.browsingVault = true }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            if model.classicBooks.isAvailable {
                Button("Classic Books…") { model.openLibrary(kind: .books) }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
            }
            if !model.openLibrary.sources(kind: "hymns").isEmpty {
                Button("Hymns…") { model.openLibraryPage(.hymns) }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
            }
            if model.openLibrary.hasOtherBooks {
                // The Apocrypha and the Septuagint's own books, side by side (OtherBooksViews.swift).
                Button("Books Outside the 66…") { model.openLibraryPage(.otherBooks) }
            }
            if model.openLibrary.hasHarmony {
                Button("Harmony of the Gospels…") { model.openLibraryPage(.harmony(nil)) }
                    .keyboardShortcut("j", modifiers: [.command, .shift])
            }
            Button("Side-by-Side Synopsis…") {
                let start = model.selection?.start ?? 1
                let end = model.selection?.end ?? start
                model.openLibraryPage(.synopsis(book: model.location.book, chapter: model.location.chapter, start: start, end: end))
            }
            if model.reference.hasPeople {
                Button("Biblical Timeline…") { model.openLibraryPage(.timeline) }
                    .keyboardShortcut("t", modifiers: [.command, .option])
            }
            Button("Study Board…") { model.openLibraryPage(.studyBoard(nil)) }
                .keyboardShortcut("b", modifiers: [.command, .option])
            // w1-bookpage: the book being read's own page, in its three parts.
            ForEach(BookOverviewPart.allCases, id: \.self) { part in
                Button("\(model.location.book) · \(part.name)") { model.openBookOverview(model.location.book, part: part) }
            }
            Button("Voice-to-Verse Quick Capture…") { model.openLibraryPage(.voiceCapture) }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Button("Topical Reading Plans…") { model.openLibraryPage(.topicalPlans) }
            Button("66-Book Study Heatmap…") { model.openLibraryPage(.heatmap) }
                .keyboardShortcut("h", modifiers: [.command, .option])
            Button("Sermon Audio Replay…") { model.openLibraryPage(.sermonReplay(model.sermonToWriteIn?.uid)) }
            Button("Phrasing & Discourse Arcing…") {
                let s = model.selection?.start ?? 1
                let e = model.selection?.end ?? s
                model.openLibraryPage(.discourseArc(book: model.location.book, chapter: model.location.chapter, start: s, end: e))
            }
            Divider()
            // Today's journal day, in the drawing box (lane journal, App/JournalModel.swift). ⌥⌘J:
            // ⇧⌘J is Harmony, and no other command or iPad key command takes ⌥⌘J.
            Button("Today’s Journal") { model.openJournalDay() }
                .keyboardShortcut("j", modifiers: [.command, .option])
            // Sermons you heard (SermonPage.swift).
            // The reader toolbar's Sermon button (SermonCapture.swift): today's sermon's handwriting,
            // or a new sermon dated today with a page open to write on. ⇧⌘H is Hymns, ⌘S Save.
            Button(model.todaysSermon.map { "Back to Writing in “\($0.displayTitle)”" } ?? "Sermon Notes") { model.sermonButton() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            // The sermon you're in, whatever its day, when ⌥⌘S would start today's instead.
            if let back = model.sermonToWriteIn, back.uid != model.todaysSermon?.uid {
                Button("Back to Writing in “\(back.displayTitle)”") { model.resumeSermonCapture(back) }
            }
            Button("New Sermon") { model.startNewSermon() }
            Button("Sermons I Heard…") { model.browsingSermons = true }
            // w1-writing: the preacher's page and long writing (WritingRoutes.swift).
            Button("Prepare a Sermon…") { model.prepareSermon() }
            Button("Sermon Preparations") { model.showSermonPreparations() }
            Button("New Manuscript") { model.newManuscript() }
            Button("Manuscripts") { model.showManuscripts() }
            Button("Group Lessons…") { model.openLessons() }  // w1-lesson (Model/Lessons.swift); no key
            Divider()
            // What the selection bar does, for the keyboard.
            Button("New Note With No Passage") { FeatureUse.count(.noteWay51); model.newNoteWithoutPassage() }
                .keyboardShortcut("n", modifiers: [.command, .option, .shift])
            Button("Add Note on Selection") { FeatureUse.count(.noteWay13); model.noteOnSelection() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.selectedAnchor() == nil || model.drawing != nil)
            // Over a leaf's page live in its tab too: that page parks, saved (lane leaf-tabs).
            Button("Write by Hand") { FeatureUse.count(.noteWay14); model.handwrite() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(model.selectedAnchor() == nil || (model.drawing != nil && model.drawing?.leafTab == nil))
            // The note being written's handwriting, or the open sermon's, as a PDF or picture.
            Button("Export Handwriting…") { model.exportHandwriting() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!model.canExportHandwriting)
            Button("Add Selection to Note") { FeatureUse.count(.noteWay15); model.addSelectionToNote() }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(model.editing == nil || model.selectedAnchor() == nil)
            // On a handwritten page, a box for each verse rather than one for them all.
            Button("Add Selection to Note, a Box per Verse") { model.addSelectionToNote(perVerse: true) }
                .disabled(model.editing == nil || model.selectedAnchor() == nil || !model.addsToHandwriting)
            // The reference without the words: cited in the sermon you're in, else in the open note.
            Button("Add Reference Only") { FeatureUse.count(.noteWay16); model.addSelectionReferenceOnly() }
                .disabled(model.referenceOnlyTarget == nil || model.selectedAnchor() == nil || model.surface != nil)
            // Ruled room under the last selected verse, as much as the verses want (it grows as he
            // writes), or as many lines as he picks (PageWritingSession.swift).
            Button("Space to Write Under Selection") { FeatureUse.count(.noteWay17); model.makeRoom() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!model.canMakeRoom)
            Button("Memorize Selection") { model.memorizeSelection() }
                .disabled(model.selectedAnchor() == nil || model.surface != nil)
            Button("Link Selection to Another Passage…") { model.linking = true }
                .disabled(model.selectedAnchor() == nil || model.surface != nil)
            Divider()
            Button(model.selection == nil ? "Bookmark Chapter" : "Bookmark Selection") { model.toggleBookmark() }
                .keyboardShortcut("d", modifiers: .command)
                // ⌘D is the lasso's Duplicate while the drawing box is open.
                .disabled(model.chapter == nil || model.drawing != nil)
            Button(model.isReadToday ? "Read Today (Take Back)" : "Mark Read") { model.toggleRead() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.chapter == nil)
            if !model.drafts().isEmpty {
                Divider()
                Button("Drafts from Claude…") { model.reviewingDrafts = true }
            }
        }
        CommandGroup(after: .sidebar) {
            Button("Read Fresh") { model.showHistoryMode(.fresh) }
            Button("Show My Bible as in…") { model.historyDatePicker = true }
            // The page in front: a book's when a book is the reading tile's front, else the Bible's.
            Button("Earlier Versions…") { model.openPageVersions(book: model.currentBook) }
                .disabled(!model.frontPageVersionsOffered)
            if !model.historyUndo.isEmpty {
                Button("Undo Bring Back") { model.undoHistoryBringBack() }
            }
            // The View menu's, after Show Sidebar, on the Mac and the iPad.
            // The text being read: a book's when a book is the reading tile's front, else the
            // Bible's, along one ladder down to 8 points (lane Smaller type), ⌘= and ⌘−.
            Button("Larger Text") { model.stepReadingSize(larger: true) }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(!model.canStepReadingSize(larger: true))
            Button("Smaller Text") { model.stepReadingSize(larger: false) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(!model.canStepReadingSize(larger: false))
            // White or dark whatever the device is set to, and the typeface (decision 62).
            Picker("Appearance", selection: Binding(get: { ReadingLook.shared.appearance }, set: { ReadingLook.shared.appearance = $0 })) {
                ForEach(ReadingStyle.Appearance.allCases) { Text($0.name).tag($0) }
            }
            Picker("Typeface", selection: Binding(get: { ReadingLook.shared.style.face }, set: { ReadingLook.shared.style.face = $0 })) {
                ForEach(ReadingStyle.Face.allCases) { Text($0.name).tag($0) }
            }
            Divider()
            // Off, in their own order under each verse, or under each English word (Interlinear.swift).
            Picker("Greek and Hebrew", selection: Binding(get: { model.readerOptions.interlinearMode },
                                                          set: { model.readerOptions.interlinearMode = $0 })) {
                Text("Off").tag(InterlinearMode.off)
                Text("Original Order, under Each Verse").tag(InterlinearMode.original)
                Text("English Order, under Each Word").tag(InterlinearMode.english).disabled(!model.canShowEnglishOrder)
            }
            .disabled(!model.reference.hasWords)
            Toggle(StudyBible.isPublicEdition ? "Translators’ Notes" : "NASB’s Translators’ Notes and Italics", isOn: Binding(get: { model.readerOptions.notes },
                                                                         set: { model.readerOptions.notes = $0 }))
                .disabled(!model.reference.hasNasbNotes)
            Toggle("Section Headings", isOn: Binding(get: { model.readerOptions.headings },
                                                     set: { model.readerOptions.headings = $0 }))
                .disabled(!model.reference.hasNasbNotes)
            // The margin cleared for writing, or filled again (lane Write on the Bible).
            Toggle("Glosses Beside the Verses", isOn: $marginGlosses)
                .keyboardShortcut("x", modifiers: [.command, .option])
            // The page stays with the text, the margins either side not moving it (lane side-margins).
            Toggle("Lock to the Text", isOn: $lockedToText)
                .disabled(MarginLane.chosen(writingMargin) == .off)
            if model.openLibrary.kinds.contains("commentary") {
                // The usual commentary as a tab beside the Bible, following it (lane Every tab, E3);
                // off, the column's tabs close, and come back as they were when it's on again.
                Toggle("Commentary Linked to the Bible", isOn: Binding(get: { model.besideOpen }, set: { model.besideOpen = $0 }))
                    .keyboardShortcut("c", modifiers: [.command, .option])
            }
            // The window's tiles (decision 118): the open tabs dealt into one to four tiles (the
            // column's own tilings are the iPhone's only, lane Every tab E3).
            Menu("Arrange") {
                ForEach(Tiles.Arrangement.allCases) { arrangement in
                    Button(arrangement.name) { model.arrange(arrangement) }
                }
            }
            // One tile alone in the window, the others kept and brought back (lane Write on the Bible;
            // Arrange › One Tile deals every tab into one tile for good).
            Toggle("Hide Other Tiles", isOn: Binding(get: { model.tiles.alone != nil }, set: { _ in model.toggleHideOtherTiles() }))
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(model.tiles.alone == nil && model.tiles.tiles.count < 2)
            Menu("Layouts") { LayoutsMenuItems(model: model) }
            // The toolbar's names beside its icons (Reader options › Button names too), for this device.
            Toggle("Show Button Names", isOn: Binding(get: { Hints.shared.buttonNames }, set: { Hints.shared.buttonNames = $0 }))
            Divider()
        }
        CommandGroup(after: .help) {
            // The first-use tips above the chapter (Model/Hints.swift), once more on this device.
            Button("Show Tips Again") {
                Hints.shared.showAgain()
                Catalog.StartHere.Tip.shared.showAgain() // w1-library: the Library's Start here too
            }
            // A short walk through studying one verse of his choosing (Walkthrough.swift).
            Button("Try One Verse") { model.startWalkthrough() }
            // w1-frontdoor: the front door, open at Today's top (Views/FrontDoorViews.swift).
            Button("What Are You Here to Do?") { model.showToday(); model.frontDoor.panelOpen = true }
        }
    }
}
