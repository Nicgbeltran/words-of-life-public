import SwiftData
import XCTest

@MainActor final class ClippingsResolutionTests: XCTestCase {
    func testPhysicalDuplicateUIDsResolveAcrossReadMutationExportAndVerifiedRestore() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let c = try actions.makeClippingCollection(uid: "collection", title: "Research", introduction: "Mac introduction")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Invented Work", place: "Entry", key: "entry")
        let card = try actions.keepClipping(uid: "card", collection: c.uid, excerpt: "Invented words", source: source, comment: "Original")
        let original = try XCTUnwrap(try actions.clippingCommentHeads(card.uid).first)
        // Independent offline imports have distinct persistent IDs and identical logical IDs.
        let duplicateC = ClippingCollection(uid: c.uid, title: c.title)
        duplicateC.introduction = "iPad introduction"; duplicateC.createdAt = c.createdAt
        duplicateC.updatedAt = c.updatedAt.addingTimeInterval(10)
        let duplicateK = try Clipping(uid: card.uid, collectionUID: c.uid, rank: card.rank, excerpt: card.excerpt, source: source)
        duplicateK.createdAt = card.createdAt; duplicateK.updatedAt = card.updatedAt.addingTimeInterval(10)
        duplicateK.deletedAt = duplicateK.updatedAt
        let duplicateR = ClippingCommentRevision(uid: original.uid, clippingUID: card.uid, parentUID: nil, comment: original.comment)
        duplicateR.createdAt = original.createdAt
        let conflictR = ClippingCommentRevision(uid: original.uid, clippingUID: card.uid, parentUID: nil, comment: "Competing immutable writing")
        container.mainContext.insert(duplicateC); container.mainContext.insert(duplicateK)
        container.mainContext.insert(duplicateR); container.mainContext.insert(conflictR)
        try container.mainContext.save()
        XCTAssertEqual(try actions.clippingCollections().count, 1)
        XCTAssertEqual(try actions.clippings(c.uid).count, 1)
        XCTAssertNotNil(try actions.clipping(card.uid)?.deletedAt, "The newer tombstone wins over the stale live row")
        XCTAssertEqual(Set(try actions.clippingCommentHeads(card.uid).map(\.comment)), ["Original", "Competing immutable writing"])
        let data = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertNotNil(try restored.clipping(card.uid)?.deletedAt)
        XCTAssertEqual(Set(try restored.clippingCommentHeads(card.uid).map(\.comment)), ["Original", "Competing immutable writing"])
        let exported = try Clippings.exportRows(fresh.mainContext)
        let collections = try XCTUnwrap(exported["collections"] as? [[String: Any]])
        let versions = try XCTUnwrap(collections[0]["versions"] as? [[String: Any]])
        XCTAssertEqual(Set(versions.compactMap { $0["introduction"] as? String }), ["Mac introduction", "iPad introduction"])
        XCTAssertEqual(try Clippings.importRows(exported, context: fresh.mainContext), 0)
        // Mutating an old physical reference must honor the logical tombstone and update all rows.
        XCTAssertThrowsError(try actions.changeClipping(card, comment: "Hidden overwrite", base: original.uid))
        try actions.changeClipping(card, removed: false)
        XCTAssertNil(card.deletedAt); XCTAssertNil(duplicateK.deletedAt)
        try actions.changeClipping(card, rank: 20)
        XCTAssertEqual(card.rank, 20); XCTAssertEqual(duplicateK.rank, 20)
        try actions.changeClippingCollection(c, removed: true)
        XCTAssertNotNil(c.deletedAt); XCTAssertNotNil(duplicateC.deletedAt)
        let trashed = try XCTUnwrap((try Clippings.exportRows(container.mainContext))["collections"] as? [[String: Any]])
        let retained = try XCTUnwrap(trashed[0]["versions"] as? [[String: Any]])
        XCTAssertEqual(Set(retained.compactMap { $0["introduction"] as? String }), ["Mac introduction", "iPad introduction"], "Trash must not erase competing collection writing")
        try actions.changeClippingCollection(c, removed: false)
        XCTAssertEqual(try actions.clippingCollection(c.uid)?.introduction, "iPad introduction")
    }

    func testConflictingExcerptsHaveStableIDsAndNeitherWritingIsLost() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let collection = try actions.makeClippingCollection(title: "Research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry")
        _ = try actions.keepClipping(uid: "same-id", collection: collection.uid, excerpt: "First writing", source: source)
        container.mainContext.insert(try Clipping(uid: "same-id", collectionUID: collection.uid, rank: 0, excerpt: "Second writing", source: source))
        try container.mainContext.save()
        let cards = try actions.clippings(collection.uid)
        XCTAssertEqual(Set(cards.map(\.excerpt)), ["First writing", "Second writing"])
        XCTAssertEqual(Set(cards.map(\.uid)).count, 2)
        let second = try XCTUnwrap(cards.first { $0.excerpt == "Second writing" })
        try actions.changeClipping(second, rank: 9)
        XCTAssertEqual(try actions.clipping(second.uid)?.rank, 9)
        let data = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(Set(try restored.clippings(collection.uid).map(\.uid)), Set(cards.map(\.uid)))
        XCTAssertEqual(Set(try restored.clippings(collection.uid).map(\.excerpt)), ["First writing", "Second writing"])
        // Importing the projected conflict beside its original physical rows must still dedupe.
        let copy = try XCTUnwrap(restored.clipping(second.uid))
        let physical = try Clipping(uid: copy.uid, collectionUID: copy.collectionUID, rank: copy.rank, excerpt: copy.excerpt, source: source)
        container.mainContext.insert(physical); try container.mainContext.save()
        XCTAssertEqual(try actions.clippings(collection.uid).count, 2)
        let reversed = Array(cards.map(\.uid).reversed())
        try actions.reorderClippings(collection.uid, ids: reversed)
        XCTAssertEqual(try actions.clippings(collection.uid).map(\.uid), reversed)
    }

    func testTitleEditWithDisplayedIntroductionRetainsUnseenOfflineWriting() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let a = try actions.makeClippingCollection(uid: "offline-collection", title: "Research", introduction: "Offline introduction A")
        let b = ClippingCollection(uid: a.uid, title: a.title)
        b.introduction = "Offline introduction B"; b.createdAt = a.createdAt
        b.updatedAt = a.updatedAt.addingTimeInterval(10)
        container.mainContext.insert(b); try container.mainContext.save()
        let displayed = try XCTUnwrap(actions.clippingCollection(a.uid))
        XCTAssertEqual(displayed.introduction, "Offline introduction B")
        // Edit collection submits both fields even when the author only changes the title.
        try actions.changeClippingCollection(displayed, title: "Renamed research", introduction: displayed.introduction)
        XCTAssertEqual(a.introduction, "Offline introduction A")
        try actions.changeClippingCollection(displayed, introduction: "New introduction C")
        try actions.changeClippingCollection(displayed, removed: true)
        try actions.changeClippingCollection(displayed, removed: false)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, mode: .verifiedFreshRestore)
        let rows = try XCTUnwrap((try Clippings.exportRows(fresh.mainContext))["collections"] as? [[String: Any]])
        let versions = try XCTUnwrap(rows[0]["versions"] as? [[String: Any]])
        XCTAssertEqual(Set(versions.compactMap { $0["introduction"] as? String }),
                       ["Offline introduction A", "Offline introduction B", "New introduction C"])
        XCTAssertEqual(rows[0]["title"] as? String, "Renamed research")
        XCTAssertEqual(rows[0]["introduction"] as? String, "New introduction C")
    }

    func testLaterEarlierSortingExcerptCannotTakeCommentsDraftsOrHeldReferences() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let collection = try actions.makeClippingCollection(title: "Research")
        let destination = try actions.makeClippingCollection(title: "Other research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry")
        let zebra = try actions.keepClipping(uid: "shared-id", collection: collection.uid, excerpt: "Zebra", source: source, comment: "Zebra comment")
        let heldID = zebra.uid
        let folder = FileManager.default.temporaryDirectory.appending(path: "clipping-identity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let editing = ClippingCommentEditing(uid: heldID, folder: folder)
        editing.load(actions)
        try actions.changeClipping(zebra, comment: "Remote Zebra comment", base: editing.base)
        editing.edit("Unfinished Zebra writing", actions: actions)
        XCTAssertTrue(editing.unsaved)
        // A later device brings a lexically earlier excerpt with the same caller-supplied ID.
        let apple = try Clipping(uid: "shared-id", collectionUID: collection.uid, rank: 0, excerpt: "Apple", source: source)
        container.mainContext.insert(apple)
        container.mainContext.insert(ClippingCommentRevision(clippingUID: apple.uid, parentUID: nil, comment: "Apple comment"))
        try container.mainContext.save()
        XCTAssertEqual(try actions.clipping(heldID)?.excerpt, "Zebra")
        XCTAssertEqual(zebra.uid, heldID)
        XCTAssertThrowsError(try actions.clipping("shared-id"), "An ambiguous short alias must never choose Apple")
        try actions.changeClipping(zebra, collection: destination.uid, rank: 8, removed: true)
        XCTAssertEqual(apple.collectionUID, collection.uid); XCTAssertNil(apple.deletedAt)
        try actions.changeClipping(zebra, removed: false)
        let reopened = ClippingCommentEditing(uid: heldID, folder: folder)
        reopened.load(actions)
        XCTAssertEqual(reopened.text, "Unfinished Zebra writing")
        reopened.retry(actions)
        XCTAssertFalse(reopened.unsaved)
        XCTAssertEqual(Set(try actions.clippingCommentHeads(heldID).map(\.comment)), ["Remote Zebra comment", "Unfinished Zebra writing"])
        XCTAssertEqual(try actions.clippingCommentHeads(apple.uid).map(\.comment), ["Apple comment"])
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(try restored.clipping(heldID)?.excerpt, "Zebra")
        XCTAssertEqual(try restored.clipping(heldID)?.collectionUID, destination.uid)
        XCTAssertEqual(try restored.clippingCommentHeads(apple.uid).map(\.comment), ["Apple comment"])
        XCTAssertEqual(Set(try restored.clippingCommentHeads(heldID).map(\.comment)), ["Remote Zebra comment", "Unfinished Zebra writing"])
    }

    func testLegacyArchiveOwnerRemainsStableBesideNewConflictingExcerpt() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let c = try actions.makeClippingCollection(title: "Research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry")
        let old = try Clipping(uid: "legacy", collectionUID: c.uid, rank: 0, excerpt: "Zebra", source: source, preserveUID: true)
        container.mainContext.insert(old)
        container.mainContext.insert(ClippingCommentRevision(clippingUID: "legacy", parentUID: nil, comment: "Old comment"))
        let new = try Clipping(uid: "legacy", collectionUID: c.uid, rank: 1, excerpt: "Apple", source: source)
        container.mainContext.insert(new); try container.mainContext.save()
        XCTAssertEqual(try actions.clipping("legacy")?.excerpt, "Zebra")
        XCTAssertEqual(try actions.clippingCommentHeads("legacy").map(\.comment), ["Old comment"])
        XCTAssertTrue(try actions.clippingCommentHeads(new.uid).isEmpty)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, mode: .verifiedFreshRestore)
        XCTAssertEqual(try StudyActions(context: fresh.mainContext).clipping("legacy")?.excerpt, "Zebra")
        // Already ambiguous legacy input has no evidence to assign a comment to an excerpt.
        container.mainContext.insert(try Clipping(uid: "legacy", collectionUID: c.uid, rank: 2, excerpt: "Different old writing", source: source, preserveUID: true))
        try container.mainContext.save()
        XCTAssertThrowsError(try Clippings.exportRows(container.mainContext))
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<Clipping>()).count, 3)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<ClippingCommentRevision>()).first?.comment, "Old comment")
    }


    func testQualifiedFirstIdenticalLegacyLaterPreservesRecoveryAndHeldIDsThroughRestore() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let c = try actions.makeClippingCollection(title: "Research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry")
        let zebra = try actions.keepClipping(uid: "shared", collection: c.uid, excerpt: "Zebra", source: source, comment: "Original comment")
        let heldID = zebra.uid
        XCTAssertNotEqual(heldID, "shared")
        // The old archive has the identical excerpt under a literal card ID.
        var older = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        var section = try XCTUnwrap(older["clippings"] as? [String: Any])
        var cards = try XCTUnwrap(section["cards"] as? [[String: Any]])
        cards[0]["id"] = "shared"; section["cards"] = cards
        section["comments"] = [] as [[String: Any]]
        older["clippings"] = section
        let legacyArchive = try JSONSerialization.data(withJSONObject: older)
        let folder = FileManager.default.temporaryDirectory.appending(path: "clipping-equivalent-identities-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let unfinished = ClippingCommentEditing(uid: heldID, folder: folder, slot: 1)
        unfinished.load(actions)
        let originalBase = unfinished.base
        try actions.changeClipping(zebra, comment: "Remote comment", base: originalBase)
        unfinished.edit("Unfinished words under the qualified ID", actions: actions)
        XCTAssertTrue(unfinished.unsaved); XCTAssertTrue(unfinished.durable)
        XCTAssertEqual(try WebImport.run(legacyArchive, context: container.mainContext).clippings, 1)
        let displayed = try XCTUnwrap(try actions.clippings(c.uid).first)
        XCTAssertEqual(try actions.clippings(c.uid).count, 1)
        XCTAssertEqual(try actions.clipping(heldID)?.excerpt, "Zebra")
        XCTAssertEqual(try actions.clipping("shared")?.excerpt, "Zebra")
        // Reopen the shelf's current identity, in the original slot and in another window.
        for slot in [1, 0] {
            let reopened = ClippingCommentEditing(uid: displayed.uid, folder: folder, slot: slot)
            reopened.load(actions)
            XCTAssertEqual(reopened.text, unfinished.text)
            XCTAssertEqual(reopened.base, originalBase)
            XCTAssertTrue(reopened.unsaved); XCTAssertTrue(reopened.durable)
        }
        let exported = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(exported, context: fresh.mainContext, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(try restored.clipping(heldID)?.excerpt, "Zebra", "The exported source must reconstruct the qualified alias even without its physical row")
        XCTAssertEqual(try restored.clipping("shared")?.excerpt, "Zebra")
        XCTAssertEqual(try restored.clippingCommentHeads(heldID).map(\.comment), ["Remote comment"])
        try restored.changeClipping(zebra, rank: 22)
        XCTAssertEqual(try restored.clipping(heldID)?.rank, 22, "A held full ID must still target the equivalent restored record")
        let restoredCard = try XCTUnwrap(try restored.clippings(c.uid).first)
        let recovered = ClippingCommentEditing(uid: restoredCard.uid, folder: folder, slot: 1)
        recovered.load(restored)
        XCTAssertEqual(recovered.text, unfinished.text); XCTAssertEqual(recovered.base, originalBase)
        recovered.retry(restored)
        XCTAssertFalse(recovered.unsaved)
        XCTAssertEqual(Set(try restored.clippingCommentHeads(heldID).map(\.comment)), ["Remote comment", unfinished.text])
        XCTAssertFalse(FileManager.default.fileExists(atPath: unfinished.recovery.path))
        XCTAssertEqual(try restored.clippings(c.uid).count, 1)
    }


    func testIdenticalLegacyCommentIDsResolveBeforeMergeValidation() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let collection = try actions.makeClippingCollection(title: "Research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry")
        let card = try actions.keepClipping(uid: "shared", collection: collection.uid, excerpt: "Zebra", source: source, comment: "Same immutable comment")
        let original = try XCTUnwrap(try actions.clippingCommentHeads(card.uid).first)
        var legacy = try Clippings.exportRows(container.mainContext)
        let qualifiedArchive = legacy
        var cards = try XCTUnwrap(legacy["cards"] as? [[String: Any]])
        cards[0]["id"] = "shared"; legacy["cards"] = cards
        var comments = try XCTUnwrap(legacy["comments"] as? [[String: Any]])
        comments[0]["clipping_id"] = "shared"; legacy["comments"] = comments
        XCTAssertEqual(try Clippings.importRows(legacy, context: container.mainContext), 1)
        try container.mainContext.save()
        XCTAssertEqual(try actions.clippings(collection.uid).count, 1)
        let heads = try actions.clippingCommentHeads(card.uid)
        XCTAssertEqual(heads.map(\.uid), [original.uid])
        XCTAssertEqual(heads.map(\.comment), ["Same immutable comment"])
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<ClippingCommentRevision>()).count, 1)
        XCTAssertEqual(try Clippings.importRows(qualifiedArchive, context: container.mainContext), 0, "Changing the displayed ID must not make the existing physical ID look new on replay")
    }


    func testConflictingLegacyOwnerRefusesBeforeMutationAndPreservesBothCardsThroughRestore() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let collection = try actions.makeClippingCollection(title: "Research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry")
        let zebra = try actions.keepClipping(uid: "shared", collection: collection.uid, excerpt: "Zebra", source: source, comment: "Zebra original Z0")
        let z0 = try XCTUnwrap(try actions.clippingCommentHeads(zebra.uid).first)
        var older = try Clippings.exportRows(container.mainContext)
        var incomingCards = try XCTUnwrap(older["cards"] as? [[String: Any]])
        incomingCards[0]["id"] = "shared"; older["cards"] = incomingCards
        var incomingComments = try XCTUnwrap(older["comments"] as? [[String: Any]])
        incomingComments[0]["clipping_id"] = "shared"
        incomingComments.append(["id": "Z1", "clipping_id": "shared", "parent_id": z0.uid,
                                 "comment": "Zebra child Z1", "created_at": StudyExport.iso(Date.now)])
        older["comments"] = incomingComments
        var incomingCollections = try XCTUnwrap(older["collections"] as? [[String: Any]])
        incomingCollections.append(["id": "must-not-insert", "title": "Pending collection", "introduction": "", "rank": 0])
        older["collections"] = incomingCollections
        // Apple now owns the literal shared ID; Zebra still owns its qualified ID and Z0.
        let apple = try Clipping(uid: "shared", collectionUID: collection.uid, rank: 1, excerpt: "Apple", source: source, preserveUID: true)
        let a0 = ClippingCommentRevision(uid: "A0", clippingUID: apple.uid, parentUID: nil, comment: "Apple original A0")
        container.mainContext.insert(apple); container.mainContext.insert(a0)
        try container.mainContext.save()
        let before = TopicStudies.json(try Clippings.exportRows(container.mainContext))
        XCTAssertThrowsError(try Clippings.importRows(older, context: container.mainContext)) { error in
            XCTAssertTrue(error.localizedDescription.contains("already belongs to different words or a different source"))
        }
        // Refusal precedes every insertion, even the unrelated new collection in this archive.
        XCTAssertNil(try actions.clippingCollection("must-not-insert"))
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<Clipping>()).count, 2)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<ClippingCommentRevision>()).count, 2)
        XCTAssertEqual(try actions.clippingCommentHeads(apple.uid).map(\.uid), [a0.uid])
        XCTAssertEqual(try actions.clippingCommentHeads(apple.uid).map(\.comment), [a0.comment])
        XCTAssertEqual(try actions.clippingCommentHeads(zebra.uid).map(\.uid), [z0.uid])
        XCTAssertEqual(try actions.clippingCommentHeads(zebra.uid).map(\.comment), [z0.comment])
        XCTAssertEqual(TopicStudies.json(try Clippings.exportRows(container.mainContext)), before)
        let archive = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(archive, context: fresh.mainContext, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(try restored.clipping(apple.uid)?.excerpt, "Apple")
        XCTAssertEqual(try restored.clipping(zebra.uid)?.excerpt, "Zebra")
        XCTAssertEqual(try restored.clippingCommentHeads(apple.uid).map(\.comment), [a0.comment])
        XCTAssertEqual(try restored.clippingCommentHeads(zebra.uid).map(\.comment), [z0.comment])
        XCTAssertEqual(TopicStudies.json(try Clippings.exportRows(fresh.mainContext)), before)
    }

}
