import Foundation
import SwiftData

/// An extra place for the same note. Words and drawings stay in its immutable revisions.
@Model
final class NoteAttachment {
    #Index<NoteAttachment>([\.noteUID], [\.resource, \.book, \.chapter])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var noteUID: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int = 0
    var end: Int = 0
    var sourceHash: String = ""
    @Attribute(.allowsCloudEncryption) var quote: String = ""
    var startOffset: Int = 0
    var endOffset: Int = 0
    @Attribute(.allowsCloudEncryption) var contextBefore: String = ""
    @Attribute(.allowsCloudEncryption) var contextAfter: String = ""
    var endChapter: Int?
    var endVerse: Int?
    var endVerseOffset: Int?
    @Attribute(.allowsCloudEncryption) var tailQuote: String = ""
    @Attribute(.allowsCloudEncryption) var tailContextAfter: String = ""
    var tailSourceHashesJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var placeLabel: String = ""
    /// Ordered state of this logical place, shared by all known duplicate rows. An initial
    /// offline attachment stays at generation zero, so arriving late cannot undo a removal.
    var stateVersion: Int = 0
    var stateChangedAt: Date?
    var stateChangeUID: String = ""
    var createdAt: Date = Date.now
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), noteUID: String, anchor: Anchor, label: String = "") {
        self.uid = uid; self.noteUID = noteUID
        resource = anchor.resource; book = anchor.book; chapter = anchor.chapter
        start = anchor.start; end = anchor.end; sourceHash = anchor.sourceHash
        quote = anchor.quote; startOffset = anchor.startOffset; endOffset = anchor.endOffset
        contextBefore = anchor.contextBefore; contextAfter = anchor.contextAfter
        endChapter = anchor.endChapter; endVerse = anchor.endVerse; endVerseOffset = anchor.endVerseOffset
        tailQuote = anchor.tailQuote; tailContextAfter = anchor.tailContextAfter; tailSourceHashesJSON = anchor.hashesJSON
        placeLabel = label
    }

    var anchor: Anchor {
        Anchor(resource: resource, book: book, chapter: chapter, start: start, end: end,
               sourceHash: sourceHash, quote: quote, startOffset: startOffset, endOffset: endOffset,
               contextBefore: contextBefore, contextAfter: contextAfter,
               endChapter: endChapter, endVerse: endVerse, endVerseOffset: endVerseOffset, tailQuote: tailQuote,
               tailContextAfter: tailContextAfter, tailSourceHashes: Anchor.hashes(tailSourceHashesJSON))
    }
    var label: String { placeLabel.isEmpty ? anchor.reference : placeLabel }
    var place: NoteAttachments.Place { NoteAttachments.Place(noteUID: noteUID, anchor: anchor) }
    var legacyPlace: NoteAttachments.Place { NoteAttachments.Place(noteUID: noteUID, anchor: anchor.firstChapter) }
    /// A tombstone written before ordered state existed is the first removal generation.
    var effectiveStateVersion: Int { max(stateVersion, deletedAt == nil ? 0 : 1) }

    func overlaps(resource: String, book: String, chapter: Int, start: Int = 1, end: Int = Int.max) -> Bool {
        anchor.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end)
    }
}

