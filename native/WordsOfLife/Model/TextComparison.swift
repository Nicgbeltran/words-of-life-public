import Foundation

/// Text Comparison, as Logos has it (docs/lanes/bible-compare-links.md): each version's words set
/// against a base text, word by word. The base is NASB95, or the Bible on the page when the reader
/// shows another and the comparison follows it. Words a version has where the base has others (or
/// none) are coloured; a red dot stands where the base's words differ or are left out, and opens
/// them; each verse ends with how much of it differs. Every text is read at NASB95's (the KJV's)
/// verse numbers, as the library keeps them (decision 73); a version that lacks a verse says so and
/// nothing fills it.
///
/// The diff is over words, by the longest common subsequence of their compared forms (lower case,
/// no punctuation, no accents or other marks unless those options are off), so "LORD," and "Lord"
/// are the same word and a moved clause is a removal and an insertion, as in Logos.
enum TextComparison {
    struct Options: Equatable, Codable, Sendable {
        var ignoreCase = true
        var ignorePunctuation = true
        /// Accents, breathings and other marks (Greek's, the Vulgate's æ is a letter and stays).
        var ignoreMarks = true
    }

    /// One word as written (punctuation and all) and the form it's compared by.
    struct Word: Equatable, Sendable {
        var text: String
        var key: String
    }

    /// A stretch of the compared version's words.
    enum Piece: Equatable, Sendable {
        /// Words both texts have, as the compared version writes them.
        case same([String])
        /// The compared version's words where the base has `base` instead: `words` empty where it
        /// leaves the base's out, `base` empty where it adds words the base hasn't.
        case differs(words: [String], base: [String])
    }

    struct Result: Equatable, Sendable {
        var pieces: [Piece]
        /// How much of the verse differs, 0–100: the words either text has unmatched, over the words
        /// in both (0 for the same words, 100 for none in common).
        var difference: Int

        /// The places a red dot stands: each stretch where the base's words differ or are left out.
        var marks: Int { pieces.filter { if case .differs(_, let base) = $0 { !base.isEmpty } else { false } }.count }
    }

    // MARK: Words

