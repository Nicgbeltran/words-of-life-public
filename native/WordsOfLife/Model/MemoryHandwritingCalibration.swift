import Foundation
import PencilKit

/// Private local captures, deliberately outside study models, archives and reference sync.
enum MemoryHandwritingCalibration {
    struct Passage: Codable, Sendable { let text: String; let reference: String; let sourceHash: String }
    struct Prompt: Codable, Sendable, Identifiable {
        let id: String
        let shown: String
        let baseline: String
        let reference: String
        let sourceHash: String
        let alteration: String?
    }
    struct StrokeTiming: Codable, Sendable { let created: Date; let offsets: [Double] }
    struct Page: Codable, Sendable {
        var format = 1
        let id: String
        let prompt: Prompt
        let width: Double
        let height: Double
        let captured: Date
        let timing: [StrokeTiming]
    }
    struct Capture: Sendable { let page: Page; let snapshot: MemoryInkSnapshot }

    /// The study's own Documents. Where a launch keeps its pages, beside a scratch or refused
    /// launch's store instead, is `folder` (StoreStartup.swift, which this file's iOS test target
    /// doesn't build).
    static var studyDocuments: URL {
        #if os(iOS)
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #else
        URL.applicationSupportDirectory.appending(path: "\(PublicEdition.supportFolder)/Native/Documents", directoryHint: .isDirectory)
        #endif
    }

    static func prompts(_ passages: [Passage]) -> [Prompt] {
        guard passages.count >= 4 else { return [] }
        let originals = Array(passages.prefix(4))
        var result = originals.enumerated().map { (index: Int, passage: Passage) -> Prompt in
            Prompt(id: "verse-\(index)", shown: passage.text, baseline: passage.text,
                   reference: passage.reference, sourceHash: passage.sourceHash, alteration: nil)
        }
        for (index, kind) in ["omitted", "changed", "negation", "swapped", "extra", "repeated"].enumerated() {
            let passage = originals[index % originals.count]
            var words = passage.text.split(whereSeparator: \.isWhitespace).prefix(12).map(String.init)
            let baseline = words.joined(separator: " ")
            guard words.count >= 2 else { continue }
            switch kind {
            case "omitted": words.remove(at: words.count / 2)
            case "changed":
                let at = words.count / 2
                words[at] = MemoryTextComparison.normalize(words[at]) == "sample" ? "different" : "sample"
            case "negation":
                if let at = words.firstIndex(where: { ["not", "never", "no"].contains(MemoryTextComparison.normalize($0)) }) {
                    words.remove(at: at)
                } else { words.insert("not", at: 1) }
            case "swapped":
                if let at = (1..<words.count).first(where: { MemoryTextComparison.normalize(words[$0]) != MemoryTextComparison.normalize(words[0]) }) {
                    words.swapAt(0, at)
                } else { words[0] = "different" }
            case "extra": words.insert("sample", at: words.count / 2)
            default: words.insert(words[0], at: 1)
            }
            result.append(Prompt(id: kind, shown: words.joined(separator: " "), baseline: baseline,
                                 reference: passage.reference, sourceHash: passage.sourceHash, alteration: kind))
        }
        return result
    }

    static func save(_ snapshot: MemoryInkSnapshot, prompt: Prompt, to folder: URL) throws -> Page {
        guard snapshot.width.isFinite, snapshot.height.isFinite, snapshot.width >= 1, snapshot.width <= 6000,
              snapshot.height >= 1, snapshot.height <= 6000 else { throw CocoaError(.fileWriteInvalidFileName) }
        let drawing = try PKDrawing(data: snapshot.drawing)
        guard !drawing.strokes.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        let timing = drawing.strokes.map { stroke in
            StrokeTiming(created: stroke.path.creationDate, offsets: stroke.path.map { $0.timeOffset })
        }
        let page = Page(id: UUID().uuidString, prompt: prompt, width: snapshot.width, height: snapshot.height,
                        captured: .now, timing: timing)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try excludeFromBackup(folder)
        let staging = folder.appending(path: ".pending-" + page.id, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try snapshot.drawing.write(to: staging.appending(path: "ink.drawing"), options: .atomic)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(page).write(to: staging.appending(path: "page.json"), options: .atomic)
            try excludeFromBackup(staging)
            try FileManager.default.moveItem(at: staging, to: folder.appending(path: page.id, directoryHint: .isDirectory))
        } catch {
            // Incomplete captures stay hidden and recoverable; a prior complete page isn't touched.
            throw error
        }
        return page
    }

    static func load(from folder: URL) throws -> [Capture] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let directories = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        var captures: [Capture] = []
        for directory in directories where UUID(uuidString: directory.lastPathComponent) != nil {
            let page = try JSONDecoder().decode(Page.self, from: Data(contentsOf: directory.appending(path: "page.json")))
            guard page.format == 1, page.id == directory.lastPathComponent, page.width.isFinite, page.height.isFinite,
                  page.width >= 1, page.width <= 6000, page.height >= 1, page.height <= 6000 else { throw CocoaError(.fileReadCorruptFile) }
            let ink = try Data(contentsOf: directory.appending(path: "ink.drawing"))
            _ = try PKDrawing(data: ink)
            captures.append(Capture(page: page, snapshot: .init(drawing: ink, width: page.width, height: page.height)))
        }
        return captures.sorted { $0.page.captured < $1.page.captured }
    }

    /// Removing calibration is reversible, just like removing study items. Hidden pages are excluded from scoring.
    static func removePages(in folder: URL) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let pages = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
        guard !pages.isEmpty else { return }
        let removed = folder.appending(path: ".Removed/" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: removed, withIntermediateDirectories: true)
        try excludeFromBackup(removed)
        for page in pages { try FileManager.default.moveItem(at: page, to: removed.appending(path: page.lastPathComponent)) }
    }

    static func restorePages(in folder: URL) throws {
        let removed = folder.appending(path: ".Removed", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: removed.path) else { return }
        for batch in try FileManager.default.contentsOfDirectory(at: removed, includingPropertiesForKeys: nil) {
            for page in try FileManager.default.contentsOfDirectory(at: batch, includingPropertiesForKeys: nil)
                where UUID(uuidString: page.lastPathComponent) != nil {
                try FileManager.default.moveItem(at: page, to: folder.appending(path: page.lastPathComponent))
            }
        }
    }

    private static func excludeFromBackup(_ folder: URL) throws {
        var url = folder
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
