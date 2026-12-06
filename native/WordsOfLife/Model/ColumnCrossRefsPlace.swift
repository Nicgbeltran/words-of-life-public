import Foundation

// A verse's cross references in the commentary tab (lane Cross refs in the column; docs/lanes/
// xrefs-in-column.md; the band is Views/ColumnCrossRefs.swift): where they are on each device, the
// doorway the selection bar, the words' menu and a study method use, and the verses the band is on.

extension AppModel {
    /// The band open or folded, kept on this device (with the windows' other view settings).
    static let crossRefsOpenKey = "columnCrossRefs.open"

    /// Whether a verse's cross references are in the commentary tab's band (the Mac and the iPad,
    /// wherever the column's things are tabs) rather than Notes › Cross refs (the iPhone).
    static var crossRefsInColumn: Bool { columnsAreTabs }

    /// A column tab that has the band: a commentary's (a library commentary, Spurgeon's, the
    /// vault's) or Every work; not his handwriting, an outline, a book, or Your works verse by verse.
    static func hasCrossRefsBand(_ id: String) -> Bool {
        guard besideHasLink(id), BesideTabs.book(id) == nil else { return false }
        return id != VerseByVerse.columnID
    }

    /// The selected verses' cross references, from the selection bar's Cross refs, the words' menu
    /// and a study method's Read alongside: on the Mac and the iPad the commentary tab's band, open,
    /// the commentary tab brought forward in its tile (moved to the tile beside the Bible if its own
    /// is folded for room), or opened in the tile beside the Bible (decision 130's rule, so a third
    /// tile never folds the window's tiles; Notes stays in that tile, behind), else as ⌥⌘C opens it;
    /// on the iPhone Notes › Cross refs, as before.
    func showCrossReferences() {
        TimingLog.action("cross refs.open")
        guard Self.crossRefsInColumn else {
            notesJump = "study-crossrefs"
            column = .detail
            return
        }
        Self.viewDefaults.set(true, forKey: Self.crossRefsOpenKey)
        let ids = columnTabIDs.filter(Self.hasCrossRefsBand)
        let beside = passageTile, active = tiles.active
        // One in front of a tile first, else any open, else the usual commentary opened.
        if let id = ids.first(where: { tiles.fronts.contains(TabPage.column($0).id) }) ?? ids.first {
            let page = TabPage.column(id).id
            if let beside, tiles.shown(in: tilesRoom).tile(holding: page) == nil { tiles.move(page, to: beside) }
            revealColumnTab(id)
        } else if let beside {
            openColumnTab(Self.usualCommentary, in: beside)
            revealColumnTab(Self.usualCommentary)
        } else {
            openBesideTab(Self.usualCommentary)
        }
        // The Bible's tile keeps the keys (opening a tab in another tile makes that one active).
        if tiles.active != active, tiles.tiles.contains(where: { $0.id == active }) {
            tiles.activate(active)
            saveTabs()
        }
        if let start = selection?.start { readingVerse = start }
    }

    /// The verses a column tab's band is on: those selected, else (linked) the verse being read, else
    /// none (an unlinked tab with nothing selected shows no band).
    func crossRefsPlace(linked: Bool) -> VersePlace? {
        guard chapter != nil else { return nil }
        let book = location.book, chapter = location.chapter
        if let s = selection { return VersePlace(book: book, chapter: chapter, start: min(s.start, s.end), end: max(s.start, s.end)) }
        guard linked else { return nil }
        let verse = readingVerse ?? 1
        return VersePlace(book: book, chapter: chapter, start: verse, end: verse)
    }
}
