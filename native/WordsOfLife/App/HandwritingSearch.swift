import Foundation
import SwiftData

extension StudyActions {
    @discardableResult func correctHandwriting(_ target: HandwritingTarget, to value: String, recognized: String) throws -> HandwritingCorrection? {
        switch target {
        case .piece(let uid): return try correctPieceHandwriting(uid, to: value, recognized: recognized)
        case .drawing(let uid): return try correctHandwriting(uid, to: value, recognized: recognized)
        }
    }
    @discardableResult func correctPieceHandwriting(_ uid: String, to value: String, recognized: String) throws -> HandwritingCorrection? {
        try requireHistoryNow()
        // Asked of the store by its uid: every piece of the study was read to find one (lane journal).
        guard !fetch(WritingPiece.self, #Predicate { $0.uid == uid }).isEmpty else { throw Problem.message("That writing hasn't arrived yet") }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= Self.handwritingLimit else { throw Problem.message("Up to \(Self.handwritingLimit) characters for handwriting") }
        let latest = fetch(HandwritingCorrection.self).filter { $0.pieceUID == uid }.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }.first
        guard latest?.text != text else { return nil }
        let row = HandwritingCorrection(drawingUID: "", text: text, recognized: recognized, device: device, pieceUID: uid)
        context.insert(row); log("handwriting-corrected", uid, "piece"); try context.save(); return row
    }
}

extension AppModel {
    /// N3 marks completion only after its full coverage check. Current revision identity is
    /// checked here without decoding any stroke payload on the model actor.
    func handwritingHasMoved(_ note: Note) -> Bool {
        // Main's rule (StudyActions.noteHandwritingMoved): a completed move, durably recorded, stays
        // moved. A later edit on an older build keeps its pages beside the leaf (legacyNoteDrawings),
        // which Your notes still reads by drawing; the leaf's writing is Your handwriting's.
        // A sermon page's handwriting moves into its sermon's leaf, not a leaf of its own (N4).
        LeafMigrationCache.of(context).index(actions).completed.contains(note.uid)
            && actions.leaf(actions.handwritingLeafUID(note)) != nil
    }

    /// Snapshot only: no stroke or image decoding, Vision or SQLite on the model actor (the move index,
    /// main's cache, decodes leaf elements once after a save, as its own leaf reader does).
    ///
    /// Kept until the study, the writing or the ink changes: the index's catch-up and the reader's
    /// decorations each took their own after every change, each a fetch of every leaf, piece,
    /// note, revision, sermon, ink and page writing with every piece's bytes (lane speed-audit).
    func handwritingInventory() -> HandwritingInventory {
        // The stamp moves at every save in any context and every arrival of writing, not only at
        // this window's `changed()`; unsaved rows in the context are read fresh and kept nowhere.
        let key = writingStamp, keeps = !context.hasChanges
        if keeps, let cached = handwritingInventoryCache, cached.key == key { return cached.inventory }
        ReaderWork.count("handwritingInventoryBuilds")
        let answers = stamp(of: Self.handwritingAnswerEntities)
        let made = TimingWork.span(.handwritingIndex) { buildHandwritingInventory() }  // named in its stall (lane ipad-freezes)
        if keeps { handwritingInventoryCache = (key, made); handwritingInventoryAnswers = answers }
        return made
    }
    /// The search's own answers: a correction or a reference choice saved is shown at once, never
    /// served from the kept inventory (the gate's HandwritingFindingUITests, 2026-11-07: a corrected
    /// line has a new id, so a row from before the correction couldn't be opened).
    static let handwritingAnswerEntities = ["HandwritingCorrection", "ReferenceChoice"]

    private func buildHandwritingInventory() -> HandwritingInventory {
        let build = handwritingInventoryStages()
        for stage in build.stages { stage() }
        return build.made()
    }

