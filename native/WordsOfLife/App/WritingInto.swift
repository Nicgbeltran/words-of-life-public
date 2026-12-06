import Foundation
import SwiftData

/// The note's verse range on one chapter, for the bracket in the text's right gutter
/// (Views/NoteBracketLayer.swift).
struct NoteBracket: Equatable {
    var start: Int
    var end: Int
    var title: String
    /// What it shows: the layer draws it again when this changes.
    var key: String { "\(start)-\(end)#\(title)" }
}

// N4 retires Writing into as a destination and a kept setting. These helpers retain explicit
// Add to note, Title from these words and the open editor's bracket. New marks/margin writing
// have no note destination; a saved note is chosen only by an explicit action.

extension AppModel {
    // MARK: The shared contract (other lanes call these)

    /// The note new marks go into: none (decision 1a). Add to note files them on purpose. Kept by
    /// name for the callers other lanes have.
    var noteForNewMarks: String? { nil }

    /// The live note this window is writing into: the bar, the bracket, Title, the note's page.
    var liveTarget: String? {
        guard let uid = editing?.noteUID, let note = actions.note(uid), note.deletedAt == nil else { return nil }
        return uid
    }
    var noteForNewWriting: String? { nil }

    /// Whether the note shows on this chapter of the Bible: its own verses, an attachment, a mark
    /// or ink of it, its margin or room writing, or for a sermon's page one of the sermon's passages.
    func showsOn(_ note: Note, book: String, chapter: Int) -> Bool {
        if note.anchor.overlaps(resource: StudyBible.id, book: book, chapter: chapter) { return true }
        if attachments(of: note.uid).contains(where: { $0.overlaps(resource: StudyBible.id, book: book, chapter: chapter) }) { return true }
        if actions.marks(ofNote: note.uid).contains(where: { $0.resource == StudyBible.id && $0.book == book && $0.chapter == chapter }) { return true }
        if actions.inks(book: book, chapter: chapter).contains(where: { $0.noteUID == note.uid }) { return true }
        if actions.fetch(PageWriting.self).filter { $0.noteUID == note.uid && $0.resource == StudyBible.id && $0.removedAt == nil }.contains(where: { $0.book == book && $0.chapter == chapter }) { return true }
        if let sermonUID = SermonRecord.sermonUID(of: note.resource), let sermon = actions.sermon(sermonUID) {
            let passages = actions.passages(of: sermon).map(\.passage) + (sermon.mainPassage.map { [$0] } ?? [])
            return passages.contains { $0.book == book && $0.chapter <= chapter && chapter <= ($0.endChapter ?? $0.chapter) }
        }
        return false
    }

    /// Takes these words into the note being written into (a NoteAttachment through
    /// StudyActions.attach), unless the note already shows at those exact words.
    func markJoinedNote(_ anchor: Anchor) {
        markJoinedNote(anchor, into: noteForNewMarks)
    }

    /// The same for a mark kept for a note named when it was drawn (`InkPlace`: ink handed over
    /// after the page turned), not the note new marks go into now.
    func markJoinedNote(_ anchor: Anchor, into uid: String?) {
        guard let uid else { return }
        do {
            if try actions.joinNote(uid, at: anchor) { changed() }
        } catch { report(error) }
    }

    // MARK: Which note

    /// The note being written into, if it's live.
    var writingIntoNote: Note? {
        _ = revision
        return liveTarget.flatMap { actions.note($0) }
    }

    // Compatibility entry points for pending legacy editor callbacks; no target or preferences.
    func writeInto(_ uid: String?) {}
    func stopWritingInto() {}
    func keepWritingInto() {}
    func restoreWritingInto() {}
    func editorOpenedNote(from old: Editing?) {}
    func readerMovedForWritingInto() {}
    func saveNoteEndingTarget() { save() }

    // MARK: Add to note

    /// Add to note's other half (decision 1a): the highlights and ink lying within the words go into
    /// the note too, once its words are kept (not into a draft or a note with versions waiting).
    /// Returns how many went in, for the message.
    @discardableResult
    func fileMarksForAddToNote(_ anchor: Anchor) -> Int {
        guard let e = editing, let uid = e.noteUID, e.draftUID == nil, e.otherHeads.isEmpty, !e.isUnsaved else { return 0 }
        do {
            let filed = try actions.fileMarks(within: anchor, into: uid, in: unanchoredChapter)
            if filed > 0 {
                looseMarkUIDs.subtract(actions.marks(ofNote: uid).map(\.uid))
                changed()
            }
            return filed
        } catch {
            report(error)
            return 0
        }
    }

    /// "and 2 marks" after Add to note's reference, when marks (highlights or ink) went in with the words.
    static func filedPhrase(_ count: Int) -> String {
        count == 0 ? "" : count == 1 ? " and 1 mark" : " and \(count) marks"
    }

    /// Add to note with no note in the editor but one written into (its page open from the bar, or
    /// restored at launch): that note opens in the editor, so Add to note goes into the note the bar
    /// names (lane ni-editor's review).
    func openNoteWrittenIntoForAddToNote() {
        guard editing == nil, let note = writingIntoNote else { return }
        open(note)
    }

