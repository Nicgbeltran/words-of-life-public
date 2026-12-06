import Foundation

/// The page's Earlier Versions… (lane margin-writing): what is written on a page and has an earlier
/// version, listed when he asks for it from the top bar (the row beside Read Fresh), never worked out
/// while he writes. Until this lane each place put a ↺ at its own corner by itself, under the pen, and
/// every stroke kept paid for the check that decided it (the author, 2026-12-05: "it would be at the top
/// bar for all the chapter and NOT something just there auto generated").
struct HistoryPagePlaces: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        /// The place's uid: a margin section's, a room's or a leaf's.
        var id: String
        var title: String
    }
    /// "James 2", or a book page's title.
    var heading: String
    var rows: [Row]

    /// A row's words. `unit`: "verse" on the Bible's page, "paragraph" on a book's.
    static func title(_ place: PageWritings.Place, side: PageWritings.Side, start: Int, end: Int, heading: String, unit: String, unplaced: Bool) -> String {
        let name = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = name.isEmpty ? "" : " · " + name
        switch place {
        case .margin:
            let margin = side == .left ? "Left margin" : "Right margin"
            if unplaced { return margin + named + " · its \(unit) changed" }
            return margin + " beside " + (start == end ? "\(unit) \(start)" : "\(unit)s \(start)–\(end)") + named
        case .room:
            return unplaced ? "Room" + named + " · its \(unit) changed" : "Room under \(unit) \(end)" + named
        }
    }

    static func leafTitle(after: Int, name: String, unit: String, unplaced: Bool) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = name.isEmpty ? "" : " · " + name
        return unplaced ? "Leaf" + named + " · its \(unit) changed" : "Leaf after \(unit) \(after)" + named
    }
}

extension AppModel {
    /// Whether the Bible's row is live (Reader options, the iPhone's chapter menu): its page as it is
    /// now. In Read Fresh and on a past date no corner showed either.
    var pageVersionsOffered: Bool { historyIsNow && chapter != nil }
    /// The View menu's, for the page in front: a book's once it has loaded (a book's page has no
    /// dates, so it stays live whatever the Bible's page is showing), else the Bible's.
    var frontPageVersionsOffered: Bool { currentBook.map { $0.page != nil } ?? pageVersionsOffered }

    /// Opens the list for the Bible's chapter, or for a book session's page. What is written and not
    /// yet kept is kept first, as the corner's tap did.
    func openPageVersions(book session: BookSession? = nil) {
        prepareHistoryTransition { [weak self] in
            guard let self, session != nil || self.historyIsNow else { return }
            guard let places = session.map({ self.pagePlacesWithEarlier(on: $0) }) ?? self.pagePlacesWithEarlier() else { return }
            self.historyPlaces = places
            self.historyTarget = .init(kind: "page", item: places.heading)
        }
    }

    /// The Bible chapter's places with an earlier version, in page order. An emptied section is
    /// listed too (the page doesn't show it; its earlier writing is still his to bring back).
    func pagePlacesWithEarlier() -> HistoryPagePlaces? {
        guard let chapter else { return nil }
        let writings = actions.pageWritings(book: chapter.book, chapter: chapter.chapter)
        let leaves = pageLeaves(book: chapter.book, chapter: chapter.chapter)
        return places(heading: "\(chapter.book) \(chapter.chapter)", unit: "verse", writings: writings, leaves: leaves,
                      placed: { ($0.start, $0.end, false) }, leafAt: { (self.actions.sermonLeafAnchor($0).start, false) })
    }

    /// A book page's, each placed at its paragraph as the page reads now (`bookWritingBlocks`' rule).
    func pagePlacesWithEarlier(on session: BookSession) -> HistoryPagePlaces? {
        guard let page = session.page, !page.paragraphs.isEmpty else { return nil }
        let resource = page.id.book.resource, last = page.paragraphs.count
        let writings = actions.pageWritings(resource: resource, book: page.id.key, chapter: page.id.number)
        let leaves = pageLeaves(resource: resource, book: page.id.key, chapter: page.id.number)
        let title = page.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = title.isEmpty || title == page.bookTitle ? page.bookTitle : page.bookTitle + " · " + title
        return places(heading: heading, unit: "paragraph", writings: writings, leaves: leaves,
                      placed: { w in
                          let at = w.kind == .room ? w.end : w.start
                          guard let found = w.anchor.flatMap({ Reading.paragraph(at, anchoredAt: $0, in: page) }) else { return (last, last, true) }
                          let start = min(last, max(1, w.start + found - at))
                          return (start, min(last, max(start, w.end + found - at)), false)
                      },
                      leafAt: { leaf in
                          let anchor = WritingAnchor(resource: leaf.resource, sourceHash: leaf.sourceHash, quote: leaf.quote,
                                                     contextBefore: leaf.contextBefore, contextAfter: leaf.contextAfter)
                          guard let found = Reading.paragraph(leaf.afterVerse, anchoredAt: anchor, in: page) else { return (last, true) }
                          return (found, false)
                      })
    }

    /// The page's leaves as `leafBlocks` shows them: a note's leaf once its handwriting has moved into it.
    private func pageLeaves(resource: String = StudyBible.id, book: String, chapter: Int) -> [WritingLeaf] {
        actions.leaves(resource: resource, book: book, chapter: chapter).filter { leaf in
            guard let note = leaf.noteUID.flatMap(actions.note) else { return true }
            return actions.noteHandwritingMoved(note)
        }
    }

    private func places(heading: String, unit: String, writings: [PageWriting], leaves: [WritingLeaf],
                        placed: (PageWriting) -> (start: Int, end: Int, unplaced: Bool),
                        leafAt: (WritingLeaf) -> (after: Int, unplaced: Bool)) -> HistoryPagePlaces {
        let earlier = actions.historyPlacesWithEarlier(Set(writings.map(\.uid) + leaves.map(\.uid)))
        // Page order: by where it stands, a margin section before the room under the same verse, a
        // leaf (after the verse) last.
        var rows: [(at: Int, rank: Int, order: Double, row: HistoryPagePlaces.Row)] = []
        for w in writings where earlier.contains(w.uid) {
            let p = placed(w)
            rows.append((w.kind == .room ? p.end : p.start, w.kind == .room ? 1 : 0, w.order,
                         .init(id: w.uid, title: HistoryPagePlaces.title(w.kind, side: w.margin, start: p.start, end: p.end, heading: w.title,
                                                                        unit: unit, unplaced: p.unplaced))))
        }
        for leaf in leaves where earlier.contains(leaf.uid) {
            let p = leafAt(leaf)
            let name = leaf.sessionUID.flatMap(actions.sermon)?.displayTitle ?? leaf.title
            rows.append((p.after, 2, leaf.order, .init(id: leaf.uid, title: HistoryPagePlaces.leafTitle(after: p.after, name: name, unit: unit, unplaced: p.unplaced))))
        }
        rows.sort { ($0.at, $0.rank, $0.order, $0.row.id) < ($1.at, $1.rank, $1.order, $1.row.id) }
        return HistoryPagePlaces(heading: heading, rows: rows.map(\.row))
    }
}
