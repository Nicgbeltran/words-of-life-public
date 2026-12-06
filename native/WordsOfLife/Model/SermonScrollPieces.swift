import Foundation
import SwiftData
import Observation
import PencilKit

/// No collection and no copied writing. Every stretch is named by its immutable drop.
enum SermonScroll {
    static func leafUID(_ session: String, anchor: Anchor? = nil) -> String {
        "leaf/" + WritingRule.contentUID(anchor.map { [session, $0.resource, $0.book, String($0.chapter), String($0.start)] } ?? [session])
    }
    static func legacyPage(_ note: String, _ root: String) -> String { "sermon-page/" + WritingRule.contentUID([note, root]) }
    struct Verse: Codable, Equatable, Sendable {
        var book: String; var chapter: Int; var verse: Int?; var endChapter: Int?; var endVerse: Int?
        init(_ p: PassageRef) { book = p.book; chapter = p.chapter; verse = p.verse; endChapter = p.endChapter; endVerse = p.endVerse }
        var passage: PassageRef { PassageRef(book: book, chapter: chapter, verse: verse, endChapter: endChapter, endVerse: endVerse) }
    }
    struct Page: Equatable, Sendable {
        var uid: String; var leaf: String; var drawing: DrawingData
    }
    struct Stretch: Equatable, Sendable {
        var uid: String; var at: Date; var verse: Verse?; var removed: Bool; var pages: [Page]
    }
}

