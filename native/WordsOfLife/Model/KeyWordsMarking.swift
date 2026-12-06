import Foundation
import SwiftData

// Lane w1-inductive (audit § 5.3): a word highlighted through a book. He chooses how one NASB95
// word is highlighted ("Spirit", a purple meaning) and the app finds every place that word is in the
// book (by its Greek or Hebrew word through nasb_align, falling back to the English word), makes an
// ordinary highlight at each place he keeps ticked, all in one Highlight change (one Undo), and
// keeps the choice so a later selection of the word in that book is offered the same highlight.
// Never "key word" (decision 161's style) and never "mark" in the UI (the glossary's rule).

/// A word he highlights the same way all through one book (lane w1-inductive). Synced; the choice
/// only: the highlights it made are ordinary `Mark` rows. Stop offering sets `removedAt` and
/// touches no highlight. CloudKit-safe: every attribute defaulted, no unique, no relationships.
@Model
final class MarkedWord {
    var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    /// The English word as he selected it ("Spirit").
    @Attribute(.allowsCloudEncryption) var word: String = ""
    /// The Greek or Hebrew word's Strong's number, its first five characters ("G4151"); "" when it
    /// is matched by the English word.
    var strong: String = ""
    /// The Greek or Hebrew word itself, for its name ("πνεῦμα").
    @Attribute(.allowsCloudEncryption) var original: String = ""
    /// `KeyWordMatch`'s raw value.
    var match: String = KeyWordMatch.original.rawValue
    var meaningUID: String? = nil
    var color: String = "gold"
    var style: String = "fill"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date? = nil
    var device: String = ""

    init(uid: String = UUID().uuidString.lowercased(), book: String, word: String, strong: String, original: String,
         match: KeyWordMatch, look: KeyWordLook, device: String = "") {
        self.uid = uid; self.book = book; self.word = word; self.strong = strong; self.original = original
        self.match = match.rawValue; self.meaningUID = look.meaningUID; self.color = look.color; self.style = look.style
        self.device = device
    }

    var target: KeyWordTarget {
        KeyWordTarget(book: book, word: word, strong: strong.isEmpty ? nil : strong,
                      match: KeyWordMatch(rawValue: match) ?? (strong.isEmpty ? .english : .original), original: original)
    }
    var look: KeyWordLook { KeyWordLook(color: color, style: style, meaningUID: meaningUID) }
}

/// How the places are found: by the Greek or Hebrew word (the default when the word has a link), or
/// by the English word.
enum KeyWordMatch: String, Sendable, CaseIterable {
    case original
    case english
}

/// The word to find, and in which book.
struct KeyWordTarget: Sendable, Hashable {
    var book: String
    var word: String
    /// The first five characters of the Strong's number, for `.original`.
    var strong: String?
    var match: KeyWordMatch
    var original: String = ""

    var matchesByOriginal: Bool { match == .original && strong != nil }
    /// One kept word per book and match: a second save of it changes the first.
    var key: String { matchesByOriginal ? "original:" + (strong ?? "") : "english:" + word.lowercased() }
    /// "Greek" or "Hebrew", from the Strong's number.
    var language: String { strong?.hasPrefix("H") == true ? "Hebrew" : "Greek" }
}

/// How each place is highlighted: a meaning (which brings its colour and style), or a colour and a
/// style ("Just colour").
struct KeyWordLook: Sendable, Hashable {
    var color: String
    var style: String
    var meaningUID: String?

    /// Whether a highlight already there is this one.
    func isSame(_ mark: Mark) -> Bool {
        if let meaningUID { return mark.meaningUID == meaningUID }
        return mark.meaningUID == nil && mark.color == color && mark.style == style
    }

    /// The sheet's look: a meaning only while it's live. Nil when the meaning chosen (a kept word's,
    /// from Meanings… › Highlight the rest) was removed since, so the rest are never highlighted as
    /// Just colour by mistake.
    static func chosen(meaningUID: String, color: String, style: String, live: [MeaningVersion]) -> KeyWordLook? {
        guard !meaningUID.isEmpty else { return KeyWordLook(color: color, style: style, meaningUID: nil) }
        guard let m = live.first(where: { $0.meaningUID == meaningUID && !$0.removed }) else { return nil }
        return KeyWordLook(color: m.color, style: m.style, meaningUID: m.meaningUID)
    }
}

