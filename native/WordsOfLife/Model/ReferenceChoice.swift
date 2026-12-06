import Foundation
import SwiftData

/// An answer about ink, never OCR text. Add-only, including the named take-back.
@Model
final class ReferenceChoice {
    var uid: String = ""
    var pieceUID: String = ""
    var reference: String = ""
    var elementIDsJSON: String = "[]"
    var action: String = "notReference"
    var undoesUID: String? = nil
    var createdAt: Date = Date.now
    var device: String = ""
    init(uid: String = UUID().uuidString.lowercased(), pieceUID: String, reference: String,
         elementIDs: [String], action: String = "notReference", undoes: String? = nil, at: Date = .now, device: String = "") {
        self.uid = uid; self.pieceUID = pieceUID; self.reference = reference
        elementIDsJSON = WritingRule.json(elementIDs.sorted()); self.action = action
        undoesUID = undoes; createdAt = at; self.device = device
    }
    struct Snapshot: Codable, Sendable {
        var uid: String; var pieceUID: String; var reference: String; var elements: Set<String>
        var action: String; var undoes: String?
    }
    var snapshot: Snapshot {
        Snapshot(uid: uid, pieceUID: pieceUID, reference: reference,
                 elements: Set((try? JSONDecoder().decode([String].self, from: Data(elementIDsJSON.utf8))) ?? []), action: action, undoes: undoesUID)
    }
    /// Follow replacements forward. A denial follows any overlapping descendant, even on another piece.
    static func descendants(_ ids: Set<String>, replacements: [String: [String]]) -> Set<String> {
        var found = ids, changed = true
        while changed {
            changed = false
            for (new, old) in replacements where !found.contains(new) && !found.isDisjoint(with: old) {
                found.insert(new); changed = true
            }
        }
        return found
    }
    static func denied(reference: String, elements: Set<String>, choices: [Snapshot], replacements: [String: [String]]) -> Bool {
        let undone = Set(choices.filter { $0.action == "takeBack" }.compactMap(\.undoes))
        return choices.contains { c in
            c.action == "notReference" && !undone.contains(c.uid) && c.reference == reference
                && !descendants(c.elements, replacements: replacements).isDisjoint(with: elements)
        }
    }
    @MainActor static func exportRows(_ rows: [ReferenceChoice], iso: (Date?) -> Any) -> [[String: Any]] {
        let grouped = Dictionary(grouping: rows, by: \.uid)
        var chosen: [ReferenceChoice] = []
        for copies in grouped.values {
            let ordered = copies.sorted { ($0.createdAt, $0.elementIDsJSON) < ($1.createdAt, $1.elementIDsJSON) }
            if let first = ordered.first { chosen.append(first) }
        }
        return chosen.sorted { $0.uid < $1.uid }.map { row -> [String: Any] in
            var value: [String: Any] = ["id": row.uid, "piece_id": row.pieceUID, "reference": row.reference,
                "element_ids": row.snapshot.elements.sorted(), "action": row.action,
                "created_at": iso(row.createdAt), "device": row.device]
            value["undoes"] = row.undoesUID as Any? ?? NSNull()
            return value
        }
    }
}

extension StudyActions {
    @discardableResult func referenceChoice(piece: String, reference: String, elements: [String], undoing: String? = nil) throws -> ReferenceChoice {
        try requireHistoryNow()
        guard !piece.isEmpty, !reference.isEmpty, !elements.isEmpty else { throw Problem.message("Name the piece, reference and its elements") }
        // A named denial may arrive before its piece. Taking it back must not depend on sync order.
        if let undoing {
            guard fetch(ReferenceChoice.self).contains(where: { $0.uid == undoing && $0.action == "notReference" }) else {
                throw Problem.message("Name the Not a reference answer to take back")
            }
        } else {
            // The one row asked for by its uid, not every piece of the study read to find it (lane journal).
            guard !fetch(WritingPiece.self, #Predicate<WritingPiece> { $0.uid == piece }).isEmpty else { throw Problem.message("That writing hasn't arrived yet") }
        }
        let row = ReferenceChoice(pieceUID: piece, reference: reference, elementIDs: elements,
                                  action: undoing == nil ? "notReference" : "takeBack", undoes: undoing, device: device)
        context.insert(row); log("reference-choice", row.uid, row.action); try context.save(); return row
    }
}
