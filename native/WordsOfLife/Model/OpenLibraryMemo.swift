import Foundation

/// What the library reads again and again while nothing in it changes (lane speed-audit, fix 1):
/// `sources` by kind (the tab strip asked for the translations twice per Bible tab on every
/// redraw), `hasTable` (a `sqlite_master` query before every picture, hymn and Septuagint read),
/// the commentaries' counts on a chapter (a GROUP BY over `comments`) and one commentary's whole
/// chapter (the column beside the text read it again at every verse scrolled). Reference data never
/// changes while the app runs, so each is read once per library, and each chapter memo keeps the
/// last few chapters. Behind one lock, since the library is read from workers too.
final class OpenLibraryMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var tables: [String: Bool] = [:]
    private var columns: [String: Bool] = [:]
    private var sources: [String: [OpenLibrary.Source]] = [:]
    private var columnSources: [String: [OpenLibrary.ColumnSource]] = [:]
    private var chapters: [String: OpenLibrary.ChapterCommentary?] = [:]
    private var calendars: [String: [String: [String]]] = [:]
    private var hasCalendars: [String: Bool] = [:]
    private var dayByDays: [String: OpenLibrary.DayByDayReading?] = [:]
    private var hasDayByDayTable: [String: Bool] = [:]
    private var devotionals: [String: OpenLibrary.Devotional?] = [:]
    private var harmonyPartsCache: [String: [OpenLibrary.HarmonyPart]] = [:]
    private var topicKeysCache: [String: [Int: String]] = [:]
    private var sensesCache: [String: OpenLibrary.Senses?] = [:]
    private var printedVerseWords: [String: PrintedVerse.ChapterWords] = [:]
    /// How many chapter memos are kept: the chapters he's reading, with a column or two each.
    static let keptChapters = 48
    static let keptColumnSources = 16
    static let keptDayByDays = 32
    static let keptDevotionals = 16
    static let keptSenses = 64
    /// The chapters whose old translations are kept for the reprinted verses (lane printed-verse).
    static let keptPrintedVerseWords = 12

    #if DEBUG
    /// How many times each read went to SQLite (the tests count: a second ask reads nothing).
    private(set) var reads: [String: Int] = [:]
    #endif

    private func counted(_ name: String) {
        #if DEBUG
        reads[name, default: 0] += 1
        #endif
    }

    /// How many SQLite reads `name` has made (0 in a shipping build).
    func readCount(_ name: String) -> Int {
        #if DEBUG
        lock.lock()
        defer { lock.unlock() }
        return reads[name] ?? 0
        #else
        return 0
        #endif
    }

    /// The value under `key` in `table`, read outside the lock when it isn't there (PieceElements'
    /// way): a read may ask this memo again (a chapter's read asks for the sources), so the lock is
    /// never held through one. Two threads reading at once both read; the first stored stands.
    private func value<Value>(_ name: String, key: String, kept: Int, table: ReferenceWritableKeyPath<OpenLibraryMemo, [String: Value]>,
                              read: () -> Value) -> Value {
        lock.lock()
        if let known = self[keyPath: table][key] { lock.unlock(); return known }
        counted(name)
        lock.unlock()
        let found = read()
        lock.lock()
        defer { lock.unlock() }
        if let known = self[keyPath: table][key] { return known }
        if self[keyPath: table].count >= kept { self[keyPath: table].removeAll() }
        self[keyPath: table][key] = found
        return found
    }

    func hasTable(_ name: String, read: () -> Bool) -> Bool {
        value("hasTable", key: name, kept: Int.max, table: \.tables, read: read)
    }

    func hasColumn(_ table: String, _ column: String, read: () -> Bool) -> Bool {
        value("hasColumn", key: "\(table).\(column)", kept: Int.max, table: \.columns, read: read)
    }

    func devotional(_ day: String, read: () -> OpenLibrary.Devotional?) -> OpenLibrary.Devotional? {
        value("devotional", key: day, kept: Self.keptDevotionals, table: \.devotionals, read: read)
    }

    func harmonyParts(read: () -> [OpenLibrary.HarmonyPart]) -> [OpenLibrary.HarmonyPart] {
        value("harmonyParts", key: "all", kept: Int.max, table: \.harmonyPartsCache, read: read)
    }

    func topicKeys(read: () -> [Int: String]) -> [Int: String] {
        value("topicKeys", key: "all", kept: Int.max, table: \.topicKeysCache, read: read)
    }

    func senses(_ key: String, read: () -> OpenLibrary.Senses?) -> OpenLibrary.Senses? {
        value("senses", key: key, kept: Self.keptSenses, table: \.sensesCache, read: read)
    }

    func sources(kind: String, read: () -> [OpenLibrary.Source]) -> [OpenLibrary.Source] {
        value("sources", key: kind, kept: Int.max, table: \.sources, read: read)
    }

    func columnSources(book: String, chapter: Int, read: () -> [OpenLibrary.ColumnSource]) -> [OpenLibrary.ColumnSource] {
        value("columnSources", key: "\(book)|\(chapter)", kept: Self.keptColumnSources, table: \.columnSources, read: read)
    }

    func chapterCommentary(source: String, book: String, chapter: Int, read: () -> OpenLibrary.ChapterCommentary?) -> OpenLibrary.ChapterCommentary? {
        value("chapterCommentary", key: "\(source)|\(book)|\(chapter)", kept: Self.keptChapters, table: \.chapters, read: read)
    }

    func calendar(_ plan: String, read: () -> [String: [String]]) -> [String: [String]] {
        value("calendar", key: plan, kept: Int.max, table: \.calendars, read: read)
    }

    func hasCalendar(_ plan: String, read: () -> Bool) -> Bool {
        value("hasCalendar", key: plan, kept: Int.max, table: \.hasCalendars, read: read)
    }

    func dayByDay(_ key: String, read: () -> OpenLibrary.DayByDayReading?) -> OpenLibrary.DayByDayReading? {
        value("dayByDay", key: key, kept: Self.keptDayByDays, table: \.dayByDays, read: read)
    }

    func hasDayByDay(read: () -> Bool) -> Bool {
        value("hasDayByDay", key: "koechlin", kept: Int.max, table: \.hasDayByDayTable, read: read)
    }

    func printedVerseWords(book: String, chapter: Int, read: () -> PrintedVerse.ChapterWords) -> PrintedVerse.ChapterWords {
        value("printedVerseWords", key: "\(book)|\(chapter)", kept: Self.keptPrintedVerseWords, table: \.printedVerseWords, read: read)
    }
}
