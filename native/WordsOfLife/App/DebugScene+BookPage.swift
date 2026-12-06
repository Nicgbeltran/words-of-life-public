#if DEBUG
import Foundation
import SwiftUI

/// Debug steps for a book's page (lane w1-bookpage), on a scratch store only (WOL_STORE_DIR):
///   bookoverview=Romans[:part][:seed]   open Book Overview (part overview, whole or chart) of the book,
///       its tab in front of its tile so WOL_SNAPSHOT draws it as library-page.png; `seed` first gives the
///       outline a purpose, a key verse, two titles and a division (scratch stores only), so the pictures
///       show his outline. What the outline holds goes into WOL_SNAPSHOT/bookpage.txt.
extension DebugScene {
    static func bookOverview(_ arg: String, model: AppModel) {
        let parts = arg.split(separator: ":").map(String.init)
        guard let book = parts.first, model.books.contains(where: { $0.name == book }) else { return }
        let part = parts.dropFirst().compactMap(BookOverviewPart.init(rawValue:)).first ?? .overview
        if parts.contains("seed"), !AppModel.keepsViewSettings {
            let outline = model.bookOutline(book)
            let a = model.actions
            try? a.setPurpose(book: book, text: "The gospel of God's righteousness by faith, for Jew and Gentile alike.", basedOn: nil)
            try? a.keyVerse(book: book, from: .init(chapter: 1, verse: 16), to: .init(chapter: 1, verse: 17), add: true)
            if outline.paragraphs.count > 2 {
                try? a.titleParagraph(book: book, at: outline.paragraphs[0].start, title: "Paul greets Rome", basedOn: nil)
                try? a.titleParagraph(book: book, at: outline.paragraphs[1].start, title: "Eager to preach", basedOn: nil)
                try? a.groupDivision(book: book, outline: model.bookOutline(book), from: 0, through: 1, title: "Opening")
            }
            model.changed()
        }
        model.openBookOverview(book, part: part)
        let id = TabPage.library(.bookOverview(book: book, part: part)).id
        if !Device.isPhone, let tile = model.tiles.tile(holding: id)?.id {
            model.tiles.select(id)
            model.tiles.activate(tile)
        }
        if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
            let o = model.bookOutline(book)
            let facts = model.bookFacts(book)
            var lines = ["book: \(book) part: \(part.rawValue)", "words: \(facts.words) \(BookOverview.readingTime(words: facts.words))",
                         "paragraphs: \(o.paragraphs.count) divisions: \(o.divisions.count) purpose: \(o.purpose)",
                         "tab open: \(model.tiles.contains(id))"]
            lines += o.paragraphs.prefix(12).map { "  \($0.range) \($0.isHis ? "*" : " ") \($0.shown)" }
            let url = URL(fileURLWithPath: dir).appending(path: "bookpage.txt")
            try? FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
            try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
#endif
