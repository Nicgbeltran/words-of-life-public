import Foundation

/// The same value ordering for current identities and dated, detached history evidence.
struct NoteStateOrder: Comparable, Sendable {
    var version: Int
    var changedAt: Date
    var changeUID: String
    var legacy: Bool
    var removed: Bool
    var removedAt: Date?
    var createdAt: Date
    var title: String
    var notebook: String
    var highlight: String

    init(version: Int, changedAt: Date?, changeUID: String, stateDeleted: Bool?, removedAt: Date?, createdAt: Date,
         title: String, notebook: String = "", highlight: String = "") {
        self.version = max(version, removedAt == nil ? 0 : 1)
        self.changedAt = changedAt ?? removedAt ?? createdAt
        self.changeUID = changeUID; self.removedAt = removedAt; self.createdAt = createdAt
        removed = removedAt != nil; legacy = stateDeleted.map { $0 != (removedAt != nil) } ?? false
        self.title = title; self.notebook = notebook; self.highlight = highlight
    }
    static func < (a: Self, b: Self) -> Bool {
        if a.version != b.version { return a.version < b.version }
        if a.changedAt != b.changedAt { return a.changedAt < b.changedAt }
        if a.changeUID != b.changeUID { return a.changeUID < b.changeUID }
        if a.legacy != b.legacy { return !a.legacy }
        if a.removed != b.removed { return !a.removed }
        if a.removedAt != b.removedAt { return (a.removedAt ?? .distantPast) < (b.removedAt ?? .distantPast) }
        if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
        return (a.title, a.notebook, a.highlight) < (b.title, b.notebook, b.highlight)
    }
}

/// CloudKit may deliver separate records for one note uid after two devices save the
/// same unfinished capture. Resolve the note before filtering; its revisions stay separate.
@MainActor
enum NoteRows {
    static func resolved(_ rows: [Note]) -> [Note] {
        Dictionary(grouping: rows, by: \.uid).values.compactMap { copies in
            copies.max { order($0) < order($1) }
        }.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
    }
    static func order(_ note: Note) -> NoteStateOrder {
        .init(version: note.effectiveStateVersion, changedAt: note.stateChangedAt, changeUID: note.stateChangeUID, stateDeleted: note.stateDeleted,
              removedAt: note.deletedAt, createdAt: note.createdAt, title: note.title, notebook: note.notebookUID ?? "", highlight: note.highlightUID ?? "")
    }

    /// Missing keys are pre-ordering archives. Legacy tombstones still rank above initial copies.
    static func importState(_ row: [String: Any], into note: Note) throws {
        let state = try checkedState(row)
        note.stateVersion = state.version; note.stateChangedAt = state.date; note.stateChangeUID = state.uid
        note.stateDeleted = state.deleted
    }

    static func checkedState(_ row: [String: Any]) throws -> (version: Int, date: Date?, uid: String, deleted: Bool?) {
        let version: Int
        if let raw = row["state_version"] {
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite, number.doubleValue == Double(number.intValue), number.intValue >= 0 else {
                throw StudyActions.Problem.message("The note's state version cannot be read")
            }
            version = number.intValue
        } else { version = 0 }
        guard row["state_changed_at"] == nil || row["state_changed_at"] is NSNull || WebImport.date(row["state_changed_at"]) != nil,
              row["state_change_id"] == nil || row["state_change_id"] is String else {
            throw StudyActions.Problem.message("The note's state change cannot be read")
        }
        let deleted: Bool?
        if let raw = row["state_deleted"], !(raw is NSNull) {
            guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw StudyActions.Problem.message("The note's stamped removal state cannot be read")
            }
            deleted = number.boolValue
        } else { deleted = nil }
        return (version, WebImport.date(row["state_changed_at"]), row["state_change_id"] as? String ?? "", deleted)
    }
}
