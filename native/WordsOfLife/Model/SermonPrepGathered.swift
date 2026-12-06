import Foundation

// Gathered (lane w1-writing): what he already has on a sermon preparation's passage, the one copy of
// these "what's on this passage" filters (integrator change 9). Notes and highlights only on the
// Bible (`resource == "NASB95"`): a commentary's John 3 page has book "John" and chapter 3 but is not
// the Bible's. Pure functions over rows already fetched; the page fetches once and paces the rest.

struct SermonPrepGatheredItem: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        case verse, note, highlight, clipping, sermonHeard, spurgeon
        var heading: String {
            switch self {
            case .verse: "The text (NASB95)"
            case .note: "Your notes"
            case .highlight: "Your highlights"
            case .clipping: "Clippings"
            case .sermonHeard: "Sermons I heard"
            case .spurgeon: "Spurgeon"
            }
        }
    }
    enum Open: Equatable {
        case note(String)
        case passage(PassageRef)
        case clipping(String)
        case sermonHeard(String)
        case spurgeon(Int, at: Int?)
    }
    var id: String
    var kind: Kind
    var title: String
    var words: String
    /// What Add to Manuscript puts in (nil: Open only).
    var insert: ManuscriptInsert?
    var open: Open
}

enum SermonPrepGathered {
    /// A passage's verse range as (chapter, verse) bounds; a whole chapter runs to verse 999.
    static func bounds(_ p: PassageRef) -> (start: (Int, Int), end: (Int, Int)) {
        let start = (p.chapter, p.verse ?? 1)
        let end: (Int, Int)
        if let last = p.endChapter { end = (last, p.endVerse ?? 999) }
        else if let v = p.verse { end = (p.chapter, max(v, p.endVerse ?? v)) }
        else { end = (p.chapter, 999) }
        return (start, end)
    }

    static func overlaps(book: String, _ a: (start: (Int, Int), end: (Int, Int)), _ p: PassageRef) -> Bool {
        guard book == p.book else { return false }
        let b = bounds(p)
        return a.start <= b.end && a.end >= b.start
    }

    /// The Bible's words this anchor holds lie in the passage (NASB95 only).
    static func overlaps(_ anchor: Anchor, _ p: PassageRef) -> Bool {
        guard anchor.resource == AppModel.studyBible, anchor.isScripture, !anchor.isNoPassage else { return false }
        let end = anchor.endChapter.map { ($0, anchor.endVerse ?? 999) } ?? (anchor.chapter, anchor.end)
        return overlaps(book: anchor.book, ((anchor.chapter, anchor.start), end), p)
    }

    static func overlaps(_ c: ClippingPassage, _ p: PassageRef) -> Bool {
        overlaps(book: c.book, ((c.chapter, c.start), (c.chapter, c.end)), p)
    }

    static func overlaps(_ q: PassageRef, _ p: PassageRef) -> Bool {
        let b = bounds(q)
        return overlaps(book: q.book, (b.start, b.end), p)
    }

    /// His live notes on the passage, oldest first, each with its words to add.
    @MainActor static func notes(_ notes: [Note], words: [String: String], passage: PassageRef, actions: StudyActions) -> [SermonPrepGatheredItem] {
        notes.filter { $0.deletedAt == nil && overlaps($0.anchor, passage) }
            .sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
            .compactMap { note in
                let body = ManuscriptFootnotes.noteWords(words[note.uid] ?? "")
                guard !body.isEmpty else { return nil }
                return SermonPrepGatheredItem(id: "note/" + note.uid, kind: .note, title: StudyActions.manuscriptNoteTitle(note),
                                              words: body, insert: actions.manuscriptInsert(note: note, words: body), open: .note(note.uid))
            }
    }

    /// His live highlights on the passage: their words, with the verse as the footnote.
    static func highlights(_ marks: [Mark], passage: PassageRef) -> [SermonPrepGatheredItem] {
        marks.filter { $0.removedAt == nil && overlaps($0.anchor, passage) && !$0.anchor.quote.isEmpty }
            .sorted { ($0.anchor.chapter, $0.anchor.start, $0.uid) < ($1.anchor.chapter, $1.anchor.start, $1.uid) }
            .map { mark in
                let a = mark.anchor
                return SermonPrepGatheredItem(id: "mark/" + mark.uid, kind: .highlight, title: a.reference, words: a.quote,
                                              insert: verseInsert(a), open: .passage(PassageRef(book: a.book, chapter: a.chapter, verse: a.start, endVerse: a.end == a.start ? nil : a.end)))
            }
    }

