import SwiftData
import XCTest

/// These use N2's existing public interfaces so the pre-N3 build still compiles.
@MainActor
final class N3ContractTests: XCTestCase {
    func testLeafPiecesAreDrawableOnlyWithTheirKnownPageSpace() {
        let anchor = Anchor(book: "Example", chapter: 1, start: 2, end: 2,
                            sourceHash: "hash", quote: "example", startOffset: 0, endOffset: 7)
        let piece = WritingPiece(placeKind: "leaf", placeUID: "leaf", anchor: anchor,
                                 space: "drawing-1000", elements: [], device: "test")
        piece.pageUID = "page"
        XCTAssertTrue(WritingRule.drawable(piece))
        piece.space = "future-space"
        XCTAssertFalse(WritingRule.drawable(piece))
        piece.space = "drawing-1000"
        piece.sessionUID = "sermon"
        XCTAssertTrue(WritingRule.drawable(piece), "N4 now knows sermon leaf pieces")
    }

    func testLeafAndFlagAttributesAreInTheSyncedSchema() throws {
        let schema = Schema(StudySchema.models)
        let leaf = try XCTUnwrap(schema.entities.first { $0.name == "WritingLeaf" })
        XCTAssertTrue(Set(["uid", "resource", "book", "chapter", "afterVerse", "order", "kind", "title",
                           "noteUID", "sessionUID", "minHeight", "sourceHash", "quote", "contextBefore",
                           "contextAfter", "createdAt", "updatedAt", "device", "removedAt"])
            .isSubset(of: Set(leaf.attributes.map(\.name))))
        let flag = try XCTUnwrap(schema.entities.first { $0.name == "QuestionFlag" })
        XCTAssertTrue(Set(["leafUID", "pageUID", "elementIDsJSON"]).isSubset(of: Set(flag.attributes.map(\.name))))
    }

    func testLeavesHaveTheirOwnArchiveSections() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertNotNil(archive["writing_leaves"])
        XCTAssertNotNil((archive["book_study"] as? [String: Any])?["leaves"])
    }

    /// A characterization of the information legacy saves retained, not an N3 acceptance test.
    /// With identical drawing bytes/timestamps, these two histories require different lineage
    /// roots but leave identical synced input. Migration must hold, rather than guess, this case.
    func testDroppedPageReappendDoesNotRetainItsPredecessor() {
        let original = "Typed words\n\n![Handwritten note](drawing:00000000-0000-0000-0000-000000000001)\n\n![Handwritten note](drawing:00000000-0000-0000-0000-000000000002)"
        let dropped = DrawingFormat.removing("00000000-0000-0000-0000-000000000002", from: DrawingFormat.removing("00000000-0000-0000-0000-000000000001", from: original))
        XCTAssertEqual(dropped, "Typed words")
        let savedFromA = DrawingFormat.putting("00000000-0000-0000-0000-000000000003", replacing: "00000000-0000-0000-0000-000000000001", in: dropped)
        let savedFromB = DrawingFormat.putting("00000000-0000-0000-0000-000000000003", replacing: "00000000-0000-0000-0000-000000000002", in: dropped)
        XCTAssertEqual(savedFromA, savedFromB, "neither revision body identifies the dropped predecessor")
        XCTAssertEqual(DrawingFormat.references(in: savedFromA), ["00000000-0000-0000-0000-000000000003"])
    }
}
