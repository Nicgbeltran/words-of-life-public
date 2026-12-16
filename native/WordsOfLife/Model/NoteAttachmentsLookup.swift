import Foundation
import SwiftData

/// Built once per study revision. No card, paragraph or verse fetches attachments on its own.
@MainActor
struct NoteAttachmentLookup {
    let rows: [NoteAttachment]
    let notes: [String: Note]
    let sermonTitles: [String: String]
    let originalByPage: [String: [Note]]
    let byNote: [String: [NoteAttachment]]
    let byPage: [String: [NoteAttachment]]

    static func key(_ resource: String, _ book: String, _ chapter: Int) -> String {
        // Length-prefixed components cannot collide with a vault path containing separators.
        "\(resource.count):\(resource)\(book.count):\(book):\(chapter)"
    }
    init(context: ModelContext) throws {
        rows = NoteAttachments.resolved(try context.fetch(FetchDescriptor<NoteAttachment>()))
        let liveNotes = Dictionary(NoteRows.resolved(try context.fetch(FetchDescriptor<Note>())).filter { $0.deletedAt == nil }.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        sermonTitles = Dictionary(try context.fetch(FetchDescriptor<SermonSession>()).map { ($0.uid, $0.displayTitle) }, uniquingKeysWith: { a, _ in a })
        notes = liveNotes
        var originals: [String: [Note]] = [:]
        for note in liveNotes.values {
            for number in note.chapter...max(note.chapter, note.endChapter ?? note.chapter) {
                originals[Self.key(note.resource, note.book, number), default: []].append(note)
            }
        }
        originalByPage = originals
        byNote = Dictionary(grouping: rows, by: \.noteUID)
        var pages: [String: [NoteAttachment]] = [:]
        for row in rows where row.deletedAt == nil && liveNotes[row.noteUID] != nil {
            for number in row.chapter...max(row.chapter, row.endChapter ?? row.chapter) {
                pages[Self.key(row.resource, row.book, number), default: []].append(row)
            }
        }
        byPage = pages
    }
}

extension AppModel {
    func attachmentLookup() -> NoteAttachmentLookup? {
        if let cached = noteAttachmentCache, cached.revision == revision { return cached.value }
        do {
            let value = try NoteAttachmentLookup(context: context)
            noteAttachmentCache = (revision, value)
            return value
        } catch { return nil }
    }

    func attachments(of note: String, removed: Bool = false) -> [NoteAttachment] {
        (attachmentLookup()?.byNote[note] ?? []).filter { ($0.deletedAt != nil) == removed }
    }

    func attachedNotes(resource: String = StudyBible.id, book: String, chapter: Int, start: Int = 1, end: Int = Int.max, deduplicating: Bool = true) -> [(note: Note, attachment: NoteAttachment)] {
        guard historyIsNow, let lookup = attachmentLookup() else { return [] }
        var seen = Set<String>()
        return (lookup.byPage[NoteAttachmentLookup.key(resource, book, chapter)] ?? []).compactMap { row in
            guard row.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end), let note = lookup.notes[row.noteUID], !deduplicating || seen.insert(note.uid).inserted else { return nil }
            return (note, row)
        }
    }

