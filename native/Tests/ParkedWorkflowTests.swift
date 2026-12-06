import AppKit
import SwiftData
import SwiftUI
import XCTest

@MainActor
final class ParkedWorkflowTests: XCTestCase {
    func testWorkflowTouchLabelKeepsItsMinimumUnderShortProposals() {
        for width: CGFloat in [44, 80, 200] {
            for height: CGFloat in [0, 20, 44] {
                let host = NSHostingController(rootView: Text("Type").workflowTouchLabel())
                let size = host.sizeThatFits(in: CGSize(width: width, height: height))
                XCTAssertGreaterThanOrEqual(size.height, 44)
                XCTAssertGreaterThanOrEqual(size.width, 44)
            }
        }
    }

    func testWorkflowTouchLabelGrowsForWrappedWordsAtNarrowWidths() {
        let host = NSHostingController(rootView: Text("A long study step\nwith more words\nand a third line")
            .font(.system(size: 24)).workflowTouchLabel())
        let size = host.sizeThatFits(in: CGSize(width: 100, height: 10_000))
        XCTAssertGreaterThan(size.height, 44, "the old fixed frame clipped a growing label at 44 points")
        XCTAssertLessThanOrEqual(size.width, 100)
        XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 100, height: 10_000)), size,
                       "the same parent offer must give the same size")
    }

    func testQueryChangesKeepOnlyVisibleTicksAndFollowSuggestedTitle() {
        let selection = GuideSelection()
        let first = StudyItem(kind: "passage", locator: ["book": "Example", "chapter": 1, "start": 1, "end": 1], snapshot: [:], addedAt: "")
        let second = StudyItem(kind: "passage", locator: ["book": "Example", "chapter": 1, "start": 2, "end": 2], snapshot: [:], addedAt: "")
        let firstRequest = selection.beginQuery("first theme")
        selection.receive([first, second], for: firstRequest)
        selection.picked = [first.key: first, second.key: second]
        let secondRequest = selection.beginQuery("second theme")
        XCTAssertEqual(selection.title, "Second theme", "old task left the old title until completion")
        XCTAssertFalse(selection.canSave, "cannot save the previous query while looking")
        selection.receive([second], for: secondRequest)
        XCTAssertEqual(Set(selection.picked.keys), [second.key])
        selection.title = "My title"
        let thirdRequest = selection.beginQuery("third theme")
        selection.receive([second], for: thirdRequest)
        XCTAssertEqual(selection.title, "My title", "old task replaced a custom title")
        selection.didSave()
        XCTAssertEqual(Set(selection.picked.keys), [second.key], "Save keeps the ticks")
        XCTAssertFalse(selection.canSave, "the same Save cannot create another study")
    }

    func testEmptyQueryStopsLookingAndClearsTicks() {
        let selection = GuideSelection()
        let item = StudyItem(kind: "topic", locator: ["key": "first"], snapshot: [:], addedAt: "")
        selection.beginQuery("first")
        selection.picked = [item.key: item]
        selection.beginQuery("")
        XCTAssertFalse(selection.looking, "clearing an in-flight query must end Looking immediately")
        XCTAssertTrue(selection.picked.isEmpty, "the empty guide has no results to tick")
        XCTAssertTrue(selection.title.isEmpty, "the suggested title follows the empty query")
        XCTAssertFalse(selection.canSave)
        XCTAssertTrue(selection.savedLine.isEmpty)
        XCTAssertNil(selection.savedUID)
    }

    func testCancelledGuideResultCannotResetANewerSearchEvenForTheSameQuery() {
        let selection = GuideSelection()
        let item = StudyItem(kind: "topic", locator: ["key": "first"], snapshot: [:], addedAt: "")
        let cancelled = selection.beginQuery("first")
        let empty = selection.beginQuery("")
        XCTAssertFalse(selection.receive([item], for: cancelled))
        XCTAssertFalse(selection.looking)
        XCTAssertTrue(selection.picked.isEmpty)
        let latest = selection.beginQuery("first")
        XCTAssertFalse(selection.receive([], for: cancelled), "query text alone cannot distinguish the old request")
        XCTAssertFalse(selection.receive([], for: empty))
        XCTAssertTrue(selection.looking, "stale completion must leave the new search looking")
        XCTAssertTrue(selection.receive([item], for: latest))
        XCTAssertFalse(selection.looking)
        selection.picked = [item.key: item]
        XCTAssertTrue(selection.canSave, "the next completed search can be saved normally")
    }

    func testTrashMessageUndoRestoresItsOwnUID() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: UUID().uuidString)!, keepsArchive: false)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let note = try model.actions.newNote(anchor, body: "First synthetic note")
        let other = try model.actions.newNote(anchor, body: "Second synthetic note")
        model.trash(note.uid)
        XCTAssertNotNil(note.deletedAt)
        XCTAssertEqual(model.message, "Moved to Trash")
        XCTAssertEqual(model.messageAction?.title, "Undo")
        XCTAssertEqual(model.messageSeconds, 6)
        let undo = try XCTUnwrap(model.messageAction)
        model.open(other)
        undo.perform()
        XCTAssertNil(note.deletedAt)
        XCTAssertNil(other.deletedAt)
        XCTAssertNil(model.messageAction)
        model.trash(note.uid)
        model.message = "Another message"
        XCTAssertNil(model.messageAction, "an old Undo cannot remain on a new message")
        XCTAssertEqual(model.messageSeconds, 3)
    }
}
