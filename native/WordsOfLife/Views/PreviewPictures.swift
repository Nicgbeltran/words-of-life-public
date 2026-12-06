import CoreGraphics
import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A card's picture of a handwritten page (the top of what's written, DrawingPreview): painted once
/// on a worker and kept, so All notes and Your writing draw pictures, not a Canvas painting every
/// stroke on the main thread at every draw of the list (lane speed-audit-3: 2.5 s on his study).
@MainActor enum PreviewPictures {
    struct Key: Hashable {
        /// The card's id (the note, the drawing and the history mode, as DrawingPreview.of keys it).
        let id: String
        /// Which making of the preview (DrawingPreview.version): a page changed under its uid is painted again.
        let version: Int
        let dark: Bool
        /// Painted this wide, in pixels.
        var width = PreviewPictures.width
    }
    /// A card's width in pixels: 560 points at most, on a 2x screen.
    static let width = 1120
    /// How many pictures are kept (a card's about 2 MB, a thumbnail's a few KB): a screen of cards, and the next.
    static let most = 64

    private static var kept: [Key: CGImage] = [:]
    private static var order: [Key] = []
    private static var painting: [Key: Task<CGImage?, Never>] = [:]

    /// The picture, when it's painted already.
    static func kept(_ key: Key) -> CGImage? { kept[key] }

    /// The picture, painted on a worker if it isn't kept (one painting per key at a time).
    static func picture(_ key: Key, of preview: DrawingPreview) async -> CGImage? {
        if let known = kept[key] { return known }
        let task = painting[key] ?? Task.detached(priority: .userInitiated) { paint(preview, dark: key.dark, width: key.width) }
        painting[key] = task
        let image = await task.value
        if painting[key] == task { painting[key] = nil }
        if let image { keep(key, image) }
        return image
    }

    private static func keep(_ key: Key, _ image: CGImage) {
        if kept[key] == nil { order.append(key) }
        kept[key] = image
        while order.count > most { kept[order.removeFirst()] = nil }
    }

    /// The card's region of the page, painted as the export paints a sheet (HandwritingExport.paint:
    /// the paper, shapes, text boxes, the strokes in their pens' looks, tape down).
    nonisolated static func paint(_ preview: DrawingPreview, dark: Bool, width: Int = PreviewPictures.width) -> CGImage? {
        let region = preview.region
        guard region.width > 0, region.height > 0, width > 0 else { return nil }
        let scale = CGFloat(width) / region.width
        let height = max(1, Int((region.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ReaderWork.count("previewPicturesPainted")
        // A bitmap runs upwards; the page's units, from the region's corner.
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: scale, y: -scale)
        cg.translateBy(x: -region.minX, y: -region.minY)
        HandwritingExport.paint(preview.data, in: cg, scale: scale, revealTape: false, dark: dark)
        return cg.makeImage()
    }

    /// Whether cards paint on dark paper now (the setting, in dark appearance), for a picture
    /// painted before a card asks (AppModel.warmReads).
    static var darkPaper: Bool {
        guard UserDefaults.standard.bool(forKey: DrawingTools.darkPaperKey) else { return false }
        #if os(macOS)
        return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        #else
        return UITraitCollection.current.userInterfaceStyle == .dark
        #endif
    }

    static func dropForTests() { kept = [:]; order = []; painting = [:] }
    static var keptCount: Int { kept.count }
}