/// One place the word is, as the finder found it in the chapter's text then.
struct KeyWordPlace: Sendable, Hashable, Identifiable {
    var chapter: Int
    var verse: Int
    var startOffset: Int
    var endOffset: Int
    var quote: String
    /// A few words either side, for the sheet.
    var before: String
    var after: String
    /// The chapter's `sha256` when found: a changed chapter is found again, never written.
    var chapterHash: String
    /// Found by the English word (a verse with no Greek or Hebrew links).
    var byEnglish: Bool

    var id: String { "\(chapter):\(verse):\(startOffset):\(endOffset)" }
    func reference(_ book: String) -> String { "\(book) \(chapter):\(verse)" }
    /// The words after it as the sheet shows them: "Spirit, not by the …", never "Spirit , not".
    var afterShown: String {
        guard let first = after.unicodeScalars.first else { return "" }
        let joined = CharacterSet.punctuationCharacters.contains(first) && !"“‘(".unicodeScalars.contains(first)
        return (joined ? "" : " ") + after + " …"
    }
}

/// What the sheet and the op show and make: every place, and which are highlighted that way already.
struct KeyWordPlan: Sendable {
    var target: KeyWordTarget
    var places: [KeyWordPlace]
    /// Places already highlighted this way (their ids).
    var done: Set<String> = []

    var byEnglish: Int { places.filter(\.byEnglish).count }
    var toDo: [KeyWordPlace] { places.filter { !done.contains($0.id) } }

    /// "Highlight 30 in Romans"; at compact width (the iPhone) "Highlight 30", so the sheet's title,
    /// which names the book, isn't squeezed out of the bar.
    static func buttonTitle(toDo: Int, book: String, compact: Bool) -> String {
        let n = min(toDo, KeyWordFinder.most)
        let count = toDo > KeyWordFinder.most ? "\(n) of \(toDo)" : "\(n)"
        return compact ? "Highlight \(count)" : "Highlight \(count) in \(book)"
    }
}

/// The places a word is in a book: pure, so it runs on a worker and in tests.
enum KeyWordFinder {
    /// More at once is refused, with "From … on" to go by chapters: one Highlight change holds every
    /// highlight's snapshot (about 500 bytes each), well under CloudKit's 1 MB record.
    static let most = 400
    /// The most words one original word's place spans ("by the Spirit" trimmed to "Spirit").
    static let widest = 4

    /// Every place in `chapters` (one book's, in order), from `from` on when given. `links` gives a
    /// chapter's alignment (only verses whose text it was made for); nil when the file isn't here.
    static func find(_ target: KeyWordTarget, chapters: [Library.Chapter], from: (chapter: Int, verse: Int)? = nil,
                     links: (Library.Chapter) -> ChapterAlignment?) -> [KeyWordPlace] {
        var found: [KeyWordPlace] = []
        for chapter in chapters {
            if let from, chapter.chapter < from.chapter { continue }
            let alignment = target.matchesByOriginal ? links(chapter) : nil
            for verse in chapter.verses where !verse.missing {
                if let from, chapter.chapter == from.chapter, verse.number < from.verse { continue }
                let ranges: [NSRange]
                var byEnglish = false
                if target.matchesByOriginal, let strong = target.strong, let verseLinks = alignment?.verses[verse.number] {
                    ranges = originalRanges(in: verse.text, links: verseLinks, strong: strong)
                } else {
                    ranges = englishRanges(in: verse.text, word: target.word)
                    byEnglish = target.matchesByOriginal
                }
                for range in ranges {
                    found.append(place(range, verse: verse, chapter: chapter, byEnglish: byEnglish))
                }
            }
        }
        return found
    }

