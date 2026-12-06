import Foundation

/// One read-only SQLite connection per reference file, kept open (lane speed-audit, fix 13):
/// `Meaning`, the vault's vectors and Where they differ opened `meaning.sqlite3` or
/// `differ.sqlite3` afresh on every call (a verse read, a count), paying `sqlite3_open` and the
/// schema read each time. The files can change under the app (the server on 4317 writes new
/// vectors; a rebuild replaces the file), so the reader is kept only while the file is the same
/// one: its identity (inode and device) is checked on each ask, and a file replaced, removed or
/// newly made gets a fresh connection. A reader is FULLMUTEX and prepares each statement per
/// query (SQLiteReader), so sharing it across threads is safe; the table of readers has its lock.
enum KeptReaders {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var readers: [String: (identity: String, reader: SQLiteReader)] = [:]
    #if DEBUG
    /// How many connections were opened (the tests count: a second ask opens nothing).
    nonisolated(unsafe) private(set) static var opens = 0
    #endif

    /// The file's identity: nil when it isn't there.
    private static func identity(of url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let device = (attributes[.systemNumber] as? NSNumber)?.int64Value ?? 0
        return "\(device):\(inode)"
    }

    /// The kept reader for `url`, opened on the first ask (nil when the file isn't there).
    static func reader(for url: URL) -> SQLiteReader? {
        let key = url.standardizedFileURL.path
        guard let now = identity(of: url) else {
            lock.lock()
            readers[key] = nil
            lock.unlock()
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        if let kept = readers[key], kept.identity == now { return kept.reader }
        guard let opened = SQLiteReader(url) else {
            readers[key] = nil
            return nil
        }
        #if DEBUG
        opens += 1
        #endif
        readers[key] = (now, opened)
        return opened
    }

    /// Lets go of every kept reader (the tests, between files).
    static func dropAll() {
        lock.lock()
        readers.removeAll()
        lock.unlock()
    }
}
