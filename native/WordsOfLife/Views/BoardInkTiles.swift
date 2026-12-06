import QuartzCore
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The study board's ink as bitmap tiles (lane study-board-zones, the pitch's "Pictures at low zoom" and the
/// massive board's speed): each page on the board (a zone's first page at its place, Book notes' sheet) is a
/// tiled layer whose tiles Core Animation asks for only where they show, drawn off the main thread, kept
/// while the board pans and asked again only when the zoom crosses a level. A pan or a pinch moves one
/// transform; no stroke is drawn on the main thread. The board shows only pages near its view
/// (`StudyBoardPage.boardInkPages`), so a board of 107,068 strokes reads and draws only what's near.
struct BoardInkTiles {
    struct Placed: Equatable {
        var id: String
        /// The page's top left on the board, in board units.
        var origin: CGPoint
        var drawing: DrawingData
        /// Bumped when the study's writing changes: only then is the page compared and drawn again.
        var version: Int
        static func == (a: Placed, b: Placed) -> Bool { a.id == b.id && a.origin == b.origin && a.version == b.version }
    }
    let pages: [Placed]
    let zoom: CGFloat
    let pan: CGSize
    let dark: Bool

    /// Lays the pages' layers out in `container`: one tiled layer per page, kept by id; a page's drawing
    /// given again only when its version moved and it differs. The container's transform is the board's
    /// pan and zoom.
    @MainActor static func update(_ container: CALayer, pages: [Placed], zoom: CGFloat, pan: CGSize, dark: Bool, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var transform = CATransform3DMakeTranslation(pan.width, pan.height, 0)
        transform = CATransform3DScale(transform, zoom, zoom, 1)
        if !CATransform3DEqualToTransform(container.sublayerTransform, transform) { container.sublayerTransform = transform }
        var existing: [String: BoardTileLayer] = [:]
        for layer in container.sublayers ?? [] { if let tile = layer as? BoardTileLayer { existing[tile.pageID] = tile } }
        var wanted = Set<String>()
        for page in pages {
            wanted.insert(page.id)
            let tile = existing[page.id] ?? {
                let made = BoardTileLayer(pageID: page.id)
                container.addSublayer(made)
                return made
            }()
            tile.show(page, dark: dark, scale: scale)
        }
        for (id, layer) in existing where !wanted.contains(id) { layer.removeFromSuperlayer() }
    }
}

/// One page's ink, tiled. Its bounds are the page's rectangle joined with its ink's (ink past a zone's edge
/// shows where it went), in board units; tiles draw only the strokes they cross.
final class BoardTileLayer: CATiledLayer, @unchecked Sendable {
    let pageID: String
    private let lock = NSLock()
    private var shown: (drawing: DrawingData, boxes: [CGRect], ink: CGRect, dark: Bool)?
    private var version = -1
    private var origin = CGPoint.zero

    init(pageID: String) {
        self.pageID = pageID
        super.init()
        tileSize = CGSize(width: 512, height: 512)
        // From an eighth of the page's size up to four times (the board's 10%–200% at a 2x screen).
        levelsOfDetail = 6
        levelsOfDetailBias = 3
        anchorPoint = .zero
        isOpaque = false
    }
    override init(layer: Any) {
        let other = layer as? BoardTileLayer
        pageID = other?.pageID ?? ""
        super.init(layer: layer)
        if let other { other.lock.lock(); shown = other.shown; other.lock.unlock() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override class func fadeDuration() -> CFTimeInterval { 0 }

    /// Takes the page at its place; draws it again only when its version moved and it changed.
    @MainActor func show(_ page: BoardInkTiles.Placed, dark: Bool, scale: CGFloat) {
        if contentsScale != scale { contentsScale = scale }
        lock.lock(); let same = shown.map { $0.dark == dark } ?? false; lock.unlock()
        if page.version != version || !same {
            lock.lock(); let old = shown?.drawing; lock.unlock()
            version = page.version
            if old != page.drawing || !same {
                let boxes = page.drawing.strokes.map { s -> CGRect in
                    var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
                    for p in s.points where p.count > 1 { minX = min(minX, p[0]); maxX = max(maxX, p[0]); minY = min(minY, p[1]); maxY = max(maxY, p[1]) }
                    guard minX.isFinite else { return .null }
                    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -s.size, dy: -s.size)
                }
                var ink = CGRect(x: 0, y: 0, width: page.drawing.width, height: page.drawing.height)
                for box in boxes where !box.isNull { ink = ink.union(box) }
                for box in page.drawing.texts.map(DrawingTexts.bounds) + page.drawing.shapes.map(DrawingShapes.bounds) + page.drawing.tapes.map(DrawingTape.bounds) {
                    ink = ink.union(box)
                }
                ink = ink.integral
                lock.lock(); shown = (page.drawing, boxes, ink, dark); lock.unlock()
                bounds = CGRect(origin: .zero, size: ink.size)
                setNeedsDisplay()
            }
        }
        lock.lock(); let ink = shown?.ink ?? .zero; lock.unlock()
        let at = CGPoint(x: page.origin.x + ink.minX, y: page.origin.y + ink.minY)
        if position != at { position = at }
    }

    override func draw(in cg: CGContext) {
        lock.lock(); let value = shown; lock.unlock()
        guard let value else { return }
        cg.saveGState(); defer { cg.restoreGState() }
        #if os(macOS)
        if !contentsAreFlipped() { cg.translateBy(x: 0, y: bounds.height); cg.scaleBy(x: 1, y: -1) }
        #endif
        // Page units from the ink's corner; only what this tile crosses.
        let clip = cg.boundingBoxOfClipPath.offsetBy(dx: value.ink.minX, dy: value.ink.minY)
        cg.translateBy(x: -value.ink.minX, y: -value.ink.minY)
        var part = value.drawing
        part.strokes = zip(value.drawing.strokes, value.boxes).compactMap { stroke, box in box.isNull || box.intersects(clip) ? stroke : nil }
        HandwritingExport.paint(part, in: cg, scale: max(0.05, cg.ctm.a), revealTape: false, dark: value.dark, background: false)
    }
}

#if os(iOS)
/// The tiles' host on the iPad: touches pass through it.
struct BoardInkTilesView: UIViewRepresentable {
    let tiles: BoardInkTiles
    final class Host: UIView {
        let container = CALayer()
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            container.anchorPoint = .zero
            layer.addSublayer(container)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() { super.layoutSubviews(); container.frame = bounds }
    }
    func makeUIView(context: Context) -> Host { Host() }
    func updateUIView(_ host: Host, context: Context) {
        BoardInkTiles.update(host.container, pages: tiles.pages, zoom: tiles.zoom, pan: tiles.pan, dark: tiles.dark,
                             scale: host.window?.screen.scale ?? UIScreen.main.scale)
    }
}
#else
/// The tiles' host on the Mac: clicks pass through it.
struct BoardInkTilesView: NSViewRepresentable {
    let tiles: BoardInkTiles
    final class Host: NSView {
        let container = CALayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            // A layer-hosting view (its layer set before `wantsLayer`): AppKit leaves the layer's geometry alone,
            // and the root's is flipped so the board's y runs down, as on the iPad.
            let root = CALayer()
            root.isGeometryFlipped = true
            layer = root
            wantsLayer = true
            container.anchorPoint = .zero
            root.addSublayer(container)
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); container.frame = bounds }
    }
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ host: Host, context: Context) {
        BoardInkTiles.update(host.container, pages: tiles.pages, zoom: tiles.zoom, pan: tiles.pan, dark: tiles.dark,
                             scale: host.window?.backingScaleFactor ?? 2)
    }
}
#endif
