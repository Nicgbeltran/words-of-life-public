import Foundation
import SwiftData
import CoreData

/// Actor-bound collection; pure projections receive only History.Snapshot values.
@MainActor
final class HistoryCache {
    private static var stores: [ObjectIdentifier: HistoryCache] = [:]
    /// One pair of observers for the app, never one per container: each a block observer gives
    /// a queue makes the poster wait for that queue, and Core Data posts remote changes from its
    /// own threads. Per-container main-queue observers left one blocked thread per container,
    /// until the dispatch pool ran out and the main thread stalled (N7's Mac suite hung).
    private static let observers: [NSObjectProtocol] = [
        NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { _ in clearAllSoon() },
        NotificationCenter.default.addObserver(forName: .NSPersistentStoreRemoteChange, object: nil, queue: nil) { _ in clearAllSoon() },
    ]
    /// Never waits: the poster (often a Core Data thread) goes on at once.
    nonisolated private static func clearAllSoon() {
        if Thread.isMainThread { MainActor.assumeIsolated { clearAll() } } else { DispatchQueue.main.async { clearAll() } }
    }
    private static func clearAll() {
        stores = stores.filter { $0.value.container != nil }
        for store in stores.values { store.clear() }
    }
    static func of(_ context: ModelContext) -> HistoryCache {
        _ = observers
        let key = ObjectIdentifier(context.container)
        // A freed container's address can be reused by a new one: never hand it the old cache.
        if let cache = stores[key], cache.container === context.container { return cache }
        let cache = HistoryCache(context.container); stores[key] = cache
        return cache
    }
    private init(_ container: ModelContainer) { self.container = container }
    private weak var container: ModelContainer?
    private var stamp = ""
    private var snapshot: History.Snapshot?
    private var pages: [String: History.PageState] = [:]
    private(set) var generation: UInt64 = 0
    func clear() { generation &+= 1; snapshot = nil; pages.removeAll(); stamp = "" }
    func data(_ actions: StudyActions, generation: String = "") -> History.Snapshot {
        if stamp != generation { clear(); stamp = generation }
        if let snapshot { return snapshot }
        let value = actions.historySnapshot(); snapshot = value; return value
    }
    func page(_ actions: StudyActions, reference: History.Reference, at: Date, generation: String) -> History.PageState {
        let data = data(actions, generation: generation)
        let key = reference.id + "|" + String(at.timeIntervalSince1970)
        if let found = pages[key] { return found }
        let page = History.pageState(data, reference: reference, at: at)
        if pages.count >= 32 { pages.removeAll() }
        pages[key] = page; return page
    }
}

extension StudyActions {
    /// Whether History holds the journal's days (lane journal). It doesn't: History is one snapshot of the
    /// whole study, built again after every save for the first verse's history or earlier version he asks
    /// for, and it decodes every piece it holds. A journal day's page stands on no chapter, so History shows
    /// it nowhere; held, a year of journal would be most of every snapshot. So a day's pieces and its leaf
    /// are left out, and a day's page has no Earlier Versions or Bring Back (its writing is all there: the
    /// eraser and Undo are its way back, and nothing is ever deleted). True reads them as a sermon's are.
    static let historyHoldsJournal = false
    /// Whether History holds this accepted piece: one it can draw, or a leaf's named page it can't (said so there).
    static func historyHolds(_ piece: WritingPiece, missing: Set<String>) -> Bool {
        !missing.contains(piece.uid) && WritingRule.drawable(piece) || piece.placeKind == "leaf" && piece.pageUID != nil
    }

