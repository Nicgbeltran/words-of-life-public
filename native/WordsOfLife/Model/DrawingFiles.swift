import Foundation
import os
import SQLite3
import SwiftData

/// Drawings whose picture should be in a file beside the store but isn't there.
///
/// A drawing's bytes are `@Attribute(.externalStorage)`: Core Data keeps a large one in a file in
/// the store's hidden support folder (`.Study_SUPPORT/_EXTERNAL_DATA/<UUID>`) and only a reference
/// to it in the row. A copy of the study made without that folder still has the rows, and reading
/// such a drawing's `data` traps in SwiftData ("Could not cast value of type Optional<Any> to
/// Data"): Words of Life quit at launch, in the backup's export (2026-10-06). So everything that
/// reads a drawing's bytes asks here first (StudyActions.drawingBytes), and such a drawing reads as
/// not here: its picture says so, the archive and the day's backup stop rather than leave it out
/// (the last whole ones keep its picture), and the app says what's wrong once at launch.
enum DrawingFiles {
    /// What was found, by store and table. An unfair lock, held through a scan: whoever asks while a scan is
    /// under way waits for its answer and never takes a default, and the lock gives the waiter's priority to
    /// the thread that holds it, so the main thread waiting on the launch's worker (`begin`) is never behind
    /// lower-priority work (lane launch-speed).
    private static let found = OSAllocatedUnfairLock(initialState: Found())
    private struct Found: Sendable {
        var known: [String: Set<String>] = [:]
        /// Scans that didn't finish, one after another, by store and table.
        var failed: [String: Int] = [:]
    }
    /// After this many scans in a row that didn't finish, a table is no longer scanned in this launch: a store
    /// that stays locked would otherwise hold the main thread for the busy timeout at every ask (once per
    /// place read). From then on it answers as a scan that didn't finish answers, at once. Not kept as an
    /// answer (`isKept` stays false), and gone with the launch.
    static let failedScansAllowed = 3
    /// How long a scan waits for another connection's lock on the store before it gives up, in milliseconds.
    /// (A variable so a test can shorten it; nothing else sets it.)
    nonisolated(unsafe) static var busyTimeout: Int32 = 2000

    /// The drawings in `context`'s store whose file is missing, found once per store and launch
    /// (files go missing when a store is copied, not while it's open). None for a store in memory.
    static func missing(in context: ModelContext) -> Set<String> { missing(in: context, table: "ZDRAWING") }

    /// The same for photos on handwritten pages (PagePhotos.swift), whose bytes are kept the same
    /// way: such a photo draws as not here, and the archive stops rather than leave it out.
    static func missingPhotos(in context: ModelContext) -> Set<String> { missing(in: context, table: "ZPAGEPHOTO") }

    /// The same for margin and room writing's legacy blobs and writing pieces (lane N2), which the
    /// background move reads for every record: one with a missing file reads as unreadable, never
    /// as empty, and stops the archive.
    static func missingPageWriting(in context: ModelContext) -> Set<String> { missing(in: context, table: "ZPAGEWRITING", column: "ZDRAWING") }
    static func missingPieces(in context: ModelContext) -> Set<String> { missing(in: context, table: "ZWRITINGPIECE", column: "ZELEMENTS") }

    private static func missing(in context: ModelContext, table: String, column: String = "ZDATA") -> Set<String> {
        guard let url = storeURL(context.container) else { return [] }
        return missing(at: url, table: table, column: column)
    }

