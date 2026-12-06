import Foundation
import SwiftData

/// A read-only check at the saved offsets. Never searches for or moves a mark.
/// Offsets count UTF-16; contexts count characters, exactly as StudyActions.anchor does.
enum UnanchoredMarks {
    static func isUnanchored(_ anchor: Anchor, in chapter: Library.Chapter, ink: Bool = false) -> Bool {
        guard anchor.resource == StudyBible.id, anchor.book == chapter.book, anchor.chapter == chapter.chapter else { return false }
        if anchor.sourceHash == chapter.sha256 { return false }
        if ink && anchor.contextBefore.isEmpty && anchor.contextAfter.isEmpty { return true }
        guard anchor.start > 0, anchor.end >= anchor.start, anchor.endChapter == nil else { return true }
        let verses = chapter.verses.filter { (anchor.start...anchor.end).contains($0.number) }.sorted { $0.number < $1.number }
        guard verses.count == anchor.end - anchor.start + 1, !verses.contains(where: \.missing),
              let first = verses.first, let last = verses.last,
              anchor.startOffset >= 0, anchor.startOffset < first.text.utf16Length,
              anchor.endOffset > 0, anchor.endOffset <= last.text.utf16Length,
              anchor.start != anchor.end || anchor.endOffset > anchor.startOffset,
              isUTF16Boundary(anchor.startOffset, in: first.text),
              isUTF16Boundary(anchor.endOffset, in: last.text) else { return true }
        let quote = verses.enumerated().map { i, v in
            v.text.utf16Slice(i == 0 ? anchor.startOffset : 0, i == verses.count - 1 ? anchor.endOffset : nil)
        }.joined(separator: "\n")
        return quote != anchor.quote
            || String(first.text.utf16Slice(0, anchor.startOffset).suffix(32)) != anchor.contextBefore
            || String(last.text.utf16Slice(anchor.endOffset).prefix(32)) != anchor.contextAfter
    }

    /// utf16Slice repairs split surrogate pairs to U+FFFD; repaired text cannot prove agreement.
    private static func isUTF16Boundary(_ offset: Int, in text: String) -> Bool {
        let units = Array(text.utf16)
        guard offset > 0, offset < units.count else { return offset == 0 || offset == units.count }
        return !(0xD800...0xDBFF).contains(units[offset - 1]) || !(0xDC00...0xDFFF).contains(units[offset])
    }
}

extension StudyActions {
    /// Both associations count: a mark filed into a note, and a note written on a highlight.
    func linkedNoteUID(for mark: Mark) -> String? {
        if let uid = mark.noteUID { return uid }
        let uid: String? = mark.uid
        return fetch(Note.self, #Predicate { $0.highlightUID == uid }).sorted { $0.uid < $1.uid }.first?.uid
    }

    /// Explicit placing, never on display. The existing change/Undo and immutable version paths.
    func placeMark(_ mark: Mark, on anchor: Anchor) throws {
        try requireHistoryNow()
        guard mark.removedAt == nil, mark.resource == StudyBible.id, anchor.resource == StudyBible.id,
              mark.book == anchor.book, mark.chapter == anchor.chapter else {
            throw Problem.message("Place a Bible highlight on words in its own chapter.")
        }
        guard linkedNoteUID(for: mark) == nil else { throw Problem.message("Linked to a note: open the note instead.") }
        guard anchor.endChapter == nil else { throw Problem.message("Place a highlight within one chapter.") }
        guard mark.anchor != anchor else { return }
        if mark.style == HighlightStyle.keyWord, !Self.isOneWord(anchor) {
            throw Problem.message("A key word is one word of one verse in the Bible: select just that word.")
        }
        let before = MarkSnapshot(mark)
        try changeMark(mark) { $0.anchor = anchor; $0.updatedAt = .now }
        record(before: [before], after: [MarkSnapshot(mark)])
        log("highlight-placed", mark.uid, anchor.reference)
        try context.save()
    }
}

extension AppModel {
    struct UnanchoredRow: Identifiable {
        var mark: Mark?
        var ink: ScriptureInk?
        var id: String { mark?.uid ?? ink!.uid }
        var quote: String { mark?.quote ?? ink!.quote }
        var date: Date { mark?.createdAt ?? ink!.createdAt }
    }
    /// Only Now on NASB95's own page. Other Bibles keep their existing verse-level display.
    var unanchoredChapter: Library.Chapter? { historyIsNow && !showsOtherBible ? chapter : nil }

    func unanchoredMarks(in chapter: Library.Chapter) -> [UnanchoredRow] {
        _ = revision; _ = inkRevision
        guard historyIsNow, !showsOtherBible else { return [] }
        let book = chapter.book, number = chapter.chapter
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        let marks = actions.liveMarks(#Predicate { $0.resource == studyBibleID && $0.book == book && $0.chapter == number })
            .filter { UnanchoredMarks.isUnanchored($0.anchor, in: chapter) }.map { UnanchoredRow(mark: $0) }
        let inks = actions.inks(book: book, chapter: number)
            .filter { UnanchoredMarks.isUnanchored($0.anchor, in: chapter, ink: true) }.map { UnanchoredRow(ink: $0) }
        return (marks + inks).sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }
    func showUnanchoredMarks() {
        guard let chapter = unanchoredChapter else { return }
        let reference = History.Reference(book: chapter.book, chapter: chapter.chapter)
        if Device.isPhone { unanchoredSheet = reference; return }
        let page = TabPage.unanchored(reference).id, biblePage = currentBibleTab.id
        let bible = tiles.tile(holding: biblePage)?.id ?? tiles.active
        if let tile = passageTile { tiles.open(page, in: tile) }
        else { _ = tiles.openInNewTile(page, beside: bible, edge: columnEdge) }
        var beside = tiles
        beside.activate(bible)
        let shown = beside.shown(in: tilesRoom, single: tilesSingle)
        if shown.fronts.contains(biblePage), shown.fronts.contains(page) { tiles = beside }
        else { tiles.select(page) }
        saveTabs()
    }
    func placeUnanchoredMark(_ mark: Mark, in chapter: Library.Chapter) {
        guard let own = unanchoredChapter, own.book == chapter.book, own.chapter == chapter.chapter,
              let anchor = selectedAnchor(), anchor.resource == StudyBible.id, surface == nil else { return }
        _ = save { try actions.placeMark(mark, on: anchor) }
    }
}
