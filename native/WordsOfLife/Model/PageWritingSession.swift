import Foundation
import SwiftData

// The reader's side of writing on the page (PageWriting.swift): Make room on the selected verses,
// which section is being written in, the per-device choices, and what the page's writing layer
// (Views/PageWritingLayer.swift) asks for.

/// Where writing on the page was made: the chapter and the open note when the Pencil wrote, so a
/// save that lands after the page turned (or the note changed) still goes there (0.80.2).
struct PageWritingWhere: Equatable, Sendable {
    var book: String
    var chapter: Int
    var noteUID: String?
    /// On a book's page (lane Pen on books): the book (`book` and `chapter` are its page's key and
    /// number) and each paragraph's anchors, so new writing there finds its paragraph again if the
    /// book's text changes. The Bible's: NASB95, none.
    var resource = StudyBible.id
    var anchors: [Int: WritingAnchor] = [:]

    /// The page, as one string (a book's apart from a Bible chapter of the same name and number).
    var page: String { resource == StudyBible.id ? "\(book) \(chapter)" : "\(resource)|\(book)|\(chapter)" }
}

/// What the writing layer asks of the reader. Strokes are in reference units (PageWritings).
enum PageWritingEvent {
    /// What's written in a section or room now, and the height to keep. `base`: the record's drawing
    /// as the canvas loaded it (or last kept it), so writing added to the record since is kept too.
    case write(uid: String, strokes: [DrawingData.Stroke], height: Double, base: Data? = nil)
    /// Writing beside a verse with no section yet: a new section there.
    case newSection(verse: Int, strokes: [DrawingData.Stroke], height: Double, at: PageWritingWhere? = nil, side: PageWritings.Side = .right)
    case fold(uid: String, folded: Bool)
    /// Fold all (true) or open all (false); the section being written in stays open.
    case foldAll(Bool)
    case retitle(uid: String, title: String)
    /// Room set to this many ruled lines (its grab handle, More room / Less room).
    case resize(uid: String, lines: Int)
    case remove(uid: String)
    /// Restore a removed room (Make room's menu on its verse; W1-17, lane ni-ink): its tombstone
    /// lifted, with what was written in it as it was removed.
    case restore(uid: String)
    /// A section's typed lines (the Mac), and typing in the lane where no section is yet.
    case type(uid: String, text: String)
    case newTyped(verse: Int, text: String, at: PageWritingWhere? = nil)
}

/// The writing margins (Reader options › Writing margin, kept on this device): Off (the glosses' column
/// alone) or On, a 300-point margin each side of the text (lane side-margins). On keeps the stored
/// "note" of the old middle width; a stored "study" (retired with it, the author 2026-12-01) reads as On.
enum MarginLane: String, CaseIterable, Identifiable, Sendable {
    case off, note
    var id: String { rawValue }
    var name: String {
        switch self {
        case .off: "Off"
        case .note: "On"
        }
    }
    /// Lock to the Text (kept on this device): the page stays with the text centred in the tile and
    /// doesn't move sideways; the edge bars still show writing out of view.
    static let lockKey = "lockToText"
    static let key = "writingMargin"

    #if DEBUG
    static let debugLane: MarginLane? = ProcessInfo.processInfo.environment["WOL_WRITING_MARGIN"].flatMap(MarginLane.init(rawValue:))
    #else
    static let debugLane: MarginLane? = nil
    #endif
    static func chosen(_ stored: String) -> MarginLane { debugLane ?? MarginLane(rawValue: stored) ?? .note }
}

