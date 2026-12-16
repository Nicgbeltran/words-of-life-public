import CoreGraphics
import CoreText
import Foundation

/// The behaviours of each FASTER stage, for the dropdown beside a stage on a journal day's page (lane journal;
/// the author, 2026-12-05: "do B redesign with a dropdown to see the symptoms, so it can open up to see it").
///
/// The page prints the seven stages and nothing under them (`JournalDays.fasterBoxes`). The behaviours are a
/// published work's lists, so the app's code holds none of their words: they are read from `faster-scale.json`
/// among the reference files, which `scripts/faster_scale.py` writes from his own daily note template and
/// ReferenceSync carries to the iPad and iPhone. No file, or a stage the file doesn't name: no dropdown there.
enum FasterScale {
    static let fileName = "faster-scale.json"

    struct Stage: Codable, Equatable {
        var name: String
        var behaviours: [String]
    }

    private struct File: Codable { var stages: [Stage] }

    /// The file's stages that have behaviours; none when it is missing or can't be read.
    static func read(_ folder: URL) -> [Stage] {
        guard let data = try? Data(contentsOf: folder.appending(path: fileName)),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        // A behaviour with no words is none: it would be a row with nothing to tap.
        return file.stages.map { Stage(name: $0.name, behaviours: $0.behaviours.filter { !DrawingTexts.cleaned($0).isEmpty }) }
            .filter { !$0.behaviours.isEmpty }
    }

    /// Read once a launch: a reference file changes only between launches (ReferenceSync installs a new one as
    /// the app starts; on the Mac the script's new file shows after the app is opened again).
    static let stages: [Stage] = read(ReferenceData.folder)

    /// A printed stage line on the page now, with what its dropdown shows.
    struct Placed: Identifiable, Equatable {
        /// The stage's place among `JournalDays.fasterStages`.
        let id: Int
        let name: String
        let behaviours: [String]
        /// Where its words end and where their middle is, in page units: the dropdown stands just after them.
        let wordsEnd: Double
        let middle: Double
        /// Where its words begin and where its box ends below, in page units: a behaviour tapped in its list
        /// goes in rows from there (`added`).
        var left = 0.0
        var bottom = 0.0
    }

    /// The printed stage lines on the page that have behaviours to show, wherever the lasso has carried them:
    /// a bold text box with a stage's words at the size they are printed (`JournalDays.isPrinted`'s rule; the
    /// boxes carry no ids on the canvas). A stage he typed over or deleted has no dropdown, and of two boxes
    /// that read the same (one copied) the first is taken.
    static func placed(_ texts: [DrawingData.Text], stages: [Stage]) -> [Placed] {
        guard !stages.isEmpty else { return [] }
        var found: [Placed] = []
        for (index, name) in JournalDays.fasterStages.enumerated() {
            guard let stage = stages.first(where: { same($0.name, name) }),
                  let box = texts.first(where: { $0.bold && $0.size == JournalDays.stageSize && $0.text == name }) else { continue }
            let frame = DrawingTexts.bounds(box)
            // A turned box: the dropdown stands after its upright bounds.
            let end = box.angle == 0 ? min(frame.maxX, frame.minX + box.padding + wordsWidth(box)) : frame.maxX
            found.append(Placed(id: index, name: name, behaviours: stage.behaviours, wordsEnd: end, middle: frame.midY,
                                left: frame.minX + box.padding, bottom: frame.maxY))
        }
        return found
    }

    // MARK: The button

    /// The button's size in points (it doesn't grow with the page), the gap after a stage's words in page
    /// units, and a finger's room round it on the iPad (44 points high; `QuestionBadge` says why).
    static let buttonSize = CGSize(width: 46, height: 22)
    static let gap = 14.0
    static let fingerRoom = 11.0

    /// Where a stage's button is on the page, in page units, with `room` points round it, at `perUnit`
    /// points a unit.
    static func button(_ stage: Placed, perUnit: Double, room: Double = 0) -> CGRect {
        let scale = max(perUnit, 0.01)
        return CGRect(x: stage.wordsEnd + gap - room / scale, y: stage.middle - (buttonSize.height / 2 + room) / scale,
                      width: (buttonSize.width + 2 * room) / scale, height: (buttonSize.height + 2 * room) / scale)
    }

    /// The stage whose button a finger's tap at `p` (page units) is on. On the iPad the button lets every
    /// touch through, so Apple Pencil writes where it stands; the canvas asks this of a finger's tap.
    static func hit(_ placed: [Placed], at p: CGPoint, perUnit: Double) -> Int? {
        placed.first { button($0, perUnit: perUnit, room: fingerRoom).contains(p) }?.id
    }

    // MARK: Tap to add

    /// A behaviour tapped in a stage's list goes on the page under its stage (the author, 2026-12-05: "build it
    /// as drawn, tap to add"): a plain text box of its own, in the page's type, smaller than the stage and
    /// not bold, so it is writing of his and never a printed line. From then on it is on the page as
    /// anything he typed is: saved, searched, exported, moved by the lasso, taken off with Undo.
    static let addedSize = 16.0, addedPadding = 3.0
    /// Between two in a row, between rows, and how many rows a stage's own room holds before the next stage.
    static let addedGap = 14.0, rowGap = 2.0, rows = 4
    /// The page's right margin for a row, and the room a stage's dropdown has after its words (its button is
    /// 46 points wide whatever the zoom: about 60 units with the page fitted to an iPad, more zoomed out).
    static let rowMargin = 40.0, besideDropdown = 130.0

