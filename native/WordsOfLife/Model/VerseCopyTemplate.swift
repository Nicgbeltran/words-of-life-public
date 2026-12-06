import Foundation

/// How verses are set out when they're copied or put in place from another app (the Mac's
/// Services, BibleServices.swift), as Logos's copy-verses template does: the reference before or
/// after the words, verse numbers or none, "(NASB95)" or not, one paragraph or a verse a line.
/// A setting of this device (Settings › Copying on the Mac, kept in `AppModel.viewDefaults`).
///
/// The reader's own Copy keeps decision 65's form (every footnote letter, italics and heading, the
/// reference after the words so a note pasted into links to the verses); the template is for verses
/// fetched by reference into other apps' text.
struct VerseCopyTemplate: Codable, Equatable, Sendable {
    enum Placement: String, Codable, CaseIterable, Identifiable, Sendable {
        case before, after
        var id: String { rawValue }
        var name: String { self == .before ? "Before the verses" : "After the verses" }
    }

    enum Layout: String, Codable, CaseIterable, Identifiable, Sendable {
        case paragraph, versePerLine
        var id: String { rawValue }
        var name: String { self == .paragraph ? "One paragraph" : "A verse a line" }
    }

    var reference: Placement = .before
    var verseNumbers = true
    var version = true
    var layout: Layout = .paragraph

    // MARK: Kept on this device

    static let referenceKey = "copyTemplateReference"
    static let numbersKey = "copyTemplateNumbers"
    static let versionKey = "copyTemplateVersion"
    static let layoutKey = "copyTemplateLayout"

    static func load(_ defaults: UserDefaults) -> Self {
        var t = Self()
        if let r = defaults.string(forKey: referenceKey).flatMap(Placement.init(rawValue:)) { t.reference = r }
        if defaults.object(forKey: numbersKey) != nil { t.verseNumbers = defaults.bool(forKey: numbersKey) }
        if defaults.object(forKey: versionKey) != nil { t.version = defaults.bool(forKey: versionKey) }
        if let l = defaults.string(forKey: layoutKey).flatMap(Layout.init(rawValue:)) { t.layout = l }
        return t
    }

    func save(_ defaults: UserDefaults) {
        defaults.set(reference.rawValue, forKey: Self.referenceKey)
        defaults.set(verseNumbers, forKey: Self.numbersKey)
        defaults.set(version, forKey: Self.versionKey)
        defaults.set(layout.rawValue, forKey: Self.layoutKey)
    }

    // MARK: The passage's words

    /// A passage's verses, read from the source: a verse's text nil where the source is missing it
    /// (NASB95's 22 missing positions), which the copy says rather than filling.
    struct Passage: Equatable, Sendable {
        /// "Romans 8:28–30", "Psalm 23".
        var reference: String
        /// Each verse's label ("28", or "9:1" where a new chapter begins) and words.
        var verses: [Verse]
        var version = AppModel.studyBible

        struct Verse: Equatable, Sendable {
            var label: String
            var text: String?
        }
    }

    enum Problem: Error, Equatable {
        case noReference
        case notInLibrary(String)
        case outOfRange(String)
        case tooLong(Int)

        var message: String {
            switch self {
            case .noReference: "No Bible reference in the selected text (one like Romans 8:28 or Ps 23)."
            case .notInLibrary(let place): "Words of Life has no \(StudyBible.id) text for \(place)."
            case .outOfRange(let message): message
            case .tooLong(let most): "That’s more than \(most) verses; take a shorter passage."
            }
        }
    }

    /// The verses as the template sets them out.
    func format(_ passage: Passage) -> String {
        let pieces = passage.verses.map { v -> String in
            guard let text = v.text else {
                return "[verse \(v.label) is missing in the \(passage.version) source]"
            }
            return (verseNumbers ? ScriptureCopy.superscript(v.label) + " " : "") + text
        }
        let body = pieces.joined(separator: layout == .paragraph ? " " : "\n")
        let head = passage.reference + (version ? " (\(passage.version))" : "")
        return reference == .before ? head + "\n" + body : body + "\n" + head
    }

    /// Several passages, a blank line between.
    func format(_ passages: [Passage]) -> String {
        passages.map(format).joined(separator: "\n\n")
    }

    // MARK: Reading a passage

    /// "Romans 8:28–30", "Romans 8:38–9:2", "Psalm 23" (one psalm), "Psalms 1–2".
    static func label(_ ref: PassageRef) -> String {
        var r = ref
        if r.book == "Psalms", r.endChapter == nil { r.book = "Psalm" }
        return r.formatted
    }