/// Per window: the chapter being visited and the section last written in (it stays open on Fold all).
@MainActor
final class PageWritingSession {
    /// "Book chapter" of the visit.
    var chapter = ""
    var writing: String?
    /// The open note new writing goes into: lane 1's `noteForNewMarks`, set by the reader's view
    /// (PageWritingViews.swift), so this file builds without it in the logic tests.
    static var noteForNewWriting: @MainActor (AppModel) -> String? = { _ in nil }
    /// The blocks shown, worked out once per chapter and change: the sections and rooms (`placed`,
    /// under `cacheKey`) and the leaves (`leaves`), each on its own key, together in `cached`.
    var cacheKey = ""
    /// What the page's writing layer lays itself out again for (`PageWritingSpec.key`): the chapter, `writingRevision`
    /// (a stroke kept, undone or refused on the page, whatever the blocks say) and `drawn`, which moves on when the
    /// blocks shown differ from the last. Not `cacheKey`: since 0.180.0 that follows every save of writing in the study,
    /// so a pause in the drawing box laid the whole page beside it out again (lane ipad-2x). In History it is History's own key.
    var pageKey = ""
    private(set) var drawn = 0
    var cached: [PageWritings.Block] = [] { didSet { if cached != oldValue { drawn += 1 } } }
    var placed: [PageWritings.Block] = []
    /// A stroke just kept on one record, and `writingRevision` after it: the next working-out decodes that
    /// record's drawing and takes the others' as they were (lane bible-ink-speed), but only when `placed`
    /// was worked out one revision before it (`placedRevision`) and the other record hasn't been saved
    /// since (`placedUpdated`). Anything else that moved in between (another device's strokes, a second
    /// record kept with no redraw between) reads everything.
    var strokeKept: (writing: Int, uid: String)?
    var placedRevision = -1
    var placedUpdated: [String: Date] = [:]
    /// The chapter's leaves and sermon marks, kept while only margin sections and rooms change.
    var leaves: (key: String, blocks: [PageWritings.Block]) = ("", [])
    /// The page's writing kept as ops (StrokeOps; lane N1), this window's.
    var emptyLeafPages: [String: String] = [:]
    /// Each page's margin overflow past its end, in ems (`PageWritings.endOverflow`), as its writing
    /// layer last measured it: blank space after its last verse (lane bible-space).
    var endOverflow: [String: Double] = [:]
    var ops: StrokeOpQueue?
}

extension AppModel {
    /// The page's writing kept as ops, the moment the Pencil lifts (StrokeOps; lane N1).
    var strokeOps: StrokeOpQueue {
        let session = pageWritingSession
        if let ops = session.ops { return ops }
        let ops = StrokeOpQueue(actions: actions)
        ops.onCommit = { [weak self] uid in
            guard let self else { return }
            // The section last written in stays open on Fold all: the Bible's, or the book page's (lane Pen
            // on books; Codex's review of step 2: a book's stayed unknown, and Fold all folded it).
            if let w = self.actions.pageWriting(uid), w.kind == .margin {
                if let book = Reading.BookID(resource: w.resource) {
                    let page = Reading.PageID(book: book, key: w.book, number: w.chapter)
                    (self.openBooks + Array(self.besideBooks.values)).first { $0.page?.id == page }?.writingIn = uid
                } else {
                    self.pageWritingSession.writing = uid
                }
            }
            // A leaf's op names its page "leaf-page/…" (Codex, book-margin-r1: a row given that uid mustn't make it page only).
            self.pageChanged(ink: false, strokesOnly: true, pageOnly: !uid.hasPrefix("leaf-page/") && self.actions.pageWriting(uid) != nil)
            self.pageWritingSession.strokeKept = (self.writingRevision, uid)
        }
        ops.onProblem = { [weak self] problem in self?.problem = problem }
        ops.onQueued = { [weak self] op in self?.reserveWritingUndo(op) }
        ops.onKept = { [weak self] op, prepared in self?.recordWritingUndo(op, prepared) }
        session.ops = ops
        return ops
    }

    /// Writing on the page waiting to be kept is kept now: a page turn, a note switch, the scene
    /// leaving the foreground, a room or section changed by its menu, Claude's ops.
    func drainPageWriting() {
        _ = drainWordInk()
        guard let ops = pageWritingSession.ops, !ops.pending().isEmpty else { return }
        ops.drain()
    }

    /// The reading look's line, in ems.
    var pageLineEms: Double { PageWritings.lineEms(ReadingLook.shared.style) }

    /// Make room is offered: NASB95 verses are selected on its own page (rooms sit under NASB95's verses).
    var canMakeRoom: Bool {
        // A book's selected words: room under its paragraph (lane Pen on books; BookPen.swift).
        if surface != nil { return canMakeRoomOnBook }
        guard chapter != nil, !showsOtherBible, let anchor = selectedAnchor() else { return false }
        return anchor.resource == StudyBible.id && anchor.isScripture
    }

