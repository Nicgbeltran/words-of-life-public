#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// Lane study-board-zones: a massive Matthew board, made in code for tests and the debug step
/// `board-massive` (scratch stores only, never his study). The author, 2026-11-30: "simulate a massive board
/// as part of this to really make sure it works". 28 zones, one a chapter (chapter 5's zone is "Matthew
/// 5–7"): ten near the page limit (8,000–9,350 strokes), ten at his real density (1,700, an hour of sermon
/// writing), the rest light; two grown tall (15,000 and 4,000 units), one with three pages; Book notes with
/// 3,000 strokes; 40 passage cards and 30 arrows, ten of them ending on zones; text boxes, shapes, tape and
/// two photos; ink past every zone's edge. `scale` thins the strokes (0.1 for the everyday suite).
enum MassiveBoard {
    struct Built {
        var board: StudyBoard
        var zones: [WritingLeaf]
        var open: WritingLeaf
        /// Zone indexes by kind of fill.
        var full: [Int], real: [Int], light: [Int]
        var tall: [Int], threePages: Int, multiChapter: Int
        var strokes: Int
    }

    static let fullCount = 10, realCount = 10, zoneCount = 28

    /// The zones' frames: four columns of six (1100 × 3600) and a fifth column of four, two of them tall.
    static func frame(_ i: Int) -> CGRect {
        if i < 24 { return CGRect(x: Double(i % 4) * 1180, y: Double(i / 4) * 3900, width: 1100, height: 3600) }
        let tall: [(Double, Double)] = [(0, 15_000), (15_300, 4000), (19_600, 2000), (21_900, 2000)]
        return CGRect(x: 4720, y: tall[i - 24].0, width: 1200, height: tall[i - 24].1)
    }

    static func strokeCount(_ i: Int, scale: Double) -> Int {
        let n = i < fullCount ? 8000 + i * 150 : i < fullCount + realCount ? 1700 : 40
        return max(3, Int(Double(n) * scale))
    }

    /// Deterministic ink across a page, 12 points a stroke, the first stroke running past every edge.
    static func ink(_ seed: Int, count: Int, width: Double, height: Double) -> [DrawingData.Stroke] {
        let colors = ["ink", "red", "blue", "green"]
        var out: [DrawingData.Stroke] = [.init(tool: "pen", color: "red", size: 4,
                                               points: [[-80, 30, 0.5], [width / 2, height / 2, 0.5], [width + 120, height + 60, 0.5]])]
        for k in 1..<count {
            let row = Double((k * 37 + seed * 11) % max(1, Int(height) - 40)) + 20
            let start = Double((k * 53 + seed) % max(1, Int(width) - 260)) + 10
            out.append(.init(tool: k % 9 == 0 ? "marker" : "pen", color: colors[(k + seed) % colors.count], size: k % 9 == 0 ? 14 : 3,
                             points: (0..<12).map { j in [start + Double(j) * 20, row + sin(Double(j + k) / 2) * 6, 0.5] }))
        }
        return out
    }

    /// A small PNG made here (two colours), so the photos need no file.
    static func png(_ hue: CGFloat) -> Data {
        let cg = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        cg.setFillColor(CGColor(red: hue, green: 0.4, blue: 0.3, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        cg.setFillColor(CGColor(red: 0.1, green: 0.2, blue: hue, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: 32, height: 48))
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg.makeImage()!, nil); CGImageDestinationFinalize(dest)
        return out as Data
    }

    @MainActor @discardableResult
    static func build(_ actions: StudyActions, scale: Double = 1) throws -> Built {
        let board = try actions.createStudyBoard(title: "The King Has Come", book: "Matthew")
        var zones: [WritingLeaf] = []
        var total = 0
        let multi = 4, three = 12
        let photos = try [0.8, 0.3].map { try actions.keepPagePhoto(PagePhotos.prepare(png($0), name: "Board photo")) }
        for i in 0..<zoneCount {
            let f = frame(i)
            let chapters = i == multi ? [5, 6, 7] : [i + 1]
            let leaf = try actions.addBoardZone(board, title: i == multi ? "Matthew 5–7" : "Matthew \(i + 1)", chapters: chapters,
                                                x: f.minX, y: f.minY, width: f.width, height: f.height, uid: "massive-zone-\(i)")
            let count = strokeCount(i, scale: scale)
            let pages = i == three ? 3 : 1
            for p in 0..<pages {
                var page = DrawingData(width: Int(f.width), height: Int(f.height), paper: i % 7 == 3 ? "zone-lined" : DrawingFormat.zonePaper,
                                       strokes: ink(i * 10 + p, count: max(3, count / pages), width: f.width, height: f.height))
                if i < 6 {
                    page.texts = [.init(x: -40, y: 40, width: 260, size: 24, color: "ink", text: "Matthew \(i + 1) · what I saw")]
                    page.shapes = [.init(kind: "rect", points: [[f.width - 200, 300], [f.width + 80, 300], [f.width + 80, 520], [f.width - 200, 520]],
                                         color: "blue", size: 3)]
                    page.tapes = [.init(color: "gold", pattern: "", size: 24, points: [[100, f.height - 60], [100, f.height + 90]])]
                }
                if i == 1 || i == 2 {
                    var t = DrawingData.Text(x: 600, y: 900, width: 200, size: 24, color: "ink", text: "")
                    t.photo = photos[i - 1].uid; t.padding = 0; t.height = 150
                    page.texts.append(t)
                }
                total += page.strokes.count
                try actions.writeLeaf(leaf, page: "massive-zone-\(i)-page-\(p)", baseline: [], drawing: page)
            }
            zones.append(leaf)
        }
        let open = try actions.openAreaLeaf(board)
        let openInk = ink(999, count: max(3, Int(3000 * scale)), width: 6000, height: 24_000)
        total += openInk.count
        try actions.writeLeaf(open, page: "massive-open", baseline: [], drawing: DrawingData(width: 6000, height: 24_000, paper: DrawingFormat.zonePaper, strokes: openInk))
        // 40 passage cards in the gaps between the zones, then 30 arrows: 20 card to card, 10 card to zone.
        var cards: [StudyBoardCard] = (0..<40).map { k in
            var c = StudyBoardCard(kind: .passage, title: "Matthew \(k % 28 + 1):\(k % 9 + 1)", book: "Matthew", chapter: k % 28 + 1,
                                   start: k % 9 + 1, end: k % 9 + 1, x: Double(k % 5) * 1180 + 1110, y: Double(k / 5) * 2900 + 3640)
            c.id = "massive-card-\(k)"; c.style = k % 3 == 0 ? "chip" : ""
            return c
        }
        cards = cards.map { var c = $0; c.x = min(c.x, 5900); c.y = min(c.y, 23_900); return c }
        var arrows: [StudyBoardArrow] = (0..<20).map { k in
            StudyBoardArrow(id: "massive-arrow-\(k)", fromCardID: "massive-card-\(k)", toCardID: "massive-card-\(k + 20)", label: k % 4 == 0 ? "fulfils" : "")
        }
        arrows += (0..<10).map { k in StudyBoardArrow(id: "massive-arrow-zone-\(k)", fromCardID: "massive-card-\(k * 3)", toCardID: zones[k * 2].uid) }
        try actions.updateStudyBoard(board, cards: cards, arrows: arrows)
        return Built(board: board, zones: zones, open: open, full: Array(0..<fullCount), real: Array(fullCount..<(fullCount + realCount)),
                     light: Array((fullCount + realCount)..<zoneCount), tall: [24, 25], threePages: three, multiChapter: multi, strokes: total)
    }
}
#endif
