import Foundation

/// A reference's verses checked against the chapter, as server/books.py's `in_chapter` checks the
/// references of the books the author adds (lane own-books): a verse the chapter hasn't is no
/// reference, and a range is cut at the chapter's (or the book's) end. A book a person adds in the
/// app is read on their device, where Python never runs, so the check is here too.
struct VerseCheck: Sendable, Equatable {
    /// The last verse of each chapter of each book of the study Bible: `last[book][chapter]`.
    var last: [String: [Int: Int]]

    init(last: [String: [Int: Int]]) {
        self.last = last
    }

    /// The study Bible's verse counts, from the library's own verses.
    init(library: Library) {
        self.init(last: library.lastVerses())
    }

    /// The positions (`OpenLibrary.position`) a reference covers once checked, or nil when it names
    /// a chapter or a verse its book hasn't. A whole chapter is verse 1 to 999, as the books file
    /// has it.
    func span(_ p: PassageRef) -> (start: Int, finish: Int)? {
        guard let chapters = last[p.book], let lastOfFirst = chapters[p.chapter] else { return nil }
        let lastChapter = chapters.keys.max() ?? p.chapter
        guard let verse = p.verse else {
            // "Romans 8", "Ps 23–24": whole chapters, the last cut at the book's end.
            let end = min(p.endChapter ?? p.chapter, lastChapter)
            return (OpenLibrary.position(p.chapter, 1), OpenLibrary.position(max(end, p.chapter), 999))
        }
        guard verse >= 1, verse <= lastOfFirst else { return nil }
        let start = OpenLibrary.position(p.chapter, verse)
        if let endChapter = p.endChapter {
            // "3:16–4:2", "3:16–4" (to the end of chapter 4).
            let chapter = min(endChapter, lastChapter)
            guard chapter > p.chapter, let lastOfEnd = chapters[chapter] else { return (start, start) }
            let endVerse = min(p.endVerse ?? lastOfEnd, lastOfEnd)
            return (start, OpenLibrary.position(chapter, max(1, endVerse)))
        }
        if let endVerse = p.endVerse {
            // "13:4–7"; "13:4–70" stops at the chapter's last verse; "13:7–4" is verse 7.
            let end = min(endVerse, lastOfFirst)
            return (start, OpenLibrary.position(p.chapter, max(verse, end)))
        }
        return (start, start)
    }
}
