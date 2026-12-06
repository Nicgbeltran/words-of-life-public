import Foundation
import SwiftData

// The open note as a layer on the Bible (docs/written-on-the-page.md, step 2): marks made while a
// note is being written into carry its uid (Mark.noteUID) and take their words into the note as
// NoteAttachments, so the note shows there too. Taking a mark off takes its words back out, unless
// another of the note's marks still covers them. With no note open, a mark is only a mark; the
// reader's strip offers to start a note from them (`startNote(fromMarks:)`). Selected words can
// become a note's title (`title(_:from:)`), underlined in blue with the role "title".
// The view state (which note, which loose marks) is App/WritingInto.swift's.

extension StudyActions {
    /// The longest title taken from selected words.
    nonisolated static let wordsTitleLimit = 120

    /// Selected words as a title: one line, spaces run together, at most 120 characters (cut at a
    /// word where one is near the end). "" when there are no words.
    nonisolated static func titleFromWords(_ quote: String) -> String {
        let line = quote.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > wordsTitleLimit else { return line }
        let cut = String(line.prefix(wordsTitleLimit))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) >= wordsTitleLimit / 2 {
            return String(cut[..<space]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:"))
        }
        return cut
    }

    /// Whether `outer` takes in all of `inner`'s words (same page, from its first to its last word).
    nonisolated static func covers(_ outer: Anchor, _ inner: Anchor) -> Bool {
        outer.resource == inner.resource && outer.book == inner.book && outer.chapter == inner.chapter
            && (outer.start, outer.startOffset) <= (inner.start, inner.startOffset)
            && (outer.end, outer.endOffset) >= (inner.end, inner.endOffset)
    }

