import CoreGraphics
import Foundation

// The column beside the text as tabs (lane Every tab, E3; docs/lanes/every-tab.md). On the Mac and
// the iPad what the column held is a tab of its own in the window's tiles (decision 118): a
// commentary's column (a library commentary, Spurgeon's, the vault's), Every work on the verse, his
// handwriting, a sermon's outline (`TabPage.column`), and the word tapped in the Bible
// (`TabPage.word`). A commentary and Every work follow the Bible (linked), as the column's did; they
// open at the Bible's right, or below it on the iPad held upright (decision 118's 0.91.1 rule), in
// one tile together, a second shown side by side in a tile of its own (Compare). The iPhone keeps
// the column below the text (choice 6 of the pitch).
//
// The column's callers say what they always said (`besideOpen = true`, `besideColumns = [...]`,
// `openBesideTab`, `besideTabs.close(...)`): on the Mac and the iPad `besideTabs` is read from the
// tiles and setting it puts the tabs there, so ops, layouts and Claude's `beside` op reach the tabs.

extension AppModel {
    /// The column's things are tabs in the tiles: the Mac and the iPad.
    static var columnsAreTabs: Bool { !Device.isPhone }

    /// Where the column's things stand on the Mac and the iPad, read from the tiles: every column tab
    /// in the tiles' order, those in front of a tile showing (the first two), the one in the active
    /// tile with the focus. The iPhone's column as kept.
    var besideTabs: BesideTabs {
        get {
            guard Self.columnsAreTabs else { return columnTabs }
            let ids = columnTabIDs
            let fronts = Array(tiles.tiles.compactMap { $0.front.flatMap(Self.columnID) }.prefix(2))
            let focus = tiles.activeFront.flatMap(Self.columnID).flatMap { fronts.firstIndex(of: $0) } ?? 0
            return BesideTabs(tabs: ids.map { .init(id: $0, linked: !unlinkedColumns.contains($0)) }, shown: fronts, active: focus)
        }
        set {
            guard Self.columnsAreTabs else { columnTabs = newValue; return }
            placeColumns(newValue)
        }
    }

    /// Whether the column shows: on the Mac and the iPad, whether a commentary's or Every work's tab
    /// is open (⌥⌘C and the head's Commentary say so; his handwriting or an outline open alone isn't
    /// "the commentary", the integrator's review). Put away, those tabs close and what they were
    /// comes back the next time; handwriting and outlines stay.
    var besideOpen: Bool {
        get { Self.columnsAreTabs ? columnTabIDs.contains(where: Self.besideHasLink) : columnOpen }
        set {
            guard Self.columnsAreTabs else { columnOpen = newValue; return }
            let open = besideTabs
            if newValue {
                guard !open.ids.contains(where: Self.besideHasLink) else { return }
                var back = columnTabs
                back.close(where: { BesideTabs.book($0) != nil || !Self.besideHasLink($0) })
                if back.isEmpty { back = BesideTabs(tabs: [.init(id: Self.usualCommentary)], shown: [Self.usualCommentary]) }
                // Beside what's open (his handwriting, an outline), never in its place.
                let stood = tiles, kept = columnRoom
                placeColumns(BesideTabs(tabs: open.tabs + back.tabs, shown: back.shown, active: back.active))
                columnRoom = kept
                takeBackColumnRoom(from: stood)
            } else {
                let commentaries = open.ids.filter(Self.besideHasLink)
                guard !commentaries.isEmpty else { return }
                columnTabs = BesideTabs(tabs: open.tabs.filter { commentaries.contains($0.id) },
                                        shown: open.shown.filter { commentaries.contains($0) })
                // Their tile's size is kept for when they come back, where the tile is theirs alone.
                let pages = commentaries.map { TabPage.column($0).id }
                let holders = tiles.tiles.filter { $0.tabs.contains(where: pages.contains) }
                columnRoom = holders.count == 1 && holders[0].tabs.allSatisfy(pages.contains) ? tiles.roomKept(leaving: holders[0].id) : nil
                for page in pages { tiles.close(page) }
                saveTabs()
            }
        }
    }

