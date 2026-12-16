import Foundation

private final class BundleToken {}

/// The notes list's filters (the web app's FilterDefinition, server/filters.py, for notes): words,
/// a book, testament or book group, a notebook and a tag, when a note was written or last edited
/// (a preset relative to today, or days of your own), and its order. A saved filter keeps it as
/// the web app's definition, so filters go between the apps and `wol search --saved` reads them.
struct NoteFilter: Equatable {
    /// The colours the colour filter offers (W1-37, lane ni-editor): those the highlighter and the
    /// colour menu make, those your styles use, and the one chosen, never colours nothing can make.
    static func colorChoices(chosen: String, styles: [String] = []) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for c in ScriptureInks.highlightColors + styles + [chosen] where !c.isEmpty && seen.insert(c).inserted { out.append(c) }
        return out
    }

    enum Dates: String, CaseIterable {
        case any = "", today = "today", week = "7d", month = "30d", quarter = "90d"
        case thisMonth = "month", lastMonth = "last-month", thisQuarter = "quarter", year = "year"
        var label: String {
            switch self {
            case .any: "Any time"
            case .today: "Today"
            case .week: "Past 7 days"
            case .month: "Past 30 days"
            case .quarter: "Past 90 days"
            case .thisMonth: "This month"
            case .lastMonth: "Last month"
            case .thisQuarter: "This quarter"
            case .year: "This year"
            }
        }
    }
    var query = ""
    /// "", "ot", "nt", "other", "unplaced", "group:<name>" or a book.
    var book = ""
    var dates = Dates.any
    var notebookUID = ""
    var tagUID = ""
    /// Which date the dates look at: "edited" (the newest revision) or "created".
    var dateField = "edited"
    /// Days of your own ("2026-10-03"), inclusive, when no preset is chosen.
    var from = ""
    var to = ""
    /// "recent" (newest first) or "canon" (Bible order).
    var sort = "recent"
    /// "Notes", "Highlights" or "All" (both).
    var view = "Notes"
    /// Highlights of one colour, or made with one of your palettes.
    var color = ""
    var palette = "" // Legacy saved filters retain their palette.
    var meaning = ""
    /// Notes by what's in them (idea 58 of docs/newcomer-walkthrough.md): "" any, or a `Content`.
    var content = ""

    /// What a note holds, worked out from its saved words: typed words only, handwriting only
    /// (one or more drawings, with the words pasted onto their pages), or both. Nothing is stored:
    /// a note becomes "mixed" the moment words are typed beside its drawing.
    enum Content: String, CaseIterable {
        case typed, handwritten, mixed
        var label: String { ["typed": "Typed", "handwritten": "Handwritten", "mixed": "Mixed"][rawValue]! }

        /// Nil for a note with neither (which saving refuses, so none should have).
        init?(body: String) {
            var words = false, drawings = false
            for part in DrawingFormat.parts(of: body) {
                switch part {
                case .text(let text): if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { words = true }
                case .drawing: drawings = true
                }
            }
            switch (words, drawings) {
            case (true, false): self = .typed
            case (false, true): self = .handwritten
            case (true, true): self = .mixed
            case (false, false): return nil
            }
        }
    }

    /// A note's words match the content asked for (any, when none is).
    func contentMatches(_ body: String) -> Bool {
        content.isEmpty || Content(body: body)?.rawValue == content
    }

    /// A date choice as the list names it, saying which date it looks at (idea 59): "Edited in
    /// the past 7 days", "Written this month". A sermon's own day is the sermon's, not these.
    func datesLabel(_ choice: Dates) -> String {
        let field = dateField == "created" ? "Written" : "Edited"
        switch choice {
        case .any: return "Any date"
        case .today: return "\(field) today"
        case .week, .month, .quarter: return "\(field) in the \(choice.label.lowercased())"
        default: return "\(field) \(choice.label.lowercased())"
        }
    }

    /// shared/book-groups.json: ten groups covering the 66 books once, in canonical order.
    static let groups: [(name: String, books: [String])] = {
        guard let url = Bundle(for: BundleToken.self).url(forResource: "book-groups", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { return [] }
        // JSONSerialization loses the file's order; keep the canonical one from the first book of each group.
        let order = ["Pentateuch", "Historical Books", "Wisdom & Poetry", "Major Prophets", "Minor Prophets",
                     "Gospels", "Acts", "Pauline Epistles", "General Epistles", "Revelation"]
        return object.map { ($0.key, $0.value) }.sorted { (order.firstIndex(of: $0.name) ?? 99) < (order.firstIndex(of: $1.name) ?? 99) }
    }()

    func bookMatches(_ book: String, testament: String?, resource: String = StudyBible.id) -> Bool {
        if self.book.isEmpty { return true }
        if self.book == "other" { return resource.hasPrefix("other:") }
        guard resource == StudyBible.id else { return false }
        switch self.book {
        case "": return true
        case "ot", "nt": return testament == self.book.uppercased()
        case let spec where spec.hasPrefix("group:"):
            return Self.groups.first { $0.name == String(spec.dropFirst(6)) }?.books.contains(book) ?? false
        default: return book == self.book
        }
    }

    /// Presets count back from local midnight, as on the web.
    func since(now: Date = .now, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch dates {
        case .any: return Self.day(from, calendar: calendar)
        case .today: return today
        case .week: return calendar.date(byAdding: .day, value: -6, to: today)
        case .month: return calendar.date(byAdding: .day, value: -29, to: today)
        case .quarter: return calendar.date(byAdding: .day, value: -89, to: today)
        case .thisMonth: return calendar.date(from: calendar.dateComponents([.year, .month], from: today))
        case .lastMonth:
            let first = calendar.date(from: calendar.dateComponents([.year, .month], from: today))!
            return calendar.date(byAdding: .month, value: -1, to: first)
        case .thisQuarter:
            var parts = calendar.dateComponents([.year, .month], from: today)
            parts.month = ((parts.month ?? 1) - 1) / 3 * 3 + 1
            return calendar.date(from: parts)
        case .year: return calendar.date(from: calendar.dateComponents([.year], from: today))
        }
    }

    /// Where a preset ends (only last month has an end; the others run to now), or the day after
    /// your own last day.
    func until(now: Date = .now, calendar: Calendar = .current) -> Date? {
        if dates == .any { return Self.day(to, calendar: calendar).flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } }
        guard dates == .lastMonth else { return nil }
        return calendar.date(from: calendar.dateComponents([.year, .month], from: calendar.startOfDay(for: now)))
    }

    /// Local midnight of "2026-10-03" (each day its own offset, as server/filters.py's date_range).
    static func day(_ text: String, calendar: Calendar = .current) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    // MARK: As the web app's filter definition

    /// The definition a saved filter keeps (server/filters.py `check_definition`'s shape; a notes list).
    var definition: [String: Any] {
        var out: [String: Any] = ["view": view, "sort": sort]
        for (key, value) in [("query", query), ("book", book), ("notebook", notebookUID), ("tag", tagUID), ("color", color), ("palette", palette), ("meaning", meaning),
                             ("content", content)]
        where !value.isEmpty { out[key] = value }
        if dates != .any || !from.isEmpty || !to.isEmpty {
            var span: [String: Any] = ["field": dateField]
            if dates != .any { span["preset"] = dates.rawValue } else {
                if !from.isEmpty { span["from"] = from }
                if !to.isEmpty { span["to"] = to }
            }
            out["dates"] = span
        }
        return out
    }

    static func fold(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
    }

    private static let highlightPattern = try! NSRegularExpression(pattern: #"\bhighlight:\s*(?:"([^"]+)"|(\S+))"#, options: [.caseInsensitive])
    var highlightNames: [String] {
        let q = query as NSString
        return Self.highlightPattern.matches(in: query, range: NSRange(location: 0, length: q.length)).map { match in
            Self.fold(q.substring(with: match.range(at: match.range(at: 1).location != NSNotFound ? 1 : 2)))
        }
    }
    var wordsQuery: String {
        Self.highlightPattern.stringByReplacingMatches(in: query, range: NSRange(location: 0, length: (query as NSString).length), withTemplate: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// All words (or "quoted phrases") must appear in the reference, quote, text, notebook or tags.
    func matches(reference: String, quote: String, body: String, extras: [String]) -> Bool {
        let haystack = Self.searchable(reference: reference, quote: quote, body: body, extras: extras)
        return terms.allSatisfy { haystack.contains($0) }
    }

    /// The words `matches` looks in, folded: put together once for an item that several filters
    /// look in (AppModel.notesMatching).
    static func searchable(reference: String, quote: String, body: String, extras: [String]) -> String {
        fold(([reference, quote, body] + extras).joined(separator: "\n"))
    }

    private static let termsRegex = try! NSRegularExpression(pattern: #""[^"]+"|\S+"#)

    /// The query's words and "phrases", folded as `matches` looks for them.
    var terms: [String] {
        let q = Self.fold(wordsQuery)
        let ns = q as NSString
        return Self.termsRegex.matches(in: q, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty }
    }
}

extension NoteFilter {
    /// A saved filter's definition, from either app. Highlight-only settings (colour, palette) are
    /// the web app's; here a filter lists notes.
    init(definition d: [String: Any]) {
        query = d["query"] as? String ?? ""
        book = d["book"] as? String ?? ""
        notebookUID = d["notebook"] as? String ?? ""
        tagUID = d["tag"] as? String ?? ""
        sort = d["sort"] as? String == "canon" ? "canon" : "recent"
        view = ["All", "Notes", "Highlights"].contains(d["view"] as? String ?? "") ? d["view"] as! String : "Notes"
        color = d["color"] as? String ?? ""
        palette = d["palette"] as? String ?? ""
        meaning = d["meaning"] as? String ?? ""
        content = Content(rawValue: d["content"] as? String ?? "")?.rawValue ?? ""
        if let span = d["dates"] as? [String: Any] {
            dateField = span["field"] as? String == "created" ? "created" : "edited"
            dates = Dates(rawValue: span["preset"] as? String ?? "") ?? .any
            from = span["from"] as? String ?? ""
            to = span["to"] as? String ?? ""
        }
    }
}
