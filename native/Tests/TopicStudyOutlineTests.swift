import SwiftData
import XCTest

/// A topic study's headings, summary, Bible order and context lines (lane w1-doctrine,
/// Model/TopicStudies+Outline.swift), on made-up studies.
@MainActor
final class TopicStudyOutlineTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var actions: StudyActions!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        actions = StudyActions(context: container.mainContext)
    }

    func passage(_ book: String, _ chapter: Int, _ start: Int, _ end: Int? = nil) -> StudyItem {
        StudyItem(kind: "passage", locator: ["book": book, "chapter": chapter, "start": start, "end": end ?? start], snapshot: [:], addedAt: "")
    }

    func makeStudy() throws -> TopicStudy {
        try actions.createStudy(title: "Grace", query: "grace", introduction: "", items: [passage("Example", 1, 1), passage("Example", 1, 2),
                                                                                          passage("Example", 1, 4)], library: library)
    }

    // MARK: Bible order and the covenants

    func testBibleOrderRunsGenesisToRevelationWithOtherKindsLast() {
        let items = [passage("Romans", 3, 23), passage("Genesis", 15, 6), StudyItem(kind: "topic", locator: ["key": "nave|GRACE"], snapshot: ["label": "Grace"], addedAt: ""),
                     passage("Psalms", 32, 1), StudyItem(kind: "note", locator: ["note_id": "n1"], snapshot: [:], addedAt: ""),
                     StudyItem(kind: "note", locator: ["note_id": "book-note"], snapshot: [:], addedAt: "")]
        let order = TopicStudies.bibleOrder(items) { uid in uid == "n1" ? ("Habakkuk", 2, 4) : nil }
        XCTAssertEqual(order.bands.map(\.band.id), ["abraham", "david", "new"])
        XCTAssertEqual(order.bands.flatMap { $0.items.map(\.index) }, [1, 3, 4, 0], "Genesis, Psalms, Habakkuk, Romans")
        XCTAssertEqual(order.other.map(\.index), [2, 5], "a topic and a note on no passage, in his order")
    }

    func testCovenantBandsByCanonPlace() {
        func band(_ book: String, _ chapter: Int) -> String? { TopicStudies.band(book: book, chapter: chapter)?.id }
        XCTAssertEqual(band("Genesis", 3), "creation")
        XCTAssertEqual(band("Genesis", 9), "noah")
        XCTAssertEqual(band("Genesis", 15), "abraham")
        XCTAssertEqual(band("Exodus", 18), "abraham")
        XCTAssertEqual(band("Exodus", 20), "moses")
        XCTAssertEqual(band("2 Samuel", 6), "moses")
        XCTAssertEqual(band("2 Samuel", 7), "david")
        XCTAssertEqual(band("Psalms", 23), "david")
        XCTAssertEqual(band("Jeremiah", 31), "david", "books stand where the canon puts them, not by date")
        XCTAssertEqual(band("Matthew", 5), "new")
        XCTAssertEqual(band("Revelation", 21), "new")
        XCTAssertNil(band("Example", 1))
    }

    // MARK: Context lines

    func testContextLinesWithTheChapterEdges() {
        let verses: [String: [Int: String]] = ["Romans 7": [24: "Made-up 7:24.", 25: "Made-up 7:25."],
                                               "Romans 8": [1: "Made-up 8:1.", 2: "Made-up 8:2.", 3: "Made-up 8:3.", 39: "Made-up 8:39."],
                                               "Romans 9": [1: "Made-up 9:1."]]
        func verse(_ b: String, _ c: Int, _ v: Int) -> String? { verses["\(b) \(c)"]?[v] }
        func last(_ b: String, _ c: Int) -> Int? { verses["\(b) \(c)"]?.keys.max() }
        let middle = TopicStudies.context(book: "Romans", chapter: 8, start: 2, end: 2, verse: verse, lastVerse: last)
        XCTAssertEqual(middle.before, .init(reference: "Romans 8:1", text: "Made-up 8:1."))
        XCTAssertEqual(middle.after, .init(reference: "Romans 8:3", text: "Made-up 8:3."))
        let first = TopicStudies.context(book: "Romans", chapter: 8, start: 1, end: 1, verse: verse, lastVerse: last)
        XCTAssertEqual(first.before, .init(reference: "Romans 7:25", text: "Made-up 7:25."), "the chapter before's last verse")
        let end = TopicStudies.context(book: "Romans", chapter: 8, start: 39, end: 39, verse: verse, lastVerse: last)
        XCTAssertEqual(end.after, .init(reference: "Romans 9:1", text: "Made-up 9:1."), "the next chapter's first verse")
        XCTAssertNil(TopicStudies.context(book: "Romans", chapter: 9, start: 1, end: 1, verse: verse, lastVerse: last).after)
    }

    // MARK: Headings

    func testOneHeadingPerItemAndTheLaterChangeWinsAfterAMerge() {
        let items = [passage("Romans", 3, 23), passage("Romans", 5, 1), passage("Romans", 8, 1)]
        let early = Date(timeIntervalSince1970: 1_000), late = Date(timeIntervalSince1970: 2_000)
        // Two devices each put Romans 5:1 under their own heading.
        let a = TopicStudies.Heading(uid: "a", title: "Sin", position: 1, keys: [items[0].key, items[1].key], createdAt: early, updatedAt: early, removed: false)
        let b = TopicStudies.Heading(uid: "b", title: "Peace", position: 2, keys: [items[1].key], createdAt: early, updatedAt: late, removed: false)
        let sections = TopicStudies.outline(items, headings: [b, a])
        XCTAssertEqual(sections.map { $0.heading?.title }, [nil, "Sin", "Peace"], "loose first, then headings by position")
        XCTAssertEqual(sections.map { $0.items.map(\.index) }, [[2], [0], [1]], "Romans 5:1 shows once, under the heading changed last")
        // ↑ ↓ move within a heading only.
        XCTAssertNil(TopicStudies.moving(items, at: 0, by: 1, headings: [a, b]), "Romans 3:23 is alone under Sin once 5:1 is under Peace")
    }

    func testGroupingRemovingAndRestoringAHeading() throws {
        let study = try makeStudy()
        let items = TopicStudies.items(study)
        let sin = try actions.addHeading(to: study, title: "Sin")
        let grace = try actions.addHeading(to: study, title: "Grace")
        XCTAssertThrowsError(try actions.addHeading(to: study, title: "  sin "), "one heading of a name")
        XCTAssertEqual(try actions.group(study, keys: [items[0].key, items[1].key], under: sin), 2)
        XCTAssertEqual(try actions.group(study, keys: [items[1].key], under: grace), 1, "into another heading, out of the first")
        XCTAssertEqual(TopicStudies.keys(sin.itemKeysJSON), [items[0].key])
        XCTAssertThrowsError(try actions.group(study, keys: ["passage:Example|1|3|3"], under: sin), "only items in the study")
        var outline = TopicStudies.outline(items, headings: actions.studyHeadings(study.uid).map(TopicStudies.heading))
        XCTAssertEqual(outline.map { $0.items.map(\.index) }, [[2], [0], [1]])
        // Removed: kept, with its items; they show under no heading meanwhile.
        try actions.removeHeading(sin)
        XCTAssertNotNil(sin.removedAt)
        XCTAssertEqual(TopicStudies.keys(sin.itemKeysJSON), [items[0].key])
        outline = TopicStudies.outline(items, headings: actions.studyHeadings(study.uid).map(TopicStudies.heading))
        XCTAssertEqual(outline.map { $0.items.map(\.index) }, [[0, 2], [1]])
        // Restored: its items come back under it exactly.
        try actions.removeHeading(sin, restore: true)
        outline = TopicStudies.outline(items, headings: actions.studyHeadings(study.uid).map(TopicStudies.heading))
        XCTAssertEqual(outline.map { $0.heading?.title }, [nil, "Sin", "Grace"])
        XCTAssertEqual(outline.map { $0.items.map(\.index) }, [[2], [0], [1]])
        // Removed again, and its item put under Grace meanwhile: restored, it leaves that item where it went.
        try actions.removeHeading(sin)
        try actions.group(study, keys: [items[0].key, items[2].key], under: grace)
        try actions.removeHeading(sin, restore: true)
        outline = TopicStudies.outline(items, headings: actions.studyHeadings(study.uid).map(TopicStudies.heading))
        XCTAssertEqual(outline.map { $0.items.map(\.index) }, [[], [], [0, 1, 2]])
        XCTAssertEqual(actions.studyHeadings(study.uid).count, 2, "nothing deleted")
        // Moving headings: Grace up above Sin.
        try actions.moveHeading(grace, by: -1)
        XCTAssertEqual(TopicStudies.ordered(actions.studyHeadings(study.uid).map(TopicStudies.heading)).map(\.title), ["Grace", "Sin"])
        // Rename refused over a name changed elsewhere.
        XCTAssertThrowsError(try actions.renameHeading(sin, title: "Sin and death", expectedTitle: "Old name")) { XCTAssert($0 is TopicStudies.ChangedElsewhere) }
        try actions.renameHeading(sin, title: "Sin and death", expectedTitle: "Sin")
        XCTAssertEqual(sin.title, "Sin and death")
    }

    func testAStaleSummarySaveIsRefused() throws {
        let study = try makeStudy()
        try actions.updateStudy(study, expectedSummary: "", summary: "  Grace reigns.  ", library: library)
        XCTAssertEqual(study.summary, "Grace reigns.")
        XCTAssertThrowsError(try actions.updateStudy(study, expectedSummary: "", summary: "Mine", library: library)) {
            XCTAssert($0 is TopicStudies.ChangedElsewhere)
        }
        try actions.updateStudy(study, expectedSummary: "Grace reigns.", summary: "Grace reigns through righteousness.", library: library)
        XCTAssertEqual(study.summary, "Grace reigns through righteousness.")
    }

    func testExportThenImportKeepsSummaryAndHeadings() throws {
        let study = try makeStudy()
        let items = TopicStudies.items(study)
        try actions.updateStudy(study, summary: "Written last.", library: library)
        let kept = try actions.addHeading(to: study, title: "Kept")
        let gone = try actions.addHeading(to: study, title: "Gone")
        try actions.group(study, keys: [items[2].key], under: kept)
        try actions.group(study, keys: [items[0].key], under: gone)
        try actions.removeHeading(gone)
        let rows = TopicStudies.exportRows(actions.topicStudies())
        let row = try XCTUnwrap(rows.studies.first)
        XCTAssertEqual(row["summary"] as? String, "Written last.")
        XCTAssertEqual((row["headings"] as? [[String: Any]])?.map { $0["title"] as? String }, ["Kept", "Gone"])
        // Into a fresh study through JSON, as an archive goes.
        let data = try JSONSerialization.data(withJSONObject: ["s": rows.studies, "i": rows.items])
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(TopicStudies.importRows(back["s"]!, back["i"]!, context: other.mainContext), 1)
        let restored = StudyActions(context: other.mainContext)
        let s = try XCTUnwrap(restored.topicStudies().first)
        XCTAssertEqual(s.summary, "Written last.")
        let headings = restored.studyHeadings(s.uid)
        XCTAssertEqual(headings.map(\.title), ["Kept", "Gone"])
        XCTAssertEqual(headings.map { $0.removedAt != nil }, [false, true])
        XCTAssertEqual(headings.map { TopicStudies.keys($0.itemKeysJSON) }, [[items[2].key], [items[0].key]])
        let outline = TopicStudies.outline(TopicStudies.items(s), headings: headings.map(TopicStudies.heading))
        XCTAssertEqual(outline.map { $0.items.map(\.index) }, [[0, 1], [2]])
        // Markdown carries the summary first, then the items under their headings.
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-outline-\(UUID().uuidString)")!,
                             keepsArchive: false)
        let markdown = TopicStudies.markdown(study, items, model: model)
        let summaryAt = try XCTUnwrap(markdown.range(of: "**Summary.** Written last.")).lowerBound
        let keptAt = try XCTUnwrap(markdown.range(of: "## Kept")).lowerBound
        XCTAssertLessThan(summaryAt, keptAt)
        XCTAssertTrue(markdown.contains("### Example 1:4"), "items under a heading one level down")
    }

    // MARK: Review fixes (lane w1-doctrine review)

    /// A study CloudKit brought back before its headings went up: a restore still brings the headings in,
    /// and never one removed here.
    func testARestoreBringsHeadingsToAStudyAlreadyHere() throws {
        let study = try makeStudy()
        let items = TopicStudies.items(study)
        let h1 = try actions.addHeading(to: study, title: "H1")
        _ = try actions.addHeading(to: study, title: "H2")
        try actions.group(study, keys: [items[0].key], under: h1)
        let rows = TopicStudies.exportRows(actions.topicStudies())
        let data = try JSONSerialization.data(withJSONObject: ["s": rows.studies, "i": rows.items])
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
        // The other store has the study (synced) and no headings.
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let bare = back["s"]!.map { r -> [String: Any] in var r = r; r["headings"] = []; return r }
        XCTAssertEqual(TopicStudies.importRows(bare, back["i"]!, context: other.mainContext), 1)
        let there = StudyActions(context: other.mainContext)
        XCTAssertTrue(there.studyHeadings(study.uid).isEmpty)
        // Restoring the backup: the study is kept as it is here, and its headings come in.
        XCTAssertEqual(TopicStudies.importRows(back["s"]!, back["i"]!, context: other.mainContext), 0, "the study isn't added twice")
        let headings = there.studyHeadings(study.uid)
        XCTAssertEqual(headings.map(\.title), ["H1", "H2"])
        XCTAssertEqual(TopicStudies.keys(headings[0].itemKeysJSON), [items[0].key])
        // Again: nothing doubles; a heading removed here stays removed.
        try there.removeHeading(headings[1])
        _ = TopicStudies.importRows(back["s"]!, back["i"]!, context: other.mainContext)
        XCTAssertEqual(there.studyHeadings(study.uid).count, 2)
        XCTAssertNotNil(there.studyHeadings(study.uid)[1].removedAt)
    }

    /// An archive from before summaries and headings isn't shown as Conflicting.
    func testAnOlderArchivesTopicStudyIsNotConflicting() throws {
        let study = try makeStudy()
        try actions.updateStudy(study, summary: "Written last.", library: library)
        _ = try actions.addHeading(to: study, title: "Kept")
        let data = try StudyExport.data(container.mainContext)
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(archive["topic_studies"] as? [[String: Any]])
        XCTAssertFalse(try WebImport.preview(data, context: container.mainContext).conflicting.contains { $0.section == "topic_studies" })
        // The study as an archive from before the lane holds it: no summary, no headings, words otherwise the same.
        try actions.updateStudy(study, summary: "", library: library)
        archive["topic_studies"] = rows.map { r in var r = r; r["summary"] = nil; r["headings"] = nil; r["updated_at"] = StudyExport.iso(study.updatedAt); return r }
        let preview = try WebImport.preview(try JSONSerialization.data(withJSONObject: archive), context: container.mainContext)
        XCTAssertFalse(preview.conflicting.contains { $0.section == "topic_studies" }, "an older archive's topic study isn't Conflicting")
    }

    /// The context lines are read once per passage: ↑ ↓, Put under and removals read nothing again.
    func testContextIsReadOncePerPassageAndInRuns() {
        let a = passage("Romans", 8, 1), b = passage("Romans", 8, 2), c = passage("Romans", 8, 3)
        let note = StudyItem(kind: "note", locator: ["note_id": "n1"], snapshot: [:], addedAt: "")
        XCTAssertEqual(TopicStudies.contextToRead([a, note, b, a], have: []).map(\.key), [a.key, b.key], "passages only, each once")
        XCTAssertEqual(TopicStudies.contextToRead([b, a], have: [a.key, b.key]).map(\.key), [], "a reorder reads nothing")
        XCTAssertEqual(TopicStudies.contextToRead([a, c], have: [a.key, b.key]).map(\.key), [c.key], "only the new passage")
        XCTAssertEqual(TopicStudies.batches(Array(1...25), of: 12).map(\.count), [12, 12, 1])
        XCTAssertEqual(TopicStudies.batches([Int](), of: 12).count, 0)
    }
}