    /// The inventory a stage at a time with the window answering between them, for the index's background pass: built in
    /// one block it held the main thread about 0.4 s in the first pause after a launch, on the press after it (lane
    /// speed-audit-15). Nil when cancelled. A save while it was being read means reading it again at once.
    func handwritingInventoryPaced() async -> HandwritingInventory? {
        let key = writingStamp, keeps = !context.hasChanges
        if keeps, let cached = handwritingInventoryCache, cached.key == key { return cached.inventory }
        guard keeps else { return handwritingInventory() }
        let saves = LeafMigrationCache.saves(for: context), answers = stamp(of: Self.handwritingAnswerEntities)
        let build = handwritingInventoryStages()
        for stage in build.stages {
            await MainSteps.step(stage)
            if Task.isCancelled { return nil }
        }
        guard !context.hasChanges, LeafMigrationCache.saves(for: context) == saves, writingStamp == key else { return handwritingInventory() }
        ReaderWork.count("handwritingInventoryBuilds")
        let made = build.made()
        handwritingInventoryCache = (key, made)
        handwritingInventoryAnswers = answers
        return made
    }

    /// The read in order, each stage short enough to be a step; `made` is what they read.
    private func handwritingInventoryStages() -> (stages: [() -> Void], made: () -> HandwritingInventory) {
        let cache = LeafMigrationCache.of(context)
        var leaves: [String: WritingLeaf] = [:], coverage = LeafMigrationCache.Coverage(), all: [WritingPiece] = []
        var notes: [String: Note] = [:], revisions: [String: [NoteRevision]] = [:], sermons: [String: Bool] = [:]
        var liveLeaves = Set<String>(), inks: [String: ScriptureInk] = [:], writings: [String: PageWriting] = [:]
        var roots: [String: String] = [:], ancestry: [WritingRule.Piece] = [], sources: [HandwritingSourceSnapshot] = []
        var finished: HandwritingInventory?
        // The journal's days, held apart and read a day at a time (lane journal, `JournalHandwritingDays`).
        let journal = JournalHandwritingDays.of(context)
        var stages: [() -> Void] = [
            { [self] in
                // The study's leaves and pieces, without the journal's days (lane journal): none of theirs is
                // read here, however many there are.
                leaves = Dictionary(WritingLeaves.resolved(actions.studyLeafRows()).map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
                // As main's own leaf rule (StudyActions.leafElements) reads them: migration pieces only once
                // their move's record accepts them, and the changes it accepts.
                // One read of the move index (main's cache, rebuilt after a save) for the whole inventory.
                coverage = cache.index(actions)
                all = actions.readableWritingPieces().filter(coverage.accepts)
            },
            { [self] in notes = Dictionary(actions.fetch(Note.self).map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a }) },
            { [self] in
                revisions = Dictionary(grouping: actions.fetch(NoteRevision.self), by: \.noteUID)
                // One record per uid, the winner of each (`everySession`): a day or a sermon is live when its
                // resolved record is, not when any copy of it is.
                let records = actions.everySession()
                sermons = Dictionary(records.map { ($0.uid, $0.deletedAt == nil) }, uniquingKeysWith: { a, _ in a })
                journal.plan(actions, records: records)
            },
        ]
        // One day a stage, so no step reads more than a day; a stage with no day waiting does nothing.
        for _ in 0..<JournalHandwritingDays.daysHeld { stages.append { [self] in journal.readNext(actions) } }
        stages += [
            {
                liveLeaves = Set(leaves.values.filter { leaf in
                    guard leaf.removedAt == nil else { return false }
                    guard let uid = leaf.noteUID else { return true }
                    guard let note = notes[uid], note.deletedAt == nil else { return false }
                    let rows = revisions[uid] ?? []
                    guard rows.contains(where: { !DrawingFormat.references(in: $0.body).isEmpty }) else { return true }
                    return coverage.completed.contains(uid)
                }.map(\.uid))
            },
            { [self] in
                inks = Dictionary(actions.fetch(ScriptureInk.self).sorted { ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid) }.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
                writings = Dictionary(actions.fetch(PageWriting.self).sorted { ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid) }.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            },
            { [self] in
                // Lineage roots from each move's durable record, so they hold before the replay cache warms;
                // each as the page it became (a sermon page's is a page of its sermon's leaf, N4).
                @MainActor func keep(_ uid: String, _ moved: [String: String]) {
                    for (drawing, root) in moved {
                        let page = notes[uid].map { actions.handwritingPageUID($0, root: root) } ?? root
                        if roots[drawing] == nil { roots[drawing] = page }
                        roots[uid + "|" + drawing] = page
                    }
                }
                for (uid, snapshot) in coverage.snapshots { keep(uid, snapshot.roots) }
                for (uid, replay) in cache.replays where replay.complete && cache.held[uid] == nil { keep(uid, replay.roots) }
            },
            {
                // Rule 3's copied first elements, as leafElements supplies them: each leaf's copy seeds and
                // the late copies its move recorded, for every note whose writing the leaf holds.
                let byLeaf = Dictionary(grouping: all, by: \.placeUID)
                for leaf in leaves.values {
                    let held = Set([leaf.noteUID].compactMap { $0 } + (byLeaf[leaf.uid] ?? []).compactMap(\.noteUID))
                    for uid in held.sorted() {
                        ancestry += (byLeaf[leaf.uid] ?? []).filter { $0.noteUID == uid && $0.sourceRecordUID == "leaf-copy-seed/" + uid }.map { piece in
                            var value = WritingRule.piece(piece); value.copiedIDs = Set(value.elements.map(\.id)); return value
                        }
                        ancestry += coverage.ancestry[uid] ?? []
                    }
                }
            },
            {
                sources = all.map { p -> HandwritingSourceSnapshot in
                    let leaf = leaves[p.placeUID]
                    let note = (leaf?.noteUID ?? p.noteUID).flatMap { notes[$0] }
                    let liveLeaf = leaf.map { liveLeaves.contains($0.uid) } ?? false
                    let visible: Bool
                    if p.placeKind == "leaf" || p.placeKind == "sermon" {
                        // Main's sermon rule (sermonPieceVisible): a page note in the Trash takes its writing
                        // off the sermon's leaf; a sermon in the Trash takes all of it.
                        let session = leaf?.sessionUID ?? p.sessionUID
                        let pageLive = p.sessionUID == nil || p.noteUID.map { notes[$0].map { $0.deletedAt == nil } ?? false } ?? true
                        let sermonLive = session.map { sermons[$0] ?? false } ?? true
                        visible = liveLeaf && pageLive && sermonLive && p.pageUID?.isEmpty == false && p.space == "drawing-1000"
                    } else if p.placeKind == "margin" || p.placeKind == "room" {
                        visible = WritingRule.drawable(p) && writings[p.placeUID]?.removedAt == nil && writings[p.placeUID] != nil
                    } else if p.placeKind == "words" {
                        visible = WritingRule.drawable(p) && inks[p.placeUID] != nil && inks[p.placeUID]?.removedAt == nil
                    } else { visible = false }
                    return HandwritingSourceSnapshot(uid: p.uid, place: p.placeUID, kind: leaf?.kind == "sermon" ? "sermon" : p.placeKind,
                        resource: leaf?.resource ?? p.resource, book: leaf?.book ?? p.book, chapter: leaf?.chapter ?? p.chapter,
                        verse: leaf?.afterVerse ?? p.start, offset: p.startOffset, space: p.space, page: p.pageUID,
                        note: leaf?.noteUID ?? p.noteUID, session: leaf?.sessionUID ?? p.sessionUID, title: note?.title ?? leaf?.title ?? "",
                        created: p.createdAt, elements: p.elements, replaces: p.replacesJSON, geometry: p.pageGeometryJSON,
                        migrated: p.sourceRecordUID?.hasPrefix("leaf-revision/") == true, pageVisible: visible, endVerse: leaf?.afterVerse ?? p.end)
                }
                // The journal's days held, each as it was last read (lane journal).
                sources += journal.sources()
            },
            { [self] in
                finished = HandwritingInventory(sources: sources, changes: actions.fetch(WritingChange.self).filter(coverage.accepts).map(WritingRule.change), ancestry: ancestry,
                    corrections: actions.fetch(HandwritingCorrection.self).map { .init(uid: $0.uid, piece: $0.pieceUID, drawing: $0.drawingUID, text: $0.text, at: $0.createdAt) },
                    choices: actions.fetch(ReferenceChoice.self).map(\.snapshot), legacyRoots: roots)
            },
        ]
        return (stages, { finished! })
    }

