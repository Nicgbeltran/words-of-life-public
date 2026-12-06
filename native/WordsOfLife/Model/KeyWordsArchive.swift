import Foundation
import SwiftData

/// Words highlighted through a book in the archive's `marked_words` (lane w1-inductive). The
/// highlights they made are in `highlights` like any other; this section keeps only the choice. The
/// web restore ignores it, `server/native.py` passes it to the `meanings` read.
enum MarkedWordsArchive {
    static let key = "marked_words"

    @MainActor
    static func exportRows(_ rows: [MarkedWord], iso: (Date?) -> Any) -> [[String: Any]] {
        StudyWorkflows.latest(rows.filter { !$0.uid.isEmpty }, id: \.uid, updated: \.updatedAt)
            .sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
            .map { w in
                ["id": w.uid, "resource": w.resource, "book": w.book, "word": w.word, "strong": w.strong, "original": w.original,
                 "match": w.match, "meaning": w.meaningUID ?? NSNull(), "color": w.color, "style": w.style,
                 "created_at": iso(w.createdAt), "updated_at": iso(w.updatedAt), "removed_at": iso(w.removedAt), "device": w.device]
            }
    }

    /// Adds the archive's words, keeping the newer copy of one already here (by `updated_at`).
    @MainActor @discardableResult
    static func importRows(_ rows: [[String: Any]], context: ModelContext) -> Int {
        guard !rows.isEmpty else { return 0 }
        let here = StudyWorkflows.latest((try? context.fetch(FetchDescriptor<MarkedWord>())) ?? [], id: \.uid, updated: \.updatedAt)
        var byUID = Dictionary(here.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        var added = 0
        for row in rows {
            guard let uid = row["id"] as? String, !uid.isEmpty, let book = row["book"] as? String, !book.isEmpty,
                  let word = row["word"] as? String, (1...60).contains(word.count),
                  let color = row["color"] as? String, let style = row["style"] as? String,
                  (try? StudyActions.checkKeyWordLook(KeyWordLook(color: color, style: style, meaningUID: nil))) != nil,
                  (row["resource"] as? String ?? StudyBible.id) == StudyBible.id else { continue }
            let updated = WebImport.date(row["updated_at"] as? String) ?? .now
            if let existing = byUID[uid] {
                guard updated > existing.updatedAt else { continue }
                apply(row, to: existing, updated: updated)
                continue
            }
            let strong = row["strong"] as? String ?? ""
            let match = KeyWordMatch(rawValue: row["match"] as? String ?? "") ?? (strong.isEmpty ? .english : .original)
            let made = MarkedWord(uid: uid, book: book, word: word, strong: strong, original: row["original"] as? String ?? "",
                                  match: match, look: KeyWordLook(color: color, style: style, meaningUID: row["meaning"] as? String),
                                  device: row["device"] as? String ?? "")
            made.createdAt = WebImport.date(row["created_at"] as? String) ?? updated
            apply(row, to: made, updated: updated)
            context.insert(made)
            byUID[uid] = made
            added += 1
        }
        return added
    }

    @MainActor
    private static func apply(_ row: [String: Any], to w: MarkedWord, updated: Date) {
        if let color = row["color"] as? String { w.color = color }
        if let style = row["style"] as? String { w.style = style }
        w.meaningUID = row["meaning"] as? String
        w.removedAt = WebImport.date(row["removed_at"] as? String)
        w.updatedAt = updated
    }
}
