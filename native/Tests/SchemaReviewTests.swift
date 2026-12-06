import SwiftData
import XCTest

@MainActor
final class SchemaReviewTests: SchemaWaveTestCase {
    /// 0.111's Place contains only the attributes it knows, including quotation context.
    struct LegacyPlace: Hashable {
        var note: String
        var resource: String
        var book: String
        var chapter: Int
        var start: Int
        var end: Int
        var hash: String
        var quote: String
        var startOffset: Int
        var endOffset: Int
        var before: String
        var after: String
        init(_ row: NoteAttachment) {
            note = row.noteUID; resource = row.resource; book = row.book; chapter = row.chapter
            start = row.start; end = row.end; hash = row.sourceHash; quote = row.quote
            startOffset = row.startOffset; endOffset = row.endOffset
            before = row.contextBefore; after = row.contextAfter
        }
    }

    /// The resolver and Remove/Restore from v0.111.0-b143, with its first-chapter Place.
    private func legacyResolved(_ rows: [NoteAttachment]) -> [NoteAttachment] {
        Dictionary(grouping: rows, by: LegacyPlace.init).values.compactMap { group in
            group.max { a, b in
                if a.effectiveStateVersion != b.effectiveStateVersion { return a.effectiveStateVersion < b.effectiveStateVersion }
                let first = a.stateChangedAt ?? a.deletedAt ?? a.createdAt
                let second = b.stateChangedAt ?? b.deletedAt ?? b.createdAt
                if first != second { return first < second }
                if (a.deletedAt != nil) != (b.deletedAt != nil) { return a.deletedAt == nil }
                let firstID = a.stateChangeUID.isEmpty ? a.uid : a.stateChangeUID
                let secondID = b.stateChangeUID.isEmpty ? b.uid : b.stateChangeUID
                return firstID == secondID ? a.uid < b.uid : firstID < secondID
            }
        }
    }

    private func legacySet(_ row: NoteAttachment, removed: Bool, in rows: [NoteAttachment]) throws {
        let siblings = rows.filter { LegacyPlace($0) == LegacyPlace(row) }
        let current = try XCTUnwrap(legacyResolved(siblings).first)
        guard (current.deletedAt != nil) != removed else { return }
        let version = current.effectiveStateVersion + 1
        let date = Date.now, change = UUID().uuidString.lowercased()
        for item in siblings {
            item.deletedAt = removed ? date : nil
            item.stateVersion = version; item.stateChangedAt = date; item.stateChangeUID = change
        }
    }