    /// The commentary's tile back at the size it was put away at, its neighbours at theirs (lane
    /// old-findings: ⌥⌘C off and on halved the Bible, losing where the line between them was
    /// dragged). Only when the tiles stood (`stood`: before it came back) as it left them, the same
    /// tiles and no line dragged since, and its one new tile stands where the old one did; otherwise
    /// it shares the Bible's room, as before. Fitted, since the window may be smaller now.
    private func takeBackColumnRoom(from stood: Tiles) {
        guard let kept = columnRoom else { return }
        columnRoom = nil
        let made = tiles.tiles.filter { tile in !stood.tiles.contains { $0.id == tile.id } }
        if made.count == 1, stood.stands(asLeftBy: kept), tiles.takeBack(kept, for: made[0].id),
           tilesRoom.width > 0, tilesRoom.height > 0 {
            tiles.fit(in: tilesRoom)
        }
        saveTabs()
    }

    /// The column ids open as tabs, in the tiles' order.
    var columnTabIDs: [String] { tiles.allTabs.compactMap(Self.columnID) }

    /// A tab's column id, if it's one of the column's tabs.
    static func columnID(_ tab: String) -> String? {
        guard tab.hasPrefix(TabPage.prefix), case .column(let id)? = TabPage(id: tab) else { return nil }
        return id
    }

    /// A linked commentary or Every work in front of a tile: the Bible's reading is followed for it.
    var linkedColumnShowing: Bool {
        tiles.fronts.contains { tab in
            guard let id = Self.columnID(tab) else { return false }
            return Self.besideHasLink(id) && !unlinkedColumns.contains(id)
        }
    }

    /// The tile the column's tabs are in (the first holding one).
    private var columnTile: String? {
        tiles.tiles.first { $0.tabs.contains { Self.columnID($0) != nil } }?.id
    }

    /// The tile the Bible is in.
    private var bibleTile: String? {
        tiles.allTabs.first(where: Tiles.Tab.isBible).flatMap { tiles.tile(holding: $0)?.id }
    }

    /// A new tile for the column's tabs goes below the Bible on the iPad held upright, else at its right.
    var columnEdge: Tiles.Edge {
        #if os(iOS)
        return tilesUpright ? .bottom : .right
        #else
        return .right
        #endif
    }

    /// Puts the column's tabs as `wanted` says: those not wanted close, new ones open (in the column's
    /// tile, or a new tile at the Bible's right or below it), two showing stand side by side, each in
    /// front of its tile, and the links are kept. The active tile stays active (the Bible keeps the
    /// keys), as the column never took them. A book goes to a tile of its own (decision 118).
    func placeColumns(_ wanted: BesideTabs) {
        let open = besideTabs
        let active = tiles.active
        for id in open.ids where !wanted.contains(id) {
            tiles.close(TabPage.column(id).id)
            besideBooks[id] = nil
        }
        for tab in wanted.tabs where !open.contains(tab.id) {
            if let book = BesideTabs.book(tab.id) {
                openColumnBook(book, linked: tab.linked)
                continue
            }
            let page = TabPage.column(tab.id).id
            // A size kept from ⌥⌘C is for the commentary coming back by ⌥⌘C alone (its setter puts
            // it back after this): opened another way, the tiles have moved on.
            columnRoom = nil
            if let tile = columnTile {
                tiles.open(page, in: tile, front: wanted.shown.contains(tab.id))
            } else {
                _ = tiles.openInNewTile(page, beside: bibleTile ?? tiles.readingTile, edge: columnEdge)
            }
        }
        // Two showing: the second in a tile of its own at the first's right (Compare).
        if wanted.shown.count == 2 {
            let first = TabPage.column(wanted.shown[0]).id, second = TabPage.column(wanted.shown[1]).id
            if let a = tiles.tile(holding: first), let b = tiles.tile(holding: second), a.id == b.id {
                _ = tiles.split(second, beside: a.id, edge: .right)
            }
        }
        // Brought to the front only when what shows changed: a link changed on a tab behind the Bible
        // leaves the Bible in front (Codex, E3 round 1).
        if wanted.shown != open.shown {
            for id in wanted.shown where tiles.contains(TabPage.column(id).id) { tiles.select(TabPage.column(id).id) }
        }
        unlinkedColumns = Set(wanted.tabs.filter { !$0.linked }.map(\.id))
        if tiles.tiles.contains(where: { $0.id == active }) { tiles.activate(active) }
        column = .content
        saveTabs()
    }