    /// Make room (the selection bar, the words' menu): ruled room under the last selected verse,
    /// `lines` lines high (with none asked, as much as the verses want: `autoRoomLines`), kept
    /// while empty until he removes it, in the open note's layer. Room already
    /// there takes that size (never below its writing). The selection clears, as after the bar's other
    /// actions. The Mac makes it too (the iPad writes in it; the Mac shows it).
    func makeRoom(lines asked: Int? = nil) {
        guard historyReturnToNow() else { return }
        FeatureUse.count(.makeRoom)
        if surface != nil { return makeRoomOnBook(lines: asked) }
        guard canMakeRoom, let anchor = selectedAnchor() else { return }
        let lines = asked ?? PageWritings.autoRoomLines(verses: anchor.end - anchor.start + 1)
        do {
            try actions.makeRoom(book: anchor.book, chapter: anchor.chapter, start: anchor.start, end: anchor.end, lines: lines,
                                 lineEms: pageLineEms, noteUID: PageWritingSession.noteForNewWriting(self))
            selection = nil
            deselectToken += 1
            // Only this page's room: never the study-wide `changed()`, whose lists, sidebar and banners froze
            // Make room 0.8 to 1.2 s here on the Mac's own simulator (lane bible-ink-speed).
            pageChanged(ink: false, strokesOnly: true, pageOnly: true)
        } catch { report(error) }
    }

    /// The words' edit menu (iPad) and right-click menu (Mac): Make Room, as much as the verses
    /// want (decision 105; a size is a long press on the selection bar's Make room, the room's grab
    /// handle or its ⋯ menu).
    func roomMenu(for chosen: Selection) -> [WordMenuItem] {
        guard chapter != nil, !showsOtherBible, surface == nil, chosen.start >= 1 else { return [] }
        let make = WordMenuItem(title: "Space to Write") { [weak self] in
            guard let self else { return }
            FeatureUse.count(.noteWay12)
            self.selection = chosen
            self.makeRoom()
        }
        return [make] + removedRooms(at: chosen.end).map { room in
            WordMenuItem(title: Self.restoreRoomTitle(room, long: false)) { [weak self] in self?.pageWriting(.restore(uid: room.uid)) }
        }
    }

    // MARK: Removed rooms (W1-17, lane ni-ink)

    /// The removed rooms with writing in them under this verse of the chapter in view, newest
    /// removal first: Make room's menus offer them back. N3's leaves retire this route.
    func removedRooms(at verse: Int) -> [PageWriting] {
        guard let chapter, surface == nil, !showsOtherBible else { return [] }
        return Self.newestRemovedFirst(actions.pageWritings(book: chapter.book, chapter: chapter.chapter, removed: true)
            .filter { $0.kind == .room && $0.removedAt != nil && !$0.isEmpty && $0.end == verse })
    }

    static func newestRemovedFirst(_ rooms: [PageWriting]) -> [PageWriting] {
        rooms.sorted { ($0.removedAt ?? .distantPast, $0.uid) > ($1.removedAt ?? .distantPast, $1.uid) }
    }

    /// "Restore Removed Room (12 Oct)" in the words' edit menu, with its strokes in Make room's hold
    /// menu: "Restore Removed Room (12 Oct, 24 strokes)". One word order in both (the branch review).
    static func restoreRoomTitle(_ room: PageWriting, long: Bool) -> String {
        let day = (room.removedAt ?? .now).formatted(.dateTime.day().month(.abbreviated))
        guard long else { return "Restore Removed Room (\(day))" }
        let strokes = PageWritings.strokes(room.modelContext.map { StudyActions(context: $0).drawnDrawing(room) } ?? room.drawing).count
        let written = strokes == 0 ? "typed lines" : strokes == 1 ? "1 stroke" : "\(strokes) strokes"
        return "Restore Removed Room (\(day), \(written))"
    }

    /// The removed rooms under the selection's last verse, on the Bible or the book page in front.
    func removedRoomsForSelection() -> [PageWriting] {
        if let book = surface {
            guard let chosen = book.selection else { return [] }
            return removedRooms(book, at: chosen.end)
        }
        guard let chosen = selection else { return [] }
        return removedRooms(at: chosen.end)
    }