extension AppModel {
    /// He's writing on the scroll: it's on screen. A scroll tab behind another is just open, and the
    /// handwriting index and the reader's decorations go on (HandwritingIndex.paused).
    var sermonScrollInFront: Bool {
        guard let uid = sermonScrollUID ?? drawing?.sermonUID else { return false }
        return Device.isPhone || tiles.fronts.contains(TabPage.sermonScroll(uid).id)
    }
    /// A tab change must wait for the native canvas's lift and the last typed box to save.
    func canLeaveSermonScroll(to page: TabPage? = nil) -> Bool {
        guard let uid = sermonScrollUID, page != .sermonScroll(uid) else { return true }
        return flushSermonScroll?() != false
    }
    func openSermonScroll(_ sermon: SermonSession, at drop: String? = nil) {
        guard historyReturnToNow() else { return }
        guard sermon.deletedAt == nil else { problem = "Restore the sermon first"; return }
        if drawing != nil {
            sermonScrollQueued = (sermon.uid, drop)
            activeDrawing?.finishForSermonScroll += 1
            return
        }
        if sermonScrollUID != nil, flushSermonScroll?() == false { return }
        guard canReplaceEditor(then: { [weak self] in self?.openSermonScroll(sermon, at: drop) }) else { return }
        do {
            if historyIsNow { try actions.startSermonScroll(sermon) }
            enterSermon(sermon.uid)
            sermonScrollUID = sermon.uid; sermonScrollJump = drop
            // A tab where he is, on the Mac and the iPad; the iPhone's cover (RootView) shows it there.
            if !Device.isPhone { openPage(.sermonScroll(sermon.uid)) }
            changed()
        } catch { report(error) }
    }
    func openQueuedSermonScroll() {
        guard drawing == nil, let (uid, drop) = sermonScrollQueued, let sermon = actions.sermon(uid) else { return }
        sermonScrollQueued = nil; openSermonScroll(sermon, at: drop)
    }
    func doneSermonScroll() {
        guard drawing == nil else { message = "Close the drawing box first (Done)"; return }
        guard flushSermonScroll?() != false, drainPageWritingChecked(), let uid = sermonScrollUID else { return }
        // This sermon's leaves, asked of the store by its uid: not every leaf of the study read to find them (lane journal).
        let leaves = WritingLeaves.resolved(actions.fetch(WritingLeaf.self, #Predicate { $0.sessionUID == uid }))
        foldedLeaves.formUnion(leaves.map(\.uid))
        if Self.keepsViewSettings { defaults.set(foldedLeaves.sorted(), forKey: "foldedLeaves") }
        let main = actions.sermon(uid)?.mainPassage
        sermonScrollUID = nil; flushSermonScroll = nil
        markSermonEnded(uid); closeSermon()
        takeOffComparedTranslation(of: uid)
        if !Device.isPhone { tiles.close(TabPage.sermonScroll(uid).id); saveTabs() }
        if let main { show(main) } else { showBible() }
        writingRevision += 1
    }
    func sermonScrollGo(_ text: String, sermon: SermonSession) -> CaptureGo {
        guard flushSermonScroll?() != false else { return .notAPassage("Finish saving the writing first") }
        let ref: PassageRef
        switch checkedPassage(text) { case .success(let p): ref = p; case .failure(let p): return .notAPassage(p.words) }
        do {
            guard let chapter = library.chapter(ref.book, ref.chapter) else { return .notAPassage("That passage is not here yet") }
            let start = ref.verse ?? 1
            let end = ref.endChapter != nil || ref.verse == nil ? chapter.verses.last?.number ?? start : ref.endVerse ?? start
            let anchor = try StudyActions.anchor(in: chapter, start: start, end: end)
            let already = sermon.mainPassage?.formatted == ref.formatted || actions.passages(of: sermon).contains { $0.label == ref.formatted }
            let drop = try actions.dropInSermon(sermon, passage: ref, anchor: anchor)
            sermonScrollJump = drop.uid; pageChanged(ink: false)
            return .went(ref, cited: !already, already: already)
        } catch { return .notAPassage(error.localizedDescription) }
    }
    /// The scroll of a sermon put in the Trash elsewhere closes; its unsaved writing waits in the
    /// recovery copy for that sermon (restored and opened again), never the next scroll.
    func closeMissingSermonScroll() {
        guard let uid = sermonScrollUID else { return }
        guard sermonScrollInput.setAside(session: uid) else { return }
        sermonScrollUID = nil; flushSermonScroll = nil
        closeSermon()
        if !Device.isPhone { tiles.close(TabPage.sermonScroll(uid).id); saveTabs() }
        showBible()
    }
    func showSermonsPage(_ sermon: SermonSession) {
        guard drawing == nil else { message = "Close the drawing box first (Done)"; return }
        guard flushSermonScroll?() != false else { return }
        sermonScrollUID = nil; flushSermonScroll = nil
        if !Device.isPhone { tiles.close(TabPage.sermonScroll(sermon.uid).id); saveTabs() }
        openSermon(sermon.uid)
    }
}

extension StudyActions {
    func sermonPieces(_ uid: String) -> [WritingPiece] {
        let lost = DrawingFiles.missingPieces(in: context)
        return StudyExport.onePerUID(acceptedLeafPieces(fetch(WritingPiece.self, #Predicate { $0.sessionUID == uid }))
            .filter { !lost.contains($0.uid) }, \.uid, \.createdAt).sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
    }
    func sermonStart(_ sermon: SermonSession) -> Date? {
        ([sermon.startedAt].compactMap { $0 } + sermonPieces(sermon.uid).map(\.createdAt)).min()
    }
    /// A queued stroke already written by any of the three writers (its ink, its lift or its
    /// kept-aside copy): a stroke recovered after a crash, under a build whose checks differ, is never
    /// written a second time another way.
    func sermonStrokeWritten(_ uid: String) -> Bool {
        if ink(uid) != nil { return true }
        let lift = "sermon-lift/" + uid, kept = "sermon-kept/" + uid
        return !fetch(WritingPiece.self, #Predicate<WritingPiece> { $0.sourceRecordUID == lift || $0.sourceRecordUID == kept }).isEmpty
    }
    @discardableResult func writeSermonInk(_ sermon: SermonSession, drop: String, anchor: Anchor, strokes: [InkStroke], uid: String = UUID().uuidString.lowercased()) throws -> ScriptureInk {
        try requireHistoryNow()
        guard sermon.deletedAt == nil else { throw Problem.message("Restore the sermon first") }
        try saveWaiting()
        if let saved = ink(uid) { return saved }
        do { return try addInk(on: anchor, strokes: strokes, uid: uid, sessionUID: sermon.uid, pageUID: drop) }
        catch { context.rollback(); throw error }
    }
    @discardableResult func writeSermonLeaf(_ sermon: SermonSession, drop: String, anchor: Anchor?, stroke: DrawingData.Stroke, uid: String = UUID().uuidString.lowercased(),
                                           leafUID: String? = nil, geometry: WritingLeaves.Geometry? = nil, replacing: [String] = []) throws -> WritingLeaf {
        try requireHistoryNow()
        guard sermon.deletedAt == nil else { throw Problem.message("Restore the sermon first") }
        try saveWaiting()
        do {
            let leaf = try sermonWritingLeaf(sermon, anchor: anchor, captured: leafUID)
            guard leaf.removedAt == nil else { throw Problem.message("Restore the leaf before writing") }
            let sourceID = "sermon-lift/" + uid
            if sermonStrokeWritten(uid) { return leaf }
            // Feed only the new stroke through N3's overflow rule; loaded objects are never re-encoded.
            let geometry = try sermonWritingGeometry(leaf, page: drop, captured: geometry)
            let space = LeafStrokeSpace(source: .init(uid: drop, geometry: geometry), reach: sermonWritingReach(leaf, page: drop, geometry: geometry))
            let prepared = try StrokeOps.prepare(.add([stroke]), on: Data(), leafSpace: space)
            // A part with no ink is skipped, but for the source page of an overflow past a tall page's
            // reach: its new height is kept (a piece with a geometry and no elements), so the
            // continuation joins where the stroke was split (lane tall-pages).
            for part in prepared.leafParts ?? [] where !part.strokes.isEmpty || (part.page == drop && part.geometry.height != geometry.height) {
                let pieceID = "sermon-lift/" + WritingRule.contentUID([uid, part.page])
                let elements = part.strokes.enumerated().map { index, stroke in WritingElement.make(stroke, kind: "stroke", id: pieceID + "/" + String(index)) }
                let replaced = replacing.isEmpty ? [:] : Dictionary(uniqueKeysWithValues: elements.map { ($0.id, replacing) })
                let piece = WritingPiece(uid: pieceID, placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                    elements: elements, replaces: replaced, sourceRecordUID: sourceID, device: device)
                piece.sessionUID = sermon.uid; piece.pageUID = part.page; piece.pageGeometryJSON = part.geometry.json
                context.insert(piece)
            }
            try saveHistory(); return leaf
        } catch { context.rollback(); throw error }
    }
    @discardableResult func writeSermonText(_ sermon: SermonSession, drop: String, anchor: Anchor?, x: Double, y: Double,
                                          text: String, uid: String, leafUID: String? = nil, geometry: WritingLeaves.Geometry? = nil) throws -> WritingLeaf {
        try requireHistoryNow()
        try saveWaiting()
        do {
            let leaf = try sermonWritingLeaf(sermon, anchor: anchor, captured: leafUID)
            guard leaf.removedAt == nil else { throw Problem.message("Restore this leaf before writing") }
            let sourceID = "sermon-text/" + uid
            if writingPieces(place: leaf.uid).contains(where: { $0.sourceRecordUID == sourceID }) { return leaf }
            let geometry = try sermonWritingGeometry(leaf, page: drop, captured: geometry)
            let source = geometry.drawing
            guard x.isFinite, y.isFinite, x >= 0, x < Double(source.width), y >= 0, y < LeafContinuation.limit * Double(DrawingFormat.maxStrokes) else {
                throw Problem.message("This text is outside the page")
            }
            let box = DrawingData.Text(x: x, y: y, width: min(700, Double(source.width) - x), size: 20, color: "ink", text: text)
            // The page's own band ends at its reach (6000 unless he has grown it past that).
            let reach = sermonWritingReach(leaf, page: drop, geometry: geometry)
            let parts = try LeafContinuation.textParts(box, reach: reach)
            let id = UUID(uuidString: uid) ?? UUID()
            // Words that overflow a tall page's reach: the page is kept as tall as that reach in this
            // save, so the new page joins where the words were split; with a geometry-only piece
            // when none of the words stay on it (lane tall-pages).
            let overflowed = parts.contains { $0.index > 0 }
            let sourceGeometry = overflowed ? LeafContinuation.grown(geometry, reach: reach) : geometry
            if overflowed, sourceGeometry.height != geometry.height, !parts.contains(where: { $0.index == 0 }) {
                let piece = WritingPiece(uid: sourceID + "/page", placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                    elements: [], sourceRecordUID: sourceID, device: device)
                piece.sessionUID = sermon.uid; piece.pageUID = drop; piece.pageGeometryJSON = sourceGeometry.json; context.insert(piece)
            }
            for (index, part) in parts.enumerated() {
                let (page, g) = LeafContinuation.page(source: drop, geometry: sourceGeometry, index: part.index, id: id)
                let fitted = WritingLeaves.drawing([WritingElement.make(part.text, kind: "text")], original: g.drawing)
                let checked = try DrawingFormat.checked(fitted)
                let pieceID = sourceID + "/" + String(index)
                let piece = WritingPiece(uid: pieceID, placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                    elements: checked.texts.map { WritingElement.make($0, kind: "text", id: pieceID) }, sourceRecordUID: sourceID, device: device)
                piece.sessionUID = sermon.uid; piece.pageUID = page
                piece.pageGeometryJSON = WritingLeaves.Geometry(checked, continuationOf: g.continuationOf).json; context.insert(piece)
            }
            try saveHistory(); return leaf
        } catch { context.rollback(); throw error }
    }
    /// The projected verse can change independently of a displayed page's immutable owner.
    /// A captured existing owner never falls back to a newly derived leaf during sync/retry.
    private func sermonWritingLeaf(_ sermon: SermonSession, anchor: Anchor?, captured: String?) throws -> WritingLeaf {
        guard sermon.deletedAt == nil else { throw Problem.message("Restore the sermon first") }
        if let captured {
            guard let leaf = leaf(captured) else { throw Problem.message("This page's leaf has not arrived. Its writing is kept for Retry.") }
            guard leaf.sessionUID == sermon.uid, leaf.kind == "sermon" else { throw Problem.message("This page belongs to another place") }
            return leaf
        }
        return try sermonLeaf(sermon, anchor: anchor, saving: false)
    }
    /// Where a sermon page's own band ends for the overflow rule (`LeafContinuation.reach`), from its
    /// geometry as the write takes it and whether some page of the leaf continues it.
    private func sermonWritingReach(_ leaf: WritingLeaf, page: String, geometry: WritingLeaves.Geometry) -> Double {
        LeafContinuation.reach(height: geometry.height, continues: leafPageGeometries(leaf).values.contains { $0.continuationOf == page })
    }
    private func sermonWritingGeometry(_ leaf: WritingLeaf, page: String, captured: WritingLeaves.Geometry?) throws -> WritingLeaves.Geometry {
        guard !unsupportedLeafPages(leaf).contains(page), captured?.checked != false else {
            throw Problem.message(WritingLeaves.newerPageMessage)
        }
        let stored = leafPageGeometries(leaf)[page]
        let current = leafPages(leaf).first { $0.0 == page }?.1
        var geometry = captured ?? current.map { WritingLeaves.Geometry($0, continuationOf: stored?.continuationOf) }
            ?? stored ?? WritingLeaves.Geometry(DrawingData(height: 100, paper: "plain", strokes: []))
        // Coordinates were already converted in the captured space. Retain any later growth
        // without resizing/re-encoding loaded strokes or shrinking another box's saved page.
        if let latest = current.map({ WritingLeaves.Geometry($0) }) ?? stored {
            geometry.width = max(geometry.width, latest.width)
            geometry.height = max(geometry.height, latest.height)
            geometry.paper = latest.paper
        }
        geometry.continuationOf = captured?.continuationOf ?? stored?.continuationOf
        return geometry
    }

    /// A stroke its place can't keep (`SermonScrollKeep.problem`) is written whole on a page of its
    /// own in the same leaf and stretch, moved only as far as it must be to fit, with a line saying
    /// so: never clamped where it was written, retried for ever or dropped (review round 6).
    /// `leafAnchor`: the verse's whole anchor for a words stroke (the leaf gap writing would make),
    /// never the word's.
    @discardableResult func writeSermonKeptAside(_ sermon: SermonSession, stroke s: SermonScrollStroke, leafAnchor: Anchor? = nil) throws -> WritingLeaf {
        try requireHistoryNow()
        guard sermon.deletedAt == nil else { throw Problem.message("Restore the sermon first") }
        try saveWaiting()
        do {
            let leaf = try sermonWritingLeaf(sermon, anchor: leafAnchor ?? s.anchor, captured: s.leafUID)
            guard leaf.removedAt == nil else { throw Problem.message("Restore the leaf before writing") }
            let sourceID = "sermon-kept/" + s.uid
            let present = writingPieces(place: leaf.uid)
            if sermonStrokeWritten(s.uid) { return leaf }
            let shown = Set(leafElements(leaf).map(\.id))
            var kept = SermonScrollKeep.placed(s)
            let page = SermonScrollKeep.page(writtenOn: s.page, width: kept.width, reasons: kept.reasons)
            // Strokes kept together keep their order: each goes below what the page already shows
            // (live elements), never over an earlier one (review round 9).
            let shownBelow = leafElements(leaf, page: page).compactMap { WritingLeaves.bounds($0)?.maxY }.max()
            if let lowest = shownBelow {
                let f = Double(kept.width) / 1000
                kept = SermonScrollKeep.placed(s, top: max(SermonScrollKeep.band * f, Double(lowest) + SermonScrollKeep.spacing * f))
            }
            let geometry = WritingLeaves.Geometry(DrawingData(width: kept.width, height: 100, paper: "plain", strokes: []))
            let parts = try StrokeOps.paginateLeaf([kept.stroke], space: LeafStrokeSpace(source: .init(uid: page, geometry: geometry)),
                                                   id: UUID(uuidString: String(s.uid.prefix(36))) ?? UUID())
            for part in parts where !part.strokes.isEmpty {
                let pieceID = sourceID + "/" + WritingRule.contentUID([part.page])
                let elements = part.strokes.enumerated().map { index, stroke in WritingElement.make(stroke, kind: "stroke", id: pieceID + "/" + String(index)) }
                let piece = WritingPiece(uid: pieceID, placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                    elements: elements, sourceRecordUID: sourceID, device: device)
                piece.sessionUID = sermon.uid; piece.pageUID = part.page; piece.pageGeometryJSON = part.geometry.json
                context.insert(piece)
            }
            // One line per kept-aside page, the same uid on every device.
            // Whether the page shows its line is read from live pieces: Undo may have taken it.
            let baseLine = "sermon-kept-line/" + WritingRule.contentUID([leaf.uid, page])
            let lines = present.filter { $0.uid == baseLine || $0.uid.hasPrefix(baseLine + "/") }
            let lineID = lines.isEmpty ? baseLine : baseLine + "/" + s.uid
            if !lines.flatMap(\.elementList).contains(where: { shown.contains($0.id) }) {
                let f = Double(kept.width) / 1000
                let box = DrawingData.Text(x: 0, y: 6 * f, width: min(Double(kept.width), 940 * f), size: 15 * f, color: "#6b7280",
                                           text: SermonScrollKeep.line(kept.reasons))
                let checked = try DrawingFormat.checked(WritingLeaves.drawing([WritingElement.make(box, kind: "text")], original: geometry.drawing))
                let piece = WritingPiece(uid: lineID, placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                    elements: checked.texts.map { WritingElement.make($0, kind: "text", id: lineID) }, sourceRecordUID: lineID, device: device)
                piece.sessionUID = sermon.uid; piece.pageUID = page; piece.pageGeometryJSON = WritingLeaves.Geometry(checked).json
                context.insert(piece)
            }
            try saveHistory(); return leaf
        } catch { context.rollback(); throw error }
    }

    /// A sermon with nothing in it, begun longer ago than the start's slack, begun again now (the Sermon
    /// button reusing today's untouched sermon). Returns whether it saved.
    @discardableResult func restartUntouchedSermon(_ sermon: SermonSession, at: Date = .now) throws -> Bool {
        try requireHistoryNow()
        // Waiting work saved first, so a failed save's rollback takes back only this start (lane 6's review).
        try saveWaiting()
        guard sermon.deletedAt == nil, let started = sermon.startedAt, started < at.addingTimeInterval(-Self.listeningStartSlack),
              items(in: sermon).isEmpty, sermonPieces(sermon.uid).isEmpty else { return false }
        sermon.startedAt = at
        do { try saveHistory() } catch { context.rollback(); throw error }
        return true
    }

    func startSermonScroll(_ sermon: SermonSession, at: Date = .now) throws {
        try requireHistoryNow()
        guard sermon.deletedAt == nil else { throw Problem.message("Restore the sermon first") }
        try saveWaiting()
        guard sermon.startedAt == nil else { return }
        sermon.startedAt = at
        do { try saveHistory() } catch { context.rollback(); throw error }
    }
    /// No fabricated verse before a passage has been given. This leaf is still in the scroll.
    func unplacedSermonAnchor(_ sermon: SermonSession) -> Anchor {
        // A journal day stands on no chapter (lane journal), whatever its record's passage fields hold: a
        // day's page is his own, and a main passage is what puts a sermon's page on the Bible.
        if let ref = sermon.mainPassage, !sermon.isJournalDay {
            let resource = StudyBible.id, book = ref.book, chapter = ref.chapter
            if let source = fetch(SourceChapter.self, #Predicate { $0.resource == resource && $0.book == book && $0.chapter == chapter }).first,
               let parsed = try? ScriptureParser.parse(source.original),
               let text = parsed.verses.first(where: { $0.number == (ref.verse ?? 1) }) {
                return Anchor(book: ref.book, chapter: ref.chapter, start: text.number, end: text.number,
                    sourceHash: source.sha256, quote: text.text, startOffset: 0, endOffset: text.text.utf16Length)
            }
            return Anchor(book: ref.book, chapter: ref.chapter, start: ref.verse ?? 1, end: ref.verse ?? 1,
                sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        }
        return Anchor(book: "", chapter: 0, start: 0, end: 0, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
    }
    @discardableResult func sermonLeaf(_ sermon: SermonSession, anchor: Anchor? = nil, saving: Bool = true, includingRemoved: Bool = false) throws -> WritingLeaf {
        try requireHistoryNow()
        guard sermon.deletedAt == nil || includingRemoved else { throw Problem.message("Restore the sermon first") }
        if saving { try saveWaiting() }
        let uid = SermonScroll.leafUID(sermon.uid, anchor: anchor)
        if let existing = leaf(uid) { return existing }
        let leaf = WritingLeaf(uid: uid, anchor: anchor ?? unplacedSermonAnchor(sermon), title: sermon.displayTitle,
            at: sermonStart(sermon) ?? sermon.createdAt, device: device)
        leaf.kind = "sermon"; leaf.sessionUID = sermon.uid
        context.insert(leaf); keepHistoryField(leaf.uid, historyField(leaf), at: leaf.createdAt)
        if saving { do { try saveHistory() } catch { context.rollback(); throw error } }
        return leaf
    }
    func placeUnplacedSermonLeaf(_ sermon: SermonSession) throws {
        try requireHistoryNow()
        // A journal day's leaf is never moved onto a chapter (lane journal).
        guard !sermon.isJournalDay else { return }
        guard let leaf = leaf(SermonScroll.leafUID(sermon.uid)) else { return }
        let a = unplacedSermonAnchor(sermon)
        keepHistoryField(leaf.uid, historyField(leaf), baseline: true)
        leaf.book = a.book; leaf.chapter = a.chapter; leaf.afterVerse = a.start
        leaf.sourceHash = a.sourceHash; leaf.quote = a.quote; leaf.contextBefore = a.contextBefore; leaf.contextAfter = a.contextAfter
        leaf.updatedAt = .now; keepHistoryField(leaf.uid, historyField(leaf))
    }
    @discardableResult func dropInSermon(_ sermon: SermonSession, passage: PassageRef, anchor: Anchor) throws -> WritingPiece {
        try requireHistoryNow()
        guard sermon.deletedAt == nil, anchor.resource == StudyBible.id, anchor.book == passage.book,
              anchor.chapter == passage.chapter else { throw Problem.message("Choose a Bible passage in this sermon") }
        try saveWaiting()
        do {
            // Citation deduplication is independent of the occurrence printed on the scroll.
            if sermon.mainPassage?.formatted != passage.formatted { _ = try cite(passage, in: sermon) }
            let piece = WritingPiece(placeKind: "scroll", placeUID: sermon.uid, anchor: anchor, space: "word-em",
                elements: [.make(SermonScroll.Verse(passage), kind: "verse")], device: device)
            piece.sessionUID = sermon.uid
            context.insert(piece); try saveHistory()
            return piece
        } catch { context.rollback(); throw error }
    }
    func removeSermonDrop(_ drop: WritingPiece) throws {
        try requireHistoryNow()
        guard drop.placeKind == "scroll", drop.sessionUID == drop.placeUID else { throw Problem.message("Give a sermon drop") }
        _ = try removeElements(drop.elementList.map(\.id), place: drop.placeUID)
    }
    /// The canonical leaf/page destination for a legacy note, used only on handwriting paths.
    func handwritingLeafUID(_ note: Note) -> String {
        SermonRecord.sermonUID(of: note.resource).map { SermonScroll.leafUID($0) } ?? WritingLeaves.noteUID(note.uid)
    }
    func handwritingPageUID(_ note: Note, root: String) -> String {
        SermonRecord.isPage(note.resource) ? SermonScroll.legacyPage(note.uid, root) : root
    }
    func sermonStretches(_ sermon: SermonSession) -> [SermonScroll.Stretch] {
        let pieces = sermonPieces(sermon.uid)
        let sessionUID = sermon.uid
        let leaves = WritingLeaves.resolved(fetch(WritingLeaf.self, #Predicate { $0.sessionUID == sessionUID }))
            .filter { $0.removedAt == nil }
        let pages = leaves.flatMap { leaf in leafPages(leaf).map { SermonScroll.Page(uid: $0.0, leaf: leaf.uid, drawing: $0.1) } }
        let parents = leaves.reduce(into: [String: String]()) { result, leaf in
            for (page, geometry) in leafPageGeometries(leaf) { if let parent = geometry.continuationOf { result[page] = parent } }
        }
        func root(_ page: String) -> String {
            var page = page, seen = Set<String>()
            // A kept-aside page belongs to the stretch of the page its stroke was written on.
            while seen.insert(page).inserted, let parent = parents[page] ?? SermonScrollKeep.writtenOn(page) { page = parent }
            return page
        }
        let changes = writingChanges(place: sermon.uid), restored = Set(changes.filter(\.isRestore).compactMap(\.undoesUID))
        let removed = Set(changes.filter { $0.isRemoval && !restored.contains($0.uid) }.flatMap(\.elementIDs))
        var output: [SermonScroll.Stretch] = []
        let drops = pieces.filter { $0.placeKind == "scroll" && $0.placeUID == sermon.uid }
        let dropIDs = Set(drops.map(\.uid))
        let initial = pages.filter { !dropIDs.contains(root($0.uid)) }
        if !initial.isEmpty {
            output.append(.init(uid: "start", at: pieces.filter { $0.placeKind != "scroll" }.map(\.createdAt).min() ?? sermon.createdAt,
                verse: nil, removed: false, pages: initial))
        }
        for drop in drops {
            guard let element = drop.elementList.first(where: { $0.kind == "verse" }), let verse = element.value(SermonScroll.Verse.self) else { continue }
            output.append(.init(uid: drop.uid, at: drop.createdAt, verse: verse, removed: removed.contains(element.id),
                pages: pages.filter { root($0.uid) == drop.uid }))
        }
        return output.sorted { ($0.at, $0.uid) < ($1.at, $1.uid) }
    }
    /// Placement is a projection: CloudKit may deliver the main passage before or after the leaf.
    /// Reading never repairs the study or writes while viewing history.
    func sermonLeafAnchor(_ leaf: WritingLeaf) -> Anchor {
        // A journal day's leaf stands on no chapter (lane journal), without its record being read: not at a
        // passage its record was given, and not where an older build may have kept its row.
        if JournalDays.isJournal(leaf.sessionUID) { return Self.onNoChapter }
        guard let uid = leaf.sessionUID, leaf.uid == SermonScroll.leafUID(uid), let sermon = sermon(uid) else { return leaf.anchor }
        return unplacedSermonAnchor(sermon)
    }
    /// The place of a leaf that stands on no chapter: a sermon's with no main passage yet, and every journal day's.
    static let onNoChapter = Anchor(book: "", chapter: 0, start: 0, end: 0, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
    /// Where a sermon leaf's mark goes on the Bible page: `sermonLeafAnchor`'s book, chapter and verse,
    /// without its quote. A sermon's own leaf stands at its main passage, whose verse (or 1) is the
    /// start either way `unplacedSermonAnchor` reads it; the chapter's source fetched and parsed for each
    /// piece was most of the sermon box's open (lane speed-audit-6).
    func sermonLeafMarkPlace(_ leaf: WritingLeaf, sermon find: (String) -> SermonSession?) -> Anchor {
        // A journal day marks no chapter (lane journal).
        if JournalDays.isJournal(leaf.sessionUID) { return Self.onNoChapter }
        guard let uid = leaf.sessionUID, leaf.uid == SermonScroll.leafUID(uid), let sermon = find(uid) else { return leaf.anchor }
        guard let ref = sermon.mainPassage else {
            return Anchor(book: "", chapter: 0, start: 0, end: 0, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        }
        let verse = ref.verse ?? 1
        return Anchor(book: ref.book, chapter: ref.chapter, start: verse, end: verse, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
    }
    /// The sermon marks on a chapter. Who could put one there is asked of the rows first (lane launch-speed):
    /// a chapter no sermon stands on reads none of the study's writing for its marks. Before it, every chapter's
    /// first layout built the study-wide reading (the index, every piece and change, the rule) to learn that
    /// 1,180 of his 1,189 chapters have none: `marks` was 3.8 s or more of an iPad launch.
    func sermonMarkBlocks(book: String, chapter: Int, length: (SermonSession) -> Double? = { _ in nil }) -> [PageWritings.Block] {
        guard sermonMarkCandidates(book: book, chapter: chapter) else { return [] }
        return sermonMarkBlocksOfTheStudy(book: book, chapter: chapter, length: length)
    }
    /// Whether anything could stand a sermon mark on the chapter: never false for a chapter
    /// `sermonMarkBlocksOfTheStudy` marks. Its loop makes a block only for a sermon's piece whose place is the
    /// chapter, and a piece's place is its leaf's when a row of that leaf is here (the leaf's sermon's main
    /// passage for a sermon's own leaf, the leaf's own anchor otherwise) and its own book and chapter when it
    /// is on no leaf or its leaf's row isn't here. So: any sermon piece anchored in the chapter, or any row of
    /// any leaf (a sermon's or not, every copy of one uid, removed or not) whose place could be the chapter,
    /// with any copy of its sermon's row. Read from the context as it is, unsaved rows included; a read that
    /// fails says yes. Nothing is kept: asked again at each call, a few small fetches.
    ///
    /// Each of them asked of the store by the chapter (lane journal): the pieces anchored in it, the leaves
    /// kept at it, the sermons whose main passage is in it and those sermons' own leaves. It read every leaf
    /// and every sermon record of the study at each turn of the page, which a journal day a day would have
    /// made thousands of rows a turn. And never a journal day's rows: a day marks no chapter
    /// (`sermonLeafMarkPlace`, and the loop itself), so none of its pieces, its leaf or its record can.
    func sermonMarkCandidates(book: String, chapter: Int) -> Bool {
        ReaderWork.count("sermonMarkCandidatesAsked")
        do {
            #if DEBUG
            if Self.failMarkReads { throw Problem.message("The test's read failed") }
            #endif
            // The rows themselves, not a count: a fetch answers with what is inserted and not yet saved.
            // A journal day's own are left out by the store; a piece has a session here, so the test of its
            // uid is asked only of a uid that is there.
            let prefix = JournalDays.prefix
            var pieces = FetchDescriptor<WritingPiece>(predicate: #Predicate {
                $0.sessionUID != nil && $0.book == book && $0.chapter == chapter && !($0.sessionUID.flatMap { $0.starts(with: prefix) } == true)
            })
            pieces.fetchLimit = 1
            if try !context.fetch(pieces).isEmpty { return true }
            // Rows not yet saved, and saved rows edited and not yet saved, as they are now, whatever the
            // store answers for them: a leaf just moved, a sermon whose passage was just changed.
            let pending: [any PersistentModel] = context.hasChanges ? context.insertedModelsArray + context.changedModelsArray : []
            // Any leaf kept at the chapter, but a journal day's (few rows: the chapter's own leaves).
            var kept = try context.fetch(FetchDescriptor<WritingLeaf>(predicate: #Predicate { $0.book == book && $0.chapter == chapter }))
            for model in pending { if let leaf = model as? WritingLeaf, leaf.book == book, leaf.chapter == chapter { kept.append(leaf) } }
            #if DEBUG
            Self.markRowsRead += kept.count
            #endif
            if kept.contains(where: { !JournalDays.isJournal($0.sessionUID) }) { return true }
            // A sermon's own leaf stands at its sermon's main passage, wherever its row is kept: the sermons
            // (any copy) whose main passage is in the chapter, and a row of their own leaves. None has a main
            // passage with no book, so there is nothing to ask for one.
            guard !book.isEmpty else { return false }
            var here = try context.fetch(FetchDescriptor<SermonSession>(predicate: #Predicate { $0.passageBook == book && $0.passageChapter == chapter }))
            for model in pending { if let record = model as? SermonSession, record.passageBook == book, record.passageChapter == chapter { here.append(record) } }
            #if DEBUG
            Self.markRowsRead += here.count
            #endif
            let sermons = Set(here.filter { !$0.isJournalDay }.map(\.uid))
            guard !sermons.isEmpty else { return false }
            let own = sermons.map { SermonScroll.leafUID($0) }
            let leaves = try context.fetch(FetchDescriptor<WritingLeaf>(predicate: #Predicate { own.contains($0.uid) }))
            #if DEBUG
            Self.markRowsRead += leaves.count
            #endif
            return leaves.contains { leaf in
                guard let uid = leaf.sessionUID, leaf.uid == SermonScroll.leafUID(uid) else { return false }
                return sermons.contains(uid)
            }
        } catch { return true }
    }
    #if DEBUG
    /// Tests: the candidates' read fails.
    nonisolated(unsafe) static var failMarkReads = false
    /// Tests: how many leaf and sermon rows the candidates' reads have brought back (lane journal: none of a
    /// journal day's, and a handful for a chapter however many leaves and sermons the study holds).
    nonisolated(unsafe) static var markRowsRead = 0
    #endif
    /// The sermon pieces with a stroke shown, and every accepted piece they were chosen from: the rule's walk
    /// over the study's writing, the same for every chapter. Kept with the leaf cache, and built in the last
    /// of the steps after the first frame (`readWritingInSteps`), so his first turn to a chapter a sermon
    /// could mark finds it kept, as every launch's first layout once left it.
    func sermonShownPieces() -> (shown: Set<String>, all: [WritingPiece]) {
        // Kept with the leaf cache (dropped as it is): the shown rule over every piece is the page
        // layout's dearest read, and it ran at each layout after a save (lane speed-audit-4).
        let cache = LeafMigrationCache.of(context), cacheable = !context.hasChanges
        let visible: Set<String>, all: [WritingPiece]
        if cacheable, let known = cache.sermonVisible { visible = known; all = acceptedLeafReading().pieces } else {
            ReaderWork.count("sermonVisibleComputed")
            // The rule's study-wide inputs, kept with the reading (lane speed-audit-11); its rows are the reading.
            let sources = acceptedLeafRuleSources(); all = sources.rows
            visible = LaunchPhases.span(.walk) {
                Set(WritingRule.shown(pieces: sources.pieces { WritingRule.drawable($0) && sermonPieceVisible($0) }, sources: sources).map(\.id))
            }
            if cacheable { cache.sermonVisible = visible; cache.sermonVisiblePieces = nil }
        }
        // The sermon pieces with a stroke shown, kept with the set (each piece's elements decoded once
        // per life of the cache, not at every layout; lane speed-audit-6).
        let shownPieces: Set<String>
        if cacheable, let known = cache.sermonVisiblePieces { shownPieces = known } else {
            ReaderWork.count("sermonShownPiecesComputed")
            shownPieces = LaunchPhases.span(.walk) {
                Set(all.filter { $0.sessionUID != nil && $0.placeKind != "scroll" && $0.elementList.contains(where: { visible.contains($0.id) }) }.map(\.uid))
            }
            if cacheable { cache.sermonVisiblePieces = shownPieces }
        }
        return (shownPieces, all)
    }
    /// The marks worked out from the study's writing, whatever the chapter: what `sermonMarkBlocks` returns
    /// once something could mark it.
    func sermonMarkBlocksOfTheStudy(book: String, chapter: Int, length: (SermonSession) -> Double? = { _ in nil }) -> [PageWritings.Block] {
        let (shownPieces, all) = sermonShownPieces()
        // Each sermon and leaf looked up once for the chapter, not once per piece (lane speed-audit-6).
        var sermonsSeen: [String: SermonSession?] = [:], leavesSeen: [String: WritingLeaf?] = [:]
        func sermonOnce(_ uid: String) -> SermonSession? {
            if let known = sermonsSeen[uid] { return known }
            let found = sermon(uid); sermonsSeen[uid] = .some(found); return found
        }
        func leafOnce(_ uid: String) -> WritingLeaf? {
            if let known = leavesSeen[uid] { return known }
            let found = self.leaf(uid); leavesSeen[uid] = .some(found); return found
        }
        var made: [String: PageWritings.Block] = [:], moments: [String: ListeningStretchMoments] = [:]
        for piece in all where shownPieces.contains(piece.uid) {
            // A journal day marks no chapter (lane journal); its record is not read to learn that.
            guard let uid = piece.sessionUID, !JournalDays.isJournal(uid), let sermon = sermonOnce(uid), sermon.deletedAt == nil else { continue }
            let leaf = piece.placeKind == "leaf" ? leafOnce(piece.placeUID) : nil
            guard leaf?.removedAt == nil else { continue }
            let a = leaf.map { sermonLeafMarkPlace($0, sermon: sermonOnce) } ?? Anchor(resource: piece.resource, book: piece.book, chapter: piece.chapter, start: piece.start, end: piece.end, sourceHash: piece.sourceHash, quote: piece.quote, startOffset: piece.startOffset, endOffset: piece.endOffset)
            guard a.resource == StudyBible.id, a.book == book, a.chapter == chapter, a.start > 0 else { continue }
            let page = piece.pageUID ?? "start"
            let id = "sermon-mark/" + WritingRule.contentUID([uid, book, String(chapter), String(a.start), page])
            made[id] = PageWritings.Block(uid: id, place: .room, start: a.start, end: a.start,
                title: SermonRecord.dayLabel(sermon.heldOn) ?? sermon.displayTitle, height: 0, order: -1,
                sermonUID: uid, sermonPageUID: page)
            let moment = moments[uid] ?? listeningStretches(sermon, length: length(sermon))
            moments[uid] = moment
            made[id]?.listenSeconds = moment.moment(page: page)
        }
        return made.values.sorted { ($0.start, $0.title, $0.uid) < ($1.start, $1.title, $1.uid) }
    }
    func sermonPieceVisible(_ piece: WritingPiece) -> Bool {
        guard piece.sessionUID != nil, let uid = piece.noteUID else { return true }
        guard let note = note(uid) else { return false }; return note.deletedAt == nil
    }
    func handwritingContributors(_ leaf: WritingLeaf, includingDeleted: Bool = false) -> [Note] {
        if let session = leaf.sessionUID.flatMap(sermon), leaf.uid == SermonScroll.leafUID(session.uid) {
            return items(in: session, trashed: includingDeleted, among: noteRowsKept()).filter(\.isPage).sorted { ($0.entry?.position ?? 0, $0.note.createdAt, $0.note.uid) < ($1.entry?.position ?? 0, $1.note.createdAt, $1.note.uid) }.map(\.note)
        }
        return leaf.noteUID.flatMap(note).map { [$0] } ?? []
    }
    func handwritingPages(_ note: Note) -> [(String, DrawingData)] {
        guard let leaf = leaf(handwritingLeafUID(note)), leaf.removedAt == nil, note.deletedAt == nil else { return [] }
        let pages = leafPages(leaf)
        guard SermonRecord.isPage(note.resource) else { return pages }
        let aliases = leafMoveSnapshot(note.uid)?.roots ?? LeafMigrationCache.of(context).replays[note.uid]?.roots ?? [:]
        let roots = Set(aliases.values.map { handwritingPageUID(note, root: $0) })
        let parents = leafPageGeometries(leaf).compactMapValues(\.continuationOf)
        return pages.filter { page, _ in
            var root = page, seen = Set<String>()
            // A stroke kept aside from this page (kept/<hash>/<page>) is part of its note too.
            while seen.insert(root).inserted, let parent = parents[root] ?? SermonScrollKeep.writtenOn(root) { root = parent }
            return roots.contains(root)
        }
    }
}

extension ScriptureInkState {
    /// The scroll's Pen: the one pen, whatever the Bible's bar has in hand, with this colour and thickness.
    var scrollPen: InkPen { var state = self; state.pen = .ball; return state.inkPen }
}

extension StudyActions {
    /// What a note's words depend on besides its body, by count: writing added or taken off, notes in
    /// the Trash, leaves removed, and a leaf or a drawing that has arrived. Cheap: no row is read.
    func writingSignature() -> [Int] {
        [(try? context.fetchCount(FetchDescriptor<WritingPiece>(predicate: #Predicate<WritingPiece> {
            // A sermon's own writing is in no note's words, unless it's a note's page moved in (`sermon-page/…`).
            $0.sessionUID == nil || $0.pageUID.flatMap { $0.starts(with: "sermon-page/") } == true
         }))) ?? -1, (try? context.fetchCount(FetchDescriptor<WritingChange>())) ?? -1,
         (try? context.fetchCount(FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt != nil }))) ?? -1,
         (try? context.fetchCount(FetchDescriptor<WritingLeaf>(predicate: #Predicate { $0.removedAt != nil }))) ?? -1,
         (try? context.fetchCount(FetchDescriptor<WritingLeaf>())) ?? -1, (try? context.fetchCount(FetchDescriptor<Drawing>())) ?? -1]
    }
    /// Takes back one highlight change by its uid (the scroll's Undo).
    func undoHighlightAction(_ uid: String) throws {
        guard let action = fetch(HighlightAction.self, #Predicate { $0.uid == uid }).first else { return }
        try undo(action)
    }
}

/// Captured BEFORE conversion/waits: changing the passage or opening another window cannot retarget it.
struct SermonScrollStroke: Codable, Sendable {
    var uid: String = UUID().uuidString.lowercased()
    var session: String; var page: String; var anchor: Anchor?; var words: Bool
    var stroke: DrawingData.Stroke
    var leafUID: String? = nil
    var geometry: WritingLeaves.Geometry? = nil
    var erasing = false
    /// The element a lasso move puts this stroke in place of: erased on another device, the moved
    /// copy goes too (`WritingRule.shown`).
    var replacing: [String]? = nil
}
struct SermonScrollText: Codable, Sendable {
    var uid: String = UUID().uuidString.lowercased()
    var session: String; var page: String; var anchor: Anchor?; var x: Double; var y: Double; var text: String
    var leafUID: String? = nil
    var geometry: WritingLeaves.Geometry? = nil
}

/// What a queued stroke's place can keep. The checks are the ones its write runs (StrokeOps'
/// leaf pagination and DrawingFormat, ScriptureInks.checked), so a stroke that passes them is
/// only ever waiting (its sermon or leaf still arriving), and one that fails them is kept aside.
enum SermonScrollKeep {
    enum Reason: String, CaseIterable, Sendable { case moved, finer, thickened, wider, smaller }
    /// Room above the kept stroke for its line, in the page's units at 1000 wide.
    static let band = 60.0
    /// Room between strokes kept on one page, in units at 1000 wide.
    static let spacing = 24.0

    static func problem(_ s: SermonScrollStroke) -> String? {
        do {
            if s.words, s.anchor != nil {
                _ = try ScriptureInks.checked([InkStroke(color: s.stroke.color, width: s.stroke.size, points: s.stroke.points,
                                                         tool: s.stroke.tool, dash: s.stroke.dash)])
            } else {
                let geometry = s.geometry.flatMap { $0.checked ? $0 : nil } ?? WritingLeaves.Geometry(DrawingData(height: 100, paper: "plain", strokes: []))
                var stroke = s.stroke; stroke.points = StrokeOps.thinned(stroke.points)
                _ = try StrokeOps.paginateLeaf([stroke], space: LeafStrokeSpace(source: .init(uid: s.page, geometry: geometry)), id: UUID())
            }
            return nil
        } catch { return error.localizedDescription }
    }

    /// The page a kept-aside stroke goes on: one per page written on, width and reasons, so strokes
    /// kept for the same reason share a page, one below another in the order they were kept.
    static func page(writtenOn: String, width: Int, reasons: [Reason]) -> String {
        "kept/" + WritingRule.contentUID([writtenOn, String(width)] + reasons.map(\.rawValue)) + "/" + writtenOn
    }
    static func writtenOn(_ page: String) -> String? {
        guard page.hasPrefix("kept/") else { return nil }
        let rest = page.dropFirst(5)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let from = String(rest[rest.index(after: slash)...])
        return from.isEmpty ? nil : from
    }

    /// The stroke in page units (a words stroke's ems at the format's 18-unit em), on a page wide
    /// enough to keep a fine line at its own size, moved only as far as it must be to fit below the line.
    /// `top`: where its top goes (the page's units); just below the line when nil.
    static func placed(_ s: SermonScrollStroke, top wanted: Double? = nil) -> (stroke: DrawingData.Stroke, width: Int, reasons: [Reason]) {
        var stroke = s.stroke, reasons = Set<Reason>()
        let unit = s.words && s.anchor != nil ? ScriptureInks.unitsEm : 1
        stroke.points = stroke.points.filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }
            .map { p in [p[0] * unit, p[1] * unit, p.count > 2 && p[2].isFinite ? min(1, max(0, p[2])) : 0.5] }
        var size = stroke.size.isFinite && stroke.size > 0 ? stroke.size * unit : 1
        var width = 1000
        if size < 1 {
            // A wider page has more units to the point, so the same line is a size the format keeps.
            width = min(DrawingFormat.maxWidth, Int((1000 / size).rounded(.up)))
            reasons.insert(.finer)
        }
        let f = Double(width) / 1000
        stroke.points = stroke.points.map { [$0[0] * f, $0[1] * f, $0[2]] }
        size *= f
        if size > 60 { size = 60; reasons.insert(.wider) } else if size < 0.999 { size = 1; reasons.remove(.finer); reasons.insert(.thickened) }
        stroke.size = max(1, size)
        if let minX = stroke.points.map({ $0[0] }).min(), let maxX = stroke.points.map({ $0[0] }).max(),
           let minY = stroke.points.map({ $0[1] }).min() {
            let room = Double(width)
            var shrink = 1.0
            if maxX - minX > room { shrink = room / (maxX - minX) * 0.999; reasons.insert(.smaller) }
            var dx = 0.0
            if minX < 0 { dx = -minX } else if minX + (maxX - minX) * shrink > room { dx = room - (maxX - minX) * shrink - minX }
            if dx != 0 || minY < 0 { reasons.insert(.moved) }
            // Its top just below the line: no mostly blank page, and no continuation page naming a
            // page with nothing on it (review round 8).
            let top = wanted ?? band * f
            stroke.points = stroke.points.map { [minX + ($0[0] - minX) * shrink + dx, top + ($0[1] - minY) * shrink, $0[2]] }
        }
        return (stroke, width, Reason.allCases.filter(reasons.contains))
    }

    static func line(_ reasons: [Reason]) -> String {
        var parts: [String] = []
        if reasons.contains(.moved) { parts.append("went past the edge of the page, so it is kept here, moved inside it") }
        if reasons.contains(.finer) { parts.append("was finer than the scroll keeps at this width, so it is kept here at its own size") }
        if reasons.contains(.thickened) { parts.append("was finer than any page keeps, so it is drawn here at the finest a page keeps") }
        if reasons.contains(.wider) { parts.append("was wider than a page keeps, so it is drawn here at the widest") }
        if reasons.contains(.smaller) { parts.append("was too wide for a page, so it is drawn smaller") }
        return "Kept aside: writing here " + (parts.isEmpty ? "could not be kept where it was written" : parts.joined(separator: "; ")) + "."
    }
}

/// Accepted PencilKit bytes plus the place/transform fixed at lift, retained across a failed
/// conversion, a detached worker, a removed view and a relaunch. No SwiftData object crosses it.
struct SermonScrollPencil: Codable, Sendable {
    var target: SermonScrollStroke
    var bytes: Data
    var originX: Double; var originY: Double; var scale: Double
}

/// The pens over the scroll: the drawing box's four (decision 138, back in decision 182).
enum SermonScrollTool: String, Sendable { case pen, highlighter, eraser, lasso }

@MainActor @Observable final class SermonScrollInput {
    weak var model: AppModel?
    var session = ""
    var tool = SermonScrollTool.pen
    var erasing: Bool {
        get { tool == .eraser }
        set { tool = newValue ? .eraser : .pen }
    }
    /// The highlighter's preset colour and thickness (the box's marker presets), kept on this device.
    var markerColor = AppModel.viewDefaults.object(forKey: "scrollMarkerColor") as? Int ?? DrawingTools.defaultMarker.color {
        didSet { AppModel.viewDefaults.set(markerColor, forKey: "scrollMarkerColor") }
    }
    var markerSize = AppModel.viewDefaults.object(forKey: "scrollMarkerSize") as? Int ?? DrawingTools.defaultMarker.size {
        didSet { AppModel.viewDefaults.set(markerSize, forKey: "scrollMarkerSize") }
    }
    /// Strokes the lasso holds, for the pens' Delete.
    var lassoed = 0
    var typing = false
    var problem: String?
    var preparing = 0
    var writing = false
    var pending: [SermonScrollStroke] = [] { didSet { checkpoint() } }
    var pencils: [SermonScrollPencil] = [] { didSet { checkpoint() } }
    var pendingText: SermonScrollText? { didSet { checkpoint() } }
    /// A highlight made (`color`) or erased (nil): `action` takes it back; with none, it's to do again.
    struct HighlightStep { var action: String?; var anchor: Anchor; var color: String? }
    /// What a step took away again (`removals`), what it brought back (`restores`, with the ids they
    /// brought back in `restored`, for Redo), and its highlights.
    struct UndoStep {
        var session: String; var removals: [(String, [String])]; var restores: [(String, String)] = []
        var restored: [(String, [String])] = []; var highlights: [HighlightStep] = []
        /// A lasso move's originals, each with the piece that took its place: Redo's removal is a move too.
        var movedBy: [String: String] = [:]
    }
    var undoSteps: [UndoStep] = [] { didSet { if !redoing, undoSteps.count > oldValue.count { redoSteps = [] } } }
    var redoSteps: [UndoStep] = []
    @ObservationIgnored private var redoing = false
    @ObservationIgnored var finishTyping: (() -> Bool)?
    @ObservationIgnored var deleteLassoed: (() -> Void)?
    /// Strokes just kept on writing pages, for the board to draw without a new layout.
    @ObservationIgnored var justKept: [SermonScrollStroke] = []
    @ObservationIgnored private var recovered = false
    @ObservationIgnored private var checkpointURL: URL?
    @ObservationIgnored private var recovering = false
    /// `texts`: typed boxes of other sermons' scrolls, waiting with their strokes in `strokes`/`pencils`.
    private struct Recovery: Codable {
        var strokes: [SermonScrollStroke]; var text: SermonScrollText?; var pencils: [SermonScrollPencil]?; var texts: [SermonScrollText]? = nil
    }
    /// Other sermons' unsaved writing from the recovery copy. It stays in the copy (each checkpoint
    /// writes it back) until that sermon's own scroll opens: a queue never loads into another
    /// sermon's scroll, where it would hold that scroll's saves and Done (review round 6).
    @ObservationIgnored private var waiting = Recovery(strokes: [], text: nil, pencils: [], texts: [])
    func recover(in folder: URL? = nil) {
        guard let model else { return }
        if !recovered {
            recovered = true
            // Recovery is scoped to the opened study and window, just as DrawingCheckpoint is.
            // Logic tests never consult or write the installed app's folder.
            guard model.keepsArchive || folder != nil else { return }
            let url = (folder ?? Store.folder).appending(path: "SermonScroll-\(model.slot).json")
            if let bytes = try? Data(contentsOf: url) {
                // A copy this build can't read is kept for one that can, never written over.
                guard let recovery = try? JSONDecoder().decode(Recovery.self, from: bytes) else { return }
                waiting = Recovery(strokes: recovery.strokes, text: nil, pencils: recovery.pencils ?? [],
                                   texts: [recovery.text].compactMap { $0 } + (recovery.texts ?? []))
            }
            checkpointURL = url
        }
        adoptWaiting()
    }
    /// The sermons with writing waiting in the recovery copy.
    var waitingSessions: [String] {
        Array(Set(waiting.strokes.map(\.session) + (waiting.pencils ?? []).map(\.target.session) + (waiting.texts ?? []).map(\.session))).sorted()
    }
    var isConverting: Bool { preparing > 0 || !pencils.isEmpty || busy }
    func hasUnsaved(session uid: String) -> Bool {
        pending.contains { $0.session == uid } || pencils.contains { $0.target.session == uid } || pendingText?.session == uid
    }
    /// Other windows' copies, when this is the first window (only a window of that number read them
    /// before). Taken into this one's before it's written, so nothing is in neither; a copy that can't
    /// be read stays as it is.
    func takeUpOtherWindows(in folder: URL? = nil) {
        guard let model, model.slot == 0, model.keepsArchive || folder != nil else { return }
        recover(in: folder)
        let dir = folder ?? Store.folder
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in names where name.hasPrefix("SermonScroll-") && name.hasSuffix(".json") && name != "SermonScroll-0.json" {
            let url = dir.appending(path: name)
            guard let bytes = try? Data(contentsOf: url), let other = try? JSONDecoder().decode(Recovery.self, from: bytes) else { continue }
            waiting.strokes += other.strokes
            waiting.pencils = (waiting.pencils ?? []) + (other.pencils ?? [])
            waiting.texts = (waiting.texts ?? []) + [other.text].compactMap { $0 } + (other.texts ?? [])
            // Only once it's in this window's copy: a copy this build can't read has no way to hold it.
            if checkpoint() { try? FileManager.default.removeItem(at: url) } else {
                waiting.strokes.removeLast(other.strokes.count)
                waiting.pencils?.removeLast((other.pencils ?? []).count)
                waiting.texts?.removeLast(([other.text].compactMap { $0 } + (other.texts ?? [])).count)
            }
        }
    }
    /// This scroll's sermon's writing from the recovery copy, if any.
    private func adoptWaiting() {
        guard checkpointURL != nil else { return }
        let strokes = waiting.strokes.filter { $0.session == session }
        let marks = (waiting.pencils ?? []).filter { $0.target.session == session }
        let text = pendingText == nil ? waiting.texts?.first { $0.session == session } : nil
        guard !strokes.isEmpty || !marks.isEmpty || text != nil else { return }
        recovering = true
        waiting.strokes.removeAll { $0.session == session }
        waiting.pencils?.removeAll { $0.target.session == session }
        if let text { waiting.texts?.removeAll { $0.uid == text.uid } }
        pending += strokes; pencils += marks; if let text { pendingText = text }
        recovering = false
        checkpoint()
        problem = "Unsaved writing recovered. Retry keeps it in its original sermon."
    }
    /// A sermon's scroll closing without saving (the sermon was put in the Trash elsewhere): its
    /// writing waits in the recovery copy for that sermon, never the next scroll opened. False while
    /// a Pencil stroke is still being converted.
    func setAside(session uid: String) -> Bool {
        guard preparing == 0 else { problem = "Keeping the Pencil stroke…"; return false }
        recovering = true
        waiting.strokes += pending.filter { $0.session == uid }; pending.removeAll { $0.session == uid }
        waiting.pencils = (waiting.pencils ?? []) + pencils.filter { $0.target.session == uid }; pencils.removeAll { $0.target.session == uid }
        if let text = pendingText, text.session == uid { waiting.texts = (waiting.texts ?? []) + [text]; pendingText = nil }
        recovering = false
        writing = false; finishTyping = nil; problem = nil
        checkpoint()
        return true
    }
    /// True once what's waiting is in the file.
    @discardableResult private func checkpoint() -> Bool {
        guard !recovering, let checkpointURL else { return false }
        do {
            let bytes = try JSONEncoder().encode(Recovery(strokes: pending + waiting.strokes, text: pendingText,
                                                          pencils: pencils + (waiting.pencils ?? []), texts: waiting.texts ?? []))
            try bytes.write(to: checkpointURL, options: .atomic)
            return true
        } catch { problem = "The recovery copy could not be kept: " + error.localizedDescription; return false }
    }
    func saveText() -> Bool {
        guard let text = pendingText, let model else { return pendingText == nil }
        if text.text.isEmpty { pendingText = nil; return true }
        do {
            guard let sermon = model.actions.sermon(text.session) else { return false }
            let leaf = try model.actions.writeSermonText(sermon, drop: text.page, anchor: text.anchor, x: text.x, y: text.y, text: text.text, uid: text.uid, leafUID: text.leafUID, geometry: text.geometry)
            let ids = model.actions.writingPieces(place: leaf.uid).filter { $0.sourceRecordUID == "sermon-text/" + text.uid }.flatMap { $0.elementList.map(\.id) }
            undoSteps.append(.init(session: text.session, removals: [(leaf.uid, ids)]))
            pendingText = nil; model.pageChanged(ink: false); return true
        } catch { problem = error.localizedDescription; return false }
    }
    var busy: Bool { writing || preparing > 0 }
    func convertPencils() {
        guard preparing == 0, let raw = pencils.first else { return }
        preparing += 1
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<PreparedStrokes, Error> in
                Result { try StrokeOps.prepare(.addPencil(PKDrawing(data: raw.bytes), origin: .zero, em: 18), on: Data()) }
            }.value
            self.preparing -= 1
            switch result {
            case .success(let prepared):
                for (index, stroke) in prepared.added.enumerated() {
                    var target = raw.target, kept = stroke
                    target.uid = raw.target.uid + "/" + String(index)
                    kept.points = stroke.points.map { point in
                        var p = point; p[0] = (p[0] - raw.originX) * raw.scale; p[1] = (p[1] - raw.originY) * raw.scale
                        if target.words { p[0] = ScriptureInks.round3(p[0]); p[1] = ScriptureInks.round3(p[1]) }; return p
                    }
                    kept.size *= raw.scale
                    if target.words { kept.size = ScriptureInks.round3(kept.size) }
                    target.stroke = kept; self.pending.append(target)
                }
                self.pencils.removeFirst(); self.convertPencils(); _ = self.flush()
            case .failure(let error): self.problem = "The stroke is kept for Retry: " + error.localizedDescription
            }
        }
    }
    func flush() -> Bool {
        if !pencils.isEmpty { convertPencils(); problem = "Keeping the Pencil stroke…"; return false }
        guard !busy else { problem = "Wait for the pen to lift"; return false }
        guard finishTyping?() != false else { return false }
        guard saveText() else { return false }
        guard let model else { return pending.isEmpty }
        while let next = pending.first {
            do {
                guard let sermon = model.actions.sermon(next.session) else { throw StudyActions.Problem.message("The sermon has not arrived") }
                try model.actions.requireHistoryNow()
                if model.actions.sermonStrokeWritten(next.uid) {
                    // Written before a crash cleared the checkpoint, perhaps another way: never twice.
                } else if SermonScrollKeep.problem(next) != nil {
                    // Its place can never keep it: retrying would hold every later stroke for good.
                    var leafAnchor = next.anchor
                    if next.words, let a = next.anchor, let chapter = model.library.chapter(a.book, a.chapter) {
                        leafAnchor = (try? StudyActions.anchor(in: chapter, start: a.start, end: a.start)) ?? a
                    }
                    let leaf = try model.actions.writeSermonKeptAside(sermon, stroke: next, leafAnchor: leafAnchor)
                    let kept = model.actions.writingPieces(place: leaf.uid).filter { $0.sourceRecordUID == "sermon-kept/" + next.uid }
                    var ids = kept.flatMap { $0.elementList.map(\.id) }
                    // Its page's line goes with it on Undo when it is the page's only stroke.
                    for page in Set(kept.compactMap(\.pageUID)) {
                        let others = model.actions.leafElements(leaf, page: page).filter { $0.kind == "stroke" && !ids.contains($0.id) }
                        if others.isEmpty {
                            let live = Set(model.actions.leafElements(leaf, page: page).map(\.id))
                            ids += model.actions.writingPieces(place: leaf.uid)
                                .filter { $0.pageUID == page && $0.uid.hasPrefix("sermon-kept-line/") }.flatMap { $0.elementList.map(\.id) }
                                .filter(live.contains)
                        }
                    }
                    undoSteps.append(.init(session: next.session, removals: [(leaf.uid, ids)]))
                    model.message = "A stroke the page couldn’t keep where it was written is kept aside below it"
                } else if next.words, let anchor = next.anchor {
                    let ink = InkStroke(color: next.stroke.color, width: next.stroke.size, points: next.stroke.points,
                        tool: next.stroke.tool, dash: next.stroke.dash)
                    let made = try model.actions.writeSermonInk(sermon, drop: next.page, anchor: anchor, strokes: [ink], uid: next.uid)
                    undoSteps.append(.init(session: next.session, removals: [(made.uid, model.actions.writingPieces(place: made.uid).flatMap { $0.elementList.map(\.id) })]))
                } else {
                    let leaf = try model.actions.writeSermonLeaf(sermon, drop: next.page, anchor: next.anchor, stroke: next.stroke, uid: next.uid,
                        leafUID: next.leafUID, geometry: next.geometry, replacing: next.replacing ?? [])
                    let kept = model.actions.writingPieces(place: leaf.uid).filter { $0.sourceRecordUID == "sermon-lift/" + next.uid }
                    undoSteps.append(.init(session: next.session, removals: [(leaf.uid, kept.flatMap { $0.elementList.map(\.id) })]))
                }
                if !next.words { justKept.append(next) }
                pending.removeFirst(); model.scrollWritten(ink: next.words, leaf: !next.words)
            } catch { problem = error.localizedDescription; return false }
        }
        problem = nil
        return true
    }
    func erase(place: String, ids: [String]) { erase([(place, ids)]) }
    /// One eraser touch is one undo step, however many places it took writing from.
    func erase(_ touch: [(place: String, ids: [String])], highlights: [HighlightStep] = []) {
        guard let model else { return }
        var restores: [(String, String)] = [], restored: [(String, [String])] = []
        for (place, ids) in touch where !ids.isEmpty {
            do {
                if let removal = try model.actions.removeElements(ids, place: place) { restores.append((place, removal.uid)); restored.append((place, ids)) }
            } catch { problem = error.localizedDescription }
        }
        guard !restores.isEmpty || !highlights.isEmpty else { return }
        undoSteps.append(.init(session: session, removals: [], restores: restores, restored: restored, highlights: highlights)); model.scrollWritten(ink: true, leaf: true)
        if !highlights.isEmpty { model.changed() }
    }
    /// The highlighter across printed words: a real highlight on them, as on the Bible's page.
    func highlight(_ anchor: Anchor, color: String, in chapter: Library.Chapter) {
        guard let model else { return }
        do {
            let action = try model.actions.highlighting(anchor, color: color, additive: true, in: chapter).action
            undoSteps.append(.init(session: session, removals: [], highlights: [.init(action: action, anchor: anchor, color: color)])); model.scrollWritten(ink: true, leaf: false); model.changed()
        } catch { problem = error.localizedDescription }
    }
    /// The lasso's put-down: the strokes at their new places first, then the old ones taken off, one
    /// Undo step. Anything already waiting is written first, so the step holds only this move. A save
    /// that fails takes back what it wrote of the move: nothing is lost and nothing stays twice.
    func move(adding: [SermonScrollStroke], removing: [(place: String, ids: [String])]) {
        guard flush(), let model else { return }
        let before = undoSteps.count
        pending += adding
        guard flush() else {
            let copies = Set(adding.map(\.uid))
            pending.removeAll { copies.contains($0.uid) }
            for step in undoSteps[before...] { for (place, ids) in step.removals { _ = try? model.actions.removeElements(ids, place: place) } }
            undoSteps.removeSubrange(before...)
            problem = "That move couldn’t be kept, so the writing stays where it was"
            return
        }
        var merged = UndoStep(session: session, removals: undoSteps[before...].flatMap(\.removals))
        do {
            // Each named as moved, by the piece that took its place: a removal by a move isn't an erasure
            // (`WritingRule.shown`), so the copy stays, and an erasure elsewhere of the original takes both.
            var movedBy: [String: String] = [:]
            defer { merged.movedBy = movedBy }
            for copy in adding {
                let source = "sermon-lift/" + copy.uid
                guard let old = copy.replacing?.first, let piece = model.actions.fetch(WritingPiece.self, #Predicate { $0.sourceRecordUID == source }).first else { continue }
                movedBy[old] = piece.uid
            }
            for (place, ids) in removing where !ids.isEmpty {
                for id in ids {
                    if let removal = try model.actions.removeElements([id], place: place, byPiece: movedBy[id]) { merged.restores.append((place, removal.uid)); merged.restored.append((place, [id])) }
                }
            }
        } catch { problem = error.localizedDescription }
        undoSteps.removeSubrange(before...); undoSteps.append(merged); model.scrollWritten(ink: true, leaf: true)
    }
    func undo() { step(from: \.undoSteps, to: \.redoSteps) }
    func redo() { step(from: \.redoSteps, to: \.undoSteps) }
    /// Takes the last step of one list back, and puts what would take that back on the other.
    private func step(from: ReferenceWritableKeyPath<SermonScrollInput, [UndoStep]>, to: ReferenceWritableKeyPath<SermonScrollInput, [UndoStep]>) {
        guard flush(), let model, let index = self[keyPath: from].lastIndex(where: { $0.session == session }) else { return }
        let step = self[keyPath: from][index]
        do {
            try model.actions.requireHistoryNow(); try model.actions.saveWaiting()
            var back = UndoStep(session: step.session, removals: step.restored, movedBy: step.movedBy)
            for (place, ids) in step.removals {
                // Taken one by one only where one of them was moved, so each names its piece.
                for group in step.movedBy.isEmpty ? [ids] : ids.map({ [$0] }) {
                    if let removal = try model.actions.removeElements(group, place: place, byPiece: group.count == 1 ? step.movedBy[group[0]] : nil) { back.restores.append((place, removal.uid)); back.restored.append((place, group)) }
                }
            }
            for (place, removal) in step.restores { _ = try model.actions.restoreElements(undoing: removal, place: place) }
            for h in step.highlights.reversed() {
                if let action = h.action {
                    // One that changed since stays as it is: the rest of the step still comes back.
                    do { try model.actions.undoHighlightAction(action); back.highlights.append(.init(action: nil, anchor: h.anchor, color: h.color)) }
                    catch { problem = error.localizedDescription }
                } else if let chapter = model.library.chapter(h.anchor.book, h.anchor.chapter) {
                    let again = try h.color.map { try model.actions.highlighting(h.anchor, color: $0, additive: true, in: chapter).action }
                        ?? model.actions.erasing(h.anchor, in: chapter).action
                    back.highlights.append(.init(action: again, anchor: h.anchor, color: h.color))
                }
            }
            redoing = true; defer { redoing = false }
            self[keyPath: from].remove(at: index); self[keyPath: to].append(back); model.scrollWritten(ink: true, leaf: true)
            if !step.highlights.isEmpty { model.changed() }
        } catch { problem = error.localizedDescription }
    }
}
