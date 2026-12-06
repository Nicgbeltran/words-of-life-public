import SwiftData
import XCTest

@MainActor
final class MeaningReviewTests: N5TestCase {
    func testLargeReviewReceiptsFitImportLimitsAndVerifiedFreshRestore() throws {
        let anchor = try anchor()
        // An open review can retain thousands of targets even if they leave the live set before
        // its answer. Receipt sizing is independent of the number still needing a mark version.
        let marks = (0..<3_000).map { _ in Mark(uid: UUID().uuidString.lowercased(), anchor: anchor, color: "gold") }
        let group = StudyActions.MeaningReviewGroup(id: "colour/gold", label: "Gold", color: "gold", style: "fill", marks: marks)
        try actions.answerMeaningReview(group, identity: nil)
        let receipts = actions.fetch(HistoryEvent.self).filter { $0.kind == "meaning-review-answer" }
        XCTAssertTrue(receipts.allSatisfy { $0.detail.count <= 100_000 })
        let savedIDs = receipts.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.detail.utf8)) as? [String: Any])?["marks"] as? [String] ?? [] }
        XCTAssertEqual(Set(savedIDs), Set(marks.map(\.uid)))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertEqual(StudyActions(context: fresh.mainContext).fetch(HistoryEvent.self).filter { $0.kind == "meaning-review-answer" }.count, receipts.count)
    }

    func testReviewAppendsOnlyLiveVersionsAndKeepsEarlierBytes() throws {
        let meaning = try holy()
        let live = try actions.highlight(anchor(), color: "gold")
        let removed = try actions.highlight(anchor(3), color: "gold")
        try actions.remove(removed)
        let earlier = Dictionary(actions.fetch(MarkVersion.self).map { ($0.uid, $0.snapshot) }, uniquingKeysWith: { a, _ in a })
        let group = try XCTUnwrap(actions.meaningReviewGroups().first)
        let answer = Date.now
        try actions.answerMeaningReview(group, identity: meaning.meaningUID, at: answer)
        XCTAssertEqual(live.meaningUID, meaning.meaningUID); XCTAssertNil(removed.meaningUID)
        XCTAssertNotNil(removed.removedAt); XCTAssertFalse(actions.liveMarks().contains { $0.uid == removed.uid })
        XCTAssertEqual(live.color, "gold")
        for v in actions.fetch(MarkVersion.self) { if let bytes = earlier[v.uid] { XCTAssertEqual(v.snapshot, bytes) } }
        XCTAssertEqual(actions.fetch(MarkVersion.self).count, earlier.count + 1)
        XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: live, versions: actions.fetch(MarkVersion.self)), answer)
    }
    func testJustColourAndFirstOfferAreRetainedAndExported() throws {
        _ = try actions.highlight(anchor(), color: "gold")
        try actions.offerMeaningReview(); try actions.offerMeaningReview()
        try actions.answerMeaningReview(try XCTUnwrap(actions.meaningReviewGroups().first), identity: nil)
        XCTAssertTrue(actions.meaningReviewWasOffered); XCTAssertTrue(actions.meaningReviewGroups().isEmpty)
        let retained = StudyRetainedContext.exportRows(actions.fetch(HistoryEvent.self))
        XCTAssertEqual((retained["events"] as? [[String: Any]])?.count, 2)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try StudyRetainedContext.importRows(retained, context: other.mainContext).added, 2)
    }
    func testJustColourReceiptsDoNotHideNewHighlightsAndManualReviewCanRevisit() throws {
        _ = try actions.highlight(anchor(), color: "gold")
        try actions.answerMeaningReview(try XCTUnwrap(actions.meaningReviewGroups().first), identity: nil)
        XCTAssertTrue(actions.meaningReviewGroups().isEmpty)
        XCTAssertEqual(actions.meaningReviewGroups(revisit: true).first?.marks.count, 1)
        _ = try actions.highlight(anchor(3), color: "gold")
        XCTAssertEqual(actions.meaningReviewGroups().first?.marks.count, 1)
    }
    func testRepeatedMeaningDoesNotDefeatConcurrentRemoval() throws {
        _ = try holy()
        let mark = try actions.highlight(anchor(), color: "gold")
        let base = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        try actions.assignMeaning(mark, identity: "meaning/holy")
        try actions.assignMeaning(mark, identity: "meaning/holy")
        container.mainContext.insert(MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: base.snapshot, removed: true,
                                                createdAt: base.createdAt, device: "other"))
        try actions.reconcileMarks(); XCTAssertNotNil(mark.removedAt)
        XCTAssertEqual(mark.meaningUID, "meaning/holy", "the newest head's meaning is kept while removed")
    }
    func testMissingReviewParentKeepsRemovalEvenWithLocalEditBeforeParentArrives() throws {
        _ = try holy()
        let mark = try actions.highlight(anchor(), color: "gold")
        let base = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        try actions.remove(mark)
        var snap = try XCTUnwrap(MarkVersions.snapshot(base.snapshot)); snap.meaningUID = "meaning/holy"
        let parent = MarkVersion(uid: "missing-review-parent", markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: MarkVersions.canonical(snap), removed: false, device: "B")
        let child = MarkVersion(markUID: mark.uid, baseUID: parent.uid, merges: [], snapshot: parent.snapshot, removed: false,
                                createdAt: Date.now.addingTimeInterval(10), device: "B")
        container.mainContext.insert(child)
        try actions.reconcileMarks(); XCTAssertNotNil(mark.removedAt)
        try actions.assignMeaning(mark, identity: "meaning/christ")
        XCTAssertTrue(try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first).removed)
        container.mainContext.insert(parent)
        try actions.reconcileMarks(); XCTAssertNotNil(mark.removedAt)
    }
    func testConcurrentReviewAndRemovalDoesNotResurrectInEitherArrivalOrder() throws {
        _ = try holy()
        for removalFirst in [false, true] {
            let mark = try actions.highlight(anchor(removalFirst ? 3 : 2), color: "gold", additive: true)
            let base = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
            var answer = MarkSnapshot(mark); answer.meaningUID = "meaning/holy"; answer.updatedAt = .now
            let review = MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: MarkVersions.canonical(answer), removed: false,
                                     createdAt: Date.now.addingTimeInterval(20), device: "review")
            let removal = MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: base.snapshot, removed: true, device: "remove")
            for v in removalFirst ? [removal, review] : [review, removal] {
                container.mainContext.insert(v); try actions.reconcileMarks()
            }
            XCTAssertNotNil(mark.removedAt, "review resurrected a concurrently removed highlight")
            XCTAssertEqual(mark.meaningUID, "meaning/holy", "the review's assignment is kept in the removed row")
            try actions.assignMeaning(mark, identity: "meaning/christ")
            XCTAssertTrue(try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first).removed)
            try actions.reconcileMarks(); XCTAssertNotNil(mark.removedAt)
            try actions.restoreRemoved(mark)
            try actions.reconcileMarks()
            XCTAssertNil(mark.removedAt, "only the explicit restore brings the highlight back")
            XCTAssertEqual(mark.meaningUID, "meaning/christ")
            XCTAssertEqual(actions.shownMeaning(mark)?.name, "Christ", "restoring keeps the assignment date")
        }
    }
}