    // MARK: Marks

    /// After AppModel.highlight: a new mark made while writing into a note went into it (its
    /// words join the note); one made with no note open is one of this window's loose marks.
    func highlightMade(_ mark: Mark, new: Bool) {
        guard new else { return }
        if mark.noteUID != nil {
            markJoinedNote(mark.anchor)
        } else if mark.resource == StudyBible.id {
            looseMarkUIDs.insert(mark.uid)
        }
    }

    /// This window's marks on the chapter made this session with no note open, still there and
    /// still in no note.
    var looseMarks: [Mark] {
        guard !looseMarkUIDs.isEmpty else { return [] }
        let ids = looseMarkUIDs
        return marksInChapter().filter { ids.contains($0.uid) && $0.noteUID == nil }
            .sorted { ($0.start, $0.startOffset) < ($1.start, $1.startOffset) }
    }

    /// Start a note from these marks: a saved note on the verses they span, titled with the
    /// chapter's reference until renamed, which they go into; it opens and is written into.
    func startNoteFromLooseMarks() {
        let marks = looseMarks
        guard let chapter, !marks.isEmpty, canReplaceEditor() else { return }
        do {
            let note = try actions.startNote(fromMarks: marks, in: chapter, title: "\(chapter.book) \(chapter.chapter)",
                                             notebookUID: filingNotebookUID)
            looseMarkUIDs.subtract(marks.map(\.uid))
            message = marks.count == 1 ? "Started a note from 1 mark" : "Started a note from \(marks.count) marks"
            changed()
            open(note)
        } catch { report(error) }
    }

    // MARK: Title from words

    /// Selection › Title: the note being written into is named after the selected words, which
    /// get a blue underline as its title; with none, a new note starts with that title on them.
    func titleFromSelection() {
        guard let anchor = selectedAnchor() else { return }
        do {
            if let uid = liveTarget, let note = actions.note(uid) {
                try actions.title(note, from: anchor)
                // The open editor shows the new name (a title being typed there is left alone).
                if var e = editing, e.noteUID == uid, !e.titleChanged {
                    e.title = note.title
                    e.savedTitle = note.title
                    editing = e
                }
                message = "Named the note “\(note.title)”"
                changed()
            } else {
                guard canReplaceEditor() else { return }
                let made = try actions.newTitledNote(on: anchor, notebookUID: filingNotebookUID)
                message = "Started “\(made.note.title)”"
                changed()
                open(made.note)
            }
        } catch { report(error) }
    }

    // MARK: What the strip and the bracket show

    /// How many verses went into the note: its live attachments and its marks, each verse once.
    func versesIn(_ note: Note) -> Int {
        _ = revision
        var verses = Set<String>()
        for row in attachments(of: note.uid) {
            for number in row.chapter...max(row.chapter, row.endChapter ?? row.chapter) {
                let part: Anchor
                if row.endChapter != nil {
                    guard let source = library.chapter(row.book, number), let projected = row.anchor.projected(in: source) else { continue }
                    part = projected
                } else { part = row.anchor }
                for v in part.start...max(part.start, part.end) { verses.insert("\(part.resource)|\(part.book)|\(part.chapter)|\(v)") }
            }
        }
        for mark in actions.marks(ofNote: note.uid) {
            for v in mark.start...max(mark.start, mark.end) { verses.insert("\(mark.resource)|\(mark.book)|\(mark.chapter)|\(v)") }
        }
        return verses.count
    }

    /// The live notes on this chapter (their own verses, or attached here), but the one written into.
    func otherNotesOnChapter() -> [Note] {
        let own = notesInChapter()
        let attached = attachedNotes(book: location.book, chapter: location.chapter).map(\.note)
        var seen = Set<String>(), notes: [Note] = []
        for note in own + attached where note.uid != writingInto && note.deletedAt == nil && seen.insert(note.uid).inserted { notes.append(note) }
        return notes
    }

    /// The note's verses on the chapter in the reader: its own, its attachments' and its marks'.
    var noteBracket: NoteBracket? {
        guard let note = writingIntoNote, let chapter else { return nil }
        let book = chapter.book
        var ranges: [(Int, Int)] = []
        if note.resource == StudyBible.id, let part = note.anchor.projected(in: chapter) { ranges.append((part.start, part.end)) }
        for row in attachments(of: note.uid) where row.resource == StudyBible.id && row.book == book {
            if let part = row.anchor.projected(in: chapter) { ranges.append((part.start, part.end)) }
        }
        for mark in actions.marks(ofNote: note.uid) where mark.isScripture(on: chapter) { ranges.append((mark.start, mark.end)) }
        guard let start = ranges.map(\.0).min(), let end = ranges.map(\.1).max() else { return nil }
        return NoteBracket(start: start, end: end, title: Self.stripTitle(note))
    }

    /// A note's name for the strip: its title, else its passage.
    static func stripTitle(_ note: Note) -> String {
        note.title.isEmpty ? note.anchor.reference : note.title
    }
}
