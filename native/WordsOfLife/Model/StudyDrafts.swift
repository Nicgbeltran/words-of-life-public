import Foundation

/// Words typed on a topic study's page or in the Topic Guide and not saved yet, kept per window in
/// a file of their own as they're typed (as Clippings' comments are, ClippingCommentEditing). Those
/// pages are tabs (lane Every tab), and a tab can be closed, a layout applied, or the window's tiles
/// replaced (the iPad's drawing box) with words still unsaved: the page reads them back when it's
/// built again (Codex's data-safety review, rounds 1–4). A file goes once its words are saved.
///
/// A study's title and introduction each have a file per editor (the window and the tab it's in),
/// with the field's saved text they were typed over, so words typed over a field another window has
/// since changed are offered, never saved over it unseen. A new study in the Topic Guide has no id
/// yet: its draft (the theme, the things ticked, the title, the introduction) is the tab's until Save
/// creates the study.
///
/// Ask my notes' question being typed is the tab's too (lane ask-unfinished-question, W2-06): kept as
/// it's typed, gone once it's asked or the field is emptied. Nothing of it is kept once asked.
enum StudyDrafts {
    struct Field: Codable, Equatable {
        var text: String
        /// The field's saved text when he began typing: changed since, his save is refused
        /// (StudyActions.updateStudy's `expected…`), never written over another window's unseen.
        var from: String
    }

    struct Guide: Codable, Equatable {
        var query: String
        /// The ticked things' keys (StudyItem.key), found again in the guide's result.
        var keys: [String]
        var title: String
        var introduction: String
    }

    static func folder(_ store: URL) -> URL { store.appending(path: "StudyDrafts", directoryHint: .isDirectory) }

    /// A study's field ("title", "introduction") in this window's tab `host` (each editor its own
    /// file, so two editors of one study never take or remove each other's words).
    static func field(_ store: URL, slot: Int, host: String = "", study: String, _ name: String) -> URL {
        folder(store).appending(path: "window-\(slot)-\(safe(host))-study-\(safe(study))-\(name).json")
    }

    /// The Topic Guide's new study in this window's tab `host`, or its additions to a study.
    static func guide(_ store: URL, slot: Int, host: String = "", into: String?) -> URL {
        folder(store).appending(path: "window-\(slot)-\(safe(host))-guide-" + (into.map { "addto-" + safe($0) } ?? "new") + ".json")
    }

    /// Ask my notes' question not asked yet.
    struct Ask: Codable, Equatable {
        var text: String
    }

    /// Ask my notes' unasked question in this window's tab `host` ("" for the sheet).
    static func ask(_ store: URL, slot: Int, host: String = "") -> URL {
        folder(store).appending(path: "window-\(slot)-\(safe(host))-ask.json")
    }

    /// A Study Board card being typed in, in this window's tab `host` (lane board-text-boxes).
    static func boardCard(_ store: URL, slot: Int, host: String = "", board: String) -> URL {
        folder(store).appending(path: "window-\(slot)-\(safe(host))-boardcard-\(safe(board)).json")
    }

    /// Every window's and tab's card left unsaved on a board, so one typed in a tab that's gone comes back too.
    static func boardCards(_ store: URL, board: String) -> [URL] {
        let end = "-boardcard-\(safe(board)).json"
        return ((try? FileManager.default.contentsOfDirectory(at: folder(store), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(end) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The question as typed, kept; an emptied field keeps no file. False when it couldn't be kept.
    @discardableResult
    static func keepAsk(_ text: String, _ url: URL) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { remove(url); return true }
        return write(Ask(text: text), url)
    }

    static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    /// Kept at once, whole (an atomic write): a file never holds half of what was typed.
    @discardableResult
    static func write<T: Encodable>(_ value: T, _ url: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(value).write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    /// (These names are the first released ones: no build before 0.92.0 wrote a recovery file.)
    ///
    /// A file name's part for any text: readable letters, at most 40 of them, then a hash of the whole
    /// (FNV-1a, the same on every launch and device), so a long theme or tab id never makes a name
    /// past the file system's 255 bytes and two near-alike ones never share a file (Codex, round 2).
    static func safe(_ s: String) -> String {
        let plain = String(s.unicodeScalars.prefix(40).map { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" ? Character($0) : "_" })
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return plain + "-" + String(hash, radix: 16)
    }
}
