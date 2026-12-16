import Foundation
import SQLite3

/// The books a person added, as each device reads them (lane own-books): `ownbooks.sqlite3` under
/// the study's own folder, with the books file's tables (books, sections, section_refs,
/// sections_fts), built from the synced `OwnBook` records so `Books` reads an own book as it reads a
/// classic one. Derived: never exported, built again when missing. A debug copy with
/// `WOL_STORE_DIR` builds its own beside its scratch store, never the installed app's.
///
/// Section ids are negative, from the book's uid and the section's place, so they never meet the
/// library's and are the same after every rebuild (a page is found by place either way).
enum OwnBooksIndex {
    static func folder(store: URL = Store.folder) -> URL { store.appending(path: "OwnBooks", directoryHint: .isDirectory) }
    static func url(store: URL = Store.folder) -> URL { folder(store: store).appending(path: "ownbooks.sqlite3") }

    /// What one book gives the index.
    struct Entry: Sendable, Equatable {
        var uid: String
        var title: String
        var author: String
        var fileName: String
        var order: Int
        /// The pages as stored (`OwnBooks.Content.encoded`), decoded on the indexer's queue, never the main actor.
        var content: Data
    }

    /// A section's id: negative, from the uid's hex digits and the section's place.
    static func sectionID(uid: String, ord: Int) -> Int {
        let hex = uid.hasPrefix("own-") ? uid.dropFirst(4).prefix(10) : Substring(uid.prefix(10))
        let book = Int(hex, radix: 16) ?? abs(uid.hashValue & 0xFF_FFFF_FFFF)
        return -((book << 20) | (ord + 1))
    }

    /// The order own books take in the books table, after every library book.
    static let firstOrder = 1_000_000

    /// Writes the index at `url`: a new file beside it, then renamed over it (readers follow a
    /// renamed file, SQLiteReader). Throws on any failure, leaving the old index in place.
    /// What an index was built from (`AppModel.ownBooksStampNow`), from its `meta`; nil when it has none.
    static func storedStamp(at url: URL) -> [String]? {
        guard let db = SQLiteReader(url) else { return nil }
        var found: [String]?
        db.query("SELECT value FROM meta WHERE key='stamp'") { r in
            found = (try? JSONSerialization.jsonObject(with: Data(r.text(0).utf8))) as? [String]
        }
        return found
    }