    /// Restores one, through the page's own events (pending writing kept first).
    func restoreRoom(_ room: PageWriting) {
        if let book = surface, let id = book.page?.id {
            bookWriting(.restore(uid: room.uid), on: id)
        } else {
            pageWriting(.restore(uid: room.uid))
        }
    }

    /// Starts a visit to a chapter: empty room 0.77.0's highlights opened by themselves (never kept)
    /// in the chapter left closes (tombstoned a moment later, so a view's drawing never saves).
    func visitChapter(_ book: String, _ chapter: Int) {
        let session = pageWritingSession
        let key = "\(book) \(chapter)"
        guard session.chapter != key else { return }
        let left = session.chapter
        session.chapter = key
        session.writing = nil
        guard let space = left.lastIndex(of: " "), let number = Int(left[left.index(after: space)...]) else { return }
        let oldBook = String(left[..<space])
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
            let marks = self.actions.liveMarks(#Predicate { $0.book == oldBook && $0.chapter == number && $0.resource == studyBibleID })
            let highlighted = PageWritings.highlighted(marks.map { ($0.start, $0.end) })
            if let closed = try? self.actions.closeEmptyRooms(book: oldBook, chapter: number, open: [], highlighted: highlighted), closed > 0 {
                self.changed()
            }
        }
    }

    /// The writing showing on the chapter (rooms and margin sections), worked out again only after
    /// a change.
    func pageWritingBlocks() -> [PageWritings.Block] {
        if let historical = historyBlocks() {
            let generation = HistoryCache.of(context).generation
            pageWritingSession.cacheKey = "\(location.book)|\(location.chapter)#\(historyMode.key)#\(historyGeneration)#\(generation)"
            pageWritingSession.pageKey = pageWritingSession.cacheKey
            return historical
        }
        guard let chapter else { return [] }
        visitChapter(chapter.book, chapter.chapter)
        let session = pageWritingSession
        // The rooms and sections are worked out again only when the chapter's writing records or the
        // highlights they sit under changed, never for every change to the study (lane speed-audit: a
        // highlight or a note's save decoded and re-encoded every section's writing, about 450 ms on a
        // chapter with writing). `writingRevision` covers a stroke kept; the records' own stamps cover
        // a room made, resized, removed or arrived from another device.
        let highlighted = PageWritings.highlighted(marksInChapter().map { ($0.start, $0.end) })
        let records = actions.pageWritings(book: chapter.book, chapter: chapter.chapter)
        var stamp = Hasher()
        stamp.combine(LeafMigrationCache.stamp(of: ["PageWriting", "WritingPiece", "WritingChange"], for: context))
        stamp.combine(LeafMigrationCache.remoteChanges)
        stamp.combine(context.hasChanges)
        for r in records {
            stamp.combine(r.uid); stamp.combine(r.updatedAt); stamp.combine(r.drawing.count); stamp.combine(r.keep); stamp.combine(r.height)
            stamp.combine(r.order); stamp.combine(r.folded); stamp.combine(r.end); stamp.combine(r.title); stamp.combine(r.text ?? "")
            // Only a record's own verse's highlight decides whether it shows (`PageWritings.shows`).
            stamp.combine(highlighted.contains(r.end))
        }
        let key = "\(chapter.book) \(chapter.chapter)#\(writingRevision)#\(stamp.finalize())"
        // The leaves and sermon marks follow the study's changes still (a note trashed takes its leaf
        // off the page; a sermon ended, its marks): their key is checked whatever the sections' says.
        // A sermon mark's listening moment goes by the recording playing and its length (Codex, book-margin-r1).
        let player = AudioPlayer.shared
        // Only a sermon recording's length matters here: a text read aloud changes its length as each
        // sentence renders, which mustn't rebuild the page's leaves (lane read-aloud's review).
        let length = player.sermonSource == nil ? -1 : (player.duration.isFinite ? Int(player.duration * 10) : -1)
        let listening = "\(player.sermonSource?.sessionUID ?? "")|\(player.sermonSource?.recordingUID ?? "")|\(length)"
        let leavesKey = "\(chapter.book) \(chapter.chapter)#\(revision)#\(leavesRevision)#\(listening)"
        // Said at every asking, whoever asks first (the text's room asks before the layer does).
        defer { session.pageKey = "\(chapter.book) \(chapter.chapter)#\(writingRevision)#\(session.drawn)" }
        if session.cacheKey == key, session.leaves.key == leavesKey { return session.cached }
        if session.cacheKey != key {
            let phase = LaunchPhases.begin(.rooms)
            let began = TimingWork.started()  // named in a stall too, as `inputs` is (lane margin-writing)
            defer { LaunchPhases.end(phase); TimingWork.add(.rooms, since: began) }
            ReaderWork.count("pageWritingBlocksWorkedOut")
            let shown = records.filter {
                PageWritings.shows(place: $0.kind, empty: $0.isEmpty, keep: $0.keep, removed: false, verse: $0.end,
                                   highlighted: highlighted, openedThisVisit: false)
            }
            let changed = session.strokeKept?.writing == writingRevision && session.placedRevision == writingRevision - 1 ? session.strokeKept?.uid : nil
            let kept = changed == nil ? [:] : Dictionary(session.placed.map { ($0.uid, $0.drawing) }, uniquingKeysWith: { first, _ in first })
            let blocks = shown.map {
                PageWritings.Block(uid: $0.uid, place: $0.kind, start: $0.start, end: $0.end, title: $0.title, folded: $0.folded,
                                   height: $0.height, order: $0.order, drawing: ($0.uid == changed || session.placedUpdated[$0.uid] != $0.updatedAt ? nil : kept[$0.uid]) ?? actions.drawnDrawing($0), noteUID: $0.noteUID,
                                   text: $0.kind == .margin ? $0.text ?? "" : "", keep: $0.keep, side: $0.margin)
            }
            session.placed = blocks
            session.placedRevision = writingRevision
            session.placedUpdated = Dictionary(records.map { ($0.uid, $0.updatedAt) }, uniquingKeysWith: { first, _ in first })
            session.cacheKey = key
        }
        if session.leaves.key != leavesKey {
            ReaderWork.count("leafBlocksWorkedOut")
            // Each timed for a launch's row (LaunchPhases.swift), in the order they always ran.
            let leaves = LaunchPhases.span(.leaves) { leafBlocks(book: chapter.book, chapter: chapter.chapter) }
            let marks = LaunchPhases.span(.marks) { actions.sermonMarkBlocks(book: chapter.book, chapter: chapter.chapter, length: { [weak self] in self?.listeningLength($0) }) }
            session.leaves = (leavesKey, leaves + marks)
        }
        let combined = session.placed + session.leaves.blocks
        session.cached = combined
        return combined
    }

