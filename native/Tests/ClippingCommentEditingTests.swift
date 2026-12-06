import SwiftData
import XCTest

@MainActor final class ClippingCommentEditingTests: XCTestCase {
    func testFailedAutosaveKeepsFurtherTypingAndReopensBeforeExplicitRetry() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let collection = try actions.makeClippingCollection(title: "Research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Invented Work", place: "Entry", key: "entry")
        let card = try actions.keepClipping(collection: collection.uid, excerpt: "Invented excerpt", source: source, comment: "Head A")
        let folder = FileManager.default.temporaryDirectory.appending(path: "clipping-recovery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let editing = ClippingCommentEditing(uid: card.uid, folder: folder)
        editing.load(actions)
        let original = try XCTUnwrap(editing.base)
        // Sync arrives after the editor loads, before the user types.
        try actions.changeClipping(card, comment: "Remote head B", base: original)
        editing.edit("My new words", actions: actions)
        XCTAssertTrue(editing.unsaved); XCTAssertTrue(editing.durable); XCTAssertNotNil(editing.error)
        XCTAssertEqual(editing.heads.map(\.comment), ["Remote head B"])
        editing.edit("My new words and further writing", actions: actions)
        editing.load(actions)
        XCTAssertEqual(editing.text, "My new words and further writing")
        XCTAssertEqual(editing.base, original, "Refresh must not silently rebase the draft")
        let reopened = ClippingCommentEditing(uid: card.uid, folder: folder)
        reopened.load(actions)
        XCTAssertTrue(reopened.unsaved); XCTAssertTrue(reopened.durable)
        XCTAssertEqual(reopened.text, editing.text)
        reopened.retry(actions)
        XCTAssertFalse(reopened.unsaved); XCTAssertNil(reopened.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.recovery.path))
        XCTAssertEqual(Set(try actions.clippingCommentHeads(card.uid).map(\.comment)), ["Remote head B", editing.text])
        let again = ClippingCommentEditing(uid: card.uid, folder: folder)
        again.load(actions)
        XCTAssertFalse(again.unsaved)
        XCTAssertTrue(again.heads.contains { $0.comment == editing.text })
    }

    func testRecoveryWriteFailureProtectsUnsavedTextAndWindowSlotsAreSeparate() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let c = try actions.makeClippingCollection(title: "Research")
        let card = try actions.keepClipping(collection: c.uid, excerpt: "Words", source: ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry"))
        let folder = FileManager.default.temporaryDirectory.appending(path: "clipping-recovery-\(UUID().uuidString)")
        try Data().write(to: folder) // A file where the recovery directory should be.
        defer { try? FileManager.default.removeItem(at: folder) }
        let editing = ClippingCommentEditing(uid: card.uid, folder: folder)
        editing.load(actions); editing.edit("Don't discard this", actions: actions)
        XCTAssertTrue(editing.unsaved); XCTAssertFalse(editing.durable); XCTAssertNotNil(editing.error)
        XCTAssertEqual(editing.text, "Don't discard this")
        XCTAssertTrue(try actions.clippingCommentHeads(card.uid).isEmpty)
        XCTAssertNotEqual(editing.recovery, ClippingCommentEditing(uid: card.uid, folder: folder, slot: 1).recovery)
    }

    func testFirstWindowDiscoversSecondaryDraftAndKeepsNewerRecoveryWriting() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let collection = try actions.makeClippingCollection(title: "Research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry")
        let card = try actions.keepClipping(collection: collection.uid, excerpt: "Invented words", source: source, comment: "Original")
        let folder = FileManager.default.temporaryDirectory.appending(path: "clipping-windows-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let secondary = ClippingCommentEditing(uid: card.uid, folder: folder, slot: 1)
        secondary.load(actions)
        let base = secondary.base
        try actions.changeClipping(card, comment: "Remote version", base: base)
        secondary.edit("Retained secondary draft", actions: actions)
        let first = ClippingCommentEditing(uid: card.uid, folder: folder, slot: 0)
        first.load(actions)
        XCTAssertEqual(first.text, "Retained secondary draft")
        XCTAssertEqual(first.base, base); XCTAssertTrue(first.unsaved); XCTAssertTrue(first.durable)
        // The other window writes after discovery. Saving the older recovered copy must not
        // delete that newer file; the first window immediately offers the next retained draft.
        secondary.edit("More writing in the secondary window", actions: actions)
        first.retry(actions)
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondary.recovery.path))
        XCTAssertTrue(first.unsaved); XCTAssertTrue(first.durable)
        XCTAssertEqual(first.text, "More writing in the secondary window")
        XCTAssertTrue(try actions.clippingCommentHeads(card.uid).contains { $0.comment == "Retained secondary draft" })
        first.retry(actions)
        XCTAssertFalse(first.unsaved); XCTAssertNil(first.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondary.recovery.path))
        XCTAssertEqual(Set(try actions.clippingCommentHeads(card.uid).map(\.comment)),
                       ["Remote version", "Retained secondary draft", "More writing in the secondary window"])
    }

    func testOwnWindowDraftAndOtherWindowDraftAreBothRecoverable() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let c = try actions.makeClippingCollection(title: "Research")
        let card = try actions.keepClipping(collection: c.uid, excerpt: "Words", source: ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry"), comment: "Original")
        let folder = FileManager.default.temporaryDirectory.appending(path: "clipping-windows-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = ClippingCommentEditing(uid: card.uid, folder: folder)
        let other = ClippingCommentEditing(uid: card.uid, folder: folder, slot: 2)
        own.load(actions); other.load(actions)
        try actions.changeClipping(card, comment: "Remote", base: own.base)
        own.edit("Own unfinished draft", actions: actions)
        other.edit("Other unfinished draft", actions: actions)
        let reopened = ClippingCommentEditing(uid: card.uid, folder: folder)
        reopened.load(actions)
        XCTAssertEqual(reopened.text, "Own unfinished draft")
        reopened.retry(actions)
        XCTAssertEqual(reopened.text, "Other unfinished draft"); XCTAssertTrue(reopened.unsaved)
        reopened.retry(actions)
        XCTAssertFalse(reopened.unsaved)
        XCTAssertEqual(Set(try actions.clippingCommentHeads(card.uid).map(\.comment)), ["Remote", "Own unfinished draft", "Other unfinished draft"])
    }


    func testEditedRecoveredDraftDoesNotEraseOpenSecondaryWindowWritingOnReopen() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let collection = try actions.makeClippingCollection(title: "Research")
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Work", place: "Entry", key: "entry")
        let card = try actions.keepClipping(collection: collection.uid, excerpt: "Invented words", source: source, comment: "Original")
        let folder = FileManager.default.temporaryDirectory.appending(path: "clipping-edited-external-draft-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let secondary = ClippingCommentEditing(uid: card.uid, folder: folder, slot: 1)
        secondary.load(actions)
        let base = secondary.base
        try actions.changeClipping(card, comment: "Remote version", base: base)
        let a = "Shared sentence. A sentence only in the secondary window."
        let b = "Shared sentence. Edited words in the first window."
        secondary.edit(a, actions: actions)
        let originalFile = try Data(contentsOf: secondary.recovery)
        let first = ClippingCommentEditing(uid: card.uid, folder: folder, slot: 0)
        first.load(actions)
        XCTAssertEqual(first.text, a)
        first.edit(b, actions: actions)
        first.retry(actions)
        XCTAssertEqual(Set(try actions.clippingCommentHeads(card.uid).map(\.comment)), ["Remote version", b], "Only the edited recovery B has been saved so far")
        XCTAssertEqual(try Data(contentsOf: secondary.recovery), originalFile, "Saving B cannot delete the unchanged file containing A")
        XCTAssertEqual(secondary.text, a)
        XCTAssertTrue(secondary.unsaved); XCTAssertTrue(secondary.durable)
        // These states allow Keep drafts for later in the open secondary window. Closing
        // that window makes no study save; a new editor must still reopen its A-only words.
        let reopenedSecondary = ClippingCommentEditing(uid: card.uid, folder: folder, slot: 1)
        reopenedSecondary.load(actions)
        XCTAssertEqual(reopenedSecondary.text, a)
        XCTAssertEqual(reopenedSecondary.base, base)
        XCTAssertTrue(reopenedSecondary.unsaved); XCTAssertTrue(reopenedSecondary.durable)
        XCTAssertEqual(first.text, a, "The first window also offers the retained original rather than discarding it")
        reopenedSecondary.retry(actions)
        XCTAssertFalse(reopenedSecondary.unsaved)
        XCTAssertEqual(Set(try actions.clippingCommentHeads(card.uid).map(\.comment)), ["Remote version", a, b])
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondary.recovery.path), "The original file may be removed once A itself is saved")
    }

}