    /// Union of own anchor, explicit attachments and textual mentions, once per note. Bible
    /// places always mean NASB95, even when the note itself lives in a commentary or sermon.
    func notesAt(resource: String = StudyBible.id, book: String, chapter: Int, start: Int = 1, end: Int = Int.max, mentions: Bool = true) -> [Note] {
        if historyIsFresh { return [] }
        if let page = historyPage, resource == StudyBible.id, book == location.book, chapter == location.chapter {
            return page.notes.filter { pair in
                pair.0.anchor.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end) || page.attachments.contains {
                    $0.note == pair.0.id && $0.removedAt == nil && $0.anchor.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end)
                }
            }.map { pair in
                let note = Note(uid: pair.0.id, anchor: pair.0.anchor, createdAt: pair.0.at)
                note.title = pair.0.title; note.notebookUID = pair.0.notebook; note.highlightUID = pair.0.highlight
                return note
            }
        }
        guard let lookup = attachmentLookup() else { return [] }
        let pageKey = NoteAttachmentLookup.key(resource, book, chapter)
        let named = resource == StudyBible.id && mentions ? noteMentions() : [:]
        var candidates: [String: Note] = [:]
        for note in lookup.originalByPage[pageKey] ?? [] {
            if note.anchor.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end) {
                candidates[note.uid] = note
            }
        }
        for pair in attachedNotes(resource: resource, book: book, chapter: chapter, start: start, end: end) {
            candidates[pair.note.uid] = pair.note
        }
        if !named.isEmpty {
            for (uid, passages) in named where candidates[uid] == nil {
                if passages.contains(where: { $0.book == book && $0.chapter == chapter && $0.start <= end && $0.end >= start }),
                   let note = lookup.notes[uid] {
                    candidates[uid] = note
                }
            }
        }
        return candidates.values.map { note -> (note: Note, start: Int, offset: Int) in
            var positions: [(Int, Int)] = []
            if note.anchor.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end) {
                positions.append((note.chapter == chapter ? note.start : 1, note.chapter == chapter ? note.startOffset : 0))
            }
            for row in lookup.byNote[note.uid] ?? [] where row.deletedAt == nil && row.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end) {
                positions.append((row.chapter == chapter ? row.start : 1, row.chapter == chapter ? row.startOffset : 0))
            }
            for p in named[note.uid] ?? [] where p.book == book && p.chapter == chapter && p.start <= end && p.end >= start { positions.append((p.start, 0)) }
            let first = positions.min { $0 < $1 } ?? (Int.max, 0)
            return (note, first.0, first.1)
        }.sorted { a, b in
            if a.start != b.start { return a.start < b.start }
            if a.offset != b.offset { return a.offset < b.offset }
            if a.note.createdAt != b.note.createdAt { return a.note.createdAt > b.note.createdAt }
            return a.note.uid < b.note.uid
        }.map(\.note)
    }

    func noteIsAt(_ note: Note, resource: String = StudyBible.id, book: String, chapter: Int, start: Int, end: Int) -> Bool {
        if note.anchor.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end) { return true }
        if attachments(of: note.uid).contains(where: { $0.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end) }) { return true }
        return resource == StudyBible.id && (noteMentions()[note.uid] ?? []).contains { $0.book == book && $0.chapter == chapter && $0.start <= end && $0.end >= start }
    }

    @discardableResult
    func attachNote(_ note: Note, to anchor: Anchor, label: String = "") -> Bool {
        guard historyReturnToNow() else { return false }
        do { _ = try actions.attach(note, to: anchor, label: label); changed(); return true }
        catch { report(error); return false }
    }

    func changeAttachment(_ row: NoteAttachment, restore: Bool = false) {
        guard historyReturnToNow() else { return }
        do {
            if restore { try actions.restoreAttachment(row) } else { try actions.detach(row) }
            changed()
        } catch { report(error) }
    }

    func noteOrigin(_ note: Note) -> String {
        if note.anchor.isNoPassage { return attachments(of: note.uid).first?.label ?? "No passage yet" }
        if let uid = SermonRecord.sermonUID(of: note.resource) { return attachmentLookup()?.sermonTitles[uid] ?? "Sermon notes" }
        return note.anchor.reference
    }

    /// A whole paragraph works even with no words selected in the book.
    func attachmentPlace(in session: BookSession) -> Anchor? {
        if let selected = session.selectedAnchor() { return selected }
        guard let page = session.page, !page.paragraphs.isEmpty else { return nil }
        let paragraph = min(max(session.topParagraph, 1), page.paragraphs.count)
        return try? StudyActions.anchor(in: page.asChapter, start: paragraph, end: paragraph, resource: session.book.resource)
    }

    var currentAttachmentPlace: Anchor? {
        if let session = currentBook { return attachmentPlace(in: session) }
        if let chapter {
            let first = selection?.start ?? readingVerse ?? 1
            return try? StudyActions.anchor(in: chapter, start: first, end: selection?.end ?? first)
        }
        return nil
    }

    func openAttachment(_ row: NoteAttachment) {
        if let uid = SermonRecord.sermonUID(of: row.resource), let sermon = actions.sermon(uid) {
            openSermon(sermon.uid)
        } else if row.resource == StudyBible.id {
            show(PassageRef(book: row.book, chapter: row.chapter, verse: row.start, endVerse: row.end))
        } else { revealInBook(row.anchor) }
    }
}
