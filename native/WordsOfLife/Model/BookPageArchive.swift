import Foundation
import SwiftData

/// The archive's `book_outline` section (lane w1-bookpage): every version of every book's outline,
/// one row per version `id`, oldest first. The web restore never reads it; `wol book-outline` does
/// (server/book_outline.py). Import adds only versions this study doesn't have, so importing twice
/// adds nothing, and nothing here is ever changed or removed by an import.
enum BookOutlineArchive {
    static func exportRows(_ entries: [BookOutlineEntry], iso: (Date?) -> Any) -> [[String: Any]] {
        var seen = Set<String>()
        return entries.filter { !$0.uid.isEmpty }
            .sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
            .filter { seen.insert($0.uid).inserted }
            .map { e in
                var row: [String: Any] = [
                    "id": e.uid, "entry_id": e.entryID, "book": e.book, "kind": e.kind, "chapter": e.chapter, "verse": e.verse,
                    "text": e.text, "removed": e.removed, "device_id": e.deviceID, "by_claude": e.byClaude, "created_at": iso(e.createdAt),
                ]
                row["end_chapter"] = e.endChapter.map { $0 as Any } ?? NSNull()
                row["end_verse"] = e.endVerse.map { $0 as Any } ?? NSNull()
                row["layout_id"] = e.layoutUID.map { $0 as Any } ?? NSNull()
                row["based_on"] = e.basedOn.map { $0 as Any } ?? NSNull()
                return row
            }
    }

    @MainActor @discardableResult
    static func importRows(_ rows: [[String: Any]], context: ModelContext) -> Int {
        guard !rows.isEmpty else { return 0 }
        var have = Set(((try? context.fetch(FetchDescriptor<BookOutlineEntry>())) ?? []).map(\.uid))
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        func date(_ raw: Any?) -> Date? { (raw as? String).flatMap { frac.date(from: $0) ?? plain.date(from: $0) } }
        func int(_ raw: Any?) -> Int? { (raw as? NSNumber).map(\.intValue) ?? (raw as? Int) }
        var added = 0
        for row in rows {
            guard let uid = row["id"] as? String, !uid.isEmpty, !have.contains(uid),
                  let entryID = row["entry_id"] as? String, !entryID.isEmpty,
                  let book = row["book"] as? String, !book.isEmpty,
                  let kind = (row["kind"] as? String).flatMap(BookOutline.Kind.init(rawValue:)),
                  let chapter = int(row["chapter"]), let verse = int(row["verse"]) else { continue }
            let end = int(row["end_chapter"]).flatMap { c in int(row["end_verse"]).map { BookPlace(chapter: c, verse: $0) } }
            let v = BookOutline.Version(uid: uid, entryID: entryID, book: book, kind: kind, start: BookPlace(chapter: chapter, verse: verse),
                                        end: end, text: row["text"] as? String ?? "", layoutUID: row["layout_id"] as? String,
                                        removed: row["removed"] as? Bool ?? false, basedOn: row["based_on"] as? String,
                                        deviceID: row["device_id"] as? String ?? "", byClaude: row["by_claude"] as? Bool ?? false,
                                        createdAt: date(row["created_at"]) ?? .now)
            context.insert(BookOutlineEntry(v))
            have.insert(uid)
            added += 1
        }
        // No save here: the import runs in one transaction (WebImport.run), committed once at its end.
        return added
    }
}
