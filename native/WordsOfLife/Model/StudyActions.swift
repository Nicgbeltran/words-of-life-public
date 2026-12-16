import Foundation
import SwiftData

/// The one place that changes the study (as the task tracker's TaskActions): notes and their immutable
/// revisions, highlights, drawings, notebooks and tags. Each change is logged in HistoryEvent.
@MainActor
struct StudyActions {
    let context: ModelContext
    var device: String = Device.name
    /// Failure injection for synthetic persistence/read regressions. Production uses SwiftData.
    var prayerSave: ((ModelContext) throws -> Void)?
    var prayerFetchCheck: (() throws -> Void)?

    /// The owner window supplies this gate. Standalone import/sync actions have no owner mode.
    /// It is checked before mutations, never by read accessors or globally per container.
    var historyMutation: (() -> Bool)?
    /// Import reconciliation and already accepted pending work belong to the study, not a window.
    var maintenance: StudyActions {
        var copy = self
        copy.historyMutation = nil
        return copy
    }
    func requireHistoryNow() throws {
        guard historyMutation?() != false else { throw Problem.message("Back to Now before changing your study.") }
    }

    enum Problem: LocalizedError, Equatable {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    // MARK: Anchors

    /// The exact words of a selection, checked against the library (server/store.py validate_anchor):
    /// whole verses that exist and aren't missing, offsets inside the text, and the quote rebuilt
    /// from the source rather than trusted.
    static func anchor(in chapter: Library.Chapter, start: Int, end: Int, startOffset: Int? = nil, endOffset: Int? = nil,
                       resource: String = StudyBible.id) throws -> Anchor {
        let problem = Problem.message("Choose an existing verse or range without a missing verse")
        // `start...end` traps when end < start, so the order is checked first.
        guard start >= 1, end >= start else { throw problem }
        let selected = chapter.verses.filter { (start...end).contains($0.number) }
        guard selected.count == end - start + 1, !selected.contains(where: \.missing),
              let first = selected.first, let last = selected.last else { throw problem }
        let begin = startOffset ?? 0
        let finish = endOffset ?? last.text.utf16Length
        guard (0..<first.text.utf16Length).contains(begin), (1...max(1, last.text.utf16Length)).contains(finish) else {
            throw Problem.message("Selection is outside the source text")
        }
        if start == end && finish <= begin { throw Problem.message("Select some text first") }
        let pieces = selected.enumerated().map { i, v in
            v.text.utf16Slice(i == 0 ? begin : 0, i == selected.count - 1 ? finish : nil)
        }
        let quote = pieces.joined(separator: "\n")
        guard !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem.message("Select some words first") }
        let before = first.text.utf16Slice(0, begin)
        let after = last.text.utf16Slice(finish)
        return Anchor(resource: resource, book: chapter.book, chapter: chapter.chapter, start: start, end: end,
                      sourceHash: chapter.sha256, quote: quote, startOffset: begin, endOffset: finish,
                      contextBefore: String(before.suffix(32)), contextAfter: String(after.prefix(32)))
    }

    // MARK: Reading

    func fetch<T: PersistentModel>(_ type: T.Type, _ predicate: Predicate<T>? = nil) -> [T] {
        do { return try context.fetch(FetchDescriptor<T>(predicate: predicate)) }
        catch { Self.prayerReadFailures[ObjectIdentifier(context)] = error; return [] }
    }

    /// Resolve all copies before a live/deleted/filing predicate can hide the winning row.
    func fetch(_ type: Note.Type, _ predicate: Predicate<Note>? = nil) -> [Note] {
        do {
            let notes = try LeafMigrationCache.of(context).resolvedNotes(in: context) {
                NoteRows.resolved(try context.fetch(FetchDescriptor<Note>()))
            }
            guard let predicate else { return notes }
            return try notes.filter { try predicate.evaluate($0) }
        } catch { Self.prayerReadFailures[ObjectIdentifier(context)] = error; return [] }
    }