    /// `kept`: a search shown while the writing changes (the Search pane's handwriting group, the
    /// sermon search) reads the inventory as last kept, a stroke's save or a sermon's leaf at most a
    /// long pause behind (`refreshHandwritingInventory` moves `handwritingInventoryEpoch`, which the
    /// search follows): read fresh at each change, it held the Mac a second a change (lane speed-audit-4).
    func findHandwriting(_ query: String, whereBook: String = "", facet: String = "", kept: Bool = false) async -> [HandwritingHit] {
        await findHandwriting(query, whereBook: whereBook, facet: facet, in: kept ? handwritingInventoryKept() : handwritingInventory())
    }

    /// The inventory as last kept, when one is and only the writing changed since; else read now.
    func handwritingInventoryKept() -> HandwritingInventory {
        if let cached = handwritingInventoryCache, handwritingInventoryAnswers == stamp(of: Self.handwritingAnswerEntities) { return cached.inventory }
        return handwritingInventory()
    }

    /// The inventory read fresh when the writing changed since it was kept (the quiet moment's step).
    func refreshHandwritingInventory() {
        guard let cached = handwritingInventoryCache, !context.hasChanges, cached.key != writingStamp else { return }
        _ = handwritingInventory()
        handwritingInventoryEpoch += 1
    }

