import AppKit
import SwiftData
import XCTest

/// Lane H of the newcomer walkthrough (docs/native-plan.md, the sermon extras decision): page
/// templates (idea 31), the church's outline kept with a sermon (idea 32), and the resume card
/// for the sermon another device was in (idea 48). Two in-memory stores stand in for two devices,
/// with records copied between them as CloudKit would (AcrossDevicesTests does the same for lane E).
@MainActor
final class SermonExtrasTests: XCTestCase {
    var library: Library!
    var folder: URL!

    override func setUp() async throws {
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-lane-h-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Kept for the test's length: a context doesn't keep its container alive.
    var containers: [ModelContainer] = []

    func store() throws -> ModelContainer {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        containers.append(container)
        return container
    }

    func model(_ container: ModelContainer) -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-lane-h-\(UUID().uuidString)")!,
                             keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.continuity.folder = folder
        return model
    }

    // MARK: Templates (idea 31)

    func testBuiltInTemplatesAreConfigurationAndShapeTheFirstPage() throws {
        let m = model(try store())
        let all = m.pageTemplates()
        XCTAssertEqual(all.map(\.name), ["Blank", "Outline", "Points / Questions / Application"], "from shared/sermon-templates.json")
        XCTAssertNil(all[0].page, "Blank: the page as this device makes it")
        let pqa = try XCTUnwrap(m.actions.pageTemplate("points / questions / application"), "found by name, any case")
        let page = try XCTUnwrap(pqa.page)
        XCTAssertEqual(page.paper, "lined")
        XCTAssertTrue(page.strokes.isEmpty)
        XCTAssertEqual(page.texts.map(\.text), ["Points", "Questions", "Application"])
        XCTAssertTrue(page.texts.allSatisfy { $0.locked && $0.bold }, "printed on the page: the lasso leaves them, Unlock frees them")
        XCTAssertEqual(page.texts.map(\.y), [40, 1000, 1960], "three times eight ruled lines of room under each (2026-10-28)")
        XCTAssertEqual(page.height, 3820, "2920 for the headings' room, and three presses of Add room below (2026-11-09)")
        XCTAssertEqual(page.width, SermonTemplates.blankWidth)
        XCTAssertNoThrow(try DrawingFormat.checked(page), "a page the study can save")
        XCTAssertEqual(pqa.typed, "**Points**\n\n\n**Questions**\n\n\n**Application**\n\n")
        // Untouched, it isn't new ink: Close closes, nothing is saved.
        XCTAssertFalse(DrawingController.modified(page, from: page, baseline: nil, baselineTexts: nil))
        var written = page
        written.strokes = [.init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [200, 110, 0.5]])]
        XCTAssertTrue(DrawingController.modified(written, from: page, baseline: nil, baselineTexts: nil))
    }

    func testTheSermonButtonStartsOnThisDevicesTemplate() throws {
        let m = model(try store())
        XCTAssertEqual(m.defaultSermonTemplateID, SermonTemplates.blankID, "Blank until one is chosen")
        m.startSermonCapture()
        XCTAssertEqual(m.drawing?.initial?.height, SermonTemplates.blankHeight, "three times the usual new page (the author, 2026-10-28)")
        XCTAssertEqual(m.drawing?.initial?.texts.count, 0, "Blank: as before")
        XCTAssertEqual(m.drawing?.initial?.width, SermonTemplates.blankWidth, "three presses of Add room to the right")
        m.drawing = nil
        m.editing = nil
        // A blank study or discussion page starts the same size as the capture's.
        XCTAssertTrue(m.addSermonPage(part: "discussion", handwritten: true))
        XCTAssertEqual(m.drawing?.initial?.width, SermonTemplates.blankWidth)
        XCTAssertEqual(m.drawing?.initial?.height, SermonTemplates.blankHeight)
        m.drawing = nil
        m.editing = nil
        m.closeSermon()
        m.defaultSermonTemplateID = "builtin:points-questions-application"
        m.startSermonCapture()
        let sermon = try XCTUnwrap(m.currentSermon)
        XCTAssertEqual(m.drawing?.initial?.texts.map(\.text), ["Points", "Questions", "Application"])
        XCTAssertEqual(m.editing?.anchor.resource, sermon.resource)
        XCTAssertTrue(m.actions.items(in: sermon).isEmpty)
        m.drawing = nil
        m.closeSermon()
        // Another for once, by name.
        m.startSermonCapture(template: "Outline")
        XCTAssertEqual(m.drawing?.initial?.texts.first?.text, "Big idea")
        XCTAssertEqual(m.defaultSermonTemplateID, "builtin:points-questions-application", "a template passed in doesn't change the device's")
    }

    func testATypedPageStartsWithTheHeadingsAndSavesIntoTheSermon() throws {
        let m = model(try store())
        let sermon = try m.actions.startSermon(title: "Held by God", heldOn: m.today)
        m.openSermon(sermon.uid)
        XCTAssertTrue(m.addSermonPage(template: "builtin:points-questions-application"))
        XCTAssertEqual(m.editing?.body, "**Points**\n\n\n**Questions**\n\n\n**Application**\n\n")
        XCTAssertNotEqual(m.editing?.body, m.editing?.original, "the headings are words not yet saved")
        m.editorText = "**Points**\nGod works all things together.\n\n**Questions**\nWho are \"the called\"?"
        m.save()
        let items = m.actions.items(in: sermon)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(m.actions.body(items[0].note).hasPrefix("**Points**"))
    }

    func testEditingABuiltInKeepsItAsHisAndRemovingPutsItBack() throws {
        let container = try store()
        let m = model(container)
        let saved = try m.actions.saveSermonTemplate(name: "Outline", paper: "grid", headings: ["Text", "  Points  ", "", "Prayer"], editing: "builtin:outline")
        XCTAssertEqual(saved.id, "builtin:outline", "still the built-in's place in the list")
        XCTAssertTrue(saved.edited)
        XCTAssertEqual(saved.headings, ["Text", "Points", "Prayer"], "spaces run together, empty lines dropped")
        XCTAssertEqual(saved.paper, "grid")
        let records = m.actions.sermonTemplateRecords()
        XCTAssertEqual(records.map(\.builtIn), ["outline"], "a synced record stands in for the built-in")
        XCTAssertEqual(m.pageTemplates().map(\.name), ["Blank", "Outline", "Points / Questions / Application"])
        try m.actions.removeSermonTemplate("builtin:outline")
        XCTAssertEqual(m.actions.pageTemplate("Outline")?.headings, ["Big idea", "1.", "2.", "3.", "Take home"], "the original back")
        XCTAssertEqual(m.actions.sermonTemplateRecords(inTrash: true).count, 1, "removed, never deleted")
        XCTAssertThrowsError(try m.actions.removeSermonTemplate("builtin:outline"), "a built-in itself stays")
        try m.actions.restoreSermonTemplate(try XCTUnwrap(m.actions.sermonTemplateRecords(inTrash: true).first))
        XCTAssertEqual(m.actions.pageTemplate("Outline")?.paper, "grid")
    }

    func testHisOwnTemplatesHaveUniqueNamesAndSync() throws {
        let mac = try store(), ipad = try store()
        let m = model(mac)
        let made = try m.actions.saveSermonTemplate(name: "Sunday sheet", paper: "lined", headings: ["Text", "Big idea", "Pray"])
        XCTAssertFalse(made.isBuiltIn)
        _ = try m.actions.saveSermonTemplate(name: "sunday SHEET", paper: "plain", headings: ["Text"])
        XCTAssertEqual(m.actions.sermonTemplateRecords().count, 1, "the same name (any case) changes that one")
        XCTAssertEqual(m.actions.pageTemplate("Sunday sheet")?.paper, "plain")
        XCTAssertThrowsError(try m.actions.saveSermonTemplate(name: "Outline", paper: "", headings: [], editing: made.id), "a built-in's name is taken")
        XCTAssertThrowsError(try m.actions.saveSermonTemplate(name: "Long", paper: "", headings: (1...13).map { "H\($0)" }))
        XCTAssertThrowsError(try m.actions.saveSermonTemplate(name: "Odd", paper: "dots", headings: []))
        // On the iPad it's there by name; which one starts sermons stays each device's own.
        try copyTemplates(mac, ipad)
        let other = model(ipad)
        m.defaultSermonTemplateID = made.id
        XCTAssertEqual(other.pageTemplates().last?.name, "Sunday sheet")
        XCTAssertEqual(other.defaultSermonTemplateID, SermonTemplates.blankID)
        // Removed: restorable, and a device that chose it starts on Blank meanwhile.
        try m.actions.removeSermonTemplate(made.id)
        XCTAssertEqual(m.defaultSermonTemplateID, SermonTemplates.blankID)
        try m.actions.restoreSermonTemplate(try XCTUnwrap(m.actions.sermonTemplateRecords(inTrash: true).first))
        XCTAssertEqual(m.defaultSermonTemplateID, made.id)
    }

    func copyTemplates(_ from: ModelContainer, _ to: ModelContainer) throws {
        for t in try from.mainContext.fetch(FetchDescriptor<SermonTemplate>()) {
            let copy = SermonTemplate(uid: t.uid, name: t.name, builtIn: t.builtIn, paper: t.paper, headings: t.headings)
            copy.createdAt = t.createdAt
            copy.updatedAt = t.updatedAt
            copy.deletedAt = t.deletedAt
            to.mainContext.insert(copy)
        }
        try to.mainContext.save()
    }

    // MARK: Outlines (idea 32)

    /// A made-up one-page PDF (a box, no words) and a made-up picture: never a church's file. Made
    /// once, so it's the same bytes each time (a PDF carries its making's date and ID).
    static func madeUpPDF() -> Data { madeUp }
    private static let madeUp: Data = {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 0.3, alpha: 1))
        context.fill(CGRect(x: 40, y: 300, width: 220, height: 30))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }()

    static func madeUpPicture() throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testPastedWordsAreJustTextKeptWithTheSermon() throws {
        let m = model(try store())
        let sermon = try XCTUnwrap(m.startNewSermon(title: "Held by God"))
        let outline = try m.actions.attachOutline(to: sermon, text: "I. All things work together\r\nII. For good\n\nIII. To those who love God\n")
        XCTAssertEqual([outline.kind, outline.name, outline.contentType], ["text", "Pasted outline", "public.plain-text"])
        XCTAssertEqual(outline.text, "I. All things work together\nII. For good\n\nIII. To those who love God")
        XCTAssertEqual(outline.about, "Pasted · 3 lines")
        XCTAssertTrue(outline.data.isEmpty, "words are text, not a file")
        XCTAssertEqual(try m.actions.attachOutline(to: sermon, text: outline.text).uid, outline.uid, "the same words again are that outline")
        XCTAssertThrowsError(try m.actions.attachOutline(to: sermon, text: "   "))
        try m.actions.remove(outline)
        XCTAssertTrue(m.actions.outlines(of: sermon).isEmpty)
        XCTAssertEqual(m.actions.outlines(of: sermon, removed: true).count, 1, "taken off, never deleted")
        try m.actions.remove(outline, restore: true)
        XCTAssertEqual(m.actions.outlines(of: sermon).map(\.uid), [outline.uid])
        try m.actions.rename(outline, to: "  Bulletin  outline ")
        XCTAssertEqual(outline.name, "Bulletin outline")
    }

    func testFilesAreKeptAsTheyCameAndKnownByTheirBytes() throws {
        let m = model(try store())
        let sermon = try XCTUnwrap(m.startNewSermon(title: "Held by God"))
        let pdf = try m.actions.attachOutline(to: sermon, file: Self.madeUpPDF(), name: "outline.pdf")
        XCTAssertEqual([pdf.kind, pdf.contentType], ["file", SermonOutlines.pdf])
        XCTAssertTrue(pdf.isPDF)
        XCTAssertEqual(pdf.byteCount, pdf.data.count)
        XCTAssertEqual(pdf.sha256, SermonOutlines.sha256(Self.madeUpPDF()))
        let picture = try m.actions.attachOutline(to: sermon, file: try Self.madeUpPicture(), name: "bulletin.txt")
        XCTAssertEqual(picture.contentType, "public.png", "what it is comes from its bytes, not its name")
        XCTAssertTrue(picture.isPicture)
        XCTAssertNotNil(NSImage(data: picture.data))
        XCTAssertEqual(try m.actions.attachOutline(to: sermon, file: Self.madeUpPDF(), name: "again").uid, pdf.uid, "the same file is that one")
        // A text file is its words; anything else is refused, as is a file over 10 MB.
        let text = try m.actions.attachOutline(to: sermon, file: Data("1. Called\n2. Kept".utf8), name: "points.txt")
        XCTAssertEqual([text.kind, text.name, text.text], ["text", "points", "1. Called\n2. Kept"])
        XCTAssertThrowsError(try m.actions.attachOutline(to: sermon, file: Data([0x00, 0x01, 0xFE, 0xFF, 0x00]), name: "odd.bin"))
        var big = Data("%PDF-1.4\n".utf8)
        big.append(Data(count: SermonOutlines.mostBytes))
        XCTAssertThrowsError(try m.actions.attachOutline(to: sermon, file: big, name: "huge.pdf"))
        XCTAssertEqual(m.actions.outlines(of: sermon).map(\.uid), [pdf.uid, picture.uid, text.uid], "in the order kept")
        // Taken off and kept again: the same record comes back.
        try m.actions.remove(pdf)
        XCTAssertEqual(try m.actions.attachOutline(to: sermon, file: Self.madeUpPDF(), name: "x").uid, pdf.uid)
        XCTAssertNil(pdf.removedAt)
    }

    func testAnOutlineReadsBesideTheTextAndClosesBackToTheColumnsBefore() throws {
        let m = model(try store())
        let sermon = try XCTUnwrap(m.startNewSermon(title: "Held by God"))
        let outline = try m.actions.attachOutline(to: sermon, text: "I. Called")
        m.besideColumns = ["matthew-henry", "calvin"]
        m.besideOpen = false
        m.showOutline(outline.uid)
        XCTAssertEqual(m.besideColumns, ["outline:\(outline.uid)"])
        // An outline alone isn't "the commentary": ⌥⌘C and the head's Commentary stay off (E3).
        XCTAssertFalse(m.besideOpen)
        XCTAssertEqual(m.outlineBeside, outline.uid)
        XCTAssertTrue(m.besideCovered().isEmpty, "not a commentary: no marks on verse numbers")
        let second = try m.actions.attachOutline(to: sermon, text: "Handout")
        m.showOutline(second.uid)
        XCTAssertEqual(m.besideTabs.ids, ["outline:\(second.uid)"], "one outline at a time")
        m.closeOutline()
        // On the Mac and the iPad its tab goes; the commentaries put away before come back with ⌥⌘C.
        XCTAssertFalse(m.besideOpen)
        m.besideOpen = true
        XCTAssertEqual(Set(m.besideColumns), ["matthew-henry", "calvin"], "the columns before the first outline")
        XCTAssertEqual(OutlineColumn.parse("outline:abc"), "abc")
        XCTAssertNil(OutlineColumn.parse("handwriting:abc#0"))
        XCTAssertTrue(OutlineColumn.isPersonal("handwriting:abc#0"))
    }

    func testOutlinesAndTemplatesGoThroughTheArchive() throws {
        let container = try store()
        let m = model(container)
        let sermon = try XCTUnwrap(m.startNewSermon(title: "Held by God"))
        let pdf = try m.actions.attachOutline(to: sermon, file: Self.madeUpPDF(), name: "Bulletin")
        let words = try m.actions.attachOutline(to: sermon, text: "I. Called")
        try m.actions.remove(words)
        _ = try m.actions.saveSermonTemplate(name: "Sunday sheet", paper: "lined", headings: ["Text", "Pray"])
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let section = try XCTUnwrap(archive["sermon_study"] as? [String: Any])
        let outlines = try XCTUnwrap(section["outlines"] as? [[String: Any]])
        XCTAssertEqual(outlines.map { $0["kind"] as? String }, ["file", "text"])
        XCTAssertEqual(outlines[0]["data"] as? String, Self.madeUpPDF().base64EncodedString())
        XCTAssertNotNil(outlines[1]["removed_at"] as? String)
        XCTAssertEqual((section["templates"] as? [[String: Any]])?.first?["headings"] as? [String], ["Text", "Pray"])
        let other = try store()
        _ = try WebImport.run(data, context: other.mainContext, library: library)
        let back = model(other)
        let restored = try XCTUnwrap(back.actions.outline(pdf.uid))
        XCTAssertEqual(restored.data, pdf.data)
        XCTAssertEqual(back.actions.outline(words.uid)?.removedAt != nil, true)
        XCTAssertEqual(back.actions.pageTemplate("Sunday sheet")?.headings, ["Text", "Pray"])
        // A file whose bytes don't match their checksum is left out, not kept damaged.
        var damaged = archive
        var rows = outlines
        rows[0]["data"] = Data("%PDF-1.4 something else".utf8).base64EncodedString()
        rows[0]["id"] = "damaged"
        var damagedSection = section
        damagedSection["outlines"] = [rows[0]]
        damaged["sermon_study"] = damagedSection
        let third = try store()
        _ = try WebImport.run(try JSONSerialization.data(withJSONObject: damaged), context: third.mainContext, library: library)
        XCTAssertNil(model(third).actions.outline("damaged"))
    }

    // MARK: The resume card (idea 48)

    /// CloudKit, record by record, for what this lane reads: sermons, their pages and entries,
    /// sermon and Bible visits, and unfinished work.
    func sync(_ from: ModelContainer, _ to: ModelContainer) throws {
        let a = from.mainContext, b = to.mainContext
        func have<T: PersistentModel>(_ type: T.Type, _ uid: KeyPath<T, String>) throws -> Set<String> { Set(try b.fetch(FetchDescriptor<T>()).map { $0[keyPath: uid] }) }
        var here = try have(SermonSession.self, \.uid)
        for s in try a.fetch(FetchDescriptor<SermonSession>()) where !here.contains(s.uid) {
            let c = SermonSession(uid: s.uid, title: s.title)
            c.heldOn = s.heldOn
            c.mainPassage = s.mainPassage
            c.createdAt = s.createdAt
            b.insert(c)
        }
        here = try have(Note.self, \.uid)
        for n in try a.fetch(FetchDescriptor<Note>()) where !here.contains(n.uid) { b.insert(Note(uid: n.uid, anchor: n.anchor, createdAt: n.createdAt)) }
        here = try have(NoteRevision.self, \.uid)
        for r in try a.fetch(FetchDescriptor<NoteRevision>()) where !here.contains(r.uid) {
            b.insert(NoteRevision(uid: r.uid, noteUID: r.noteUID, parentUID: r.parentUID, body: r.body, createdAt: r.createdAt, merges: r.mergedUIDs, device: r.device))
        }
        let visits = Dictionary(try b.fetch(FetchDescriptor<SermonVisit>()).map { ($0.uid, $0) }, uniquingKeysWith: { x, _ in x })
        for v in try a.fetch(FetchDescriptor<SermonVisit>()) {
            let copy = visits[v.uid] ?? { let c = SermonVisit(deviceID: v.deviceID, device: v.device, sermonUID: v.sermonUID, at: v.visitedAt); b.insert(c); return c }()
            copy.book = v.book; copy.chapter = v.chapter; copy.verse = v.verse; copy.activity = v.activity; copy.part = v.part
            copy.visitedAt = v.visitedAt; copy.visits = v.visits
        }
        here = try have(PassageVisit.self, \.uid)
        for v in try a.fetch(FetchDescriptor<PassageVisit>()) where !here.contains(v.uid) {
            b.insert(PassageVisit(deviceID: v.deviceID, device: v.device, book: v.book, chapter: v.chapter, verse: v.verse, at: v.visitedAt))
        }
        here = try have(WorkInProgress.self, \.uid)
        for w in try a.fetch(FetchDescriptor<WorkInProgress>()) where !here.contains(w.uid) {
            let c = WorkInProgress(uid: w.uid, deviceID: w.deviceID, device: w.device, slot: w.slot)
            c.state = w.state; c.editingJSON = w.editingJSON; c.noteUID = w.noteUID; c.reference = w.reference; c.excerpt = w.excerpt
            c.typed = w.typed; c.ink = w.ink; c.strokes = w.strokes; c.contentHash = w.contentHash; c.updatedAt = w.updatedAt; c.lineage = w.lineage
            b.insert(c)
        }
        try b.save()
    }

    /// The Mac, just opened: it keeps places and offers others' for a while.
    func opened(_ container: ModelContainer) -> AppModel {
        let m = model(container)
        m.continuity.keepsPlaces = true
        m.continuity.activeSince = .now
        return m
    }

    func testTheSermonAnotherDeviceWasInIsOfferedWithItsPlace() throws {
        let ipad = try store(), mac = try store()
        let ipadActions = StudyActions(context: ipad.mainContext, device: "iPad")
        let sermon = try ipadActions.startSermon(title: "Held by God", heldOn: Day.string(.now),
                                                 passage: PassageRef(book: "Example", chapter: 1, verse: 1, endChapter: nil, endVerse: 4))
        try ipadActions.addPage(to: sermon, body: "Sunday's page")
        let at = Date().addingTimeInterval(-600)
        try ipadActions.visit(book: "Example", chapter: 1, verse: 3, deviceID: "ipad", at: at)
        try ipadActions.sermonVisit(sermon.uid, book: "Example", chapter: 1, verse: 3, writing: "capture", deviceID: "ipad", at: at)
        try sync(ipad, mac)
        let m = opened(mac)
        m.location = .init(book: "Example", chapter: 1)
        try StudyActions(context: mac.mainContext).visit(book: "Example", chapter: 1, verse: 0, deviceID: Device.id, at: Date().addingTimeInterval(-7200))
        let offer = try XCTUnwrap(m.sermonResumeOffer())
        XCTAssertEqual(m.resumeTitle(offer), "Continue today’s “Held by God” from the iPad")
        XCTAssertEqual(m.resumeDetail(offer).components(separatedBy: " · ").prefix(2), ["Writing in Sermon capture", "beside Example 1:3"])
        XCTAssertNil(m.sermonUID, "nothing moves by itself")
        m.answerResume(offer, go: true)
        XCTAssertEqual(m.currentSermon?.uid, sermon.uid)
        XCTAssertTrue(m.showingSermon)
        XCTAssertEqual(m.selection?.start, 3, "the reader at the verse read beside it")
        XCTAssertNil(m.sermonResumeOffer(), "answered")
        XCTAssertNil(m.placeOffer(), "and the place card it stood in for")
    }

    func testKeepThisDevicesPlaceAnswersBothAndMovesNothing() throws {
        let ipad = try store(), mac = try store()
        let ipadActions = StudyActions(context: ipad.mainContext, device: "iPad")
        let sermon = try ipadActions.startSermon(title: "Held by God", heldOn: Day.string(.now.addingTimeInterval(-86_400)))
        try ipadActions.visit(book: "Example", chapter: 1, verse: 2, deviceID: "ipad", at: Date().addingTimeInterval(-300))
        try ipadActions.sermonVisit(sermon.uid, book: "Example", chapter: 1, verse: 2, deviceID: "ipad", at: Date().addingTimeInterval(-300))
        try sync(ipad, mac)
        let m = opened(mac)
        m.location = .init(book: "Example", chapter: 1)
        m.selection = .init(start: 4, end: 4)
        let offer = try XCTUnwrap(m.sermonResumeOffer())
        XCTAssertEqual(m.resumeTitle(offer), "Continue yesterday’s “Held by God” from the iPad")
        XCTAssertEqual(m.resumeDetail(offer).components(separatedBy: " · ").first, "Beside Example 1:2", "reading in it, not writing")
        m.answerResume(offer, go: false)
        XCTAssertNil(m.sermonResumeOffer())
        XCTAssertNil(m.placeOffer())
        XCTAssertNil(m.sermonUID)
        XCTAssertEqual(m.selection?.start, 4)
        // A newer visit there is offered again; offers off for this device: nothing.
        try ipadActions.sermonVisit(sermon.uid, deviceID: "ipad", at: .now)
        try sync(ipad, mac)
        XCTAssertNotNil(m.sermonResumeOffer())
        m.offersPlaces = false
        XCTAssertNil(m.sermonResumeOffer())
    }

    func testPlainReadingAfterTheSermonIsTheChaptersCardAndOnlyJustAfterOpening() throws {
        let ipad = try store(), mac = try store()
        let ipadActions = StudyActions(context: ipad.mainContext, device: "iPad")
        let sermon = try ipadActions.startSermon(title: "Held by God", heldOn: "2026-09-27")
        try ipadActions.sermonVisit(sermon.uid, deviceID: "ipad", at: Date().addingTimeInterval(-900))
        try ipadActions.visit(book: "Example", chapter: 1, verse: 1, deviceID: "ipad", at: Date().addingTimeInterval(-60))
        try sync(ipad, mac)
        let m = opened(mac)
        m.location = .init(book: "Other", chapter: 1)
        XCTAssertNil(m.sermonResumeOffer(), "the iPad read on after the sermon: lane E's place card")
        XCTAssertNotNil(m.placeOffer())
        // The sermon again later, then: its card, under the same two-minute rule as places.
        try ipadActions.sermonVisit(sermon.uid, deviceID: "ipad", at: .now)
        try sync(ipad, mac)
        let offer = try XCTUnwrap(m.sermonResumeOffer())
        XCTAssertTrue(m.resumeTitle(offer).hasPrefix("Continue “Held by God” (27 Sep)"), m.resumeTitle(offer))
        m.continuity.activeSince = Date().addingTimeInterval(-Continuity.offerWindow - 5)
        XCTAssertNil(m.sermonResumeOffer(), "in use for a while: nothing new is offered")
        XCTAssertNotNil(m.sermonResumeOffer(ignoringWindow: true), "one already showing stays")
        // In that sermon already, or it's in Trash: nothing to offer.
        m.continuity.activeSince = .now
        m.openSermon(sermon.uid)
        XCTAssertNil(m.sermonResumeOffer())
        m.closeSermon()
        try m.actions.trash(try XCTUnwrap(m.actions.sermon(sermon.uid)))
        XCTAssertNil(m.sermonResumeOffer())
    }

    /// The other way round: once this device has read on, or opened a sermon, after the other one wrote, its card goes.
    /// The resume card's screen scene (h-resume) stamps its visits ahead, so this rule is checked only here.
    func testAnOfferGoesAwayOnceThisDeviceHasANewerPlaceOfItsOwn() throws {
        let ipad = try store(), mac = try store()
        let ipadActions = StudyActions(context: ipad.mainContext, device: "iPad")
        let sermon = try ipadActions.startSermon(title: "Held by God", heldOn: "2026-09-27")
        try ipadActions.sermonVisit(sermon.uid, deviceID: "ipad", at: Date().addingTimeInterval(-60))
        try sync(ipad, mac)
        let m = opened(mac)
        XCTAssertNotNil(m.sermonResumeOffer(), "written in on the iPad a minute ago, nothing here since")
        // An older place of this device's own leaves the offer; a newer one takes it away.
        try m.actions.visit(book: "Other", chapter: 1, verse: 0, deviceID: Device.id, at: Date().addingTimeInterval(-120))
        XCTAssertNotNil(m.sermonResumeOffer(), "read here before the iPad wrote")
        try m.actions.visit(book: "Example", chapter: 1, verse: 0, deviceID: Device.id, at: Date().addingTimeInterval(-30))
        XCTAssertNil(m.sermonResumeOffer(), "read here since: he has gone on")
        XCTAssertNil(m.sermonResumeOffer(ignoringWindow: true), "and a card already showing goes")
        // The iPad again, then a sermon's page opened here.
        try ipadActions.sermonVisit(sermon.uid, deviceID: "ipad", at: Date().addingTimeInterval(-20))
        try sync(ipad, mac)
        XCTAssertNotNil(m.sermonResumeOffer(), "written in on the iPad after that")
        try m.actions.sermonVisit(sermon.uid, deviceID: Device.id, at: Date().addingTimeInterval(-10))
        XCTAssertNil(m.sermonResumeOffer(), "a sermon opened here since")
    }

    func testThisDeviceKeepsItsOwnSermonVisits() async throws {
        let container = try store()
        let m = opened(container)
        let sermon = try m.actions.startSermon(title: "Held by God", heldOn: m.today)
        m.openSermon(sermon.uid)
        // Writing a page in it is a visit at once, with the part and the chapter on screen.
        m.selection = .init(start: 2, end: 2)
        XCTAssertTrue(m.addSermonPage(part: "study"))
        m.editorText = "Monday's study"
        m.save()
        let visits = m.actions.sermonVisits()
        XCTAssertEqual(visits.map(\.deviceID), [Device.id])
        XCTAssertEqual([visits[0].activity, visits[0].part, visits[0].book], ["writing", "study", "Example"])
        XCTAssertEqual(visits[0].verse, 2)
        XCTAssertEqual(visits[0].sermonUID, sermon.uid)
        // One record per device and sermon; the newest 20 kept.
        for i in 0..<25 {
            let other = try m.actions.startSermon(title: "Sermon \(i)")
            try m.actions.sermonVisit(other.uid, deviceID: Device.id, at: Date().addingTimeInterval(Double(i - 1000)))
        }
        try m.actions.sermonVisit(sermon.uid, deviceID: Device.id, at: Date().addingTimeInterval(100))
        XCTAssertEqual(m.actions.sermonVisits().count, SermonResume.kept)
        XCTAssertEqual(m.actions.sermonVisits().filter { $0.sermonUID == sermon.uid }.map(\.visits), [2])
        // Leaving the foreground: a sermon that has stayed is written then.
        m.continuity.sermonSince = (sermon.uid, Date().addingTimeInterval(-60))
        m.continuity.sermonTask = Task {}
        m.flushSermonVisit()
        XCTAssertNil(m.continuity.sermonTask)
    }

    func testUnfinishedWorkOnASermonsPageIsNamedForItAndEntersIt() throws {
        let ipad = try store(), mac = try store()
        let ipadActions = StudyActions(context: ipad.mainContext, device: "iPad")
        let sermon = try ipadActions.startSermon(title: "Held by God", heldOn: Day.string(.now))
        let e = AppModel.Editing(anchor: SermonRecord.anchor(sermon.uid), body: "Points: called, kept", original: "", sermonPart: "capture")
        let payload = WorkPayload(editing: e, typed: true, ink: Data(), inkReplacing: nil, strokes: 0,
                                  hash: Unfinished.fingerprint(editing: e, ink: Data()))
        let record = try ipadActions.keepWork(payload, uid: "work-1", deviceID: "ipad", slot: 0)
        XCTAssertEqual(record.reference, "Held by God · Sermon capture", "named for the sermon, not “Sermon notes”")
        try sync(ipad, mac)
        let m = model(mac)
        m.continuity.keepsWork = true
        let offer = try XCTUnwrap(m.workOffers().first)
        XCTAssertEqual(m.workOfferTitle(offer), "Continue today’s “Held by God” from the iPad")
        XCTAssertTrue(m.takeUp(offer))
        XCTAssertEqual(m.currentSermon?.uid, sermon.uid, "its page beside the writing")
        XCTAssertEqual(m.editing?.body, "Points: called, kept")
        // A sermon not here yet: it waits rather than open a page it couldn't save.
        let lone = try store()
        let early = model(lone)
        early.continuity.keepsWork = true
        let w = WorkInProgress(uid: "work-2", deviceID: "ipad", device: "iPad", slot: 0)
        w.state = "open"; w.typed = true; w.editingJSON = String(data: try JSONEncoder().encode(e), encoding: .utf8)!
        lone.mainContext.insert(w)
        try lone.mainContext.save()
        XCTAssertFalse(early.takeUp(w))
        XCTAssertNotNil(early.problem)
    }

    func testTheDayInTheCardsWords() throws {
        let now = try XCTUnwrap(Day.date("2026-10-07"))  // a Wednesday
        func named(_ day: String?, _ title: String = "Held by God") -> String {
            let s = SermonSession(title: title)
            s.heldOn = day
            return SermonResume.naming(s, now: now)
        }
        XCTAssertEqual(named("2026-10-07"), "today’s “Held by God”")
        XCTAssertEqual(named("2026-10-06"), "yesterday’s “Held by God”")
        XCTAssertEqual(named("2026-10-04"), "Sunday’s “Held by God”")
        XCTAssertEqual(named("2026-09-20"), "“Held by God” (20 Sep)")
        XCTAssertEqual(named("2026-10-04", ""), "Sunday’s sermon")
        XCTAssertEqual(named(nil), "“Held by God”")
        XCTAssertEqual(SermonResume.capitalized("today’s"), "Today’s")
    }
}