    /// The note shows at these exact words already: its own anchor, or a live place it's attached to.
    func noteShows(_ note: Note, at anchor: Anchor) -> Bool {
        if note.anchor.sameWords(anchor) { return true }
        let uid = note.uid
        let rows = fetch(NoteAttachment.self, #Predicate { $0.noteUID == uid })
        return NoteAttachments.resolved(rows).contains { $0.deletedAt == nil && $0.anchor.sameWords(anchor) }
    }

    /// Takes these words into the note (a NoteAttachment), unless the note shows at them already
    /// or isn't a live note. True when it attached.
    @discardableResult
    func joinNote(_ noteUID: String, at anchor: Anchor, saving: Bool = true) throws -> Bool {
        try requireHistoryNow()

        guard let note = note(noteUID), note.deletedAt == nil, !noteShows(note, at: anchor) else { return false }
        try attach(note, to: anchor, saving: saving)
        return true
    }

    /// A mark of the note left these words (taken off, erased, undone): the note's attachment on
    /// exactly them goes too, unless another of its marks (not `except`) still covers them. The
    /// note's own anchor is never touched.
    func detachJoined(note noteUID: String, anchor: Anchor, except markUID: String, saving: Bool = true) throws {
        try requireHistoryNow()

        let book = anchor.book, chapter = anchor.chapter, resource = anchor.resource
        // Its own resource only (lane N2): a commentary's John 3 is book John, chapter 3 too.
        let still = liveMarks(#Predicate { $0.book == book && $0.chapter == chapter && $0.resource == resource })
            .contains { $0.uid != markUID && $0.noteUID == noteUID && Self.covers($0.anchor, anchor) }
        guard !still else { return }
        let uid = noteUID
        let rows = NoteAttachments.resolved(fetch(NoteAttachment.self, #Predicate { $0.noteUID == uid }))
        for row in rows where row.deletedAt == nil && row.anchor == anchor { try detach(row, saving: saving) }
    }

    /// Add to note (decision 1a, lane ni-editor): the Bible's highlights and ink lying wholly
    /// within these words, in no note yet, go into the note, and the note shows at their words.
    /// A mark in another note stays there. Returns how many went in. Nothing else files a mark.
    @discardableResult
    func fileMarks(within anchor: Anchor, into noteUID: String, in currentChapter: Library.Chapter? = nil) throws -> Int {
        try requireHistoryNow()

        guard anchor.resource == StudyBible.id, let note = note(noteUID), note.deletedAt == nil else { return 0 }
        let book = anchor.book, chapter = anchor.chapter
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        let marks = liveMarks(#Predicate { $0.book == book && $0.chapter == chapter && $0.resource == studyBibleID })
            .filter { mark in mark.noteUID == nil && Self.covers(anchor, mark.anchor) && (currentChapter.map { !UnanchoredMarks.isUnanchored(mark.anchor, in: $0) } ?? true) }
        let inks = inks(book: book, chapter: chapter).filter { mark in mark.noteUID == nil && Self.covers(anchor, mark.anchor) && (currentChapter.map { !UnanchoredMarks.isUnanchored(mark.anchor, in: $0, ink: true) } ?? true) }
        guard !marks.isEmpty || !inks.isEmpty else { return 0 }
        for mark in marks {
            try changeMark(mark) {
                $0.noteUID = noteUID
                $0.updatedAt = .now
            }
        }
        for ink in inks {
            ink.noteUID = noteUID
            ink.updatedAt = .now
        }
        for mark in marks { log("highlight.filed", mark.uid, noteUID) }
        for ink in inks { log("ink.filed", ink.uid, noteUID) }
        try context.save()
        for words in marks.map(\.anchor) + inks.map(\.anchor) { _ = try joinNote(noteUID, at: words) }
        return marks.count + inks.count
    }

    /// Every live mark that went into the note.
    func marks(ofNote noteUID: String) -> [Mark] {
        let uid: String? = noteUID
        return liveMarks(#Predicate { $0.noteUID == uid })
    }

    /// A saved note started from marks made with no note open: on the whole verses from the first
    /// mark's to the last's, titled `title` (the chapter's reference until renamed), its first
    /// words the marked words with their references (a note can't be empty, and these are what it
    /// was started from). Each mark goes into it and its words show it. Marks must be on `chapter`.
    @discardableResult
    func startNote(fromMarks marks: [Mark], in chapter: Library.Chapter, title: String, notebookUID: String? = nil) throws -> Note {
        try requireHistoryNow()

        let live = marks.filter { $0.isScripture(on: chapter) }.sorted { ($0.start, $0.startOffset) < ($1.start, $1.startOffset) }
        guard let first = live.first, let last = live.max(by: { $0.end < $1.end }) else {
            throw Problem.message("Highlight some words in this chapter first")
        }
        // A verse missing from the source between them can't be in a note's words: the note then
        // takes the first mark's verses, and every mark's words are attached to it as before.
        let span: Anchor
        if let whole = try? Self.anchor(in: chapter, start: first.start, end: last.end) { span = whole }
        else { span = try Self.anchor(in: chapter, start: first.start, end: first.end) }
        let body = live.map { NoteMentions.quoted($0.anchor) }.joined(separator: "\n\n")
        let note = try newNote(span, body: body, notebookUID: notebookUID, title: title)
        for mark in live where mark.noteUID == nil { try changeMark(mark) { $0.noteUID = note.uid } }
        try context.save()
        for mark in live where !mark.anchor.sameWords(span) { try joinNote(note.uid, at: mark.anchor) }
        return note
    }

    /// Names the note after the selected words and underlines them in blue as its title (a mark
    /// with the role "title" that goes into the note).
    @discardableResult
    func title(_ note: Note, from anchor: Anchor) throws -> Mark {
        try requireHistoryNow()

        let name = Self.titleFromWords(anchor.quote)
        guard !name.isEmpty else { throw Problem.message("Select the words to make the title") }
        try retitle(note, to: name)
        let mark = try highlight(anchor, color: "blue", style: "underline", additive: true, notebookUID: note.notebookUID,
                                 noteUID: note.uid, role: "title")
        try joinNote(note.uid, at: anchor)
        return mark
    }

    /// A new saved note on the selected words, named after them and underlined as its title
    /// (Title with no note open). Its first words are the words themselves with their reference.
    @discardableResult
    func newTitledNote(on anchor: Anchor, notebookUID: String? = nil) throws -> (note: Note, mark: Mark) {
        try requireHistoryNow()

        let name = Self.titleFromWords(anchor.quote)
        guard !name.isEmpty else { throw Problem.message("Select the words to make the title") }
        let note = try newNote(anchor, body: NoteMentions.quoted(anchor), notebookUID: notebookUID, title: name)
        let mark = try highlight(anchor, color: "blue", style: "underline", additive: true, notebookUID: notebookUID,
                                 noteUID: note.uid, role: "title")
        return (note, mark)
    }
}

extension Mark {
    /// On this chapter of the Bible (not a book's page).
    func isScripture(on chapter: Library.Chapter) -> Bool {
        resource == StudyBible.id && book == chapter.book && self.chapter == chapter.chapter
    }
}