    /// The strip's + menu: a column tab into that tile (moved there if it's open elsewhere); the
    /// Bible's own tile has it at its right instead, as ⌥⌘C does.
    func openColumnTab(_ id: String, in tile: String) {
        guard tile != bibleTile else { openBesideTab(id); return }
        let page = TabPage.column(id).id
        if tiles.contains(page) { tiles.move(page, to: tile) } else { tiles.open(page, in: tile) }
        saveTabs()
    }

    /// A column tab brought to the front of its tile, the active tile staying active.
    func revealColumnTab(_ id: String) {
        let page = TabPage.column(id).id
        guard tiles.contains(page) else { return }
        let active = tiles.active
        tiles.select(page)
        if tiles.tiles.contains(where: { $0.id == active }) { tiles.activate(active) }
        saveTabs()
    }

    /// A book from a column (a layout's, an older window's): a tile at the Bible's right, opened at
    /// its own place (never turned to the Bible's passage on the way) with the column's link.
    func openColumnBook(_ book: Reading.BookID, linked: Bool) {
        let old = besideBooks["book:" + book.resource]
        let place = readingPlace(book)
        let page = old?.pageID ?? place.map { Reading.PageID(book: book, key: $0.key, number: $0.number) } ?? shelf.firstPage(book)
        openBook(book, page: page, paragraph: old?.topParagraph ?? place?.paragraph, placement: .beside)
        // Its link on or off as the column had it; on keeps a Follows the Bible chosen (lane BOOK).
        if let session = self.session(tab: book.resource), session.linked != linked { session.linked = linked }
    }

    /// Another source in a column tab's place (its chooser): the same tab, link and place kept.
    func replaceColumnTab(_ old: String, with new: String) {
        guard old != new else { return }
        let linked = !unlinkedColumns.contains(old)
        let active = tiles.active
        tiles.replace(TabPage.column(old).id, with: TabPage.column(new).id)
        if tiles.tiles.contains(where: { $0.id == active }) { tiles.activate(active) }
        unlinkedColumns.remove(old)
        if !linked { unlinkedColumns.insert(new) }
        saveTabs()
    }

    /// A column tab's ×: its tab goes (his handwriting's or an outline's "what was before" with it).
    func closeColumnTab(_ id: String) {
        tiles.close(TabPage.column(id).id)
        besideBooks[id] = nil
        unlinkedColumns.remove(id)
        if OutlineColumn.isPersonal(id) { forgetPersonalColumn() }
        saveTabs()
    }

    /// His handwriting or a sermon's outline as a tab: in place of the one of its kind open (one
    /// at a time, as the column showed it), else beside the commentaries; in front of its tile.
    func showPersonalTab(_ id: String, kind: (String) -> Bool) {
        if let open = columnTabIDs.first(where: kind), open != id { replaceColumnTab(open, with: id) }
        var column = besideTabs
        column.open(id, linked: false)
        placeColumns(column)
    }

