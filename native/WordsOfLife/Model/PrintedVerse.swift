import Foundation

/// The verse a note prints again before its own words (lane printed-verse; "reprinted verse" in
/// docs/glossary.md). The older works open each note with the verse itself: Geneva with its note
/// keys in it (`{5} For God so loved… {o} in him… (5) Nothing else but…`), Matthew Henry, Calvin
/// and the scanned books as a paragraph of its own (Calvin's again in Latin), Trapp run into the
/// note (`Isaiah 26:5 For he bringeth down… to the dust.Ver. 5. …`). The Bible page beside the
/// note already has the verse, so a note is shown from the writer's first words, and the verse as
/// the work prints it stays one tap away (As printed).
///
/// A reprinted verse is known by the verse's own words in their order, as the old translations
/// have them, never by its look; and only in the works named here, so a lemma that happens to be
/// the whole of a short verse (Gill's) stays a lemma. The source's words are never changed: a
/// note's parts are pieces of its own text.
enum PrintedVerse {
    /// The works that print the verse before their note (measured on the library, 2026-12-05).
    /// Not the Fourfold Gospel or Kretzmann, which weave the verse through their comments.
    static let works: Set<String> = [
        "geneva-notes", "matthew-henry", "john-calvin", "trapp", "simeon", "catena-aurea", "chrysostom",
        "luther", "godet", "hodge", "hodge-2-corinthians", "bridges-proverbs", "bridges-ecclesiastes",
        "bridges-psalm-119", "leighton-1-peter", "alexander-acts", "bonar-leviticus", "bonar-psalms",
        "plumer-psalms", "lange", "ironside", "mackintosh", "eadie", "treasury-of-david", "fairbairn-ezekiel",
    ]
    /// The works whose verse carries note keys (`{a}` in the verse, `(a)` before its note).
    static let keyedWorks: Set<String> = ["geneva-notes"]
    /// The translations the older works quote, as the library names them.
    static let translations = ["KJV", "ASV", "Geneva", "Darby", "YLT"]

    /// A chapter's verses as those works quote them: each translation's words, verse by verse.
    struct ChapterWords: Equatable, Sendable {
        var translations: [[Int: [String]]] = []
        var isEmpty: Bool { translations.allSatisfy(\.isEmpty) }

        init(_ translations: [[Int: [String]]] = []) { self.translations = translations }
        /// From each translation's verses as text (the tests', and one made by hand).
        init(texts: [[Int: String]]) { translations = texts.map { $0.mapValues(CommentaryText.words) } }

        /// The words a note on this verse would print, in each translation that has the verse: its
        /// words and the next verses' in a row (a note filed under one verse may print three),
        /// how many of them are the first verse's, and whether the chapter goes on past them (`cut`).
        func targets(from verse: Int) -> [Target] {
            translations.compactMap { verses in
                guard let first = verses[verse], !first.isEmpty else { return nil }
                var words = first
                var next = verse + 1
                while next <= verse + PrintedVerse.mostVerses, words.count < PrintedVerse.mostWords {
                    words += verses[next] ?? []
                    next += 1
                }
                let cut = words.count > PrintedVerse.mostWords || verses[next] != nil
                return Target(words: Array(words.prefix(PrintedVerse.mostWords)), first: first.count, cut: cut)
            }
        }
    }

    /// The verses a note may print, in one translation.
    struct Target: Equatable, Sendable {
        var words: [String]
        /// How many of the words are the first verse's.
        var first: Int
        /// The chapter has more verses than these words take in.
        var cut = false
    }

    /// One of Geneva's notes: its key, the verse's words the key stands before, what it says.
    struct Keyed: Equatable, Sendable {
        var key: String
        var words: String
        var note: String
    }

    /// A note taken apart: the verse as the work prints it, and the note without it.
    struct Parts: Equatable, Sendable {
        var printed: String
        var note: String
        var keyed: [Keyed] = []
        /// What the note says first, for a line that shows only its opening.
        var opening: String { keyed.first?.note ?? note }
    }

    static let mostVerses = 40
    static let mostWords = 900
    /// A verse shorter than this is never taken for a reprint (a lemma may be all of it).
    static let fewestWords = 6

    // MARK: The rule

    /// What a note says first, without the verse it prints again, for a work's one line, read on any
    /// thread (PrintedVerseMemo keeps them on the main thread).
    static func opening(_ c: OpenLibrary.Comment, source: String, book: String, chapter: Int, library: OpenLibrary) -> String {
        guard works.contains(source) else { return c.text }
        return parts(c.text, source: source, verse: c.verse, last: c.last, words: library.printedVerseWords(book: book, chapter: chapter))?.opening ?? c.text
    }

