import CryptoKit
import Foundation

/// A text read aloud by the voice on the device (lane read-aloud): a Bible chapter or a book page,
/// cut into sentences by SpeechScript. Plays as the third source of the one player
/// (App/AudioPlayer.swift), beside the World English Bible recording and sermon recordings.
struct SpokenText: Equatable, Sendable {
    enum Place: Hashable, Sendable {
        /// A chapter in the Bible the page showed (`bible`: "NASB95", "ESV"…).
        case bible(bible: String, book: String, chapter: Int)
        /// A book, commentary, sermon or vault page.
        case page(Reading.PageID)
    }

    var place: Place
    /// What the bar and the lock screen call it: "Psalm 23", a page's title.
    var title: String
    /// What it is read from: "NASB95", a book's title.
    var from: String
    var units: [SpeechUnit]

    var isBible: Bool { if case .bible = place { return true } else { return false } }

    /// The first sentence at or after a paragraph (a book page started where it's scrolled to).
    func unit(atParagraph paragraph: Int) -> Int {
        units.firstIndex { ($0.paragraph ?? 0) >= paragraph } ?? 0
    }

    /// The first sentence of a verse.
    func unit(atVerse verse: Int) -> Int {
        units.firstIndex { ($0.verses?.upperBound ?? 0) >= verse } ?? 0
    }
}

/// The time line of a text read aloud: each sentence's length (as rendered, or estimated from its
/// letters until then), so the bar has a time and a length and a seek lands in a sentence.
struct SpokenTimeline: Equatable {
    private(set) var lengths: [Double?]
    private(set) var estimates: [Double]

    init(_ units: [SpeechUnit] = []) {
        lengths = Array(repeating: nil, count: units.count)
        estimates = units.map(Self.estimate)
    }

    var count: Int { estimates.count }

    /// Seconds a sentence takes once rendered and its silences set (ReadAloudVoice.finish):
    /// measured on Easton reading 83 sentences of Spurgeon, about 20.5 letters a second plus the
    /// lead-in and the sentence's own pause.
    static func estimate(_ unit: SpeechUnit) -> Double {
        ReadAloudVoice.lead + ReadAloudVoice.tail + Double(spokenLetters(unit.text)) / 20.5 + unit.pause
    }

    /// Letters as the voice says them: digits become words ("23" is "twenty-three").
    static func spokenLetters(_ text: String) -> Int {
        var count = 0, digits = 0
        for ch in text {
            if ch.isNumber { digits += 1; continue }
            if digits > 0 { count += digits * 6; digits = 0 }
            count += 1
        }
        return count + digits * 6
    }

    func length(_ i: Int) -> Double { lengths.indices.contains(i) ? (lengths[i] ?? estimates[i]) : 0 }

    func start(of i: Int) -> Double {
        var t = 0.0
        for k in 0..<min(i, count) { t += length(k) }
        return t
    }

    var total: Double { start(of: count) }

    /// The sentence playing at a time, and how far into it.
    func place(at seconds: Double) -> (unit: Int, offset: Double) {
        guard count > 0 else { return (0, 0) }
        var t = 0.0
        for i in 0..<count {
            let l = length(i)
            if seconds < t + l { return (i, max(0, seconds - t)) }
            t += l
        }
        return (count - 1, length(count - 1))
    }

    mutating func rendered(_ i: Int, seconds: Double) {
        guard lengths.indices.contains(i), seconds.isFinite, seconds > 0 else { return }
        lengths[i] = seconds
    }

    func isRendered(_ i: Int) -> Bool { lengths.indices.contains(i) && lengths[i] != nil }
}

/// When the Pencil last touched a page, the Bible's or a book's (the ink layer sets it: Views/
/// ScriptureInkView.swift). Following along pauses once the Pencil touches the page while a text is read,
/// and never scrolls or turns within seconds of a touch: a page that moves under a stroke under way puts
/// its later points where the page went (the data-safety review, lane read-aloud).
enum PencilActivity {
    static var last: Date?

    /// The Pencil touched the page since `start`, or in the last `seconds`.
    static func touched(since start: Date, orWithin seconds: TimeInterval = 10, now: Date = .now) -> Bool {
        guard let last else { return false }
        return last > start || now.timeIntervalSince(last) < seconds
    }
}

/// Where rendered sentences are kept: Caches/<the app>/ReadAloud, one small AAC file each, named by a hash of
/// everything that makes the sound (the words, the pause, the voice, the engine and the speech
/// script's rules), so a chapter heard again plays at once and a change to any of them renders anew.
/// Derived and per device: never backed up, never in the study, cleared oldest first past a size.
enum ReadAloudCache {
    static var folder: URL {
        // The Mac app isn't sandboxed: its Caches is the user's, so the folder carries the app's name.
        URL.cachesDirectory.appending(path: "\(AppIdentity.cachesFolder)/ReadAloud", directoryHint: .isDirectory)
    }

    static func key(_ unit: SpeechUnit, voice: String, engine: String) -> String {
        let text = "\(engine)|\(voice)|\(SpeechScript.version)|\(String(format: "%.2f", unit.pause))|\(unit.text)"
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func file(_ unit: SpeechUnit, voice: String, engine: String, in folder: URL = folder) -> URL {
        folder.appending(path: key(unit, voice: voice, engine: engine) + ".m4a")
    }

    /// The most kept: about 75 hours of reading on the Mac, half that on iPhone and iPad.
    static var limit: Int {
        #if os(macOS)
        2_000_000_000
        #else
        1_000_000_000
        #endif
    }

    /// Takes the oldest files off until the folder is under `limit`.
    static func trim(_ folder: URL = folder, limit: Int = limit) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentAccessDateKey, .contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        var rows = files.compactMap { url -> (URL, Int, Date)? in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), let size = v.fileSize else { return nil }
            return (url, size, v.contentAccessDate ?? v.contentModificationDate ?? .distantPast)
        }
        var total = rows.reduce(0) { $0 + $1.1 }
        guard total > limit else { return }
        rows.sort { $0.2 < $1.2 }
        for (url, size, _) in rows where total > limit {
            if (try? fm.removeItem(at: url)) != nil { total -= size }
        }
    }
}
