// The words on scanned pages, as macOS's own text recognition (Vision) reads them, for a facsimile
// that has page images and no text (Strong's Systematic Theology, CCEL's images): each word with its
// box on the page (fractions of the page, from its top left) and how sure the reading is, as JSON for
// server/facsimiles.py to lay under the images as an invisible text layer. The words are only
// searched, never shown as the book's text: the page image is what's read (lane Data honest, W1-51).
//
//     swift scripts/facsimile_ocr.swift PAGE.png [PAGE.png …] > pages.ocr.json
import Foundation
import Vision

let paths = Array(CommandLine.arguments.dropFirst())
guard !paths.isEmpty else {
    FileHandle.standardError.write("usage: swift scripts/facsimile_ocr.swift PAGE.png [PAGE.png …]\n".data(using: .utf8)!)
    exit(2)
}

func words(in path: String) throws -> [[String: Any]] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = ["en-US"]
    try VNImageRequestHandler(url: URL(fileURLWithPath: path)).perform([request])
    var found: [[String: Any]] = []
    for line in request.results ?? [] {
        guard let best = line.topCandidates(1).first else { continue }
        let text = best.string
        var at = text.startIndex
        // Each word's own box, so a search lights the word where it is printed.
        for word in text.split(whereSeparator: \.isWhitespace) {
            guard let range = text.range(of: word, range: at..<text.endIndex) else { continue }
            at = range.upperBound
            guard let box = try? best.boundingBox(for: range)?.boundingBox else { continue }
            // Vision's boxes are from the bottom left; these are from the top left.
            found.append(["text": String(word), "confidence": Double(best.confidence),
                          "x": box.minX, "y": 1 - box.maxY, "w": box.width, "h": box.height])
        }
    }
    return found
}

var pages: [[String: Any]] = []
for path in paths {
    do {
        pages.append(["file": (path as NSString).lastPathComponent, "words": try words(in: path)])
    } catch {
        FileHandle.standardError.write("\(path): \(error)\n".data(using: .utf8)!)
        exit(1)
    }
}
let data = try JSONSerialization.data(withJSONObject: ["pages": pages], options: [.sortedKeys])
FileHandle.standardOutput.write(data)
