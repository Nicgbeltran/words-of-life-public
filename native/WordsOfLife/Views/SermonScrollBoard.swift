import Foundation
import PencilKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The scroll's native board: its cells (printed verses, gaps and pages), the one ink overlay above
/// them, and the pen's begin and lift. Compiled into the Mac logic tests (SermonScrollTests).
@MainActor final class SermonScrollCell: InkBaseView {
    var block: SermonScrollBoardLayout.Block?
    let art = LeafArtLayer()
    #if os(macOS)
    override var isFlipped: Bool { true }
    #endif
    func show(_ block: SermonScrollBoardLayout.Block, model: AppModel, dark: Bool) {
        self.block = block; frame = block.frame
        #if os(macOS)
        wantsLayer = true; let backing = layer!
        setAccessibilityIdentifier(block.text == nil ? "sermonScrollWriting/" + block.page : "sermonScrollVerse/" + block.page)
        setAccessibilityLabel(block.anchor?.reference ?? "Sermon writing"); setAccessibilityElement(true)
        #else
        let backing = layer
        isOpaque = false; backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = block.text == nil ? "sermonScrollWriting/" + block.page : "sermonScrollVerse/" + block.page
        accessibilityLabel = block.anchor?.reference ?? "Sermon writing"
        #endif
        // A verse's ink is drawn by the board's one overlay above every cell (SermonScrollInkOverlay):
        // ink hanging below its verse would be painted over by the next cell's paper here.
        if art.superlayer == nil { backing.addSublayer(art) }
        art.frame = bounds
        art.isHidden = block.drawing == nil
        if let d = block.drawing { art.show(d, width: bounds.width, drawingWidth: Double(d.width), dark: dark, scale: 2, background: false) }
        #if os(macOS)
        needsDisplay = true
        #else
        setNeedsDisplay()
        #endif
    }
    #if os(macOS)
    override func draw(_ dirtyRect: NSRect) { drawText() }
    #else
    override func draw(_ rect: CGRect) { drawText() }
    #endif
    private func drawText() {
        guard let block, let t = block.text else { return }
        let glyphs = NSRange(location: 0, length: t.manager.numberOfGlyphs)
        #if os(macOS)
        NSGraphicsContext.current?.cgContext.setAlpha(block.dim ? 0.4 : 1)
        #else
        UIGraphicsGetCurrentContext()?.setAlpha(block.dim ? 0.4 : 1)
        #endif
        t.manager.drawBackground(forGlyphRange: glyphs, at: .zero); t.manager.drawGlyphs(forGlyphRange: glyphs, at: .zero)
    }
}

/// Every printed verse's ink, in one layer above all the cells, placed through each verse block's
/// own TextKit geometry, as the Bible reader draws it: ink always shows where it was drawn, over a
/// gap's or a page's paper too, whatever the cells' order or the scroll's direction (review round 8).
@MainActor final class SermonScrollInkOverlay: InkBaseView {
    private var layers: [String: InkStrokesLayer] = [:]
    /// Every inked verse block's strokes (board coordinates): what the overlay draws where it is near.
    private(set) var drawn: [String: [InkArt]] = [:]
    private var extents: [String: CGRect] = [:]
    private var dark = false
    /// Where bitmaps are kept: nil keeps every one (the Mac); on iOS the screen and a margin.
    #if os(macOS)
    private var near: CGRect?
    #else
    private var near: CGRect? = .zero  // until visible() says where the screen is
    #endif
    /// The verse blocks whose bitmap layers exist now, for the logic tests.
    var layerIDs: Set<String> { Set(layers.keys) }
    #if os(macOS)
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif
    func show(_ blocks: [SermonScrollBoardLayout.Block], model: AppModel, dark: Bool) {
        #if os(macOS)
        wantsLayer = true
        guard let backing = layer else { return }
        #else
        let backing = layer
        isOpaque = false; backgroundColor = .clear; isUserInteractionEnabled = false
        #endif
        _ = backing
        // Each chapter's ink is fetched once per layout, not once per printed verse.
        var chapters: [String: [ScriptureInk]] = [:]
        var shown: [String: [InkArt]] = [:]
        for block in blocks where block.text != nil {
            guard let anchor = block.anchor else { continue }
            let key = anchor.book + "|" + String(anchor.chapter)
            let inks = chapters[key] ?? Self.shownInks(book: anchor.book, chapter: anchor.chapter, model: model)
            chapters[key] = inks
            let marks = Self.marks(block, inks: inks, model: model)
            if !marks.isEmpty { shown[block.id] = marks }
        }
        drawn = shown; self.dark = dark
        extents = shown.mapValues { InkStrokesLayer.bounds($0) }
        for id in layers.keys where shown[id] == nil { layers.removeValue(forKey: id)?.removeFromSuperlayer() }
        for id in layers.keys { layers[id]?.show(shown[id] ?? [], dark: dark, scale: 2) }
        reveal(near)
    }
    /// Keeps bitmap layers only for ink near `area` (nil: all), building them as they come near,
    /// so a long scroll on iOS holds a few bitmaps; what is drawn is the same.
    func reveal(_ area: CGRect?) {
        near = area
        #if os(macOS)
        guard let backing = layer else { return }
        #else
        let backing = layer
        #endif
        for (id, marks) in drawn {
            let wanted = area.map { extents[id]?.intersects($0) ?? false } ?? true
            if wanted, layers[id] == nil {
                let layer = InkStrokesLayer(); backing.addSublayer(layer); layers[id] = layer
                layer.show(marks, dark: dark, scale: 2)
            } else if !wanted, let layer = layers.removeValue(forKey: id) {
                layer.removeFromSuperlayer()
            }
        }
    }
    /// A printed verse's ink in board coordinates (the block's geometry has the block's origin).
    /// A chapter's ink as the reader shows it: none whose saved place no longer agrees with the
    /// words (UnanchoredMarks, as `chapterInk` filters), so the scroll neither draws nor erases it.
    static func shownInks(book: String, chapter: Int, model: AppModel) -> [ScriptureInk] {
        let inks = model.actions.inks(book: book, chapter: chapter)
        guard let words = model.library.chapter(book, chapter) else { return inks }
        return inks.filter { !UnanchoredMarks.isUnanchored($0.anchor, in: words, ink: true) }
    }

