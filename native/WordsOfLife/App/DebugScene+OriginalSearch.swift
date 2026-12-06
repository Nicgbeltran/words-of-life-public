import Foundation
import SwiftUI

#if DEBUG
/// Debug steps for Search the Greek and Hebrew (Views/OriginalSearchViews.swift), kept apart from
/// DebugScene.swift. Nothing here saves a setting: the search's state lives in its sheet.
///   original=QUERY       open the search on these words (no commas: the steps are split on them)
///   original-book=BOOK   with it, only that book chosen (as a tap on its bar does)
/// On the Mac, with WOL_SNAPSHOT, the sheet is also drawn off-screen into original-search.png (880
/// wide) and original-search-narrow.png (390, as an iPhone has it), light and dark, and what the
/// search found into original-search.txt.
extension DebugScene {
    static var originalQuery: String?
    static var originalBook: String?

    static func originalSearchStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case let s where s.hasPrefix("original="):
            originalQuery = String(s.dropFirst(9))
            model.originalSearch = .init(query: originalQuery ?? "", book: originalBook)
        case let s where s.hasPrefix("original-book="):
            originalBook = String(s.dropFirst(14))
            if let query = originalQuery { model.originalSearch = .init(query: query, book: originalBook) }
        default: return false
        }
        return true
    }

    static func originalSearchHosted(_ model: AppModel, into dir: URL) async {
        guard let text = originalQuery else { return }
        var lines = ["query: \(text)" + (originalBook.map { " (book \($0))" } ?? "")]
        do {
            let query = try OriginalSearch.parse(text)
            let filter = OriginalSearch.Filter(book: originalBook)
            let start = Date()
            let r = try await Task.detached { try OriginalSearch.Engine.shared.search(query, filter: filter) }.value
            lines.append(String(format: "%d uses in %d verses, %d books, %d forms, %d words, %.0f ms", r.total, r.verses, r.byBook.count,
                                r.formCount, r.lemmas.count, Date().timeIntervalSince(start) * 1000))
            lines.append("books: " + r.byBook.map { "\($0.book) \($0.count)" }.joined(separator: ", "))
            for v in r.page.prefix(5) {
                let text = model.library.verseText(v.book, v.chapter, v.verse) ?? ""
                let marked = OriginalSearch.runs(text, hash: v.nasbHash, words: Set(v.hits.flatMap(\.nasbWords))).filter(\.marked).map(\.text)
                lines.append("\(v.id): " + v.hits.map { "\($0.original) \($0.grammar)" }.joined(separator: ", ") + " → " + marked.joined(separator: " | "))
            }
        } catch {
            lines.append("problem: \(error.localizedDescription)")
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: dir.appending(path: "original-search.txt"), atomically: true, encoding: .utf8)
        #if os(macOS)
        let opening = OriginalSearch.Opening(query: text, book: originalBook)
        await renderHosted("original-search", OriginalSearchSheet(opening: opening), model: model, size: CGSize(width: 880, height: 1500), into: dir)
        await renderHosted("original-search-narrow", OriginalSearchSheet(opening: opening), model: model, size: CGSize(width: 390, height: 1500),
                           into: dir)
        #endif
    }
}
#endif
