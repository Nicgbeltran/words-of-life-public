import CoreGraphics
import Foundation
import QuartzCore

/// Core Animation requests only visible tiles, on its drawing workers. A long leaf never makes
/// one giant bitmap, and neither a tile's pixels nor a measured view choose the page's height.
final class LeafArtLayer: CATiledLayer, @unchecked Sendable {
    private let drawingLock = NSLock()
    private var snapshot: (DrawingData, CGFloat, Bool, Bool)?
    override init() {
        super.init(); tileSize = CGSize(width: 512, height: 512); levelsOfDetail = 1; levelsOfDetailBias = 0
    }
    override init(layer: Any) {
        super.init(layer: layer)
        if let other = layer as? LeafArtLayer { other.drawingLock.lock(); snapshot = other.snapshot; other.drawingLock.unlock() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override class func fadeDuration() -> CFTimeInterval { 0 }

    func show(_ drawing: DrawingData, width: CGFloat, drawingWidth: Double, dark: Bool, scale: CGFloat, background: Bool = true) {
        drawingLock.lock(); snapshot = (drawing, width / CGFloat(max(1000, drawingWidth)), dark, background); drawingLock.unlock()
        contentsScale = scale; setNeedsDisplay()
    }
    override func draw(in cg: CGContext) {
        drawingLock.lock(); let value = snapshot; drawingLock.unlock()
        guard let (drawing, unit, dark, background) = value, unit > 0 else { return }
        cg.saveGState(); defer { cg.restoreGState() }
        #if os(macOS)
        if !contentsAreFlipped() { cg.translateBy(x: 0, y: bounds.height); cg.scaleBy(x: 1, y: -1) }
        #endif
        cg.scaleBy(x: unit, y: unit)
        HandwritingExport.paint(drawing, in: cg, scale: unit, revealTape: false, dark: dark, background: background)
    }
}
