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
        return file.stages.filter { !$0.behaviours.isEmpty }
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
            found.append(Placed(id: index, name: name, behaviours: stage.behaviours, wordsEnd: end, middle: frame.midY))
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