    static func marks(_ block: SermonScrollBoardLayout.Block, inks: [ScriptureInk], model: AppModel) -> [InkArt] {
        guard block.text != nil, let anchor = block.anchor, let g = block.geometry else { return [] }
        var marks: [InkArt] = []
        for i in inks where i.start == anchor.start {
            guard let at = g.place(verse: i.start, offset: i.startOffset) else { continue }
            let placed = PlacedInk(id: i.uid, verse: i.start, offset: i.startOffset, strokes: model.actions.drawnStrokes(i), kind: i.inkKind, endVerse: i.end, endOffset: i.endOffset)
            marks += ScriptureInkLayer.strokes(of: placed, at: at, in: g).map { InkArt(stroke: $0) }
        }
        return marks
    }
}

@MainActor final class SermonScrollBoard: InkBaseView {
    weak var model: AppModel?
    var session = ""; var input: SermonScrollInput?; var dark = false
    let layout = SermonScrollBoardLayout()
    var cells: [String: SermonScrollCell] = [:]
    var listenButtons: [String: StretchListenButton] = [:]
    let inkOverlay = SermonScrollInkOverlay()
    var begun: (SermonScrollStroke, SermonScrollBoardLayout.Block)?
    var points: [[Double]] = []
    /// The tool this go began with: a go ends as it began, whatever is chosen meanwhile.
    private var goTool = SermonScrollTool.pen
    /// The eraser's or the lasso's path while it's under the Pencil.
    private let trail = CAShapeLayer()
    private var trailPath: [CGPoint] = []
    /// What the lasso holds, and the view that shows and carries it.
    struct Taken { var block: String; var place: String; var id: String; var stroke: DrawingData.Stroke }
    private(set) var taken: [Taken] = []
    let lifted = SermonScrollLifted()
    private var layoutKey: [AnyHashable] = []
    private var lastJump: String?
    #if os(macOS)
    var field: NSTextField?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    #else
    weak var scroll: UIScrollView?
    let canvas = PageCanvas()
    private var pencilTap: UIPencilInteraction?
    private var toolBeforeEraser = SermonScrollTool.pen
    /// The Pencil's double tap: to the eraser and back, as in the drawing box and on the Bible.
    func togglePencilEraser() {
        guard let input else { return }
        if input.tool == .eraser { input.tool = toolBeforeEraser } else { toolBeforeEraser = input.tool; input.tool = .eraser }
    }
    struct PencilBegin {
        var at: Date; var value: (SermonScrollStroke, SermonScrollBoardLayout.Block)?
        var offset: CGPoint
        /// The tool it began with: PencilKit hands a stroke over up to half a second after the lift.
        var tool: SermonScrollTool
    }
    var pencilBegun: [PencilBegin] = []
    #endif
    /// What the layout reads.
    private static func key(_ model: AppModel, _ session: String, _ width: CGFloat, _ dark: Bool) -> [AnyHashable] {
        [session, width, dark, model.revision, model.writingRevision, model.inkRevision, model.scrollRevision, model.scriptureFontSize, model.sermonScrollJump ?? ""]
    }
    /// SwiftUI asked again: a new layout only if what it reads changed. Choosing a pen or a colour never makes one.
    func update(_ model: AppModel, _ session: String, _ input: SermonScrollInput, _ width: CGFloat, _ dark: Bool) {
        let key = Self.key(model, session, width, dark)
        if key == layoutKey || (Self.onlyWritingMoved(key, layoutKey) && drawJustKept(input)) {
            if key != layoutKey { layoutKey = key; layOutSoon(model, session, input, width, dark) }
            self.input = input
            #if os(iOS)
            useTool()
            #endif
            if input.tool != .lasso, !taken.isEmpty { letGo() }
            return
        }
        input.justKept = []
        configure(model, session, input, width, dark)
    }
    /// Only `scrollRevision` moved.
    private static func onlyWritingMoved(_ a: [AnyHashable], _ b: [AnyHashable]) -> Bool {
        a.count == b.count && a.indices.allSatisfy { $0 == 6 || a[$0] == b[$0] }
    }
    /// Strokes just kept, drawn on their pages as they are: reading every leaf again after each lift
    /// took the main thread 0.2 s a stroke (more on the iPad), under the next stroke. False when one
    /// has no page showing here, which takes a new layout.
    private func drawJustKept(_ input: SermonScrollInput) -> Bool {
        let kept = input.justKept
        guard !kept.isEmpty else { return false }
        let places = kept.map { stroke in layout.blocks.firstIndex { $0.page == stroke.page && $0.drawing != nil && $0.text == nil && ($0.leaf == nil || $0.leaf == stroke.leafUID) } }
        guard !places.contains(where: { $0 == nil }) else { return false }
        input.justKept = []
        for (stroke, place) in zip(kept, places) {
            guard let i = place else { continue }
            layout.blocks[i].drawing?.strokes.append(stroke.stroke)
            let block = layout.blocks[i]
            if let cell = cells[block.id] { cell.show(block, model: model!, dark: dark) }
        }
        return true
    }
    /// The full layout (a page that has grown, a new stretch), once writing pauses.
    private func layOutSoon(_ model: AppModel, _ session: String, _ input: SermonScrollInput, _ width: CGFloat, _ dark: Bool) {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            while input.busy { try? await Task.sleep(for: .seconds(0.5)); if Task.isCancelled { return } }
            self.configure(model, session, input, width, dark)
        }
    }
    private var settling: Task<Void, Never>?
    /// What's written shows as kept before the eraser or the lasso reads the pages.
    private func layOutNowIfWaiting() {
        guard settling != nil, let model, let input else { return }
        settling?.cancel(); settling = nil
        configure(model, session, input, frame.width, dark)
    }
    func configure(_ model: AppModel, _ session: String, _ input: SermonScrollInput, _ width: CGFloat, _ dark: Bool) {
        settling?.cancel(); settling = nil
        if self.session != session { lastJump = nil }
        self.model = model; self.session = session; self.input = input; self.dark = dark
        input.model = model; input.session = session
        input.deleteLassoed = { [weak self] in self?.deleteTaken() }
        #if os(iOS)
        useTool()
        #endif
        if input.tool != .lasso, !taken.isEmpty { letGo() }
        guard !input.busy, let sermon = model.actions.sermon(session) else { return }
        layoutKey = Self.key(model, session, width, dark)
        if !taken.isEmpty { letGo() }
        layout.prepare(model: model, sermon: sermon, width: width, dark: dark)
        frame.size = CGSize(width: width, height: layout.height)
        #if os(macOS)
        for block in layout.blocks {
            let cell = cells[block.id] ?? SermonScrollCell(frame: .zero)
            if cell.superview == nil { addSubview(cell) }; cells[block.id] = cell; cell.show(block, model: model, dark: dark)
        }
        let live = Set(layout.blocks.map(\.id))
        for id in cells.keys.filter({ !live.contains($0) }) { cells.removeValue(forKey: id)?.removeFromSuperview() }
        // Above every cell, always the last subview (the typed field, when there is one, above it).
        inkOverlay.frame = bounds
        if inkOverlay.superview == nil || subviews.last(where: { $0 !== field && $0 !== lifted }) !== inkOverlay {
            inkOverlay.removeFromSuperview()
            if let field, field.superview === self { addSubview(inkOverlay, positioned: .below, relativeTo: field) } else { addSubview(inkOverlay) }
        }
        if lifted.superview == nil || subviews.last !== lifted { lifted.removeFromSuperview(); addSubview(lifted) }
        inkOverlay.show(layout.blocks, model: model, dark: dark)
        placeListens()
        if let jump = model.sermonScrollJump, jump != lastJump, let block = layout.blocks.first(where: { $0.page == jump }) { scrollToVisible(block.frame); lastJump = jump }
        #else
        scroll?.contentSize = frame.size
        if canvas.superview == nil {
            addSubview(inkOverlay)
            addSubview(canvas)
            canvas.onBegin = { [weak self] point in guard let self, let point else { return }; self.begin(self.convert(point, from: self.canvas))
                self.pencilBegun.append(.init(at: .now, value: self.begun, offset: self.canvas.frame.origin, tool: self.goTool))
            }
            canvas.onProgress = { [weak self] point in guard let self else { return }; self.traced(self.convert(point, from: self.canvas)) }
            canvas.onStrokes = { [weak self] strokes in self?.pencil(strokes) }
            canvas.onIdle = { [weak self] in guard let self, let input = self.input else { return }; input.writing = false; self.endTrail(); _ = input.flush(); self.visible() }
            canvas.takes = { [weak self] type, point in
                guard let self, let model = self.model, let input = self.input else { return false }
                let here = self.convert(point, from: self.canvas)
                guard model.historyIsNow, type == .pencil || model.scriptureInk.fingerDraws || ScriptureInks.fingerIsPencil else { return false }
                if !self.lifted.isHidden, self.lifted.frame.contains(here) { return false }
                return input.tool == .eraser || input.tool == .lasso || self.layout.target(here, model: model, session: self.session) != nil
            }
            addSubview(lifted)
            lifted.onMoved = { [weak self] delta in self?.putDown(by: delta) }
            lifted.onLift = { [weak self] in self?.hideTaken() }
        }
        if let scroll { canvas.attach(to: scroll) }
        if pencilTap == nil {
            let tap = UIPencilInteraction(); tap.delegate = self; addInteraction(tap); pencilTap = tap
        }
        inkOverlay.frame = bounds
        inkOverlay.show(layout.blocks, model: model, dark: dark)
        placeListens()
        bringSubviewToFront(lifted)
        visible()
        if let jump = model.sermonScrollJump, jump != lastJump, let block = layout.blocks.first(where: { $0.page == jump }) { scroll?.scrollRectToVisible(block.frame, animated: false); lastJump = jump }
        #endif
        writeDump()
    }
    private func writeDump() {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["WOL_SERMON_SCROLL_DUMP"], let model else { return }
        let pieces = model.actions.sermonPieces(session)
        let rows: [[String: Any]] = layout.blocks.map { b in
            var row: [String: Any] = ["id": b.id, "page": b.page, "leaf": b.leaf as Any? ?? NSNull(), "verse": b.anchor?.start ?? 0,
             "book": b.anchor?.book ?? "", "printed": b.text != nil, "x": b.frame.minX, "y": b.frame.minY,
             "width": b.frame.width, "height": b.frame.height]
            if let anchor = b.anchor, let glyph = b.geometry?.place(verse: anchor.start, offset: 0) {
                row["firstGlyph"] = [glyph.origin.x - b.frame.minX, glyph.origin.y - b.frame.minY, glyph.em]
            }
            return row
        }
        let kept: [[String: Any]] = pieces.map { piece in
            let strokes = piece.elementList.compactMap { element -> DrawingData.Stroke? in
                if piece.placeKind == "words", let ink = element.value(InkStroke.self) {
                    return .init(tool: ink.tool ?? "pen", color: ink.color, size: ink.width, points: ink.points)
                }
                return element.kind == "stroke" ? element.value(DrawingData.Stroke.self) : nil
            }
            let bounds = WritingLeaves.bounds(DrawingData(height: 100, paper: "plain", strokes: strokes))
            return ["id": piece.uid, "kind": piece.placeKind, "page": piece.pageUID ?? "", "elements": piece.elementList.count,
                "resource": piece.resource, "verse": piece.start, "note": piece.noteUID as Any? ?? NSNull(),
                "widths": strokes.map(\.size), "bounds": bounds.map { [$0.minX, $0.minY, $0.maxX, $0.maxY] } ?? []]
        }
        let data: [String: Any] = ["session": session, "blocks": rows, "pending": input?.pending.count ?? 0,
            "pieces": kept]
        if let bytes = try? JSONSerialization.data(withJSONObject: data) { try? bytes.write(to: URL(fileURLWithPath: path), options: .atomic) }
        #endif
    }
    /// One ▶︎ per stretch with a moment, right-aligned in its row above the stretch (decision 175).
    /// On iOS under the ink overlay and the canvas, which take no touch in a row (no stroke begins there).
    private func placeListens() {
        let shown = layout.listens.compactMap { row in row.seconds.map { (row, $0) } }
        let live = Set(shown.map(\.0.stretch))
        for id in listenButtons.keys.filter({ !live.contains($0) }) { listenButtons.removeValue(forKey: id)?.removeFromSuperview() }
        for (row, seconds) in shown {
            let button = listenButtons[row.stretch] ?? StretchListenButton(frame: .zero)
            listenButtons[row.stretch] = button
            #if os(macOS)
            if button.superview == nil { addSubview(button) }
            #else
            if button.superview == nil { insertSubview(button, belowSubview: inkOverlay) }
            #endif
            let session = self.session
            button.show(seconds, id: "scroll-listen/" + row.stretch) { [weak self] in self?.model?.listenToSermon(session, from: seconds) }
            let w = min(row.frame.width, button.fittingWidth)
            button.frame = CGRect(x: row.frame.maxX - w, y: row.frame.minY + 2, width: w, height: row.frame.height - 4)
        }
    }
    func begin(_ point: CGPoint) {
        goTool = .pen; begun = nil; points = []
        guard let model, model.historyIsNow, let input else { return }
        goTool = input.tool
        if goTool == .eraser || goTool == .lasso {
            letGo(); layOutNowIfWaiting()
            points = [[point.x, point.y, 0.5]]; startTrail(point); input.writing = true
            return
        }
        begun = layout.target(point, model: model, session: session)
        points = [[point.x, point.y, 0.5]]
        input.writing = begun != nil
    }
    func finish(_ stroke: DrawingData.Stroke) {
        guard let model, let input else { return }
        if goTool == .eraser || goTool == .lasso {
            defer { input.writing = false; endTrail() }
            swept(stroke.points.map { CGPoint(x: $0[0], y: $0.count > 1 ? $0[1] : 0) }, tool: goTool)
            return
        }
        guard let begun else { return }
        defer { self.begun = nil; input.writing = false }
        let top = stroke.points.min(by: { $0[1] < $1[1] }).map { CGPoint(x: $0[0], y: $0[1]) }
        let routed = top.map { layout.route(top: $0, bounds: SermonScrollBoardLayout.bounds(stroke.points), begun: begun, model: model, session: begun.0.session) } ?? begun
        if goTool == .highlighter, routed.0.words {
            input.writing = false; highlight(stroke.points.map { CGPoint(x: $0[0], y: $0[1]) }, on: routed.1); return
        }
        let saved = Self.normalized(stroke, captured: routed)
        input.writing = false; input.pending.append(saved); _ = input.flush()
    }
    /// The highlighter's stroke across printed words: the words it crossed highlighted, as on the Bible.
    private func highlight(_ path: [CGPoint], on block: SermonScrollBoardLayout.Block) {
        guard let model, let input, let g = block.geometry, let a = block.anchor, let chapter = model.library.chapter(a.book, a.chapter),
              let range = g.text.crossed(by: [path], em: g.em), let span = g.span(range),
              let anchor = try? StudyActions.anchor(in: chapter, start: span.start, end: span.end, startOffset: span.startOffset, endOffset: span.endOffset) else { return }
        input.highlight(anchor, color: Self.highlightColor(input.markerColor, model: model), in: chapter)
    }
    /// A highlight's colour for the marker's preset: its own when a highlight can have it, else gold.
    static func highlightColor(_ preset: Int, model: AppModel) -> String {
        let colors = model.scriptureInk.tools.presets(.marker).colors
        let color = colors.indices.contains(preset) ? colors[preset] : "gold"
        return DrawingFormat.highlightColors.contains(color) ? color : "gold"
    }

    // MARK: The eraser and the lasso

    /// How near a stroke the eraser's path takes it, in points (the box's eraser's soft edge).
    static let eraserReach = 12.0

    /// A path ended: the eraser takes what it touched, the lasso what it holds.
    private func swept(_ path: [CGPoint], tool: SermonScrollTool) {
        guard let input, !path.isEmpty else { return }
        if tool == .eraser {
            let touched = erased(by: path)
            input.erase(touched.writing, highlights: touched.highlights)
        } else {
            take(path)
        }
    }
    /// Everything a path touches: leaf and gap writing (each stroke tested along its line, so a long
    /// diagonal isn't taken from the far side of its box), every verse's ink where it's drawn, and
    /// the highlights under the path on printed words. Called once, at the lift.
    func erased(by path: [CGPoint]) -> (writing: [(place: String, ids: [String])], highlights: [SermonScrollInput.HighlightStep]) {
        guard let model else { return ([], []) }
        typealias V = SIMD2<Double>
        let reach = Self.eraserReach
        let area = SermonScrollBoardLayout.bounds(path.map { [$0.x, $0.y] }).insetBy(dx: -reach - 30, dy: -reach - 30)
        // The path every few points, however far apart its samples came: it's tested against each
        // stroke's line, so it can't step over a stroke between two samples.
        var swept: [V] = []
        for (a, b) in zip(path, path.dropFirst() + [path[path.count - 1]]) {
            let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 4))
            for i in 0..<steps { swept.append(V(a.x + (b.x - a.x) * Double(i) / Double(steps), a.y + (b.y - a.y) * Double(i) / Double(steps))) }
        }
        func touches(_ points: [[Double]], extra: Double) -> Bool {
            let line = points.compactMap { $0.count >= 2 ? V($0[0], $0[1]) : nil }
            return swept.contains { PenGestures.nearPath($0, line, reach: reach + extra) }
        }
        var touch: [(place: String, ids: [String])] = [], seen = Set<String>(), chapters: [String: [ScriptureInk]] = [:], lit: [SermonScrollInput.HighlightStep] = [], lights: [String: [Mark]] = [:]
        for block in layout.blocks where block.frame.intersects(area) {
            if let leaf = block.leaf, block.drawing != nil, let target = model.actions.leaf(leaf) {
                let k = Double(block.frame.width) / Double(block.drawing?.width ?? 1000)
                let ids = model.actions.leafElements(target, page: block.page).filter { element in
                    if element.kind == "stroke", let s = element.value(DrawingData.Stroke.self) {
                        return touches(s.points.map { [$0[0] * k + block.frame.minX, $0[1] * k + block.frame.minY] }, extra: s.size * k / 2)
                    }
                    guard let box = WritingLeaves.bounds(element) else { return false }
                    let local = swept.map { CGPoint(x: ($0.x - block.frame.minX) / k, y: ($0.y - block.frame.minY) / k) }
                    return local.contains { box.insetBy(dx: -12, dy: -12).contains($0) }
                }.map(\.id)
                if !ids.isEmpty { touch.append((leaf, ids)) }
            }
        }
        // Ink is drawn where it was written, over gaps and pages too (the overlay).
        for verse in layout.blocks where verse.text != nil {
            guard let anchor = verse.anchor, let g = verse.geometry else { continue }
            let key = anchor.book + "|" + String(anchor.chapter)
            let inks = chapters[key] ?? SermonScrollInkOverlay.shownInks(book: anchor.book, chapter: anchor.chapter, model: model)
            chapters[key] = inks
            for ink in inks where ink.start == anchor.start && !seen.contains(ink.uid) {
                guard let at = g.place(verse: ink.start, offset: ink.startOffset) else { continue }
                let visible = Set(model.actions.drawnStrokes(ink))
                let ids = model.actions.writingPieces(place: ink.uid).flatMap(\.elementList).filter { element in
                    guard let saved = element.value(InkStroke.self), visible.contains(saved) else { return false }
                    return touches(saved.drawn(origin: at.origin, em: at.em).points, extra: 0)
                }.map(\.id)
                if !ids.isEmpty { seen.insert(ink.uid); touch.append((ink.uid, ids)) }
            }
        }
        // Only a path that touched no writing or ink takes highlights, and only under the words it
        // passed over, word by word (wiping a circle off a highlighted verse keeps the highlight).
        guard touch.isEmpty else { return (touch, []) }
        var words = Set<String>()
        for block in layout.blocks where block.text != nil && block.frame.intersects(area) {
            guard let anchor = block.anchor, let g = block.geometry, let chapter = model.library.chapter(anchor.book, anchor.chapter),
                  !SermonScrollBoardLayout.highlights(verse: anchor.start, in: chapter, model: model, cache: &lights).isEmpty else { continue }
            for p in swept where block.frame.contains(CGPoint(x: p.x, y: p.y)) {
                guard let word = g.wordUnder(CGPoint(x: p.x, y: p.y)), words.insert("\(word.verse)|\(word.start)").inserted,
                      let crossed = try? StudyActions.anchor(in: chapter, start: word.verse, end: word.verse, startOffset: word.start, endOffset: word.end),
                      let action = try? model.actions.erasing(crossed, in: chapter).action else { continue }
                lit.append(.init(action: action, anchor: crossed, color: nil))
            }
        }
        return (touch, lit)
    }
    /// The writing a loop holds (the box's rule, `DrawingSelection.encloses`), in the leaves and gaps
    /// it reaches. Ink on printed words stays on its words.
    func take(_ loop: [CGPoint]) {
        guard let model, let input else { return }
        typealias V = SIMD2<Double>
        let ring = loop.map { V($0.x, $0.y) }, area = SermonScrollBoardLayout.bounds(loop.map { [$0.x, $0.y] })
        var held: [Taken] = []
        for block in layout.blocks where block.frame.intersects(area) {
            guard let leaf = block.leaf, block.drawing != nil, let target = model.actions.leaf(leaf) else { continue }
            let k = Double(block.frame.width) / Double(block.drawing?.width ?? 1000)
            for element in model.actions.leafElements(target, page: block.page) where element.kind == "stroke" {
                guard var s = element.value(DrawingData.Stroke.self) else { continue }
                s.points = s.points.map { p in var p = p; p[0] = p[0] * k + block.frame.minX; p[1] = p[1] * k + block.frame.minY; return p }
                s.size *= k
                if DrawingSelection.encloses(ring, points: s.points.compactMap { $0.count >= 2 ? V($0[0], $0[1]) : nil }) {
                    held.append(.init(block: block.id, place: leaf, id: element.id, stroke: s))
                }
            }
        }
        taken = held; input.lassoed = held.count
        guard !held.isEmpty else { lifted.isHidden = true; return }
        lifted.show(held.map(\.stroke), dark: dark, in: bounds)
    }
    /// Drops what the lasso holds; it stays where it was.
    func letGo() {
        taken = []; input?.lassoed = 0; lifted.isHidden = true
        showAllTaken()
    }
    func deleteTaken() {
        let touch = Dictionary(grouping: taken, by: \.place).map { (place: $0.key, ids: $0.value.map(\.id)) }
        letGo(); input?.erase(touch)
    }
    /// The lift of a drag: the held strokes leave their page for the carried copy.
    private func hideTaken() {
        input?.writing = true
        for (id, strokes) in Dictionary(grouping: taken, by: \.block) {
            guard let cell = cells[id], let block = cell.block, var drawing = block.drawing else { continue }
            let k = Double(block.frame.width) / Double(drawing.width), gone = strokes.map(\.stroke.points)
            drawing.strokes.removeAll { s in
                gone.contains { g in g.count == s.points.count && zip(g, s.points).allSatisfy { abs(($0[0] - block.frame.minX) / k - $1[0]) < 0.01 && abs(($0[1] - block.frame.minY) / k - $1[1]) < 0.01 } }
            }
            cell.art.show(drawing, width: cell.bounds.width, drawingWidth: Double(drawing.width), dark: dark, scale: 2, background: false)
        }
    }
    private func showAllTaken() {
        for cell in cells.values { if let d = cell.block?.drawing { cell.art.show(d, width: cell.bounds.width, drawingWidth: Double(d.width), dark: dark, scale: 2, background: false) } }
    }
    /// The put-down: each stroke goes to the block its top is over now, as a new stroke, then the old
    /// are taken off (`SermonScrollInput.move`). Past any block, nothing moves.
    func putDown(by delta: CGPoint) {
        guard let model, let input else { return }
        input.writing = false
        guard abs(delta.x) + abs(delta.y) >= 1 else { showAllTaken(); return }
        var adding: [SermonScrollStroke] = []
        for held in taken {
            var s = held.stroke
            s.points = s.points.map { p in var p = p; p[0] += delta.x; p[1] += delta.y; return p }
            guard let top = s.points.min(by: { $0[1] < $1[1] }).map({ CGPoint(x: $0[0], y: $0[1]) }),
                  let there = layout.target(top, model: model, session: session), !there.0.words || s.tool != "marker" else {
                model.message = "There’s no page there to move it to"; letGo(); return
            }
            var copy = Self.normalized(s, captured: there)
            if !copy.words { copy.replacing = [held.id] }
            adding.append(copy)
        }
        let removing = Dictionary(grouping: taken, by: \.place).map { (place: $0.key, ids: $0.value.map(\.id)) }
        letGo()
        input.move(adding: adding, removing: removing)
    }
    private func startTrail(_ point: CGPoint) {
        trailPath = [point]
        #if os(macOS)
        wantsLayer = true
        if trail.superlayer == nil { layer?.addSublayer(trail) }
        #else
        if trail.superlayer == nil { layer.addSublayer(trail) }
        #endif
        trail.frame = bounds; trail.zPosition = 10
        trail.fillColor = nil; trail.lineCap = .round; trail.lineJoin = .round
        trail.strokeColor = PlatformColor(hex: "#888888").withAlphaComponent(goTool == .eraser ? 0.25 : 0.9).cgColor
        trail.lineWidth = goTool == .eraser ? CGFloat(Self.eraserReach) : 1.5
        trail.lineDashPattern = goTool == .lasso ? [5, 4] : nil
        trail.path = nil; trail.isHidden = false
    }
    /// The Pencil moved: the trail follows while the eraser or the lasso is out.
    func traced(_ point: CGPoint) {
        guard goTool == .eraser || goTool == .lasso, !trailPath.isEmpty else { return }
        trailPath.append(point)
        if goTool == .eraser { rub(at: point) }
        let path = CGMutablePath(); path.addLines(between: trailPath)
        CATransaction.begin(); CATransaction.setDisableActions(true); trail.path = path; CATransaction.commit()
    }
    private func endTrail() { trailPath = []; trail.path = nil; trail.isHidden = true; rubbed = [:] }
    /// What the eraser has passed over shows as gone while it moves; the lift takes it for good
    /// (`erased(by:)`, which reads the same strokes). Pages only: a verse's ink goes at the lift.
    private var rubbed: [String: Set<Int>] = [:]
    private func rub(at point: CGPoint) {
        typealias V = SIMD2<Double>
        for (id, cell) in cells {
            guard let block = cell.block, var drawing = block.drawing, block.frame.insetBy(dx: -40, dy: -40).contains(point) else { continue }
            let k = Double(block.frame.width) / Double(drawing.width), here = V((point.x - block.frame.minX) / k, (point.y - block.frame.minY) / k)
            var gone = rubbed[id] ?? [], changed = false
            for (i, s) in drawing.strokes.enumerated() where !gone.contains(i) {
                let line = s.points.compactMap { $0.count >= 2 ? V($0[0], $0[1]) : nil }
                if PenGestures.nearPath(here, line, reach: Self.eraserReach / k + s.size / 2) { gone.insert(i); changed = true }
            }
            guard changed else { continue }
            rubbed[id] = gone
            drawing.strokes = drawing.strokes.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            cell.art.show(drawing, width: cell.bounds.width, drawingWidth: Double(drawing.width), dark: dark, scale: 2, background: false)
        }
    }
    static func normalized(_ stroke: DrawingData.Stroke, captured: (SermonScrollStroke, SermonScrollBoardLayout.Block)) -> SermonScrollStroke {
        SermonScrollBoardLayout.normalized(stroke, captured: captured)
    }
    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? {
        if field?.frame.contains(point) == true { return field }
        if !lifted.isHidden, lifted.frame.contains(point) { return self }
        return listenButtons.values.first { $0.frame.contains(point) } ?? self
    }
    /// Listen from 12:34 on any stretch with a moment.
    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard let seconds = layout.listenSeconds(at: p) else { return nil }
        let session = self.session
        return StretchListenButton.menu(seconds) { [weak self] in self?.model?.listenToSermon(session, from: seconds) }
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if input?.typing == true || event.modifierFlags.contains(.command) { goTool = .pen; begun = nil; points = []; type(at: p); return }
        if !lifted.isHidden, lifted.frame.contains(p) { carrying = p; hideTaken(); return }
        begin(p)
    }
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let carrying { lifted.carried = CGPoint(x: p.x - carrying.x, y: p.y - carrying.y); return }
        points.append([p.x, p.y, 0.5]); traced(p)
    }
    override func mouseUp(with event: NSEvent) {
        guard let model, let input else { return }
        if let start = carrying {
            let p = convert(event.locationInWindow, from: nil)
            carrying = nil; lifted.carried = .zero; putDown(by: CGPoint(x: p.x - start.x, y: p.y - start.y)); return
        }
        if goTool == .highlighter {
            let marker = model.scriptureInk.tools.presets(.marker)
            let color = marker.colors.indices.contains(input.markerColor) ? marker.colors[input.markerColor] : "gold"
            let size = marker.sizes.indices.contains(input.markerSize) ? marker.sizes[input.markerSize] : marker.currentSize
            finish(.init(tool: "marker", color: color, size: size, points: points)); return
        }
        finish(.init(tool: "pen", color: model.scriptureInk.color, size: model.scriptureInk.scrollPen.size, points: points))
    }
    override func keyDown(with event: NSEvent) {
        if !taken.isEmpty, event.keyCode == 51 || event.keyCode == 117 { deleteTaken(); return }
        super.keyDown(with: event)
    }
    private var carrying: CGPoint?
    private func type(at p: CGPoint) {
        guard let model, model.historyIsNow, input?.flush() != false, let (target, block) = layout.target(p, model: model, session: session), !target.words else { return }
        let field = NSTextField(frame: CGRect(x: p.x, y: p.y, width: min(350, bounds.width - p.x), height: 32))
        field.setAccessibilityIdentifier("sermonScrollText"); field.placeholderString = "Write here"; field.target = self; field.action = #selector(keepText); field.delegate = self
        self.field = field; typingTarget = (target, block, p); addSubview(field); window?.makeFirstResponder(field)
        input?.finishTyping = { [weak self] in self?.saveText() ?? true }
    }
    func captureText() {
        guard let field, let (target, block, point) = typingTarget else { return }
        let k = Double(block.drawing?.width ?? 1000) / Double(block.frame.width)
        let uid = input?.pendingText?.uid ?? UUID().uuidString.lowercased()
        input?.pendingText = SermonScrollText(uid: uid, session: target.session, page: target.page, anchor: target.anchor,
            x: (point.x - block.frame.minX) * k, y: (point.y - block.frame.minY) * k, text: field.stringValue,
            leafUID: target.leafUID, geometry: target.geometry)
    }
    private var typingTarget: (SermonScrollStroke, SermonScrollBoardLayout.Block, CGPoint)?
    @objc private func keepText() { _ = saveText() }
    private func saveText() -> Bool {
        guard let field, typingTarget != nil else { return true }
        captureText()
        guard input?.saveText() != false else { return false }
        field.removeFromSuperview(); self.field = nil; typingTarget = nil; input?.finishTyping = nil
        return true
    }
    #else
    func visible() {
        guard let scroll, let model else { return }
        if !canvas.writing && !canvas.awaitingStroke { canvas.frame = CGRect(origin: scroll.contentOffset, size: scroll.bounds.size) }
        let visible = CGRect(origin: scroll.contentOffset, size: scroll.bounds.size).insetBy(dx: 0, dy: -200)
        // Ink bitmaps only near the screen (rebuilt as they come near): same drawing, fewer layers.
        inkOverlay.reveal(CGRect(origin: scroll.contentOffset, size: scroll.bounds.size).insetBy(dx: -200, dy: -scroll.bounds.height))
        let blocks = layout.blocks.filter { $0.frame.intersects(visible) }
        let live = Set(blocks.map(\.id))
        for id in cells.keys.filter({ !live.contains($0) }) { cells.removeValue(forKey: id)?.removeFromSuperview() }
        for block in blocks {
            let cell = cells[block.id] ?? SermonScrollCell(frame: .zero)
            // Cells under the ink overlay, which is under the canvas: the stacking never depends on
            // the order cells were made in while scrolling.
            if cell.superview == nil { insertSubview(cell, belowSubview: inkOverlay) }; cells[block.id] = cell; cell.show(block, model: model, dark: dark)
        }
    }
    /// The canvas's tool for what's chosen; a stroke under the Pencil keeps what it began with.
    func useTool() {
        guard let model, let input, !canvas.writing else { return }
        let fingers = model.scriptureInk.fingerDraws || ScriptureInks.fingerIsPencil
        switch input.tool {
        case .pen: canvas.use(model.scriptureInk.scrollPen, em: 18, fingers: fingers, dark: dark)
        case .highlighter:
            let marker = model.scriptureInk.tools.presets(.marker)
            let color = marker.colors.indices.contains(input.markerColor) ? marker.colors[input.markerColor] : "gold"
            let size = marker.sizes.indices.contains(input.markerSize) ? marker.sizes[input.markerSize] : marker.currentSize
            canvas.use(marker: PKInkingTool(.marker, color: PencilConversion.inkColor(color), width: size), fingers: fingers, dark: dark)
        case .eraser, .lasso: canvas.use(marker: nil, fingers: fingers, dark: dark)
        }
    }
    func pencil(_ strokes: [PKStroke]) {
        guard let model, let input else { return }
        var previous: PencilBegin?
        for stroke in strokes {
            // The same creation-date matching as N1: a second stroke can begin before PencilKit
            // hands over the first, so its target must not replace the earlier capture.
            let index = pencilBegun.indices.min { abs(pencilBegun[$0].at.timeIntervalSince(stroke.path.creationDate)) < abs(pencilBegun[$1].at.timeIntervalSince(stroke.path.creationDate)) }
            guard let accepted = index.map({ pencilBegun[$0] }) ?? previous else { input.problem = "The Pencil stroke’s place is still arriving"; continue }
            if let index { pencilBegun.removeFirst(index + 1) }
            previous = accepted
            let offset = accepted.offset
            if accepted.tool == .eraser || accepted.tool == .lasso {
                // A path, never kept: what it touched or holds is taken at its lift.
                swept(stroke.path.map { $0.location.applying(stroke.transform) }.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) }, tool: accepted.tool)
                continue
            }
            // Drawn with nothing showing, it can only be an eraser's or a lasso's path.
            guard stroke.ink.color.cgColor.alpha > 0.1, let begun = accepted.value else { continue }
            // One measure for routing: the path's own points (they bound the drawn curve), its top as
            // the Mac takes it. `renderBounds` adds half the pen's width and sent a stroke near a gap's
            // top edge to the verse above.
            let path = stroke.path.map { $0.location.applying(stroke.transform) }.map { [Double($0.x + offset.x), Double($0.y + offset.y)] }
            let highest = path.min { $0[1] < $1[1] }
            let top = highest.map { CGPoint(x: $0[0], y: $0[1]) } ?? CGPoint(x: stroke.renderBounds.midX + offset.x, y: stroke.renderBounds.minY + offset.y)
            let captured = layout.route(top: top, bounds: SermonScrollBoardLayout.bounds(path), begun: begun, model: model, session: begun.0.session)
            let block = captured.1
            if accepted.tool == .highlighter, captured.0.words { highlight(path.map { CGPoint(x: $0[0], y: $0[1]) }, on: block); continue }
            let origin: CGPoint, scale: Double
            if captured.0.words, let anchor = captured.0.anchor, let at = block.geometry?.place(verse: anchor.start, offset: anchor.startOffset) {
                origin = at.origin; scale = 1 / Double(at.em)
            } else { origin = block.frame.origin; scale = Double(block.drawing?.width ?? 1000) / Double(block.frame.width) }
            input.pencils.append(.init(target: captured.0, bytes: PKDrawing(strokes: [stroke]).dataRepresentation(),
                originX: origin.x - offset.x, originY: origin.y - offset.y, scale: scale))
        }
        self.begun = nil; input.writing = canvas.writing || canvas.awaitingStroke; input.convertPencils()
        if !canvas.writing { endTrail() }
    }
    #endif
}