    func findHandwriting(_ query: String, whereBook: String = "", facet: String = "", in inventory: HandwritingInventory) async -> [HandwritingHit] {
        let cached = handwritingIndex?.places ?? [], library = library
        return await LatestSearch.onWorker {
            guard let fresh = try? PieceHandwritingStore.places(inventory, library: library) else { return [] }
            let indexed = fresh.map { place -> HandwritingPlace in
                var value = place
                value.lines = cached.first { $0.id == place.id && $0.inputHash == place.inputHash }?.lines ?? []
                return value
            }
            return PieceHandwritingStore.search(indexed, inventory: inventory, query: query, whereBook: whereBook, facet: facet)
        }
    }

    func handwritingCorrectionDraft(_ hit: HandwritingHit) async -> HandwritingCorrectionDraft {
        let inventory = handwritingInventory()
        return await LatestSearch.onWorker { PieceHandwritingStore.correctionDraft(hit, inventory: inventory) }
    }

    func invalidateHandwritingReveal() {
        handwritingNavigation = UUID()
        handwritingReveal = nil
        handwritingDecorations.removeAll { $0.glow }
    }
    func revealHandwriting(_ offered: HandwritingHit, requestedAt ticket: UUID? = nil) {
        let location = location, ticket = ticket ?? handwritingNavigation
        Task { @MainActor [weak self] in
            guard let self else { return }
            let current = await findHandwriting("")
            guard !Task.isCancelled, self.location == location, self.handwritingNavigation == ticket,
                  let hit = Self.currentHit(for: offered, in: current) else { return }
            openHandwriting(hit)
        }
    }
    /// The current hit for a row tapped: the same line, or, when its line changed since the row was
    /// drawn (a correction, a stroke read again), the line of the same place sharing most of its
    /// strokes. None when the place is gone: nothing opens.
    nonisolated static func currentHit(for offered: HandwritingHit, in current: [HandwritingHit]) -> HandwritingHit? {
        if let same = current.first(where: { $0.id == offered.id }) { return same }
        let place = current.filter { $0.place.id == offered.place.id }
        return place.max { a, b in
            a.line.elementIDs.intersection(offered.line.elementIDs).count < b.line.elementIDs.intersection(offered.line.elementIDs).count
        }
    }

