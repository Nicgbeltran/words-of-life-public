import Foundation
import SwiftData

// A book's own page (lane w1-bookpage, docs/lanes/w1-bookpage.md): Book Overview, Whole Book and Book
// Chart, one Library page (`OpenLibrary.Page.bookOverview`) in three parts, each its own tab ("Romans ·
// Book Overview"). Here: the parts, the opener every way in calls, the reading time, and what the
// overview gathers from what the app already keeps (his NASB95 notes, the Bible map's row, the open
// questions, the book's layout).

/// The three parts of a book's page; one name each, everywhere (CROSS-LANE › Names).
enum BookOverviewPart: String, Hashable, CaseIterable, Sendable {
    case overview
    case wholeBook = "whole"
    case chart

    var name: String {
        switch self {
        case .overview: "Book Overview"
        case .wholeBook: "Whole Book"
        case .chart: "Book Chart"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "book.pages"
        case .wholeBook: "text.alignleft"
        case .chart: "rectangle.split.3x1"
        }
    }
}

enum BookOverview {
    static let wordsPerMinute = 200

    /// Words in a verse's text (runs of letters and digits, apostrophes kept inside a word).
    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "—" || $0 == "–" }).filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }.count
    }

    static func minutes(words: Int) -> Int {
        guard words > 0 else { return 0 }
        return max(1, Int((Double(words) / Double(wordsPerMinute)).rounded()))
    }

    /// "about 47 minutes to read", "about 1 minute to read", "about 3 hours 35 minutes to read".
    static func readingTime(words: Int) -> String {
        let total = minutes(words: words)
        guard total > 0 else { return "" }
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        if total < 60 { return "about \(unit(total, "minute")) to read" }
        let h = total / 60, m = total % 60
        return "about \(unit(h, "hour"))\(m > 0 ? " " + unit(m, "minute") : "") to read"
    }

    /// His notes grouped by the chapter each begins in (a note across chapters counts once, on its
    /// first), only NASB95's (a commentary's or a book's "Romans" isn't the Bible's), none in Trash.
    struct ChapterNotes: Identifiable, Equatable {
        var chapter: Int
        var notes: [Note]
        var id: Int { chapter }
        static func == (a: ChapterNotes, b: ChapterNotes) -> Bool { a.chapter == b.chapter && a.notes.map(\.uid) == b.notes.map(\.uid) }
    }

    static func notesByChapter(_ notes: [Note], book: String) -> [ChapterNotes] {
        let mine = notes.filter { $0.resource == StudyBible.id && $0.book == book && $0.deletedAt == nil }
        return Dictionary(grouping: mine, by: \.chapter).map { chapter, notes in
            ChapterNotes(chapter: chapter, notes: notes.sorted { ($0.start, $0.createdAt) < ($1.start, $1.createdAt) })
        }.sorted { $0.chapter < $1.chapter }
    }

    /// The Bible map's two rows for one book (days read; notes and highlights), as Today's map has them.
    static func mapRows(book: String, chapters: Int, reads: [String: Set<String>], counts: [String: (notes: Int, highlights: Int)],
                        year: String) -> (read: Daily.MapRow, studied: Daily.MapRow) {
        let books = [(name: book, chapters: chapters)]
        let read = Daily.mapSummary(books: books, reads: reads, counts: counts, notes: false, year: year).rows[0]
        let studied = Daily.mapSummary(books: books, reads: reads, counts: counts, notes: true, year: year).rows[0]
        return (read, studied)
    }

    /// The book's layout: the one its outline points to, while it's one of his layouts (not in Trash).
    static func layout(_ uid: String?, among layouts: [StudyArrangement]) -> StudyArrangement? {
        guard let uid else { return nil }
        return layouts.first { $0.uid == uid && $0.deletedAt == nil }
    }

    /// A book's text as the library has it: each chapter's last verse and the book's words, read once
    /// per book while its chapters' text stays the same (their hashes).
    struct TextFacts: Equatable, Sendable {
        var lastVerses: [Int: Int]
        var words: Int
    }

    @MainActor static var factsMemo: [String: (key: String, facts: TextFacts)] = [:]
}

// MARK: The app's side

