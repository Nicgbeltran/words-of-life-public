import Foundation
import SwiftData

/// Recovery payloads use the existing encrypted PrayerWritingDraft graph. They retain the
/// exact anchor and reviewed bases, without treating a recovered checkbox as fresh consent.
enum PrayerPeopleWritingDrafts {
    /// Hold the lease before rereading: the first window may have kept newer writing
    /// since Resume was selected. Never replace an unreadable recovery with stale words.
    static func recover(_ draft: PrayerUIDraft, store: PrayerUIDraftStore) throws -> (draft: PrayerUIDraft, lease: PrayerUIDraftLease) {
        let lease = try PrayerUIDraftLease(store: store, id: draft.id)
        let latest = try withExtendedLifetime(lease) {
            let read = try store.read()
            let filename = try PrayerUIDraftStore.fileID(draft.id) + ".json"
            guard !read.unreadable.contains(where: { $0.lastPathComponent == filename }) else {
                throw StudyActions.Problem.message("The recovery file is unreadable and kept unchanged. Recover it from unfinished writing before continuing.")
            }
            let latest = read.drafts.first { $0.id == draft.id } ?? draft
            guard latest.kind == draft.kind else { throw CocoaError(.fileReadCorruptFile) }
            // Decode before returning ownership. Any failure releases the lease for Retry.
            if latest.kind == "study-response" { _ = try response(latest) }
            else if latest.kind == "shared-reading" { _ = try sharedReview(latest) }
            else { throw CocoaError(.fileReadCorruptFile) }
            return latest
        }
        return (latest, lease)
    }
    struct Response: Codable, Equatable {
        var anchor: Anchor
        var purpose: QuestionPurpose
        var words: String
    }
    struct SharedInput: Codable, Equatable {
        var agreement = ""
        var participants = ""
        var reference = ""
        var writing = ""
        var meeting = ""
        var removed = false
    }
    struct SharedReview: Codable, Equatable {
        var input: SharedInput
        var original: SharedInput
        var observed: Set<String>
        var baseUID: String?
        var versions: [SharedReadingSnapshot]
    }
    static func response(_ draft: PrayerUIDraft) throws -> Response {
        guard draft.kind == "study-response" else { throw StudyActions.Problem.message("Choose a study-response draft") }
        let value = try PrayerReviewDraftFields.read(Response.self, from: draft)
        guard value.purpose == .prayer || value.purpose == .action else {
            throw StudyActions.Problem.message("This draft needs a prayer or practical response purpose")
        }
        return value
    }
    static func sharedReview(_ draft: PrayerUIDraft) throws -> SharedReview {
        guard draft.kind == "shared-reading" else { throw StudyActions.Problem.message("Choose a shared-reading draft") }
        let value = try PrayerReviewDraftFields.read(SharedReview.self, from: draft)
        guard value.baseUID == draft.baseUID, draft.prayerUID == (value.input.agreement.isEmpty ? nil : value.input.agreement),
              value.baseUID.map(value.observed.contains) ?? value.observed.isEmpty else {
            throw StudyActions.Problem.message("The shared-reading draft's reviewed base is incomplete. Keep it and compare before applying.")
        }
        return value
    }
}

extension StudyActions {
    /// The note and draft decision share one transaction. newNote saves immediately, so this
    /// path inserts its ordinary Note/NoteRevision directly and defers their commit instead.
    @discardableResult func applyStudyResponseDraft(_ draft: PrayerUIDraft, library: Library, shelf: ReadingShelf? = nil) throws -> Note {
        try requireHistoryNow()

        return try prayerTransaction {
            let value = try PrayerPeopleWritingDrafts.response(draft), anchor = value.anchor
            let source: Library.Chapter?
            if anchor.resource == StudyBible.id { source = library.chapter(anchor.book, anchor.chapter) }
            else { source = Reading.PageID(anchor: anchor).flatMap { shelf?.page($0)?.asChapter } }
            guard let chapter = source, chapter.sha256 == anchor.sourceHash,
                  try Self.anchor(in: chapter, start: anchor.start, end: anchor.end,
                                  startOffset: anchor.startOffset, endOffset: anchor.endOffset, resource: anchor.resource) == anchor else {
                throw Problem.message("The response's original passage is unavailable or changed. Keep these words and review the source before saving.")
            }
            guard !value.words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Problem.message("Write a prayer response or a practical action")
            }
            let body = try checkBody(StudyResponse.body(value.words, purpose: value.purpose))
            let title = value.purpose == .prayer ? "Respond in prayer" : "Carry into practice"
            let uid = "study-response/" + draft.id
            if let note = try prayerRead(Note.self, #Predicate { $0.uid == uid }).first {
                guard note.deletedAt == nil, note.anchor == anchor, note.title == title,
                      heads(of: uid).count == 1, current(note)?.body == body else {
                    throw Problem.message("This response was saved with different words. Open the saved note; this draft stays kept.")
                }
                return note
            }
            let note = Note(uid: uid, anchor: anchor); note.title = title
            context.insert(note)
            context.insert(NoteRevision(noteUID: uid, parentUID: nil, body: body, device: device))
            log("note-created", uid, anchor.reference)
            try savePrayerChanges()
            return note
        }
    }
}