    /// The iPad turned: the column's tiles follow, as the column did (below the Bible held upright,
    /// at its right turned back).
    /// Beside the iPad's drawing box the tiles' room is upright too: the commentary goes below the
    /// Bible there (as the column did in the reader beside the box, and his "upright tab, bottom-left
    /// tab and one large right tab"), and back at its right when the box closes (lane S1).
    /// And turned back, they stand exactly as he had them (each size, each tile, a tab opened, closed
    /// or moved meanwhile in the tile it's in now), unless a tile was made or closed meanwhile: then
    /// the move back builds new tiles of an even size.
    /// Turned back with nothing the turn moved, nothing moves: a commentary he put below the Bible
    /// in landscape stays there (lane turn-keeps-tiles, the author 2026-11-16: "the layout is ruined
    /// when I go back into landscape"; the turn back moved it to the Bible's right and evened every
    /// tile's size).
    func columnFollowsTurn(upright: Bool) {
        if let saved = tilesBeforeTurn, saved.upright == upright {
            tilesBeforeTurn = nil
            if let back = tiles.arranged(as: saved.tiles) {
                placingTiles = true
                tiles = back
                placingTiles = false
                saveTabs()
                return
            }
            // A tile made or closed meanwhile: the column's tiles go back as the turn moved them.
            moveColumnTiles(below: upright)
            saveTabs()
            return
        }
        guard upright else {
            if tilesBeforeTurn != nil { tilesBeforeTurn = nil; saveTabs() }
            return
        }
        let before = tiles
        moveColumnTiles(below: true)
        tilesBeforeTurn = tiles.root == before.root ? nil : (before, false)
        saveTabs()
    }

    /// The column's tiles below the Bible or at its right: a second commentary at the first's right,
    /// the Word's tile under the first. Only tiles holding the column's tabs alone: a tile he arranged
    /// with other tabs in it is left where he put it. Nothing moves when they stand so already.
    func moveColumnTiles(below: Bool) {
        guard Self.columnsAreTabs, let bible = bibleTile else { return }
        let word = TabPage.word.id
        let columnTiles = tiles.tiles.filter { tile in
            tile.id != bible && tile.tabs.contains { Self.columnID($0) != nil }
                && tile.tabs.allSatisfy { Self.columnID($0) != nil || $0 == word }
        }
        guard let first = columnTiles.first else { return }
        let frames = tiles.frames(in: CGSize(width: 1000, height: 1000))
        guard let here = frames[first.id], let reading = frames[bible] else { return }
        guard below ? here.minX >= reading.maxX - 1 : here.minY >= reading.maxY - 1 else { return }
        let active = tiles.active
        let wordAlone = tiles.tile(holding: word)?.tabs == [word]
        var anchor = bible, edge: Tiles.Edge = below ? .bottom : .right
        var firstMade: String?
        for tile in columnTiles {
            let front = tile.front ?? tile.tabs[0]
            guard let made = tiles.split(front, beside: anchor, edge: edge) else { break }
            for tab in tile.tabs where tab != front { tiles.move(tab, to: made) }
            tiles.select(front)
            if firstMade == nil { firstMade = made }
            anchor = made
            edge = .right
        }
        if wordAlone, let firstMade, tiles.tile(holding: word)?.id != firstMade {
            _ = tiles.split(word, beside: firstMade, edge: .bottom)
        }
        if tiles.tiles.contains(where: { $0.id == active }) { tiles.activate(active) }
        saveTabs()
    }

    /// The commentaries' tabs in one tile of their own (Claude's `tile: beside` and `below`): the
    /// first tile holding the column's tabs alone, or a new one at the Bible's right (never a tile
    /// shared with Notes or a book, which then wouldn't move; Codex, E3 round 2). False when no tile
    /// could be made (the window holds six).
    @discardableResult
    func joinColumnTiles() -> Bool {
        let commentaries = columnTabIDs.filter(Self.besideHasLink).map { TabPage.column($0).id }
        guard let first = commentaries.first else { return false }
        let active = tiles.active
        let bible = bibleTile
        let word = TabPage.word.id
        var target = tiles.tiles.first { tile in
            tile.id != bible && tile.tabs.contains(where: commentaries.contains)
                && tile.tabs.allSatisfy { Self.columnID($0) != nil || $0 == word }
        }?.id
        if target == nil, let bible { target = tiles.split(first, beside: bible, edge: .right) }
        guard let tile = target else { return false }
        for tab in commentaries where tiles.tile(holding: tab)?.id != tile { tiles.move(tab, to: tile) }
        if tiles.tiles.contains(where: { $0.id == active }) { tiles.activate(active) }
        saveTabs()
        return true
    }