    /// The passage's verses from the device's library (`chapter` gives a chapter of NASB95), at most
    /// `most` of them; a problem when the library hasn't the chapter or the verses run past its end.
    static func passage(_ ref: PassageRef, most: Int = 200, chapter: (String, Int) -> Library.Chapter?) -> Result<Passage, Problem> {
        let lastChapter = ref.endChapter ?? ref.chapter
        guard lastChapter >= ref.chapter else { return .failure(.outOfRange("The passage ends before it starts.")) }
        guard lastChapter - ref.chapter < 50 else { return .failure(.tooLong(most)) }
        var verses: [Passage.Verse] = []
        var end = ref
        for number in ref.chapter...lastChapter {
            guard let c = chapter(ref.book, number), let last = c.verses.last?.number else {
                return .failure(.notInLibrary("\(ref.book == "Psalms" ? "Psalm" : ref.book) \(number)"))
            }
            let first = number == ref.chapter ? (ref.verse ?? 1) : 1
            let through: Int
            if number == lastChapter {
                through = min(ref.endVerse ?? (ref.endChapter == nil ? (ref.verse ?? last) : last), last)
            } else {
                through = last
            }
            if first > last {
                return .failure(.outOfRange("\(ref.book == "Psalms" ? "Psalm" : ref.book) \(number) has \(last) verses."))
            }
            for v in c.verses where v.number >= first && v.number <= through {
                let label = number != ref.chapter && v.number == first ? "\(number):\(v.number)" : "\(v.number)"
                verses.append(.init(label: label, text: v.missing || v.text.isEmpty ? nil : v.text))
                if verses.count > most { return .failure(.tooLong(most)) }
            }
            // A range past the chapter's end is read to its last verse, and its reference says so.
            if number == lastChapter, ref.endVerse != nil { end.endVerse = through }
        }
        if end.endVerse == end.verse, end.endChapter == nil { end.endVerse = nil }
        return .success(Passage(reference: label(end), verses: verses))
    }

    // MARK: References in a piece of text

    /// The passages a selected piece of text names: all of it as one reference ("Ps 23", "Jude 3"),
    /// else each reference in it ("see Rom 8:28 and Jn 3:16"), else each line that is one.
    static func references(in text: String, books: [(name: String, chapters: Int)]) -> [PassageRef] {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !whole.isEmpty, whole.count < 20_000 else { return [] }
        if case .passage(let ref)? = References.parse(whole, books: books) { return [ref] }
        let inProse = References.inText(whole, books: books).compactMap { piece -> PassageRef? in
            if case .passage(_, let ref) = piece { return ref }
            return nil
        }
        if !inProse.isEmpty { return inProse }
        return whole.split(whereSeparator: \.isNewline).compactMap { line in
            if case .passage(let ref)? = References.parse(String(line), books: books) { return ref }
            return nil
        }
    }

    /// The text with each reference in it replaced by its verses, as the template sets them out
    /// ("Replace with Passage"). All of the text when it is one reference. A reference whose verses
    /// can't be read is left as written; nil when none could be.
    func replacing(in text: String, books: [(name: String, chapters: Int)], chapter: (String, Int) -> Library.Chapter?) -> Result<String, Problem> {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .passage(let ref)? = References.parse(whole, books: books) {
            switch Self.passage(ref, chapter: chapter) {
            case .success(let p):
                // Keep the space or line break around the selection.
                let lead = String(text.prefix { $0.isWhitespace }), trail = String(text.reversed().prefix { $0.isWhitespace }.reversed())
                return .success(lead + format(p) + trail)
            case .failure(let problem): return .failure(problem)
            }
        }
        var out = "", replaced = 0
        var firstProblem: Problem?
        for piece in References.inText(text, books: books) {
            switch piece {
            case .text(let words): out += words
            case .passage(let written, let ref):
                switch Self.passage(ref, chapter: chapter) {
                case .success(let p):
                    out += format(p)
                    replaced += 1
                case .failure(let problem):
                    out += written
                    firstProblem = firstProblem ?? problem
                }
            }
        }
        if replaced == 0 { return .failure(firstProblem ?? .noReference) }
        return .success(out)
    }

    /// Every passage the text names, set out by the template one after another ("Copy Bible Verses").
    func copying(_ text: String, books: [(name: String, chapters: Int)], chapter: (String, Int) -> Library.Chapter?) -> Result<String, Problem> {
        let refs = Self.references(in: text, books: books)
        guard !refs.isEmpty else { return .failure(.noReference) }
        var passages: [Passage] = []
        for ref in refs.prefix(50) {
            switch Self.passage(ref, chapter: chapter) {
            case .success(let p): passages.append(p)
            case .failure(let problem): return .failure(problem)
            }
        }
        return .success(format(passages))
    }
}
