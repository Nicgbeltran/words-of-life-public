import SwiftData
import XCTest

/// These compile on f8af5c02: failure is an assertion about existing behavior, not a missing API.
@MainActor
final class HistoryLegacyRegressionTests: XCTestCase {
    func testTypedMarginChangesRetainProspectiveSnapshots() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let writing = PageWriting(book: "Example", chapter: 1, start: 1, end: 1, place: .margin, height: 3)
        container.mainContext.insert(writing)
        try actions.type(writing, "first words")
        try actions.type(writing, "later words")
        let history = actions.fetch(HistoryEvent.self).filter { $0.kind == "history-field" && $0.itemUID == writing.uid }
        XCTAssertGreaterThanOrEqual(history.count, 3, "baseline and both typed states must survive")
        XCTAssertTrue(history.contains { $0.detail.contains("first words") })
    }

    func testEqualDateNoteHeadsHaveDeterministicUIDOrder() {
        let at = Date(timeIntervalSince1970: 100)
        let a = NoteRevision(uid: "a", noteUID: "n", parentUID: nil, body: "one", createdAt: at)
        let z = NoteRevision(uid: "z", noteUID: "n", parentUID: nil, body: "two", createdAt: at)
        XCTAssertEqual(StudyActions.heads(among: [a, z]).map(\.uid), ["z", "a"])
        XCTAssertEqual(StudyActions.heads(among: [z, a]).map(\.uid), ["z", "a"])
    }
}