    private static func place(_ range: NSRange, verse: Library.Verse, chapter: Library.Chapter, byEnglish: Bool) -> KeyWordPlace {
        let text = verse.text as NSString
        let end = range.location + range.length
        let before = text.substring(to: range.location).split(whereSeparator: \.isWhitespace).suffix(4).joined(separator: " ")
        let after = text.substring(from: end).split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: " ")
        return KeyWordPlace(chapter: chapter.chapter, verse: verse.number, startOffset: range.location, endOffset: end,
                            quote: text.substring(with: range), before: before, after: after, chapterHash: chapter.sha256,
                            byEnglish: byEnglish)
    }

    /// The words linked to the Strong's number in one verse, one range a place in the original (the
    /// words linked to the same original word, small words trimmed from the ends; wider than four
    /// words, its first content word).
    static func originalRanges(in text: String, links: [Int: NasbWords.Link], strong: String) -> [NSRange] {
        let bare = String(strong.prefix(5))
        let words = NasbWords.words(in: text)
        let ns = text as NSString
        var byOriginal: [Int: [Int]] = [:]
        for (index, link) in links where String(link.strong.prefix(5)) == bare && index < words.count {
            byOriginal[link.position, default: []].append(index)
        }
        var ranges: [NSRange] = []
        for (_, indices) in byOriginal.sorted(by: { $0.key < $1.key }) {
            let sorted = indices.sorted()
            let content = sorted.filter { !WordMatch.small.contains(ns.substring(with: words[$0]).lowercased()) }
            let kept = content.isEmpty ? sorted : content
            guard let first = kept.first, let last = kept.last else { continue }
            let span = last - first + 1 <= widest ? (first, last) : (first, first)
            let start = words[span.0].location
            let end = words[span.1].location + words[span.1].length
            ranges.append(NSRange(location: start, length: end - start))
        }
        // Two original words on one English word (rare) give it once.
        var seen = Set<Int>()
        return ranges.filter { seen.insert($0.location).inserted }.sorted { $0.location < $1.location }
    }

    /// The same English word, any case, plus or minus a plural "s": never a stem ("spiritual").
    static func englishRanges(in text: String, word: String) -> [NSRange] {
        let ns = text as NSString
        return NasbWords.words(in: text).filter { matchesEnglish(ns.substring(with: $0), word) }
    }

    static func matchesEnglish(_ token: String, _ word: String) -> Bool {
        let a = plain(token), b = plain(word)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || a == b + "s" || b == a + "s"
    }

    private static func plain(_ text: String) -> String {
        var t = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
        for tail in ["’s", "'s"] where t.hasSuffix(tail) { t.removeLast(2) }
        return t
    }

    /// The Strong's number of the word selected (its first five characters), when the verse's text is
    /// the one its links were made for and that word has one.
    static func strong(at anchor: Anchor, text: String, links: [Int: NasbWords.Link]?) -> String? {
        guard let links else { return nil }
        let words = NasbWords.words(in: text)
        guard let index = words.firstIndex(where: { $0.location <= anchor.startOffset && anchor.startOffset < $0.location + $0.length }),
              let link = links[index], !link.strong.isEmpty else { return nil }
        return String(link.strong.prefix(5))
    }
}

/// A plan found for chapters whose text has changed since: found again, never written.
struct KeyWordsStale: LocalizedError, Equatable {
    var book: String
    var chapters: [Int]
    var errorDescription: String? {
        "\(book) \(chapters.map(String.init).joined(separator: ", ")) changed since these places were found. Look again."
    }
}

/// The finder's reads of a reference file, taken to a worker (SQLiteReader opens its file
/// full-mutex and locks its own connection; ReferenceData's readers are constants).
struct KeyWordLinks: @unchecked Sendable {
    let reference: ReferenceData

    func chapter(_ chapter: Library.Chapter) -> ChapterAlignment? {
        let texts = Dictionary(chapter.verses.filter { !$0.missing }.map { ($0.number, $0.text) }, uniquingKeysWith: { a, _ in a })
        return reference.nasbChapterLinks(book: chapter.book, chapter: chapter.chapter, texts: texts)
    }
}

extension StudyActions {
    // MARK: Words kept

