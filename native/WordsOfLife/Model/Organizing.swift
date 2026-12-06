import Foundation
import SwiftData

/// Organizing as the web app does it (server/organization.py): notebooks and tags renamed, removed
/// (only a tombstone: everything filed stays, showing as unfiled or untagged, and comes back with
/// Restore), deleted for good only when nothing uses them; bookmarks renamed; and many notes and
/// highlights filed, tagged or untagged at once, with what's needed to undo it.
extension StudyActions {
    // MARK: Notebooks and tags

    private func liveNotebooks() -> [Notebook] { fetch(Notebook.self).filter { $0.deletedAt == nil } }
    private func liveTags() -> [Tag] { fetch(Tag.self).filter { $0.deletedAt == nil } }

    func rename(_ notebook: Notebook, to value: String) throws {
        try requireHistoryNow()

        let name = try clean(value, limit: 80, label: "Notebook")
        if let other = liveNotebooks().first(where: { $0.uid != notebook.uid && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw Problem.message("A notebook named “\(other.name)” already exists")
        }
        notebook.name = name
        notebook.updatedAt = .now
        log("notebook-renamed", notebook.uid, name)
        try context.save()
    }

    func rename(_ tag: Tag, to value: String) throws {
        try requireHistoryNow()

        let name = try clean(value, limit: 40, label: "Tag")
        if let other = liveTags().first(where: { $0.uid != tag.uid && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw Problem.message("A tag named “\(other.name)” already exists")
        }
        tag.name = name
        tag.updatedAt = .now
        log("tag-renamed", tag.uid, name)
        try context.save()
    }

    /// Removing keeps everything filed with it; Restore files it all again. A removed one whose
    /// name is taken again by then comes back as "Name (restored)".
    func remove(_ notebook: Notebook, restore: Bool = false) throws {
        try requireHistoryNow()

        if restore, liveNotebooks().contains(where: { $0.name.caseInsensitiveCompare(notebook.name) == .orderedSame }) {
            notebook.name = String((notebook.name + " (restored)").prefix(80))
        }
        notebook.deletedAt = restore ? nil : .now
        notebook.updatedAt = .now
        log(restore ? "notebook-restored" : "notebook-removed", notebook.uid, notebook.name)
        try context.save()
    }

    func remove(_ tag: Tag, restore: Bool = false) throws {
        try requireHistoryNow()

        if restore, liveTags().contains(where: { $0.name.caseInsensitiveCompare(tag.name) == .orderedSame }) {
            tag.name = String((tag.name + " (restored)").prefix(40))
        }
        tag.deletedAt = restore ? nil : .now
        tag.updatedAt = .now
        log(restore ? "tag-restored" : "tag-removed", tag.uid, tag.name)
        try context.save()
    }

    /// Why a removed notebook can't be deleted for good (nil when it can): something filed in it (a
    /// note in Trash counts), a draft waiting to use it, or an introduction you wrote.
    func keepsNotebook(_ notebook: Notebook) -> String? {
        let uid: String? = notebook.uid
        if !fetch(Note.self, #Predicate { $0.notebookUID == uid }).isEmpty || !allMarkRows(#Predicate { $0.notebookUID == uid }).isEmpty {
            return "Something is still filed in it"
        }
        if fetch(Draft.self, #Predicate { $0.status == "pending" }).contains(where: { $0.notebookUID == notebook.uid }) {
            return "A draft waiting for review would file a note in it"
        }
        return notebook.introduction.isEmpty ? nil : "It has an introduction you wrote"
    }

    func keepsTag(_ tag: Tag) -> String? {
        let uid = tag.uid
        if !fetch(Filing.self, #Predicate { $0.tagUID == uid && $0.removedAt == nil }).isEmpty { return "Something is still tagged with it" }
        if fetch(Draft.self, #Predicate { $0.status == "pending" }).contains(where: { $0.tags.contains { $0.caseInsensitiveCompare(tag.name) == .orderedSame } }) {
            return "A draft waiting for review would use it"
        }
        return tag.introduction.isEmpty ? nil : "It has an introduction you wrote"
    }

    func deleteForGood(_ notebook: Notebook) throws {
        try requireHistoryNow()

        guard notebook.deletedAt != nil else { throw Problem.message("Remove the notebook first") }
        if let reason = keepsNotebook(notebook) { throw Problem.message("It can’t be deleted for good: \(reason.lowercased()).") }
        log("notebook-deleted", notebook.uid, notebook.name)
        context.delete(notebook)
        try context.save()
    }

    func deleteForGood(_ tag: Tag) throws {
        try requireHistoryNow()

        guard tag.deletedAt != nil else { throw Problem.message("Remove the tag first") }
        if let reason = keepsTag(tag) { throw Problem.message("It can’t be deleted for good: \(reason.lowercased()).") }
        let uid = tag.uid
        for link in fetch(Filing.self, #Predicate { $0.tagUID == uid }) { context.delete(link) }  // only tombstoned links remain
        log("tag-deleted", tag.uid, tag.name)
        context.delete(tag)
        try context.save()
    }

    private func clean(_ value: String, limit: Int, label: String) throws -> String {
        var name = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if label == "Tag" { name = String(name.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces) }
        guard (1...limit).contains(name.count) else { throw Problem.message("\(label) names must be between 1 and \(limit) characters") }
        return name
    }

    // MARK: Bookmarks

    func rename(_ bookmark: Bookmark, to label: String) throws {
        try requireHistoryNow()

        let text = label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.count <= 120 else { throw Problem.message("Keep a bookmark’s name to 120 characters") }
        bookmark.label = text
        bookmark.updatedAt = .now
        log("bookmark-renamed", bookmark.uid, text)
        try context.save()
    }

    // MARK: Many at once

    /// An item of the notes list: a note or a highlight.
    struct Item: Hashable {
        var type: String
        var uid: String
    }

    /// Files every item in a notebook (or none); returns where each was before, for Undo.
    func file(_ items: [Item], in notebook: Notebook?) throws -> [Item: String?] {
        try requireHistoryNow()

        var before: [Item: String?] = [:]
        for item in items {
            if item.type == "note", let n = note(item.uid) {
                before[item] = .some(n.notebookUID)
                try changeNoteMetadata(item.uid) { $0.notebookUID = notebook?.uid }
            }
            if item.type == "highlight", let m = mark(item.uid) { before[item] = m.notebookUID; try changeMark(m) { $0.notebookUID = notebook?.uid } }
        }
        log("filed-many", "", "\(items.count) in \(notebook?.name ?? "Unfiled")")
        try context.save()
        return before
    }

    /// Puts items back in the notebooks they came from.
    func refile(_ before: [Item: String?]) throws {
        try requireHistoryNow()

        for (item, notebook) in before {
            if item.type == "note" { try changeNoteMetadata(item.uid) { $0.notebookUID = notebook } }
            if item.type == "highlight", let m = mark(item.uid) { try changeMark(m) { $0.notebookUID = notebook } }
        }
        try context.save()
    }

    /// Tags every item; returns the tag and the items that didn't have it already (all Undo takes off).
    func tag(_ items: [Item], with value: String) throws -> (tag: Tag, added: [Item]) {
        try requireHistoryNow()

        let name = try clean(value, limit: 40, label: "Tag")
        var added: [Item] = []
        for item in items where !tags(of: item.uid).contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            try addTag(name, to: item.type, item.uid)
            added.append(item)
        }
        try context.save()
        guard let tag = liveTags().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw Problem.message("The tag wasn’t made")
        }
        return (tag, added)
    }

    /// Takes a tag off items; returns those that had it (for Undo).
    func untag(_ items: [Item], tag: Tag) throws -> [Item] {
        try requireHistoryNow()

        var had: [Item] = []
        for item in items {
            let uid = "\(item.type)/\(item.uid)/\(tag.uid)"
            if let link = fetch(Filing.self, #Predicate { $0.uid == uid && $0.removedAt == nil }).first {
                link.removedAt = .now
                had.append(item)
            }
        }
        log("untagged-many", tag.uid, "\(had.count)")
        try context.save()
        return had
    }

    func retag(_ items: [Item], tag: Tag) throws {
        try requireHistoryNow()

        for item in items { try addTag(tag.name, to: item.type, item.uid) }
        try context.save()
    }
}

/// Bold, italic and highlight in a note, as the portable `**bold**`, `*italic*` and `==highlight==`.
enum NoteFormatting {
    /// The text with the range's words wrapped in `marker` (unwrapped if already), and where the
    /// words are now.
    static func toggled(_ text: String, _ range: Range<String.Index>, _ marker: String) -> (String, Range<String.Index>) {
        let words = String(text[range])
        let before = String(text[..<range.lowerBound]), after = String(text[range.upperBound...])
        if before.hasSuffix(marker), after.hasPrefix(marker), !(marker == "*" && before.hasSuffix("**")) {
            let updated = String(before.dropLast(marker.count)) + words + String(after.dropFirst(marker.count))
            let start = updated.index(updated.startIndex, offsetBy: before.count - marker.count)
            return (updated, start..<updated.index(start, offsetBy: words.count))
        }
        let updated = before + marker + words + marker + after
        let start = updated.index(updated.startIndex, offsetBy: before.count + marker.count)
        return (updated, start..<updated.index(start, offsetBy: words.count))
    }
}