    /// The text's words, split at spaces. With punctuation ignored, a mark standing alone ("—",
    /// "¶") joins the word before it (or after, at the start), so it shows but never counts.
    static func words(_ text: String, options: Options = .init()) -> [Word] {
        var out: [Word] = []
        var pending = ""  // marks standing alone before the first word
        for raw in text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
            let word = String(raw)
            let key = key(word, options: options)
            if key.isEmpty {
                if let last = out.indices.last { out[last].text += " " + word } else { pending += word + " " }
                continue
            }
            out.append(Word(text: pending + word, key: key))
            pending = ""
        }
        if !pending.isEmpty, out.isEmpty {
            // Nothing but marks: they're the text's only words, and count with punctuation ignored or not.
            let text = pending.trimmingCharacters(in: .whitespaces)
            return text.split(separator: " ").map { Word(text: String($0), key: String($0)) }
        }
        return out
    }

    /// The form a word is compared by.
    static func key(_ word: String, options: Options) -> String {
        // One kind of apostrophe and quotation mark: ’ and ' are the same mark.
        var w = word.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
        var folding: String.CompareOptions = [.widthInsensitive]
        if options.ignoreCase { folding.insert(.caseInsensitive) }
        if options.ignoreMarks { folding.insert(.diacriticInsensitive) }
        w = w.folding(options: folding, locale: Locale(identifier: "en_US_POSIX"))
        if options.ignorePunctuation {
            w = String(String.UnicodeScalarView(w.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
        }
        return w
    }

    // MARK: The comparison

    /// `other`'s words set against `base`'s.
    static func compare(base: String, other: String, options: Options = .init()) -> Result {
        compare(base: words(base, options: options), other: words(other, options: options))
    }

    static func compare(base a: [Word], other b: [Word]) -> Result {
        let n = a.count, m = b.count
        guard n + m > 0 else { return Result(pieces: [], difference: 0) }
        // lcs[i][j]: the longest common run of words from a[i...] and b[j...] (a flat table).
        var lcs = [Int](repeating: 0, count: (n + 1) * (m + 1))
        func at(_ i: Int, _ j: Int) -> Int { i * (m + 1) + j }
        if n > 0, m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    lcs[at(i, j)] = a[i].key == b[j].key ? lcs[at(i + 1, j + 1)] + 1 : max(lcs[at(i + 1, j)], lcs[at(i, j + 1)])
                }
            }
        }
        var pieces: [Piece] = []
        var same: [String] = [], added: [String] = [], removed: [String] = []
        func flushSame() { if !same.isEmpty { pieces.append(.same(same)); same = [] } }
        func flushChange() {
            if !added.isEmpty || !removed.isEmpty { pieces.append(.differs(words: added, base: removed)) }
            added = []
            removed = []
        }
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i].key == b[j].key {
                flushChange()
                same.append(b[j].text)
                i += 1
                j += 1
            } else if j < m, i == n || lcs[at(i, j + 1)] >= lcs[at(i + 1, j)] {
                flushSame()
                added.append(b[j].text)
                j += 1
            } else {
                flushSame()
                removed.append(a[i].text)
                i += 1
            }
        }
        flushSame()
        flushChange()
        let common = lcs[at(0, 0)]
        let unmatched = (n - common) + (m - common)
        let difference = Int((Double(unmatched) * 100 / Double(n + m)).rounded())
        return Result(pieces: pieces, difference: difference)
    }

    // MARK: Verses of several versions

    /// One version's text of a verse, compared with the base's.
    struct Row: Identifiable, Equatable, Sendable {
        var id: String
        var short: String
        var name: String
        /// Its own number where it numbers the verse otherwise ("Psalm 22:1").
        var own: String?
        /// Nil when it hasn't the verse (never filled from another text).
        var text: String?
        /// Nil when there's nothing to compare it with (it, or the base, hasn't the verse).
        var result: Result?
        var greek = false
    }

    struct Block: Identifiable, Equatable, Sendable {
        var verse: Int
        /// The base's words; nil when the base hasn't the verse (NASB95's missing positions).
        var base: String?
        var rows: [Row]
        var id: Int { verse }
    }

    /// A version's text of the chapter, as the library keeps it: at NASB95's verse numbers.
    struct Version: Equatable, Sendable {
        var id: String
        var short: String
        var name: String
        var verses: [Int: String]
        /// Its own numbers where they differ ({1: "Psalm 22:1"}).
        var own: [Int: String] = [:]
    }

    /// The verses `first...last`, each with the base's words and every version's, compared.
    /// A version with none of these verses isn't given rows (`absent` names it instead).
    static func blocks(first: Int, last: Int, base: [Int: String], versions: [Version], options: Options) -> (blocks: [Block], absent: [Version]) {
        guard first <= last else { return ([], []) }
        let present = versions.filter { v in (first...last).contains { v.verses[$0] != nil } }
        let absent = versions.filter { v in !present.contains { $0.id == v.id } }
        let blocks = (first...last).compactMap { verse -> Block? in
            let baseText = base[verse]
            let rows = present.map { v -> Row in
                let text = v.verses[verse]
                let result = text.flatMap { t in baseText.map { compare(base: $0, other: t, options: options) } }
                return Row(id: v.id, short: v.short, name: v.name, own: v.own[verse], text: text, result: result,
                           greek: OpenLibrary.isGreek(text ?? ""))
            }
            // A verse no text has (past a chapter's end) isn't a verse here.
            if baseText == nil && rows.allSatisfy({ $0.text == nil }) { return nil }
            return Block(verse: verse, base: baseText, rows: rows)
        }
        return (blocks, absent)
    }

    // MARK: The versions chosen

    /// The versions compared before any are chosen: these, those the library holds.
    static let usual = ["BSB", "KJV", "ASV", "YLT", "ESV"]

    /// The ids kept as a view setting ("BSB,KJV"), or the usual handful when none are kept; only
    /// those the library offers, never the base.
    static func chosen(_ kept: String, offered: [String], base: String) -> [String] {
        let wanted = kept.isEmpty ? usual : kept.split(separator: ",").map(String.init)
        return wanted.filter { offered.contains($0) && $0 != base }
    }

    /// The kept setting with one version turned on or off, in the library's order.
    static func toggled(_ id: String, in kept: String, offered: [String], base: String) -> String {
        var now = Set(chosen(kept, offered: offered, base: base))
        if now.contains(id) { now.remove(id) } else { now.insert(id) }
        // Turning every version off keeps none (an empty setting would bring the usual ones back).
        return now.isEmpty ? "-" : offered.filter { now.contains($0) }.joined(separator: ",")
    }
}

extension OpenLibrary {
    /// A Bible's chapter for comparing (a translation, or a form of the Septuagint through its verse
    /// map), at NASB95's verse numbers with its own where they differ; nil when it hasn't the chapter.
    func comparisonText(book: String, chapter: Int, source id: String) -> TextComparison.Version? {
        guard let t = chapterText(book: book, chapter: chapter, source: id) else { return nil }
        return TextComparison.Version(id: t.id, short: t.short, name: t.name, verses: t.verses, own: t.labels)
    }

    /// The Bibles that have this chapter, of `readingChoices` (one indexed lookup each).
    func biblesWithChapter(book: String, chapter: Int) -> Set<String> {
        var found = Set<String>()
        for source in sources(kind: "translation") where source.id != StudyBible.id {
            query("SELECT 1 FROM bible WHERE source=? AND book=? AND chapter=? LIMIT 1", [source.id, book, chapter]) { _ in found.insert(source.id) }
        }
        let septuagint = sources(kind: "septuagint")
        if !septuagint.isEmpty {
            var mapped = false
            query("SELECT 1 FROM sqlite_master WHERE name='lxx_map'") { _ in mapped = true }
            if mapped {
                var has = false
                query("SELECT 1 FROM lxx_map WHERE book=? AND chapter=? LIMIT 1", [book, chapter]) { _ in has = true }
                if has { septuagint.forEach { found.insert($0.id) } }
            }
        }
        return found
    }
}