    /// The chapter's ink groups holding a verse that have more than one moment, in the study's order: what "Earlier
    /// Versions…" in the words' menu offers. The snapshot's own answer (`data.places` of the words, `placeMoments`),
    /// asked of those groups' rows alone: the menu is worked out at every selection, and the whole study's snapshot,
    /// built for it after any change, froze the iPad 4.6-5.9 s (0.180.0's timing log, 2026-12-12; lane ipad-2x).
    /// Not `historyPlacesWithEarlier`: that counts pieces no one can read and writing from before the move, which
    /// the snapshot leaves out, so the menu would offer versions History hasn't got.
    func inkGroupsWithEarlier(on reference: History.Reference) -> [String] {
        let resource = reference.resource, book = reference.book, chapter = reference.chapter
        let groups = fetch(ScriptureInk.self, #Predicate { $0.resource == resource && $0.book == book && $0.chapter == chapter })
            .filter { reference.contains($0.anchor) }
        guard !groups.isEmpty else { return [] }
        let ids = Array(Set(groups.map(\.uid)))
        let rows = fetch(WritingPiece.self, #Predicate { ids.contains($0.placeUID) })
        let missing = rows.isEmpty ? [] : DrawingFiles.missingPieces(in: context)
        var moments: [String: Set<String>] = [:]
        for piece in acceptedLeafPieces(Self.historyHoldsJournal ? rows : rows.filter { !$0.isJournalDays }) where Self.historyHolds(piece, missing: missing) {
            moments[piece.placeUID, default: []].insert(piece.uid)
        }
        for change in acceptedLeafChanges(fetch(WritingChange.self, #Predicate { ids.contains($0.placeUID) })) {
            moments[change.placeUID, default: []].insert(change.uid)
        }
        return groups.map(\.uid).filter { (moments[$0]?.count ?? 0) > 1 }
    }

    func historySnapshot() -> History.Snapshot { TimingWork.span(.history) { readHistory() } }
    private func readHistory() -> History.Snapshot {
        ReaderWork.count("historySnapshots")
        var data = History.Snapshot()
        let missing = DrawingFiles.missingPieces(in: context)
        let pieces = acceptedLeafPieces(Self.historyHoldsJournal ? fetch(WritingPiece.self) : studyWritingPieces())
        let changes = acceptedLeafChanges(fetch(WritingChange.self))
        var migrationDates: [String: Date] = [:]
        for (source,at) in pieces.map({ ($0.sourceRecordUID,$0.createdAt) }) + changes.map({ ($0.sourceRecordUID,$0.createdAt) }) {
            guard let source, source.hasPrefix("leaf-revision/") else { continue }
            migrationDates[source] = max(migrationDates[source] ?? .distantPast,at)
        }
        data.pieces = pieces.filter { Self.historyHolds($0, missing: missing) }.map { p in
            History.Piece(row: missing.contains(p.uid) ? WritingRule.Piece(uid: p.uid, elements: [], replaces: [:], createdAt: p.createdAt, noteUID: p.noteUID) : WritingRule.piece(p), place: p.placeUID, kind: p.placeKind,
                anchor: Anchor(resource: p.resource, book: p.book, chapter: p.chapter, start: p.start, end: p.end, sourceHash: p.sourceHash,
                    quote: p.quote, startOffset: p.startOffset, endOffset: p.endOffset, contextBefore: p.contextBefore, contextAfter: p.contextAfter), space: p.space,
                page: p.pageUID, geometry: WritingLeaves.Geometry.read(p.pageGeometryJSON), readable: !missing.contains(p.uid) && WritingRule.drawable(p))
        }
        for leaf in WritingLeaves.resolved(Self.historyHoldsJournal ? fetch(WritingLeaf.self) : studyLeafRows()) {
            let moved = leaf.noteUID.flatMap(note).map(noteHandwritingMoved) ?? true
            data.places.append(.init(id: leaf.uid, kind: "leaf", anchor: sermonLeafAnchor(leaf), at: leaf.createdAt, title: leaf.title, text: "",
                height: leaf.minHeight, order: leaf.order, folded: false, removedAt: leaf.removedAt,
                unavailable: moved ? nil : "This note is still on its legacy picture; Bring Back waits until its writing moves", note: leaf.noteUID))
            let contributors = handwritingContributors(leaf, includingDeleted: true)
            data.leafContributors[leaf.uid] = contributors.map(\.uid)
            if contributors.isEmpty, let uid = leaf.noteUID {
                // Frozen coverage and undrawn ancestry can arrive before the owning Note.
                data.leafContributors[leaf.uid] = [uid]
                data.leafAncestry += lateLeafCopyAncestry(uid).map { .init(row:$0,place:leaf.uid,kind:"leaf",anchor:leaf.anchor,space:"drawing-1000") }
                for piece in pieces where !missing.contains(piece.uid) && piece.placeUID == leaf.uid && piece.noteUID == uid && piece.sourceRecordUID == "leaf-copy-seed/" + uid {
                    var row = WritingRule.piece(piece); row.copiedIDs = Set(row.elements.map(\.id))
                    data.leafAncestry.append(.init(row:row,place:leaf.uid,kind:"leaf",anchor:leaf.anchor,space:"drawing-1000"))
                }
                if let snapshot = leafMoveSnapshot(uid) {
                    for (revision,pages) in snapshot.pages {
                        data.leafVersions.append(.init(note:uid,revision:revision,pages:pages,geometries:snapshot.geometries[revision] ?? [:],at:migrationDates["leaf-revision/" + revision] ?? leaf.createdAt,head:revision == snapshot.head))
                    }
                }
            }
            for note in contributors {
                let uid = note.uid
                data.leafAncestry += lateLeafCopyAncestry(uid).map { .init(row:$0,place:leaf.uid,kind:"leaf",anchor:sermonLeafAnchor(leaf),space:"drawing-1000") }
                for piece in pieces where !missing.contains(piece.uid) && piece.placeUID == leaf.uid && piece.noteUID == uid && piece.sourceRecordUID == "leaf-copy-seed/" + uid {
                    var row = WritingRule.piece(piece); row.copiedIDs = Set(row.elements.map(\.id))
                    data.leafAncestry.append(.init(row:row,place:leaf.uid,kind:"leaf",anchor:sermonLeafAnchor(leaf),space:"drawing-1000"))
                }
                if let snapshot = leafMoveSnapshot(uid) {
                    for (revision, pages) in snapshot.pages {
                        let geometry = Dictionary((snapshot.geometries[revision] ?? [:]).map { (handwritingPageUID(note,root:$0.key),$0.value) },uniquingKeysWith:{ _,b in b })
                        let source = "leaf-revision/" + revision
                        let at = migrationDates[source] ?? note.createdAt
                        data.leafVersions.append(.init(note:uid,revision:revision,pages:pages.map { handwritingPageUID(note,root:$0) },geometries:geometry,at:at,head:revision == snapshot.head))
                    }
                }
            }
        }
        data.changes = changes.map { .init(row: WritingRule.change($0), place: $0.placeUID, at: $0.createdAt, device: $0.device) }
        let attachments = fetch(NoteAttachment.self)
        // History needs every sibling's dated lifecycle before reserving one full anchor.
        data.attachments = attachments.map { .init(id: $0.uid, note: $0.noteUID, anchor: $0.anchor, at: $0.createdAt, removedAt: $0.deletedAt,
            stateVersion: $0.stateVersion, stateChangedAt: $0.stateChangedAt, stateChangeUID: $0.stateChangeUID) }
        let revisions = fetch(NoteRevision.self)
        data.revisions = revisions.map { .init(id: $0.uid, note: $0.noteUID, parent: $0.parentUID, merges: $0.mergedUIDs, body: $0.body, at: $0.createdAt, device: $0.device) }
        // The normal Note fetch deliberately resolves first. History must retain birth evidence
        // from every physical copy before choosing the current state of this logical uid.
        let rawNotes: [Note]
        do { rawNotes = try context.fetch(FetchDescriptor<Note>()) }
        catch { Self.prayerReadFailures[ObjectIdentifier(context)] = error; rawNotes = [] }
        let births = Dictionary(grouping: rawNotes, by: \.uid).compactMapValues { $0.map(\.createdAt).min() }
        let originals = Dictionary(grouping: rawNotes, by: \.uid).mapValues { $0.map { History.NoteOriginal(anchor: $0.anchor, at: $0.createdAt,
            removedAt: $0.deletedAt, order: NoteRows.order($0), rawVersion: $0.stateVersion,
            rawChangedAt: $0.stateChangedAt, intendedRemoval: $0.stateDeleted) } }
        data.notes = NoteRows.resolved(rawNotes).map { .init(id: $0.uid, anchor: $0.anchor, title: $0.title, at: $0.createdAt,
            removedAt: $0.deletedAt, firstCreatedAt: births[$0.uid], originals: originals[$0.uid] ?? []) }
        let versions = fetch(MarkVersion.self)
        data.marks = versions.compactMap { v in
            guard let snapshot = MarkVersions.snapshot(v.snapshot) else { return nil }
            return .init(id: v.uid, mark: v.markUID, parent: v.baseUID, merges: v.merges, snapshot: snapshot, removed: v.removed,
                at: v.createdAt, device: v.device, assignedAt: v.meaningAssignedAt, source: v.meaningSourceUID, sourceMark: v.sourceMarkUID)
        }
        let versioned = Set(data.marks.map(\.mark))
        for mark in allMarkRows() where !versioned.contains(mark.uid) {
            data.marks.append(.init(id: "legacy/" + mark.uid, mark: mark.uid, parent: nil, merges: [], snapshot: MarkSnapshot(mark),
                removed: mark.removedAt != nil, at: mark.updatedAt, device: "", assignedAt: nil, source: nil, sourceMark: nil))
        }
        data.meanings = meaningVersions().map { .init(id: $0.uid, identity: $0.meaningUID, name: $0.name, at: $0.createdAt) }
        for w in fetch(PageWriting.self) {
            let legacy = legacy(w, earlier: false)
            let why = legacy.current == nil ? "Writing has not arrived; Bring Back is unavailable" : (!isMoved(legacy) ? "This place is still on its legacy picture; Bring Back waits until its writing moves" : nil)
            data.places.append(.init(id: w.uid, kind: w.place, anchor: historyAnchor(w), at: w.createdAt, title: w.title, text: w.text ?? "",
                height: w.height, order: w.order, folded: w.folded, removedAt: w.removedAt, unavailable: why))
        }
        for ink in fetch(ScriptureInk.self) {
            let l = legacy(ink)
            let why = l.current == nil ? "Ink has not arrived" : (!isMoved(l) ? "This ink group is still on its legacy picture" : nil)
            data.places.append(.init(id: ink.uid, kind: "words", anchor: ink.anchor, at: ink.createdAt, title: "Ink on the words", text: "", height: 0,
                order: 0, folded: false, removedAt: ink.removedAt, unavailable: why))
        }
        data.fields = fetch(HistoryEvent.self).compactMap { e in
            guard e.kind == "history-field", let state = try? JSONDecoder().decode(History.FieldState.self, from: Data(e.detail.utf8)) else { return nil }
            return .init(id: e.uid, item: e.itemUID, at: e.at, state: state)
        }
        func reference(_ a: Anchor, verse: Int? = nil) -> History.Reference { .init(resource: a.resource, book: a.book, chapter: a.chapter, verse: verse ?? a.start) }
        func append(_ row: History.StoryRow, from start: Int, to end: Int) {
            for verse in start...max(start, end) { var row = row; row.reference.verse = verse; data.story.append(row) }
        }
        func append(_ row: History.StoryRow, on anchor: Anchor) {
            for chapter in anchor.chapter...max(anchor.chapter, anchor.endChapter ?? anchor.chapter) {
                var row = row
                row.reference = .init(resource: anchor.resource, book: anchor.book, chapter: chapter, verse: chapter == anchor.chapter ? anchor.start : 1)
                row.endVerse = chapter == anchor.chapter ? anchor.end : (chapter == anchor.endChapter ? anchor.endVerse : nil) ?? Int.max
                data.story.append(row)
            }
        }
        // A former place belongs to the story, including versions written before attachment.
        // Only its reserved tail supplies membership; raw conflicting tails never do.
        let storyAttachments = History.resolvedAttachments(data, at: .distantFuture)
        let storyPlaces = Dictionary(grouping: storyAttachments, by: \.note)
        let notesByID = Dictionary(uniqueKeysWithValues: data.notes.map { ($0.id, $0) })
        for revision in data.revisions {
            guard let note = notesByID[revision.note] else { continue }
            let row = History.StoryRow(id: "note/" + revision.id, kind: "note", item: note.id, version: revision.id, at: revision.at,
                title: note.title.isEmpty ? "Note" : note.title, detail: revision.body, reference: reference(note.anchor))
            append(row, on: note.anchor)
            for attachment in storyPlaces[note.id] ?? [] {
                append(row, on: attachment.anchor)
            }
        }
        for (v, state) in zip(data.marks, History.markStates(data.marks, meanings: data.meanings)) {
            let row = History.StoryRow(id: "highlight/" + v.id, kind: "highlight", item: v.mark, version: v.id, at: v.at,
                title: v.removed ? "Highlight removed" : state.meaning ?? "Highlight", detail: v.snapshot.anchor.quote, reference: reference(v.snapshot.anchor))
            append(row, on: v.snapshot.anchor)
        }
        for p in data.pieces {
            append(.init(id: "piece/" + p.row.uid, kind: p.kind == "words" ? "ink" : "writing", item: p.place, version: p.row.uid,
                at: p.row.createdAt, title: p.kind == "words" ? "Ink on the words" : "Writing", reference: reference(p.anchor)), on: p.anchor)
        }
        for change in data.changes {
            guard let place = data.places.first(where: { $0.id == change.place }) else { continue }
            append(.init(id: "change/" + change.row.uid, kind: place.kind == "words" ? "ink" : "writing", item: place.id, version: change.row.uid,
                at: change.at, title: change.row.remove ? "Writing removed" : "Writing brought back", reference: reference(place.anchor)), on: place.anchor)
        }
        for link in fetch(PassageLink.self) {
            for side in [link.from, link.to] {
                append(.init(id: "link/" + link.uid, kind: "link", item: link.uid, at: link.createdAt, title: link.from.label + " ↔ " + link.to.label,
                    detail: link.note, reference: .init(resource: link.resource, book: side.book, chapter: side.chapter)), from: side.start, to: side.end)
            }
        }
        for read in fetch(ReadingEntry.self) {
            data.story.append(.init(id: "read/\(read.resource)/\(read.book)/\(read.chapter)/\(read.readOn)", kind: "reading", item: read.uid, at: read.createdAt,
                title: "Chapter read · " + read.readOn, reference: .init(resource: read.resource, book: read.book, chapter: read.chapter)))
        }
        for cited in fetch(SermonPassage.self) {
            // A journal day's page is his own (lane journal): a verse he cited in it doesn't list the day in
            // that verse's history, as a sermon he heard on it is listed.
            if JournalDays.isJournal(cited.sermonUID) { continue }
            let passage = cited.passage
            let title = sermon(cited.sermonUID)?.displayTitle ?? "Sermon"
            let last = passage.endChapter ?? passage.chapter
            for chapter in passage.chapter...max(passage.chapter, last) {
                let start = chapter == passage.chapter ? cited.verse : 1
                let end = chapter == last ? cited.endVerse ?? (last == passage.chapter ? cited.verse : nil) : nil
                data.story.append(.init(id: "sermon/" + cited.sermonUID, kind: "sermon", item: cited.sermonUID, at: cited.createdAt, title: title,
                    detail: "Cited " + cited.label, endVerse: start == nil ? nil : end ?? Int.max,
                    reference: .init(book: cited.book, chapter: chapter, verse: start)))
            }
        }
        for entry in fetch(SermonEntry.self) {
            // Nor what he wrote in a journal day on a passage (lane journal).
            if JournalDays.isJournal(entry.sermonUID) { continue }
            guard let note = data.notes.first(where: { $0.id == entry.noteUID && $0.anchor.resource == StudyBible.id }) else { continue }
            append(.init(id: "sermon/" + entry.sermonUID, kind: "sermon", item: entry.sermonUID, at: entry.createdAt,
                title: sermon(entry.sermonUID)?.displayTitle ?? "Sermon", detail: "Written on this passage", reference: reference(note.anchor)), on: note.anchor)
        }
        return data
    }
    func historyAnchor(_ w: PageWriting) -> Anchor {
        Anchor(resource: w.resource, book: w.book, chapter: w.chapter, start: w.start, end: w.end, sourceHash: w.sourceHash,
            quote: w.quote, startOffset: 0, endOffset: 0, contextBefore: w.contextBefore, contextAfter: w.contextAfter)
    }
    func historyField(_ leaf: WritingLeaf) -> History.FieldState {
        .init(family: "leaf", values: ["anchor": WritingRule.json(leaf.anchor), "title": leaf.title, "height": String(leaf.minHeight), "order": String(leaf.order),
            "removed": String(leaf.removedAt != nil), "end": String(leaf.afterVerse), "book": leaf.book,
            "chapter": String(leaf.chapter), "quote": leaf.quote, "sourceHash": leaf.sourceHash]
            // A zone's chapters (lane study-board-zones), only on a board's leaf, so no other leaf's history changes.
            .merging(leaf.boardUID != nil ? ["chapters": leaf.chaptersJSON] : [:]) { a, _ in a })
    }
    func historyField(_ w: PageWriting) -> History.FieldState {
        var values = ["text": w.text ?? "", "title": w.title, "height": String(w.height), "order": String(w.order),
            "folded": String(w.folded), "end": String(w.end), "keep": String(w.keep), "removed": String(w.removedAt != nil)]
        // Only a left section records its side (lane side-margins), so right sections' states stay as they were.
        if w.margin == .left { values["side"] = PageWritings.Side.left.stored }
        return .init(family: "place", values: values)
    }
    func historyField(_ link: PassageLink) -> History.FieldState {
        .init(family: "link", values: ["note": link.note, "removed": String(link.deletedAt != nil)])
    }
    func historyField(_ note: Note) -> History.FieldState {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let original = (try? encoder.encode(note.anchor)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        var state = History.FieldState(family: "note", values: ["title": note.title, "removed": String(note.deletedAt != nil), "original_anchor": original,
            "state_version": String(note.stateVersion), "state_changed_at": historyDate(note.stateChangedAt),
            "state_change_id": note.stateChangeUID, "state_deleted": note.stateDeleted.map { String($0) } ?? "",
            "deleted_at": historyDate(note.deletedAt), "created_at": historyDate(note.createdAt),
            "notebook_id": note.notebookUID ?? "", "highlight_id": note.highlightUID ?? ""])
        // Long continuation quotations are optional evidence. They must never crowd out a
        // Trash/Restore/title/filing snapshot; leave room for causal head IDs added on capture.
        if ((try? encoder.encode(state).count) ?? Int.max) > StudyRetainedContext.detailLimit / 2 { state.values.removeValue(forKey: "original_anchor") }
        return state
    }
    /// Stages metadata evidence without saving or adding a window gate. Callers own both.
    func changeNoteMetadata(_ uid: String, _ update: (Note) -> Void) throws {
        let copies = try noteRows(uid)
        guard let before = NoteRows.resolved(copies).first else { throw Problem.message("That note has not arrived") }
        keepHistoryField(uid, historyField(before), baseline: true)
        for copy in copies { update(copy) }
        if let after = NoteRows.resolved(copies).first { keepHistoryField(uid, historyField(after)) }
    }
    func historyField(_ attachment: NoteAttachment) -> History.FieldState {
        .init(family: "attachment", values: ["removed": String(attachment.deletedAt != nil), "state_version": String(attachment.stateVersion),
            "state_changed_at": historyDate(attachment.stateChangedAt), "state_change_id": attachment.stateChangeUID,
            "deleted_at": historyDate(attachment.deletedAt), "created_at": historyDate(attachment.createdAt)])
    }
    /// Round-trip the clock value: millisecond ISO formatting would turn distinct stamps into ties.
    private func historyDate(_ date: Date?) -> String { date.map { String($0.timeIntervalSince1970) } ?? "" }
    func historyField(_ ink: ScriptureInk) -> History.FieldState {
        .init(family: "ink", values: ["removed": String(ink.removedAt != nil), "inkKind": ink.kind])
    }
    /// First observation is dated now, never the identity's creation date.
    func keepHistoryField(_ item: String, _ state: History.FieldState, baseline: Bool = false, at: Date = .now) {
        let prior = fetch(HistoryEvent.self, #Predicate { $0.itemUID == item && $0.kind == "history-field" })
        let fields = prior.compactMap { event -> History.FieldEvent? in
            guard let value = try? JSONDecoder().decode(History.FieldState.self, from: Data(event.detail.utf8)) else { return nil }
            return .init(id: event.uid, item: item, at: event.at, state: value)
        }
        if baseline && !prior.isEmpty {
            guard state.family == "note" || state.family == "attachment" else { return }
            var data = History.Snapshot(); data.fields = fields
            // Upgrade old/changed evidence prospectively, never at the identity's creation date.
            if History.fieldState(data, item: item, at: .distantFuture)?.values == state.values { return }
        }
        var state = state
        let parents = Set(fields.flatMap { $0.state.parents })
        let heads = prior.filter { !parents.contains($0.uid) }.sorted { ($0.at, $0.uid) > ($1.at, $1.uid) }.map(\.uid)
        state.predecessor = heads.first
        state.predecessors = heads.count > 1 ? Array(heads.dropFirst()).sorted() : nil
        guard let bytes = try? JSONEncoder().encode(state), let text = String(data: bytes, encoding: .utf8), text.count <= StudyRetainedContext.detailLimit else { return }
        let event = HistoryEvent(kind: "history-field", itemUID: item, detail: text, device: device); event.at = at; context.insert(event)
    }
    func observeHistoryFields() throws {
        try requireHistoryNow()

        // Not a journal day's leaf (lane journal): History holds none (`historyHoldsJournal`), and each is a read of its own here.
        for leaf in WritingLeaves.resolved(Self.historyHoldsJournal ? fetch(WritingLeaf.self) : studyLeafRows()) { keepHistoryField(leaf.uid, historyField(leaf), baseline: true) }
        for w in fetch(PageWriting.self) { keepHistoryField(w.uid, historyField(w), baseline: true) }
        for link in fetch(PassageLink.self) { keepHistoryField(link.uid, historyField(link), baseline: true) }
        for attachment in fetch(NoteAttachment.self) { keepHistoryField(attachment.uid, historyField(attachment), baseline: true) }
        for ink in fetch(ScriptureInk.self) { keepHistoryField(ink.uid, historyField(ink), baseline: true) }
        for note in fetch(Note.self) { keepHistoryField(note.uid, historyField(note), baseline: true) }
        if context.hasChanges { try context.save() }
    }
}


extension StudyActions {
    /// Room/ink availability needs only identities. Leaves also use the bulk first-move index:
    /// completion/seeds and a losing peer's rows are not extra versions of their writing.
    func historyPlacesWithEarlier(_ uids: Set<String>) -> Set<String> {
        guard !uids.isEmpty else { return [] }
        // Asked only when the page's Earlier Versions… list opens (lane margin-writing): until then after
        // every stroke kept, to show a ↺ at a place's corner.
        ReaderWork.count("historyPlaceChecks")
        let ids = Array(uids)
        let pieces = fetch(WritingPiece.self, #Predicate { ids.contains($0.placeUID) })
        let coverage = pieces.contains { $0.placeKind == "leaf" } ? LeafMigrationCache.of(context).index(self) : nil
        let missing = coverage == nil ? Set<String>() : DrawingFiles.missingPieces(in: context)
        var counts: [String: Set<String>] = [:]
        for row in pieces where coverage?.accepts(row) != false {
            if !missing.contains(row.uid), WritingRule.leafMetadata(row) { continue }
            counts[row.placeUID, default: []].insert(row.uid)
        }
        for row in fetch(WritingChange.self, #Predicate { ids.contains($0.placeUID) }) where coverage?.accepts(row) != false {
            counts[row.placeUID, default: []].insert(row.uid)
        }
        return Set(counts.filter { $0.value.count > 1 }.map(\.key)).union(withEarlierWriting(uids))
    }
}