    /// Whether the commentaries' first tile (not his handwriting's or an outline's) stands below the
    /// Bible's (Codex, E3 round 3).
    var columnTilesBelow: Bool {
        let commentary = tiles.tiles.first { $0.tabs.contains { Self.columnID($0).map(Self.besideHasLink) ?? false } }?.id
        guard let bible = bibleTile, let tile = commentary, tile != bible else { return false }
        let frames = tiles.frames(in: CGSize(width: 1000, height: 1000))
        guard let here = frames[tile], let reading = frames[bible] else { return false }
        return here.minY >= reading.maxY - 1
    }

    // MARK: The word tapped in the Bible (decision 108, as a tab)

    var wordTabOpen: Bool { tiles.contains(TabPage.word.id) }

    /// The word's tab is where a tapped word is seen in it: open, in a tile drawn now (not folded
    /// into another for room, behind Hide Other Tiles or in a compact window's one tile), and not
    /// behind a sermon's writing, which it would park by coming forward. The reader asks this before
    /// sending a tapped word there; otherwise the word gets its card (lane old-findings: the tab
    /// folded behind the Bible's took the word and nothing showed).
    var wordTabShows: Bool {
        let page = TabPage.word.id
        guard let holder = tiles.tile(holding: page), !tiles.hides(page) else { return false }
        return draws(holder.id, in: tiles) && (holder.front == page || !Self.isSermonWriting(holder.front))
    }

    /// Why Show in a Tab would show nothing, in the words the tiles' own refusals use (`newTileRefusal`,
    /// `chapterTileRefusal`); nil when the word's tab has a place.
    var wordTabRefusal: String? { tabRefusal(tilesShowing(TabPage.word.id)) }

    /// The same for a cross reference's Show in a Tab (lane xref-popup): nil when its tab has a place.
    func passageTabRefusal(_ target: PassageLinks.Target) -> String? {
        tabRefusal(tilesShowing(TabPage.passage(target.id).id, inColumn: true))
    }

    /// Why a tab worked out by `tilesShowing` has no place; nil when it has one.
    private func tabRefusal(_ placed: Tiles?) -> String? {
        guard placed == nil else { return nil }
        if tilesSingle { return "Not enough room for another tile: widen the window" }
        if tiles.tiles.count >= Tiles.most { return "A window holds \(Tiles.most) tiles at most" }
        return columnEdge == .bottom ? "Not enough room for another tile below: make the window taller"
                                     : "Not enough room for another tile side by side: widen the window"
    }

    /// Opens the word's tab where it shows, the active tile staying active, by the author's rule for
    /// what opens beside the Bible (decision 130: "open it in any right tab if there is one. If not,
    /// just make a little pop-up window"): in front where it's open and drawn; else a tile of its own
    /// under the column's (so a tap never sends the commentary behind it, as decision 108's word sat
    /// above it) or at the Bible's right (below it on the iPad held upright), where that tile would
    /// show and fold no other; else a tab in the tile already beside the Bible (`passageTile`), never
    /// in front of a sermon's writing. False, and nothing changed, with no such place: the word keeps
    /// its card and Show in a Tab is off with `wordTabRefusal` (lane old-findings: in a narrow window
    /// the new tile folded the Bible, the word and Notes into one strip, the word's tab behind).
    @discardableResult
    func openWordTab() -> Bool {
        guard let placed = tilesShowing(TabPage.word.id) else { return false }
        let active = tiles.active
        tiles = placed
        if tiles.tiles.contains(where: { $0.id == active }) { tiles.activate(active) }
        saveTabs()
        return true
    }

