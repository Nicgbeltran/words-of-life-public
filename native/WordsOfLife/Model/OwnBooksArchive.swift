import Foundation
import SwiftData

/// Own books in the archive and the backups (lane own-books, docs/lanes/own-books.md › Data safety).
/// The archive's top-level `own_books` holds one row per uid: its name, state and pages (the read
/// blocks, compressed), never the file. Each file is written once beside the archive and beside the
/// daily backups, named by its checksum (`own-books/<sha>.<ext>`), and a backup's file is kept while
/// any kept backup names it. Only an Export the person chooses carries the files inline
/// (`own_book_files`). Restore brings each book back from its row whatever happens to its file, never
/// reads a file again, and keeps a local Trash or rename that is newer.
enum OwnBooksArchive {
    static let folderName = "own-books"

    static func sidecarName(sha: String, kind: String) -> String {
        "\(sha).\(kind == "text" ? "txt" : kind)"
    }

    // MARK: Export

    /// One row per uid: the chosen copy's pages, the latest name and Trash state.
    static func exportRows(_ books: [OwnBook], withContent: Bool = true) -> [[String: Any]] {
        Dictionary(grouping: books, by: \.uid).keys.sorted().compactMap { uid -> [String: Any]? in
            let copies = books.filter { $0.uid == uid }
            guard let chosen = OwnBooks.chosen(copies) else { return nil }
            let named = OwnBooks.current(copies) ?? chosen
            let trashedAt = OwnBooks.isTrashed(copies) ? copies.compactMap(\.deletedAt).max() : nil
            return ["id": uid, "title": named.title, "author": named.author, "file_name": chosen.fileName, "kind": chosen.kind,
                    "split": chosen.split, "content": withContent ? chosen.content.base64EncodedString() : "", "content_sha": chosen.contentSHA,
                    "file_sha": chosen.fileSHA, "reader_version": chosen.readerVersion, "sections": chosen.sections,
                    "words": chosen.words, "references": chosen.references, "added_at": StudyExport.iso(chosen.addedAt),
                    "deleted_at": StudyExport.iso(trashedAt), "state_version": copies.map(\.stateVersion).max() ?? 0]
        }
    }

    /// Each uid's chosen pages, for the snapshot's worker to put in as base64.
    static func contents(_ books: [OwnBook]) -> [String: Data] {
        var out: [String: Data] = [:]
        for (uid, copies) in Dictionary(grouping: books, by: \.uid) { if let chosen = OwnBooks.chosen(copies) { out[uid] = chosen.content } }
        return out
    }

    /// The files inline, for an Export the person chooses (never the continuous archive or a backup).
    static func inlineFileRows(_ files: [OwnBookFile]) -> [[String: Any]] {
        var seen = Set<String>()
        return files.sorted { $0.addedAt < $1.addedAt }.compactMap { file in
            guard !file.data.isEmpty, seen.insert(file.sha256).inserted else { return nil }
            return ["id": file.sha256, "sha": file.sha256, "kind": file.kind, "book": file.bookUID, "data": file.data.base64EncodedString()]
        }
    }

    /// Every own book file's bytes, for an Export the person chooses (base64 made on the worker).
    struct FileBytes: Sendable {
        var sha: String
        var kind: String
        var book: String
        var data: Data
    }

    static func fileBytes(_ context: ModelContext) -> [FileBytes] {
        var seen = Set<String>()
        return ((try? context.fetch(FetchDescriptor<OwnBookFile>())) ?? []).sorted { $0.addedAt < $1.addedAt }.compactMap { file in
            guard !file.data.isEmpty, seen.insert(file.sha256).inserted else { return nil }
            return FileBytes(sha: file.sha256, kind: file.kind, book: file.bookUID, data: file.data)
        }
    }

    /// An Export's archive with its own books' files inline (`own_book_files`), made on the worker.
    nonisolated static func withFiles(_ object: [String: Any], _ files: [FileBytes]) throws -> Data {
        var object = object
        if !files.isEmpty {
            object["own_book_files"] = files.map { ["id": $0.sha, "sha": $0.sha, "kind": $0.kind, "book": $0.book, "data": $0.data.base64EncodedString()] }
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// The files not yet beside these folders, with their bytes: read from the study only the first
    /// time a file is written there.
    static func missingSidecars(_ context: ModelContext, beside folders: [URL]) -> [(URL, Data)] {
        let files = (try? context.fetch(FetchDescriptor<OwnBookFile>())) ?? []
        guard !files.isEmpty else { return [] }
        var out: [(URL, Data)] = []
        var done = Set<String>()
        for file in files where !file.sha256.isEmpty {
            for folder in folders {
                let target = folder.appending(path: folderName).appending(path: sidecarName(sha: file.sha256, kind: file.kind))
                guard done.insert(target.path).inserted, !FileManager.default.fileExists(atPath: target.path) else { continue }
                let data = file.data
                if !data.isEmpty { out.append((target, data)) }
            }
        }
        return out
    }

    /// Writes files beside an archive (on the worker).
    nonisolated static func writeSidecars(_ items: [(URL, Data)]) {
        for (target, data) in items where !FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: target, options: .atomic)
        }
    }