extension AppModel {
    /// Opens a book's page at a part (CROSS-LANE › openBookOverview; lane studies and the merger call
    /// this). One tab per book and part: an open one comes forward. On the Mac and the iPad it opens
    /// by decision 211's rule for what opens beside the Bible (`tilesShowing`), never in front of a
    /// sermon's writing; on the iPhone, the page sheet.
    func openBookOverview(_ book: String, part: BookOverviewPart = .overview) {
        let page = OpenLibrary.Page.bookOverview(book: book, part: part)
        let tab = TabPage.library(page)
        if Device.isPhone {
            closeWordStudyPopup()
            librarySheet = page
            return
        }
        if tiles.contains(tab.id), let placed = tilesShowing(tab.id) {
            tiles = placed
            tiles.select(tab.id)
            column = .content
            saveTabs()
            return
        }
        // w1-wave review (the walk, finding 3): another part of a book page already open joins its
        // tile as a tab, rather than each part stacking a tile of its own beside the Bible.
        if let sibling = tiles.allTabs.first(where: Self.isBookPageTab), let holder = tiles.tile(holding: sibling),
           holder.front.map({ TabPage(id: $0)?.isBoxTab != true }) ?? true {
            FeatureUse.countPage(tab)
            TimingLog.action(opened: TimingScreen(tab))
            closeWordStudyPopup()
            tiles.open(tab.id, in: holder.id)
            tiles.select(tab.id)
            column = .content
            saveTabs()
            return
        }
        if let placed = tilesShowing(tab.id) {
            FeatureUse.countPage(tab)
            TimingLog.action(opened: TimingScreen(tab))
            closeWordStudyPopup()
            tiles = placed
            column = .content
            saveTabs()
            return
        }
        // No room beside the Bible: the reading tile, unless the sermon's writing is in front there.
        let reading = tiles.tiles.first { $0.id == tiles.readingTile }
        if let front = reading?.front, let writing = TabPage(id: front), writing.isBoxTab {
            if case .leaf = writing { problem = "\(part.name) opens beside the page you're writing on: widen the window, or finish the page first"; return }
            problem = "\(part.name) opens beside your sermon's writing: widen the window, or close the sermon first"
            return
        }
        openPage(tab)
    }

    /// A book page's tab, of any book and part.
    nonisolated static func isBookPageTab(_ id: String) -> Bool {
        if case .library(.bookOverview)? = TabPage(id: id) { return true }
        return false
    }

    /// His notes on the book: NASB95's only (a commentary's or a book's notes on "Romans" aren't the
    /// Bible's), none in Trash.
    func bookNotes(_ book: String) -> [Note] {
        let bible = StudyBible.id
        return actions.fetch(Note.self, #Predicate<Note> { $0.resource == bible && $0.book == book && $0.deletedAt == nil })
    }

    /// Each chapter's last verse and the book's words (NASB95), read once while the text is the same.
    func bookFacts(_ book: String) -> BookOverview.TextFacts {
        let chapters = books.first { $0.name == book }?.chapters ?? 0
        let hashes = (1...max(1, chapters)).compactMap { library.hash(book: book, chapter: $0) }
        let key = "\(chapters)|" + hashes.joined(separator: ",")
        if let known = BookOverview.factsMemo[book], known.key == key { return known.facts }
        var last: [Int: Int] = [:], words = 0
        for n in 1...max(1, chapters) {
            guard let c = library.chapter(book, n) else { continue }
            last[n] = c.verses.last?.number ?? 0
            words += c.verses.reduce(0) { $0 + BookOverview.wordCount($1.text) }
        }
        let facts = BookOverview.TextFacts(lastVerses: last, words: words)
        BookOverview.factsMemo[book] = (key, facts)
        return facts
    }

    /// NASB95's section headings in the book (only in chapters whose text they were read against).
    func bookHeadings(_ book: String) -> [(place: BookPlace, title: String)] {
        reference.sections(book: book, hashes: library.hashes()).map { (BookPlace(chapter: $0.chapter, verse: $0.verse), $0.title) }
    }

    /// The book's outline as it stands.
    func bookOutline(_ book: String) -> BookOutline.Built {
        BookOutline.build(book: book, versions: actions.outlineVersions(book: book), headings: bookHeadings(book),
                          lastVerses: bookFacts(book).lastVerses)
    }

    /// The overview's own reads, gathered after the first frame (frontTask), once per study change.
    struct BookOverviewData {
        var notes: [BookOverview.ChapterNotes] = []
        var noteCount = 0
        var questions: [QuestionItem] = []
        var read: Daily.MapRow?
        var studied: Daily.MapRow?
    }

    func bookOverviewData(_ book: String) -> BookOverviewData {
        let notes = bookNotes(book)
        var data = BookOverviewData()
        data.notes = BookOverview.notesByChapter(notes, book: book)
        data.noteCount = notes.count
        data.questions = notes.isEmpty ? [] : actions.questions(in: notes, answered: nil, purpose: .question)
        let chapters = books.first { $0.name == book }?.chapters ?? 0
        if chapters > 0 {
            let rows = BookOverview.mapRows(book: book, chapters: chapters, reads: actions.readDays(), counts: actions.chapterCounts(),
                                        year: String(today.prefix(4)))
            data.read = rows.read
            data.studied = rows.studied
        }
        return data
    }

    /// All notes, narrowed to the book (the overview's way to the full list).
    func showBookNotes(_ book: String) {
        var filter = NoteFilter()
        filter.book = book
        filter.sort = "canon"
        showAllNotes(filter)
    }
}