    private func openHandwriting(_ hit: HandwritingHit) {
        let source = hit.place.source
        // A result is a transient request, never an edit to the writing or the note.
        if let session = source.session { openSermon(session); return }
        if let leaf = actions.leaf(source.place) {
            if source.resource == StudyBible.id { show(PassageRef(book: source.book, chapter: source.chapter, verse: source.verse, endVerse: source.endVerse)) }
            else { revealInBook(leaf.anchor) }
            if foldedLeaves.contains(leaf.uid) { toggleLeaf(leaf.uid) }
            openLeaf(leaf, page: source.page, focus: hit.corrected ? nil : hit.line.reading.box)
        } else if source.resource == StudyBible.id {
            show(PassageRef(book: source.book, chapter: source.chapter, verse: source.verse, endVerse: source.endVerse))
        } else if let book = Reading.BookID(resource: source.resource) {
            let page = Reading.PageID(book: book, key: source.book, number: source.chapter)
            openBook(book, page: page, paragraph: source.verse)
        } else if let note = source.note.flatMap(actions.note) { reveal(note) }
        handwritingReveal = HandwritingReveal(hit: hit)
        let token = handwritingReveal?.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, self?.handwritingReveal?.id == token else { return }
            self?.handwritingReveal = nil
        }
    }

    /// Revalidate from current rows on a worker before a confirmation changes the study.
    func confirmHandwritingReference(_ offered: HandwritingReference) async -> Bool {
        let before = "\(revision)|\(inkRevision)|\(writingRevision)|\(handwritingIndex?.version ?? 0)"
        let hits = await findHandwriting(""), books = library.books().map { ($0.name, $0.chapters) }
        let choices = actions.fetch(ReferenceChoice.self).map(\.snapshot)
        let valid = await LatestSearch.onWorker {
            hits.flatMap { PieceHandwritingStore.references($0, books: books, choices: choices) }.first {
                $0.matches(offered)
            }
        }
        guard !Task.isCancelled, let valid else { problem = "That reference's writing changed. Search again."; return false }
        // No suspension from this last current-state check through save.
        guard before == "\(revision)|\(inkRevision)|\(writingRevision)|\(handwritingIndex?.version ?? 0)" else {
            problem = "The writing changed while checking the reference. Try again."; return false
        }
        return save {
            let format = DateFormatter(); format.locale = Locale(identifier: "en_GB"); format.dateFormat = "d MMM yyyy"
            _ = try actions.link(valid.from, to: valid.to, note: "From your handwriting, " + format.string(from: .now), keepNote: true)
        }
    }
}
struct HandwritingReveal: Identifiable {
    var id = UUID()
    var hit: HandwritingHit
}

@MainActor enum HandwritingReveals { static var live = Set<UUID>() }

// MARK: Lane journal: the journal's pages in the inventory, a day at a time

/// The journal's days for the handwriting inventory (lane journal, docs/lanes/journal.md › "Saves are the
/// scaling risk, not the page").
///
/// The inventory is one snapshot of every piece of the study with its bytes, read again after each change
/// and searched in memory. The journal can't be in it that way: he writes a page a day, so within a year
/// its pieces are many times the rest of the study, and every one would be read at each change and held in
/// memory. So its days are held here, apart:
/// - **The newest days only**: `daysHeld` of them, fewer when they are heavy (`bytesHeld`). A day older than
///   that is not in handwriting search until its own lane (the pitch's Later: "search within the journal",
///   which reads the lines this device has already recognised instead of the pieces). Its writing is all
///   there on its page.
/// - **A day at a time**: each held day's pieces are read once, in a step of their own, and kept.
/// - **Only what changed**: a day is read again when one of his own saves added to it (the leaf cache's
///   patch says which days, `takeJournalWritten`). When the journal's pieces moved some other way (a day's
///   writing from another device, a save that was not a page's own), each held day is counted, and read
///   again only if its count moved: pieces are never changed or deleted, so a count that stands is a day
///   that stands. With nothing new, no row of the journal is read: one count.
/// Whether a day's page shows (its record and its leaf live) is asked at each build, never kept.
@MainActor final class JournalHandwritingDays {
    /// How many of the newest journal days the inventory holds.
    static let daysHeld = 31
    /// The most their pieces' bytes may come to: past it, fewer days are held (never fewer than one).
    static let bytesHeld = 24 << 20

    private static var kept: [ObjectIdentifier: JournalHandwritingDays] = [:]
    private weak var container: ModelContainer?
    private init(_ container: ModelContainer) { self.container = container }
    /// One per study, never shared between a scratch study and the real one.
    static func of(_ context: ModelContext) -> JournalHandwritingDays {
        kept = kept.filter { $0.value.container != nil }
        let key = ObjectIdentifier(context.container)
        if let found = kept[key], found.container === context.container { return found }
        let made = JournalHandwritingDays(context.container)
        kept[key] = made
        return made
    }

    private struct Day {
        /// Every row of the day's own, as the store counts them (a missing file's too).
        var count: Int
        var bytes: Int
        var sources: [HandwritingSourceSnapshot]
    }
    private var days: [String: Day] = [:]
    /// The journal's own pieces in the store when the days were last planned.
    private var counted: Int?
    private var limit = JournalHandwritingDays.daysHeld
    /// The days held, the newest first, and those whose leaf is live.
    private var held: [String] = []
    private var live: Set<String> = []
    /// The days still to read, the newest first; kept from one build to the next, so a build stopped half way loses none.
    private(set) var waiting: [String] = []
    /// Of those, the days to count first: read only if the count moved.
    private var counting: Set<String> = []
    #if DEBUG
    /// Tests: how many days' pieces have been read from the store.
    private(set) var daysRead = 0
    #endif