    /// The tiles with `page` (the word's tab, or a cross reference's passage tab) where it shows
    /// (`openWordTab`'s rule, the one rule for what Show in a Tab opens beside the Bible), worked out
    /// on a copy as the tiles' own refusals are (`fit`, then `shown`, in the room the tiles were last
    /// given). `inColumn` (a passage tab, lane xref-popup): before a new tile, a tab in front in the
    /// column's tile (Every work's, the commentary's) where it's drawn, not the Bible's, and no
    /// sermon's writing is in front there: decision 130's tile beside the Bible in the usual tiles,
    /// and never over his sermon page beside the Bible (the author, 2026-11-27).
    func tilesShowing(_ page: String, inColumn: Bool = false) -> Tiles? {
        if let holder = tiles.tile(holding: page) {
            // Brought forward (out from behind Hide Other Tiles too), where its tile is drawn.
            var after = tiles
            after.select(page)
            if draws(holder.id, in: after), holder.front == page || !Self.isSermonWriting(holder.front) { return after }
        }
        if inColumn, let column = columnTile, column != bibleTile,
           let there = tiles.tiles.first(where: { $0.id == column }), !Self.isSermonWriting(there.front) {
            var after = tiles
            if after.contains(page) { after.move(page, to: column) } else { after.open(page, in: column) }
            if draws(column, in: after) { return after }
        }
        if tiles.tiles.count < Tiles.most {
            let drawn = tiles.tiles.map(\.id).filter { draws($0, in: tiles) }
            var edges: [(tile: String, edge: Tiles.Edge)] = []
            if let column = columnTile { edges.append((column, .bottom)) }
            edges.append((bibleTile ?? tiles.readingTile, columnEdge))
            for (tile, edge) in edges {
                var after = tiles
                guard let made = after.openInNewTile(page, beside: tile, edge: edge) else { continue }
                if tilesRoom.width > 0, tilesRoom.height > 0 { after.fit(in: tilesRoom) }
                if draws(made, in: after), drawn.allSatisfy({ draws($0, in: after) }) { return after }
            }
        }
        // The tile beside the Bible, as the tiles stand without the word's own tile (folded, it would
        // hide the tile beside the Bible too).
        var rest = tiles
        rest.close(page)
        if let tile = passageTile(in: rest), let there = rest.tiles.first(where: { $0.id == tile }), !Self.isSermonWriting(there.front) {
            var after = tiles
            if after.contains(page) { after.move(page, to: tile) } else { after.open(page, in: tile) }
            if draws(tile, in: after) { return after }
        }
        return nil
    }

    /// Whether a tile of `tiles` is drawn in the room the window's tiles were last given: not folded
    /// into another for room, nor waiting behind Hide Other Tiles. Before the tiles have their room,
    /// yes (nothing folds yet); in a compact window, which shows one tile with every tab, no.
    private func draws(_ tile: String, in tiles: Tiles) -> Bool {
        guard !tilesSingle else { return false }
        guard tilesRoom.width > 0, tilesRoom.height > 0 else { return tiles.alone == nil || tiles.alone == tile }
        return tiles.shown(in: tilesRoom).tiles.contains { $0.id == tile }
    }

    /// A page being written (the drawing box in a tab: a sermon's, Model/SermonBox.swift, or a leaf's,
    /// Model/BoxTabs.swift) is this tab. Nothing opens in front of it by itself: that would park it.
    private static func isSermonWriting(_ tab: String?) -> Bool {
        guard let tab else { return false }
        return TabPage(id: tab)?.isBoxTab == true
    }

    // MARK: Where a leaf's tab opens (lane leaf-tabs)

