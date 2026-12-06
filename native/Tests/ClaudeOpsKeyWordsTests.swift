import SwiftData
import XCTest

/// Lane w1-inductive: Claude's `highlightEveryOccurrence` and `highlightThroughBook`
/// (Model/ClaudeOps+KeyWords.swift, docs/claude-ops.md).
@MainActor
final class ClaudeOpsKeyWordsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try KeyWordFixture.library()
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-keyword-ops-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel() throws -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             reference: try KeyWordFixture.reference(folder: folder))
        model.location = .init(book: KeyWordFixture.book, chapter: 1)
        return model
    }

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "highlight Wind through Exemplar", "dryRun": dryRun, "ops": ops],
                      name: "test", model: model)
    }

    func testHighlightEveryOccurrenceOpMarksThroughTheBook() throws {
        let model = try makeModel()
        let report = run([["op": "highlightEveryOccurrence", "passage": "Exemplar 1:1", "words": "Wind", "color": "purple"]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.first?.status, "did")
        XCTAssertEqual(model.actions.liveMarks().count, 6)
        XCTAssertTrue(model.actions.liveMarks().allSatisfy { $0.color == "purple" && $0.resource == "NASB95" })
        let word = try XCTUnwrap(model.actions.markedWords().first)
        XCTAssertEqual(report.outcomes.first?.made["word"], word.uid)
        XCTAssertEqual(word.strong, "G9001")
        XCTAssertTrue(report.chapters.contains("Exemplar|3"), "the reader reloads the chapters it changed")
        let again = run([["op": "highlightEveryOccurrence", "passage": "Exemplar 1:1", "words": "Wind", "color": "purple"]], model)
        XCTAssertEqual(again.outcomes.first?.status, "skip")
        XCTAssertEqual(model.actions.liveMarks().count, 6)
    }

    func testDryRunChangesNothing() throws {
        let model = try makeModel()
        let report = run([["op": "highlightEveryOccurrence", "book": "Exemplar", "word": "wind", "color": "blue", "skip": ["Exemplar 3:2"]]],
                         model, dryRun: true)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.first?.status, "would")
        XCTAssertTrue(report.outcomes.first?.detail.contains("4 places") == true, report.outcomes.first?.detail ?? "")
        XCTAssertTrue(report.outcomes.first?.detail.contains("by the English word") == true, "says which were found by the English word")
        XCTAssertTrue(model.actions.liveMarks().isEmpty)
        XCTAssertTrue(model.actions.markedWords().isEmpty)
    }

    func testBookAndWordFindTheMostLinkedWord() throws {
        let model = try makeModel()
        let report = run([["op": "highlightEveryOccurrence", "book": "exemplar", "word": "wind", "from": "2:2", "keep": false]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(model.actions.liveMarks().map { "\($0.chapter):\($0.start)" }.sorted(), ["2:2", "2:3", "3:2", "3:2"])
        XCTAssertTrue(model.actions.markedWords().isEmpty, "keep false keeps no word")
        let english = run([["op": "highlightEveryOccurrence", "book": "Exemplar", "word": "wind", "match": "english", "color": "green"]], model)
        XCTAssertTrue(english.problems.isEmpty, "\(english.problems)")
        XCTAssertEqual(model.actions.liveMarks().filter { $0.color == "green" }.count, 7)
    }

    func testMarkWordStopKeepsMarks() throws {
        let model = try makeModel()
        XCTAssertTrue(run([["op": "highlightEveryOccurrence", "passage": "Exemplar 1:1", "words": "Wind", "color": "purple"]], model).problems.isEmpty)
        let stop = run([["op": "highlightThroughBook", "book": "Exemplar", "word": "Wind", "strong": "G9001", "stop": true]], model)
        XCTAssertTrue(stop.problems.isEmpty, "\(stop.problems)")
        XCTAssertTrue(model.actions.markedWords().isEmpty)
        XCTAssertEqual(model.actions.fetch(MarkedWord.self).count, 1, "put away, never deleted")
        XCTAssertEqual(model.actions.liveMarks().count, 6, "every highlight stays")
        XCTAssertEqual(run([["op": "highlightThroughBook", "book": "Exemplar", "word": "Wind", "strong": "G9001", "stop": true]], model)
            .outcomes.first?.status, "skip")
        let keep = run([["op": "highlightThroughBook", "passage": "Exemplar 2:2", "words": "Winds", "color": "rose", "style": "underline"]], model)
        XCTAssertTrue(keep.problems.isEmpty, "\(keep.problems)")
        XCTAssertEqual(model.actions.markedWords().first?.color, "rose")
        XCTAssertEqual(model.actions.liveMarks().count, 6, "keeping a word makes no highlight")
    }

    /// Review finding (2026-11-28): the check counted only places still to do, the run counted every
    /// place, so 50 to do in a book of 450 passed the check and then failed when the file ran.
    func testTheCheckAndTheRunAgreeWhenDonePlacesPassThe400() throws {
        library = try KeyWordFixture.library(KeyWordFixture.many)
        let model = try makeModel()
        let target = KeyWordTarget(book: KeyWordFixture.book, word: "wind", strong: nil, match: .english)
        let found = model.actions.keyWordPlan(target, look: KeyWordFixture.purple, library: library, reference: model.reference)
        XCTAssertEqual(found.places.count, 450)
        try model.actions.highlightEveryOccurrence(found, look: KeyWordFixture.purple,
                                                   skip: Set(found.places.suffix(50).map(\.id)), library: library)
        let op: [String: Any] = ["op": "highlightEveryOccurrence", "book": "Exemplar", "word": "wind", "match": "english", "color": "purple"]
        let check = run([op], model, dryRun: true)
        XCTAssertTrue(check.problems.isEmpty, "\(check.problems)")
        XCTAssertTrue(check.outcomes.first?.detail.contains("50 places") == true, check.outcomes.first?.detail ?? "")
        let report = run([op], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.first?.status, "did")
        XCTAssertEqual(model.actions.liveMarks().count, 450)
    }

    func testRefusals() throws {
        let model = try makeModel()
        XCTAssertFalse(run([["op": "highlightEveryOccurrence", "passage": "Exemplar 1:1", "words": "Wind moved"]], model).problems.isEmpty, "one word")
        XCTAssertFalse(run([["op": "highlightEveryOccurrence", "passage": "Exemplar 1:1", "words": "Wind", "style": "keyword"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "highlightEveryOccurrence", "book": "Nowhere", "word": "Wind"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "highlightEveryOccurrence", "passage": "Exemplar 1:1", "words": "Wind", "delete": true]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "highlightEveryOccurrence", "passage": "Exemplar 3:1", "words": "Spirit", "match": "greek"]], model).problems.isEmpty,
                       "no Greek word is linked there")
        XCTAssertTrue(model.actions.liveMarks().isEmpty)
    }
}
