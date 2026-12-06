import SwiftData
import XCTest

/// A sermon's passages edited by tapping its main passage (lane sermon-passages, issue 2,
/// the author 2026-10-23: "I got the passage wrong for sermon, make editing main passage easy by
/// clicking into it and allow me to have multiple passages in there as references"): what's typed
/// is checked against the Bible, the first passage is the main one and the rest are cited, and the
/// main passage it replaces stays cited. Never an alert.
@MainActor
final class SermonPassagesTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    /// A second book of two chapters, three verses each, so a sermon can be on two books.
    static let sampleSource = """
    ---
    book: "Sample"
    chapter: CHAPTER
    testament: NT
    book_order: 2
    verses: 3
    translation: NASB95
    type: scripture
    ---
    # Sample CHAPTER
    Sample CHAPTER:1 — One. ^v1
    Sample CHAPTER:2 — Two. ^v2
    Sample CHAPTER:3 — Three. ^v3

    """

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        for chapter in 1...2 {
            let text = Self.sampleSource.replacingOccurrences(of: "CHAPTER", with: "\(chapter)")
            try library.add(try XCTUnwrap(ScriptureParser.parse(Data(text.utf8))))
        }
        let defaults = UserDefaults(suiteName: "wol-sermon-passages-\(UUID().uuidString)")!
        model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    func ref(_ verse: Int?, _ end: Int? = nil) -> PassageRef { sample(1, verse, end, book: "Example") }

    func sample(_ chapter: Int, _ verse: Int?, _ end: Int? = nil, book: String = "Sample") -> PassageRef {
        PassageRef(book: book, chapter: chapter, verse: verse, endChapter: nil, endVerse: end)
    }

    func sermon(main: PassageRef? = nil) throws -> SermonSession {
        let s = try actions.startSermon(title: "Held", heldOn: model.today, passage: main)
        model.changed()
        model.openSermon(s.uid)
        return s
    }

    func cited(_ s: SermonSession) -> [String] { actions.passages(of: s).map(\.label) }
    func strip(_ s: SermonSession) -> [String] { model.sermonStrip(s).map(\.label) }

    /// "1 Pet 1:13-21; Ex 12:3-8": the first is the main passage, the second is cited after those
    /// cited already, and the main passage it replaces is cited first, so nothing is lost.
    func testTypedPassagesMakeTheFirstMainAndCiteTheRest() throws {
        let s = try sermon(main: ref(1))
        try actions.cite(sample(1, 1), in: s)
        model.changed()

        XCTAssertEqual(model.setSermonPassages(s, typed: "Example 1:2-4; Sample 2:1-3"),
                       .set(main: ref(2, 4), cited: [sample(2, 1, 3)]))
        XCTAssertEqual(s.mainPassage?.formatted, "Example 1:2–4")
        XCTAssertEqual(cited(s), ["Example 1:1", "Sample 1:1", "Sample 2:1–3"], "the old main first, then the rest in order")
        XCTAssertEqual(strip(s), ["Example 1:2–4", "Example 1:1", "Sample 1:1", "Sample 2:1–3"])

        // A line each, and the same passage twice, are fine; what's there already isn't repeated.
        XCTAssertEqual(model.setSermonPassages(s, typed: "Example 1:2-4\nSample 1:1;;Sample 1:1"),
                       .set(main: ref(2, 4), cited: [sample(1, 1)]))
        XCTAssertEqual(cited(s), ["Example 1:1", "Sample 1:1", "Sample 2:1–3"])
        XCTAssertNil(model.problem, "never an alert")
    }

    /// A passage that isn't one, or a verse past the chapter's end, changes nothing and is said
    /// in the editor (never an alert), as the box's Go to field says it.
    func testABadPassageChangesNothing() throws {
        let s = try sermon(main: ref(1))
        for typed in ["Example 1:2; Nowhere 3:1", "Sample 2:9", "Sample 7:1", "   "] {
            guard case .problem(let words) = model.setSermonPassages(s, typed: typed) else { return XCTFail("“\(typed)” isn't a passage") }
            XCTAssertFalse(words.isEmpty)
        }
        XCTAssertEqual(s.mainPassage?.formatted, "Example 1:1")
        XCTAssertEqual(cited(s), [])
        XCTAssertNil(model.problem)
    }

    /// Every way of changing the main passage keeps the one it replaces cited: the sermon page's
    /// field, a cited chip made the main one. Clearing it (the main chip's ×) cites nothing, and a
    /// passage he took off the list stays off.
    func testTheReplacedMainPassageStaysCited() throws {
        let s = try sermon(main: ref(1))
        XCTAssertTrue(model.setMainPassage(s, "Example 1:2"))
        XCTAssertEqual(cited(s), ["Example 1:1"])
        XCTAssertTrue(model.setMainPassage(s, "Example 1:2"), "the same again")
        XCTAssertEqual(cited(s), ["Example 1:1"])

        let first = try XCTUnwrap(model.sermonStrip(s).first { $0.label == "Example 1:1" })
        model.makeMainPassage(first.passage, of: s)
        XCTAssertEqual(strip(s), ["Example 1:1", "Example 1:2"])

        XCTAssertTrue(model.setMainPassage(s, ""))
        XCTAssertNil(s.mainPassage)
        XCTAssertEqual(cited(s), ["Example 1:2", "Example 1:1"], "clearing cites nothing new")

        // Taken off the list, then made main and replaced again: it stays off (Put back brings it).
        let two = try XCTUnwrap(actions.passages(of: s).first { $0.label == "Example 1:2" })
        try actions.remove(two)
        XCTAssertTrue(model.setMainPassage(s, "Example 1:2"))
        XCTAssertTrue(model.setMainPassage(s, "Example 1:4"))
        XCTAssertEqual(cited(s), ["Example 1:1"])
        XCTAssertEqual(actions.passages(of: s, removed: true).map(\.label), ["Example 1:2"])
    }

    /// At the sermon's limit, the passages typed change nothing at all.
    func testOverTheLimitChangesNothing() throws {
        let s = try sermon(main: ref(1))
        for chapter in 1..<SermonRecord.mostPassages {
            try actions.cite(PassageRef(book: "Example", chapter: chapter + 10, verse: nil, endChapter: nil, endVerse: nil), in: s)
        }
        model.changed()
        let before = cited(s)
        guard case .problem = model.setSermonPassages(s, typed: "Example 1:2; Example 1:4") else { return XCTFail("over the limit") }
        XCTAssertEqual(s.mainPassage?.formatted, "Example 1:1")
        XCTAssertEqual(cited(s), before)
        XCTAssertNil(model.problem)
    }
}
