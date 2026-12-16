import CoreGraphics
import Foundation
import SwiftData

/// A place after a verse. Only settings change; the writing is immutable WritingPiece/Change rows.
@Model
final class WritingLeaf {
    #Index<WritingLeaf>([\.uid], [\.noteUID], [\.resource, \.book, \.chapter])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var afterVerse: Int = 0
    var order: Double = 0
    var kind: String = "note"
    @Attribute(.allowsCloudEncryption) var title: String = ""
    var noteUID: String?
    var sessionUID: String?
    var minHeight: Double = 0
    var sourceHash: String = ""
    @Attribute(.allowsCloudEncryption) var quote: String = ""
    @Attribute(.allowsCloudEncryption) var contextBefore: String = ""
    @Attribute(.allowsCloudEncryption) var contextAfter: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var device: String = ""
    var removedAt: Date?
    /// A study board's zone or open area (lane study-board-zones, kinds "zone" and "board"): the board
    /// it is on, and (a zone's) the chapters it belongs to as a JSON array of numbers ("[5,6,7]"; "[]"
    /// for the open area). Its `resource` is "board:<board>", `chapter` the first of them, `afterVerse` 0.
    var boardUID: String?
    var chaptersJSON: String = "[]"

    init(uid: String = UUID().uuidString.lowercased(), anchor: Anchor, noteUID: String? = nil,
         title: String = "", at: Date = .now, device: String = "") {
        self.uid = uid; self.resource = anchor.resource; self.book = anchor.book; self.chapter = anchor.chapter
        self.afterVerse = anchor.end; self.sourceHash = anchor.sourceHash; self.quote = anchor.quote
        self.contextBefore = anchor.contextBefore; self.contextAfter = anchor.contextAfter
        self.noteUID = noteUID; self.title = title; self.createdAt = at; self.updatedAt = at; self.device = device
    }
    var anchor: Anchor {
        Anchor(resource: resource, book: book, chapter: chapter, start: afterVerse, end: afterVerse,
               sourceHash: sourceHash, quote: quote, startOffset: 0, endOffset: quote.utf16Length,
               contextBefore: contextBefore, contextAfter: contextAfter)
    }
}

enum WritingLeaves {
    struct Geometry: Codable, Equatable, Sendable {
        var width: Int; var height: Int; var paper: String
        /// A continuation belongs immediately after this named page: at the old 6000-unit limit, or at
        /// the page's own height once it has been grown past that (`LeafContinuation.join`).
        /// It is a parent pointer, never a stored page number or a measured screen offset.
        var continuationOf: String? = nil
        init(_ d: DrawingData, continuationOf: String? = nil) {
            width = d.width; height = d.height; paper = d.paper; self.continuationOf = continuationOf
        }
        /// A zone's page or a board's open area (lane study-board-zones): its own sizes, its own paper.
        var isZone: Bool { DrawingFormat.isZone(paper) }
        var checked: Bool {
            if isZone { return DrawingFormat.zoneWidths.contains(width) && DrawingFormat.zoneHeights.contains(height) && continuationOf == nil }
            return (1000...DrawingFormat.maxWidth).contains(width) && (100...DrawingFormat.maxHeight).contains(height) && DrawingFormat.papers.contains(paper) && (continuationOf.map { !$0.isEmpty } ?? true)
        }
        var drawing: DrawingData { DrawingData(width: width, height: height, paper: paper, strokes: []) }
        var json: String { String(decoding: try! JSONEncoder().encode(self), as: UTF8.self) }
        static func stored(_ json: String?) -> Geometry? {
            guard let json, let g = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)), g.width >= (g.isZone ? DrawingFormat.zoneWidths.lowerBound : 1000),
                  g.height >= 100, !g.paper.isEmpty else { return nil }; return g
        }
        static func read(_ json: String?) -> Geometry? { guard let g = stored(json), g.checked else { return nil }; return g }
    }
    /// What opening or writing on a page this build can't read says (`unsupportedLeafPages`: its
    /// stored space is past what this build draws, as a build before lane tall-pages finds a page
    /// taller than 6000). Worded for the next time a limit moves.
    static let newerPageMessage = "This page was made on a newer version of Words of Life. Update this device to open it."

    static func orderedPages(_ pages: [String], parents: [String: String]) -> [String] {
        let known = Set(pages)
        let children = Dictionary(grouping: pages.filter { parents[$0].map(known.contains) == true }, by: { parents[$0]! })
        var visited = Set<String>(), result: [String] = []
        func visit(_ page: String) {
            guard visited.insert(page).inserted else { return }
            result.append(page)
            for child in children[page] ?? [] { visit(child) }
        }
        // A missing source (sync still arriving) or cyclic pointer has no recoverable origin.
        // Keep its pieces/export intact and draw it only once its parent chain is here.
        for page in pages where parents[page] == nil { visit(page) }
        return result
    }

    /// Reader identity when the raw legacy Drawing and its N3 page share the same UUID.
    static func readerPageUID(_ page: String, leaf: String) -> String { "leaf-page/" + leaf + "/" + page }
    static func pageUID(_ id: String, leaf: String) -> String {
        let prefix = "leaf-page/" + leaf + "/"
        return id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : id
    }

    static func noteUID(_ note: String) -> String { "leaf/" + WritingRule.contentUID([note]) }

    @MainActor static func resolved(_ rows: [WritingLeaf]) -> [WritingLeaf] {
        Dictionary(grouping: rows, by: \.uid).values.compactMap { copies in
            copies.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return String(describing: $0.persistentModelID) < String(describing: $1.persistentModelID)
            }.first
        }.sorted { ($0.afterVerse, $0.order, $0.uid) < ($1.afterVerse, $1.order, $1.uid) }
    }

    static func bounds(_ drawing: DrawingData) -> CGRect? {
        var boxes = drawing.strokes.compactMap { stroke -> CGRect? in
            let xs = stroke.points.compactMap { $0.first }, ys = stroke.points.compactMap { $0.count > 1 ? $0[1] : nil }
            guard let x = xs.min(), let y = ys.min(), let right = xs.max(), let bottom = ys.max() else { return nil }
            return CGRect(x: x, y: y, width: right - x, height: bottom - y).insetBy(dx: -stroke.size / 2, dy: -stroke.size / 2)
        }
        boxes += drawing.texts.map(DrawingTexts.bounds)
        boxes += drawing.shapes.map(DrawingShapes.bounds)
        boxes += drawing.tapes.map(DrawingTape.bounds)
        return boxes.reduce(nil) { result, box in result.map { $0.union(box) } ?? box }
    }

    static func bounds(_ element: WritingElement) -> CGRect? {
        var d = DrawingData(height: 100, paper: "plain", strokes: [])
        switch element.kind {
        case "stroke": if let s = element.value(DrawingData.Stroke.self) { d.strokes = [s] }
        case "text": if let t = element.value(DrawingData.Text.self) { d.texts = [t] }
        case "shape": if let s = element.value(DrawingData.Shape.self) { d.shapes = [s] }
        case "tape": if let t = element.value(DrawingData.Tape.self) { d.tapes = [t] }
        default: return nil
        }
        return bounds(d)
    }

    /// The strokes `drawing` adds after `previous` when that is all that changed (lane study-board-zones: a
    /// board page saved at each lift): the same size, paper, text boxes, shapes and tape, and `previous`'s
    /// strokes, unchanged and in order, first. Nil for any other change (an erase, a lasso move, nothing new),
    /// which takes the whole-page path.
    static func appendedStrokes(_ drawing: DrawingData, after previous: DrawingData) -> ArraySlice<DrawingData.Stroke>? {
        guard drawing.strokes.count > previous.strokes.count, drawing.width == previous.width, drawing.height == previous.height,
              drawing.paper == previous.paper, drawing.texts == previous.texts, drawing.shapes == previous.shapes,
              drawing.tapes == previous.tapes, drawing.strokes.prefix(previous.strokes.count).elementsEqual(previous.strokes) else { return nil }
        return drawing.strokes.dropFirst(previous.strokes.count)
    }

    /// Whether a page's strokes are the ones its saved elements hold, by a sample: the last four, the first, and
    /// eight spread between (each compared in the canvas's form, as `matchingCanvas` matches them). Enough to tell
    /// a page that had a stroke erased and another written since it was saved, where every stroke after the erased
    /// one has moved up a place; cheap enough for a save that exists to avoid reading the whole page.
    static func strokesMatch(_ strokes: [DrawingData.Stroke], baseline: [WritingElement]) -> Bool {
        let count = strokes.count
        guard baseline.count >= count else { return false }
        guard count > 0 else { return true }
        var places = Set((max(0, count - 4)..<count).map { $0 })
        places.insert(0)
        for step in 1...8 { places.insert(step * (count - 1) / 9) }
        for i in places {
            guard baseline[i].kind == "stroke" else { return false }
            let stroke = WritingElement(id: baseline[i].id, kind: "stroke", body: WritingBodies.stroke(strokes[i]))
            if baseline[i].body != stroke.body, canvasBody(baseline[i]) != canvasBody(stroke) { return false }
        }
        return true
    }

    static func elements(_ d: DrawingData) -> [WritingElement] {
        WritingBodies.strokes(d.strokes).map { WritingElement(id: UUID().uuidString.lowercased(), kind: "stroke", body: $0) }
            + d.texts.map { WritingElement.make($0, kind: "text") }
            + d.shapes.map { WritingElement.make($0, kind: "shape") }
            + d.tapes.map { WritingElement.make($0, kind: "tape") }
    }

    /// A native round trip may add conversion noise. This key is for matching only; a match
    /// always returns the saved object's original body, never this rounded representation.
    static func canvasBody(_ element: WritingElement) -> String {
        WritingBodies.canvas(element) { uncachedCanvasBody($0) }
    }
    /// The same for a page of them, together.
    static func canvasBodies(_ elements: [WritingElement]) -> [String] {
        WritingBodies.canvases(elements) { uncachedCanvasBody($0) }
    }
    static func uncachedCanvasBody(_ element: WritingElement) -> String {
        var d = DrawingData(width: DrawingFormat.maxWidth, height: DrawingFormat.maxHeight, paper: "plain", strokes: [])
        switch element.kind {
        case "stroke": if let value = element.value(DrawingData.Stroke.self) { d.strokes = [value] }
        case "text": if let value = element.value(DrawingData.Text.self) { d.texts = [value] }
        case "shape": if let value = element.value(DrawingData.Shape.self) { d.shapes = [value] }
        case "tape": if let value = element.value(DrawingData.Tape.self) { d.tapes = [value] }
        default: return element.body
        }
        return (try? DrawingFormat.checked(d)).flatMap { elements($0).first?.body } ?? element.body
    }
    static func canvasKey(_ element: WritingElement) -> String { element.kind + "|" + canvasBody(element) }

    /// Reserve every exact occurrence before matching conversion noise, so two saved strokes
    /// that round to one body keep their own identities. Each saved occurrence is consumed once.
    /// Lane w1-ink: keyed on `BodyKey` (the same kind and body, the same match), not on `kind + "|" + body`
    /// strings: every save matched a full page three times, and hashing every body whole each time was most of
    /// the save (about 19 ms of a 35 ms save of a 450-stroke page on the iPad simulator, 2026-11-28).
    static func matchingCanvas(_ wanted: [WritingElement], among available: [WritingElement]) -> [WritingElement] {
        var exact: [BodyKey: [Int]] = [:], rounded: [BodyKey: [Int]] = [:]
        exact.reserveCapacity(available.count); rounded.reserveCapacity(available.count)
        let availableBodies = canvasBodies(available)
        for i in available.indices.reversed() {
            exact[BodyKey(available[i].kind, available[i].body), default: []].append(i)
            rounded[BodyKey(available[i].kind, availableBodies[i]), default: []].append(i)
        }
        var used = Set<Int>(), matched = [WritingElement?](repeating: nil, count: wanted.count)
        for i in wanted.indices {
            let key = BodyKey(wanted[i].kind, wanted[i].body)
            if let index = exact[key]?.popLast() { used.insert(index); matched[i] = available[index] }
        }
        let left = wanted.indices.filter { matched[$0] == nil }
        for (i, body) in zip(left, canvasBodies(left.map { wanted[$0] })) {
            let key = BodyKey(wanted[i].kind, body)
            while let index = rounded[key]?.popLast() {
                if used.insert(index).inserted { matched[i] = available[index]; break }
            }
        }
        return wanted.indices.map { matched[$0] ?? wanted[$0] }
    }

    static func drawing(_ elements: [WritingElement], original: DrawingData? = nil) -> DrawingData {
        var d = original ?? DrawingData(height: 100, paper: "plain", strokes: [])
        // Each element decoded once per launch (ElementValues): a page of 400 strokes was decoded
        // again at every read.
        d.strokes = elements.compactMap { $0.kind == "stroke" ? ElementValues.read($0, DrawingData.Stroke.self) : nil }
        d.texts = elements.compactMap { $0.kind == "text" ? ElementValues.read($0, DrawingData.Text.self) : nil }
        d.shapes = elements.compactMap { $0.kind == "shape" ? ElementValues.read($0, DrawingData.Shape.self) : nil }
        d.tapes = elements.compactMap { $0.kind == "tape" ? ElementValues.read($0, DrawingData.Tape.self) : nil }
        // A zone's page (lane study-board-zones) is the zone's own size whatever its ink reaches: ink past
        // its edge is kept and drawn where it went, and the page never grows by itself or widens.
        if DrawingFormat.isZone(d.paper) { return d }
        let box = bounds(d)
        // Outlines may cross the page edge. Only drawing geometry is bounded here;
        // stack adds the trailing reading line without ever feeding it back into a save.
        d.width = max(d.width, min(DrawingFormat.maxWidth, max(1000, Int(ceil(box?.maxX ?? 0)))))
        d.height = readHeight(d, outline: box.map { Double($0.maxY) })
        return d
    }

    /// A page's height as it reads: its stored height, or more when what's on it reaches lower
    /// (lane tall-pages; `d.height` is the stored height, `outline` the foot of its ink's outline).
    /// - A page that never grew past the old limit: its ink's outline, at most the old limit. The
    ///   outline can poke past the old foot (a stroke split at the join ends at y 6000 and is drawn
    ///   half its width lower; a typed line may straddle it), and such a page still reads 6000 tall,
    ///   as every build has read it.
    /// - A tall page (`isTall`): the lowest of its elements' own coordinates, at most the tallest
    ///   page, and never the outline: a stroke split at a tall page's reach ends exactly on it, and
    ///   a height grown by the outline would move the join down half a stroke's width at every
    ///   crossing.
    static func readHeight(_ d: DrawingData, outline: Double?) -> Int {
        let old = DrawingFormat.oldMaxHeight
        let lowest = max(100, Int(ceil(outline ?? 0)))
        // The points are read only when the outline passes the old limit: below it the two agree.
        guard lowest > old else { return max(d.height, lowest) }
        let own = ownLowest(d)
        guard d.height > old || own > Double(old) else { return max(d.height, old) }
        return max(d.height, min(DrawingFormat.maxHeight, Int(ceil(own))))
    }

    /// How far down a page's elements stand by their own coordinates: a stroke's points, a text box's
    /// origin, a shape's or a tape's points. Never an outline (a pen's width, a box's words, an
    /// arrow's head).
    static func ownLowest(_ d: DrawingData) -> Double {
        func lowest(_ points: [[Double]]) -> Double { points.reduce(0) { $1.count > 1 ? max($0, $1[1]) : $0 } }
        var y = 0.0
        for s in d.strokes { y = max(y, lowest(s.points)) }
        for t in d.texts { y = max(y, t.y) }
        for s in d.shapes { y = max(y, lowest(s.points)) }
        for t in d.tapes { y = max(y, lowest(t.points)) }
        return y
    }

    /// Whether a page has been grown past the old limit (lane tall-pages): its stored height says so,
    /// or something on it stands below 6000 by its own coordinate. Never by an outline: that reaching
    /// past 6000 from inside it is what pages stored before this lane hold, and no build before it
    /// could store a coordinate past 6000 (`DrawingFormat.checked` refused it). `d`: the page's
    /// stored geometry, with its elements.
    static func isTall(_ d: DrawingData) -> Bool {
        d.height > DrawingFormat.oldMaxHeight || ownLowest(d) > Double(DrawingFormat.oldMaxHeight)
    }

    struct Page: Equatable {
        var uid: String
        var drawing: DrawingData
        var width: Double
        var height: Double
        var originY: Double
        var scale: Double
    }
    /// One reading line below ink, plus an activation line on the final page. The separating
    /// line is outside this height. When another page arrives it consumes the activation line.
    static func pageHeight(height: Double, lowest: Double?, scale: Double, lineHeight: Double, last: Bool) -> Double {
        let line = lineHeight / max(scale, .leastNonzeroMagnitude)
        return max(height, lowest.map { $0 + line } ?? 0) + (last ? line : 0)
    }

    static func stack(_ pages: [(String, DrawingData)], textWidth: Double, lineHeight: Double) -> [Page] {
        var y = 0.0
        return pages.enumerated().map { index, item in
            let (uid, drawing) = item
            let box = bounds(drawing)
            let width = max(1000, Double(drawing.width), box?.maxX ?? 0)
            let scale = max(1, textWidth) / width
            let height = pageHeight(height: Double(drawing.height), lowest: box.map { Double($0.maxY) }, scale: scale,
                                    lineHeight: lineHeight, last: index == pages.count - 1)
            defer { y += height * scale + lineHeight }
            return Page(uid: uid, drawing: drawing, width: width, height: height, originY: y, scale: scale)
        }
    }
}