    /// The words highlighted through a book (each once, its newest copy), not put away.
    func markedWords(book: String? = nil) -> [MarkedWord] {
        let rows: [MarkedWord]
        if let book { rows = fetch(MarkedWord.self, #Predicate { $0.book == book }) } else { rows = fetch(MarkedWord.self) }
        return StudyWorkflows.latest(rows, id: \.uid, updated: \.updatedAt)
            .filter { $0.removedAt == nil }
            .sorted { ($0.book, $0.word.lowercased(), $0.uid) < ($1.book, $1.word.lowercased(), $1.uid) }
    }

    /// Keeps the choice (or changes the one kept for this word and book).
    @discardableResult
    func saveMarkedWord(_ target: KeyWordTarget, look: KeyWordLook) throws -> MarkedWord {
        try requireHistoryNow()

        try Self.checkKeyWordLook(look)
        let word = target.word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(word.count), !target.book.isEmpty else { throw Problem.message("Choose one word in a book of the Bible") }
        let row = markedWords(book: target.book).first { $0.target.key == target.key }
            ?? MarkedWord(book: target.book, word: word, strong: target.matchesByOriginal ? (target.strong ?? "") : "",
                          original: target.original, match: target.matchesByOriginal ? .original : .english, look: look, device: device)
        if row.modelContext == nil {
            context.insert(row)
        } else if row.look == look {
            return row
        }
        row.color = look.color; row.style = look.style; row.meaningUID = look.meaningUID; row.updatedAt = .now
        log("word-highlighted-through-book", row.uid, "\(row.word) · \(row.book)")
        try context.save()
        return row
    }

    /// Puts the word away: no more offers. Every highlight it made stays.
    func stopOffering(_ row: MarkedWord) throws {
        try requireHistoryNow()

        guard row.removedAt == nil else { return }
        row.removedAt = .now; row.updatedAt = .now
        log("word-highlight-offer-stopped", row.uid, "\(row.word) · \(row.book)")
        try context.save()
    }

    static func checkKeyWordLook(_ look: KeyWordLook) throws {
        guard look.style != HighlightStyle.keyWord else {
            throw Problem.message("The Key word style is one word of one verse; choose another style to highlight a word through a book.")
        }
        guard DrawingFormat.highlightColors.contains(look.color),
              look.style == "fill" || HighlightStyle.all.isEmpty || HighlightStyle.named(look.style) != nil else {
            throw Problem.message("Unknown highlight colour or style")
        }
    }

    // MARK: Places

    /// The book's chapters as the library has them now (main actor), for the finder.
    static func keyWordChapters(_ book: String, library: Library) -> [Library.Chapter] {
        guard let count = library.books().first(where: { $0.name == book })?.chapters, count > 0 else { return [] }
        return (1...count).compactMap { library.chapter(book, $0) }
    }

    /// Which places are highlighted this way already.
    func keyWordDone(_ places: [KeyWordPlace], book: String, look: KeyWordLook) -> Set<String> {
        guard !places.isEmpty else { return [] }
        let resource = StudyBible.id
        let marks = liveMarks(#Predicate { $0.book == book && $0.resource == resource })
        var here = Set<String>()
        for m in marks where m.start == m.end && look.isSame(m) {
            here.insert("\(m.chapter):\(m.start):\(m.startOffset):\(m.endOffset)")
        }
        return Set(places.map(\.id).filter(here.contains))
    }

    /// The whole plan at once, on this actor (Claude's ops and the tests; the sheet runs the finder
    /// on a worker).
    func keyWordPlan(_ target: KeyWordTarget, look: KeyWordLook, library: Library, reference: ReferenceData,
                     from: (chapter: Int, verse: Int)? = nil) -> KeyWordPlan {
        let links = KeyWordLinks(reference: reference)
        let places = KeyWordFinder.find(target, chapters: Self.keyWordChapters(target.book, library: library), from: from, links: links.chapter)
        return KeyWordPlan(target: target, places: places, done: keyWordDone(places, book: target.book, look: look))
    }

    /// The word kept for this book that the selected word is, not yet highlighted that way here:
    /// what the Styles popover offers first. One verse's links and the book's kept words.
    func markedWordOffer(for anchor: Anchor, library: Library, reference: ReferenceData) -> MarkedWord? {
        guard Self.isOneWord(anchor) else { return nil }
        let kept = markedWords(book: anchor.book)
        guard !kept.isEmpty, let text = library.verseText(anchor.book, anchor.chapter, anchor.start) else { return nil }
        var links: [Int: NasbWords.Link]?? = .none
        for row in kept {
            let target = row.target
            let matches: Bool
            if target.matchesByOriginal {
                if links == nil { links = .some(reference.nasbLinks(book: anchor.book, chapter: anchor.chapter, verse: anchor.start, text: text)) }
                if let verseLinks = links ?? nil {
                    matches = KeyWordFinder.strong(at: anchor, text: text, links: verseLinks) == target.strong
                } else {
                    matches = KeyWordFinder.matchesEnglish(anchor.quote, target.word)
                }
            } else {
                matches = KeyWordFinder.matchesEnglish(anchor.quote, target.word)
            }
            guard matches else { continue }
            if marks(on: anchor, in: library.chapter(anchor.book, anchor.chapter)).contains(where: row.look.isSame) { continue }
            return row
        }
        return nil
    }

    // MARK: Highlighting every place

    struct KeyWordResult {
        var made: [Mark]
        /// The one Highlight change (nil when nothing was made): Undo highlight change takes all back.
        var action: String?
        /// Places already highlighted this way, left as they were.
        var skipped: Int
    }

    /// An ordinary highlight at every place of `plan` not unticked (`skip`) or highlighted this way
    /// already, all in one Highlight change and one save. A highlight already on a place is never
    /// restyled: the new one stacks beside it. A chapter whose text changed since the plan is refused
    /// (`KeyWordsStale`) with nothing made, to be found again.
    @discardableResult
    func highlightEveryOccurrence(_ plan: KeyWordPlan, look: KeyWordLook, skip: Set<String> = [], library: Library,
                                  notebookUID: String? = nil) throws -> KeyWordResult {
        try requireHistoryNow()

        try Self.checkKeyWordLook(look)
        if let meaning = look.meaningUID {
            guard let current = meanings(includingRemoved: true).first(where: { $0.meaningUID == meaning }) else {
                throw Problem.message("That meaning isn't here")
            }
            guard !current.removed else { throw Problem.message("Restore this meaning before using it") }
            guard current.color == look.color, current.style == look.style else { throw Problem.message("The meaning changed since; choose it again") }
        }
        let book = plan.target.book
        let wanted = plan.places.filter { !skip.contains($0.id) }
        // Only the places still to do count toward the limit: going on in runs (Highlight again,
        // Highlight the rest, an op rerun) leaves the ones done before alone.
        let done = keyWordDone(wanted, book: book, look: look)
        let toDo = wanted.filter { !done.contains($0.id) }
        guard toDo.count <= KeyWordFinder.most else {
            throw Problem.message("That's \(toDo.count) places, more than \(KeyWordFinder.most) at once. Choose From … on to highlight by chapters.")
        }
        var chapters: [Int: Library.Chapter] = [:]
        var stale = Set<Int>()
        for number in Set(toDo.map(\.chapter)) {
            guard let chapter = library.chapter(book, number) else { stale.insert(number); continue }
            chapters[number] = chapter
        }
        for place in toDo where chapters[place.chapter]?.sha256 != place.chapterHash { stale.insert(place.chapter) }
        guard stale.isEmpty else { throw KeyWordsStale(book: book, chapters: stale.sorted()) }
        var made: [Mark] = []
        let skipped = wanted.count - toDo.count
        for place in toDo {
            guard let chapter = chapters[place.chapter] else { continue }
            let anchor = try StudyActions.anchor(in: chapter, start: place.verse, end: place.verse,
                                                 startOffset: place.startOffset, endOffset: place.endOffset)
            guard anchor.quote == place.quote else { throw KeyWordsStale(book: book, chapters: [place.chapter]) }
            let mark = Mark(anchor: anchor, color: look.color, style: look.style)
            mark.meaningUID = look.meaningUID
            mark.notebookUID = notebookUID
            context.insert(mark)
            made.append(mark)
        }
        guard !made.isEmpty else { return KeyWordResult(made: [], action: nil, skipped: skipped) }
        for mark in made { recordVersion(mark) }
        let action = record(before: [], after: made.map(MarkSnapshot.init))
        log("highlight-through-book", action, "\(plan.target.word) · \(book) · \(made.count)")
        try context.save()
        FeatureUse.count(.highlightSave)
        return KeyWordResult(made: made, action: action, skipped: skipped)
    }
}

extension AppModel {
    /// The Greek or Hebrew word behind the selected word, for the sheet's Match choice (nil: none
    /// linked here, or the verse's text isn't the one the links were made for).
    func keyWordStrong(_ anchor: Anchor) -> String? {
        guard let text = library.verseText(anchor.book, anchor.chapter, anchor.start) else { return nil }
        return KeyWordFinder.strong(at: anchor, text: text,
                                    links: reference.nasbLinks(book: anchor.book, chapter: anchor.chapter, verse: anchor.start, text: text))
    }

    /// The word itself ("πνεῦμα") for a Strong's number.
    func keyWordOriginal(_ strong: String) -> String {
        reference.wordStudy(strong, order: [:])?.entry?.lemma ?? strong
    }
}