    func testLegacyPlaceRemainsReservedThroughRemovalAndOldClientRestore() throws {
        let note = try model.actions.newNote(anchor(1), body: "Two possible continuations")
        let a = try crossChapter(), b = try crossChapter(end: 5)
        XCTAssertNotEqual(NoteAttachments.Place(noteUID: note.uid, anchor: a), .init(noteUID: note.uid, anchor: b))
        let first = try model.actions.attach(note, to: a)
        XCTAssertThrowsError(try model.actions.attach(note, to: b)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("This note is already attached at Example 7:24–25"))
        }
        try model.actions.detach(first)
        XCTAssertThrowsError(try model.actions.attach(note, to: b)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Restore"))
        }
        let duplicate = NoteAttachment(noteUID: note.uid, anchor: a)
        container.mainContext.insert(duplicate)  // a late initial copy, including alongside the tombstone
        let all = try container.mainContext.fetch(FetchDescriptor<NoteAttachment>())
        XCTAssertEqual(all.count, 2)
        XCTAssertNotNil(legacyResolved(all).first?.deletedAt)
        for removed in [false, true, false] {
            try legacySet(first, removed: removed, in: all)
            XCTAssertEqual(legacyResolved(all).first?.deletedAt != nil, removed)
            XCTAssertEqual(NoteAttachments.resolved(all).first?.deletedAt != nil, removed)
            XCTAssertTrue(all.allSatisfy { ($0.deletedAt != nil) == removed })
            XCTAssertEqual(Set(all.map(\.place)).count, 1, "Old Restore must never revive a second tail")
            XCTAssertThrowsError(try model.actions.attach(note, to: b))
        }
        XCTAssertEqual(Set(all.map(LegacyPlace.init)).count, 1)
    }

    func testOfflineTailCollisionsConvergeAndOldClientChangesReachEveryCopy() throws {
        let other = try freshContainer(), remote = StudyActions(context: other.mainContext)
        let localNote = try model.actions.newNote(noPassage("offline-places"), body: "Mac words")
        let remoteNote = try remote.newNote(noPassage("offline-places"), body: "Phone words")
        let first = try model.actions.attach(localNote, to: crossChapter())
        let second = try remote.attach(remoteNote, to: crossChapter(end: 5))
        first.createdAt = Date(timeIntervalSince1970: 100)
        second.createdAt = Date(timeIntervalSince1970: 200)
        func receive(_ row: NoteAttachment, in context: ModelContext) {
            let copy = NoteAttachment(uid: row.uid, noteUID: row.noteUID, anchor: row.anchor)
            copy.createdAt = row.createdAt; context.insert(copy)
        }
        receive(second, in: container.mainContext); receive(first, in: other.mainContext)
        for (context, actions, note) in [(container.mainContext, model.actions, localNote), (other.mainContext, remote, remoteNote)] {
            try context.save()
            let all = try context.fetch(FetchDescriptor<NoteAttachment>())
            XCTAssertEqual(Set(all.map(\.place)).count, 2, "Both full tails stay recoverable")
            XCTAssertEqual(NoteAttachments.resolved(all).map(\.uid), [first.uid])
            XCTAssertEqual(NoteAttachments.resolved(Array(all.reversed())).map(\.uid), [first.uid])
            XCTAssertFalse(context.hasChanges, "Read resolution must not write to the study")
            XCTAssertEqual(legacyResolved(all).count, 1)
            for removed in [true, false] {
                try legacySet(all[0], removed: removed, in: all)
                let shown = try XCTUnwrap(NoteAttachments.resolved(all).first)
                XCTAssertEqual(shown.anchor, first.anchor)
                XCTAssertEqual(shown.deletedAt != nil, removed)
            }
            try actions.detach(XCTUnwrap(NoteAttachments.resolved(all).first))
            XCTAssertTrue(all.allSatisfy { $0.deletedAt != nil })
            try actions.restoreAttachment(XCTUnwrap(NoteAttachments.resolved(all).first))
            XCTAssertTrue(all.allSatisfy { $0.deletedAt == nil })
            XCTAssertThrowsError(try actions.attach(note, to: second.anchor))
            XCTAssertThrowsError(try actions.restoreAttachment(XCTUnwrap(all.first { $0.anchor == second.anchor })))
            XCTAssertEqual(try actions.attach(note, to: first.anchor).anchor, first.anchor)
            let fresh = try freshContainer()
            _ = try WebImport.run(StudyExport.data(context), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
            let kept = try fresh.mainContext.fetch(FetchDescriptor<NoteAttachment>())
            XCTAssertEqual(Set(kept.map(\.place)).count, 2)
            XCTAssertEqual(NoteAttachments.resolved(kept).map(\.uid), [first.uid])
        }
    }

    func testOriginalPlaceAlsoRefusesTailOnlyCollision() throws {
        let note = try model.actions.newNote(crossChapter(), body: "Original continuation")
        XCTAssertThrowsError(try model.actions.attach(note, to: crossChapter(end: 5)))
    }

    func testOwnPlaceCollisionNamesTheNotesOwnPlaceWithoutOfferingRestore() throws {
        let note = try model.actions.newNote(crossChapter(), body: "Original continuation")
        XCTAssertThrowsError(try model.actions.attach(note, to: crossChapter(end: 5))) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.hasPrefix("This note is already attached at Example 7:24–25"))
            XCTAssertTrue(message.contains("note's own place"))
            XCTAssertFalse(message.contains("Restore"))
            XCTAssertFalse(message.contains("Removed attachments"))
        }
    }

    func testLiveAttachmentCollisionNamesTheExistingPlaceWithoutOfferingRestore() throws {
        let note = try model.actions.newNote(anchor(1), body: "An existing attachment")
        _ = try model.actions.attach(note, to: crossChapter())
        XCTAssertThrowsError(try model.actions.attach(note, to: crossChapter(end: 5))) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("attachment on Example 7:24–8:2 is already there"))
            XCTAssertFalse(message.contains("Restore"))
            XCTAssertFalse(message.contains("Removed attachments"))
        }
    }

    func testRemovedAttachmentCollisionPointsToRemovedAttachmentsRestore() throws {
        let note = try model.actions.newNote(anchor(1), body: "A removed attachment")
        let attachment = try model.actions.attach(note, to: crossChapter())
        try model.actions.detach(attachment)
        XCTAssertThrowsError(try model.actions.attach(note, to: crossChapter(end: 5))) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("Removed attachments"))
            XCTAssertTrue(message.contains("choose Restore"))
            XCTAssertTrue(message.contains("Example 7:24–8:2"))
        }
    }

    func testHighlightRemovalAndUndoKeepDuplicateNotesLinkedAsOneNote() throws {
        let mark = try model.actions.highlight(firstPart(), color: "blue")
        let note = try model.actions.newNote(firstPart(), body: "Linked continuation", highlightUID: mark.uid)
        note.anchor = try crossChapter()
        let copy = Note(uid: note.uid, anchor: note.anchor, createdAt: note.createdAt)
        copy.highlightUID = mark.uid; container.mainContext.insert(copy); try container.mainContext.save()
        try model.actions.remove(mark)
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<Note>()).allSatisfy { $0.highlightUID == nil })
        try model.actions.undo(XCTUnwrap(model.actions.latestHighlightAction()))
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<Note>()).allSatisfy { $0.highlightUID == mark.uid })
    }

    func testConcurrentCaptureSavesResolveBeforeFilteringAndKeepAllRevisionsThroughRestore() throws {
        let other = try freshContainer(), remote = StudyActions(context: other.mainContext)
        let local = try model.actions.newNote(noPassage("shared-capture"), body: "Words from the Mac")
        let phone = try remote.newNote(noPassage("shared-capture"), body: "Words from the phone")
        func receivePhoneRow() {
            let copy = Note(uid: phone.uid, anchor: phone.anchor, createdAt: phone.createdAt)
            copy.notebookUID = phone.notebookUID
            container.mainContext.insert(copy)
        }
        receivePhoneRow()
        let revision = try XCTUnwrap(remote.current(phone))
        container.mainContext.insert(NoteRevision(uid: revision.uid, noteUID: phone.uid, parentUID: nil,
                                                  body: revision.body, createdAt: revision.createdAt, device: revision.device))
        try container.mainContext.save(); model.changed()
        XCTAssertEqual(model.allNotes().map(\.uid), [local.uid])
        XCTAssertEqual(model.actions.heads(of: local.uid).count, 2)
        XCTAssertEqual(model.actions.fetch(Note.self).count, 1)
        let notebook = try model.actions.notebook(named: "Both devices")
        try model.actions.file("note", local.uid, in: notebook)
        try model.actions.addTag("shared", to: "note", local.uid)
        try model.actions.retitle(local, to: "One shared title")
        _ = try model.actions.attach(local, to: anchor(2))
        model.changed()
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).map(\.uid), [local.uid])
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<Note>()).allSatisfy { $0.notebookUID == notebook.uid })
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<Note>()).allSatisfy { $0.title == "One shared title" })
        try model.actions.trash(local)
        receivePhoneRow()  // an initial live copy arriving after removal cannot resurrect the uid
        try container.mainContext.save(); model.changed()
        XCTAssertTrue(model.allNotes().isEmpty)
        XCTAssertEqual(model.trashed().map(\.uid), [local.uid])
        XCTAssertNotNil(model.actions.note(local.uid)?.deletedAt)
        XCTAssertTrue(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).isEmpty)
        XCTAssertNil(model.attachmentLookup()?.notes[local.uid])
        let archive = try StudyExport.build(container.mainContext)
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        XCTAssertEqual(rows("notes", in: books).count, 1)
        XCTAssertEqual(rows("revisions", in: books).count, 2)
        let fresh = try freshContainer()
        _ = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext,
                              library: library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(Set(restored.revisions(of: local.uid).map(\.body)), ["Words from the Mac", "Words from the phone"])
        XCTAssertNotNil(restored.note(local.uid)?.deletedAt)
        XCTAssertEqual(restored.note(local.uid)?.notebookUID, notebook.uid)
        XCTAssertEqual(restored.tags(of: local.uid).map(\.name), ["shared"])
        try model.actions.trash(local, restore: true); model.changed()
        XCTAssertEqual(model.allNotes().map(\.uid), [local.uid])
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<Note>()).allSatisfy { $0.deletedAt == nil })
        try model.actions.file("note", local.uid, in: nil)
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<Note>()).allSatisfy { $0.notebookUID == nil })
    }

    func testRepairedContinuationIsKeptForNotesAndAttachmentsIncludingTombstones() throws {
        let source = """
        ---
        book: "Example"
        chapter: 8
        testament: OT
        book_order: 1
        verses: 1
        translation: NASB95
        type: scripture
        ---
        # Example 8
        Example 8:1 — A repaired invented line. ^v1
        """
        let ninth = source.replacingOccurrences(of: "chapter: 8", with: "chapter: 9")
            .replacingOccurrences(of: "Example 8", with: "Example 9")
            .replacingOccurrences(of: "A repaired invented line", with: "The original ninth chapter")
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(ninth.utf8))))
        let covering = try StudyActions.anchor(in: library, passage: PassageRef(book: "Example", chapter: 7, verse: 24, endChapter: 9, endVerse: 1))
        for attachment in [false, true] {
            for removed in [false, true] {
                let fresh = try freshContainer(), context = fresh.mainContext
                let note = Note(anchor: try (attachment ? anchor(1) : covering))
                context.insert(note)
                if attachment {
                    let row = NoteAttachment(noteUID: note.uid, anchor: covering)
                    row.deletedAt = removed ? .now : nil; context.insert(row)
                } else { note.deletedAt = removed ? .now : nil }
                try context.save()
                for chapter in [8, 9] {
                    let changed = source.replacingOccurrences(of: "chapter: 8", with: "chapter: \(chapter)")
                        .replacingOccurrences(of: "Example 8", with: "Example \(chapter)")
                    let repaired = try XCTUnwrap(ScriptureParser.parse(Data(changed.utf8)))
                    var report = ScriptureImport.Report()
                    XCTAssertEqual(try ScriptureImport.take(repaired, library: library, context: context, report: &report), .kept)
                    XCTAssertEqual(library.hash(book: "Example", chapter: chapter), covering.tailSourceHashes.first { $0.chapter == chapter }?.hash)
                }
            }
        }
    }

    func testLateDuplicateRemovalCannotUndoRestoreAcrossTwoStoresAndVerifiedRestore() throws {
        let other = try freshContainer(), remote = StudyActions(context: other.mainContext)
        let local = try model.actions.newNote(noPassage("restored-capture"), body: "Mac words")
        let phone = try remote.newNote(noPassage("restored-capture"), body: "Phone words")
        try remote.trash(phone)
        try model.actions.trash(local); try model.actions.trash(local, restore: true)
        // Deliver the actual remote removal only after the local Restore.
        let late = Note(uid: phone.uid, anchor: phone.anchor, createdAt: phone.createdAt)
        late.deletedAt = phone.deletedAt; late.stateVersion = phone.stateVersion
        late.stateChangedAt = phone.stateChangedAt; late.stateChangeUID = phone.stateChangeUID
        container.mainContext.insert(late)
        let revision = try XCTUnwrap(remote.current(phone))
        container.mainContext.insert(NoteRevision(uid: revision.uid, noteUID: phone.uid, parentUID: nil,
                                                  body: revision.body, createdAt: revision.createdAt))
        try container.mainContext.save(); model.changed()
        XCTAssertEqual(model.allNotes().map(\.uid), [local.uid])
        XCTAssertTrue(model.trashed().isEmpty)
        let archive = try StudyExport.data(container.mainContext), fresh = try freshContainer()
        _ = try WebImport.run(archive, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        let note = try XCTUnwrap(restored.note(local.uid))
        XCTAssertNil(note.deletedAt); XCTAssertEqual(note.stateVersion, 2)
        XCTAssertEqual(note.stateChangeUID, local.stateChangeUID)
        XCTAssertEqual(try XCTUnwrap(note.stateChangedAt).timeIntervalSince1970,
                       try XCTUnwrap(local.stateChangedAt).timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(Set(restored.revisions(of: local.uid).map(\.body)), ["Mac words", "Phone words"])
        try restored.trash(note)
        let initial = Note(uid: note.uid, anchor: note.anchor, createdAt: .distantFuture)
        fresh.mainContext.insert(initial); try fresh.mainContext.save()
        XCTAssertNotNil(restored.note(note.uid)?.deletedAt, "A late initial live copy still loses to Trash")
    }

    func testLegacyDeletedAtEditsWinTheirStampButLoseToNewStampThroughVerifiedRestore() throws {
        for stampedRemoved in [true, false] {
            let source = try freshContainer(), actions = StudyActions(context: source.mainContext)
            let note = try actions.newNote(anchor(1), body: "Words kept through both clients")
            let copy = Note(uid: note.uid, anchor: note.anchor, createdAt: note.createdAt)
            source.mainContext.insert(copy); try source.mainContext.save()
            try actions.trash(note)
            if !stampedRemoved { try actions.trash(note, restore: true) }
            let version = note.stateVersion, at = note.stateChangedAt, change = note.stateChangeUID
            let stamped = try XCTUnwrap(rows("notes", in: StudyExport.build(source.mainContext)).first)

            // v0.111.0-b143 changes only deletedAt on the selected physical copy.
            copy.deletedAt = stampedRemoved ? nil : .now
            try source.mainContext.save()
            for row in [note, copy] {
                XCTAssertEqual(row.stateVersion, version)
                XCTAssertEqual(row.stateChangedAt, at)
                XCTAssertEqual(row.stateChangeUID, change)
            }
            for order in [[note, copy], [copy, note]] {
                XCTAssertEqual(NoteRows.resolved(order).first?.deletedAt != nil, !stampedRemoved)
            }
            XCTAssertEqual(actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).count, stampedRemoved ? 1 : 0)
            let archive = try StudyExport.build(source.mainContext)
            let legacy = try XCTUnwrap(rows("notes", in: archive).first)
            XCTAssertEqual(legacy["deleted_at"] is NSNull, stampedRemoved)

            let fresh = try freshContainer(), restored = StudyActions(context: fresh.mainContext)
            _ = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext,
                                  library: library, mode: .verifiedFreshRestore)
            let kept = try XCTUnwrap(restored.note(note.uid))
            XCTAssertEqual(kept.deletedAt != nil, !stampedRemoved)
            XCTAssertEqual(restored.current(kept)?.body, "Words kept through both clients")
            func deliver(_ row: [String: Any], in context: ModelContext) throws {
                let received = Note(uid: note.uid, anchor: note.anchor, createdAt: note.createdAt)
                received.deletedAt = WebImport.date(row["deleted_at"])
                try NoteRows.importState(row, into: received)
                context.insert(received); try context.save()
            }
            try deliver(stamped, in: fresh.mainContext)  // the other, fully synced copy after restore
            XCTAssertEqual(restored.note(note.uid)?.deletedAt != nil, !stampedRemoved)

            // The next new-build stamp wins even if the old-build edit arrives again afterward.
            try restored.trash(kept, restore: !stampedRemoved)
            try deliver(legacy, in: fresh.mainContext)
            XCTAssertEqual(restored.note(note.uid)?.deletedAt != nil, stampedRemoved)
            let final = try freshContainer()
            _ = try WebImport.run(StudyExport.data(fresh.mainContext), context: final.mainContext,
                                  library: library, mode: .verifiedFreshRestore)
            XCTAssertEqual(StudyActions(context: final.mainContext).note(note.uid)?.deletedAt != nil, stampedRemoved)
        }
    }

    func testConcurrentLegacyTrashesAtOneStampChooseLatestRemovalDateRegardlessOfRowOrder() throws {
        let note = try model.actions.newNote(anchor(1), body: "Two old-build removals")
        let copy = Note(uid: note.uid, anchor: note.anchor, createdAt: note.createdAt)
        container.mainContext.insert(copy); try container.mainContext.save()
        try model.actions.trash(note); try model.actions.trash(note, restore: true)
        let first = Date.now, last = first.addingTimeInterval(1)
        note.deletedAt = first; copy.deletedAt = last  // both old writers leave the stamp untouched
        try container.mainContext.save()
        XCTAssertEqual(NoteRows.resolved([note, copy]).first?.deletedAt, last)
        XCTAssertEqual(NoteRows.resolved([copy, note]).first?.deletedAt, last)
    }

    func testNoteStateArchivesAcceptLegacyDefaultsAndRejectMalformedOrder() throws {
        for place in [try anchor(1), noPassage("old-capture")] {
            let source = try freshContainer(), actions = StudyActions(context: source.mainContext)
            _ = try actions.newNote(place, body: "An older archive's words")
            let original = try StudyExport.build(source.mainContext)
            func changing(_ edit: (inout [String: Any]) -> Void) -> [String: Any] {
                var archive = original
                var section = place.resource == "NASB95" ? archive : archive["book_study"] as! [String: Any]
                var notes = rows("notes", in: section)
                edit(&notes[0]); section["notes"] = notes
                if place.resource == "NASB95" { archive = section } else { archive["book_study"] = section }
                return archive
            }
            let legacy = changing { row in
                for key in ["state_version", "state_changed_at", "state_change_id", "state_deleted"] { row.removeValue(forKey: key) }
            }
            let fresh = try freshContainer()
            let legacyData = try JSONSerialization.data(withJSONObject: legacy)
            _ = try WebImport.run(legacyData, context: fresh.mainContext,
                                  library: library, mode: .verifiedFreshRestore)
            XCTAssertEqual(StudyActions(context: fresh.mainContext).fetch(Note.self).first?.stateVersion, 0)
            let again = try WebImport.preview(legacyData, context: fresh.mainContext)
            XCTAssertTrue(again.conflicting.isEmpty, "An older backup must match its own restored notes")
            XCTAssertTrue(again.added.isEmpty)
            let malformed: [(String, Any)] = [("state_version", -1), ("state_version", true), ("state_version", 1.5),
                                             ("state_changed_at", "yesterday"), ("state_change_id", 123),
                                             ("state_deleted", 0), ("state_deleted", 1), ("state_deleted", "true")]
            for (key, value) in malformed {
                let archive = changing { $0[key] = value }, empty = try freshContainer()
                let data = try JSONSerialization.data(withJSONObject: archive)
                XCTAssertThrowsError(try WebImport.preview(data, context: empty.mainContext), key)
                XCTAssertThrowsError(try WebImport.run(data, context: empty.mainContext, library: library, mode: .verifiedFreshRestore), key)
                XCTAssertTrue(try empty.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
            }
        }
    }

    func testBulkUnfileAndUndoUpdateEveryEqualNoteCopy() throws {
        let note = try model.actions.newNote(noPassage("bulk-capture"), body: "Shared words")
        let notebook = Notebook(uid: "z", name: "Both copies")
        container.mainContext.insert(notebook)
        note.notebookUID = notebook.uid
        let copy = Note(uid: note.uid, anchor: note.anchor, createdAt: note.createdAt)
        copy.notebookUID = notebook.uid; container.mainContext.insert(copy)
        try container.mainContext.save()
        let item = StudyActions.Item(type: "note", uid: note.uid)
        let before = try model.actions.file([item], in: nil)
        XCTAssertEqual(before.count, 1)
        XCTAssertTrue(try model.actions.noteRows(note.uid).allSatisfy { $0.notebookUID == nil })
        XCTAssertNil(model.actions.note(note.uid)?.notebookUID)
        try model.actions.refile(before)
        XCTAssertTrue(try model.actions.noteRows(note.uid).allSatisfy { $0.notebookUID == notebook.uid })
        _ = try model.actions.file([item], in: nil)
        let unfiled = try model.actions.file([item], in: notebook)
        XCTAssertEqual(unfiled.count, 1, "An Unfiled origin must remain in the Undo map")
        try model.actions.refile(unfiled)
        XCTAssertTrue(try model.actions.noteRows(note.uid).allSatisfy { $0.notebookUID == nil })
    }

    func testWritingTargetOpensInAndCrossesIntoContinuationForOriginalAndAttachment() throws {
        for attached in [false, true] {
            let note = try model.actions.newNote(attached ? anchor(1) : crossChapter(), body: "Keep writing into this note")
            if attached { _ = try model.actions.attach(note, to: crossChapter()) }
            model.changed(); model.location = .init(book: "Example", chapter: 8)
            model.open(note)
            XCTAssertNil(model.noteForNewWriting)
            model.location = .init(book: "Example", chapter: 7); model.writeInto(note.uid)
            model.location = .init(book: "Example", chapter: 8)
            XCTAssertNil(model.writingInto)
            XCTAssertNil(model.noteForNewWriting)
            model.editing = nil
        }
    }
}