/// What the lasso holds: a copy of its strokes in a dashed box, carried by a drag and put down at the lift.
@MainActor final class SermonScrollLifted: InkBaseView {
    private let art = LeafArtLayer()
    private let edge = CAShapeLayer()
    var onLift: () -> Void = {}
    var onMoved: (CGPoint) -> Void = { _ in }
    private var home = CGRect.zero
    var carried = CGPoint.zero { didSet { frame = home.offsetBy(dx: carried.x, dy: carried.y) } }
    #if os(macOS)
    override var isFlipped: Bool { true }
    #endif
    func show(_ strokes: [DrawingData.Stroke], dark: Bool, in board: CGRect) {
        var box = SermonScrollBoardLayout.bounds(strokes.flatMap(\.points)).insetBy(dx: -12, dy: -12)
        box = box.intersection(board.insetBy(dx: -4000, dy: -4000))
        home = box; carried = .zero; frame = box
        let k = 1000 / max(1, Double(box.width))
        var d = DrawingData(height: Int(ceil(Double(box.height) * k)), paper: "plain", strokes: strokes.map { s in
            var s = s; s.size *= k; s.points = s.points.map { p in var p = p; p[0] = (p[0] - box.minX) * k; p[1] = (p[1] - box.minY) * k; return p }; return s
        })
        d.width = 1000
        #if os(macOS)
        wantsLayer = true; let backing = layer!
        #else
        let backing = layer; backgroundColor = .clear; isOpaque = false; isAccessibilityElement = true
        accessibilityIdentifier = "sermonScrollLassoed"
        if gestureRecognizers?.isEmpty ?? true { addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))) }
        #endif
        if art.superlayer == nil { backing.addSublayer(art); backing.addSublayer(edge) }
        art.frame = bounds; art.show(d, width: bounds.width, drawingWidth: 1000, dark: dark, scale: 2, background: false)
        edge.frame = bounds; edge.path = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 6, cornerHeight: 6, transform: nil)
        edge.fillColor = nil; edge.strokeColor = PlatformColor(hex: "#2f6fed").cgColor; edge.lineWidth = 1; edge.lineDashPattern = [6, 4]
        isHidden = false
    }
    #if os(iOS)
    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        let moved = pan.translation(in: superview)
        switch pan.state {
        case .began: onLift()
        case .changed: carried = moved
        case .ended: carried = .zero; onMoved(moved)
        case .cancelled, .failed: carried = .zero; onMoved(.zero)
        default: break
        }
    }
    #endif
}

#if os(iOS)
extension SermonScrollBoard: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) { visible() }
}
extension SermonScrollBoard: UIPencilInteractionDelegate {
    nonisolated func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        MainActor.assumeIsolated { togglePencilEraser() }
    }
}
#endif

#if os(macOS)
extension SermonScrollBoard: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) { captureText() }
}
#endif