    /// The room to open after each verse, in points of text at `fontSize` (ChapterLayout's `room`).
    /// `measureEms`: the text's line length in its ems (the page's plan; the reading look's if nil).
    func pageRoomSpacing(_ chapter: Library.Chapter, fontSize: CGFloat, measureEms: Double? = nil) -> [Int: CGFloat] {
        guard !showsOtherBible else { return [:] }
        let measure = measureEms ?? ReadingLook.shared.style.measure.ems.map(Double.init)
        let spacing = PageWritings.spacing(pageWritingBlocks(), lineEms: pageLineEms, textWidthEms: measure ?? 32, fontSize: Double(fontSize))
        let page = PageWritingWhere(book: chapter.book, chapter: chapter.chapter, noteUID: nil).page
        let ems = PageWritings.withEndOverflow(spacing, overflow: pageWritingSession.endOverflow[page] ?? 0, last: chapter.verses.map(\.number).max())
        return ems.mapValues { CGFloat($0) * fontSize }
    }

    /// The writing layer measured how far the margin runs past a page's end. Kept when it changed
    /// by a tenth of an em or more, and the page laid out again after this layout pass: the measure
    /// is taken without the space it adds (`PageWritingLayer`), so it settles at once.
    func pageEndOverflow(_ ems: Double, page: String) {
        guard abs((pageWritingSession.endOverflow[page] ?? 0) - ems) >= 0.1 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, abs((self.pageWritingSession.endOverflow[page] ?? 0) - ems) >= 0.1 else { return }
            self.pageWritingSession.endOverflow[page] = ems > 0 ? ems : nil
            self.pageOnlyWrites += 1
            self.writingRevision += 1
        }
    }

    /// What the writing layer asked for.
    func pageWriting(_ event: PageWritingEvent) {
        // What's written and not yet kept goes first (its op carries its own record).
        guard historyReturnToNow(), drainPageWritingChecked() else { return }
        guard let chapter else { return }
        visitChapter(chapter.book, chapter.chapter)
        let session = pageWritingSession
        switch event {
        case let .write(uid, strokes, height, base):
            guard let writing = actions.pageWriting(uid) else { return }
            session.writing = writing.kind == .margin ? uid : session.writing
            _ = save { try actions.write(writing, strokes: strokes, height: height, base: base) }
        case let .newSection(verse, strokes, height, at, side):
            // Where it was written, if the page has turned since (else the page showing now).
            let book = at?.book ?? chapter.book, number = at?.chapter ?? chapter.chapter
            let noteUID = at.map(\.noteUID) ?? PageWritingSession.noteForNewWriting(self)
            _ = save {
                let section = try actions.addSection(book: book, chapter: number, start: verse, end: verse,
                                                     height: height, noteUID: noteUID, side: side)
                try actions.write(section, strokes: strokes, height: height)
                session.writing = section.uid
            }
        case let .fold(uid, folded):
            guard let writing = actions.pageWriting(uid) else { return }
            if folded && uid == session.writing { session.writing = nil }
            _ = save { try actions.fold([writing], folded) }
        case .foldAll(let fold):
            let blocks = pageWritingBlocks()
            let uids = Set(PageWritings.toFold(blocks, fold: fold, writing: session.writing))
            let writings = actions.pageWritings(book: chapter.book, chapter: chapter.chapter).filter { uids.contains($0.uid) }
            guard !writings.isEmpty else { return }
            _ = save { try actions.fold(writings, fold) }
        case let .retitle(uid, title):
            guard let writing = actions.pageWriting(uid) else { return }
            _ = save { try actions.retitle(writing, title) }
        case let .resize(uid, lines):
            guard let writing = actions.pageWriting(uid), writing.kind == .room else { return }
            _ = save { try actions.resizeRoom(writing, lines: lines, lineEms: pageLineEms) }
        case .remove(let uid):
            guard let writing = actions.pageWriting(uid) else { return }
            _ = save { try actions.remove(writing) }
        case .restore(let uid):
            guard let writing = actions.pageWriting(uid), writing.removedAt != nil else { return }
            _ = save { try actions.remove(writing, restore: true) }
        case let .type(uid, text):
            guard let writing = actions.pageWriting(uid) else { return }
            session.writing = uid
            _ = save { try actions.type(writing, text) }
        case let .newTyped(verse, text, at):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let book = at?.book ?? chapter.book, number = at?.chapter ?? chapter.chapter
            let noteUID = at.map(\.noteUID) ?? PageWritingSession.noteForNewWriting(self)
            _ = save {
                let section = try actions.addSection(book: book, chapter: number, start: verse, end: verse, text: text,
                                                     height: 0, noteUID: noteUID)
                session.writing = section.uid
            }
        }
    }
}