    /// The backups' files no kept backup names any more go (after `Backups.prune` keeps its copies).
    nonisolated static func pruneSidecars(inBackups folder: URL) {
        let files = folder.appending(path: folderName)
        guard let sidecars = try? FileManager.default.contentsOfDirectory(at: files, includingPropertiesForKeys: nil), !sidecars.isEmpty else { return }
        var named = Set<String>()
        let kept = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let pattern = try? NSRegularExpression(pattern: #""file_sha"\s*:\s*"([0-9a-f]{64})""#) else { return }
        for backup in kept where backup.pathExtension == "json" {
            guard let text = try? String(contentsOf: backup, encoding: .utf8) else { return }  // can't read one: keep every file
            let ns = text as NSString
            for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) { named.insert(ns.substring(with: m.range(at: 1))) }
        }
        for sidecar in sidecars {
            let sha = sidecar.deletingPathExtension().lastPathComponent
            if !named.contains(sha) { try? FileManager.default.removeItem(at: sidecar) }
        }
    }

    // MARK: Restore

    /// Brings own books back from an archive: each from its row (its pages), under its uid; a newer
    /// local Trash or rename is kept; its file from the archive's own inline files or from
    /// `own-books/<sha>` beside the archive, when its checksum matches. Never reads a file again.
    @MainActor @discardableResult
    static func importRows(_ archive: [String: Any], context: ModelContext, filesBeside: URL?) -> Int {
        let rows = archive["own_books"] as? [[String: Any]] ?? []
        guard !rows.isEmpty else { return 0 }
        let actions = StudyActions(context: context)
        var inline: [String: Data] = [:]
        for f in archive["own_book_files"] as? [[String: Any]] ?? [] {
            if let sha = f["sha"] as? String, let data = (f["data"] as? String).flatMap({ Data(base64Encoded: $0) }) { inline[sha] = data }
        }
        let parse = ISO8601DateFormatter()
        parse.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ v: Any?) -> Date? {
            guard let s = v as? String else { return nil }
            return parse.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        }
        var made = 0
        for row in rows {
            guard let uid = row["id"] as? String, OwnBooks.isOwn(uid),
                  let content = (row["content"] as? String).flatMap({ Data(base64Encoded: $0) }),
                  OwnBooks.Content.decoded(content) != nil else { continue }
            let state = row["state_version"] as? Int ?? 0
            let copies = actions.ownBookCopies(uid)
            let kind = row["kind"] as? String ?? "pdf"
            let fileSHA = row["file_sha"] as? String ?? ""
            if copies.isEmpty {
                let book = OwnBook(uid: uid, title: row["title"] as? String ?? "", author: row["author"] as? String ?? "",
                                   fileName: row["file_name"] as? String ?? "", kind: kind, split: row["split"] as? String ?? "",
                                   content: content, fileSHA: fileSHA, sections: row["sections"] as? Int ?? 0,
                                   words: row["words"] as? Int ?? 0, references: row["references"] as? Int ?? 0)
                book.readerVersion = row["reader_version"] as? Int ?? book.readerVersion
                book.addedAt = date(row["added_at"]) ?? book.addedAt
                book.deletedAt = date(row["deleted_at"])
                book.stateVersion = state
                context.insert(book)
                made += 1
            } else if state > (copies.map(\.stateVersion).max() ?? 0) {
                // The archive's rename or Trash is newer than this device's.
                for copy in copies {
                    copy.title = row["title"] as? String ?? copy.title
                    copy.author = row["author"] as? String ?? copy.author
                    copy.deletedAt = date(row["deleted_at"])
                    copy.stateVersion = state
                }
            }
            // The file, when this device hasn't one and the archive brought it whole.
            guard actions.ownBookFile(uid) == nil, !fileSHA.isEmpty else { continue }
            var bytes = inline[fileSHA]
            if bytes == nil, let filesBeside {
                bytes = try? Data(contentsOf: filesBeside.appending(path: folderName).appending(path: sidecarName(sha: fileSHA, kind: kind)),
                                  options: .mappedIfSafe)
            }
            if let bytes, OwnBookReader.sha256(bytes) == fileSHA {
                context.insert(OwnBookFile(bookUID: uid, sha256: fileSHA, kind: kind, data: bytes))
            }
        }
        return made
    }
}
