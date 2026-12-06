import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// TextKit owns the printed verse geometry, just as on the Bible. Sizes come from the parent's width.
@MainActor final class SermonScrollBoardLayout {
    final class TextBlock {
        let layout: ChapterLayout; let manager = NSLayoutManager(); let container: NSTextContainer; let storage: NSTextStorage
        init(chapter: Library.Chapter, marks: [Mark] = [], width: CGFloat, size: CGFloat, dark: Bool) {
            layout = ChapterLayout(chapter: chapter, marks: marks, notes: [], fontSize: size, dark: dark, byVerse: true)
            container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            storage = NSTextStorage(attributedString: layout.text); storage.addLayoutManager(manager); manager.addTextContainer(container)
            manager.ensureLayout(for: container)
        }
        var height: CGFloat { ceil(manager.usedRect(for: container).height) + 8 }
    }
    struct Block {
        var id: String; var frame: CGRect; var page: String; var anchor: Anchor?
        var text: TextBlock?; var drawing: DrawingData?; var leaf: String?; var dim = false
        var pageGeometry: WritingLeaves.Geometry? = nil
        var geometry: InkGeometry? { text.map { InkGeometry(layout: $0.layout, manager: $0.manager, container: $0.container, origin: frame.origin) } }
    }
    var blocks: [Block] = []
    /// The ▶︎ "12:34" rows (decision 175): while the sermon has a recording, one above every stretch,
    /// so a stretch's first writing or a new recording never moves the scroll under the pen; a ▶︎
    /// only where the stretch has a moment. Not blocks: no stroke begins in them, so a tap only plays.
    struct Listen: Equatable { var stretch: String; var seconds: Double?; var frame: CGRect }
    var listens: [Listen] = []
    var moments = ListeningStretchMoments()
    static let listenRow: CGFloat = 26
    var height: CGFloat = 400
    private var texts: [String: TextBlock] = [:]
    func prepare(model: AppModel, sermon: SermonSession, width offeredWidth: CGFloat, dark: Bool) {
        // The writing column is capped and centred, as a reading column is: at most 1000 points, so
        // a page's 1000 units are never fewer than its points and the finest pen the Bible offers
        // (1 point, `DrawingTools.penRange`, `ballRange`, `pencilRange`) is always a size the format
        // keeps. Drops, gaps and printed verses all take the same column, so routing agrees.
        let width = Self.columnWidth(offeredWidth), size = CGFloat(model.scriptureFontSize)
        let left = Self.columnLeft(boardWidth: offeredWidth, column: width)
        var y: CGFloat = 20, result: [Block] = [], last: Anchor?
        let stretches = model.actions.sermonStretches(sermon)
        moments = model.actions.listeningStretches(sermon, length: model.listeningLength(sermon), stretches: stretches)
        let reserving = SermonRecordings.momentRecording(model.actions.recording(of: sermon)) != nil
        var listened: [Listen] = []
        func listen(_ stretch: String) {
            guard reserving, !listened.contains(where: { $0.stretch == stretch }) else { return }
            listened.append(Listen(stretch: stretch, seconds: moments.byStretch[stretch], frame: CGRect(x: left, y: y, width: width, height: Self.listenRow)))
            y += Self.listenRow
        }
        let initial = stretches.first { $0.uid == "start" }?.pages ?? []
        let continuingPages = Set(Set(stretches.flatMap { $0.pages.map(\.leaf) }).flatMap { uid in
            model.actions.leaf(uid).map { model.actions.leafPageGeometries($0).values.compactMap(\.continuationOf) } ?? []
        })
        var drawn = Set<String>(), chapterMarks: [String: [Mark]] = [:]
        func pages(_ pages: [SermonScroll.Page], extending: Bool) {
            for p in pages where drawn.insert(p.leaf + "/" + p.uid).inserted {
                let anchor = model.actions.leaf(p.leaf).map { model.actions.sermonLeafAnchor($0) }
                let scale = width / CGFloat(p.drawing.width)
                let lowest = WritingLeaves.bounds(p.drawing)?.maxY ?? 0
                // A page that continues ends at its join: the old 6000-unit limit, or its own height once
                // grown past that (LeafContinuation.join, as PageWritings.roomOffsets lays it out).
                let units = continuingPages.contains(p.uid) ? CGFloat(LeafContinuation.join(height: p.drawing.height)) : max(CGFloat(p.drawing.height), lowest + (extending && p.uid == pages.last?.uid ? 350 : 8))
                let h = units * scale
                result.append(Block(id: p.leaf + "/" + p.uid, frame: CGRect(x: left, y: y, width: width, height: h), page: p.uid,
                    anchor: anchor.flatMap { $0.start > 0 ? $0 : nil }, drawing: p.drawing, leaf: p.leaf,
                    pageGeometry: WritingLeaves.Geometry(p.drawing, continuationOf: model.actions.leaf(p.leaf).flatMap { model.actions.leafPageGeometries($0)[p.uid]?.continuationOf })))
                y += h
            }
        }
        func gap(_ page: String, extending: Bool) {
            let leaf = SermonScroll.leafUID(sermon.uid, anchor: last), units = extending ? 350 : 40
            let drawing = DrawingData(height: max(100, units), paper: "plain", strokes: [])
            result.append(Block(id: "blank/" + leaf + "/" + page, frame: CGRect(x: left, y: y, width: width, height: CGFloat(units) * width / 1000),
                page: page, anchor: last, drawing: drawing, leaf: model.actions.leaf(leaf) == nil ? nil : leaf,
                pageGeometry: WritingLeaves.Geometry(drawing)))
            y += CGFloat(units) * width / 1000
        }
        func printPassage(_ ref: PassageRef, id: String, dim: Bool, writing: [SermonScroll.Page], extending: Bool) {
            for chapterNumber in ref.chapter...max(ref.chapter, ref.endChapter ?? ref.chapter) {
                guard let chapter = model.library.chapter(ref.book, chapterNumber) else { continue }
                let verses = chapter.verses.filter { !$0.missing && (chapterNumber != ref.chapter || $0.number >= (ref.verse ?? 1)) &&
                    (chapterNumber != (ref.endChapter ?? ref.chapter) || $0.number <= (ref.endVerse ?? (ref.verse == nil || ref.endChapter != nil ? chapter.verses.last?.number ?? $0.number : ref.verse!))) }
                for verse in verses {
                    let anchor = try? StudyActions.anchor(in: chapter, start: verse.number, end: verse.number)
                    let marks = Self.highlights(verse: verse.number, in: chapter, model: model, cache: &chapterMarks)
                    let marked = marks.map { "\($0.uid)\($0.color)\($0.startOffset)\($0.endOffset)" }.joined()
                    let key = "\(chapter.sha256)|\(verse.number)|\(width)|\(size)|\(dark)|\(marked)"
                    let printed = texts[key] ?? TextBlock(chapter: .init(book: chapter.book, chapter: chapter.chapter, sha256: chapter.sha256, verses: [verse]), marks: marks, width: width, size: size, dark: dark)
                    texts[key] = printed
                    result.append(Block(id: id + "/verse/\(chapterNumber)/\(verse.number)", frame: CGRect(x: left, y: y, width: width, height: printed.height),
                        page: id, anchor: anchor, text: printed, dim: dim))
                    last = anchor; y += printed.height
                    let attached = writing.filter { page in
                        guard let leaf = model.actions.leaf(page.leaf) else { return false }
                        let a = model.actions.sermonLeafAnchor(leaf)
                        return a.book == ref.book && a.chapter == chapterNumber && a.start == verse.number
                    }
                    let tail = extending && chapterNumber == (ref.endChapter ?? ref.chapter) && verse.number == verses.last?.number
                    if attached.isEmpty { gap(id, extending: tail) } else { pages(attached, extending: tail) }
                }
            }
        }
        if let main = sermon.mainPassage {
            listen("start")
            printPassage(main, id: "start", dim: false, writing: initial, extending: stretches.allSatisfy { $0.uid == "start" })
        }
        if stretches.isEmpty && sermon.mainPassage == nil { gap("start", extending: true) }
        for stretch in stretches {
            let tail = stretch.uid == stretches.last?.uid
            listen(stretch.uid)
            if let verse = stretch.verse { printPassage(verse.passage, id: stretch.uid, dim: stretch.removed, writing: stretch.pages, extending: tail) }
            pages(stretch.pages, extending: tail)
            if stretch.uid == "start", sermon.mainPassage == nil, stretch.pages.isEmpty { gap("start", extending: tail) }
        }
        blocks = result; listens = listened; height = max(400, y)
        if texts.count > 512 { texts = texts.filter { key, _ in key.contains("|\(width)|\(size)|\(dark)") } }
    }
    /// The moment of the stretch at a point (its ▶︎ row or any of its blocks): the Mac's right-click.
    func listenSeconds(at point: CGPoint) -> Double? {
        if let row = listens.first(where: { $0.frame.contains(point) }) { return row.seconds ?? moments.byStretch[row.stretch] }
        guard let block = blocks.last(where: { $0.frame.minY <= point.y }), block.frame.contains(point) else { return nil }
        return moments.moment(page: block.page)
    }
    func target(_ point: CGPoint, model: AppModel, session: String) -> (SermonScrollStroke, Block)? {
        guard let block = blocks.last(where: { $0.frame.minY <= point.y }), block.frame.contains(point) else { return nil }
        let empty = DrawingData.Stroke(tool: "pen", color: model.scriptureInk.color, size: model.scriptureInk.inkPen.size, points: [])
        if let g = block.geometry, let word = g.wordUnder(point), let chapter = model.library.chapter(block.anchor?.book ?? "", block.anchor?.chapter ?? 0),
           let anchor = try? StudyActions.anchor(in: chapter, start: word.verse, end: word.verse, startOffset: word.start, endOffset: word.end) {
            return (.init(session: session, page: block.page, anchor: anchor, words: true, stroke: empty), block)
        }
        guard block.drawing != nil else { return nil }
        return (.init(session: session, page: block.page, anchor: block.anchor, words: false, stroke: empty,
            leafUID: block.leaf, geometry: block.pageGeometry), block)
    }
}