    /// The store's file, when it has one that is there.
    private static func storeURL(_ container: ModelContainer) -> URL? {
        guard let url = container.configurations.first?.url, url.isFileURL, url.path != "/dev/null",
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// The launch's two checks (every piece of writing, every drawing) begun on a worker as soon as the store
    /// is open, so they run beside the model's making, not in front of it: the scan reads every piece's bytes
    /// from a cold disk (152 of the 212 ms `warmWriting` held the Mac's main thread; about a second of the
    /// iPad's launch), and it is plain SQLite on the store's file, read-only, on its own connection. Only the
    /// store's URL crosses to the worker: SwiftData stays on its actor. Whoever asks before the worker is done
    /// waits on the lock for the same answer; whoever asks before it has begun scans as it always did. Called
    /// once `Store.makeContainer` has returned, never across a migration.
    static func begin(_ container: ModelContainer) {
        guard let url = storeURL(container) else { return }
        Task.detached(priority: .userInitiated) {
            _ = missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS")
            _ = missing(at: url, table: "ZDRAWING")
            LaunchPhases.mark(.checked)
        }
    }

    /// What is missing in one table of the store at `url`, kept once a scan has read the table through. A scan
    /// that couldn't (another connection's lock outlasting the wait, a file that wouldn't open) answers none,
    /// as it always has, and is not kept: the next ask scans again, where a kept "none" would have let a
    /// missing file be read (and trap) for the rest of the launch. Three such scans running and the table is
    /// given up on for this launch (`failedScansAllowed`): the same answer, without the wait.
    static func missing(at url: URL, table: String, column: String = "ZDATA") -> Set<String> {
        // What the main thread spends here, for a launch's row: the scan, or the wait for the worker's.
        let phase = Thread.isMainThread ? LaunchPhases.begin(.missing) : nil
        defer { if let phase { LaunchPhases.end(phase) } }
        let key = url.path + "#" + table
        return found.withLockUnchecked { found in
            if let kept = found.known[key] { return kept }
            // Given up on for this launch: no more waiting on a store that stays locked.
            guard found.failed[key, default: 0] < failedScansAllowed else { return [] }
            switch scan(store: url, table: table, column: column) {
            case .read(let missing): found.known[key] = missing; found.failed[key] = nil; return missing
            // No such table or column (another layout): nothing to find, now or at the next ask.
            case .unknownLayout: found.known[key] = []; found.failed[key] = nil; return []
            case .failed:
                found.failed[key, default: 0] += 1
                if found.failed[key] == failedScansAllowed {
                    Store.log.error("Which files are missing couldn't be read \(failedScansAllowed) times running (\(table, privacy: .public)): not asked again this launch")
                }
                return []
            }
        }
    }

    /// Forgets what was found, for a store opened afresh (tests).
    static func forget() { found.withLock { $0 = Found() } }

    /// Whether an answer is kept for a table of the store at `url` (tests).
    static func isKept(at url: URL, table: String) -> Bool { found.withLock { $0.known[url.path + "#" + table] != nil } }
    /// Whether a table of the store at `url` is no longer scanned in this launch (tests).
    static func gaveUp(at url: URL, table: String) -> Bool { found.withLock { $0.failed[url.path + "#" + table, default: 0] >= failedScansAllowed } }

    /// How a scan ended: the table read through to its end, a store with no such table or column, or a scan
    /// that didn't finish.
    enum Scan: Equatable {
        case read(Set<String>), unknownLayout, failed
    }

    /// Reads the store's table of drawings, read-only: a row whose data is a reference to a file
    /// (Core Data marks it with a first byte of 2, then the file's name) that isn't in the
    /// support folder. Anything unexpected (no table, another layout) finds nothing, as before.
    static func missing(store url: URL, table: String = "ZDRAWING", column: String = "ZDATA") -> Set<String> {
        if case .read(let missing) = scan(store: url, table: table, column: column) { return missing }
        return []
    }

    /// The scan itself. It waits `busyTimeout` for another connection's lock, and says `read` only when the
    /// last step answered that the table is done.
    static func scan(store url: URL, table: String = "ZDRAWING", column: String = "ZDATA") -> Scan {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return .failed
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, busyTimeout)
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, "SELECT ZUID, \(column) FROM \(table) WHERE substr(\(column), 1, 1) = x'02'", -1, &statement, nil)
        guard prepared == SQLITE_OK else {
            sqlite3_finalize(statement)
            // SQLITE_ERROR is the statement itself (no such table, no such column); anything else is the file or a lock.
            return prepared == SQLITE_ERROR ? .unknownLayout : .failed
        }
        defer { sqlite3_finalize(statement) }
        let support = url.deletingLastPathComponent()
            .appending(path: "." + url.deletingPathExtension().lastPathComponent + "_SUPPORT/_EXTERNAL_DATA", directoryHint: .isDirectory)
        var found: Set<String> = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            guard let uidText = sqlite3_column_text(statement, 0), let blob = sqlite3_column_blob(statement, 1) else { continue }
            let length = Int(sqlite3_column_bytes(statement, 1))
            guard length > 1 else { continue }
            let bytes = Data(bytes: blob, count: length).dropFirst().prefix { $0 != 0 }
            guard let name = String(data: bytes, encoding: .utf8), !name.isEmpty, !name.contains("/") else { continue }
            if !FileManager.default.fileExists(atPath: support.appending(path: name).path) {
                found.insert(String(cString: uidText))
            }
        }
        return step == SQLITE_DONE ? .read(found) : .failed
    }

    /// What the app says at launch when some are missing.
    static func problem(_ count: Int) -> String {
        (count == 1 ? "A drawing's picture is" : "\(count) drawings' pictures are")
            + " missing from the study's folder (the hidden .Study_SUPPORT folder beside Study.store), so "
            + (count == 1 ? "it shows" : "they show") + " as not here, and the archive and today's backup weren't written"
            + " (the last whole ones still have " + (count == 1 ? "it" : "them") + "). Notes and their words are fine."
    }
}

extension StudyActions {
    /// A drawing's stored bytes, or nil when its file is missing (DrawingFiles): read through here,
    /// never `Drawing.data` directly, which traps for such a drawing.
    func drawingBytes(_ drawing: Drawing) -> Data? {
        DrawingFiles.missing(in: context).contains(drawing.uid) ? nil : drawing.data
    }

    /// A photo's stored bytes, or nil when its file is missing: read through here, never
    /// `PagePhoto.data` directly (PagePhotos.swift).
    func photoBytes(_ photo: PagePhoto) -> Data? {
        DrawingFiles.missingPhotos(in: context).contains(photo.uid) ? nil : photo.data
    }
}
