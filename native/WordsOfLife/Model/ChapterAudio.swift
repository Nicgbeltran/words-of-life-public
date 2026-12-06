import CryptoKit
import Foundation

/// The World English Bible read by David Williams (2000–2001, public domain), a chapter an MP3
/// (docs/native-plan.md decision 69). The list of chapters (file, size, SHA-256, length) comes
/// with the library in facsimiles.sqlite3; the sound never goes into a database.
///
/// - The Mac plays the recording where server/facsimiles.py unpacked it (`audio_folder`, in the
///   downloads folder), 1.4 GB it already has.
/// - iPhone and iPad fetch a chapter, or a whole book, only when asked, from the recording's own
///   site (AudioTreasure serves each chapter, unchanged since 2007, the same bytes as its archives),
///   check it against the SHA-256 the Mac took, and keep it in Application Support/Audio/WEB (left
///   out of the device's backup: it can be fetched again); a book can be removed again.
///
/// This is the queue's arithmetic, kept apart from the player (App/AudioPlayer.swift) to be tested.
struct ChapterAudio {
    struct Chapter: Hashable, Codable, Identifiable {
        var book: String
        var chapter: Int
        var file: String
        var bytes: Int
        var sha256: String
        var seconds: Double
        var id: String { "\(book) \(chapter)" }
        var label: String { (book == "Psalms" ? "Psalm" : book) + " \(chapter)" }
    }

    let chapters: [Chapter]
    private let positions: [String: Int]

    init(_ chapters: [Chapter]) {
        self.chapters = chapters
        var positions: [String: Int] = [:]
        for (i, c) in chapters.enumerated() { positions[c.id] = i }
        self.positions = positions
    }

    var isEmpty: Bool { chapters.isEmpty }

    func index(book: String, chapter: Int) -> Int? { positions["\(book) \(chapter)"] }

    func chapter(book: String, chapter: Int) -> Chapter? { index(book: book, chapter: chapter).map { chapters[$0] } }

    /// The chapter after (or before) one, on through the books; nil past Revelation 22 (or before Genesis 1).
    func neighbour(of current: Chapter, _ offset: Int) -> Chapter? {
        guard let i = index(book: current.book, chapter: current.chapter), chapters.indices.contains(i + offset) else { return nil }
        return chapters[i + offset]
    }

    func book(_ name: String) -> [Chapter] { chapters.filter { $0.book == name } }

    /// The books in order, each with its chapters' total size and length.
    func books() -> [(book: String, chapters: Int, bytes: Int, seconds: Double)] {
        var out: [(book: String, chapters: Int, bytes: Int, seconds: Double)] = []
        for c in chapters {
            if out.last?.book == c.book {
                out[out.count - 1].chapters += 1
                out[out.count - 1].bytes += c.bytes
                out[out.count - 1].seconds += c.seconds
            } else {
                out.append((c.book, 1, c.bytes, c.seconds))
            }
        }
        return out
    }

    // MARK: Where the files are

    /// Where this device keeps the recording: on the Mac the downloads folder the build names (if
    /// it's there), else, as on iPhone and iPad, Application Support/Audio/WEB.
    static func folder(info: [String: String]) -> URL {
        #if os(macOS)
        if let path = info["audio_folder"], !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        #endif
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["WOL_AUDIO_DIR"] { return URL(fileURLWithPath: dir, isDirectory: true) }
        #endif
        #if os(macOS)
        return ReferenceData.folder.appending(path: "Audio/WEB", directoryHint: .isDirectory)  // the Mac isn't sandboxed
        #else
        return URL.applicationSupportDirectory.appending(path: "Audio/WEB", directoryHint: .isDirectory)
        #endif
    }

    /// The chapter's file on this device, if it's here whole.
    static func file(_ c: Chapter, in folder: URL) -> URL? {
        let url = folder.appending(path: c.file)
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size == c.bytes else { return nil }
        return url
    }

    func missing(_ list: [Chapter], in folder: URL) -> [Chapter] { list.filter { Self.file($0, in: folder) == nil } }

    /// The books on this device, with how many of their chapters are here and their size.
    func downloaded(in folder: URL) -> [(book: String, have: Int, of: Int, bytes: Int)] {
        books().compactMap { b in
            let here = book(b.book).filter { Self.file($0, in: folder) != nil }
            return here.isEmpty ? nil : (b.book, here.count, b.chapters, here.reduce(0) { $0 + $1.bytes })
        }
    }

    /// Where the source serves a chapter.
    static func source(_ c: Chapter, base: String) -> URL? {
        URL(string: base + (c.file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? c.file))
    }

    enum Problem: Error, Equatable, LocalizedError {
        case damaged(String)
        var errorDescription: String? {
            switch self {
            case .damaged(let label): "\(label) didn’t come through whole (it doesn’t match the Mac’s copy); try again later."
            }
        }
    }

    /// A fetched file checked against the Mac's SHA-256 and size, then put in place (and left out
    /// of the device's backup); a file that doesn't match is thrown away.
    static func keep(_ fetched: URL, as c: Chapter, in folder: URL) throws -> URL {
        let fm = FileManager.default
        let data = try Data(contentsOf: fetched, options: .mappedIfSafe)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == c.bytes, sha == c.sha256 else {
            try? fm.removeItem(at: fetched)
            throw Problem.damaged(c.label)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var target = folder.appending(path: c.file)
        try? fm.removeItem(at: target)
        try fm.moveItem(at: fetched, to: target)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
        return target
    }

    /// Takes a book's chapters off this device (never the Mac's own copy in the downloads folder).
    @discardableResult
    func remove(book name: String, from folder: URL) -> Int {
        var removed = 0
        for c in book(name) where (try? FileManager.default.removeItem(at: folder.appending(path: c.file))) != nil { removed += 1 }
        return removed
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–:––" }
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static let speeds: [Double] = [0.75, 1, 1.25, 1.5, 1.75, 2]
}
