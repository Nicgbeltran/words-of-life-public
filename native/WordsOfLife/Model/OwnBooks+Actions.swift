import Foundation
import SwiftData

/// Changes to own books (lane own-books), the one way the app, Add a Book… and Claude's ops make
/// them: every copy of a uid changes together (two devices before they synced, a restore), each
/// change takes the next `stateVersion`, and nothing is deleted for good (Move to Trash sets
/// `deletedAt`; notes, marks and ink on the book stay).
extension StudyActions {
    /// Every record of a uid, whatever its state.
    func ownBookCopies(_ uid: String) -> [OwnBook] {
        (try? context.fetch(FetchDescriptor<OwnBook>(predicate: #Predicate<OwnBook> { $0.uid == uid }))) ?? []
    }

    /// Every own book record.
    func allOwnBooks() -> [OwnBook] {
        (try? context.fetch(FetchDescriptor<OwnBook>())) ?? []
    }

    /// The file a book was read from (the first record of it that has bytes).
    func ownBookFile(_ uid: String) -> OwnBookFile? {
        let files = (try? context.fetch(FetchDescriptor<OwnBookFile>(predicate: #Predicate<OwnBookFile> { $0.bookUID == uid }))) ?? []
        return files.sorted { $0.addedAt < $1.addedAt }.first { !$0.data.isEmpty }
    }

    /// The books each device indexes: one per uid (its chosen copy's pages), none in Trash, with the
    /// title and author of its latest rename.
    func ownBookEntries() -> [OwnBooksIndex.Entry] {
        let byUID = Dictionary(grouping: allOwnBooks(), by: \.uid)
        var entries: [OwnBooksIndex.Entry] = []
        for (uid, copies) in byUID where !OwnBooks.isTrashed(copies) {
            guard let chosen = OwnBooks.chosen(copies), !chosen.content.isEmpty else { continue }
            let named = OwnBooks.current(copies) ?? chosen
            entries.append(OwnBooksIndex.Entry(uid: uid, title: named.title, author: named.author, fileName: chosen.fileName,
                                               order: 0, content: chosen.content))
        }
        let added = Dictionary(byUID.compactMap { uid, copies in OwnBooks.chosen(copies).map { (uid, $0.addedAt) } }) { a, _ in a }
        entries.sort { (added[$0.uid] ?? .distantPast, $0.uid) < (added[$1.uid] ?? .distantPast, $1.uid) }
        for i in entries.indices { entries[i].order = i }
        return entries
    }

    /// Adds a book read from a file: its record and its file's. A uid already in the study (the
    /// same file) is never read or added again: it is restored if in Trash, and its uid returned.
    @discardableResult
    func addOwnBook(_ book: OwnBookReader.Book, title: String, author: String, fileName: String, file: Data, fileSHA: String,
                    saving: Bool = true) throws -> String {
        let uid = OwnBooks.uid(fileSHA: fileSHA)
        if !ownBookCopies(uid).isEmpty {
            try restoreOwnBook(uid, saving: saving)
            return uid
        }
        let content = OwnBooks.Content(book: book)
        let record = OwnBook(uid: uid, title: Self.ownBookName(title, fallback: book.title), author: author.trimmingCharacters(in: .whitespacesAndNewlines),
                             fileName: fileName, kind: book.kind.rawValue, split: book.split.rawValue, content: content.encoded(),
                             fileSHA: fileSHA, sections: content.sections.count, words: book.words, references: book.references)
        context.insert(record)
        context.insert(OwnBookFile(bookUID: uid, sha256: fileSHA, kind: book.kind.rawValue, data: file))
        if saving { try context.save() }
        FeatureUse.count(.ownBookAdd)  // a new book only: the same file again returned above
        return uid
    }

    /// A title as kept: trimmed, at most 300 characters, never empty.
    static func ownBookName(_ title: String, fallback: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = t.isEmpty ? fallback.trimmingCharacters(in: .whitespacesAndNewlines) : t
        return String((chosen.isEmpty ? "Untitled book" : chosen).prefix(300))
    }

    private func nextState(_ copies: [OwnBook]) -> Int { (copies.map(\.stateVersion).max() ?? 0) + 1 }

    func renameOwnBook(_ uid: String, title: String, author: String?, saving: Bool = true) throws {
        let copies = ownBookCopies(uid)
        guard !copies.isEmpty else { throw Problem.message("No book you added has that id") }
        let state = nextState(copies)
        for copy in copies {
            copy.title = Self.ownBookName(title, fallback: copy.title)
            if let author { copy.author = author.trimmingCharacters(in: .whitespacesAndNewlines) }
            copy.stateVersion = state
        }
        if saving { try context.save() }
    }

    func trashOwnBook(_ uid: String, saving: Bool = true) throws {
        let copies = ownBookCopies(uid)
        guard !copies.isEmpty else { throw Problem.message("No book you added has that id") }
        let state = nextState(copies), now = Date.now
        for copy in copies {
            copy.deletedAt = now
            copy.stateVersion = state
        }
        if saving { try context.save() }
    }

    func restoreOwnBook(_ uid: String, saving: Bool = true) throws {
        let copies = ownBookCopies(uid)
        guard !copies.isEmpty else { throw Problem.message("No book you added has that id") }
        guard OwnBooks.isTrashed(copies) else { return }
        let state = nextState(copies)
        for copy in copies {
            copy.deletedAt = nil
            copy.stateVersion = state
        }
        if saving { try context.save() }
    }

    /// Own books in Trash, one per uid (the Trash page lists them).
    func trashedOwnBooks() -> [OwnBook] {
        Dictionary(grouping: allOwnBooks(), by: \.uid).values.compactMap { copies in
            OwnBooks.isTrashed(copies) ? OwnBooks.current(copies) : nil
        }.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }
}