    /// A Bible anchor's words with their footnote ("Romans 8:28 (NASB95)").
    static func verseInsert(_ a: Anchor) -> ManuscriptInsert {
        var source = ClippingSource(resource: a.resource, title: a.resource, place: a.reference, anchor: a)
        source.related = ClippingPassage(book: a.book, chapter: a.chapter, start: a.start, end: a.end)
        return ManuscriptInsert(words: a.quote, footnote: ManuscriptFootnote(words: a.quote, source: source))
    }

    /// The passage's verses from the Library's NASB95, each to add with its footnote. Words come from
    /// the Library, never filled.
    @MainActor static func verses(_ passage: PassageRef, chapter: (String, Int) -> Library.Chapter?) -> [SermonPrepGatheredItem] {
        var out: [SermonPrepGatheredItem] = []
        for part in SundayPreparation.comingPassage(passage, chapter: chapter) {
            guard let page = chapter(passage.book, part.number) else { continue }
            for verse in part.verses ?? [] where !verse.missing {
                guard let a = try? StudyActions.anchor(in: page, start: verse.number, end: verse.number), !a.quote.isEmpty else { continue }
                out.append(SermonPrepGatheredItem(id: "verse/\(part.number):\(verse.number)", kind: .verse, title: a.reference, words: a.quote,
                                                  insert: verseInsert(a), open: .passage(PassageRef(book: passage.book, chapter: part.number, verse: verse.number))))
            }
        }
        return out
    }

    /// Clippings whose Bible anchor (NASB95) or related passage lies in the passage.
    static func clippings(_ cards: [Clipping], passage: PassageRef) -> [SermonPrepGatheredItem] {
        cards.filter { $0.deletedAt == nil }.compactMap { card in
            guard let source = card.source else { return nil }
            let byAnchor = source.kind == "anchor" && source.anchor.map { overlaps($0, passage) } == true
            let byRelated = source.related.map { overlaps($0, passage) } == true
            guard byAnchor || byRelated else { return nil }
            return SermonPrepGatheredItem(id: "clipping/" + card.uid, kind: .clipping, title: Clippings.sourceLine(source.attribution, place: source.place),
                                          words: card.excerpt,
                                          insert: ManuscriptInsert(words: card.excerpt, footnote: ManuscriptFootnote(words: card.excerpt, source: source, clippingUID: card.uid)),
                                          open: .clipping(card.uid))
        }
    }

    /// Sermons he heard on it: the main passage or a cited one still listed; none in Trash. Never a journal
    /// day (lane journal): a day he cited the passage in is his own page, not a sermon he heard.
    static func sermonsHeard(_ sermons: [SermonSession], passages: [SermonPassage], passage: PassageRef) -> [SermonPrepGatheredItem] {
        let cited = Set(passages.filter { $0.removedAt == nil && !$0.book.isEmpty && overlaps($0.passage, passage) }.map(\.sermonUID))
        return sermons.filter { s in
            guard s.deletedAt == nil, !s.isJournalDay else { return false }
            let main = s.passageBook.isEmpty ? false : overlaps(PassageRef(book: s.passageBook, chapter: s.passageChapter, verse: s.passageVerse,
                                                                         endChapter: s.passageEndChapter, endVerse: s.passageEndVerse), passage)
            return main || cited.contains(s.uid)
        }
        .sorted { ($0.heldOn ?? "", $0.uid) > ($1.heldOn ?? "", $1.uid) }
        .map { s in
            let title = s.title.isEmpty ? "Sermon" : s.title
            let detail = [s.speaker, s.heldOn ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return SermonPrepGatheredItem(id: "heard/" + s.uid, kind: .sermonHeard, title: title, words: detail, insert: nil, open: .sermonHeard(s.uid))
        }
    }

    /// Spurgeon's sermons preached on the passage and expositions taking it in (Open only: his words
    /// reach a manuscript as a clipping, the one quote path).
    static func spurgeon(_ found: Sermons.OnPassage?) -> [SermonPrepGatheredItem] {
        guard let found else { return [] }
        return (found.texts + found.expositions).prefix(12).map { card in
            SermonPrepGatheredItem(id: "spurgeon/\(card.id)/\(card.exposition ?? 0)", kind: .spurgeon, title: card.title,
                                   words: [card.label, card.on ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                                   insert: nil, open: .spurgeon(card.id, at: card.at))
        }
    }
}
