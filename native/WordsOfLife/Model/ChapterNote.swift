import Foundation

/// A note on a whole chapter, for the empty notes list's "Note on Romans 8" and "Write by hand"
/// (idea 3 of docs/newcomer-walkthrough.md): a newcomer can start writing before learning to
/// select words. It's an ordinary note whose anchor is every verse, with the chapter's own words
/// as its quote, as a ClaudeOps note on "Romans 8" is (`ClaudeOps.verses`).
extension StudyActions {
    /// Every verse of the chapter. A chapter with a verse missing from the source can't be quoted
    /// whole (an anchor never spans a missing verse), so it takes the longest run of verses without
    /// one, the earlier on a tie: Matthew 18, without verse 11, gives 12–35.
    static func chapterAnchor(in chapter: Library.Chapter) -> Anchor? {
        guard let run = chapterRun(in: chapter) else { return nil }
        return try? anchor(in: chapter, start: run.start, end: run.end)
    }

    /// The verses a note on the whole chapter takes: all of them, or the longest run without a
    /// missing verse.
    nonisolated static func chapterRun(in chapter: Library.Chapter) -> (start: Int, end: Int)? {
        var best: (start: Int, end: Int)?
        var run: (start: Int, end: Int)?
        for verse in chapter.verses.sorted(by: { $0.number < $1.number }) {
            if verse.missing {
                run = nil
                continue
            }
            if let r = run, verse.number == r.end + 1 { run = (r.start, verse.number) } else { run = (verse.number, verse.number) }
            if let r = run, best.map({ r.end - r.start > $0.end - $0.start }) ?? true { best = r }
        }
        return best
    }

    /// Whether a note's words are the whole chapter (Note on Romans 8, or a ClaudeOps note on
    /// "Romans 8"): the reader marks it by its pen at the first verse, not by a line under every
    /// word and a pen at every verse (ChapterText).
    nonisolated static func coversWholeChapter(_ anchor: Anchor, in chapter: Library.Chapter) -> Bool {
        guard anchor.book == chapter.book, anchor.chapter == chapter.chapter, anchor.startOffset == 0,
              let run = chapterRun(in: chapter), anchor.start == run.start, anchor.end == run.end,
              let last = chapter.verses.first(where: { $0.number == run.end }) else { return false }
        return anchor.endOffset >= last.text.utf16Length
    }
}

extension AppModel {
    /// Where Previous or Next chapter goes (into the next book at a book's end), or nil at the
    /// Bible's two ends: for the buttons' names ("Previous chapter: Romans 7").
    func neighbour(_ offset: Int) -> Location? {
        guard let book, let index = books.firstIndex(of: book) else { return nil }
        let next = location.chapter + offset
        if next >= 1 && next <= book.chapters { return Location(book: book.name, chapter: next) }
        if offset > 0, index + 1 < books.count { return Location(book: books[index + 1].name, chapter: 1) }
        if offset < 0, index > 0 { return Location(book: books[index - 1].name, chapter: books[index - 1].chapters) }
        return nil
    }

    /// A new note on the whole chapter in the reader, typed or (`handwritten`) in the drawing box.
    func noteOnChapter(handwritten: Bool = false) {
        guard let chapter, let anchor = StudyActions.chapterAnchor(in: chapter) else { return }
        if handwritten { beginLeafHandwriting(on: anchor, verses: false) }
        else { _ = newNote(on: anchor) }
    }

    /// The empty notes list's "Select verse 1": the chapter's first verse, as clicking its number
    /// does, so the selection bar and the verse's own tools (cross-references, Greek, commentary)
    /// show.
    func selectFirstVerse() {
        guard let first = chapter?.verses.first(where: { !$0.missing }) else { return }
        selectVerse(first.number, extend: false)
    }
}