    /// The tiles with a leaf's tab where it opens, worked out on a copy (`on`: the tiles before the page was
    /// asked for), and what the tab gives back when it closes. The first of these that holds:
    /// 1. where its tab already is, brought forward;
    /// 2. a note's page asked for from its Notes tab (Notes in front of a tile drawn now that isn't the
    ///    Bible's): in the Notes tab's place, as a sermon's Write takes it (decision 186);
    /// 3. a leaf's or a sermon's tab in front of a tile drawn now: a tab in that tile, in front (that page
    ///    parks), the active tile's first;
    /// 4. a tile of its own at the Bible's side (below it on the iPad held upright), where it and every tile
    ///    showing still show; never under the column's tile;
    /// 5. a tab in the tile already beside the Bible (`passageTile`);
    /// 6. with one tile showing, a tab in the tile read in.
    func placingBoxTab(_ page: String, on before: Tiles, takesNotes: Bool) -> (tiles: Tiles, gave: BoxTabState.Gave?) {
        if tiles.contains(page) {
            var after = before.contains(page) ? before : tiles
            after.select(page)
            return (after, nil)
        }
        let shares = before.allShares
        let room = tilesRoom.width > 0 && tilesRoom.height > 0
        func gave(_ kind: BoxTabState.Gave.Kind, _ after: Tiles, from: String? = nil) -> BoxTabState.Gave {
            BoxTabState.Gave(kind: kind, before: shares, fitted: after.allShares, cameFrom: from)
        }
        let bible = before.allTabs.first(where: Tiles.Tab.isBible).flatMap { before.tile(holding: $0)?.id }
        if takesNotes, let holder = before.tile(holding: Tiles.Tab.study), holder.front == Tiles.Tab.study,
           holder.id != bible, draws(holder.id, in: before) {
            var after = before
            after.replace(Tiles.Tab.study, with: page)
            // Notes' tile is narrower than the box needs: without room it would fold into the Bible's.
            if room { after.fit(in: tilesRoom) }
            return (after, gave(.tookNotes, after))
        }
        let writing = before.tiles.filter { Self.isSermonWriting($0.front) && draws($0.id, in: before) }
        if let there = writing.first(where: { $0.id == before.active }) ?? writing.first {
            var after = before
            after.open(page, in: there.id)
            return (after, gave(.joined, after, from: there.front))
        }
        if before.tiles.count < Tiles.most {
            let drawn = before.tiles.map(\.id).filter { draws($0, in: before) }
            var after = before
            if let made = after.openInNewTile(page, beside: bible ?? before.readingTile, edge: columnEdge) {
                if room { after.fit(in: tilesRoom) }
                if draws(made, in: after), drawn.allSatisfy({ draws($0, in: after) }) { return (after, gave(.madeTile, after)) }
            }
        }
        if let tile = passageTile(in: before), let there = before.tiles.first(where: { $0.id == tile }), draws(tile, in: before) {
            var after = before
            after.open(page, in: tile)
            return (after, gave(.joined, after, from: there.front))
        }
        var after = before
        let reading = before.tiles.first { $0.id == before.readingTile }
        after.open(page, in: before.readingTile)
        return (after, gave(.joined, after, from: reading?.front))
    }

    func closeWordTab() {
        if let word = wordBeside { wordBeside = nil; word.controls.close() }
        guard wordTabOpen else { return }
        tiles.close(TabPage.word.id)
        saveTabs()
    }

    // MARK: Bringing the column over (once, this device)

    /// The key under which this device's column was brought into its first window's tiles.
    static let columnsBroughtKey = "columnBroughtIntoTiles"

    /// This device's column, as it was before tabs (the first window's, never synced), opened as
    /// tabs once: never inferred again from a tab being missing, so tabs he closes stay closed.
    func bringColumnIntoTilesOnce(_ store: UserDefaults = .standard) {
        guard Self.columnsAreTabs, slot == 0, !store.bool(forKey: Self.columnsBroughtKey) else { return }
        // Never inside a unit test's own process (its windows restore what its tests saved; a test
        // calls this with a store of its own). The app under a UI test is its own process.
        if store == .standard, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        store.set(true, forKey: Self.columnsBroughtKey)
        guard columnOpen, columnTabIDs.isEmpty else { return }
        var column = columnTabs
        column.close(where: { BesideTabs.book($0) != nil })
        if !column.isEmpty { placeColumns(column) }
    }
}