extension ClaudeOpsTests {
    func testHighlightedCrossChapterAddNoteKeepsItsLinkThroughVerifiedRestore() async throws {
        let fixture = SchemaWaveTestCase(); try await fixture.setUp()
        defer { UserDefaults.standard.removePersistentDomain(forName: fixture.suite) }
        let model = try XCTUnwrap(fixture.model)
        let report = run([["op": "addNote", "passage": "Example 7:24–8:2", "body": "Linked invented words", "highlight": "blue"]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let note = try XCTUnwrap(model.actions.fetch(Note.self).first)
        let linked = try XCTUnwrap(note.highlightUID)
        XCTAssertEqual(model.actions.mark(linked)?.anchor, note.anchor.firstChapter)
        let fresh = try fixture.freshContainer()
        _ = try WebImport.run(StudyExport.data(model.context), context: fresh.mainContext,
                              library: fixture.library, mode: .verifiedFreshRestore)
        XCTAssertEqual(StudyActions(context: fresh.mainContext).note(note.uid)?.highlightUID, linked)
    }

    func testAttachOperationExplainsLegacyTailCollisionWithoutChangingPlaces() async throws {
        let fixture = SchemaWaveTestCase(); try await fixture.setUp()
        defer { UserDefaults.standard.removePersistentDomain(forName: fixture.suite) }
        let model = try XCTUnwrap(fixture.model)
        let note = try model.actions.newNote(fixture.anchor(1), body: "Existing continuation")
        _ = try model.actions.attach(note, to: fixture.crossChapter())
        let report = run([["op": "attach", "note": note.uid, "passage": "Example 7:24–8:5"]], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["problem"])
        XCTAssertTrue(report.outcomes.first?.detail.contains("already attached at Example 7:24–25") == true)
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 1)
    }

    func testAttachOperationRefusesRemovedOpeningAndPointsToRestore() async throws {
        let fixture = SchemaWaveTestCase(); try await fixture.setUp()
        defer { UserDefaults.standard.removePersistentDomain(forName: fixture.suite) }
        let model = try XCTUnwrap(fixture.model)
        let note = try model.actions.newNote(fixture.anchor(1), body: "Keep the removed place")
        let removed = try model.actions.attach(note, to: fixture.crossChapter())
        try model.actions.detach(removed)
        let report = run([["op": "attach", "note": note.uid, "passage": "Example 7:24–8:5"]], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["problem"])
        XCTAssertTrue(report.outcomes.first?.detail.contains("already attached at Example 7:24–25") == true)
        XCTAssertTrue(report.outcomes.first?.detail.contains("Restore") == true)
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 1)
        XCTAssertNotNil(removed.deletedAt)
    }
}

