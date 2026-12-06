import CoreGraphics
import Foundation

/// A handwritten page as a note card shows it (idea 57 of docs/newcomer-walkthrough.md): the top of
/// what's written, as wide as the writing, rather than the whole page shrunk into 80 points. A long
/// sermon page shrunk whole was a smudge; its heading, at a size you can read, says which page it
/// is. The card says when the writing goes on below.
///
/// A drawing never changes once saved (an edit saves a new one), so each is worked out once per
/// launch and kept by its uid; the card then draws only the strokes in its region, and the lists
/// never decode a drawing again while they scroll or redraw.
struct DrawingPreview: Equatable, Sendable {
    /// The part of the page shown, in the drawing's units.
    var region: CGRect
    /// Whether there's writing below the region.
    var more: Bool
    /// The drawing with only the strokes and text boxes that reach into the region.
    var data: DrawingData
    /// Which making of the page's preview this is under its uid (DrawingPreview.of): a card's picture
    /// (PreviewPictures) is keyed on it, so a page changed under its uid is painted again.
    var version = 0

    /// The tallest the region is for its width: a strip, so a card stays a card.
    static let tallest = 0.45
    /// The least height for its width, so a single line isn't a sliver.
    static let shortest = 0.16
    /// Never narrower than this (or the page): one short word isn't blown up to fill the card.
    static let narrowest = 480.0
    /// Room kept round the writing.
    static let margin = 24.0

    init(_ d: DrawingData) {
        let page = CGRect(x: 0, y: 0, width: Double(max(d.width, 1)), height: Double(max(d.height, 1)))
        guard let ink = Self.inkBounds(d)?.intersection(page), !ink.isNull else {
            // Nothing written: the top of the page.
            region = CGRect(x: 0, y: 0, width: page.width, height: min(page.height, page.width * Self.tallest))
            more = false
            data = d.cropped(to: .null)
            return
        }
        // As wide as the writing (with a margin), but not narrower than `narrowest`, widened about
        // the writing's middle and kept on the page.
        var x0 = max(0, ink.minX - Self.margin), x1 = min(page.width, ink.maxX + Self.margin)
        let least = min(page.width, Self.narrowest)
        if x1 - x0 < least {
            let mid = (x0 + x1) / 2
            x0 = min(max(0, mid - least / 2), page.width - least)
            x1 = x0 + least
        }
        let width = x1 - x0
        let y0 = max(0, ink.minY - Self.margin)
        let written = min(page.height, ink.maxY + Self.margin) - y0
        let height = min(max(written, width * Self.shortest), width * Self.tallest, page.height - y0)
        region = CGRect(x: x0, y: y0, width: width, height: max(height, 1))
        more = ink.maxY > region.maxY + 1
        data = d.cropped(to: region)
    }

    /// A window of the page as it is (a question's thumbnail, QuestionThumbnail): the picture's
    /// context is the window's size, so nothing outside it is painted.
    init(_ d: DrawingData, window: CGRect) {
        region = window
        more = false
        data = d
    }

    /// Everything written on the page: every stroke (with half its pen's width), text box, shape and tape.
    static func inkBounds(_ d: DrawingData) -> CGRect? {
        var all: CGRect?
        for s in d.strokes {
            if let b = bounds(of: s) { all = all.map { $0.union(b) } ?? b }
        }
        for b in d.texts.map(DrawingTexts.bounds) + d.objectBounds {
            all = all.map { $0.union(b) } ?? b
        }
        return all
    }

    static func bounds(of s: DrawingData.Stroke) -> CGRect? {
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        for p in s.points where p.count >= 2 {
            minX = min(minX, p[0]); maxX = max(maxX, p[0])
            minY = min(minY, p[1]); maxY = max(maxY, p[1])
        }
        guard minX.isFinite else { return nil }
        let r = max(s.size, 1) / 2
        return CGRect(x: minX - r, y: minY - r, width: maxX - minX + 2 * r, height: maxY - minY + 2 * r)
    }

    // MARK: Kept by uid

    @MainActor private static var kept: [String: (stamp: String, source: DrawingData, preview: DrawingPreview)] = [:]
    /// The last version given: one more for each page that changed, never reused after `kept` is emptied.
    @MainActor private static var versions = 0

    /// The preview of a saved drawing, worked out the first time it's asked for; nil while the
    /// drawing isn't here (not synced yet), which is asked again next time.
    ///
    /// `stamp`: what may have changed the page since (the study's revisions). A new stamp loads
    /// the page again and keeps the preview when the page is the same, under the same key: each
    /// stroke's save once made a new key for every card, and every card's page was decoded and
    /// cropped again, with the old keys kept (lane speed-audit).
    @MainActor static func of(_ uid: String, stamp: String = "", load: () -> DrawingData?) -> DrawingPreview? {
        if let known = kept[uid], known.stamp == stamp { return known.preview }
        guard let data = load() else { return nil }
        if let known = kept[uid], known.source == data {
            kept[uid] = (stamp, data, known.preview)
            return known.preview
        }
        ReaderWork.count("drawingPreviewBuilds")
        var preview = DrawingPreview(data)
        versions += 1
        preview.version = versions
        // A bound, not an eviction policy: a study has some hundreds of drawings.
        if kept.count >= 2000 { kept.removeAll() }
        kept[uid] = (stamp, data, preview)
        return preview
    }

    /// Whether a preview is kept under `uid` (tests).
    @MainActor static func isKept(_ uid: String) -> Bool { kept[uid] != nil }
    /// The preview kept under `uid` whatever its stamp: what a card shows while it reads a newer one.
    @MainActor static func anyKept(_ uid: String) -> DrawingPreview? { kept[uid]?.preview }
    /// The preview kept under `uid` for this stamp, without loading anything.
    @MainActor static func keptNow(_ uid: String, stamp: String) -> DrawingPreview? {
        guard let known = kept[uid], known.stamp == stamp else { return nil }
        return known.preview
    }
}

extension DrawingPreview {
    /// The part of a page round a line of handwriting (a search's find): the line with room round
    /// it, as wide as `narrowest` at least, as a card's strip is.
    init(_ d: DrawingData, around box: CGRect) {
        let page = CGRect(x: 0, y: 0, width: Double(max(d.width, 1)), height: Double(max(d.height, 1))).union(Self.inkBounds(d) ?? .null)
        var area = box.insetBy(dx: -Self.margin, dy: -Self.margin * 1.5).intersection(page)
        if area.isNull { area = CGRect(x: 0, y: 0, width: page.width, height: min(page.height, page.width * Self.tallest)) }
        let least = min(page.width, Self.narrowest)
        if area.width < least {
            area.origin.x = min(max(page.minX, area.midX - least / 2), page.maxX - least)
            area.size.width = least
        }
        let tallEnough = min(page.height, max(area.height, area.width * Self.shortest))
        if area.height < tallEnough {
            area.origin.y = min(max(page.minY, area.midY - tallEnough / 2), page.maxY - tallEnough)
            area.size.height = tallEnough
        }
        let shown = area
        region = shown
        more = false
        data = d.cropped(to: shown)
    }

}