    static func write(_ entries: [Entry], stamp: [String] = [], to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appending(path: ".building-\(UUID().uuidString).sqlite3")
        defer { try? fm.removeItem(at: temp) }
        var db: OpaquePointer?
        guard sqlite3_open_v2(temp.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw OwnBookReader.Failure.unreadable
        }
        // Closed once: by hand before the rename on success, or here when a step throws. A second close on a freed
        // handle can land on a connection another thread opened at the same address (SwiftData's) and abort the app.
        var closed = false
        defer { if !closed { sqlite3_close(db) } }
        func exec(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                throw NSError(domain: "OwnBooksIndex", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
        }
        try exec("""
            PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF;
            CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT, author TEXT, written TEXT, grp TEXT, licence TEXT,
                ord INTEGER, sections INTEGER, words INTEGER, refs INTEGER);
            CREATE TABLE sections(id INTEGER PRIMARY KEY, book TEXT, ord INTEGER, parent INTEGER, depth INTEGER, title TEXT,
                body BLOB, words INTEGER, children INTEGER);
            CREATE TABLE section_refs(section INTEGER, book TEXT, start INTEGER, finish INTEGER, para INTEGER, note INTEGER);
            CREATE VIRTUAL TABLE sections_fts USING fts5(title, body, content='', tokenize='porter unicode61');
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
            BEGIN;
            """)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func run(_ sql: String, _ values: [Any?]) throws {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw NSError(domain: "OwnBooksIndex", code: 2, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
            defer { sqlite3_finalize(statement) }
            for (i, value) in values.enumerated() {
                let index = Int32(i + 1)
                switch value {
                case let v as Int: sqlite3_bind_int64(statement, index, Int64(v))
                case let v as String: sqlite3_bind_text(statement, index, v, -1, transient)
                case let v as Data:
                    _ = v.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(v.count), transient) }
                default: sqlite3_bind_null(statement, index)
                }
            }
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw NSError(domain: "OwnBooksIndex", code: 3, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
        }
        let stampJSON = String(decoding: (try? JSONSerialization.data(withJSONObject: stamp)) ?? Data("[]".utf8), as: UTF8.self)
        try run("INSERT INTO meta VALUES('stamp', ?)", [stampJSON])
        for entry in entries {
            guard let content = OwnBooks.Content.decoded(entry.content) else { continue }
            var parents: [(depth: Int, id: Int)] = []
            var children: [Int: Int] = [:]
            var rows: [(id: Int, ord: Int, parent: Int?, section: OwnBooks.Content.Section)] = []
            for (ord, section) in content.sections.enumerated() {
                let id = sectionID(uid: entry.uid, ord: ord)
                while let last = parents.last, last.depth >= section.depth { parents.removeLast() }
                let parent = parents.last?.id
                if let parent { children[parent, default: 0] += 1 }
                rows.append((id, ord, parent, section))
                parents.append((section.depth, id))
            }
            var words = 0, refs = 0
            for row in rows {
                let blocks = row.section.body.isEmpty ? [] : OwnBookReader.blocks(row.section.body)
                let plain = blocks.map(\.plain).joined(separator: "\n")
                words += row.section.words
                try run("INSERT INTO sections VALUES(?,?,?,?,?,?,?,?,?)",
                        [row.id, entry.uid, row.ord, row.parent, row.section.depth, row.section.title,
                         blocks.isEmpty ? nil : row.section.body, row.section.words, children[row.id] ?? 0])
                for (para, block) in blocks.enumerated() {
                    for case .ref(_, let ref) in block.spans {
                        refs += 1
                        try run("INSERT INTO section_refs VALUES(?,?,?,?,?,?)",
                                [row.id, ref.book, ref.start, ref.finish, para, block.kind == "n" ? 1 : 0])
                    }
                }
                try run("INSERT INTO sections_fts(rowid,title,body) VALUES(?,?,?)", [row.id, row.section.title, plain])
            }
            let source = entry.fileName.isEmpty ? "Added by you" : "Added by you, from \(entry.fileName)"
            try run("INSERT INTO books VALUES(?,?,?,?,?,?,?,?,?,?)",
                    [entry.uid, entry.title, entry.author, "", "", source, firstOrder + entry.order, rows.count, words, refs])
        }
        try exec("""
            CREATE INDEX refs_by_passage ON section_refs(book, start, finish, section);
            CREATE INDEX sections_by_book ON sections(book, ord);
            CREATE INDEX sections_by_parent ON sections(parent);
            COMMIT;
            """)
        sqlite3_close(db)
        closed = true
        // Into place by rename: an open reader moves to the new file on its next query.
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: url)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var placed = url
        try? placed.setResourceValues(values)
    }
}

/// Builds the index one at a time, newest wins: a build started before another one never replaces
/// the newer index (each build takes a generation, and only the latest one writes).
final class OwnBooksIndexer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "own-books-index", qos: .utility)
    private let lock = NSLock()
    private var latest = 0
    let url: URL

    init(url: URL) { self.url = url }

    /// Builds from `entries` on the worker; `done` runs on the main queue once this build is in place
    /// (not when a newer one replaced it first).
    func rebuild(_ entries: [OwnBooksIndex.Entry], stamp: [String] = [], done: @escaping @Sendable () -> Void = {}) {
        lock.lock(); latest += 1; let generation = latest; lock.unlock()
        queue.async { [self] in
            guard isLatest(generation) else { return }
            do {
                try OwnBooksIndex.write(entries, stamp: stamp, to: url)
                if isLatest(generation) { DispatchQueue.main.async { done() } }
            } catch {
                Store.log.error("Own books index not built: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Waits for the builds asked for so far (tests).
    func wait() { queue.sync {} }

    private func isLatest(_ generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == latest
    }
}