extension FeatureUseTests {
    func testIdleRecorderDoesNotOccupyFreshRestoreAndUsageMergesByMaximum() async throws {
        let note = try model.actions.newNote(anchor(1), body: "A backup to restore")
        container.mainContext.insert(FeatureUse(uid: "compare.translations|device-a|2026-W44", featureID: "compare.translations",
                                               deviceID: "device-a", deviceKind: "mac", bucket: "2026-W44", count: 1))
        let started = FeatureUse(uid: "\(FeatureUse.countingStartID)|device-a", featureID: FeatureUse.countingStartID,
                                 deviceID: "device-a", deviceKind: "mac", bucket: "", count: 0)
        started.updatedAt = monday.addingTimeInterval(60); container.mainContext.insert(started)
        try container.mainContext.save()
        let archive = try StudyExport.data(container.mainContext), writer = recorder()
        await writer.start(at: monday)
        try await writer.flush()  // only the device's internal start marker
        XCTAssertTrue(try counts().isEmpty)
        XCTAssertEqual(try ModelContext(usageContainer).fetch(FetchDescriptor<FeatureUse>()).count, 1)
        XCTAssertTrue(try WebImport.preview(archive, context: usageContainer.mainContext).canRestoreFresh)
        await writer.record(.compareTranslations, at: monday)
        await writer.record(.compareTranslations, at: monday)
        try await writer.flush()
        XCTAssertTrue(try WebImport.preview(archive, context: usageContainer.mainContext).canRestoreFresh)
        _ = try WebImport.run(archive, context: usageContainer.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertEqual(StudyActions(context: usageContainer.mainContext).note(note.uid)?.uid, note.uid)
        XCTAssertEqual(try counts().first?.count, 2)
        let marker = try ModelContext(usageContainer).fetch(FetchDescriptor<FeatureUse>()).first { $0.featureID == FeatureUse.countingStartID }
        XCTAssertEqual(marker?.updatedAt, monday)
    }
}
