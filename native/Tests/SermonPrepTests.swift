import SwiftData
import XCTest

// Lane w1-writing: sermon preparation's steps and revisions, Gathered's filters (the Bible's only),
// and Preach's screens and timer. Invented sources only.

@MainActor final class SermonPrepTests: XCTestCase {
    var container: ModelContainer!
    var model: AppModel!
    var folder: URL!
    var actions: StudyActions { model.actions }
    let passage = PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        folder = FileManager.default.temporaryDirectory.appending(path: "sermon-prep-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: try XCTUnwrap(UserDefaults(suiteName: "SermonPrepTests-\(UUID())")), keepsArchive: false,
                         reference: ReferenceData(folder: folder), vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder),
                         sermons: Sermons(folder: folder), classicBooks: Books(folder: folder), syntax: SyntaxData(folder: folder), meaning: Meaning(folder: folder, store: folder))
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testStepsKeepTheirOrderAndTitlesForTheGuidedStudy() {
        XCTAssertEqual(SermonPrepStep.allCases.map(\.title), ["Text", "Exegesis notes", "Main point", "Fallen-condition focus", "Exegetical outline",
                                                             "Homiletical outline", "Illustrations", "Manuscript", "Cut"])
        XCTAssertEqual(SermonPrepStep.bigIdea.fields, [.subject, .complement])
        XCTAssertEqual(SermonPrepStep.allCases.filter(\.takesHandwriting), [.exegesis, .illustrations])
    }

    func testFieldsSaveAsRevisionsAndASameTextSaveWritesNone() throws {
        let prep = try actions.makeSermonPrep(passage: passage)
        XCTAssertEqual(prep.displayTitle, "Preparing: Example 1:1–2")
        let s = SermonPrepSession(uid: prep.uid); s.load(actions)
        s.texts[.subject] = "God's purpose"; s.texts[.complement] = "works all things for good"
        XCTAssertEqual(Set(s.dirtyFields), [.subject, .complement])
        XCTAssertTrue(s.save(actions))
        XCTAssertEqual(s.status, "Saved")
        XCTAssertFalse(s.isDirty)
        XCTAssertTrue(s.save(actions))
        XCTAssertEqual(actions.sermonPrepRevisions(prep.uid).count, 2)
        s.texts[.subject] = "God's good purpose"
        XCTAssertTrue(s.save(actions))
        XCTAssertEqual(actions.sermonPrepRevisions(prep.uid, .subject).count, 2)
        XCTAssertEqual(actions.sermonPrepTexts(prep.uid)[.subject]?.text, "God's good purpose")
    }

    func testTwoHeadsAreBothKeptAndChoosingOneMergesTheOther() throws {
        let prep = try actions.makeSermonPrep(passage: passage)
        let base = try XCTUnwrap(try actions.writeSermonPrep(prep.uid, field: .focus, text: "First", base: nil))
        let mac = try XCTUnwrap(try actions.writeSermonPrep(prep.uid, field: .focus, text: "Mac", base: base.uid))
        let ipad = try XCTUnwrap(try actions.writeSermonPrep(prep.uid, field: .focus, text: "iPad", base: base.uid))
        XCTAssertEqual(actions.sermonPrepHeads(prep.uid, .focus).count, 2)
        let s = SermonPrepSession(uid: prep.uid); s.load(actions)
        XCTAssertTrue(s.hasTwoVersions(.focus))
        XCTAssertEqual(s.text(.focus), "iPad", "the newest head is the one typed on")
        s.texts[.focus] = "typed meanwhile"
        // Review P1: two versions never stop a save, and choosing the other keeps what was typed.
        XCTAssertTrue(s.save(actions))
        s.texts[.focus] = "typed meanwhile, and more"
        try s.keep(.focus, mac.uid, actions)
        let heads = actions.sermonPrepHeads(prep.uid, .focus)
        XCTAssertEqual(heads.count, 1)
        XCTAssertEqual(heads.first?.text, "Mac")
        XCTAssertTrue(actions.sermonPrepRevisions(prep.uid, .focus).contains { $0.text == "typed meanwhile, and more" })
        XCTAssertFalse(heads.first?.mergedUIDs.contains(ipad.uid) == true, "iPad is built on, not merged")
        XCTAssertEqual(s.text(.focus), "Mac")
        XCTAssertFalse(s.isDirty)
    }

    func testAPreparationsUnsavedWordsComeBackAfterACrash() throws {
        let prep = try actions.makeSermonPrep(passage: passage)
        let first = try XCTUnwrap(try actions.writeSermonPrep(prep.uid, field: .subject, text: "Grace", base: nil))
        let url = WritingRecovery.prep(folder, prep.uid)
        do {
            let s = SermonPrepSession(uid: prep.uid); s.recoveryURL = url; s.load(actions)
            s.texts[.subject] = "Grace given"; s.texts[.illustrations] = "A new story"; s.typed()
        }
        let again = SermonPrepSession(uid: prep.uid); again.recoveryURL = url; again.load(actions)
        XCTAssertEqual(again.text(.subject), "Grace given")
        XCTAssertEqual(again.text(.illustrations), "A new story")
        XCTAssertEqual(Set(again.dirtyFields), [.subject, .illustrations])
        XCTAssertTrue(again.save(actions))
        XCTAssertEqual(actions.sermonPrepHeads(prep.uid, .subject).first?.parentUID, first.uid)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// Review P1: Write by Hand with the drawing box already open (beside a tab on the iPad) never
    /// renames the note being written or links it to the preparation.
    func testWriteByHandNeverBorrowsAnOpenDrawingBox() throws {
        let prep = try actions.makeSermonPrep(passage: passage)
        model.drawing = AppModel.DrawingRequest(initial: .init(width: 1300, height: 700, paper: "grid", strokes: []))
        let before = model.editing?.title
        XCTAssertNil(model.writeSermonPrepByHand(prep.uid, step: .exegesis))
        XCTAssertEqual(model.message, "Close the drawing box first (Done)")
        XCTAssertEqual(model.editing?.title, before)
        XCTAssertTrue(try XCTUnwrap(actions.sermonPrep(prep.uid)).links.isEmpty)
    }

    func testWriteByHandTitlesAndLinksOnlyTheNoteItBegan() throws {
        let prep = try actions.makeSermonPrep(passage: passage)
        let noteUID = try XCTUnwrap(model.writeSermonPrepByHand(prep.uid, step: .exegesis))
        XCTAssertEqual(model.drawing?.leafNoteUID, noteUID)
        XCTAssertNil(model.editing?.noteUID)
        XCTAssertEqual(model.editing?.title?.hasPrefix(SermonPrepStep.exegesis.title + " · "), true)
        XCTAssertEqual(try XCTUnwrap(actions.sermonPrep(prep.uid)).links.map(\.note), [noteUID])
    }

    /// Review: the preparation's PDF once numbered the manuscript's footnotes twice (the Markdown,
    /// then the HTML), printing them twice, "---" as text, and, with markers out of key order, a
    /// quote with another quote's source.
    func testThePreparationPDFNumbersFootnotesOnceAndKeepsEachSource() {
        func source(_ title: String) -> ClippingSource { ClippingSource(kind: "article", resource: "library:invented", title: title, place: "Here", key: title) }
        let html = SermonPreps.printHTML(title: "Preparing: Example 1:1–2", passage: passage, fields: [.subject: "Grace"],
                                         manuscript: "Beta “b”[^2] then alpha “a”[^1].",
                                         footnotes: [ManuscriptFootnote(key: "1", words: "a", source: source("Alpha Book")),
                                                     ManuscriptFootnote(key: "2", words: "b", source: source("Beta Book"))])
        XCTAssertEqual(html.components(separatedBy: "<h2>Footnotes</h2>").count, 2, "one Footnotes list")
        XCTAssertFalse(html.contains("[^"))
        XCTAssertFalse(html.contains("<p>---</p>"))
        let beta = html.range(of: "<li><i>Beta Book</i>")?.lowerBound, alpha = html.range(of: "<li><i>Alpha Book</i>")?.lowerBound
        XCTAssertNotNil(beta); XCTAssertNotNil(alpha)
        if let beta, let alpha { XCTAssertLessThan(beta, alpha, "the first quote read is footnote 1, with its own source") }
        XCTAssertTrue(html.contains("Beta “b”<sup>1</sup> then alpha “a”<sup>2</sup>."))
        XCTAssertTrue(html.contains("<b>Subject:</b> Grace"))
    }

    func testBringBackAndTrashRestoreTakeTheManuscriptAlong() throws {
        let prep = try actions.makeSermonPrep(passage: passage)
        let first = try XCTUnwrap(try actions.writeSermonPrep(prep.uid, field: .cut, text: "Cut the story", base: nil))
        _ = try actions.writeSermonPrep(prep.uid, field: .cut, text: "Cut nothing", base: first.uid)
        _ = try actions.bringBackSermonPrep(prep.uid, field: .cut, revision: first.uid)
        XCTAssertEqual(actions.sermonPrepTexts(prep.uid)[.cut]?.text, "Cut the story")
        XCTAssertEqual(actions.sermonPrepRevisions(prep.uid, .cut).count, 3)
        let script = try actions.prepManuscript(prep)
        XCTAssertEqual(script.uid, SermonPreps.manuscriptUID(prep.uid))
        XCTAssertEqual(script.prepUID, prep.uid)
        XCTAssertEqual(try actions.prepManuscript(prep).uid, script.uid, "one manuscript a preparation")
        try actions.trashSermonPrep(prep.uid)
        XCTAssertTrue(actions.sermonPreps().isEmpty)
        XCTAssertNotNil(actions.manuscript(script.uid)?.deletedAt)
        XCTAssertThrowsError(try actions.writeSermonPrep(prep.uid, field: .cut, text: "x", base: nil))
        try actions.trashSermonPrep(prep.uid, restore: true)
        XCTAssertNil(actions.manuscript(script.uid)?.deletedAt)
        XCTAssertEqual(actions.sermonPrep(on: passage)?.uid, prep.uid)
    }

    /// w1-wave review: a preparation titled 189–200 characters made a manuscript title over 200, so its
    /// Manuscript step stayed empty with no word why.
    func testALongPreparationTitleStillGetsItsManuscript() throws {
        let prep = try actions.makeSermonPrep(passage: passage, title: String(repeating: "a", count: 200))
        let script = try actions.prepManuscript(prep)
        XCTAssertEqual(script.prepUID, prep.uid)
        XCTAssertEqual(script.title.count, 200)
        XCTAssertTrue(script.title.hasPrefix("Manuscript: "))
    }

    /// w1-wave review: a preparation whose manuscript is here but whose record CloudKit hasn't brought
    /// opens the manuscript's own tab, not "This sermon preparation isn't on this device yet."
    func testAManuscriptWhosePreparationIsntHereOpensInItsOwnTab() throws {
        let loose = SermonPreps.manuscriptUID("elsewhere")
        _ = try actions.makeManuscript(uid: loose, title: "Manuscript: Elsewhere", prepUID: "elsewhere")
        model.openManuscript(loose)
        XCTAssertNil(model.writing.scrollTo["elsewhere"], "not sent to a preparation that isn't on this device")
        if Device.isPhone {
            XCTAssertEqual(model.writing.sheet?.page, TabPage.manuscript(loose))
        } else {
            XCTAssertTrue(model.tiles.allTabs.contains(TabPage.manuscript(loose).id))
            XCTAssertFalse(model.tiles.allTabs.contains(TabPage.sermonPrep("elsewhere").id))
        }
        let prep = try actions.makeSermonPrep(passage: passage)
        let script = try actions.prepManuscript(prep)
        model.openManuscript(script.uid)
        XCTAssertEqual(model.writing.scrollTo[prep.uid], .manuscript, "a live preparation's manuscript opens in its page")
    }

    /// w1-wave review: the head's title was saved only on Return; a title typed and left was lost.
    func testTheTypedTitleIsSavedWhenTheFieldIsLeft() throws {
        XCTAssertEqual(SermonPreps.titleToSave(typed: "  All things  ", stored: ""), "All things")
        XCTAssertNil(SermonPreps.titleToSave(typed: "All things ", stored: "All things"), "nothing changed, nothing written")
        XCTAssertEqual(SermonPreps.titleToSave(typed: " ", stored: "All things"), "", "emptied: back to Preparing: <passage>")
        let page = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "WordsOfLife/Views/SermonPrepPage.swift")
        let source = try String(contentsOf: page, encoding: .utf8)
        XCTAssertTrue(source.contains(".focused($titleFocused)"), "the title field is focus-bound")
        XCTAssertTrue(source.contains(".onChange(of: titleFocused) { if !titleFocused { saveTitle() } }"), "saved when focus leaves it")
        XCTAssertTrue(source.contains(".onDisappear { saveTitle();"), "saved when the page goes away")
        XCTAssertTrue(source.contains("SheetDone { saveTitle();"), "saved on Done")
        XCTAssertTrue(source.contains("if scenePhase != .active { saveTitle();"), "saved when the app leaves the foreground")
        XCTAssertTrue(source.contains(".onChange(of: prep?.title) { if let t = prep?.title { titleDraft.storedChanged(t, focused: titleFocused) } }"),
                      "a rename made elsewhere reaches the field")
        XCTAssertTrue(source.contains("let name = titleDraft.toSave(stored: prep.title)"), "only a typed title is written")
    }

    /// w1-wave review, finding 9 again: the page's field kept the title it opened with, and leaving the
    /// page wrote that old title over a rename made elsewhere (Claude's op, iCloud, a second tab). The
    /// page's own steps against a real store: open, renamed elsewhere, closed.
    func testARenameMadeElsewhereIsNotUndoneWhenThePageCloses() throws {
        let prep = try actions.makeSermonPrep(passage: passage)
        try actions.changeSermonPrep(prep.uid, title: "Opened with")
        var draft = SermonPrepTitleDraft(stored: try XCTUnwrap(actions.sermonPrep(prep.uid)).title)
        // Renamed elsewhere while the page is open; the page closes before it takes the change in.
        try actions.changeSermonPrep(prep.uid, title: "Renamed elsewhere")
        XCTAssertNil(draft.toSave(stored: try XCTUnwrap(actions.sermonPrep(prep.uid)).title), "a title nobody typed is never written")
        if let name = draft.toSave(stored: actions.sermonPrep(prep.uid)?.title ?? "") { try actions.changeSermonPrep(prep.uid, title: name) }
        XCTAssertEqual(actions.sermonPrep(prep.uid)?.title, "Renamed elsewhere")
        // The page takes the change in (onChange of the stored title), field not focused: it shows it.
        draft.storedChanged("Renamed elsewhere", focused: false)
        XCTAssertEqual(draft.text, "Renamed elsewhere")
        XCTAssertNil(draft.toSave(stored: "Renamed elsewhere"))
        // He types his own and leaves the field: that is written, once.
        draft.text = "  All things  "
        let typed = try XCTUnwrap(draft.toSave(stored: "Renamed elsewhere"))
        XCTAssertEqual(typed, "All things")
        try actions.changeSermonPrep(prep.uid, title: typed); draft.saved(typed)
        XCTAssertNil(draft.toSave(stored: "All things"), "Return then focus lost writes once")
        // A rename arrives while he is mid-typing in the field: his words stay and still win when he leaves.
        draft.text = "Mid-typing"
        try actions.changeSermonPrep(prep.uid, title: "From the iPad")
        draft.storedChanged("From the iPad", focused: true)
        XCTAssertEqual(draft.text, "Mid-typing")
        XCTAssertEqual(draft.toSave(stored: "From the iPad"), "Mid-typing")
        // Focused but untouched: the rename shows in the field and nothing is written back.
        var untouched = SermonPrepTitleDraft(stored: "From the iPad")
        untouched.storedChanged("From Claude", focused: true)
        XCTAssertEqual(untouched.text, "From Claude")
        XCTAssertNil(untouched.toSave(stored: "From Claude"))
    }

    func testLinksTitlePassageAndTarget() throws {
        let prep = try actions.makeSermonPrep(passage: nil)
        XCTAssertEqual(prep.displayTitle, "Sermon preparation")
        try actions.changeSermonPrep(prep.uid, title: "All things", passage: .some(passage), targetMinutes: 35)
        XCTAssertEqual(actions.sermonPrep(prep.uid)?.displayTitle, "All things")
        XCTAssertEqual(actions.sermonPrep(prep.uid)?.passage, passage)
        XCTAssertThrowsError(try actions.changeSermonPrep(prep.uid, targetMinutes: 900))
        try actions.linkSermonPrepNote(prep.uid, note: "note-1", step: .exegesis)
        try actions.linkSermonPrepNote(prep.uid, note: "note-1", step: .exegesis)
        XCTAssertEqual(actions.sermonPrep(prep.uid)?.links, [SermonPrepLink(note: "note-1", step: "exegesis")])
        try actions.linkSermonPrepNote(prep.uid, note: "note-1", step: .exegesis, linked: false)
        XCTAssertEqual(actions.sermonPrep(prep.uid)?.links, [])
    }

    // MARK: Gathered

    func testGatheredKeepsToTheBiblesWordsOnThePassage() throws {
        let chapter = try XCTUnwrap(model.library.chapter("Example", 1))
        let on = try actions.newNote(try StudyActions.anchor(in: chapter, start: 2, end: 2), body: "On the passage")
        let off = try actions.newNote(try StudyActions.anchor(in: chapter, start: 4, end: 4), body: "Past it")
        // A commentary's page on the same book and chapter is not the Bible's.
        var commentary = try StudyActions.anchor(in: chapter, start: 1, end: 1)
        commentary.resource = "commentary:invented"
        let book = Note(uid: "commentary-note", anchor: commentary)
        container.mainContext.insert(book)
        let words = [on.uid: "On the passage", off.uid: "Past it", book.uid: "A commentary note"]
        let notes = SermonPrepGathered.notes([on, off, book], words: words, passage: passage, actions: actions)
        XCTAssertEqual(notes.map(\.id), ["note/" + on.uid])
        XCTAssertEqual(notes.first?.insert?.footnote.noteUID, on.uid)

        let mark = Mark(anchor: try StudyActions.anchor(in: chapter, start: 1, end: 1), color: "gold")
        let markOff = Mark(anchor: try StudyActions.anchor(in: chapter, start: 4, end: 4), color: "gold")
        XCTAssertEqual(SermonPrepGathered.highlights([mark, markOff], passage: passage).count, 1)

        let invented = ClippingSource(kind: "commentary", resource: "commentary:invented", title: "Made-up Commentary", place: "Example 1:2",
                                      key: "Example", number: 1, paragraph: 2, related: ClippingPassage(book: "Example", chapter: 1, start: 2, end: 2))
        let byRelated = try Clipping(collectionUID: "c", rank: 0, excerpt: "Invented comment", source: invented)
        var elsewhere = invented; elsewhere.related = ClippingPassage(book: "Example", chapter: 1, start: 4, end: 4)
        let notOn = try Clipping(collectionUID: "c", rank: 1, excerpt: "Other comment", source: elsewhere)
        let found = SermonPrepGathered.clippings([byRelated, notOn], passage: passage)
        XCTAssertEqual(found.map(\.id), ["clipping/" + byRelated.uid])
        XCTAssertEqual(found.first?.insert?.footnote.clippingUID, byRelated.uid)

        let heardMain = SermonSession(title: "Heard on it"); heardMain.passageBook = "Example"; heardMain.passageChapter = 1; heardMain.passageVerse = 2
        let heardCited = SermonSession(title: "Cited it")
        let heardRemoved = SermonSession(title: "Removed citation")
        let cited = SermonPassage(sermonUID: heardCited.uid, passage: PassageRef(book: "Example", chapter: 1, verse: 1), position: 0)
        let removed = SermonPassage(sermonUID: heardRemoved.uid, passage: PassageRef(book: "Example", chapter: 1, verse: 1), position: 0)
        removed.removedAt = .now
        let heard = SermonPrepGathered.sermonsHeard([heardMain, heardCited, heardRemoved], passages: [cited, removed], passage: passage)
        XCTAssertEqual(Set(heard.map(\.title)), ["Heard on it", "Cited it"])

        let verses = SermonPrepGathered.verses(passage) { model.library.chapter($0, $1) }
        XCTAssertEqual(verses.map(\.title), ["Example 1:1", "Example 1:2"])
        XCTAssertEqual(verses[1].words, try StudyActions.anchor(in: chapter, start: 2, end: 2).quote, "the Library's own words")
    }

    func testPassageOverlapBounds() {
        XCTAssertTrue(SermonPrepGathered.overlaps(PassageRef(book: "Example", chapter: 1), passage), "a whole chapter takes the passage in")
        XCTAssertFalse(SermonPrepGathered.overlaps(PassageRef(book: "Example", chapter: 1, verse: 3), passage))
        XCTAssertTrue(SermonPrepGathered.overlaps(PassageRef(book: "Example", chapter: 1, verse: 2, endChapter: 2, endVerse: 1), passage))
        XCTAssertFalse(SermonPrepGathered.overlaps(PassageRef(book: "Other", chapter: 1, verse: 1), passage))
    }

    // MARK: Preach

    func testPreachScreensFromAnOutlineAndAManuscript() {
        let outline = "Point one\n  under one\n- also under one\n\nPoint two\nPoint three"
        XCTAssertEqual(SermonPrepPreach.screens(outline: outline), ["Point one\nunder one\n- also under one", "Point two", "Point three"])
        let words = String(repeating: "word ", count: 70)
        let manuscript = "# Opening\n\n\(words)[^1]\n\n\(words)\n\n## Next\n\nShort."
        let screens = SermonPrepPreach.screens(manuscript: manuscript)
        // The heading and the first paragraph fit one screen; the second paragraph would pass 110 words; a heading starts a screen.
        XCTAssertEqual(screens.count, 3)
        XCTAssertTrue(screens[0].hasPrefix("# Opening"))
        XCTAssertTrue(screens[2].hasPrefix("## Next"))
        XCTAssertFalse(screens.joined().contains("[^"), "markers left out in the pulpit")
        XCTAssertEqual(SermonPrepPreach.pulpit("## Next\n\n> quoted"), "Next\n\nquoted")
        XCTAssertEqual(SermonPrepPreach.label(2, of: 7, source: .outline), "Point 3 of 7")
        XCTAssertEqual(SermonPrepPreach.label(0, of: 12, source: .manuscript), "Part 1 of 12")
    }

    func testPreachTimerAndMovesStopAtTheEnds() {
        XCTAssertEqual(SermonPrepPreach.timerState(elapsed: 60, targetMinutes: 0), .normal)
        XCTAssertEqual(SermonPrepPreach.timerState(elapsed: 24 * 60, targetMinutes: 30), .normal)
        XCTAssertEqual(SermonPrepPreach.timerState(elapsed: 25 * 60, targetMinutes: 30), .near)
        XCTAssertEqual(SermonPrepPreach.timerState(elapsed: 30 * 60, targetMinutes: 30), .over)
        XCTAssertEqual(SermonPrepPreach.clock(65), "1:05")
        XCTAssertEqual(SermonPrepPreach.clock(3725), "1:02:05")
        XCTAssertEqual(SermonPrepPreach.step(0, by: -1, count: 3), 0)
        XCTAssertEqual(SermonPrepPreach.step(2, by: 1, count: 3), 2)
        XCTAssertEqual(SermonPrepPreach.step(1, by: 1, count: 3), 2)
        XCTAssertEqual(SermonPrepPreach.step(0, by: 1, count: 0), 0)
    }

    func testMarkdownOfTheWholePreparation() {
        let md = SermonPreps.markdown(title: "Preparing: Example 1:1–2", passage: passage,
                                      fields: [.subject: "Grace", .complement: "is given", .homiletical: "One\nTwo"],
                                      manuscript: "Words “quoted”[^x]", footnotes: [ManuscriptFootnote(key: "x", words: "quoted",
                                        source: ClippingSource(kind: "article", resource: "library:invented", title: "Made-up", place: "Here", key: "K"))])
        XCTAssertTrue(md.contains("## Main point\n\n**Subject:** Grace\n\n**Complement:** is given"))
        XCTAssertTrue(md.contains("## Homiletical outline\n\nOne\nTwo"))
        XCTAssertTrue(md.contains("## Manuscript\n\nWords “quoted”[^1]\n\n[^1]: *Made-up*, Here"))
        XCTAssertFalse(md.contains("## Cut"))
    }
}
