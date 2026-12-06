import SwiftData
import XCTest

// Lane w1-writing: manuscripts, their footnotes, saves from the revision typed on, two heads, Trash,
// the research tray, the archive and CloudKit safety. Invented sources only.

@MainActor final class ManuscriptTests: XCTestCase {
    var container: ModelContainer!
    var model: AppModel!
    var folder: URL!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        folder = FileManager.default.temporaryDirectory.appending(path: "manuscripts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: try XCTUnwrap(UserDefaults(suiteName: "ManuscriptTests-\(UUID())")), keepsArchive: false,
                         reference: ReferenceData(folder: folder), vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder),
                         sermons: Sermons(folder: folder), classicBooks: Books(folder: folder), syntax: SyntaxData(folder: folder), meaning: Meaning(folder: folder, store: folder))
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    var invented: ClippingSource {
        ClippingSource(kind: "article", resource: "library:invented", title: "Made-up Dictionary", author: "A. Writer", place: "An Entry", key: "ENTRY")
    }
    func quote(_ words: String) -> ManuscriptInsert { ManuscriptInsert(words: words, footnote: ManuscriptFootnote(words: words, source: invented)) }

    // MARK: Footnotes (pure)

    func testInsertPutsTheQuoteAtTheCursorWithItsFootnote() {
        let put = ManuscriptFootnotes.insert(quote("made-up words"), into: "Before after.", footnotes: [], at: 7..<7)
        XCTAssertEqual(put.body, "Before “made-up words”[^1] after.")
        XCTAssertEqual(put.footnotes.map(\.key), ["1"])
        XCTAssertEqual(put.footnotes[0].sourceText, "A. Writer, Made-up Dictionary, An Entry")
        XCTAssertEqual(put.cursor, "Before “made-up words”[^1]".count)
    }

    func testFootnotesRenumberInReadingOrderOnEveryAdd() {
        var body = "One. Two."
        var notes: [ManuscriptFootnote] = []
        var put = ManuscriptFootnotes.insert(quote("second"), into: body, footnotes: notes, at: 9..<9)
        body = put.body; notes = put.footnotes
        put = ManuscriptFootnotes.insert(quote("first"), into: body, footnotes: notes, at: 4..<4)
        XCTAssertEqual(put.body, "One. “first”[^1] Two. “second”[^2]")
        XCTAssertEqual(put.footnotes.map(\.words), ["first", "second"])
        XCTAssertEqual(put.footnotes.map(\.key), ["1", "2"])
    }

    func testADeletedMarkerDropsItsFootnoteAndAStrayNumberIsSkipped() {
        let a = ManuscriptFootnote(key: "1", words: "a", source: invented), b = ManuscriptFootnote(key: "2", words: "b", source: invented)
        XCTAssertEqual(ManuscriptFootnotes.live([a, b], in: "Only [^2] here").map(\.words), ["b"])
        let n = ManuscriptFootnotes.renumbered(body: "Typed [^1] then [^7].", footnotes: [ManuscriptFootnote(key: "7", words: "x", source: invented)])
        // [^1] has no footnote: it stays as typed, and the real footnote takes 2, never 1.
        XCTAssertEqual(n.body, "Typed [^1] then [^2].")
        XCTAssertEqual(n.footnotes.map(\.key), ["2"])
    }

    func testBlockQuoteAndNoteWordsAndOutline() {
        let long = String(repeating: "word ", count: 80)
        let put = ManuscriptFootnotes.insert(quote(long), into: "# Heading\n\nText", footnotes: [], at: nil)
        XCTAssertTrue(put.body.contains("\n\n> word"), put.body)
        XCTAssertTrue(put.body.hasSuffix("word[^1]\n"), put.body)
        let outline = ManuscriptFootnotes.outline("# One\ntext\n## Two ##\n### Three\n#### Not")
        XCTAssertEqual(outline.map(\.title), ["One", "Two", "Three"])
        XCTAssertEqual(outline.map(\.level), [1, 2, 3])
        XCTAssertEqual(outline[1].offset, "# One\ntext\n".count)
    }

    func testScriptureFootnoteNamesItsOwnBible() throws {
        let chapter = try XCTUnwrap(model.library.chapter("Example", 1))
        let a = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        let insert = SermonPrepGathered.verseInsert(a)
        XCTAssertEqual(insert.footnote.sourceText, "Example 1:2 (NASB95)")
        XCTAssertTrue(insert.footnote.isNASB95)
        XCTAssertEqual(insert.words, a.quote)
    }

    // MARK: Actions

    func testWritesKeepEveryRevisionAndASameTextSaveWritesNone() throws {
        let m = try actions.makeManuscript(title: "My writing")
        let first = try XCTUnwrap(try actions.writeManuscript(m.uid, body: "One", footnotes: [], base: nil))
        let second = try XCTUnwrap(try actions.writeManuscript(m.uid, body: "One two", footnotes: [], base: first.uid))
        XCTAssertEqual(try actions.writeManuscript(m.uid, body: "One two", footnotes: [], base: second.uid)?.uid, second.uid)
        XCTAssertEqual(actions.manuscriptRevisions(m.uid).count, 2)
        XCTAssertEqual(first.body, "One")
        XCTAssertEqual(actions.currentManuscript(m.uid)?.body, "One two")
    }

    func testAnOldBaseMakesASecondHeadAndChoosingMergesTheOther() throws {
        let m = try actions.makeManuscript(title: "Two devices", body: "Start")
        let base = try XCTUnwrap(actions.currentManuscript(m.uid))
        let mine = try XCTUnwrap(try actions.writeManuscript(m.uid, body: "Mac words", footnotes: [], base: base.uid))
        let theirs = try XCTUnwrap(try actions.writeManuscript(m.uid, body: "iPad words", footnotes: [], base: base.uid))
        XCTAssertEqual(Set(actions.manuscriptHeads(m.uid).map(\.uid)), [mine.uid, theirs.uid])
        // A strict (Claude) write refuses with two heads.
        XCTAssertThrowsError(try actions.writeManuscript(m.uid, body: "x", footnotes: [], base: mine.uid, strict: true))
        let kept = try XCTUnwrap(try actions.keepManuscriptVersion(m.uid, keep: mine.uid))
        XCTAssertEqual(actions.manuscriptHeads(m.uid).map(\.uid), [kept.uid])
        XCTAssertEqual(kept.body, "Mac words")
        XCTAssertEqual(kept.mergedUIDs, [theirs.uid])
        XCTAssertEqual(actions.manuscriptRevisions(m.uid).count, 4, "nothing removed")
    }

    func testALateSaveLandsOnTheManuscriptItWasTypedIn() throws {
        let a = try actions.makeManuscript(title: "A", body: "A start")
        let b = try actions.makeManuscript(title: "B", body: "B start")
        let first = ManuscriptSession(uid: a.uid); first.load(actions)
        first.text = "A start, and more"
        first.typed()
        // Switching to B before the pause's save: the page's onDisappear saves A's session.
        let second = ManuscriptSession(uid: b.uid); second.load(actions)
        XCTAssertTrue(first.save(actions))
        XCTAssertEqual(actions.currentManuscript(a.uid)?.body, "A start, and more")
        XCTAssertEqual(actions.currentManuscript(b.uid)?.body, "B start")
        XCTAssertFalse(second.isDirty)
        XCTAssertEqual(first.status, "Saved")
    }

    func testOrphanFootnotesAreKeptOnlyUntilSaved() throws {
        let m = try actions.makeManuscript(title: "S", body: "Base")
        let s = ManuscriptSession(uid: m.uid); s.load(actions)
        let cursor = s.insert(quote("words"), at: 4..<4)
        XCTAssertEqual(s.text, "Base “words”[^1]")
        XCTAssertEqual(cursor, s.text.count)
        s.text = "Base"  // the marker deleted
        XCTAssertTrue(s.save(actions))
        XCTAssertTrue(actions.currentManuscript(m.uid)?.footnotes.isEmpty == true)
    }

    /// Review P1: a Claude edit (or another window's, or sync) lands before the pause's save, so the
    /// save makes a second head. Typing goes on: every word must stay, through more saves, through
    /// "Use this version" on the other head, and through the page going (its onDisappear save).
    func testWithTwoVersionsTypingIsStillSavedAndChoosingTheOtherKeepsItInHistory() throws {
        let m = try actions.makeManuscript(title: "S", body: "Base")
        let s = ManuscriptSession(uid: m.uid); s.load(actions)
        s.text = "Base A"; s.typed()
        // Claude's `manuscript edit` on the current head, before the pause's save.
        let head = try XCTUnwrap(actions.currentManuscript(m.uid))
        let claude = try XCTUnwrap(try actions.writeManuscript(m.uid, body: "Claude's", footnotes: [], base: head.uid, strict: true))
        s.refresh(actions)
        XCTAssertTrue(s.save(actions), "the save goes in from its own base")
        XCTAssertTrue(s.hasTwoVersions)
        s.text = "Base A, then ten minutes of B"; s.typed()
        XCTAssertTrue(s.save(actions), "two versions never stop a save")   // the page going: onDisappear saves
        XCTAssertTrue(actions.manuscriptRevisions(m.uid).contains { $0.body == "Base A, then ten minutes of B" })
        s.text = "Base A, then ten minutes of B and C"; s.typed()
        try s.keep(claude.uid, actions)
        XCTAssertTrue(actions.manuscriptRevisions(m.uid).contains { $0.body == "Base A, then ten minutes of B and C" },
                      "what was typed is in Earlier Versions…")
        XCTAssertEqual(actions.manuscriptHeads(m.uid).count, 1)
        XCTAssertEqual(actions.currentManuscript(m.uid)?.body, "Claude's")
        XCTAssertEqual(s.text, "Claude's")
        XCTAssertFalse(s.isDirty)
    }

    func testChoosingTheVersionTypedOnGoesOnFromTheTypedWords() throws {
        let m = try actions.makeManuscript(title: "S", body: "Base")
        let s = ManuscriptSession(uid: m.uid); s.load(actions)
        let head = try XCTUnwrap(actions.currentManuscript(m.uid))
        _ = try actions.writeManuscript(m.uid, body: "Elsewhere", footnotes: [], base: head.uid)
        s.text = "Mine"; s.typed()
        XCTAssertTrue(s.save(actions))
        s.refresh(actions)
        let mine = try XCTUnwrap(s.heads.first { $0.body == "Mine" })
        s.text = "Mine, and more"; s.typed()
        try s.keep(mine.uid, actions)
        XCTAssertEqual(actions.manuscriptHeads(m.uid).count, 1)
        XCTAssertEqual(actions.currentManuscript(m.uid)?.body, "Mine, and more")
        XCTAssertEqual(s.text, "Mine, and more")
    }

    /// Review P1: on the Mac, quitting changes no scene phase and runs no onDisappear. The quit's
    /// flush (AppModel.flushAllUnsaved, from willTerminate) saves every open session itself.
    func testQuittingSavesAnOpenManuscriptAndPreparationWithoutTheirPages() throws {
        model.writing.recoveryFolder = folder
        let m = try actions.makeManuscript(title: "Q", body: "Start")
        let prep = try actions.makeSermonPrep(passage: PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2))
        let s = model.writing.manuscriptSession(m.uid); s.load(actions)
        let p = model.writing.prepSession(prep.uid); p.load(actions)
        s.text = "Start, typed just before ⌘Q"; s.typed()
        p.texts[.focus] = "A focus typed before ⌘Q"; p.typed()
        XCTAssertTrue(FileManager.default.fileExists(atPath: WritingRecovery.manuscript(folder, m.uid).path), "kept as it's typed")
        AppModel.flushAllUnsaved()
        XCTAssertEqual(actions.currentManuscript(m.uid)?.body, "Start, typed just before ⌘Q")
        XCTAssertEqual(actions.sermonPrepTexts(prep.uid)[.focus]?.text, "A focus typed before ⌘Q")
        XCTAssertFalse(FileManager.default.fileExists(atPath: WritingRecovery.manuscript(folder, m.uid).path), "saved: the file goes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: WritingRecovery.prep(folder, prep.uid).path))
    }

    /// Review P1: a crash or a jetsam kill before any save. The words come back when it opens again,
    /// unsaved, on the revision they were typed on.
    func testUnsavedWordsComeBackAfterACrash() throws {
        let m = try actions.makeManuscript(title: "C", body: "Start")
        let url = WritingRecovery.manuscript(folder, m.uid)
        let base = try XCTUnwrap(actions.currentManuscript(m.uid))
        do {
            let s = ManuscriptSession(uid: m.uid); s.recoveryURL = url; s.load(actions)
            _ = s.insert(quote("kept words"), at: nil)
            s.text += " and a paragraph"; s.typed()
            s.keepRecovery(now: true)
            // The app dies here: no save.
        }
        let again = ManuscriptSession(uid: m.uid); again.recoveryURL = url; again.load(actions)
        XCTAssertTrue(again.text.hasSuffix(" and a paragraph"))
        XCTAssertEqual(again.footnotes.count, 1)
        XCTAssertTrue(again.isDirty)
        XCTAssertEqual(again.base, base.uid)
        XCTAssertEqual(again.status, "Brought back words that weren't saved")
        XCTAssertTrue(again.save(actions))
        XCTAssertEqual(actions.currentManuscript(m.uid)?.footnotes.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testARefusedSaveKeepsTheWordsInTheRecoveryFile() throws {
        let m = try actions.makeManuscript(title: "T", body: "Start")
        let url = WritingRecovery.manuscript(folder, m.uid)
        let s = ManuscriptSession(uid: m.uid); s.recoveryURL = url; s.load(actions)
        try actions.trashManuscript(m.uid)
        s.text = "Typed into a manuscript in Trash"
        XCTAssertFalse(s.save(actions))
        XCTAssertEqual(StudyDrafts.read(WritingRecovery.Manuscript.self, url)?.text, "Typed into a manuscript in Trash")
    }

    /// Review: the preparation's Manuscript step and the manuscript's own tab share one session, so
    /// one device never makes "Edited on two devices" with itself.
    func testOneSessionPerManuscriptInAWindow() throws {
        model.writing.recoveryFolder = folder
        let m = try actions.makeManuscript(title: "One", body: "x")
        let a = model.writing.manuscriptSession(m.uid)
        XCTAssertTrue(a === model.writing.manuscriptSession(m.uid))
        let p = try actions.makeSermonPrep(passage: PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2))
        XCTAssertTrue(model.writing.prepSession(p.uid) === model.writing.prepSession(p.uid))
    }

    func testAddingTheSameClippingTwicePutsTheCursorAfterTheNewMarker() {
        let first = ManuscriptFootnotes.insert(quote("w"), into: "A B C", footnotes: [], at: 1..<1)
        XCTAssertEqual(first.body, "A “w”[^1] B C")
        let at = "A “w”[^1] B".count
        let second = ManuscriptFootnotes.insert(quote("w"), into: first.body, footnotes: first.footnotes, at: at..<at)
        XCTAssertEqual(second.body, "A “w”[^1] B “w”[^2] C")
        XCTAssertEqual(second.cursor, "A “w”[^1] B “w”[^2]".count)
    }

    func testTrashRestoreTitleLimitAndNoDelete() throws {
        let m = try actions.makeManuscript(title: "Gone and back", body: "Words")
        try actions.trashManuscript(m.uid)
        XCTAssertTrue(actions.manuscripts().isEmpty)
        XCTAssertNotNil(actions.manuscript(m.uid)?.deletedAt)
        XCTAssertThrowsError(try actions.writeManuscript(m.uid, body: "x", footnotes: [], base: nil))
        try actions.trashManuscript(m.uid, restore: true)
        XCTAssertNil(actions.manuscript(m.uid)?.deletedAt)
        XCTAssertEqual(actions.manuscript(m.uid)?.stateVersion, 2)
        XCTAssertEqual(actions.manuscriptRevisions(m.uid).count, 1)
        let tooLong = String(repeating: "a", count: Manuscripts.maxCharacters + 1)
        XCTAssertThrowsError(try actions.writeManuscript(m.uid, body: tooLong, footnotes: [], base: actions.currentManuscript(m.uid)?.uid))
    }

    func testTrayGathersNotebookTagAndCollectionLeavingTrashOut() throws {
        let chapter = try XCTUnwrap(model.library.chapter("Example", 1))
        let anchor = try StudyActions.anchor(in: chapter, start: 1, end: 1)
        let nb = try actions.notebook(named: "Research")
        let kept = try actions.newNote(anchor, body: "My kept thought", notebookUID: nb.uid)
        let gone = try actions.newNote(anchor, body: "A thought in Trash", notebookUID: nb.uid)
        try actions.trash(gone)
        let tagged = try actions.newNote(anchor, body: "Tagged thought", tags: ["grace"])
        let tag = try XCTUnwrap(actions.fetch(Tag.self).first { $0.name == "grace" })
        let c = try actions.makeClippingCollection(title: "Quotes")
        let card = try actions.keepClipping(collection: c.uid, excerpt: "Invented excerpt", source: invented)
        let m = try actions.makeManuscript(title: "Tray")
        try actions.setManuscriptTray(m.uid, [.init(kind: "notebook", uid: nb.uid), .init(kind: "tag", uid: tag.uid), .init(kind: "collection", uid: c.uid)])
        let items = actions.manuscriptTrayItems(try XCTUnwrap(actions.manuscript(m.uid)).tray)
        XCTAssertEqual(Set(items.map(\.id)), ["note/" + kept.uid, "note/" + tagged.uid, "clipping/" + card.uid])
        let noteItem = try XCTUnwrap(items.first { $0.id == "note/" + kept.uid })
        XCTAssertEqual(noteItem.insert.style, .plain)
        XCTAssertEqual(noteItem.insert.footnote.sourceText, "Your note on Example 1:1")
        XCTAssertEqual(items.first { $0.kind == "clipping" }?.insert.footnote.clippingUID, card.uid)
        XCTAssertThrowsError(try actions.setManuscriptTray(m.uid, [.init(kind: "bogus", uid: "x")]))
    }

    func testAddToManuscriptWithNoEditorGoesAtTheEndAndSays() throws {
        let m = try actions.makeManuscript(title: "Target", body: "Start.")
        model.addToManuscript(m.uid, quote("added"))
        XCTAssertEqual(actions.currentManuscript(m.uid)?.body, "Start. “added”[^1]")
        XCTAssertEqual(model.message, "Added to the end of Target")
        // With an editor showing it, the words wait for its cursor instead.
        model.writing.editorAppeared(m.uid)
        model.addToManuscript(m.uid, quote("queued"))
        XCTAssertEqual(model.writing.queued[m.uid]?.count, 1)
        XCTAssertEqual(model.message, "Added to Target")
        XCTAssertEqual(model.manuscriptTargets().first?.uid, m.uid)
    }

    // MARK: Archive and CloudKit

    func testExportThenImportIsTheIdentity() throws {
        let m = try actions.makeManuscript(title: "Archive", body: "Base")
        let base = try XCTUnwrap(actions.currentManuscript(m.uid))
        let put = ManuscriptFootnotes.insert(quote("words"), into: "Mine", footnotes: [])
        _ = try actions.writeManuscript(m.uid, body: put.body, footnotes: put.footnotes, base: base.uid)
        _ = try actions.writeManuscript(m.uid, body: "Theirs", footnotes: [], base: base.uid)
        let gone = try actions.makeManuscript(title: "In Trash", body: "x")
        try actions.trashManuscript(gone.uid)
        let prep = try actions.makeSermonPrep(passage: PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2))
        _ = try actions.writeSermonPrep(prep.uid, field: .subject, text: "What it's about", base: nil)
        try actions.prepManuscript(prep)
        let first = try sections(container.mainContext)

        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertGreaterThan(try Manuscripts.importRows(first.0, context: other.mainContext), 0)
        XCTAssertGreaterThan(try SermonPreps.importRows(first.1, context: other.mainContext), 0)
        try other.mainContext.save()
        let second = try sections(other.mainContext)
        XCTAssertEqual(TopicStudies.json(first.0), TopicStudies.json(second.0))
        XCTAssertEqual(TopicStudies.json(first.1), TopicStudies.json(second.1))
        // Importing again adds nothing.
        XCTAssertEqual(try Manuscripts.importRows(first.0, context: other.mainContext), 0)
        XCTAssertEqual(StudyActions(context: other.mainContext).manuscriptHeads(m.uid).count, 2)
    }

    /// Review nit: the Python reader (server/writing.py) and the web restore were tested only on
    /// hand-written JSON. tests/fixtures/writing-sections.json is shared with tests/test_writing.py:
    /// Swift imports it, exports it again, and every row and footnote must keep the fixture's keys
    /// and values, so a renamed key on either side fails one suite.
    func testTheArchiveSectionsMatchTheSharedFixture() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../tests/fixtures/writing-sections.json").standardizedFileURL
        let fixture = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let manuscripts = try XCTUnwrap(fixture["manuscripts"] as? [String: Any])
        let preps = try XCTUnwrap(fixture["sermon_prep"] as? [String: Any])
        XCTAssertGreaterThan(try Manuscripts.importRows(manuscripts, context: container.mainContext), 0)
        XCTAssertGreaterThan(try SermonPreps.importRows(preps, context: container.mainContext), 0)
        try container.mainContext.save()
        let note = try XCTUnwrap(actions.manuscriptRevisions("m1").first { $0.uid == "r1" }?.footnotes.first { $0.noteUID != nil })
        XCTAssertEqual(note.noteUID, "n1"); XCTAssertEqual(note.noteTitle, "A made-up note"); XCTAssertEqual(note.notePlace, "Example 1:1")
        let out = try sections(container.mainContext)

        func rows(_ section: [String: Any], _ key: String) -> [String: [String: Any]] {
            Dictionary(uniqueKeysWithValues: ((section[key] as? [[String: Any]]) ?? []).compactMap { r in (r["id"] as? String).map { ($0, r) } })
        }
        func sameKeys(_ section: String, _ key: String, _ given: [String: Any], _ written: [String: Any]) {
            let a = rows(given, key), b = rows(written, key)
            XCTAssertEqual(Set(a.keys), Set(b.keys), "\(section).\(key): every row comes back")
            for (id, row) in a { XCTAssertEqual(Set(row.keys), Set((b[id] ?? [:]).keys), "\(section).\(key) \(id): the same keys") }
        }
        sameKeys("manuscripts", "manuscripts", manuscripts, out.0)
        sameKeys("manuscripts", "revisions", manuscripts, out.0)
        sameKeys("sermon_prep", "preps", preps, out.1)
        sameKeys("sermon_prep", "revisions", preps, out.1)
        // Footnotes come back as they were given (Swift's own keys: noteUID, clippingUID, the source's).
        let given = rows(manuscripts, "revisions"), written = rows(out.0, "revisions")
        for (id, row) in given {
            XCTAssertEqual(TopicStudies.json(row["footnotes"] ?? []), TopicStudies.json(written[id]?["footnotes"] ?? []), "revision \(id)'s footnotes")
        }
    }

    /// The whole study's backup restores on a fresh device with manuscripts and preparations in it:
    /// the verified restore once refused both sections ("not supported for a verified restore"),
    /// which stopped every restore of a study holding either.
    func testAVerifiedFreshRestoreKeepsManuscriptsAndPreparations() throws {
        let m = try actions.makeManuscript(title: "Restored", body: "Base")
        let base = try XCTUnwrap(actions.currentManuscript(m.uid))
        let put = ManuscriptFootnotes.insert(quote("words"), into: "Mine", footnotes: [])
        _ = try actions.writeManuscript(m.uid, body: put.body, footnotes: put.footnotes, base: base.uid)
        try actions.trashManuscript(try actions.makeManuscript(title: "In Trash", body: "x").uid)
        let prep = try actions.makeSermonPrep(passage: PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2))
        _ = try actions.writeSermonPrep(prep.uid, field: .subject, text: "What it's about", base: nil)
        try actions.prepManuscript(prep)
        let data = try StudyExport.data(container.mainContext)
        XCTAssertNoThrow(try WebImport.validateRestoreSections(data))

        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: model.library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(restored.manuscripts(trash: true).count, 3)
        XCTAssertEqual(restored.currentManuscript(m.uid)?.footnotes.count, 1)
        XCTAssertEqual(restored.sermonPrepTexts(prep.uid)[.subject]?.text, "What it's about")
    }

    /// Two revisions within one millisecond keep one order through export and import (the archive
    /// writes times to the millisecond; ordering by the stored time flipped them after a restore).
    func testRevisionsInOneMillisecondKeepTheirArchiveOrder() throws {
        let m = try actions.makeManuscript(title: "Same moment")
        let t = Date(timeIntervalSince1970: 1_800_000_000.1231)
        container.mainContext.insert(ManuscriptRevision(uid: "b-later-uid", manuscriptUID: m.uid, parentUID: nil, body: "first", createdAt: t))
        container.mainContext.insert(ManuscriptRevision(uid: "a-earlier-uid", manuscriptUID: m.uid, parentUID: nil, body: "second", createdAt: t.addingTimeInterval(0.0002)))
        try container.mainContext.save()
        let first = try Manuscripts.exportRows(container.mainContext)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try Manuscripts.importRows(first, context: other.mainContext)
        try other.mainContext.save()
        XCTAssertEqual(TopicStudies.json(first), TopicStudies.json(try Manuscripts.exportRows(other.mainContext)))
        XCTAssertEqual((first["revisions"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["a-earlier-uid", "b-later-uid"])
    }

    private func sections(_ context: ModelContext) throws -> ([String: Any], [String: Any]) {
        (try Manuscripts.exportRows(context), try SermonPreps.exportRows(context))
    }

    func testTheFourModelsAreCloudKitSafe() throws {
        let schema = Schema([Manuscript.self, ManuscriptRevision.self, SermonPrep.self, SermonPrepRevision.self])
        XCTAssertEqual(schema.entities.count, 4)
        for entity in schema.entities {
            XCTAssertTrue(entity.relationships.isEmpty, entity.name)
            for attribute in entity.attributes {
                XCTAssertFalse(attribute.isUnique, "\(entity.name).\(attribute.name)")
                XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, "\(entity.name).\(attribute.name) needs a default")
            }
        }
        XCTAssertTrue(StudySchema.models.contains { $0 == Manuscript.self })
        XCTAssertTrue(StudySchema.models.contains { $0 == SermonPrepRevision.self })
    }
}
