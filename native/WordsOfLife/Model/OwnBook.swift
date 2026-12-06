import CryptoKit
import Foundation
import SwiftData

/// A book a person added with Add a Book… (lane own-books, docs/lanes/own-books.md): read once, on
/// the device it was added on (OwnBookReader), and kept in the study as the books file keeps a
/// classic book, so it syncs to their other devices and every device shows the same pages. Its
/// file travels in its own record (`OwnBookFile`), so a stalled upload never holds the book.
///
/// Its uid comes from the file: `own-` and the first 16 hex digits of the file's SHA-256, so the
/// same file added on two devices is one book, and adding a file again finds it (in Trash too).
/// Two records of one uid (two devices before they synced, a restore) are both kept; every device
/// shows the same one (`OwnBooks.chosen`). A book is never read again once it has its blocks.
@Model
final class OwnBook {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var title: String = ""
    @Attribute(.allowsCloudEncryption) var author: String = ""
    @Attribute(.allowsCloudEncryption) var fileName: String = ""
    /// "pdf", "epub" or "text".
    var kind: String = "pdf"
    /// How it was split: "outline", "headings", "pages", "whole".
    var split: String = ""
    /// The book as read: `OwnBooks.Content`, zlib-compressed JSON.
    @Attribute(.externalStorage) var content: Data = Data()
    /// SHA-256 of `content`: the tie-break between two copies of one uid.
    var contentSHA: String = ""
    /// SHA-256 of the file it was read from.
    var fileSHA: String = ""
    var readerVersion: Int = 0
    var sections: Int = 0
    var words: Int = 0
    var references: Int = 0
    var addedAt: Date = Date.now
    /// In Trash; restorable. Nothing on the book (notes, marks, ink) goes with it.
    var deletedAt: Date?
    /// Ordered Trash/Restore and renames across copies of this uid.
    var stateVersion: Int = 0

    init(uid: String, title: String, author: String, fileName: String, kind: String, split: String, content: Data,
         fileSHA: String, sections: Int, words: Int, references: Int) {
        self.uid = uid
        self.title = title
        self.author = author
        self.fileName = fileName
        self.kind = kind
        self.split = split
        self.content = content
        self.contentSHA = OwnBookReader.sha256(content)
        self.fileSHA = fileSHA
        self.readerVersion = OwnBookReader.version
        self.sections = sections
        self.words = words
        self.references = references
    }
}

/// The file an own book was read from (PDF Pages shows it), in a record of its own.
@Model
final class OwnBookFile {
    /// The book's uid.
    var bookUID: String = ""
    var sha256: String = ""
    var kind: String = "pdf"
    @Attribute(.externalStorage) var data: Data = Data()
    var addedAt: Date = Date.now

    init(bookUID: String, sha256: String, kind: String, data: Data) {
        self.bookUID = bookUID
        self.sha256 = sha256
        self.kind = kind
        self.data = data
    }
}

/// Own books' rules: ids, the copy every device shows, and the stored form of a book's pages.
enum OwnBooks {
    /// A book's uid from its file's SHA-256.
    static func uid(fileSHA: String) -> String { "own-" + String(fileSHA.prefix(16)) }

    /// Whether a books-file id is an own book's.
    static func isOwn(_ id: String) -> Bool { id.hasPrefix("own-") }

    /// The copy of a uid every device shows: the earliest added, then the smallest content checksum.
    /// The others are kept, never deleted.
    static func chosen(_ copies: [OwnBook]) -> OwnBook? {
        copies.min { a, b in
            a.addedAt != b.addedAt ? a.addedAt < b.addedAt : a.contentSHA < b.contentSHA
        }
    }

    /// One book per uid, the chosen copy of each.
    static func chosenByUID(_ all: [OwnBook]) -> [OwnBook] {
        Dictionary(grouping: all, by: \.uid).values.compactMap { chosen($0) }.sorted { $0.addedAt < $1.addedAt }
    }

    /// The copy whose state (Trash, name) counts: the highest `stateVersion`; a tie goes the same way
    /// on every device, to the earliest added, then the smallest content checksum.
    static func latest(_ copies: [OwnBook]) -> OwnBook? {
        copies.max { a, b in
            if a.stateVersion != b.stateVersion { return a.stateVersion < b.stateVersion }
            if a.addedAt != b.addedAt { return a.addedAt > b.addedAt }
            return a.contentSHA > b.contentSHA
        }
    }

    /// Whether a uid is in Trash, as its latest copy says.
    static func isTrashed(_ copies: [OwnBook]) -> Bool { latest(copies)?.deletedAt != nil }

    /// The title and author shown for a uid: its latest copy's (a rename).
    static func current(_ copies: [OwnBook]) -> OwnBook? { latest(copies) }

    // MARK: The stored pages

    /// A book's sections as stored: their titles, depths and blocks (the books file's block rows).
    struct Content: Sendable, Equatable {
        struct Section: Sendable, Equatable {
            var title: String
            var depth: Int
            /// The section's paragraphs in the books file's body format (zlib JSON).
            var body: Data
            var words: Int
        }
        var sections: [Section]

        init(sections: [Section]) { self.sections = sections }

        init(book: OwnBookReader.Book) {
            sections = book.sections.map { Section(title: $0.title, depth: $0.depth, body: OwnBookReader.body($0.blocks), words: $0.words) }
        }

        /// zlib-compressed JSON: `{"v":1,"sections":[{"t":title,"d":depth,"w":words,"b":base64 body}]}`.
        func encoded() -> Data {
            let rows: [[String: Any]] = sections.map { ["t": $0.title, "d": $0.depth, "w": $0.words, "b": $0.body.base64EncodedString()] }
            let json = (try? JSONSerialization.data(withJSONObject: ["v": 1, "sections": rows], options: [.sortedKeys])) ?? Data()
            return OwnBookReader.zlib(json)
        }

        static func decoded(_ data: Data) -> Content? {
            guard let json = Sermons.inflate(data),
                  let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
                  let rows = root["sections"] as? [[String: Any]] else { return nil }
            return Content(sections: rows.map { row in
                Section(title: row["t"] as? String ?? "", depth: row["d"] as? Int ?? 0,
                        body: (row["b"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data(), words: row["w"] as? Int ?? 0)
            })
        }
    }
}
