import Foundation

/// The model's side of the study aids from the newcomer walkthrough (docs/newcomer-walkthrough.md,
/// ideas 36–44): commentary choices with their coverage, quotations into a note, handwriting read
/// beside the text.
extension AppModel {
    /// Every source the column beside the text can show on a chapter (the library's commentaries,
    /// Spurgeon's, your vault's), with what each has on the verses `start`–`end` when given.
    func columnChoices(book: String, chapter: Int, start: Int?, end: Int?) -> [SourceChoice] {
        var choices = openLibrary.sourceChoices(book: book, chapter: chapter, start: start, end: end)
        for s in sermons.columnSources(book: book, chapter: chapter) {
            let entries = s.count > 0 ? sermons.chapterColumn(book: book, chapter: chapter, source: s.id)?.entries ?? [] : []
            choices.append(.column(s, entries: entries, group: "Spurgeon", order: Int.max - 1, start: start, end: end))
        }
        for s in vault.columnSources(book: book, chapter: chapter) {
            let entries = s.count > 0 ? vault.chapterColumn(book: book, chapter: chapter, source: s.id)?.entries ?? [] : []
            choices.append(.column(s, entries: entries, group: "Your Obsidian vault", order: Int.max, start: start, end: end))
        }
        return choices
    }

    // MARK: Quotations with their source (idea 42)

    /// Puts a quotation at the end of the open note and saves it, as Add to note does with a
    /// passage (unless saving would decide more: a draft from Claude, versions to choose between);
    /// with no note open, starts one on `passage` (verses of the chapter showing) with it.
    @discardableResult
    func addQuotation(_ q: Quotation, newNoteOn passage: Daily.Passage? = nil) -> Bool {
        guard historyReturnToNow() else { return false }
        // A handwritten note takes it on its page, as Add to note puts a verse (decision 82).
        if editing != nil, addToHandwrittenPage(q.text) { return true }
        if var e = editing {
            e.body = Quotation.appending(q, to: e.body)
            editing = e
            if e.draftUID == nil, e.otherHeads.isEmpty { save() }
            let kept = editing.map { $0.body == $0.original } ?? false
            message = kept ? "Quoted \(q.work) in the note" : "Quoted \(q.work). Save the note to keep it."
            return true
        }
        guard let p = passage, let chapter, p.book == chapter.book, p.chapter == chapter.chapter,
              let anchor = try? StudyActions.anchor(in: chapter, start: p.start, end: p.end), newNote(on: anchor),
              var e = editing else { return false }
        e.body = q.text
        editing = e
        save()
        message = "A new note on \(anchor.reference), quoting \(q.work)"
        return true
    }

    // MARK: Handwriting read beside the text (idea 43)

    /// A note's nth drawing in the column beside the text, read large. The columns that were there
    /// (and whether the column was open) come back when it closes.
    func readHandwriting(note uid: String, index: Int = 0) {
        let id = HandwritingColumn.id(note: uid, index: index)
        // The Mac and the iPad: its tab, in the handwriting's tab if one is open (lane Every tab, E3).
        if Self.columnsAreTabs {
            showPersonalTab(id, kind: { HandwritingColumn.parse($0) != nil })
            return
        }
        if !besideColumns.contains(where: OutlineColumn.isPersonal) {  // an outline beside it too (SermonOutlines.swift)
            // In the model's own preferences, as an outline's are (SermonOutlines.swift): a debug copy's stay its own.
            defaults.set(besideColumns, forKey: "besideBeforeHandwriting")
            defaults.set(besideOpen, forKey: "besideOpenBeforeHandwriting")
        }
        besideColumns = [id]
        besideOpen = true
    }

    /// A sermon page's handwriting read large beside the text (idea 43), the
    /// sermon's page (SermonPage.swift) staying open in the notes column. A note with no drawing opens as before.
    func readHandwriting(_ note: Note, drawing uid: String? = nil) {
        let drawings = notePages(note).map(\.0)
        guard !drawings.isEmpty else { open(note); return }
        let page = uid.map { actions.leafDrawingRoot(note.uid, drawing: $0) ?? $0 }
        readHandwriting(note: note.uid, index: page.flatMap { drawings.firstIndex(of: $0) } ?? 0)
    }

    func closeHandwriting() {
        if Self.columnsAreTabs {
            for id in columnTabIDs where HandwritingColumn.parse(id) != nil { closeColumnTab(id) }
            return
        }
        let before = (defaults.stringArray(forKey: "besideBeforeHandwriting") ?? [])
            .filter { !OutlineColumn.isPersonal($0) }
        // Its tab goes; the columns before it come back to the front (the other tabs stay open).
        besideTabs.close(where: { HandwritingColumn.parse($0) != nil })
        besideColumns = before.isEmpty ? [UserDefaults.standard.string(forKey: "nativeCommentary") ?? "matthew-henry"] : before
        besideOpen = defaults.object(forKey: "besideOpenBeforeHandwriting") as? Bool ?? false
        defaults.removeObject(forKey: "besideBeforeHandwriting")
        defaults.removeObject(forKey: "besideOpenBeforeHandwriting")
    }

    /// The handwriting read beside the text now, if any: its note and drawing.
    var handwritingBeside: (note: String, index: Int)? {
        if Self.columnsAreTabs { return columnTabIDs.lazy.compactMap(HandwritingColumn.parse).first }
        guard besideOpen else { return nil }
        return besideColumns.lazy.compactMap(HandwritingColumn.parse).first
    }
}