    /// Which days are held now, and which of them must be read: one count of the journal's pieces, the
    /// held days' leaves, and no piece.
    func plan(_ actions: StudyActions, records: [SermonSession]) {
        let context = actions.context
        let written = LeafMigrationCache.of(context).takeJournalWritten()
        let total = JournalWriting.count(in: context)
        // The live days, the newest first (a day's uid is its date). A day in the Trash shows nothing.
        held = Array(records.filter { $0.deletedAt == nil && $0.journalDay != nil }.map(\.uid).sorted(by: >).prefix(limit))
        let holding = Set(held)
        days = days.filter { holding.contains($0.key) }
        let own = held.map { SermonScroll.leafUID($0) }
        let leaves = WritingLeaves.resolved(actions.fetch(WritingLeaf.self, #Predicate { own.contains($0.uid) }))
        live = Set(leaves.filter { $0.removedAt == nil }.compactMap(\.sessionUID))
        var need = Set(held.filter { days[$0] == nil })
        let known = held.filter { days[$0] != nil }
        if let total, let counted, total == counted + written.values.reduce(0, +) {
            // Every new piece is one of his own saves': those days, and no other.
            need.formUnion(known.filter { written[$0] != nil })
        } else {
            counting.formUnion(known)
            need.formUnion(known)
        }
        counted = total
        waiting = Array(Set(waiting).intersection(holding).union(need)).sorted(by: >)
        counting.formIntersection(waiting)
    }

    /// Reads the next waiting day: its own rows on its leaf, by its uid. Nothing when none waits.
    func readNext(_ actions: StudyActions) {
        guard !waiting.isEmpty else { return }
        let uid = waiting.removeFirst(), context = actions.context
        let own = #Predicate<WritingPiece> { $0.sessionUID == uid && $0.noteUID == nil }
        if counting.remove(uid) != nil, let have = days[uid],
           (try? context.fetchCount(FetchDescriptor<WritingPiece>(predicate: own))) == have.count { return }
        // A read that fails keeps nothing of the day: it is new at the next build, and read then.
        guard let rows = try? context.fetch(FetchDescriptor<WritingPiece>(predicate: own)) else { days[uid] = nil; return }
        #if DEBUG
        daysRead += 1
        #endif
        let lost = DrawingFiles.missingPieces(in: context)
        let title = JournalDays.title(JournalDays.day(of: uid))
        // Its page's pieces (a piece whose file is missing would trap when read; a verse dropped on the scroll is no page).
        let sources = rows.filter { $0.placeKind == "leaf" && !lost.contains($0.uid) }.map { p in
            HandwritingSourceSnapshot(uid: p.uid, place: p.placeUID, kind: "sermon", resource: p.resource, book: "", chapter: 0,
                verse: 0, offset: p.startOffset, space: p.space, page: p.pageUID, note: nil, session: uid, title: title,
                created: p.createdAt, elements: p.elements, replaces: p.replacesJSON, geometry: p.pageGeometryJSON,
                migrated: false, pageVisible: p.pageUID?.isEmpty == false && p.space == "drawing-1000", endVerse: 0)
        }
        days[uid] = Day(count: rows.count, bytes: sources.reduce(0) { $0 + $1.elements.count }, sources: sources)
    }

    /// The held days' pieces as the inventory takes them, the newest day first. A day whose leaf is removed
    /// keeps its pieces and shows none. Heavy days make the window shorter here, for good (until the app is
    /// opened again): a window that grew back would read the same days over and over.
    func sources() -> [HandwritingSourceSnapshot] {
        var bytes = 0, fits = 0
        for uid in held {
            bytes += days[uid]?.bytes ?? 0
            if fits > 0, bytes > Self.bytesHeld { break }
            fits += 1
        }
        if fits < held.count {
            limit = max(1, fits)
            held = Array(held.prefix(limit))
            let holding = Set(held)
            days = days.filter { holding.contains($0.key) }
            waiting = waiting.filter { holding.contains($0) }
        }
        return held.flatMap { uid -> [HandwritingSourceSnapshot] in
            guard let day = days[uid] else { return [] }
            if live.contains(uid) { return day.sources }
            return day.sources.map { source in var source = source; source.pageVisible = false; return source }
        }
    }
}