extension StudyActions {
    /// Every native reader/export shares the same live pages. Held/unmoved notes keep their
    /// legacy links (including missing drawings, so the editor can show the arriving placeholder).
    func notePages(_ note: Note, body: String? = nil) -> [(String, DrawingData?)] {
        if noteHandwritingMoved(note), let leaf = leaf(handwritingLeafUID(note)) {
            guard leaf.removedAt == nil, note.deletedAt == nil else { return [] }
            let raw = legacyNoteDrawings(note, body: body)
            return handwritingPages(note).map { (raw.contains($0.0) ? WritingLeaves.readerPageUID($0.0, leaf: leaf.uid) : $0.0, Optional($0.1)) }
                + raw.map { ($0, drawing($0)) }
        }
        return DrawingFormat.references(in: body ?? self.body(note)).map { ($0, drawing($0)) }
    }
    /// A leaf names a position after a verse, even when the source records that verse as missing.
    /// Such a position carries the source hash and an empty quote; it invents no source words.
    static func leafAnchor(in chapter: Library.Chapter, after verse: Int) throws -> Anchor {
        guard let found = chapter.verses.first(where: { $0.number == verse }) else { throw Problem.message("A leaf follows an existing verse position") }
        if !found.missing { return try anchor(in: chapter, start: verse, end: verse) }
        return Anchor(book: chapter.book, chapter: chapter.chapter, start: verse, end: verse, sourceHash: chapter.sha256,
                      quote: "", startOffset: 0, endOffset: 0)
    }

