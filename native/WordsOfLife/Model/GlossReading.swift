import Foundation

// What the glosses beside the verses say (Views/MarginGlosses.swift draws them; decision 80): read
// from his study and the library, and put together here, out of the views, so it's tested
// (PageMarginsTests, KeyWordGlossTests). From 2026-10-16 (decision 105) every verse's cross
// references were in the margin too; lane Cross refs in the column took them to the commentary
// tab's band (Views/ColumnCrossRefs.swift), the author, 2026-11-01: "the cross references are blocking
// my ability to write and read".

/// A note on a verse, as its gloss says it.
struct GlossNoteLine: Sendable {
    var verse: Int
    var count: Int
    var uid: String
    var line: String
}

/// A word his note or highlight is on, to find the Greek or Hebrew behind it (WordMatch).
struct GlossWordAsk: Sendable {
    var verse: Int
    var quote: String
    /// His notes on the verse it stands for (0 for a highlight).
    var notes: Int
    /// A Key word highlight (W2-09): the word he says the verse turns on.
    var key = false
}

/// The original word found behind a note's or highlight's words.
struct GlossWord: Sendable {
    var verse: Int
    var original: String
    var gloss: String
    var strong: String
    var position: Int
    var hebrew: Bool
    var notes: Int
    /// His Key word highlight's word (W2-09).
    var key = false
}

/// A commentary's words on a passage, starting at a verse.
struct GlossComment: Sendable {
    var last: Int
    var words: String
}

/// The library's part of a chapter's glosses: the commentary's first words on each passage and the
/// word each verse turns on. Read off the main thread, once per chapter.
struct LibraryGlosses: Sendable {
    var commentaryID = ""
    var commentaryName = ""
    /// Its full name ("Matthew Henry's Commentary"): a chapter's first commentary gloss is titled
    /// with it, and every one's tip and VoiceOver say it (lane w1-frontdoor, S6).
    var commentaryFullName = ""
    var comments: [Int: GlossComment] = [:]
    /// The word each verse turns on (`verse_words`), placed as the word study numbers the words.
    var keyWords: [Int: VerseKeyWord] = [:]
}

/// The library's reads for the glosses: plain queries on its read-only files (SQLiteReader opens
/// them for use from any thread), run in a background task.
enum GlossReading {
    static func library(reference: ReferenceData, library: OpenLibrary, book: String, chapter: Int, verses: Int,
                        commentaries: [String]) -> LibraryGlosses {
        var found = LibraryGlosses()
        let available = Set(library.sources(kind: "commentary").map(\.id))
        if let id = commentaries.first(where: available.contains),
           let commentary = library.chapterCommentary(book: book, chapter: chapter, source: id) {
            found.commentaryID = id
            found.commentaryName = commentary.source.short
            found.commentaryFullName = commentary.source.name
            // A work that prints the verse before its note: the gloss is what the note says (lane printed-verse).
            let printed = PrintedVerse.works.contains(id) ? library.printedVerseWords(book: book, chapter: chapter) : nil
            for entry in commentary.entries where !entry.whole && entry.verse >= 1 && entry.verse <= max(verses, 1) {
                guard found.comments[entry.verse] == nil else { continue }
                let said = printed.map { PrintedVerse.opening(entry.text, source: id, verse: entry.verse, last: entry.last, words: $0) } ?? entry.text
                let words = GlossLayout.sentence(said.replacingOccurrences(of: "**", with: ""), limit: 80)
                if !words.isEmpty { found.comments[entry.verse] = GlossComment(last: max(entry.verse, entry.last), words: words) }
            }
        }
        // The word each verse turns on (none from a library built before verse_words), at its place
        // among the verse's words as the word study has them.
        found.keyWords = library.keyWords(book: book, chapter: chapter)
        if !found.keyWords.isEmpty, reference.hasWords {
            let words = reference.chapterWords(book: book, chapter: chapter)
            for (verse, word) in found.keyWords {
                found.keyWords[verse]?.position = GlossLayout.wordPosition(word, among: words[verse] ?? [])
            }
        }
        return found
    }