// MARK: First words of a folded heading, read from the ink

/// The first words of a margin section's ink, read on a worker (HandwritingReading: Vision, on this
/// device) and kept in memory by the drawing's bytes, so a folded heading shows them after its
/// count (docs/written-on-the-page.md › headings that fold). Reading never runs on the main thread
/// and never holds up drawing: a heading shows its count at once and its words when they come (the
/// label's words change, its one line's height doesn't, so nothing is laid out from them).
@MainActor
final class PageWritingWords {
    static let shared = PageWritingWords()
    private var waiting: [String: [() -> Void]] = [:]
    func known(place: String, page: String? = nil) -> String? {
        let matches = HandwritingIndex.current?.places.filter { $0.source.place == place && (page == nil || $0.source.page == page) } ?? []
        guard !matches.isEmpty else { return nil }
        return PageWritings.firstWords(matches.flatMap(\.lines).map { $0.reading.text }.joined(separator: " "))
    }
    func words(place: String, page: String? = nil, then: @escaping () -> Void = {}) -> String? {
        if let found = known(place: place, page: page) { return found }
        waiting[place, default: []].append(then)
        return nil
    }
    /// The shared index, never a second recognizer, supplies folded headings.
    func changed() {
        let callbacks = waiting; waiting = [:]
        for calls in callbacks.values { for call in calls { call() } }
    }
    func reset() { waiting = [:] }
}
