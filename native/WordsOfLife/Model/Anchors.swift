import Foundation

extension Anchor {
    struct ChapterHash: Codable, Hashable {
        var chapter: Int
        var hash: String
    }
    var isNoPassage: Bool { resource.hasPrefix("thought:") }
    var fullQuote: String { [quote, tailQuote].filter { !$0.isEmpty }.joined(separator: "\n") }
    var hashesJSON: String { String(data: (try? JSONEncoder().encode(tailSourceHashes)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]" }
    static func hashes(_ json: String) -> [ChapterHash] { (try? JSONDecoder().decode([ChapterHash].self, from: Data(json.utf8))) ?? [] }

    static func noPassage(_ uid: String = UUID().uuidString.lowercased()) -> Anchor {
        Anchor(resource: "thought:\(uid)", book: "", chapter: 1, start: 1, end: 1, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
    }

    var firstChapter: Anchor {
        var a = self
        a.endChapter = nil; a.endVerse = nil; a.endVerseOffset = nil
        a.tailQuote = ""; a.tailContextAfter = ""; a.tailSourceHashes = []
        return a
    }

    var validTail: Bool {
        guard let last = endChapter else {
            return endVerse == nil && endVerseOffset == nil && tailQuote.isEmpty && tailContextAfter.isEmpty && tailSourceHashes.isEmpty
        }
        guard resource == StudyBible.id, last > chapter, last <= 150, let verse = endVerse, verse > 0,
              let offset = endVerseOffset, offset >= 0, !tailQuote.isEmpty else { return false }
        return tailSourceHashes.map(\.chapter) == Array((chapter + 1)...last) && tailSourceHashes.allSatisfy { !$0.hash.isEmpty }
    }

    func overlaps(resource: String, book: String, chapter: Int, start: Int = 1, end: Int = Int.max) -> Bool {
        guard self.resource == resource, self.book == book, chapter >= self.chapter, chapter <= (endChapter ?? self.chapter) else { return false }
        let lower = chapter == self.chapter ? self.start : 1
        let upper = chapter == self.chapter ? self.end : (chapter == endChapter ? endVerse ?? 0 : Int.max)
        return lower <= end && upper >= start
    }

    /// A drawing range is always within the chapter being drawn. Text corrections do not hide it.
    func projected(in page: Library.Chapter) -> Anchor? {
        guard book == page.book, overlaps(resource: resource, book: book, chapter: page.chapter) else { return nil }
        if chapter == page.chapter { return firstChapter }
        let last = page.chapter == endChapter ? endVerse ?? 1 : page.verses.last?.number ?? 1
        let offset = page.chapter == endChapter ? endVerseOffset ?? 0 : page.verses.last?.text.utf16Length ?? 0
        return Anchor(resource: resource, book: book, chapter: page.chapter, start: 1, end: last,
                      sourceHash: tailSourceHashes.first { $0.chapter == page.chapter }?.hash ?? "", quote: tailQuote,
                      startOffset: 0, endOffset: offset, contextAfter: page.chapter == endChapter ? tailContextAfter : "")
    }

    @MainActor func checked(in library: Library) throws {
        guard validTail else { throw StudyActions.Problem.message("The passage continuation is incomplete") }
        guard resource == StudyBible.id else { return }
        guard let page = library.chapter(book, chapter), page.sha256 == sourceHash,
              let first = try? StudyActions.anchor(in: page, start: start, end: end, startOffset: startOffset, endOffset: endOffset),
              first.quote == quote else { throw StudyActions.Problem.message("The quoted words aren't in this \(StudyBible.id)") }
        guard let last = endChapter else { return }
        guard end == page.verses.last?.number, endOffset == page.verses.last?.text.utf16Length else {
            throw StudyActions.Problem.message("A continuation must include the rest of its first chapter")
        }
        var words: [String] = []
        for number in (chapter + 1)...last {
            guard let source = library.chapter(book, number), tailSourceHashes.first(where: { $0.chapter == number })?.hash == source.sha256 else {
                throw StudyActions.Problem.message("The source for \(book) \(number) has changed")
            }
            let a = try StudyActions.anchor(in: source, start: 1, end: number == last ? endVerse! : source.verses.last?.number ?? 1,
                                            endOffset: number == last ? endVerseOffset : nil)
            words.append(a.quote)
        }
        guard words.joined(separator: "\n") == tailQuote else { throw StudyActions.Problem.message("The continuation's quoted words have changed") }
    }

    enum CodingKeys: String, CodingKey {
        case resource, book, chapter, start, end, sourceHash, quote, startOffset, endOffset, contextBefore, contextAfter
        case endChapter, endVerse, endVerseOffset, tailQuote, tailContextAfter, tailSourceHashes
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resource = try c.decodeIfPresent(String.self, forKey: .resource) ?? StudyBible.id
        book = try c.decode(String.self, forKey: .book); chapter = try c.decode(Int.self, forKey: .chapter)
        start = try c.decode(Int.self, forKey: .start); end = try c.decode(Int.self, forKey: .end)
        sourceHash = try c.decode(String.self, forKey: .sourceHash); quote = try c.decode(String.self, forKey: .quote)
        startOffset = try c.decode(Int.self, forKey: .startOffset); endOffset = try c.decode(Int.self, forKey: .endOffset)
        contextBefore = try c.decodeIfPresent(String.self, forKey: .contextBefore) ?? ""
        contextAfter = try c.decodeIfPresent(String.self, forKey: .contextAfter) ?? ""
        endChapter = try c.decodeIfPresent(Int.self, forKey: .endChapter)
        endVerse = try c.decodeIfPresent(Int.self, forKey: .endVerse)
        endVerseOffset = try c.decodeIfPresent(Int.self, forKey: .endVerseOffset)
        tailQuote = try c.decodeIfPresent(String.self, forKey: .tailQuote) ?? ""
        tailContextAfter = try c.decodeIfPresent(String.self, forKey: .tailContextAfter) ?? ""
        tailSourceHashes = try c.decodeIfPresent([ChapterHash].self, forKey: .tailSourceHashes) ?? []
        guard validTail else { throw DecodingError.dataCorruptedError(forKey: .endChapter, in: c, debugDescription: "Incomplete passage continuation") }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(resource, forKey: .resource); try c.encode(book, forKey: .book); try c.encode(chapter, forKey: .chapter)
        try c.encode(start, forKey: .start); try c.encode(end, forKey: .end)
        try c.encode(sourceHash, forKey: .sourceHash); try c.encode(quote, forKey: .quote)
        try c.encode(startOffset, forKey: .startOffset); try c.encode(endOffset, forKey: .endOffset)
        try c.encode(contextBefore, forKey: .contextBefore); try c.encode(contextAfter, forKey: .contextAfter)
        // Keep pre-lane canonical snapshots byte-for-byte: no new default keys on one chapter.
        if endChapter != nil {
            try c.encodeIfPresent(endChapter, forKey: .endChapter); try c.encodeIfPresent(endVerse, forKey: .endVerse)
            try c.encodeIfPresent(endVerseOffset, forKey: .endVerseOffset); try c.encode(tailQuote, forKey: .tailQuote)
            try c.encode(tailContextAfter, forKey: .tailContextAfter); try c.encode(tailSourceHashes, forKey: .tailSourceHashes)
        }
    }
}

extension StudyActions {
    static func anchor(in library: Library, passage ref: PassageRef) throws -> Anchor {
        guard let first = library.chapter(ref.book, ref.chapter) else { throw Problem.message("That chapter isn't on this device") }
        guard let last = ref.endChapter else {
            return try anchor(in: first, start: ref.verse ?? 1, end: ref.endVerse ?? ref.verse ?? first.verses.last?.number ?? 1)
        }
        guard last > ref.chapter, last <= 150, let finalVerse = ref.endVerse else { throw Problem.message("Choose a forward passage within one book") }
        var a = try anchor(in: first, start: ref.verse ?? 1, end: first.verses.last?.number ?? 1)
        a.endChapter = last; a.endVerse = finalVerse
        var quotes: [String] = []
        for number in (ref.chapter + 1)...last {
            guard let chapter = library.chapter(ref.book, number) else { throw Problem.message("\(ref.book) \(number) isn't on this device") }
            let part = try anchor(in: chapter, start: 1, end: number == last ? finalVerse : chapter.verses.last?.number ?? 1)
            a.tailSourceHashes.append(.init(chapter: number, hash: chapter.sha256)); quotes.append(part.quote)
            if number == last { a.endVerseOffset = part.endOffset; a.tailContextAfter = part.contextAfter }
        }
        a.tailQuote = quotes.joined(separator: "\n")
        return a
    }
}