    /// Mutations apply to every physical copy; no row or revision is deleted to deduplicate.
    func noteRows(_ uid: String) throws -> [Note] {
        try context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.uid == uid }))
    }

    /// A uid filter cannot discard a competing state of that same logical note.
    func resolvedNote(_ uid: String) throws -> Note? { NoteRows.resolved(try noteRows(uid)).first }
    func note(_ uid: String) -> Note? {
        // UID is identity, not a live/filing filter: all physical copies of this note still
        // compete. Re-resolving the whole study for each leaf lookup blocks a dense chapter.
        do { return NoteRows.resolved(try noteRows(uid)).first }
        catch { Self.prayerReadFailures[ObjectIdentifier(context)] = error; return nil }
    }
    func mark(_ uid: String) -> Mark? { liveMarks(#Predicate { $0.uid == uid }).first }

    func revisions(of noteUID: String) -> [NoteRevision] {
        fetch(NoteRevision.self, #Predicate { $0.noteUID == noteUID }).sorted { $0.createdAt > $1.createdAt }
    }

    /// Revisions no later revision builds on or merges: one normally, two or more when the note
    /// was edited on two devices before they synced. Newest first.
    func heads(of noteUID: String) -> [NoteRevision] { Self.heads(among: revisions(of: noteUID)) }

    /// The heads among one note's revisions, newest first.
    static func heads(among revisions: [NoteRevision]) -> [NoteRevision] {
        let all = History.unique(revisions, id: \.uid).sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
        var replaced = Set(all.compactMap(\.parentUID))
        for r in all { replaced.formUnion(r.mergedUIDs) }
        return all.filter { !replaced.contains($0.uid) }
    }

    /// Each note's current words and when they were written (as `current(_:)` gives them), from
    /// one fetch of every revision: the notes list asked note by note, about 3,000 fetches for
    /// 1,000 notes (Codex's review, 2026-10-04 and 2026-10-06).
    func currentWords() -> [String: (body: String, written: Date, heads: Int)] {
        currentHeads().mapValues { ($0.body, $0.written, $0.heads) }
    }

    /// `currentWords` with each head's uid too (search by meaning keys a note's vector by it), from
    /// the same one fetch.
    func currentHeads() -> [String: (uid: String, body: String, written: Date, heads: Int)] {
        ReaderWork.count("revisionFetches")
        var byNote: [String: [NoteRevision]] = [:]
        for r in fetch(NoteRevision.self) { byNote[r.noteUID, default: []].append(r) }
        return byNote.compactMapValues { all in
            let heads = Self.heads(among: all)
            return heads.first.map { ($0.uid, $0.body, $0.createdAt, heads.count) }
        }
    }

    func current(_ note: Note) -> NoteRevision? { ReaderWork.count("noteHeadFetches"); return heads(of: note.uid).first }
    func body(_ note: Note) -> String { current(note)?.body ?? "" }

    func drawing(_ uid: String) -> DrawingData? {
        if let target = leaf(uid) { return leafPages(target).first?.1 }
        return fetch(Drawing.self, #Predicate { $0.uid == uid }).first.flatMap(drawingBytes).flatMap { DecodedDrawings.read(uid, $0) }
    }

    /// A drawing's stored bytes, for a caller that decodes them on a worker (`DecodedDrawings.read` is
    /// safe anywhere); nil for a leaf's page (read through the leaf cache) and a drawing not here.
    func storedDrawingBytes(_ uid: String) -> Data? {
        guard leaf(uid) == nil else { return nil }
        return fetch(Drawing.self, #Predicate { $0.uid == uid }).first.flatMap(drawingBytes)
    }

    /// The words pasted into a drawing ("" for none), or nil while the drawing isn't here (not yet
    /// synced). Only a drawing with texts is decoded.
    func drawingWords(_ uid: String) -> String? {
        guard let stored = fetch(Drawing.self, #Predicate { $0.uid == uid }).first.flatMap(drawingBytes) else { return nil }
        guard stored.range(of: Data(#""texts""#.utf8)) != nil else { return "" }
        return (try? DrawingFormat.decode(stored)).map(DrawingTexts.words) ?? ""
    }

    /// A drawing's text boxes, read as `drawingWords` reads its words: [] when it holds no words,
    /// nil while it isn't here.
    func drawingTexts(_ uid: String) -> [DrawingData.Text]? {
        guard let stored = fetch(Drawing.self, #Predicate { $0.uid == uid }).first.flatMap(drawingBytes) else { return nil }
        // The text boxes alone: decoding the whole page built every stroke to throw them away, the verse maps'
        // 265 samples after a launch (lane speed-audit-16).
        guard stored.range(of: Data(#""texts""#.utf8)) != nil,
              let texts = (try? JSONDecoder().decode(DrawingTextsOnly.self, from: stored))?.texts else { return [] }
        var page = DrawingData(height: 100, paper: "plain", strokes: [])
        page.texts = texts
        return DrawingTexts.words(page).isEmpty ? [] : texts
    }

    // MARK: Notes

    func hasDrawing(_ uid: String) -> Bool { !fetch(Drawing.self, #Predicate { $0.uid == uid }).isEmpty }

    /// The drawings a note's words name that aren't in this study yet (DrawingArrival).
    func drawingsNotHere(in body: String) -> [String] { DrawingFormat.references(in: body).filter { !hasDrawing($0) } }

    /// A note's words as kept. A drawing the words name must be in the study, unless `note` named
    /// it already in a saved revision: then it's still arriving from iCloud (its record comes apart
    /// from the note's) or, with sync off, was never brought into this copy, and the typed words
    /// save with the link kept as it is, so the drawing shows once it's here. Editing such a note
    /// refused every save, "a drawing that was never saved" (2026-10-06).
    func checkBody(_ text: String, note: Note? = nil) throws -> String {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.count <= 100_000 else { throw Problem.message("Write a note between 1 and 100,000 characters") }
        let notHere = drawingsNotHere(in: body)
        if !notHere.isEmpty {
            let named = note.map { n in Set(revisions(of: n.uid).flatMap { DrawingFormat.references(in: $0.body) }) } ?? []
            if notHere.contains(where: { !named.contains($0) }) {
                throw Problem.message("This note refers to a drawing that was never saved. Insert the drawing again.")
            }
        }
        return body
    }

    /// A note and its first revision, saved together or not at all: everything that can be refused
    /// (the words, the drawings, the tag names) is checked before anything is inserted, and a save
    /// that fails takes the inserts back, so a later save can't keep half a note.
    @discardableResult
    func newNote(_ anchor: Anchor, body: String, highlightUID: String? = nil, notebookUID: String? = nil, tags: [String] = [],
                 draftUID: String? = nil, title: String = "", uid requestedUID: String? = nil, saving: Bool = true) throws -> Note {
        try requireHistoryNow()

        let text = try checkBody(body)
        let names = try tags.map { try cleanName($0, limit: 40, label: "Tag") }
        let name = try Self.cleanTitle(title)
        let uid = requestedUID ?? (anchor.isNoPassage ? String(anchor.resource.dropFirst("thought:".count)) : UUID().uuidString.lowercased())
        guard !uid.isEmpty, self.note(uid) == nil else { throw Problem.message("That note already exists") }
        guard anchor.validTail, !anchor.isNoPassage || anchor == .noPassage(uid) else { throw Problem.message("Choose a complete note place") }
        let note = Note(uid: uid, anchor: anchor)
        note.highlightUID = highlightUID.flatMap { mark($0) }.flatMap { $0.anchor.sameWords(anchor) ? $0.uid : nil }
        note.notebookUID = notebookUID
        note.title = name
        context.insert(note)
        keepHistoryField(note.uid, historyField(note), at: note.createdAt)
        let revision = NoteRevision(noteUID: note.uid, parentUID: nil, body: text, device: device)
        revision.draftUID = draftUID
        context.insert(revision)
        do {
            for name in names { try addTag(name, to: "note", note.uid) }
            log("note-created", note.uid, anchor.reference)
            if saving { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
        FeatureUse.count(.noteSave)
        return note
    }

    /// A new revision written from `base`. `resolving` names the other heads the writer saw; they are
    /// recorded as merged, closing that branch. Nothing is overwritten either way. `draftUID`: the
    /// draft it accepts.
    @discardableResult
    func edit(_ note: Note, from base: NoteRevision?, body: String, resolving: [String] = [], draftUID: String? = nil, saving: Bool = true, alwaysNew: Bool = false) throws -> NoteRevision {
        try requireHistoryNow()

        guard let note = try resolvedNote(note.uid) else { throw Problem.message("That note isn't on this device") }
        guard note.deletedAt == nil else { throw Problem.message("Note is in Trash. Restore it first.") }
        let text = try checkBody(body, note: note)
        if !alwaysNew, let base, base.body.trimmingCharacters(in: .whitespacesAndNewlines) == text, resolving.isEmpty, draftUID == nil { return base }
        let revision = NoteRevision(noteUID: note.uid, parentUID: base?.uid, body: text,
                                    merges: resolving.filter { $0 != base?.uid }, device: device)
        revision.draftUID = draftUID
        context.insert(revision)
        log("note-edited", note.uid, note.anchor.reference)
        if saving { try context.save() }
        FeatureUse.count(.noteSave)
        return revision
    }

    /// What a second device chose for a new note before its first save, when its words go into the
    /// note another device saved first from the same work (AppModel.joinSavedWork): checked as
    /// `newNote` checks them, before the words are saved, so a name that can't be kept stops the save.
    struct JoinedChoices {
        var title: String
        var notebookUID: String?
        var highlightUID: String?
        var tags: [String]
    }

    func checkJoin(title: String, notebookUID: String?, highlightUID: String?, tags: [String]) throws -> JoinedChoices {
        JoinedChoices(title: try Self.cleanTitle(title), notebookUID: notebookUID, highlightUID: highlightUID,
                      tags: try tags.map { try cleanName($0, limit: 40, label: "Tag") })
    }

    /// The second device's choices, put with the first's. Before, the second save kept only its
    /// words: its notebook and tags were lost, and its title was written over the first device's
    /// (review-1015, Words of Life baa9e59). A title, notebook or highlight is one thing, and the
    /// device that saved first chose it, so its choice stands, taking one off included (History
    /// says so); this one's fills what was never chosen there. Its tags are added, but a tag taken
    /// off there stays off: the editor here may have it only because it came with the work.
    /// Returns the title typed here when the note kept another.
    @discardableResult
    func join(_ note: Note, _ choices: JoinedChoices) throws -> String? {
        try requireHistoryNow()

        let noteUID = note.uid
        let chosen = Set(fetch(HistoryEvent.self, #Predicate { $0.itemUID == noteUID }).map(\.kind))
        var unused: String?
        if !choices.title.isEmpty, choices.title != note.title {
            if note.title.isEmpty && !chosen.contains("note-titled") { try retitle(note, to: choices.title) } else { unused = choices.title }
        }
        if note.notebookUID == nil, !chosen.contains("filed"), let uid = choices.notebookUID,
           let notebook = fetch(Notebook.self).first(where: { $0.uid == uid && $0.deletedAt == nil }) {
            try file("note", note.uid, in: notebook)
        }
        if note.highlightUID == nil, let uid = choices.highlightUID, let m = mark(uid), m.anchor.sameWords(note.anchor) {
            try changeNoteMetadata(note.uid) { $0.highlightUID = uid }
        }
        let links = Set(fetch(Filing.self, #Predicate { $0.itemUID == noteUID }).map(\.tagUID))
        for name in choices.tags {
            if let tag = fetch(Tag.self).first(where: { $0.deletedAt == nil && $0.name.caseInsensitiveCompare(name) == .orderedSame }),
               links.contains(tag.uid) { continue }  // on the note already, or taken off it there
            try addTag(name, to: "note", noteUID)
        }
        try context.save()
        return unused
    }

    /// The longest a note's title can be.
    nonisolated static let titleLimit = 200

    /// A title as kept: one line, spaces run together, "" for none.
    nonisolated static func cleanTitle(_ value: String) throws -> String {
        let name = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard name.count <= titleLimit else { throw Problem.message("A note's title can be up to \(titleLimit) characters") }
        return name
    }

    /// Names a note, or takes its name off (""). A title names the note as a notebook's name does,
    /// so it's changed in place rather than by a revision (the words keep their own history), and
    /// History keeps the old name and the new. Returns false when the title was this already.
    @discardableResult
    func retitle(_ note: Note, to value: String) throws -> Bool {
        try requireHistoryNow()

        let copies = try noteRows(note.uid)
        guard let note = NoteRows.resolved(copies).first else { throw Problem.message("That note isn't on this device") }
        guard note.deletedAt == nil else { throw Problem.message("Note is in Trash. Restore it first.") }
        let name = try Self.cleanTitle(value)
        guard name != note.title else { return false }
        let before = note.title
        keepHistoryField(note.uid, historyField(note), baseline: true)
        for row in copies { row.title = name }
        if let resolved = NoteRows.resolved(copies).first { keepHistoryField(note.uid, historyField(resolved)) }
        log("note-titled", note.uid, "“\(before)” → “\(name)”")
        try context.save()
        return true
    }

    func trash(_ note: Note, restore: Bool = false) throws {
        try requireHistoryNow()

        let copies = try noteRows(note.uid)
        guard let note = NoteRows.resolved(copies).first else { throw Problem.message("That note isn't on this device") }
        let current = copies.map(\.effectiveStateVersion).max() ?? 0
        guard current < Int.max else { throw Problem.message("This note's state counter is full") }
        keepHistoryField(note.uid, historyField(note), baseline: true)
        let version = current + 1, date = Date.now, change = UUID().uuidString.lowercased()
        for row in copies {
            row.deletedAt = restore ? nil : date
            row.stateVersion = version; row.stateChangedAt = date; row.stateChangeUID = change
            row.stateDeleted = !restore
        }
        if let resolved = NoteRows.resolved(copies).first { keepHistoryField(note.uid, historyField(resolved)) }
        log(restore ? "note-restored" : "note-trashed", note.uid, note.anchor.reference)
        try context.save()
    }

    // Highlights, your own styles, erasing and undo are in Highlights.swift.

    // MARK: Drawings

    @discardableResult
    func saveDrawing(_ data: DrawingData) throws -> Drawing {
        try requireHistoryNow()

        let clean = try DrawingFormat.checked(data)
        let drawing = Drawing(data: try DrawingFormat.encode(clean))
        context.insert(drawing)
        try context.save()
        FeatureUse.count(.drawingSave)
        return drawing
    }

    // MARK: Bookmarks

    /// Bookmarks a chapter, or verses within it; the same place again removes it.
    @discardableResult
    func toggleBookmark(book: String, chapter: Int, start: Int? = nil, end: Int? = nil) throws -> Bookmark? {
        try requireHistoryNow()

        let existing = fetch(Bookmark.self, #Predicate { $0.book == book && $0.chapter == chapter })
            .first { $0.start == start && $0.end == (start == nil ? nil : (end ?? start)) }
        if let existing {
            log("bookmark-removed", existing.uid, "\(book) \(chapter)")
            context.delete(existing)
            try context.save()
            return nil
        }
        let mark = Bookmark(book: book, chapter: chapter, start: start, end: start == nil ? nil : (end ?? start))
        context.insert(mark)
        log("bookmark-added", mark.uid, "\(book) \(chapter)")
        try context.save()
        return mark
    }

    func remove(_ bookmark: Bookmark) throws {
        try requireHistoryNow()

        log("bookmark-removed", bookmark.uid, "\(bookmark.book) \(bookmark.chapter)")
        context.delete(bookmark)
        try context.save()
    }

    // MARK: Notebooks and tags

    private func cleanName(_ value: String, limit: Int, label: String) throws -> String {
        var name = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if label == "Tag" { name = String(name.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces) }
        guard (1...limit).contains(name.count) else { throw Problem.message("\(label) names must be between 1 and \(limit) characters") }
        return name
    }

    @discardableResult
    func notebook(named value: String) throws -> Notebook {
        try requireHistoryNow()

        let name = try cleanName(value, limit: 80, label: "Notebook")
        if let live = fetch(Notebook.self).first(where: { $0.deletedAt == nil && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return live
        }
        let notebook = Notebook(name: name)
        context.insert(notebook)
        log("notebook-created", notebook.uid, name)
        try context.save()
        return notebook
    }

    func file(_ itemType: String, _ itemUID: String, in notebook: Notebook?) throws {
        try requireHistoryNow()

        if itemType == "note" { try changeNoteMetadata(itemUID) { $0.notebookUID = notebook?.uid } }
        if itemType == "highlight", let m = mark(itemUID) { try changeMark(m) { $0.notebookUID = notebook?.uid } }
        log("filed", itemUID, notebook?.name ?? "Unfiled")
        try context.save()
    }

    func addTag(_ value: String, to itemType: String, _ itemUID: String) throws {
        try requireHistoryNow()

        let name = try cleanName(value, limit: 40, label: "Tag")
        let tag = fetch(Tag.self).first(where: { $0.deletedAt == nil && $0.name.caseInsensitiveCompare(name) == .orderedSame })
            ?? { let t = Tag(name: name); context.insert(t); return t }()
        let uid = "\(itemType)/\(itemUID)/\(tag.uid)"
        if let link = fetch(Filing.self, #Predicate { $0.uid == uid }).first {
            link.removedAt = nil
        } else {
            context.insert(Filing(itemType: itemType, itemUID: itemUID, tagUID: tag.uid))
        }
        log("tagged", itemUID, name)
    }

    /// Every item's live tags (as `tags(of:)` gives them, by name), from one fetch of the filings
    /// and one of the tags.
    func tagsByItem() -> [String: [(uid: String, name: String)]] {
        let live = Dictionary(fetch(Tag.self).filter { $0.deletedAt == nil }.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
        var byItem: [String: [(uid: String, name: String)]] = [:]
        for link in fetch(Filing.self, #Predicate { $0.removedAt == nil }) {
            if let name = live[link.tagUID] { byItem[link.itemUID, default: []].append((link.tagUID, name)) }
        }
        return byItem.mapValues { $0.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
    }

    func tags(of itemUID: String) -> [Tag] {
        let links = fetch(Filing.self, #Predicate { $0.itemUID == itemUID && $0.removedAt == nil })
        let live = Dictionary(fetch(Tag.self).filter { $0.deletedAt == nil }.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        return links.compactMap { live[$0.tagUID] }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Saved filters

    func savedFilters() -> [SavedFilter] {
        fetch(SavedFilter.self).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Saves the notes list's filter under a name (organization.py `save_filter`): names are unique,
    /// ignoring case; the same name again replaces that filter's settings.
    @discardableResult
    func saveFilter(_ filter: NoteFilter, named value: String) throws -> SavedFilter {
        try requireHistoryNow()

        let name = try cleanName(value, limit: 60, label: "Filter")
        let text = String(data: try JSONSerialization.data(withJSONObject: filter.definition, options: [.sortedKeys]), encoding: .utf8) ?? "{}"
        if let same = fetch(SavedFilter.self).first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            same.name = name
            same.definition = text
            same.updatedAt = .now
            log("filter-saved", same.uid, name)
            try context.save()
            return same
        }
        let saved = SavedFilter(name: name, definition: text)
        context.insert(saved)
        log("filter-saved", saved.uid, name)
        try context.save()
        return saved
    }

    func remove(_ filter: SavedFilter) throws {
        try requireHistoryNow()

        log("filter-removed", filter.uid, filter.name)
        context.delete(filter)
        try context.save()
    }

    func log(_ kind: String, _ itemUID: String, _ detail: String = "") {
        // Writers check at entry. Once a change is accepted its evidence must never be skipped.
        context.insert(HistoryEvent(kind: kind, itemUID: itemUID, detail: detail, device: device))
    }
}

// MARK: Reading places: Finished (lane Lib, docs/lanes/library.md)

extension StudyActions {
    /// The one rule for Finished, used by the reader's lookups, the duplicate cleanup, the archive
    /// and its import: a book is Finished when, across every copy of its place (two devices can
    /// each make one before they sync), the latest Finished is later than the latest reopening.
    /// Nothing clears `finishedAt`, so a scroll saved on one device can't undo the other's Finished,
    /// and an older Finished arriving after a reopening doesn't count.
    static func isFinished(_ places: [ReadingPlace]) -> Bool {
        isFinished(finishedAt: places.compactMap(\.finishedAt).max(), reopenedAt: places.compactMap(\.reopenedAt).max())
    }

    /// The same rule on the latest of each date (an archive's row carries them so).
    nonisolated static func isFinished(finishedAt: Date?, reopenedAt: Date?) -> Bool {
        guard let finishedAt else { return false }
        return finishedAt > (reopenedAt ?? .distantPast)
    }

    /// Before the older copies of a place are removed: the kept one takes the latest Finished and
    /// the latest reopening among them all, so the cleanup changes nothing `isFinished` reads.
    static func mergeFinish(into kept: ReadingPlace, from copies: [ReadingPlace]) {
        let all = copies + [kept]
        if let finished = all.compactMap(\.finishedAt).max(), finished != kept.finishedAt { kept.finishedAt = finished }
        if let reopened = all.compactMap(\.reopenedAt).max(), reopened != kept.reopenedAt { kept.reopenedAt = reopened }
    }

    /// Every copy of a book's place (its resource, "book:institutes").
    func readingPlaces(of uid: String) -> [ReadingPlace] { fetch(ReadingPlace.self, #Predicate { $0.uid == uid }) }

    /// Whether he has marked a book Finished (and not opened it again since).
    func isFinished(_ uid: String) -> Bool { Self.isFinished(readingPlaces(of: uid)) }

    /// Marks a book Finished, or reopens it (`finished: false`), on every copy of its place. Each
    /// copy's `updatedAt` stays as it was: it says which copy holds where he is (the newest), and two
    /// copies given one time could keep the wrong page and delete the right one (Codex's branch
    /// review, 2026-10-18). The dates themselves carry the choice: the latest of each wins. Never
    /// deletes a place, and never makes one: false when he has no place in the book yet.
    @discardableResult
    func setFinished(_ uid: String, finished: Bool, at: Date = .now) throws -> Bool {
        try requireHistoryNow()

        let places = readingPlaces(of: uid)
        guard !places.isEmpty else { return false }
        for place in places {
            if finished { place.finishedAt = at } else { place.reopenedAt = at }
        }
        log(finished ? "book-finished" : "book-reopened", uid)
        try context.save()
        return true
    }

    /// Marks one sermon Finished, or takes it up again (lane sermon-items): its own place row, keyed
    /// by the sermon's id (`preached:…`), made the first time and never deleted, so the source's place
    /// and its other sermons are left alone. The row is never a book's place (no reader opens a
    /// `preached:` uid); it only carries Finished. False when nothing changes.
    @discardableResult
    func setSermonFinished(_ id: String, page: Reading.PageID, title: String, finished: Bool, at: Date = .now) throws -> Bool {
        guard SermonItems.page(id) == page else { return false }
        try requireHistoryNow()
        var places = readingPlaces(of: id)
        guard Self.isFinished(places) != finished else { return false }
        if places.isEmpty {
            guard finished else { return false }
            let made = ReadingPlace(uid: id, key: page.key, number: page.number, paragraph: 1, title: title)
            context.insert(made)
            places = [made]
        }
        for place in places {
            if finished { place.finishedAt = at } else { place.reopenedAt = at }
        }
        log(finished ? "sermon-finished" : "sermon-reopened", id)
        try context.save()
        return true
    }
}

extension DrawingFormat {
    static let highlightColors: Set<String> = ["gold", "green", "blue", "rose", "purple", "orange", "red", "gray", "brown"]
}

/// A saved page's text boxes without its strokes.
private struct DrawingTextsOnly: Decodable { var texts: [DrawingData.Text]? }
