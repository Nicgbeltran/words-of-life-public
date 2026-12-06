import SwiftData
import XCTest

@MainActor
final class HighlightMeaningsTests: N5TestCase {
    func testFirstVersionForLegacyNilRowDoesNotClearALateMeaning() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-500)
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(100))
        let mark = Mark(anchor: try anchor(), color: "blue")
        mark.createdAt = at; mark.updatedAt = at.addingTimeInterval(300)
        container.mainContext.insert(mark)
        var snapshot = MarkSnapshot(mark); snapshot.meaningUID = holy.meaningUID; snapshot.updatedAt = at
        let assignment = MarkVersion(markUID: mark.uid, baseUID: nil, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false,
                                     createdAt: at, device: "older-N5")
        XCTAssertEqual(try actions.ensureFirstVersions(), 1)
        let first = try XCTUnwrap(actions.markVersions(of: mark.uid).first)
        let bytes = first.snapshot
        container.mainContext.insert(assignment)
        try actions.reconcileMarks()
        XCTAssertEqual(mark.meaningUID, holy.meaningUID)
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
        XCTAssertEqual(first.snapshot, bytes)
    }

    func testLegacyObservedBaseKeepsMeaningEpochWithUnobservedChangeAndRemoval() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-500)
        let mark = try actions.highlight(anchor(), color: "gold")
        try actions.assignMeaning(mark, identity: holy.meaningUID, at: at)
        let first = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        var legacy = MarkSnapshot(mark); legacy.meaningKnown = false; legacy.color = "blue"; legacy.updatedAt = at.addingTimeInterval(100)
        let seen = MarkVersion(markUID: mark.uid, baseUID: first.uid, merges: [], snapshot: MarkVersions.canonical(legacy), removed: false,
                               createdAt: legacy.updatedAt, device: "N2")
        container.mainContext.insert(seen); try actions.reconcileMarks()
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(200))
        var other = MarkSnapshot(mark); other.meaningUID = "meaning/christ"; other.updatedAt = at.addingTimeInterval(300)
        let unseen = MarkVersion(markUID: mark.uid, baseUID: seen.uid, merges: [], snapshot: MarkVersions.canonical(other), removed: false,
                                 createdAt: other.updatedAt, device: "other")
        let removal = MarkVersion(markUID: mark.uid, baseUID: seen.uid, merges: [], snapshot: seen.snapshot, removed: true,
                                  createdAt: at.addingTimeInterval(350), device: "remove")
        container.mainContext.insert(unseen); container.mainContext.insert(removal)
        let before = MarkSnapshot(mark)
        mark.style = "underline"; mark.updatedAt = at.addingTimeInterval(400)
        actions.recordVersion(mark, before: before, removed: nil, at: mark.updatedAt)
        let edited = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        XCTAssertEqual(edited.baseUID, seen.uid, "ordinary edits build on the version this row saw")
        XCTAssertTrue(edited.merges.isEmpty)
        try actions.reconcileMarks()
        XCTAssertNotNil(mark.removedAt, "an unobserved removal remains a head")
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
        XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: mark, versions: actions.markVersions(of: mark.uid)), at)
        try actions.restoreRemoved(mark); try actions.reconcileMarks()
        XCTAssertNil(mark.removedAt)
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
    }

    func testRestyleOfUnknownHeadKeepsPendingConcurrentAssignmentThroughLateArrivalAndRestore() throws {
        let holy = try holy()
        let assignedAt = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-26T12:00:00Z"))
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: assignedAt.addingTimeInterval(86_400))
        for legacyFirst in [false, true] {
            let mark = Mark(anchor: try anchor(), color: "gold")
            mark.createdAt = assignedAt.addingTimeInterval(-86_400); mark.updatedAt = mark.createdAt
            container.mainContext.insert(mark)
            var snapshot = MarkSnapshot(mark); snapshot.meaningKnown = false
            let base = MarkVersion(markUID: mark.uid, baseUID: nil, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false,
                                   createdAt: mark.createdAt, device: "N2")
            container.mainContext.insert(base)
            snapshot.meaningKnown = true; snapshot.meaningUID = holy.meaningUID; snapshot.updatedAt = assignedAt
            let parent = MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false,
                                     createdAt: assignedAt, device: "older-N5")
            snapshot.updatedAt = assignedAt.addingTimeInterval(172_800)
            let child = MarkVersion(markUID: mark.uid, baseUID: parent.uid, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false,
                                    createdAt: snapshot.updatedAt, device: "older-N5")
            snapshot.meaningKnown = false; snapshot.meaningUID = nil; snapshot.color = "blue"; snapshot.updatedAt = assignedAt.addingTimeInterval(259_200)
            let legacy = MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false,
                                     createdAt: snapshot.updatedAt, device: "N2")
            mark.builtFrom = mark.snapshotHash
            for version in legacyFirst ? [legacy, child] : [child, legacy] {
                container.mainContext.insert(version); try actions.reconcileMarks()
            }
            XCTAssertEqual(mark.meaningUID, holy.meaningUID)
            XCTAssertEqual(actions.shownMeaning(mark)?.name, "Set apart", "the assignment parent is still missing")
            let before = MarkSnapshot(mark)
            mark.style = "underline"; mark.updatedAt = assignedAt.addingTimeInterval(345_600)
            actions.recordVersion(mark, before: before, removed: nil, at: mark.updatedAt)
            let restyle = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
            XCTAssertNil(restyle.meaningAssignedAt, "an incomplete selected assignment must not become a frozen date")
            XCTAssertNotNil(restyle.meaningSourceUID, "retain the selected assignment's lineage until its parent arrives")
            let earlier = Dictionary(uniqueKeysWithValues: actions.markVersions(of: mark.uid).map { ($0.uid, $0.snapshot) })
            container.mainContext.insert(parent)
            try actions.reconcileMarks()
            XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
            XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: mark, versions: actions.markVersions(of: mark.uid)), assignedAt)
            XCTAssertEqual(mark.style, "underline")
            for version in actions.markVersions(of: mark.uid) { if let bytes = earlier[version.uid] { XCTAssertEqual(version.snapshot, bytes) } }
            let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
            let restored = StudyActions(context: fresh.mainContext), row = try XCTUnwrap(StudyActions(context: fresh.mainContext).markRow(mark.uid))
            XCTAssertEqual(restored.shownMeaning(row)?.name, "Holy")
            XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: row, versions: restored.markVersions(of: row.uid)), assignedAt)
        }
    }

    func testUndoBeforeAssigningAncestorArrivesKeepsItsOriginalEpoch() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-500)
        let mark = Mark(anchor: try anchor(), color: "gold"); mark.meaningUID = holy.meaningUID
        container.mainContext.insert(mark)
        let snapshot = MarkVersions.canonical(MarkSnapshot(mark))
        let parent = MarkVersion(markUID: mark.uid, baseUID: nil, merges: [], snapshot: snapshot, removed: false, createdAt: at, device: "older-N5")
        let child = MarkVersion(markUID: mark.uid, baseUID: parent.uid, merges: [], snapshot: snapshot, removed: false,
                                createdAt: at.addingTimeInterval(200), device: "older-N5")
        container.mainContext.insert(child); mark.builtFrom = mark.snapshotHash
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(100))
        try actions.assignMeaning(mark, identity: nil)
        try actions.undo(try XCTUnwrap(actions.latestHighlightAction()))
        container.mainContext.insert(parent)
        try actions.reconcileMarks()
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
        XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: mark, versions: actions.markVersions(of: mark.uid)), at)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(restored.shownMeaning(try XCTUnwrap(restored.markRow(mark.uid)))?.name, "Holy")
    }

    func testRestyleBeforeAssigningAncestorArrivesDoesNotFreezeAnInventedEpoch() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-500)
        let mark = Mark(anchor: try anchor(), color: "gold"); mark.meaningUID = holy.meaningUID
        container.mainContext.insert(mark)
        let snapshot = MarkVersions.canonical(MarkSnapshot(mark))
        let parent = MarkVersion(markUID: mark.uid, baseUID: nil, merges: [], snapshot: snapshot, removed: false, createdAt: at, device: "older-N5")
        let child = MarkVersion(markUID: mark.uid, baseUID: parent.uid, merges: [], snapshot: snapshot, removed: false,
                                createdAt: at.addingTimeInterval(200), device: "older-N5")
        container.mainContext.insert(child); mark.builtFrom = mark.snapshotHash
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(100))
        try actions.highlight(anchor(), color: "blue", target: mark, meaning: holy)
        container.mainContext.insert(parent)
        try actions.reconcileMarks()
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
        XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: mark, versions: actions.markVersions(of: mark.uid)), at)
    }

    func testUnversionedOldBuildRestyleDoesNotTurnNilCacheIntoJustColour() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-300)
        let mark = try actions.highlight(anchor(), color: "gold")
        try actions.assignMeaning(mark, identity: holy.meaningUID, at: at)
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(100))
        mark.meaningUID = nil; mark.color = "blue"; mark.updatedAt = .now
        try actions.reconcileMarks()
        XCTAssertEqual(mark.color, "blue"); XCTAssertEqual(mark.meaningUID, holy.meaningUID)
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
    }

    func testRestylingLegacyFragmentKeepsItsSourceAssignmentEpoch() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-300)
        let source = try actions.highlight(anchor(), color: "gold")
        try actions.assignMeaning(source, identity: holy.meaningUID, at: at)
        let fragment = Mark(anchor: try anchor(3), color: "gold"); fragment.meaningUID = holy.meaningUID
        container.mainContext.insert(fragment)
        container.mainContext.insert(MarkVersion(markUID: fragment.uid, baseUID: nil, merges: [], sourceMarkUID: source.uid,
                                                snapshot: MarkVersions.canonical(MarkSnapshot(fragment)), removed: false,
                                                createdAt: at.addingTimeInterval(10), device: "older-N5"))
        fragment.builtFrom = fragment.snapshotHash
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(100))
        try actions.highlight(anchor(3), color: "blue", target: fragment, meaning: holy)
        XCTAssertEqual(actions.shownMeaning(fragment)?.name, "Holy")
        XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: fragment, versions: actions.fetch(MarkVersion.self)), at)
    }

    func testConcurrentLegacySiblingKeepsMeaningAndAssignmentWithoutCache() throws {
        let holy = try holy()
        let first = Date(timeIntervalSince1970: 1_793_145_600)
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: first.addingTimeInterval(86_400))
        for cached in [false, true] {
            for legacyFirst in [false, true] {
                let mark = Mark(anchor: try anchor(), color: "gold")
                mark.createdAt = first.addingTimeInterval(-86_400); mark.updatedAt = mark.createdAt
                container.mainContext.insert(mark)
                var old = MarkSnapshot(mark); old.meaningKnown = false
                let base = MarkVersion(markUID: mark.uid, baseUID: nil, merges: [], snapshot: MarkVersions.canonical(old), removed: false, createdAt: mark.createdAt, device: "old")
                container.mainContext.insert(base)
                var named = old; named.meaningKnown = true; named.meaningUID = holy.meaningUID; named.updatedAt = first
                let assigned = MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: MarkVersions.canonical(named), removed: false, createdAt: first, device: "A")
                old.color = "blue"; old.updatedAt = first.addingTimeInterval(172_800)
                let legacy = MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: MarkVersions.canonical(old), removed: false, createdAt: old.updatedAt, device: "N2")
                mark.meaningUID = cached ? holy.meaningUID : nil; mark.builtFrom = mark.snapshotHash
                for version in legacyFirst ? [legacy, assigned] : [assigned, legacy] {
                    container.mainContext.insert(version); try actions.reconcileMarks()
                }
                XCTAssertEqual(mark.color, "blue")
                XCTAssertEqual(mark.meaningUID, holy.meaningUID)
                XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
                XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: mark, versions: actions.markVersions(of: mark.uid)), first)
                XCTAssertEqual(legacy.snapshot, MarkVersions.canonical(old))
                XCTAssertEqual(actions.markVersions(of: mark.uid).count, 3)
            }
        }
    }

    func testUndoJustColourRestoresOriginalNameAndSurvivesArchive() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-500)
        let mark = try actions.highlight(anchor(), color: "gold")
        try actions.assignMeaning(mark, identity: holy.meaningUID, at: at)
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(100))
        try actions.assignMeaning(mark, identity: nil, at: at.addingTimeInterval(200))
        let bytes = Dictionary(uniqueKeysWithValues: actions.markVersions(of: mark.uid).map { ($0.uid, $0.snapshot) })
        try actions.undo(try XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
        XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: mark, versions: actions.markVersions(of: mark.uid)), at)
        for version in actions.markVersions(of: mark.uid) { if let before = bytes[version.uid] { XCTAssertEqual(version.snapshot, before) } }
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(restored.shownMeaning(try XCTUnwrap(restored.markRow(mark.uid)))?.name, "Holy")
    }

    func testUndoKeepsTheMostRecentAssignmentEpochOfTheSameMeaning() throws {
        let holy = try holy(), at = Date.now.addingTimeInterval(-600)
        let mark = try actions.highlight(anchor(), color: "gold")
        try actions.assignMeaning(mark, identity: holy.meaningUID, at: at)
        try actions.assignMeaning(mark, identity: nil, at: at.addingTimeInterval(100))
        try actions.saveMeaning(identity: holy.meaningUID, name: "Set apart", color: "gold", at: at.addingTimeInterval(200))
        try actions.assignMeaning(mark, identity: holy.meaningUID, at: at.addingTimeInterval(300))
        try actions.saveMeaning(identity: holy.meaningUID, name: "Sacred", color: "gold", at: at.addingTimeInterval(400))
        try actions.assignMeaning(mark, identity: nil, at: at.addingTimeInterval(500))
        try actions.undo(try XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Set apart")
        XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: mark, versions: actions.markVersions(of: mark.uid)), at.addingTimeInterval(300))
    }

    func testRenamingAndFilingKeepsHolyOnEarlierHighlight() throws {
        let meaning = try holy()
        let mark = try actions.highlight(anchor(), color: "gold")
        let assigned = Date.now.addingTimeInterval(-300)
        try actions.assignMeaning(mark, identity: meaning.meaningUID, at: assigned)
        let date = assigned.addingTimeInterval(100)
        try actions.saveMeaning(identity: meaning.meaningUID, name: "Set apart", color: "green", at: date)
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
        XCTAssertEqual(mark.color, "gold")
        let versions = actions.markVersions(of: mark.uid).map(\.uid)
        let notebook = try actions.notebook(named: "Synthetic notebook")
        _ = try actions.file([.init(type: "highlight", uid: mark.uid)], in: notebook)
        XCTAssertEqual(actions.markVersions(of: mark.uid).count, versions.count + 1, "N2 versions the filing field")
        XCTAssertTrue(Set(versions).isSubset(of: Set(actions.markVersions(of: mark.uid).map(\.uid))))
        XCTAssertEqual(MarkVersions.meaningAssignedAt(mark: mark, versions: actions.markVersions(of: mark.uid)), assigned)
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy", "filing must not reset the assignment date")
        try actions.reconcileMarks()
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy", "reconciliation after filing keeps the assignment date")
        model.changed(); XCTAssertEqual(model.meaningName(mark), "Holy")
    }
    func testShippingDayAndBehindClockResolveMeaningName() throws {
        let meaning = try holy()
        for (i, date) in [Date.now, Date(timeIntervalSince1970: 0)].enumerated() {
            let mark = Mark(uid: "clock-\(i)", anchor: try anchor(), color: "gold")
            mark.meaningUID = meaning.meaningUID
            container.mainContext.insert(mark)
            actions.recordVersion(mark, at: date)
            XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
        }
    }
    func testLegacyN2VersionPreservesMeaningAndOriginalBytesAndHash() throws {
        let mark = try actions.highlight(anchor(), color: "gold", meaning: holy())
        let base = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        var legacy = MarkSnapshot(mark); legacy.meaningKnown = false; legacy.notebookUID = "legacy-filing"
        let bytes = MarkVersions.canonical(legacy), hash = MarkVersions.hash(bytes)
        let version = MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: bytes, removed: false, device: "old")
        container.mainContext.insert(version)
        try actions.reconcileMarks()
        XCTAssertEqual(mark.meaningUID, "meaning/holy"); XCTAssertEqual(mark.notebookUID, "legacy-filing")
        XCTAssertEqual(version.snapshot, bytes); XCTAssertEqual(MarkVersions.hash(version.snapshot), hash)
        XCTAssertEqual(MarkVersions.canonical(try XCTUnwrap(MarkVersions.snapshot(bytes))), bytes)
        XCTAssertEqual(try actions.reconcileMarks(), 0)
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
    }
    func testExplicitJustColourClearsMeaningAndUndoRestoresIt() throws {
        let mark = try actions.highlight(anchor(), color: "gold", meaning: holy())
        try actions.assignMeaning(mark, identity: nil)
        XCTAssertNil(mark.meaningUID)
        let snap = try XCTUnwrap(MarkVersions.snapshot(try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first).snapshot))
        XCTAssertTrue(snap.meaningKnown); XCTAssertNil(snap.meaningUID)
        try actions.undo(try XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertEqual(mark.meaningUID, "meaning/holy")
    }
    func testPreN5HighlightActionStillUndoesUnchangedMark() throws {
        let mark = try actions.highlight(anchor(), color: "blue")
        var legacy = MarkSnapshot(mark); legacy.meaningKnown = false
        let after = String(data: try JSONEncoder().encode([legacy]), encoding: .utf8)!
        let action = HighlightAction(before: "[]", after: after, links: "[]")
        container.mainContext.insert(action)
        try actions.undo(action)
        XCTAssertNotNil(mark.removedAt)
    }
    func testLegacyUndoRejectsAChangedMeaning() throws {
        let mark = try actions.highlight(anchor(), color: "blue")
        var legacy = MarkSnapshot(mark); legacy.meaningKnown = false
        let action = HighlightAction(before: "[]", after: String(data: try JSONEncoder().encode([legacy]), encoding: .utf8)!, links: "[]")
        container.mainContext.insert(action)
        _ = try holy(); try actions.assignMeaning(mark, identity: "meaning/holy")
        XCTAssertThrowsError(try actions.undo(action))
    }
    func testFragmentKeepsOriginalAssignmentWhenSourceChangesLater() throws {
        let meaning = try holy()
        let source = try actions.highlight(anchor(4), color: "gold", meaning: meaning)
        try actions.saveMeaning(identity: meaning.meaningUID, name: "Set apart", color: "gold")
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let cut = try StudyActions.anchor(in: chapter, start: 4, end: 4, startOffset: 5, endOffset: 9)
        try actions.erase(cut, in: chapter)
        let fragment = try XCTUnwrap(actions.liveMarks().first { $0.uid != source.uid })
        try actions.assignMeaning(source, identity: "meaning/christ")
        XCTAssertEqual(actions.shownMeaning(fragment)?.name, "Holy")
    }
    func testLegacyFragmentDoesNotInheritAFutureSourceAssignment() throws {
        let source = try actions.highlight(anchor(), color: "gold")
        let fragment = Mark(uid: "legacy-fragment", anchor: try anchor(3), color: "gold")
        container.mainContext.insert(fragment)
        var snap = MarkSnapshot(fragment); snap.meaningKnown = false
        container.mainContext.insert(MarkVersion(markUID: fragment.uid, baseUID: nil, merges: [], sourceMarkUID: source.uid,
                                                snapshot: MarkVersions.canonical(snap), removed: false, device: "old"))
        _ = try holy(); try actions.assignMeaning(source, identity: "meaning/holy")
        try actions.reconcileMarks(); XCTAssertNil(fragment.meaningUID)
    }
    func testHRepeatsMeaningAndColourClearsIt() throws {
        let meaning = try holy()
        model.selection = .init(start: 2, end: 2)
        model.highlight("gold", meaning: meaning)
        model.selection = .init(start: 3, end: 3)
        model.repeatLastStyle()
        XCTAssertEqual(actions.marks(on: try anchor(3)).first?.meaningUID, meaning.meaningUID)
        model.highlight("blue")
        XCTAssertNil(actions.marks(on: try anchor(3)).first?.meaningUID)
    }
}