extension StudyActions {
    @discardableResult
    func attach(_ note: Note, to anchor: Anchor, label: String = "", saving: Bool = true) throws -> NoteAttachment {
        try requireHistoryNow()

        guard (self.note(note.uid) ?? note).deletedAt == nil else { throw Problem.message("Restore the note from Trash first") }
        try NoteAttachments.check(anchor)
        try checkLegacyPlace(note, to: anchor)
        var placeLabel = label
        if let sermonUID = SermonRecord.sermonUID(of: anchor.resource) {
            guard let sermon = sermon(sermonUID), sermon.deletedAt == nil else { throw Problem.message("Choose a live sermon") }
            if placeLabel.isEmpty { placeLabel = sermon.displayTitle }
        }
        guard placeLabel.count <= 500 else { throw Problem.message("Use a place label up to 500 characters") }
        let uid = note.uid
        let existing = try context.fetch(FetchDescriptor<NoteAttachment>(predicate: #Predicate { $0.noteUID == uid }))
        if let current = NoteAttachments.resolved(existing).first(where: { $0.anchor == anchor }) {
            if current.deletedAt != nil {
                try restoreAttachment(current, saving: saving)
                return NoteAttachments.resolved(existing).first(where: { $0.anchor == anchor }) ?? current
            }
            return current
        }
        // Only here, where a row would be made: one saved before is reused or restored as it was.
        try checkNotInSermon(note, at: anchor)
        let row = NoteAttachment(noteUID: note.uid, anchor: anchor, label: placeLabel)
        context.insert(row)
        keepHistoryField(row.uid, historyField(row), at: row.createdAt)
        log("note-attached", row.uid, "\(note.uid) · \(row.label)")
        do { if saving { try context.save() } } catch { context.rollback(); throw error }
        FeatureUse.count(.noteAttach)
        return row
    }

    /// Update the logical place's ordered state. Read paths resolve every duplicate before
    /// filtering live rows, including initial attachments received after this save.
    func detach(_ attachment: NoteAttachment, saving: Bool = true) throws {
        try requireHistoryNow()
        try setAttachment(attachment, removed: true, saving: saving)
    }
    func restoreAttachment(_ attachment: NoteAttachment, saving: Bool = true) throws {
        try requireHistoryNow()
        try setAttachment(attachment, removed: false, saving: saving)
    }

    /// 0.111 removes every attachment with the same first-chapter attributes. Keep the full
    /// identity for current builds. A removed place reserves its opening too: old Restore
    /// would revive every row with that opening, including a different continuation.
    func checkLegacyPlace(_ note: Note, to anchor: Anchor) throws {
        let first = anchor.firstChapter
        let originals = try noteRows(note.uid).map(\.anchor)
        let opening = "This note is already attached at \(first.reference)… "
        let reason = "An older app cannot keep two continuations with the same opening words apart. "
        if originals.contains(where: { $0 != anchor && $0.firstChapter == first }) {
            throw Problem.message(opening + "That is the note's own place. " + reason + "Choose a different passage.")
        }
        let uid = note.uid
        let rows = try context.fetch(FetchDescriptor<NoteAttachment>(predicate: #Predicate { $0.noteUID == uid }))
        if let conflict = NoteAttachments.resolved(rows).first(where: { $0.anchor != anchor && $0.anchor.firstChapter == first }) {
            if conflict.deletedAt != nil {
                throw Problem.message(opening + reason + "Open Removed attachments and choose Restore for \(conflict.anchor.reference).")
            }
            throw Problem.message(opening + "The attachment on \(conflict.anchor.reference) is already there. " + reason + "Choose a different passage.")
        }
    }

    private func setAttachment(_ row: NoteAttachment, removed: Bool, saving: Bool) throws {
        try requireHistoryNow()

        guard let note = note(row.noteUID), !(!removed && note.deletedAt != nil) else {
            throw Problem.message("Restore the attachment's note first")
        }
        let uid = row.noteUID
        let siblings = try context.fetch(FetchDescriptor<NoteAttachment>(predicate: #Predicate { $0.noteUID == uid }))
            .filter { $0.legacyPlace == row.legacyPlace }
        if !removed { try checkLegacyPlace(note, to: row.anchor) }
        guard let current = NoteAttachments.resolved(siblings).first, (current.deletedAt != nil) != removed else { return }
        guard current.effectiveStateVersion < Int.max else { throw Problem.message("This attachment's state counter is full") }
        let version = current.effectiveStateVersion + 1
        let date = Date.now, change = UUID().uuidString.lowercased()
        for item in siblings {
            keepHistoryField(item.uid, historyField(item), baseline: true)
            item.deletedAt = removed ? date : nil
            item.stateVersion = version; item.stateChangedAt = date; item.stateChangeUID = change
            keepHistoryField(item.uid, historyField(item))
        }
        log(removed ? "note-detached" : "note-attachment-restored", row.uid, "\(row.noteUID) · \(row.label)")
        do { if saving { try context.save() } } catch { context.rollback(); throw error }
        if removed { FeatureUse.count(.noteDetach) } else { FeatureUse.count(.noteAttach) }
    }

    /// A note already in a sermon (one of its pages, or put in it) isn't attached to it as well:
    /// the sermon's page lists a note once, so the row was saved and never drawn (lane old-findings).
    /// Asked only where a new row would be made.
    func checkNotInSermon(_ note: Note, at anchor: Anchor) throws {
        guard let sermonUID = SermonRecord.sermonUID(of: anchor.resource),
              sermons(holding: note).contains(where: { $0.uid == sermonUID }) else { return }
        throw Problem.message("This note is already in this sermon")
    }

    /// Whether the note has a row at this place already, live or removed (`attach` reuses or
    /// restores it, and makes none).
    func hasAttachmentRow(_ note: Note, at anchor: Anchor) -> Bool {
        let uid = note.uid
        return NoteAttachments.resolved(fetch(NoteAttachment.self, #Predicate { $0.noteUID == uid })).contains { $0.anchor == anchor }
    }

    /// The notes a live sermon holds, as `sermons(holding:)` counts them, read once for a list of
    /// notes (the chooser's rows).
    func notesHeld(inSermon sermonUID: String) -> Set<String> {
        guard let sermon = sermon(sermonUID), sermon.deletedAt == nil else { return [] }
        let resource = sermon.resource
        let put = fetch(SermonEntry.self, #Predicate { $0.sermonUID == sermonUID }).filter { $0.removedAt == nil }.map(\.noteUID)
        return Set(put).union(fetch(Note.self, #Predicate { $0.resource == resource }).map(\.uid))
    }
}

enum NoteAttachments {
    /// Full anchor identity: changing selected words, source or relocation context creates a
    /// distinct place. The parent note is part of the key, the display label is not.
    struct Place: Hashable {
        var noteUID: String
        var anchor: Anchor
    }

    /// Highest logical generation wins, then timestamp and change ID for concurrent changes.
    /// Legacy tombstones rank above every initial attach, even with a skewed device clock.
    /// Keep raw rows in exports; resolve them only for presentation and current-state actions.
    @MainActor static func resolved(_ rows: [NoteAttachment]) -> [NoteAttachment] {
        Dictionary(grouping: rows, by: \.legacyPlace).values.compactMap { group -> NoteAttachment? in
            guard let current = group.max(by: { a, b in
                if a.effectiveStateVersion != b.effectiveStateVersion { return a.effectiveStateVersion < b.effectiveStateVersion }
                let first = a.stateChangedAt ?? a.deletedAt ?? a.createdAt
                let second = b.stateChangedAt ?? b.deletedAt ?? b.createdAt
                if first != second { return first < second }
                // Equal-generation changes at the same instant favor removal, then use stable
                // IDs so every device and the CLI reach the same answer regardless of arrival.
                if (a.deletedAt != nil) != (b.deletedAt != nil) { return a.deletedAt == nil }
                let firstID = a.stateChangeUID.isEmpty ? a.uid : a.stateChangeUID
                let secondID = b.stateChangeUID.isEmpty ? b.uid : b.stateChangeUID
                if firstID != secondID { return firstID < secondID }
                return a.uid < b.uid
            }) else { return nil }
            guard Set(group.map(\.place)).count > 1,
                  let reserved = group.min(by: { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }) else { return current }
            // Offline devices can create incompatible tails before either sees the other.
            // Show the first reserved tail with the whole legacy group's state. This detached
            // projection never writes during a read; every raw tail stays in the archive.
            let shown = NoteAttachment(uid: reserved.uid, noteUID: reserved.noteUID, anchor: reserved.anchor, label: reserved.placeLabel)
            shown.createdAt = reserved.createdAt; shown.deletedAt = current.deletedAt
            shown.stateVersion = current.stateVersion; shown.stateChangedAt = current.stateChangedAt
            shown.stateChangeUID = current.stateChangeUID
            return shown
        }.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
    }

    static func check(_ anchor: Anchor) throws {
        let kind = anchor.resource.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        guard anchor.validTail, anchor.resource == StudyBible.id || ((Reading.Kind.allCases.map(\.prefix) + ["session"]).contains(kind) && anchor.resource.contains(":") && !anchor.resource.hasSuffix(":")),
              (anchor.resource.hasPrefix("session:") || !anchor.book.isEmpty), anchor.chapter > 0, anchor.start > 0, anchor.end >= anchor.start,
              anchor.end - anchor.start < 10_000, anchor.startOffset >= 0, anchor.endOffset >= 0 else {
            throw StudyActions.Problem.message("Choose a passage or a place in a book or sermon")
        }
    }

    @MainActor static func exportRows(_ rows: [NoteAttachment]) -> [[String: Any]] {
        rows.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
            StudyExport.anchorRow($0.anchor).merging([
                "id": $0.uid, "note_id": $0.noteUID,
                "state_version": $0.stateVersion, "state_changed_at": StudyExport.iso($0.stateChangedAt), "state_change_id": $0.stateChangeUID,
                "place_label": $0.placeLabel, "created_at": StudyExport.iso($0.createdAt), "deleted_at": StudyExport.iso($0.deletedAt)]) { $1 }
        }
    }

    /// Import only new IDs, including tombstones. An older backup never undoes a later removal.
    @MainActor static func importRows(_ rows: [[String: Any]], context: ModelContext, library: Library? = nil) throws -> (added: Int, problems: [String]) {
        let notes = Set(try context.fetch(FetchDescriptor<Note>()).map(\.uid))
        var have = Set(try context.fetch(FetchDescriptor<NoteAttachment>()).map(\.uid))
        var added = 0, problems: [String] = []
        for row in rows {
            guard let uid = row["id"] as? String, !uid.isEmpty else { problems.append("Left out an attachment without an ID"); continue }
            if have.contains(uid) { continue }
            guard let note = row["note_id"] as? String, notes.contains(note), let anchor = WebImport.anchor(row),
                  (try? check(anchor)) != nil else { problems.append("Left out attachment \(uid): its note or place is missing"); continue }
            guard let created = WebImport.date(row["created_at"]),
                  row["deleted_at"] == nil || row["deleted_at"] is NSNull || WebImport.date(row["deleted_at"]) != nil else {
                problems.append("Left out attachment \(uid): its dates cannot be read"); continue
            }
            if anchor.resource == StudyBible.id, let library {
                guard let chapter = library.chapter(anchor.book, anchor.chapter), chapter.sha256 == anchor.sourceHash,
                      let exact = try? StudyActions.anchor(in: chapter, start: anchor.start, end: anchor.end,
                                                          startOffset: anchor.startOffset, endOffset: anchor.endOffset), exact.quote == anchor.quote else {
                    problems.append("Left out attachment \(uid): its quoted words aren't in this \(StudyBible.id)"); continue
                }
            }
            if let library, (try? anchor.checked(in: library)) == nil {
                problems.append("Left out attachment \(uid): its continuation isn't in this \(StudyBible.id)"); continue
            }
            let attachment = NoteAttachment(uid: uid, noteUID: note, anchor: anchor, label: row["place_label"] as? String ?? "")
            let version: Int
            if let raw = row["state_version"] {
                guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.isFinite, number.doubleValue == Double(number.intValue), number.intValue >= 0 else {
                    problems.append("Left out attachment \(uid): its state version cannot be read"); continue
                }
                version = number.intValue
            } else { version = 0 }
            guard row["state_changed_at"] == nil || row["state_changed_at"] is NSNull || WebImport.date(row["state_changed_at"]) != nil,
                  row["state_change_id"] == nil || row["state_change_id"] is String else {
                problems.append("Left out attachment \(uid): its state change cannot be read"); continue
            }
            attachment.createdAt = created
            attachment.deletedAt = WebImport.date(row["deleted_at"])
            attachment.stateVersion = version
            attachment.stateChangedAt = WebImport.date(row["state_changed_at"])
            attachment.stateChangeUID = row["state_change_id"] as? String ?? ""
            context.insert(attachment); have.insert(uid); added += 1
        }
        return (added, problems)
    }
}
