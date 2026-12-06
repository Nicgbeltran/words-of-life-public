import CoreGraphics
import CoreText
import Foundation

/// The Book Chart as a PDF (lane w1-bookpage): landscape letter pages drawn with Core Graphics and
/// CoreText from a `Sendable` snapshot, so it runs on a detached worker (never `ImageRenderer`,
/// which is the main actor's). His paragraph titles are columns in rows; each division is a band
/// over its columns, its title repeated ("continued") on a row it carries on into. The book's name,
/// purpose and key verses head the first page.
enum BookChartPDF {
    struct Snapshot: Sendable, Equatable {
        struct Column: Sendable, Equatable {
            var title: String
            var range: String
            var his: Bool
        }
        struct Band: Sendable, Equatable {
            var title: String
            var columns: Range<Int>
        }
        var book: String
        var purpose: String
        var keyVerses: [String]
        var columns: [Column]
        var divisions: [Band]
    }

    @MainActor static func snapshot(_ outline: BookOutline.Built) -> Snapshot {
        Snapshot(book: outline.book, purpose: outline.purpose, keyVerses: outline.keyVerses.map { $0.reference(outline.book) },
                 columns: outline.paragraphs.map { .init(title: $0.shown, range: $0.range, his: $0.isHis) },
                 divisions: outline.divisions.map { .init(title: $0.title, columns: $0.paragraphs) })
    }

    // The sheet: US letter, landscape, in points.
    static let page = CGSize(width: 792, height: 612)
    static let margin: CGFloat = 36
    static let columnWidth: CGFloat = 96
    static let rowHeight: CGFloat = 168
    static let bandHeight: CGFloat = 20
    static let rowGap: CGFloat = 14
    static let headHeight: CGFloat = 72

    static var perRow: Int { max(1, Int((page.width - margin * 2) / columnWidth)) }

    /// How many rows fit on a page (the first page gives room to its head).
    static func rowsPerPage(first: Bool) -> Int {
        let room = page.height - margin * 2 - (first ? headHeight : 18)
        return max(1, Int((room + rowGap) / (rowHeight + bandHeight + rowGap)))
    }

    /// The pages `columns` columns take.
    static func pageCount(columns: Int) -> Int {
        let rows = BookOutline.rows(columns: columns, perRow: perRow).count
        guard rows > 0 else { return 1 }
        let first = rowsPerPage(first: true)
        return rows <= first ? 1 : 1 + Int(ceil(Double(rows - first) / Double(rowsPerPage(first: false))))
    }

    static func pdf(_ s: Snapshot) throws -> Data {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else { throw CocoaError(.fileWriteUnknown) }
        var box = CGRect(origin: .zero, size: page)
        let info: [CFString: Any] = [kCGPDFContextTitle: "\(s.book) · Book Chart", kCGPDFContextCreator: "Words of Life"]
        guard let context = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        let rows = BookOutline.rows(columns: s.columns.count, perRow: perRow)
        let divisions = s.divisions.enumerated().map { i, b in
            BookOutline.Division(entryID: "\(i)", start: .init(chapter: 1, verse: 1), end: .init(chapter: 1, verse: 1), title: b.title, version: "", paragraphs: b.columns)
        }
        var rowIndex = 0, pageNumber = 0
        repeat {
            context.beginPDFPage(nil)
            let first = pageNumber == 0
            var top = margin
            if first {
                draw(s.book, font: "Georgia-Bold", size: 20, in: CGRect(x: margin, y: top, width: page.width - margin * 2, height: 26), context)
                top += 28
                if !s.purpose.isEmpty {
                    draw(s.purpose, font: "Georgia-Italic", size: 11, in: CGRect(x: margin, y: top, width: page.width - margin * 2, height: 16), context)
                }
                top += 18
                if !s.keyVerses.isEmpty {
                    draw("Key verses: " + s.keyVerses.joined(separator: " · "), font: "Helvetica", size: 9,
                         in: CGRect(x: margin, y: top, width: page.width - margin * 2, height: 14), context)
                }
                top = margin + headHeight
            } else {
                draw("\(s.book) · Book Chart, continued", font: "Helvetica", size: 9,
                     in: CGRect(x: margin, y: top, width: page.width - margin * 2, height: 14), context)
                top += 18
            }
            for _ in 0..<rowsPerPage(first: first) where rowIndex < rows.count {
                let row = rows[rowIndex]
                for band in BookOutline.bands(in: row, divisions: divisions) {
                    let x = margin + CGFloat(band.columns.lowerBound - row.lowerBound) * columnWidth
                    let rect = CGRect(x: x + 1, y: top, width: CGFloat(band.columns.count) * columnWidth - 2, height: bandHeight - 3)
                    fill(rect, gray: 0.88, context)
                    let title = band.division.title.isEmpty ? "Division" : band.division.title
                    draw(title + (band.continued ? " (continued)" : ""), font: "Helvetica-Bold", size: 9, in: rect.insetBy(dx: 4, dy: 3), context)
                }
                for c in row {
                    let col = s.columns[c]
                    let x = margin + CGFloat(c - row.lowerBound) * columnWidth
                    let rect = CGRect(x: x + 1, y: top + bandHeight, width: columnWidth - 2, height: rowHeight)
                    stroke(rect, context)
                    draw(col.range, font: "Helvetica", size: 8, in: CGRect(x: rect.minX + 4, y: rect.minY + 4, width: rect.width - 8, height: 11), context)
                    draw(col.title.isEmpty ? "—" : col.title, font: col.his ? "Georgia" : "Georgia-Italic", size: 10,
                         gray: col.his ? 0 : 0.4, in: CGRect(x: rect.minX + 4, y: rect.minY + 18, width: rect.width - 8, height: rect.height - 22), context)
                }
                top += bandHeight + rowHeight + rowGap
                rowIndex += 1
            }
            context.endPDFPage()
            pageNumber += 1
        } while rowIndex < rows.count
        context.closePDF()
        return output as Data
    }

    // MARK: Drawing, in top-left coordinates on an unflipped PDF page

    private static func flipped(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: page.height - r.maxY, width: r.width, height: r.height) }

    private static func draw(_ text: String, font: String, size: CGFloat, gray: CGFloat = 0, in rect: CGRect, _ context: CGContext) {
        let f = CTFontCreateWithName(font as CFString, size, nil)
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): f,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
        ])
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: flipped(rect), transform: nil), nil)
        CTFrameDraw(frame, context)
    }

    private static func fill(_ rect: CGRect, gray: CGFloat, _ context: CGContext) {
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(flipped(rect))
    }

    private static func stroke(_ rect: CGRect, _ context: CGContext) {
        context.setStrokeColor(CGColor(gray: 0.6, alpha: 1))
        context.setLineWidth(0.5)
        context.stroke(flipped(rect))
    }
}
