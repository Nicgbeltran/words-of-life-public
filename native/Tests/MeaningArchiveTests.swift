import SwiftData
import XCTest

@MainActor
final class MeaningArchiveTests: N5TestCase {
    func testUnknownOrphanRecoveryKeepsLateMeaningAssignment() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-500)
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(100))
        for route in ["archive", "archive-restore", "direct"] {
            let mark = Mark(anchor: try anchor(), color: "gold")
            container.mainContext.insert(mark)
            var snapshot = MarkSnapshot(mark); snapshot.meaningKnown = false
            let root = MarkVersion(markUID: mark.uid, baseUID: nil, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false,
                                   createdAt: at.addingTimeInterval(-100), device: "N2")
            let legacy = MarkVersion(markUID: mark.uid, baseUID: root.uid, merges: [], snapshot: root.snapshot, removed: false,
                                     createdAt: at.addingTimeInterval(300), device: "N2")
            snapshot.meaningKnown = true; snapshot.meaningUID = holy.meaningUID
            let assignment = MarkVersion(markUID: mark.uid, baseUID: root.uid, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false,
                                         createdAt: at, device: "older-N5")
            container.mainContext.insert(root); container.mainContext.insert(legacy)
            let uid = mark.uid
            container.mainContext.delete(mark); try container.mainContext.save()
            let reader: StudyActions
            let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            if route == "direct" {
                reader = actions
                _ = try XCTUnwrap(reader.restoreOrphan(uid))
            } else {
                _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
                reader = StudyActions(context: fresh.mainContext)
                if route == "archive-restore" { try reader.restoreRemoved(try XCTUnwrap(reader.markRow(uid))) }
            }
            reader.context.insert(assignment)
            try reader.reconcileMarks()
            let kept = try XCTUnwrap(reader.markRow(uid))
            XCTAssertEqual(kept.meaningUID, holy.meaningUID, route)
            XCTAssertEqual(reader.shownMeaning(kept)?.name, "Holy", route)
            XCTAssertEqual(kept.removedAt != nil, route == "archive", "N2 decides whether this route restored the highlight")
        }
    }

    func testLegacyOrphanKeepsMeaningInRecoveryAndVerifiedRestore() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-500)
        let mark = try actions.highlight(anchor(), color: "gold")
        try actions.assignMeaning(mark, identity: holy.meaningUID, at: at)
        let first = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        var legacy = MarkSnapshot(mark); legacy.meaningKnown = false; legacy.color = "blue"; legacy.updatedAt = at.addingTimeInterval(200)
        container.mainContext.insert(MarkVersion(markUID: mark.uid, baseUID: first.uid, merges: [], snapshot: MarkVersions.canonical(legacy), removed: false,
                                                createdAt: legacy.updatedAt, device: "N2"))
        try actions.reconcileMarks()
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(100))
        let uid = mark.uid
        container.mainContext.delete(mark); try container.mainContext.save() // An older build deletes the synthetic row.
        XCTAssertEqual(actions.orphanMarks().first?.snapshot.meaningUID, holy.meaningUID)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        let kept = try XCTUnwrap(restored.markRow(uid))
        XCTAssertNotNil(kept.removedAt)
        XCTAssertEqual(kept.meaningUID, holy.meaningUID)
        XCTAssertEqual(restored.shownMeaning(kept)?.name, "Holy")
        let recovered = try XCTUnwrap(actions.restoreOrphan(uid))
        XCTAssertEqual(recovered.meaningUID, holy.meaningUID)
        XCTAssertEqual(actions.shownMeaning(recovered)?.name, "Holy")
    }

    func testArchiveRetainsAllVersionsHeadsRemovedMeaningsAndBookAssociations() throws {
        let meaning = try holy()
        let mark = try actions.highlight(anchor(), color: "gold", meaning: meaning)
        let removed = try actions.highlight(anchor(3), color: "gold", meaning: meaning)
        try actions.remove(removed)
        let book = Mark(uid: "book-meaning", anchor: try anchor(4), color: "gold")
        book.resource = "book:synthetic"; book.meaningUID = meaning.meaningUID
        container.mainContext.insert(book); actions.recordVersion(book)
        let branch = MeaningVersion(uid: "alternate", meaningUID: meaning.meaningUID, baseUID: meaning.uid, name: "Sacred", color: "red")
        container.mainContext.insert(branch)
        try actions.saveMeaning(identity: meaning.meaningUID, name: "Set apart", color: "blue", removed: true)
        let data = try JSONSerialization.data(withJSONObject: StudyExport.build(container.mainContext))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertTrue(try WebImport.preview(data, context: fresh.mainContext).canRestoreFresh)
        _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(Set(restored.meaningVersions().map(\.uid)), Set(actions.meaningVersions().map(\.uid)))
        XCTAssertEqual(restored.markRow(mark.uid)?.meaningUID, meaning.meaningUID)
        XCTAssertNotNil(restored.markRow(removed.uid)?.removedAt)
        XCTAssertEqual(restored.markRow(book.uid)?.meaningUID, meaning.meaningUID)
        _ = try WebImport.run(data, context: fresh.mainContext, library: library)
        XCTAssertEqual(restored.meaningVersions().count, actions.meaningVersions().count)
        XCTAssertTrue(try WebImport.preview(data, context: fresh.mainContext).conflicting.isEmpty)
    }
}