    /// The box of a behaviour, as wide as its words, at the page's corner (`added` places it).
    static func addedBox(_ words: String) -> DrawingData.Text {
        var t = DrawingData.Text(x: 0, y: 0, width: DrawingFormat.leastTextWidth, size: addedSize, color: "ink", text: words)
        t.padding = addedPadding
        // A little over its measured words, so no renderer wraps its last word.
        t.width = DrawingFormat.round1(max(DrawingFormat.leastTextWidth, (wordsWidth(t) * 1.04).rounded(.up) + 4))
        return t
    }

    /// The behaviours on the page under a stage, as its list ticks them: the words (`key`) of the plain text
    /// boxes in the stage's own room, from its line to the next stage's. One of the same words under another
    /// stage is that stage's (his template has a behaviour in two stages), and a box the lasso carried out of
    /// the room is no longer ticked here.
    static func ticked(_ texts: [DrawingData.Text], under stage: Placed) -> Set<String> {
        Set(under(stage, texts).map { key($0.text) })
    }

    /// The plain text boxes in a stage's own room, from its line to the next stage's: what its list ticks,
    /// and what the statistics count as the day's behaviours of that stage (`FasterStats.entries`), so the
    /// page and the figures can't disagree. Never a bold box (a printed line) or a photo.
    static func under(_ stage: Placed, _ texts: [DrawingData.Text]) -> [DrawingData.Text] {
        let top = 2 * stage.middle - stage.bottom
        return texts.filter { t in
            guard !t.bold, !t.isPhoto else { return false }
            let middle = Double(DrawingTexts.bounds(t).midY)
            return middle >= top && middle < top + JournalDays.stageRoom
        }
    }

    static func key(_ words: String) -> String {
        words.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// A behaviour placed under its stage, or nil when the stage's room has no clear place for it: in rows
    /// from under the stage's words, left to right, at the first place clear of every text box on the page
    /// and of `ink` (the outlines of what he wrote, drew or taped there). The stage's own room holds `rows`
    /// rows, then the stage's own line beyond its dropdown. Each is filled first as far as the width a box
    /// usually shows (`DrawingFormat.width`; a journal day's page is nearly twice it, and what lands past it
    /// is out of sight until he scrolls), and only then on to the page's margin. It never lands on writing,
    /// on another box or in another stage's room, never runs past the page's margin or its tallest height
    /// (so the page is always one the format takes), and nothing already on the page moves.
    static func added(_ words: String, under stage: Placed, texts: [DrawingData.Text], ink: [CGRect], pageWidth: Double) -> DrawingData.Text? {
        let words = DrawingTexts.cleaned(words)
        guard !words.isEmpty else { return nil }
        var box = addedBox(words)
        let size = DrawingTexts.box(box).size
        let pitch = size.height + rowGap
        let far = pageWidth - rowMargin, near = min(far, DrawingFormat.width - rowMargin)
        let taken = texts.map { DrawingTexts.bounds($0) } + ink

        /// A row: its top, and where its first words begin.
        typealias Row = (top: Double, from: Double)
        let room: [Row] = (0..<rows).map { (stage.bottom + rowGap + Double($0) * pitch, stage.left) }
            + [(stage.middle - size.height / 2, stage.wordsEnd + besideDropdown)]
        /// The first clear place in the rows as far as `right`, stepping past whatever is in the way.
        func clear(to right: Double) -> CGRect? {
            for row in room {
                var x = row.from
                while x - addedPadding + size.width <= right {
                    let spot = CGRect(x: x - addedPadding, y: row.top, width: size.width, height: size.height)
                    // A hair inside, so boxes that only touch don't count as in the way.
                    guard let hit = taken.filter({ $0.intersects(spot.insetBy(dx: 0.5, dy: 0.5)) }).map(\.maxX).max() else { return spot }
                    x = max(x + 1, hit + addedGap + addedPadding)
                }
            }
            return nil
        }
        // Within what a page can be (a stage the lasso carried to the foot of the tallest page): a box the
        // format refuses would stop every later save of the page.
        guard let spot = clear(to: near) ?? clear(to: far), spot.minX >= 0, spot.minY >= 0,
              spot.maxY <= Double(DrawingFormat.maxHeight) else { return nil }
        box.x = DrawingFormat.round1(spot.minX + addedPadding)
        box.y = DrawingFormat.round1(spot.minY + addedPadding)
        return box
    }

    /// Whether the file's name for a stage is the page's: his template's headings, read loosely (case, the
    /// spaces round them).
    static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(b.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    /// How wide a box's words are in its own font, in page units: a printed box is wider than its words
    /// (`JournalDays.printedBox` allows for the widest letters), and the dropdown belongs beside the words.
    /// Kept: the layer asks on every scroll of the page.
    static func wordsWidth(_ t: DrawingData.Text) -> Double {
        let key = DrawingTexts.fontName(t) + "|\(t.size)|" + t.text
        if let kept = widths[key] { return kept }
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: t.text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): DrawingTexts.font(t)]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        widths[key] = width
        return width
    }

    nonisolated(unsafe) private static var widths: [String: Double] = [:]
}