    /// The note's parts, when the work is one that prints the verse and this note does; nil when it
    /// doesn't, and when taking the verse out would leave no note.
    static func parts(_ text: String, source: String, verse: Int, last: Int, words: ChapterWords) -> Parts? {
        guard works.contains(source), verse >= 1 else { return nil }
        let targets = words.targets(from: verse)
        guard !targets.isEmpty else { return nil }
        let paragraphs = paragraphs(text)
        var grams: [Grams]?
        func printsOn(_ more: [Token]) -> Bool {
            if grams == nil { grams = targets.map { self.grams($0.words) } }
            return isVerse(more, grams ?? [])
        }
        // The verse is the first paragraph, or stands after a few short lines (a section's title,
        // "Discourse 831", "Romans 5:18").
        for at in paragraphs.indices.prefix(4) {
            if at > 0, tokens(text, in: paragraphs[at - 1]).count > 12 { break }
            let paragraph = tokens(text, in: paragraphs[at])
            guard paragraph.count >= fewestWords else { continue }
            let ends = verseEnds(paragraph, targets)
            guard let longest = ends.first else { continue }
            var start = paragraphs[at].lowerBound
            // A line that only names the place ("Romans 5:18", "2Cor.12.1") goes with the verse.
            var before = at
            while before > 0, isPlaceLine(text[paragraphs[before - 1]]) {
                before -= 1
                start = paragraphs[before].lowerBound
            }
            let cut: String.Index
            // Geneva's shortest notes ("(g) Read Le 17:10.") are two or three words after the verse.
            let short = paragraph.count - longest <= 3 && keyedWorks.contains(source)
                ? runOnEnd(text, paragraph: paragraphs[at], tokens: paragraph, after: longest) : nil
            if let short {
                cut = short
            } else if paragraph.count - longest <= 3 {
                // The paragraph is the verse; so are the ones after it that go on printing it.
                var end = paragraphs[at].upperBound
                var number = leadingNumber(text[paragraphs[at]])
                var next = at + 1
                while next < paragraphs.count, next - at <= 2 * mostVerses {
                    let more = tokens(text, in: paragraphs[next])
                    if printsOn(more) {
                        number = leadingNumber(text[paragraphs[next]]) ?? number
                    } else if !(isAnotherTongue(more) && number != nil && leadingNumber(text[paragraphs[next]]) == number) {
                        break
                    }
                    end = paragraphs[next].upperBound
                    next += 1
                }
                cut = end
            } else {
                // The verse runs into the note: it must end where a sentence does (the longest
                // stretch of verse that does). Its last word or two may be spelt another way
                // ("Baalpeor" for "Baal-peor", a misread letter), so the stop may be just past it.
                guard let end = ends.lazy.flatMap({ [$0, $0 + 1, $0 + 2] })
                    .compactMap({ runOnEnd(text, paragraph: paragraphs[at], tokens: paragraph, after: $0) }).first
                else { continue }
                cut = end
            }
            let printed = text[start..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = text[cut...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard CommentaryText.words(rest).count >= 2 else { return nil }
            let kept = text[..<start].trimmingCharacters(in: .whitespacesAndNewlines)
            let note = kept.isEmpty ? rest : kept + "\n\n" + rest
            let keyed = kept.isEmpty && keyedWorks.contains(source) ? self.keyed(verse: printed, notes: rest) : []
            return Parts(printed: printed, note: note, keyed: keyed)
        }
        return nil
    }

    /// The note as a line's opening words should take it: without the verse it prints again.
    static func opening(_ text: String, source: String, verse: Int, last: Int, words: ChapterWords) -> String {
        parts(text, source: source, verse: verse, last: last, words: words)?.opening ?? text
    }

    // MARK: Words and paragraphs

    struct Token {
        var word: String
        var start: String.Index
        var end: String.Index
    }

    /// The paragraphs' ranges (blank lines between them).
    static func paragraphs(_ text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var from = text.startIndex
        while from < text.endIndex {
            let gap = text.range(of: "\n\n", range: from..<text.endIndex)
            let end = gap?.lowerBound ?? text.endIndex
            if !text[from..<end].allSatisfy(\.isWhitespace) { out.append(from..<end) }
            guard let gap else { break }
            from = gap.upperBound
        }
        return out
    }

    /// A stretch's words as `CommentaryText.words` has them (letters, lowercased, apostrophes
    /// dropped), each with its place; a note key (`{a}`, `{12}`) is no word.
    static func tokens(_ text: String, in range: Range<String.Index>) -> [Token] {
        var out: [Token] = []
        var word = "", start = range.lowerBound
        var i = range.lowerBound
        func close(_ at: String.Index) {
            if !word.isEmpty { out.append(Token(word: word, start: start, end: at)) }
            word = ""
        }
        while i < range.upperBound {
            let c = text[i]
            if c == "{", let shut = text[i..<range.upperBound].prefix(6).firstIndex(of: "}") {
                close(i)
                i = text.index(after: shut)
                continue
            }
            if c.isLetter {
                if word.isEmpty { start = i }
                word += c.lowercased()
            } else if (c == "'" || c == "’"), !word.isEmpty, text.index(after: i) < range.upperBound, text[text.index(after: i)].isLetter {
                // "God's" is "gods".
            } else {
                close(i)
            }
            i = text.index(after: i)
        }
        close(range.upperBound)
        return out
    }

    // MARK: Finding the verse

    /// The verse's words found in order in the note's, as (verse, note) places: the longest such
    /// run of pairs, each as early in the note as it can be.
    static func aligned(_ verse: [String], _ note: [String]) -> [(verse: Int, note: Int)] {
        let n = verse.count, m = note.count
        guard n > 0, m > 0 else { return [] }
        var ids: [String: Int32] = [:]
        func id(_ w: String) -> Int32 {
            if let known = ids[w] { return known }
            let made = Int32(ids.count)
            ids[w] = made
            return made
        }
        let a = verse.map(id), b = note.map(id)
        let width = m + 1
        var best = [Int32](repeating: 0, count: (n + 1) * width)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                best[i * width + j] = a[i] == b[j] ? best[(i + 1) * width + j + 1] + 1
                    : max(best[(i + 1) * width + j], best[i * width + j + 1])
            }
        }
        var pairs: [(verse: Int, note: Int)] = []
        var i = 0, j = 0
        while i < n, j < m {
            if a[i] == b[j], best[i * width + j] == best[(i + 1) * width + j + 1] + 1 {
                pairs.append((i, j))
                i += 1
                j += 1
            } else if best[(i + 1) * width + j] >= best[i * width + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return pairs
    }

    /// The pairs that stand two or more together, run by run: a lone "the" or "and" is no evidence.
    static func runs(_ pairs: [(verse: Int, note: Int)]) -> [[(verse: Int, note: Int)]] {
        var out: [[(verse: Int, note: Int)]] = []
        var from = 0
        while from < pairs.count {
            var to = from
            while to + 1 < pairs.count, pairs[to + 1].verse == pairs[to].verse + 1, pairs[to + 1].note == pairs[to].note + 1 { to += 1 }
            if to > from { out.append(Array(pairs[from...to])) }
            from = to + 1
        }
        return out
    }

    /// Where the reprinted verse may end among the paragraph's words (counts of words it takes),
    /// the longest first; empty unless the paragraph opens with it.
    ///
    /// A paragraph that is the verse and nothing else is known by its words as a whole (three
    /// quarters of them the verses' own, in order; a work's own modern wording passes, and so does
    /// the half of a verse a work prints). A verse run into its note is followed strictly: four
    /// fifths of the first verse within the first few words, little between its words, and past
    /// the first verse only runs of three that follow closely, so the note's own "of the" isn't
    /// taken for the next verse.
    static func verseEnds(_ paragraph: [Token], _ targets: [Target]) -> [Int] {
        let words = paragraph.prefix(mostWords + 12).map(\.word)
        var best: (ends: [Int], matched: Int) = ([], 0)
        for target in targets {
            let verse = Array(target.words.prefix(words.count + 12))
            let head = Array(words.prefix(verse.count + 12))
            // A reprinted verse opens the paragraph: two of its first words stand together in the
            // verse. Most notes that print no verse stop here, before the words are aligned.
            guard opens(head, with: verse) else { continue }
            let found = runs(aligned(verse, head))
            guard let opening = found.first, opening[0].note <= 6 else { continue }
            // A passage longer than the words kept for it (Matthew Henry's forty-five verses in one
            // block) would fold only as far as they go and leave the note opening mid-passage: an
            // end that reaches the last of the kept words is no end, and the note stays whole,
            // whatever a shorter end in another translation offers.
            let edge = target.cut && verse.count == target.words.count ? verse.count - 3 : Int.max
            var ends: [Int] = []
            // The whole paragraph.
            let all = found.reduce(0) { $0 + $1.count }
            let allFirst = found.reduce(0) { $0 + $1.filter { $0.verse < target.first }.count }
            if let final = found.last?.last, paragraph.count - (final.note + 1) <= 3, all * 4 >= (final.note + 1) * 3,
               all >= 8 || (target.first >= fewestWords && allFirst * 5 >= target.first * 4) {
                if final.verse >= edge { return [] }
                ends.append(final.note + 1)
            }
            // The verse, then the note.
            if target.first >= fewestWords {
                var chained: [Int] = []
                var matched = 0, inFirst = 0
                var last = opening[0]
                for (at, run) in found.enumerated() {
                    if at > 0 {
                        let within = run[0].verse < target.first
                        guard run[0].note - last.note <= (within ? 9 : 5), run[0].verse - last.verse <= 9,
                              within || run.count >= 3 else { break }
                    }
                    matched += run.count
                    inFirst += run.filter { $0.verse < target.first }.count
                    last = run[run.count - 1]
                    if last.verse >= edge { return [] }
                    let end = last.note + 1
                    if inFirst * 5 >= target.first * 4, matched * 4 >= end * 3 { chained.append(end) }
                }
                ends += chained.reversed().filter { !ends.contains($0) }
            }
            if !ends.isEmpty, all > best.matched { best = (ends, all) }
        }
        return best.ends
    }

    /// Whether two words standing together among the paragraph's first eight stand together in the
    /// verse: what `verseEnds` asks of the first run (it starts within the first seven words).
    static func opens(_ head: [String], with verse: [String]) -> Bool {
        let first = Array(head.prefix(8))
        guard first.count >= 2, verse.count >= 2 else { return false }
        for i in 0..<(verse.count - 1) {
            for j in 0..<(first.count - 1) where verse[i] == first[j] && verse[i + 1] == first[j + 1] { return true }
        }
        return false
    }

    /// The verses' words as they stand together, in twos and threes.
    struct Grams {
        var twos: Set<String> = []
        var threes: Set<String> = []
    }

    static func grams(_ words: [String]) -> Grams {
        var out = Grams()
        for i in words.indices.dropLast() {
            out.twos.insert(words[i] + " " + words[i + 1])
            if i + 2 < words.count { out.threes.insert(words[i] + " " + words[i + 1] + " " + words[i + 2]) }
        }
        return out
    }

    /// A paragraph that goes on printing the verses (the next verse, a line of a psalm): four
    /// fifths of its words stand in threes as a translation has them, or, in a paragraph of eight
    /// words or more, two thirds of them in twos (a scan's misread letters break the threes).
    static func isVerse(_ paragraph: [Token], _ grams: [Grams]) -> Bool {
        let words = paragraph.prefix(mostWords).map(\.word)
        guard words.count >= 4 else { return false }
        return grams.contains { known in
            var threes = [Bool](repeating: false, count: words.count), twos = threes
            for i in 0..<(words.count - 1) {
                if known.twos.contains(words[i] + " " + words[i + 1]) {
                    twos[i] = true
                    twos[i + 1] = true
                }
                if i + 2 < words.count, known.threes.contains(words[i] + " " + words[i + 1] + " " + words[i + 2]) {
                    threes[i] = true
                    threes[i + 1] = true
                    threes[i + 2] = true
                }
            }
            return threes.filter { $0 }.count * 5 >= words.count * 4
                || (words.count >= 8 && twos.filter { $0 }.count * 3 >= words.count * 2)
        }
    }

    /// Words no English sentence of any length does without, and Latin has none of.
    private static let english: Set<String> = ["the", "and", "of", "that", "with", "this", "was", "which", "shall", "they", "have",
                                               "to", "you", "thou", "unto", "but"]

    /// The verse again in another tongue (Calvin's Latin under his English).
    static func isAnotherTongue(_ paragraph: [Token]) -> Bool {
        paragraph.count >= 4 && !paragraph.contains { english.contains($0.word) }
    }

    /// The number a paragraph opens with ("18. Therefore…" is 18).
    static func leadingNumber(_ paragraph: Substring) -> Int? {
        let digits = paragraph.drop(while: \.isWhitespace).prefix(while: \.isNumber)
        return digits.isEmpty ? nil : Int(digits)
    }

    private static let placeLine = try! NSRegularExpression(
        pattern: #"^\s*(?:[1-3]\s?)?[A-Za-z]+\.?\s?\d{1,3}[.:]\s?\d{1,3}(?:\s*[-–]\s*[A-Za-z0-9.: ]+)?\.?\s*$"#)

    /// "Romans 5:18", "2Cor.12.1", "Matt.12.9-Matt.12.10": a line that only names the place.
    static func isPlaceLine(_ paragraph: Substring) -> Bool {
        let line = String(paragraph)
        guard line.count <= 40 else { return false }
        return placeLine.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    private static let verseNumber = try! NSRegularExpression(pattern: #"\d+\."#)

    /// Where the note begins after a verse run into it, when the verse ends as a sentence does (a
    /// full stop, a question or exclamation mark, a bracket), or "Ver. 5." or a note's key follows;
    /// nil when the words go straight on (a writer's own rendering, which is his note).
    static func runOnEnd(_ text: String, paragraph: Range<String.Index>, tokens: [Token], after count: Int) -> String.Index? {
        guard count >= 1, count < tokens.count else { return nil }
        let from = tokens[count - 1].end, next = tokens[count]
        let between = String(text[from..<next.start])
        let plain = verseNumber.stringByReplacingMatches(in: between, range: NSRange(location: 0, length: (between as NSString).length), withTemplate: "")
        let ends = plain.contains { ".?!".contains($0) } || between.contains("(")
            || ["ver", "verse", "verses", "vers", "vv"].contains(next.word)
        guard ends else { return nil }
        // Past the verse's own stop and closing quote, up to the note's first mark.
        var i = from
        while i < next.start {
            let c = text[i]
            if c.isNumber || "([{“‘".contains(c) { break }
            if c == "\"" || c == "'" {
                let after = text.index(after: i)
                if after < paragraph.upperBound, !text[after].isWhitespace { break }
            }
            i = text.index(after: i)
        }
        return i
    }

    // MARK: Geneva's keyed notes

    private static let verseKey = try! NSRegularExpression(pattern: #"\{([0-9a-z]{1,3})\}"#)
    private static let noteKey = try! NSRegularExpression(pattern: #"\(([0-9a-z]{1,3})\)\s"#)

    /// Each note with the verse's words its key stands before, in the verse's order; empty when
    /// the keys in the verse and before the notes don't pair one to one.
    static func keyed(verse: String, notes: String) -> [Keyed] {
        let v = verse as NSString, n = notes as NSString
        let marks = verseKey.matches(in: verse, range: NSRange(location: 0, length: v.length))
        guard !marks.isEmpty else { return [] }
        var order: [String] = [], words: [String: String] = [:]
        for (at, mark) in marks.enumerated() {
            let key = v.substring(with: mark.range(at: 1))
            guard words[key] == nil else { return [] }
            let from = mark.range.location + mark.range.length
            let to = at + 1 < marks.count ? marks[at + 1].range.location : v.length
            order.append(key)
            words[key] = marked(v.substring(with: NSRange(location: from, length: to - from)),
                                most: key.first?.isNumber == true ? 7 : 4,
                                more: v.substring(from: to).contains(where: \.isLetter))
        }
        // The notes: "(5) …" up to the next key the verse has.
        var starts: [(key: String, mark: NSRange)] = []
        var seen: Set<String> = []
        for found in noteKey.matches(in: notes, range: NSRange(location: 0, length: n.length)) {
            let key = n.substring(with: found.range(at: 1))
            guard words[key] != nil, !seen.contains(key) else { continue }
            seen.insert(key)
            starts.append((key, found.range))
        }
        guard starts.count == order.count, let first = starts.first,
              n.substring(to: first.mark.location).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var said: [String: String] = [:]
        for (at, start) in starts.enumerated() {
            let from = start.mark.location + start.mark.length
            let to = at + 1 < starts.count ? starts[at + 1].mark.location : n.length
            said[start.key] = n.substring(with: NSRange(location: from, length: to - from)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return order.map { Keyed(key: $0, words: words[$0] ?? "", note: said[$0] ?? "") }
    }

    private static let trailing: Set<String> = ["the", "a", "an", "of", "in", "and", "to", "for", "with", "that", "his", "my", "thy",
                                                "unto", "on", "by", "from", "or", "is", "be", "as", "at", "their", "her", "our", "into", "upon"]

    /// The words a key stands before: up to the clause's end or `most` words, "…" where the verse
    /// goes on past them.
    static func marked(_ stretch: String, most: Int, more: Bool) -> String {
        let clause = stretch.prefix { !",;:.?!".contains($0) }
        let all = clause.split(whereSeparator: \.isWhitespace)
        var kept = Array(all.prefix(most))
        // The words don't end on "the" or "of", cut short or stopped by the next key ("see the
        // {e} kingdom of God" marks "see").
        while kept.count > 1, let last = kept.last, trailing.contains(last.lowercased()) { kept.removeLast() }
        let taken = kept.joined(separator: " ")
        guard !taken.isEmpty else { return "" }
        let goesOn = all.count > most || more || stretch.dropFirst(clause.count).contains(where: \.isLetter)
        return goesOn && (all.count > most || most > 4) ? taken + "…" : taken
    }
}