extension SermonScrollBoardLayout {
    /// The highlights on a printed verse, each chapter's read once per layout.
    static func highlights(verse: Int, in chapter: Library.Chapter, model: AppModel, cache: inout [String: [Mark]]) -> [Mark] {
        let key = chapter.book + "|" + String(chapter.chapter)
        let marks = cache[key] ?? {
            let book = chapter.book, number = chapter.chapter
            let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
            return model.actions.liveMarks(#Predicate { $0.book == book && $0.chapter == number && $0.resource == studyBibleID })
                .filter { !UnanchoredMarks.isUnanchored($0.anchor, in: chapter) }
        }()
        cache[key] = marks
        return marks.filter { $0.anchor.start <= verse && $0.anchor.end >= verse }
    }
    /// The widest writing column, in points: 1000 units of page for each point at most (the finest
    /// pen offered is 1 point; DrawingFormat keeps sizes from 1 unit).
    static let maxColumn: CGFloat = 1000
    static func columnWidth(_ boardWidth: CGFloat) -> CGFloat { min(maxColumn, max(200, boardWidth - 40)) }
    static func columnLeft(boardWidth: CGFloat, column: CGFloat) -> CGFloat { max(20, ((boardWidth - column) / 2).rounded(.down)) }
    /// The points' bounds (board coordinates), nil-safe for an empty path.
    static func bounds(_ points: [[Double]]) -> CGRect {
        let xs = points.compactMap { $0.first }, ys = points.compactMap { $0.count > 1 ? $0[1] : nil }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return .null }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
    /// Where a lifted stroke goes, from its whole path, as N3's `destination` decides
    /// (PageWritingLayer.swift): ink begun on the words stays ink on them, whatever block its top
    /// rises into (a circle round a first-line word, review round 8); writing goes into the
    /// writing block its top is in only when the whole path sits inside that block's width (below
    /// its foot is fine: the page grows); anything else is ink on a printed verse the path reaches
    /// or comes within two lines of. Nothing is clamped. Farther from any verse (a margin stroke far
    /// down a long page) it keeps the block it began in, and SermonScrollInput keeps it aside whole
    /// in its own stretch, where it is drawn and can be erased (review round 7).
    func route(top: CGPoint, bounds: CGRect, begun: (SermonScrollStroke, Block), model: AppModel, session: String) -> (SermonScrollStroke, Block) {
        let atTop = target(top, model: model, session: session)
        if begun.0.words {
            // Decided by where it began, as N3's `destination` decides: never the block above.
            // Its own verse's words at the top (a better word for the anchor); a top reaching the
            // verse above (a tall circle where the gap is 22 pt) never moves it there (round 9).
            if let atTop, atTop.0.words, atTop.1.id == begun.1.id { return atTop }
            return begun
        }
        if let atTop, atTop.0.words { return atTop }
        if let atTop, !bounds.isNull, bounds.minX >= atTop.1.frame.minX, bounds.maxX <= atTop.1.frame.maxX,
           bounds.minY >= atTop.1.frame.minY { return atTop }
        return words(near: bounds, model: model, session: session) ?? begun
    }
    /// How far a path may be from a printed verse and still be ink on it: about two lines of text.
    static func wordsReach(fontSize: Double) -> CGFloat { CGFloat(max(fontSize, 8)) * 3 }
    /// Ink on the printed verse the path overlaps most, else the nearest within `wordsReach`, on the
    /// word nearest its middle there (nil when no verse is that close). Ink farther from its word
    /// would be drawn where no cell shows it, out of the eraser's reach, over later verses on the Bible.
    private func words(near bounds: CGRect, model: AppModel, session: String) -> (SermonScrollStroke, Block)? {
        guard !bounds.isNull else { return nil }
        let middle = CGPoint(x: bounds.midX, y: bounds.midY), reach = bounds.insetBy(dx: -0.5, dy: -0.5)
        let near = bounds.insetBy(dx: -Self.wordsReach(fontSize: model.scriptureFontSize), dy: -Self.wordsReach(fontSize: model.scriptureFontSize))
        func overlap(_ b: Block) -> CGFloat { let r = b.frame.intersection(reach); return r.isNull ? 0 : r.width * r.height }
        func distance(_ b: Block) -> CGFloat {
            let f = b.frame
            return hypot(max(f.minX - middle.x, 0, middle.x - f.maxX), max(f.minY - middle.y, 0, middle.y - f.maxY))
        }
        let verses = blocks.filter { $0.text != nil && $0.anchor != nil && $0.frame.intersects(near) }
            .sorted { (-overlap($0), distance($0), $0.frame.minY) < (-overlap($1), distance($1), $1.frame.minY) }
        let empty = DrawingData.Stroke(tool: "pen", color: model.scriptureInk.color, size: model.scriptureInk.inkPen.size, points: [])
        for block in verses {
            guard let g = block.geometry, let a = block.anchor, let chapter = model.library.chapter(a.book, a.chapter) else { continue }
            let f = block.frame
            let inside = CGPoint(x: min(max(middle.x, f.minX), f.maxX), y: min(max(middle.y, f.minY), f.maxY))
            guard let word = g.word(at: inside),
                  let anchor = try? StudyActions.anchor(in: chapter, start: word.verse, end: word.verse, startOffset: word.start, endOffset: word.end) else { continue }
            return (.init(session: session, page: block.page, anchor: anchor, words: true, stroke: empty), block)
        }
        return nil
    }
    static func normalized(_ stroke: DrawingData.Stroke, captured: (SermonScrollStroke, Block)) -> SermonScrollStroke {
        var (saved, block) = captured
        saved.uid = UUID().uuidString.lowercased()
        if saved.words, let anchor = saved.anchor, let g = block.geometry, let at = g.place(verse: anchor.start, offset: anchor.startOffset) {
            let ink = ScriptureInkLayer.kept(stroke, from: at)
            var d = stroke; d.points = ink.points; d.size = ink.width
            saved.stroke = d
        } else {
            let scale = Double(block.drawing?.width ?? 1000) / Double(block.frame.width)
            var d = stroke; d.points = stroke.points.map { p in var p = p; p[0] = (p[0] - block.frame.minX) * scale; p[1] = (p[1] - block.frame.minY) * scale; return p }; d.size *= scale
            saved.stroke = d
        }
        return saved
    }
}