    func leaf(_ uid: String) -> WritingLeaf? { WritingLeaves.resolved(fetch(WritingLeaf.self, #Predicate { $0.uid == uid })).first }

    /// The leaves that stand on a chapter. A leaf stands where its row says, but for a sermon's own leaf,
    /// which stands at its sermon's main passage (`sermonLeafAnchor`); a journal day's leaf stands on no
    /// chapter at all.
    ///
    /// Only the leaves that could stand there are read (lane journal): the rows kept at the chapter, and the
    /// own leaves of the sermons whose main passage is there, then every copy of each, so the newest copy
    /// decides as it always has. Until then each chapter's layout read every leaf of the Bible and asked for
    /// each sermon leaf's record one by one, which a journal leaf a day would have made thousands of reads a
    /// turn of the page.
    func leaves(resource: String = StudyBible.id, book: String, chapter: Int, removed: Bool = false) -> [WritingLeaf] {
        ReaderWork.count("chapterLeavesAsked")
        // (A journal day's row is never among them: an older build may have kept one at a chapter.)
        var uids = Set(fetch(WritingLeaf.self, #Predicate { $0.resource == resource && $0.book == book && $0.chapter == chapter })
            .filter { !JournalDays.isJournal($0.sessionUID) }.map(\.uid))
        // A sermon with no main passage stands nowhere (its mark place is book "", chapter 0): nothing to look for.
        if !book.isEmpty {
            let here = fetch(SermonSession.self, #Predicate { $0.passageBook == book && $0.passageChapter == chapter })
            uids.formUnion(here.filter { !$0.isJournalDay }.map { SermonScroll.leafUID($0.uid) })
        }
        // Rows not yet saved, and saved rows edited and not yet saved, asked as they are now (a sermon whose
        // passage was just changed, a leaf just moved): whatever the store answers for them.
        if context.hasChanges {
            for model in context.insertedModelsArray + context.changedModelsArray {
                if let leaf = model as? WritingLeaf, leaf.resource == resource, leaf.book == book, leaf.chapter == chapter,
                   !JournalDays.isJournal(leaf.sessionUID) { uids.insert(leaf.uid) }
                if let record = model as? SermonSession, !book.isEmpty, !record.isJournalDay,
                   record.passageBook == book, record.passageChapter == chapter { uids.insert(SermonScroll.leafUID(record.uid)) }
            }
        }
        guard !uids.isEmpty else { return [] }
        let among = Array(uids)
        return WritingLeaves.resolved(fetch(WritingLeaf.self, #Predicate { among.contains($0.uid) && $0.resource == resource }))
            .filter { leaf in
                // A journal day's page shows on no page of the Bible or of a book, wherever it is asked for.
                if JournalDays.isJournal(leaf.sessionUID) { return false }
                let at = sermonLeafAnchor(leaf)
                guard at.book == book, at.chapter == chapter else { return false }
                if let uid = leaf.noteUID, let note = note(uid), note.deletedAt != nil { return false }
                if let uid = leaf.noteUID, note(uid) == nil { return false }
                if let uid = leaf.sessionUID { guard let sermon = sermon(uid), sermon.deletedAt == nil else { return false } }
                return (leaf.removedAt != nil) == removed
            }
    }

    func leafAnchor(after sourceAnchor: Anchor) -> Anchor {
        var anchor = sourceAnchor
        if let chapter = anchor.endChapter, let verse = anchor.endVerse, anchor.validTail {
            anchor = Anchor(resource: anchor.resource, book: anchor.book, chapter: chapter, start: verse, end: verse,
                sourceHash: anchor.tailSourceHashes.first { $0.chapter == chapter }?.hash ?? "",
                quote: anchor.tailQuote.components(separatedBy: "\n").last ?? anchor.tailQuote,
                startOffset: 0, endOffset: anchor.endVerseOffset ?? 0, contextBefore: "", contextAfter: anchor.tailContextAfter)
        }
        let resource = anchor.resource, book = anchor.book, chapter = anchor.chapter, hash = anchor.sourceHash
        if let source = fetch(SourceChapter.self, #Predicate { $0.resource == resource && $0.book == book && $0.chapter == chapter && $0.sha256 == hash }).first,
           let parsed = try? ScriptureParser.parse(source.original), let last = parsed.verses.first(where: { $0.number == anchor.end }) {
            return Anchor(resource: resource, book: book, chapter: chapter, start: anchor.end, end: anchor.end, sourceHash: hash,
                quote: last.text, startOffset: 0, endOffset: last.text.utf16Length, contextBefore: "", contextAfter: "")
        }
        // The original anchor itself is synced source text; its last line belongs to its last
        // verse/paragraph, including a partial last verse. Never fill words from memory.
        let quote = anchor.quote.components(separatedBy: "\n").last ?? anchor.quote
        return Anchor(resource: resource, book: book, chapter: chapter, start: anchor.end, end: anchor.end, sourceHash: hash,
            quote: quote, startOffset: 0, endOffset: quote.utf16Length, contextBefore: anchor.start == anchor.end ? anchor.contextBefore : "", contextAfter: anchor.contextAfter)
    }

    @discardableResult func addLeaf(_ anchor: Anchor, title: String = "", noteUID: String? = nil, saving: Bool = true) throws -> WritingLeaf {
        try requireHistoryNow()
        guard anchor.validTail, anchor.end > 0, anchor.resource == StudyBible.id || Reading.BookID(resource: anchor.resource) != nil else {
            throw Problem.message("A leaf follows a Bible verse or a book's paragraph")
        }
        let uid = noteUID.map(WritingLeaves.noteUID) ?? UUID().uuidString.lowercased()
        if let existing = leaf(uid) { return existing }
        let leaf = WritingLeaf(uid: uid, anchor: leafAnchor(after: anchor), noteUID: noteUID, title: try Self.checkedTitle(title), device: device)
        leaf.order = (leaves(resource: leaf.resource, book: leaf.book, chapter: leaf.chapter)
            .filter { $0.afterVerse == leaf.afterVerse }.map(\.order).max() ?? -1) + 1
        context.insert(leaf); keepHistoryField(leaf.uid, historyField(leaf), at: leaf.createdAt); log("leaf-added", uid, anchor.reference)
        if saving {
            // A fresh leaf of its own (no note) changes nothing the writing caches hold (lane ipad-2x).
            let cache = LeafMigrationCache.of(context)
            if noteUID == nil { cache.announceNewLeaf(leaf) }
            do { try context.save() } catch { cache.announcedLeaf = nil; throw error }
        }
        return leaf
    }
    func retitle(_ leaf: WritingLeaf, _ title: String) throws {
        try requireHistoryNow()
        keepHistoryField(leaf.uid, historyField(leaf), baseline: true)
        leaf.title = try Self.checkedTitle(title); leaf.updatedAt = .now
        keepHistoryField(leaf.uid, historyField(leaf)); log("leaf-retitled", leaf.uid, leaf.title); try context.save()
    }
    func move(_ leaf: WritingLeaf, after anchor: Anchor, order: Double? = nil) throws {
        try requireHistoryNow()
        keepHistoryField(leaf.uid, historyField(leaf), baseline: true)
        guard anchor.validTail, anchor.end > 0, anchor.resource == leaf.resource else { throw Problem.message("Move a leaf within the same Bible or book") }
        let destination = leafAnchor(after: anchor)
        leaf.book = destination.book; leaf.chapter = destination.chapter; leaf.afterVerse = destination.end
        leaf.sourceHash = destination.sourceHash; leaf.quote = destination.quote
        leaf.contextBefore = destination.contextBefore; leaf.contextAfter = destination.contextAfter
        if let order { guard order.isFinite else { throw Problem.message("Leaf order must be finite") }; leaf.order = order }
        leaf.updatedAt = .now; keepHistoryField(leaf.uid, historyField(leaf)); log("leaf-moved", leaf.uid, anchor.reference); try context.save()
    }
    func remove(_ leaf: WritingLeaf, restore: Bool = false) throws {
        try requireHistoryNow()
        keepHistoryField(leaf.uid, historyField(leaf), baseline: true)
        leaf.removedAt = restore ? nil : .now; leaf.updatedAt = .now
        keepHistoryField(leaf.uid, historyField(leaf))
        log(restore ? "leaf-restored" : "leaf-removed", leaf.uid, leaf.anchor.reference); try context.save()
    }

    func noteDrawing(_ uid: String, noteUID: String?) -> DrawingData? {
        guard let noteUID, let note = note(noteUID), noteHandwritingMoved(note), let leaf = leaf(handwritingLeafUID(note)) else { return drawing(uid) }
        guard leaf.removedAt == nil, note.deletedAt == nil else { return nil }
        let namedPage = WritingLeaves.pageUID(uid, leaf: leaf.uid)
        if namedPage != uid { return leafPages(leaf).first { $0.0 == namedPage }?.1 }
        if legacyNoteDrawings(note).contains(uid) { return drawing(uid) }
        if uid == leaf.uid { return handwritingPages(note).first?.1 }
        let root = leafDrawingRoot(noteUID, drawing: uid).map { handwritingPageUID(note, root: $0) } ?? uid
        return leafPages(leaf).first { $0.0 == root }?.1
    }

    /// `pieces`: the leaf's rows when the caller has fetched them (a save reads them once, lane speed-audit).
    func unsupportedLeafPages(_ leaf: WritingLeaf, pieces rows: [WritingPiece]? = nil) -> Set<String> {
        Set(leafRowsAccepted(leaf, rows ?? writingPieces(place: leaf.uid)).compactMap { piece in
            guard piece.pageGeometryJSON != nil, WritingLeaves.Geometry.read(piece.pageGeometryJSON) == nil else { return nil }
            return piece.pageUID
        })
    }

    /// A journal day's leaf's rows when they are all the day's own (lane journal): then its page is read from
    /// them and its own changes alone (`journalLeafElements`). Nil for any other leaf, and for a journal
    /// day's leaf holding a note's piece (none does), which is read with the study as a sermon's is.
    func journalOwnRows(_ leaf: WritingLeaf, pieces rows: [WritingPiece]? = nil) -> [WritingPiece]? {
        guard WritingLeaves.ofJournal(leaf) else { return nil }
        let rows = rows ?? writingPieces(place: leaf.uid)
        return rows.allSatisfy({ $0.noteUID == nil }) ? rows : nil
    }

    /// A leaf nothing is written on and nothing could have been moved to: no row of its place, and by its own stored
    /// fields no note and no sermon (a note's or a sermon's page can be worked out from a copy of the old pictures, and
    /// a note may simply not have arrived yet). It has no page and no element whatever else the study holds, so
    /// `openLeaf` doesn't read the study to learn that (lane ipad-2x). The rows are counted for the arrivals check as
    /// a reading would have counted them (`acceptedLeafPieces`); the answer is never kept. `rows` are the readable ones, and
    /// none when the read failed, so the store is asked again for every row of the place: a piece whose file is missing,
    /// or a count that can't be had, is never an empty leaf.
    func nothingWritten(on leaf: WritingLeaf, rows: [WritingPiece]) -> Bool {
        guard leaf.noteUID == nil, leaf.sessionUID == nil, rows.isEmpty, leafRowsAccepted(leaf, rows).isEmpty else { return false }
        let place = leaf.uid
        return (try? context.fetchCount(FetchDescriptor<WritingPiece>(predicate: #Predicate { $0.placeUID == place }))) == 0
    }

    /// A leaf's rows as its readers take them: those the move index accepts, which for a journal day's own
    /// rows is all of them (no note, no migration source), without building the index to say so.
    func leafRowsAccepted(_ leaf: WritingLeaf, _ rows: [WritingPiece]) -> [WritingPiece] {
        journalOwnRows(leaf, pieces: rows) ?? acceptedLeafPieces(rows)
    }

    /// What a journal day's page shows, from its own rows and its own changes (lane journal): the rule with
    /// nothing of the study in it, so opening or saving a day's page costs what that day holds however many
    /// days there are, and builds none of the study-wide reading.
    ///
    /// The same answer as the study-wide rule gives a sermon's page, because of what a day's own piece is:
    /// it has no note, so it is no migrated copy and no erase elsewhere withholds it; the elements it
    /// replaces (a lasso move, a recolour) are its own page's, never another place's; and a removal names
    /// its place, so every removal of its elements is among its own changes.
    private func journalLeafElements(_ leaf: WritingLeaf, page: String?, rows: [WritingPiece]) -> [WritingElement] {
        let cache = LeafMigrationCache.of(context), cacheable = !context.hasChanges
        let blocked = Set(rows.compactMap { piece -> String? in
            guard piece.pageGeometryJSON != nil, WritingLeaves.Geometry.read(piece.pageGeometryJSON) == nil else { return nil }
            return piece.pageUID
        })
        let drawn = rows.filter { WritingRule.drawable($0) && !blocked.contains($0.pageUID ?? "") }
        let shown: [WritingElement]
        if cacheable, let known = cache.shown[leaf.uid] { shown = known }
        else {
            ReaderWork.count("journalLeafShownBuilt")
            shown = WritingRule.shown(pieces: drawn.map(WritingRule.piece), changes: writingChanges(place: leaf.uid).map(WritingRule.change))
            if cacheable { cache.shown[leaf.uid] = shown; cache.journalPlaces.insert(leaf.uid) }
        }
        guard let page else { return shown }
        let mine = Set(drawn.filter { $0.pageUID == page }.flatMap { $0.elementList.map(\.id) })
        return shown.filter { mine.contains($0.id) }
    }

    func leafElements(_ leaf: WritingLeaf, page: String? = nil, pieces rows: [WritingPiece]? = nil) -> [WritingElement] {
        if let uid = leaf.noteUID, let note = note(uid), !noteHandwritingMoved(note) { return [] }
        if let own = journalOwnRows(leaf, pieces: rows) { return journalLeafElements(leaf, page: page, rows: own) }
        // Unsaved edits aren't in the cache's reach (it clears on save), so they always replay.
        let cache = LeafMigrationCache.of(context), cacheable = !context.hasChanges
        let blocked = unsupportedLeafPages(leaf, pieces: rows)
        let shown: [WritingElement]
        var read: [WritingPiece]?  // the reading once, also with unsaved edits (each read fetches every piece then)
        if cacheable, let known = cache.shown[leaf.uid] { shown = known }
        else {
            let sources = leafRuleSources(leaf); read = sources.rows
            shown = leafShownElements(leaf, sources: sources, blocked: blocked); if cacheable { cache.shown[leaf.uid] = shown }
        }
        guard let page else { return shown }
        // (A journal day's leaf read with the study: its own rows are not among the reading's.)
        let all = read ?? (WritingLeaves.ofJournal(leaf) ? leafRuleSources(leaf).rows : acceptedLeafReading().pieces)
        let pieces = all.filter { $0.placeUID == leaf.uid && WritingRule.drawable($0) && !blocked.contains($0.pageUID ?? "") && sermonPieceVisible($0) }
        let mine = Set(pieces.filter { $0.pageUID == page }.flatMap { $0.elementList.map(\.id) })
        return shown.filter { mine.contains($0.id) }
    }

    /// The rule's sources for a leaf: the study's (`acceptedLeafRuleSources`). Those hold no journal day's own
    /// piece (lane journal), so for a journal day's leaf that is read with the study (one holding a note's
    /// piece: none does) its own are added, as they were among them before.
    private func leafRuleSources(_ leaf: WritingLeaf) -> WritingRule.Sources {
        let study = acceptedLeafRuleSources()
        guard WritingLeaves.ofJournal(leaf) else { return study }
        let own = writingPieces(place: leaf.uid).filter(\.isJournalDays)
        return own.isEmpty ? study : study.adding(rows: own, changes: [])
    }

    /// The leaf's pieces are taken from the sources' own rows (the rule needs them among its sources).
    private func leafShownElements(_ leaf: WritingLeaf, sources: WritingRule.Sources, blocked: Set<String>) -> [WritingElement] {
        let input = leafShownInput(leaf, sources: sources, blocked: blocked)
        return WritingRule.shown(pieces: input.pieces, sources: sources, ancestrySources: input.ancestry)
    }

    /// Works out a leaf's shown elements on a worker and keeps them for the page build that follows, which then has
    /// little left to do on the main thread (the rule over the big sermon leaf held it about half a second inside a
    /// card's step; lane speed-audit-15). Kept only if the reading it was worked out from still stands. With unsaved
    /// edits, or already kept, it does nothing; the build works it out as ever.
    func prepareLeafShown(_ leaf: WritingLeaf) async {
        guard !context.hasChanges else { return }
        let cache = LeafMigrationCache.of(context), uid = leaf.uid
        guard cache.shown[uid] == nil, cache.pages[uid] == nil else { return }
        if let note = leaf.noteUID.flatMap(note), !noteHandwritingMoved(note) { return }
        // A journal day's page is worked out from its own rows when it is opened (lane journal): nothing of
        // the study is read for it here, and no day is read before he asks for it.
        if WritingLeaves.ofJournal(leaf) { return }
        if let coming = cache.shownComing[uid] { await coming.value; return }
        let sources = acceptedLeafRuleSources()
        let blocked = unsupportedLeafPages(leaf)
        let input = leafShownInput(leaf, sources: sources, blocked: blocked), values = sources.values
        ReaderWork.count("leafShownOnWorker")
        let work = Task.detached(priority: .userInitiated) {
            await WritingRule.onDeepStack { WritingRule.shown(pieces: input.pieces, values: values, ancestrySources: input.ancestry) }
        }
        let done = Task { @MainActor in _ = await work.value }
        cache.shownComing[uid] = done
        let shown = await work.value
        cache.shownComing[uid] = nil
        let now = LeafMigrationCache.of(context)
        guard !context.hasChanges, now === cache, now.ruleSources === sources, now.shown[uid] == nil else { return }
        now.shown[uid] = shown
    }

    /// `prepareLeafShown` for the leaf a note's handwriting is on.
    func prepareLeafShown(noteUID: String?) async {
        guard let noteUID, let note = note(noteUID), noteHandwritingMoved(note), let leaf = leaf(handwritingLeafUID(note)), leaf.removedAt == nil else { return }
        await prepareLeafShown(leaf)
    }

    private func leafShownInput(_ leaf: WritingLeaf, sources: WritingRule.Sources, blocked: Set<String>) -> (pieces: [WritingRule.Piece], ancestry: [WritingRule.Piece]) {
        let all = sources.rows
        let pieces = sources.pieces { $0.placeUID == leaf.uid && WritingRule.drawable($0) && !blocked.contains($0.pageUID ?? "") && sermonPieceVisible($0) }
        let notes = Set([leaf.noteUID].compactMap { $0 } + all.filter { $0.placeUID == leaf.uid }.compactMap(\.noteUID))
        var ancestry: [WritingRule.Piece] = all.filter { piece in
            guard let note = piece.noteUID, notes.contains(note) else { return false }
            return piece.placeUID == leaf.uid && piece.sourceRecordUID == "leaf-copy-seed/" + note
        }.map { piece in
            var value = WritingRule.piece(piece); value.copiedIDs = Set(value.elements.map(\.id)); return value
        }
        ancestry += notes.sorted().flatMap(lateLeafCopyAncestry)
        return (pieces, ancestry)
    }

    func leafPageGeometries(_ leaf: WritingLeaf, pieces rows: [WritingPiece]? = nil) -> [String: WritingLeaves.Geometry] {
        var result: [String: WritingLeaves.Geometry] = [:]
        for piece in leafRowsAccepted(leaf, rows ?? writingPieces(place: leaf.uid)).sorted(by: { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }) {
            if let page = piece.pageUID, let geometry = WritingLeaves.Geometry.read(piece.pageGeometryJSON) { result[page] = geometry }
        }
        return result
    }

    /// Whether some page of the leaf continues `page` (names it as the page it continues): where
    /// such a page's own band ends, and whether room may be added at its foot, turn on it
    /// (`LeafContinuation.reach`, `DrawingFormat.canAddRoom`).
    func leafPageContinues(_ leaf: WritingLeaf, page: String) -> Bool {
        leafPageGeometries(leaf).values.contains { $0.continuationOf == page }
    }

    /// A leaf's pages, kept as `leafElements` keeps its shown elements: until the next save or
    /// remote change (LeafMigrationCache), and never while the context holds unsaved edits. Each
    /// call built every page again (the pieces fetched, every stroke decoded): the note editor
    /// did so at every keystroke, and a note's questions once per ink flag (lane speed-audit).
    /// `pieces`: the leaf's rows when the caller has fetched them (a save reads them once).
    private static let textKindNeedle = Data("\"text\"".utf8)

    /// Only the typed/pasted text words shown on `leaf`, skipping stroke-only leaves and never
    /// decoding PencilKit strokes, shapes, tapes or photos. Identical to joining `DrawingTexts.words`
    /// over `leafPages(leaf)` without the multi-second stroke decode cost.
    func leafTypedWords(_ leaf: WritingLeaf) -> String {
        if let uid = leaf.noteUID, let note = note(uid), !noteHandwritingMoved(note) { return "" }
        let cache = LeafMigrationCache.of(context), cacheable = !context.hasChanges
        if cacheable, let pages = cache.pages[leaf.uid] {
            return pages.map { DrawingTexts.words($0.1) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        let rows = writingPieces(place: leaf.uid)
        // Fast path: if no piece's raw JSON bytes mention `"text"`, this leaf has zero text boxes.
        guard rows.contains(where: { $0.elements.range(of: Self.textKindNeedle) != nil }) else { return "" }
        let pages = leafPageUIDs(leaf, pieces: rows)
        return pages.compactMap { page -> String? in
            let texts = leafElements(leaf, page: page, pieces: rows).compactMap { element -> String? in
                guard element.kind == "text", let box = ElementValues.read(element, DrawingData.Text.self), !box.isPhoto else { return nil }
                return box.text
            }
            let joined = texts.joined(separator: "\n\n")
            return joined.isEmpty ? nil : joined
        }.joined(separator: "\n\n")
    }

    func leafPages(_ leaf: WritingLeaf, pieces rows: [WritingPiece]? = nil) -> [(String, DrawingData)] {
        let cache = LeafMigrationCache.of(context), cacheable = !context.hasChanges
        if cacheable, let known = cache.pages[leaf.uid] { return known }
        ReaderWork.count("leafPageBuilds")
        let built = buildLeafPages(leaf, pieces: rows)
        if cacheable {
            cache.pages[leaf.uid] = built
            // What an arrival of a journal day's writing alone takes away (lane journal).
            if WritingLeaves.ofJournal(leaf) { cache.journalPlaces.insert(leaf.uid) }
        }
        return built
    }

    private struct LeafPagePlan {
        let order: [String]
        let blocked: Set<String>
        let grouped: [String: [WritingPiece]]
        let shown: [WritingElement]
        let geometries: [String: WritingLeaves.Geometry]
        let originals: [String: DrawingData]
    }

    /// Computes live page order and eligibility metadata shared by `buildLeafPages`, `leafPage`,
    /// `leafHasPage`, and `leafPageUIDs`, including continuation parent-chain and cycle checks
    /// (`WritingLeaves.orderedPages`), without decoding any page's stroke/text payloads (Wave 1).
    private func buildLeafPagePlan(_ leaf: WritingLeaf, pieces rows: [WritingPiece]?) -> LeafPagePlan? {
        if let uid = leaf.noteUID, let note = note(uid), !noteHandwritingMoved(note) { return nil }
        let rows = rows ?? writingPieces(place: leaf.uid)
        let blocked = unsupportedLeafPages(leaf, pieces: rows)
        let pieces = leafRowsAccepted(leaf, rows).filter { WritingRule.drawable($0) && !blocked.contains($0.pageUID ?? "") && sermonPieceVisible($0) }
        let shown = leafElements(leaf, pieces: rows)
        let grouped = Dictionary(grouping: pieces, by: { $0.pageUID ?? "" })
        let visibleIDs = Set(shown.map(\.id))
        let survivingPages = Set(grouped.compactMap { page, pieces in
            pieces.contains { $0.elementList.contains { visibleIDs.contains($0.id) } } ? page : nil
        })
        var order: [String] = [], originals: [String: DrawingData] = [:], movedRoots = Set<String>()
        if let uid = leaf.noteUID, note(uid) == nil, let snapshot = leafMoveSnapshot(uid) {
            movedRoots.formUnion(snapshot.roots.values)
            if let head = snapshot.head {
                order = snapshot.pages[head] ?? []
                originals = (snapshot.geometries[head] ?? [:]).mapValues(\.drawing)
            }
        }
        // A journal day's page holds no note's page (lane journal): no contributor is looked for, and the move
        // index is not built to find none.
        let contributors = journalOwnRows(leaf, pieces: rows) != nil ? [] : handwritingContributors(leaf)
        for note in contributors {
            guard let snapshot = leafMoveSnapshot(note.uid) else { continue }
            movedRoots.formUnion(snapshot.roots.values.map { handwritingPageUID(note, root: $0) })
            if let head = snapshot.head {
                order += (snapshot.pages[head] ?? []).map { handwritingPageUID(note, root: $0) }
                for (root, geometry) in snapshot.geometries[head] ?? [:] {
                    originals[handwritingPageUID(note, root: root)] = geometry.drawing
                }
            }
        }
        // An old build can drop its Drawing link, but it never saw newer leaf elements.
        // Keep their page and its latest ancestral drawing space while those elements survive.
        let currentPages = Set(order)
        let extraPages = grouped.keys.filter { !$0.isEmpty && !currentPages.contains($0) && (!movedRoots.contains($0) || survivingPages.contains($0)) }.sorted { a, b in
            (grouped[a]?.map(\.createdAt).min() ?? .distantPast, a) < (grouped[b]?.map(\.createdAt).min() ?? .distantPast, b)
        }
        order += extraPages
        let geometries = leafPageGeometries(leaf, pieces: rows)
        let parents = geometries.compactMapValues(\.continuationOf)
        // A legacy drop can empty a source page while newer writing continues below it.
        // Its retained space still supplies those continuations' real origin.
        let ancestors = Set(parents.values).filter { !order.contains($0) && (grouped[$0] != nil || originals[$0] != nil) }.sorted()
        order += ancestors
        order = WritingLeaves.orderedPages(order.filter { !blocked.contains($0) }, parents: parents)
        return LeafPagePlan(order: order, blocked: blocked, grouped: grouped, shown: shown, geometries: geometries, originals: originals)
    }

    /// Live page UIDs of `leaf` in canonical display order, applying the exact continuation and
    /// cycle checks of `buildLeafPages` without decoding any page's strokes.
    func leafPageUIDs(_ leaf: WritingLeaf, pieces rows: [WritingPiece]? = nil) -> [String] {
        let cache = LeafMigrationCache.of(context), cacheable = !context.hasChanges
        if cacheable, let known = cache.pages[leaf.uid] { return known.map(\.0) }
        return buildLeafPagePlan(leaf, pieces: rows)?.order ?? []
    }

    /// Decodes only one page of a leaf without building `DrawingData` for every other page in the
    /// same leaf (a multi-page sermon leaf opened in the drawing box; Wave 1). Applies the exact
    /// same eligibility, continuation parent-chain, and cycle checks as `leafPages`.
    func leafPage(_ leaf: WritingLeaf, page: String, pieces rows: [WritingPiece]? = nil) -> DrawingData? {
        guard !page.isEmpty else { return nil }
        let cache = LeafMigrationCache.of(context), cacheable = !context.hasChanges
        if cacheable, let known = cache.pages[leaf.uid] { return known.first { $0.0 == page }?.1 }
        guard let plan = buildLeafPagePlan(leaf, pieces: rows),
              plan.order.contains(page),
              !plan.blocked.contains(page) else { return nil }
        let pageElementIDs = Set((plan.grouped[page] ?? []).flatMap { $0.elementList.map(\.id) })
        let pageShown = plan.shown.filter { pageElementIDs.contains($0.id) }
        return WritingLeaves.drawing(pageShown, original: plan.geometries[page]?.drawing ?? plan.originals[page])
    }

    /// True when `page` is a live, eligible page of `leaf`, applying the exact continuation and
    /// cycle checks of `leafPages` without decoding stroke payloads of any page.
    func leafHasPage(_ leaf: WritingLeaf, page: String, pieces rows: [WritingPiece]? = nil) -> Bool {
        guard !page.isEmpty else { return false }
        return leafPageUIDs(leaf, pieces: rows).contains(page)
    }

    private func buildLeafPages(_ leaf: WritingLeaf, pieces rows: [WritingPiece]?) -> [(String, DrawingData)] {
        guard let plan = buildLeafPagePlan(leaf, pieces: rows) else { return [] }
        let blocked = plan.blocked
        // Each page's elements in one pass over what shows, in its order (a page's filter was a pass per page,
        // hashing every element of the big sermon leaf each time; lane speed-audit-15).
        var pagesHolding: [String: Set<String>] = [:]
        for (page, rows) in plan.grouped { for piece in rows { for element in piece.elementList { pagesHolding[element.id, default: []].insert(page) } } }
        var onPage: [String: [WritingElement]] = [:]
        for element in plan.shown { for page in pagesHolding[element.id] ?? [] { onPage[page, default: []].append(element) } }
        return plan.order.filter { page in !blocked.contains(page) }.map { page in
            let geometry = plan.geometries[page]
            return (page, WritingLeaves.drawing(onPage[page] ?? [], original: geometry?.drawing ?? plan.originals[page]))
        }
    }

    /// A leaf page's bytes and bounds for the reader's blocks (`leafBlocks`), worked out once per value:
    /// every page of every leaf of the chapter was encoded again at each change (lane speed-audit).
    func encodedLeafPage(_ page: String, _ drawing: DrawingData) -> (bytes: Data, bounds: CGRect?) {
        let cache = LeafMigrationCache.of(context)
        if let known = cache.encoded[page], known.0 == drawing { return (known.1, known.2) }
        ReaderWork.count("leafPagesEncoded")
        let made = ((try? DrawingFormat.encode(drawing)) ?? Data(), WritingLeaves.bounds(drawing))
        if cache.encoded.count >= 2_000 { cache.encoded.removeAll(keepingCapacity: true) }
        cache.encoded[page] = (drawing, made.0, made.1)
        return made
    }

    /// Tells the leaf cache that the next save is this place's own new writing rows (those inserted
    /// and unsaved in the context, all this place's), so it's patched rather than dropped. Rows of
    /// another place in the same save, or none: nothing is announced, and the save drops it as before.
    func announceWritingSave(place: String) {
        let inserted = context.insertedModelsArray
        let pieces = inserted.compactMap { $0 as? WritingPiece }, changes = inserted.compactMap { $0 as? WritingChange }
        guard pieces.allSatisfy({ $0.placeUID == place }), changes.allSatisfy({ $0.placeUID == place }) else { return }
        LeafMigrationCache.of(context).announce(place: place, pieces: pieces, changes: changes)
    }

    /// Only baseline elements missing from this edit are removed; concurrent additions survive.
    @discardableResult func writeLeaf(_ leaf: WritingLeaf, page: String, baseline: [WritingElement], drawing: DrawingData,
                   replaces: [String: [String]] = [:], history: LeafWritingHistory? = nil, saving: Bool = true, continuationOf: String? = nil,
                   appendedTo previous: DrawingData? = nil, toRemoved: Bool = false) throws -> [WritingElement] {
        try requireHistoryNow()
        // `toRemoved`: only the box left open on a leaf removed under it (`keepLeafDrawing`): its writing is kept with
        // the removed leaf, which Restore brings back with it, never lost and never resurrecting the leaf.
        guard !page.isEmpty, toRemoved || leaf.removedAt == nil, leaf.noteUID.flatMap(note)?.deletedAt == nil else { throw Problem.message("Restore the leaf and its note before writing on it") }
        // The leaf's rows, read once for the save: three fetches of them per save held the next word (lane speed-audit).
        let rows = writingPieces(place: leaf.uid)
        let geometries = leafPageGeometries(leaf, pieces: rows)
        let parent = geometries[page]?.continuationOf ?? continuationOf
        let space = WritingLeaves.Geometry(drawing, continuationOf: parent)
        guard space.checked else { throw Problem.message("This leaf page's space is not supported") }
        // A zone's paper only on a board's zone or open area, and those only on it (lane study-board-zones).
        guard space.isZone == WritingLeaves.onBoard(leaf) else { throw Problem.message("A zone's page belongs on a study board's zone") }
        // The page's kept geometry says it without reading every piece of the study again, at each save.
        // A sermon's only: a note's page that has grown past its stored height stays as it was read.
        // A board's page too (lane study-board-zones): every one stores its space with its first writing, and the
        // leaf's whole reading at each save of a near-full zone was most of its pause.
        let stored = leaf.kind == "sermon" || WritingLeaves.onBoard(leaf) ? geometries[page] : nil
        // A sermon's page with nothing on it yet has no space to compare: its first save stays off the whole leaf's reading.
        let untouched = leaf.kind == "sermon" && !rows.contains { $0.pageUID == page }
        // A page whose latest stored space is already this one needs no reading to learn it (lane ipad-2x: the whole page
        // put together again for its height was over half of every save as he paused). Any other space is compared with the
        // page as it is read, as ever: a page grown past its stored height has the same space and stores nothing.
        let unchanged = stored == nil && geometries[page] == space
        if !unchanged, stored == nil, !untouched { ReaderWork.count("leafSpaceRead") }
        let previousSpace = unchanged ? space : stored ?? (untouched ? nil : leafPage(leaf, page: page, pieces: rows).map { WritingLeaves.Geometry($0, continuationOf: geometries[page]?.continuationOf) })
        let geometry = previousSpace == space ? nil : space
        // A board page saved at a lift with only new strokes on it (lane study-board-zones; `previous` is the page as
        // last saved, whose elements `baseline` holds in order): only the new strokes are checked and encoded, and the
        // rest of the page is taken as it was, never the whole near-full page again (0.4 s for 9,350 strokes). Both
        // save paths below then write it as ever. Anything else (an erase, a lasso move) takes them whole.
        // A journal day's page too (lane journal): he writes on one all day, and a save late in a heavy day
        // would check and encode the whole page at each pause. Every guard is the board's: the baseline in the
        // page's order, the whole page's stroke and point limits, and any other change taking the whole page.
        // Not a sermon's page, which keeps the whole-page save.
        var added: [WritingElement]?
        if let previous, replaces.isEmpty, WritingLeaves.onBoard(leaf) || WritingLeaves.ofJournal(leaf),
           let tail = WritingLeaves.appendedStrokes(drawing, after: previous) {
            let count = previous.strokes.count
            // `baseline` must be the page's elements in the page's own order, the canvas's: its strokes, then its
            // text boxes, shapes and tape (a page saved stroke, shape, then text box holds them in that order,
            // and pairing them by place gave a text box's identity a shape's body).
            let order = Array(repeating: "stroke", count: count) + Array(repeating: "text", count: previous.texts.count)
                + Array(repeating: "shape", count: previous.shapes.count) + Array(repeating: "tape", count: previous.tapes.count)
            // And `previous` must be that page: a box reopened from a recovery copy has the unsaved page as its
            // `previous` and the saved page as its `baseline`, the same number of strokes when one was erased and one
            // written, and taking the baseline's bodies for it brought the erased stroke back and lost the new one
            // (lane journal's data-safety review). An erase and a rewrite shift every stroke after the erased one,
            // so the last strokes and a few between tell; any that differs takes the whole-page save.
            if baseline.map(\.kind) == order, WritingLeaves.strokesMatch(previous.strokes, baseline: baseline) {
                guard drawing.strokes.count <= DrawingFormat.maxStrokes else { throw Problem.message("A drawing holds up to 10,000 strokes") }
                // The whole page's points, as the whole-page check counts them: a page is never pushed past it.
                guard drawing.strokes.reduce(0, { $0 + $1.points.count }) <= DrawingFormat.maxPoints else {
                    throw Problem.message("This drawing is too detailed to save; split it into two")
                }
                added = WritingLeaves.elements(try DrawingFormat.checked(DrawingData(width: drawing.width, height: drawing.height,
                                                                                      paper: drawing.paper, strokes: Array(tail))))
                ReaderWork.count("leafSavesAppended")
            }
        }
        let desired: [WritingElement]
        var raw: [WritingElement] = []
        if let added {
            let count = previous?.strokes.count ?? 0
            desired = Array(baseline.prefix(count)) + added + Array(baseline.dropFirst(count))
        } else {
            let empty = drawing.strokes.isEmpty && drawing.texts.isEmpty && drawing.shapes.isEmpty && drawing.tapes.isEmpty
            raw = WritingLeaves.elements(drawing)
            let checked = empty ? [] : WritingLeaves.elements(try DrawingFormat.checked(drawing))
            // Validation may round new canvas objects. An untouched loaded object keeps its exact
            // body (and therefore its immutable identity), including imported sub-point precision.
            let loaded = Set(baseline.map(\.id)), matched = WritingLeaves.matchingCanvas(raw, among: baseline)
            desired = zip(matched, checked).map { before, after in loaded.contains(before.id) ? before : after }
        }
        if let history {
            let snapshot = history.capture(drawing, baseline: baseline)
            guard snapshot.elements.count == desired.count else { throw Problem.message("The canvas identities are still arriving") }
            let wanted = zip(snapshot.elements, desired).map { original, checked in WritingElement(id: original.id, kind: checked.kind, body: checked.body) }
            return try writeLeafSnapshot(leaf, page: page, baseline: baseline, wanted: wanted, history: history, geometry: geometry, saving: saving, pieces: rows)
        }
        var fresh: [WritingElement] = [], kept: [WritingElement] = [], removed: [String] = []
        var pointers: [String: [String]] = [:]
        if let added {
            // Only the new strokes are new; nothing was taken away.
            fresh = added; kept = desired
        } else {
            var savedReplacements: [String: [String]] = [:]
            for (before, after) in zip(raw, desired) {
                if let ids = replaces[before.body] ?? replaces[after.body] { savedReplacements[after.body, default: []] += ids }
            }
            var left = Dictionary(grouping: baseline, by: { $0.kind + "|" + $0.body })
            for element in desired {
                let key = element.kind + "|" + element.body
                if var matches = left[key], !matches.isEmpty { kept.append(matches.removeFirst()); left[key] = matches }
                else { fresh.append(element); kept.append(element) }
            }
            removed = left.values.flatMap { $0.filter { LeafWritingHistory.kinds.contains($0.kind) }.map(\.id) }
            pointers = Dictionary(fresh.compactMap { e in savedReplacements[e.body].map { (e.id, $0) } }, uniquingKeysWith: { a, _ in a })
        }
        let made = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
            elements: fresh, noteUID: leaf.noteUID, replaces: pointers, device: device)
        made.pageUID = page
        made.sessionUID = leaf.sessionUID
        made.pageGeometryJSON = geometry?.json
        if !fresh.isEmpty || geometry != nil { context.insert(made) }
        let replacedIDs = Set(pointers.values.flatMap { $0 })
        _ = appendLeafRemovals(removed, place: leaf.uid) { replacedIDs.contains($0) ? made.uid : nil }
        announceWritingSave(place: leaf.uid)
        if saving { do { try context.save() } catch { context.rollback(); throw SaveFailed(reason: error.localizedDescription) } }
        // The box still contains everything it saved, including an element erased concurrently.
        // Keeping those IDs prevents its next save from adding that old ink under new IDs.
        return kept
    }

    private func writeLeafSnapshot(_ leaf: WritingLeaf, page: String, baseline: [WritingElement], wanted: [WritingElement],
                                   history: LeafWritingHistory, geometry: WritingLeaves.Geometry?, saving: Bool, pieces rows: [WritingPiece]) throws -> [WritingElement] {
        let pieces = leafRowsAccepted(leaf, rows).filter { $0.pageUID == page }
        let owners = Dictionary(pieces.flatMap { p in p.elementList.map { ($0.id, p.uid) } }, uniquingKeysWith: { a, _ in a })
        let existing = Dictionary(pieces.flatMap(\.elementList).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for e in wanted { if let old = existing[e.id], old != e { throw Problem.message("An immutable canvas identity changed its content") } }
        let observed = Set(baseline.map(\.id))
        // A copy may have observed ink withheld by a standing erase before its piece arrived.
        // Its absent baseline IDs must not become additions during a later canvas save.
        let ids = Set(wanted.map(\.id)), fresh = wanted.filter { existing[$0.id] == nil && !observed.contains($0.id) }
        let absent = baseline.filter { existing[$0.id] == nil }
        // Only durable proved copy seeds can inherit a foreign erase after completion.
        var copiedOwners: [String: String] = [:], erasuresByNote: [String: [WritingElement]] = [:]
        // (A journal day's own page has no copy seed, which is a note's piece: nothing of the study is read for it.)
        if !absent.isEmpty, journalOwnRows(leaf, pieces: rows) == nil {
            // The study's erase sources worked out once, not again for each seed piece (lane speed-audit-11).
            let sources = acceptedLeafRuleSources()
            for piece in sources.rows where piece.placeUID == leaf.uid {
                guard let note = piece.noteUID, piece.sourceRecordUID == "leaf-copy-seed/" + note else { continue }
                for e in piece.elementList { copiedOwners[e.id] = note }
                erasuresByNote[note] = sources.erasedElements(excludingNote: note)
            }
        }
        let withheld = absent.filter { copiedOwners[$0.id] != nil }
        func ancestors(_ id: String, seen: Set<String> = []) -> [String] {
            guard !seen.contains(id) else { return [] }
            if existing[id] != nil || observed.contains(id) {
                // A leaf-only copy has no frozen Drawing to replay. Retain both its observed
                // identity and the actual erase roots that withheld that body when copied.
                let erased = withheld.first { $0.id == id }.map { e in
                    (copiedOwners[id].flatMap { erasuresByNote[$0] } ?? []).filter { $0.body == e.body }.map(\.id)
                } ?? []
                return [id] + erased
            }
            return (history.replacements[id] ?? []).flatMap { ancestors($0, seen: seen.union([id])) }
        }
        let pointers = Dictionary(uniqueKeysWithValues: fresh.map { ($0.id, Array(Set((history.replacements[$0.id] ?? []).flatMap { ancestors($0) })).sorted()) })
        // This place's, and before the new piece is in the context: with writing pending, the study-wide
        // index is worked out again from every piece (twice per save, on the main thread, 2026-11-04).
        let place = leaf.uid
        let placeChanges = fetch(WritingChange.self, #Predicate { $0.placeUID == place })
        // A journal day's own changes carry no migration source, and the index accepts every change without
        // one (`Coverage.accepts`): taken as they are, so a day's save doesn't build the index (lane journal).
        let changes = journalOwnRows(leaf, pieces: rows) != nil && placeChanges.allSatisfy({ $0.sourceRecordUID == nil })
            ? placeChanges : acceptedLeafChanges(placeChanges)
        let made = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000", elements: fresh,
            noteUID: leaf.noteUID, replaces: pointers, device: device)
        made.pageUID = page
        made.sessionUID = leaf.sessionUID
        made.pageGeometryJSON = geometry?.json
        if !fresh.isEmpty || geometry != nil { context.insert(made) }
        var links = Dictionary(pieces.flatMap { Array($0.replaces) }, uniquingKeysWith: { a, b in Array(Set(a + b)) })
        for (id, parents) in history.replacements { links[id] = Array(Set((links[id] ?? []) + parents)) }
        func related(_ descendant: String, to ancestor: String, seen: Set<String> = []) -> Bool {
            guard !seen.contains(descendant) else { return false }
            return (links[descendant] ?? []).contains { $0 == ancestor || related($0, to: ancestor, seen: seen.union([descendant])) }
        }
        let restored = Set(changes.filter { $0.action == "restore" }.compactMap(\.undoesUID))
        history.pendingRemovals = []
        // Undo owns only this box's removals. Another device's erase is never taken back.
        // Native callbacks may restore only part of a grouped erase first: take back the whole
        // row and retain its still-erased remainder under a new owned removal, atomically.
        for removal in changes where removal.action == "remove" && history.ownedRemovals.contains(removal.uid)
            && !restored.contains(removal.uid) && !Set(removal.elementIDs).isDisjoint(with: ids) {
            context.insert(WritingChange(placeUID: leaf.uid, action: "restore", undoes: removal.uid, device: device))
            let remaining = Set(removal.elementIDs).subtracting(ids)
            if !remaining.isEmpty {
                let next = WritingChange(placeUID: leaf.uid, action: "remove", elementIDs: remaining.sorted(),
                    byPiece: removal.byPieceUID, sourceRecordUID: removal.sourceRecordUID, device: device)
                context.insert(next); history.pendingRemovals.insert(next.uid)
            }
        }
        let removed = Set(baseline.filter { LeafWritingHistory.kinds.contains($0.kind) }.map(\.id)).subtracting(ids).sorted()
        history.pendingRemovals.formUnion(appendLeafRemovals(removed, place: leaf.uid) { id in
            let replacement = wanted.first { related($0.id, to: id) || related(id, to: $0.id) }
            return replacement.map { owners[$0.id] ?? made.uid }
        })
        announceWritingSave(place: leaf.uid)
        if saving { do { try context.save() } catch { context.rollback(); throw SaveFailed(reason: error.localizedDescription) } }
        return wanted
    }

    /// One action's erases and each replacement owner's removals stay separate. A standing erase
    /// (nil byPiece) must never be combined with a lasso/conversion replacement removal.
    private func appendLeafRemovals(_ ids: [String], place: String, owner: (String) -> String?) -> Set<String> {
        let groups = Dictionary(grouping: Set(ids), by: owner)
        var result = Set<String>()
        for (byPiece, elements) in groups {
            let removal = WritingChange(placeUID: place, action: "remove", elementIDs: elements.sorted(), byPiece: byPiece, device: device)
            context.insert(removal); result.insert(removal.uid)
        }
        return result
    }

    /// The chapter bar undoes its exact additions/removals, never another device's erases.
    @discardableResult func undoLeafWriting(_ leaf: WritingLeaf, page: String, undo: LeafStrokeUndo) throws -> LeafStrokeUndo {
        try requireHistoryNow()
        guard leaf.removedAt == nil, leaf.noteUID.flatMap(note)?.deletedAt == nil else { throw Problem.message("Restore this leaf before writing on it") }
        let pages = Set(undo.pages + [page])
        var inverse = LeafStrokeUndo(added: [], removals: [], pages: pages.sorted())
        let known = Set(leafRowsAccepted(leaf, writingPieces(place: leaf.uid)).filter { pages.contains($0.pageUID ?? "") }.flatMap { $0.elementList.map(\.id) })
        let changes = writingChanges(place: leaf.uid)
        let restored = Set(changes.filter { $0.action == "restore" }.compactMap(\.undoesUID))
        for removal in changes where removal.action == "remove" && undo.removals.contains(removal.uid) && !restored.contains(removal.uid)
            && Set(removal.elementIDs).isSubset(of: known) {
            context.insert(WritingChange(placeUID: leaf.uid, action: "restore", undoes: removal.uid, device: device))
            inverse.added += removal.elementIDs
        }
        let added = undo.added.filter(known.contains)
        if !added.isEmpty {
            let removal = WritingChange(placeUID: leaf.uid, action: "remove", elementIDs: added, device: device)
            context.insert(removal); inverse.removals.insert(removal.uid)
        }
        do { try context.save() } catch { context.rollback(); throw SaveFailed(reason: error.localizedDescription) }
        return inverse
    }
}

extension WritingLeaves {
    @MainActor static func exportRows(_ rows: [WritingLeaf], iso: (Date?) -> Any) -> [[String: Any]] {
        resolved(rows).map { leaf in
            ["id": leaf.uid, "resource": leaf.resource, "book": leaf.book, "chapter": leaf.chapter,
             "after_verse": leaf.afterVerse, "order": leaf.order, "kind": leaf.kind, "title": leaf.title,
             "note_id": leaf.noteUID ?? NSNull(), "session_id": leaf.sessionUID ?? NSNull(), "min_height": leaf.minHeight,
             "source_hash": leaf.sourceHash, "quote": leaf.quote, "context_before": leaf.contextBefore, "context_after": leaf.contextAfter,
             "created_at": iso(leaf.createdAt), "updated_at": iso(leaf.updatedAt), "device": leaf.device, "removed_at": iso(leaf.removedAt)]
                // A study board's zone or open area (lane study-board-zones): only there, so every other
                // leaf's row is as it was.
                .merging(onBoard(leaf) ? ["board_id": String(leaf.resource.dropFirst(StudyBoards.resourcePrefix.count)), "chapters": StudyBoards.decodeChapters(leaf.chaptersJSON)] : [:]) { a, _ in a }
        }
    }

    /// A journal day's own leaf (lane journal): the sermon's leaf of a record whose uid names a day.
    static func ofJournal(_ leaf: WritingLeaf) -> Bool { leaf.kind == "sermon" && JournalDays.isJournal(leaf.sessionUID) }

    static let boardKinds: Set<String> = [StudyBoards.zoneKind, StudyBoards.openAreaKind]
    /// A leaf that is a study board's zone or open area.
    static func onBoard(_ leaf: WritingLeaf) -> Bool { boardKinds.contains(leaf.kind) && leaf.resource.hasPrefix(StudyBoards.resourcePrefix) }

    /// A zone's or open area's row from an archive (lane study-board-zones): kind zone or board,
    /// `after_verse` 0, a "board:<id>" resource (and the same `board_id` when the row names one), an open
    /// area's uid the one its board gives, a zone's chapters whole numbers of 1 or more starting at its
    /// `chapter`. A row an older build exported (it went in `book_study`, without `board_id` or
    /// `chapters`) is taken too, a zone's chapters then its first chapter, so that archive still restores.
    /// Anything else is refused, so nothing is half-imported. Nil: not a board's row.
    static func boardRow(_ row: [String: Any]) -> (board: String, chapters: [Int])? {
        guard let id = row["id"] as? String, !id.isEmpty, let kind = row["kind"] as? String, boardKinds.contains(kind),
              let resource = row["resource"] as? String, resource.hasPrefix(StudyBoards.resourcePrefix),
              row["after_verse"] as? Int == 0, let chapter = row["chapter"] as? Int else { return nil }
        let board = String(resource.dropFirst(StudyBoards.resourcePrefix.count))
        guard !board.isEmpty, (row["board_id"] as? String).map({ $0 == board }) ?? (row["board_id"] == nil) else { return nil }
        if kind == StudyBoards.openAreaKind {
            guard id == StudyBoards.openAreaUID(board), chapter == 0, (row["chapters"] as? [Int] ?? []).isEmpty else { return nil }
            return (board, [])
        }
        var chapters = row["chapters"] as? [Int] ?? []
        if chapters.isEmpty, chapter > 0 { chapters = [chapter] }
        guard !chapters.isEmpty, chapters.allSatisfy({ $0 > 0 }), chapters.min() == chapter else { return nil }
        return (board, chapters)
    }
    /// A study board's zone or open area is taken by its own rule (`boardRow`), from `board_writing` or
    /// (an older build's archive) `book_study`.
    @MainActor static func importRows(_ rows: [[String: Any]], context: ModelContext) throws {
        var have = Dictionary(resolved(try context.fetch(FetchDescriptor<WritingLeaf>())).map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        for row in rows {
            guard let id = row["id"] as? String, !id.isEmpty,
                  let book = row["book"] as? String, let chapter = row["chapter"] as? Int,
                  let verse = row["after_verse"] as? Int,
                  verse > 0 || (verse == 0 && chapter == 0 && book.isEmpty && row["kind"] as? String == "sermon" && (row["session_id"] as? String).map { SermonScroll.leafUID($0) == id } == true)
                    || boardRow(row) != nil,
                  let created = WebImport.date(row["created_at"]), let updated = WebImport.date(row["updated_at"]) else {
                throw StudyActions.Problem.message("A leaf in the archive cannot be read")
            }
            let order = row["order"] as? Double ?? 0, height = row["min_height"] as? Double ?? 0
            guard order.isFinite, height.isFinite, height >= 0 else { throw StudyActions.Problem.message("A leaf has an invalid size or order") }
            let anchor = Anchor(resource: row["resource"] as? String ?? StudyBible.id, book: book, chapter: chapter, start: verse, end: verse,
                sourceHash: row["source_hash"] as? String ?? "", quote: row["quote"] as? String ?? "", startOffset: 0, endOffset: 0,
                contextBefore: row["context_before"] as? String ?? "", contextAfter: row["context_after"] as? String ?? "")
            // Additive import never overwrites an existing identity. Verified restore starts fresh.
            guard have[id] == nil else { continue }
            let leaf = WritingLeaf(uid: id, anchor: anchor, noteUID: row["note_id"] as? String,
                title: row["title"] as? String ?? "", at: created, device: row["device"] as? String ?? "")
            leaf.updatedAt = updated; leaf.order = order; leaf.kind = row["kind"] as? String ?? "note"
            leaf.minHeight = height; leaf.sessionUID = row["session_id"] as? String; leaf.removedAt = WebImport.date(row["removed_at"])
            if let place = boardRow(row) {
                leaf.boardUID = place.board
                leaf.chaptersJSON = StudyBoards.encodeChapters(place.chapters)
            }
            context.insert(leaf); have[id] = leaf
        }
    }
}

/// One overflow rule for the mouse, Pencil and typed boxes. Every new page has its source's
/// width, paper and scale; no later page is consumed or rescaled. IDs survive a queue retry.
enum LeafContinuation {
    /// Where a continuation joins a page that never grew past the old limit, and how tall each later
    /// band of an overflow is. Every continuation stored before lane tall-pages was laid out by it,
    /// so it stays the old limit whatever the tallest page becomes.
    static let limit = Double(DrawingFormat.oldMaxHeight)

    /// Where a page's continuations are laid out, in its units: at the old limit, or at the page's
    /// own height once it has been grown past that (`height` as `WritingLeaves.drawing` reads it).
    static func join(height: Int) -> Double { max(limit, Double(height)) }

    /// Where a source page's own band ends when writing overflows it (`StrokeOps.paginateLeaf`,
    /// `textParts`); later bands are `limit` each.
    /// - A page no taller than the old limit: the old limit, as ever.
    /// - A tall page with a continuation: its own height, where that continuation is laid out.
    /// - A tall page with none: the tallest page; what overflows that makes a continuation, and the
    ///   page is kept that tall in the same save (`grown`), so the new page joins where the split was.
    /// `height`: the page's as `WritingLeaves.drawing` reads it; `continues`: some page names it as
    /// the page it continues.
    static func reach(height: Int, continues: Bool) -> Double {
        guard height > DrawingFormat.oldMaxHeight else { return limit }
        return continues ? Double(height) : Double(DrawingFormat.maxHeight)
    }

    /// The source page's geometry once writing has overflowed its `reach`: as tall as the reach when
    /// that is past the old limit (a tall page), so its continuation joins where the split was; a
    /// page that never grew is left exactly as it was (its continuation joins at the old limit).
    static func grown(_ geometry: WritingLeaves.Geometry, reach: Double) -> WritingLeaves.Geometry {
        guard reach > limit else { return geometry }
        var next = geometry; next.height = max(next.height, min(DrawingFormat.maxHeight, Int(reach)))
        return next
    }

    /// Which band a text line whose top is at `y` belongs to (0: the source page), and that band's top.
    static func band(_ y: Double, reach: Double) -> (index: Int, top: Double) {
        guard y >= reach else { return (0, 0) }
        let n = Int(floor((y - reach) / limit))
        return (n + 1, reach + Double(n) * limit)
    }

    /// The last band something reaching down to `lowest` touches (a point exactly on a boundary
    /// belongs to the band above it).
    static func lastBand(_ lowest: Double, reach: Double) -> Int {
        lowest <= reach ? 0 : max(1, Int(ceil((lowest - reach) / limit)))
    }
    static func page(source: String, geometry: WritingLeaves.Geometry, index: Int, id: UUID) -> (String, WritingLeaves.Geometry) {
        guard index > 0 else { return (source, geometry) }
        func uid(_ n: Int) -> String {
            var hex = Array(WritingRule.contentUID(["leaf-continuation", source, id.uuidString, String(n)]).prefix(32))
            hex[12] = "5"; hex[16] = "8"
            let h = String(hex)
            return String(h.prefix(8)) + "-" + String(h.dropFirst(8).prefix(4)) + "-" + String(h.dropFirst(12).prefix(4))
                + "-" + String(h.dropFirst(16).prefix(4)) + "-" + String(h.dropFirst(20))
        }
        var next = geometry; next.height = 100; next.continuationOf = index == 1 ? source : uid(index - 1)
        return (uid(index), next)
    }
}

// MARK: Lane w1-ink: a body as a key, hashed on a few of its bytes

/// A piece's kind and body as a dictionary key (`WritingLeaves.matchingCanvas`, the canvas forms kept in
/// `WritingBodies`). Two keys are equal when their kinds and bodies are equal, as two `kind + "|" + body` strings
/// were, so a match finds what it found before. What differs is the hash: a stroke's body is a few kilobytes, and
/// hashing every byte of every body, three times a save on a page of 450 strokes, was most of the save (2026-11-28).
/// The hash takes the body's length and 96 of its bytes (the first, middle and last 32); bodies that share them
/// are told apart by comparing them whole, which is far cheaper than hashing them.
///
/// The bytes are the body's UTF-8 as kept: a body read back from the study is the same code units it was saved
/// with, so two equal bodies hash alike. (Two bodies with the same characters in different Unicode forms, which
/// `String ==` calls equal, are told apart here; no save makes such a pair, and if one came the piece would be
/// matched by its canvas form or kept as a new piece, never lost.)
struct BodyKey: Hashable {
    let kind: String
    let body: String
    private let print: Int

    init(_ kind: String, _ body: String) {
        self.kind = kind
        self.body = body
        var body = body
        print = body.withUTF8 { Self.fingerprint($0) }
    }

    /// The length and the three samples, through the standard library's hasher (fast in every build).
    static func fingerprint(_ bytes: UnsafeBufferPointer<UInt8>) -> Int {
        var hasher = Hasher()
        let count = bytes.count, sample = 32
        hasher.combine(count)
        let raw = UnsafeRawBufferPointer(bytes)
        if count <= 3 * sample {
            hasher.combine(bytes: raw)
        } else {
            let middle = count / 2 - sample / 2
            hasher.combine(bytes: UnsafeRawBufferPointer(rebasing: raw[0..<sample]))
            hasher.combine(bytes: UnsafeRawBufferPointer(rebasing: raw[middle..<(middle + sample)]))
            hasher.combine(bytes: UnsafeRawBufferPointer(rebasing: raw[(count - sample)..<count]))
        }
        return hasher.finalize()
    }

    static func == (a: BodyKey, b: BodyKey) -> Bool {
        a.print == b.print && a.kind == b.kind && sameBytes(a.body, b.body)
    }

    /// The bodies' UTF-8 compared whole, as the fingerprint hashes them. A native string's bytes are contiguous,
    /// so this is one memcmp; `utf8.elementsEqual` walked them byte by byte, and in a debug build that made the
    /// match slower than the old whole-body hashing (InkSpeedTests, 2026-11-28).
    static func sameBytes(_ a: String, _ b: String) -> Bool {
        let fast: Bool?? = a.utf8.withContiguousStorageIfAvailable { pa in
            b.utf8.withContiguousStorageIfAvailable { pb in
                pa.count == pb.count && (pa.count == 0 || memcmp(pa.baseAddress!, pb.baseAddress!, pa.count) == 0)
            }
        }
        if let known = fast ?? nil { return known }
        return a.utf8.count == b.utf8.count && a.utf8.elementsEqual(b.utf8)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(print)
        hasher.combine(kind)
    }
}
// end w1-ink