    /// The Greek or Hebrew word behind each note's or highlight's words, where one may render them
    /// (WordMatch: by English renderings, a possibility, which the word study says).
    static func words(reference: ReferenceData, library: OpenLibrary, book: String, chapter: Int, asks: [GlossWordAsk]) -> [GlossWord] {
        guard reference.hasWords else { return [] }
        var found: [GlossWord] = []
        for ask in asks {
            let words = reference.verseWords(book: book, chapter: chapter, start: ask.verse, end: ask.verse)
                .filter { $0.verse == ask.verse }.flatMap(\.words)
            guard !words.isEmpty else { continue }
            let bsb = WordMatch.bsbIndex(library.bsbInterlinear(book: book, chapter: chapter, start: ask.verse, end: ask.verse))
            let byID = Dictionary(words.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            guard let w = WordMatch.match(selected: ask.quote, words: words, bsb: bsb).matches.compactMap({ byID[$0.id] }).first else { continue }
            found.append(GlossWord(verse: ask.verse, original: w.original, gloss: w.gloss, strong: w.strong, position: w.position,
                                   hebrew: w.hebrew, notes: ask.notes, key: ask.key))
        }
        return found
    }

    /// Every gloss a verse may have, before GlossLayout.fold ranks them into one a verse: his notes
    /// (or the word they're all on), the words his notes or highlights pick (his Key word highlight's
    /// as "Your key word", in place of the library's), a commentary's line where it covers a passage or sits beside his own, and, with
    /// `keyWords` (Reader options › Key word of each verse, off at first), the word each verse turns on.
    static func glosses(notes: [GlossNoteLine], words: [GlossWord], library: LibraryGlosses, keyWords: Bool) -> [MarginGloss] {
        var out: [MarginGloss] = []
        // A verse whose notes are all on one word: the word stands for them ("προέγνω foreknew ✎ 1").
        let byWord = Set(words.filter { $0.notes > 0 }.map(\.verse))
        for n in notes where !byWord.contains(n.verse) {
            out.append(MarginGloss(verse: n.verse, kind: .notes, title: "Your notes", lines: [n.line], count: n.count, target: n.uid))
        }
        for w in words {
            out.append(MarginGloss(verse: w.verse, kind: .word, title: w.original, lines: [w.gloss], count: w.notes, target: w.strong,
                                   position: w.position, hebrew: w.hebrew, why: w.key ? "Your key word" : "", chosen: w.key))
        }
        // A verse he gave a key word (W2-09): his, never the library's as well.
        let chosen = Set(words.filter(\.key).map(\.verse))
        // His own on a verse, before the library's are added.
        let own = Set(out.map(\.verse))
        // A commentary's line where it has something on a passage or beside his own; the rest are in
        // the study column (the margin stays quiet).
        let shown = library.comments.filter { verse, comment in comment.last > verse || own.contains(verse) }
        // The chapter's first commentary gloss that shows as itself (not folded under his own on
        // its verse) says who is speaking in full: "Matthew Henry's Commentary"; the rest keep
        // the short name ("Henry"). Each keeps the full name for its tip and VoiceOver.
        let full = library.commentaryFullName.isEmpty ? library.commentaryName : library.commentaryFullName
        let first = shown.keys.filter { !own.contains($0) }.min()
        for (verse, comment) in shown {
            out.append(MarginGloss(verse: verse, kind: .commentary, title: verse == first ? full : library.commentaryName,
                                   lines: ["“\(comment.words)”"], target: library.commentaryID, why: full))
        }
        // The word each verse turns on, when he's asked for it (GlossLayout.fold ranks it after his
        // own; one his notes or highlights already pick shows once, as his).
        if keyWords {
            for word in library.keyWords.values where !chosen.contains(word.verse) { out.append(.keyWord(word)) }
        }
        return out
    }
}
