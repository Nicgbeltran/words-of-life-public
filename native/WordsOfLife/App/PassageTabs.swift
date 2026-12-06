import Foundation

// A cross reference opened in the tile to the Bible's right (lane Cross-reference tabs; the author,
// 2026-10-21: "open a new tab and … open it in any right tab if there is one. If not, just make a
// little pop-up window"). Since lane xref-popup (the author, 2026-11-27: "What I first want you to do
// is just do a little window pop-up … Then, if I want to open that in a new tab, I just simply show
// in tab") every cross reference previews first, and its preview's Show in a Tab comes here.

extension AppModel {
    /// The tile a cross reference opens in: the one beside the Bible's tile where the column's tiles
    /// go (ColumnTabs' `columnEdge`: at its right, or below it on the iPad held upright, then at its
    /// right), as the tiles are drawn now: a tile folded for room, a compact window's one tile or
    /// Hide Other Tiles leave none. Nil on the iPhone, with the Bible closed, or with none beside.
    var passageTile: String? { passageTile(in: tiles) }

    /// The same of `tiles` (the window's, or a copy being tried: the word's tab, ColumnTabs.swift).
    func passageTile(in tiles: Tiles) -> String? {
        guard !Device.isPhone, !tilesSingle, tilesRoom.width > 0, tilesRoom.height > 0 else { return nil }
        #if os(iOS)
        // The facing page stands in the tiles' place (RootView), and the drawing box can take the whole
        // width over them (DrawingBeside): none on screen. Beside the box they show (lane S1).
        if drawing != nil && writingRoomAppHidden { return nil }
        #endif
        let shown = tiles.shown(in: tilesRoom)
        guard let bible = shown.tile(holding: currentBibleTab.id)?.id
                ?? shown.tiles.first(where: { $0.tabs.contains(where: Tiles.Tab.isBible) })?.id else { return nil }
        let edges: [Tiles.Edge] = columnEdge == .bottom ? [.bottom, .right] : [.right]
        return edges.lazy.compactMap { shown.tile(beside: bible, edge: $0, in: self.tilesRoom)?.id }.first
    }

    /// Opens a cross reference as a passage tab, in front, in the tile to the Bible's right (the
    /// same reference again: its tab brought forward), the Bible's tile staying the active one. False
    /// when there's no such tile: the caller shows its preview.
    @discardableResult
    func openPassageBeside(_ target: PassageLinks.Target) -> Bool {
        guard let tile = passageTile else { return false }
        // Open already in a tile folded for room (Codex, round 1): moved where it shows.
        let page = TabPage.passage(target.id).id, active = tiles.active
        if let holder = tiles.tile(holding: page), holder.id != tile,
           !tiles.shown(in: tilesRoom).tiles.contains(where: { $0.id == holder.id }) {
            tiles.move(page, to: tile)
        }
        openPassageTab(target, in: tile)
        // The click was in the Bible (or the column): it keeps the keys, the move notwithstanding,
        // unless it was a tile folded out of sight, which would cover the tab again (Codex, round 2).
        if tiles.active != active, tiles.tile(holding: page)?.id != active, shows(active) { tiles.activate(active); saveTabs() }
        return true
    }

    /// Show in a Tab is offered: everywhere but the iPhone, whose one page has no tiles.
    static var showsPassageTabs: Bool { !Device.isPhone }

    /// Show in a Tab, from a cross reference's preview (lane xref-popup), by the one rule for what
    /// opens beside the Bible (`tilesShowing`, the word's tab's): in front where it's open and drawn;
    /// else in the column's tile (Every work's, the commentary's); else a tile of its own where that
    /// shows and folds no other; else the tile beside the Bible; never in front of a sermon's
    /// writing. The active tile stays active. False, nothing changed and the reason said, with no
    /// such place (the preview's button is off then, saying why: `passageTabRefusal`).
    @discardableResult
    func showPassageInTab(_ target: PassageLinks.Target) -> Bool {
        guard Self.showsPassageTabs else { return false }
        guard let placed = tilesShowing(TabPage.passage(target.id).id, inColumn: true) else {
            problem = passageTabRefusal(target)
            return false
        }
        closeWordStudyPopup()
        let active = tiles.active
        tiles = placed
        if tiles.tiles.contains(where: { $0.id == active }) { tiles.activate(active) }
        saveTabs()
        return true
    }

    /// The tile is drawn now (not folded into another for room).
    private func shows(_ tile: String) -> Bool {
        tilesRoom == .zero || tiles.shown(in: tilesRoom).tiles.contains { $0.id == tile }
    }

    /// A passage tab in this tile (a reference followed inside a passage tab opens beside it).
    func openPassageTab(_ target: PassageLinks.Target, in tile: String?) {
        closeWordStudyPopup()
        let active = tiles.active
        let page = TabPage.passage(target.id)
        // Open already, wherever it was moved: brought forward there (Tiles.open).
        tiles.open(page.id, in: tile)
        // The click was in the Bible (or the column): keys and the sidebar still act there.
        if tiles.tile(holding: page.id)?.id != active, shows(active) { tiles.activate(active) }
        saveTabs()
    }

    // MARK: A passage tab read on (lane TABS, W1-71)

    /// The chapter being read, as a passage tab in a new tile at the Bible's right (its verse at the
    /// top, the Bible on the page as its own), to read on beside the Bible: not a Bible tab, so the
    /// Bibles still share one tile (decision 116) and the Pen, marks and notes stay on the Bible.
    func openChapterInNewTile() {
        let target = chapterTarget
        let page = TabPage.passage(target.id).id
        let bibleTile = tiles.tile(holding: Tiles.Tab.bible)?.id ?? tiles.tiles.first { $0.tabs.contains(where: Tiles.Tab.isBible) }?.id ?? tiles.active
        if tiles.contains(page) { tiles.select(page) } else { tiles.openInNewTile(page, beside: bibleTile, edge: .right) }
        saveTabs()
    }

    /// Why Open Chapter in a New Tile would show nothing (the tiles' own answer, as Move to a New Tile's).
    func chapterTileRefusal(in size: CGSize, single: Bool) -> String? {
        guard !Device.isPhone else { return "The iPhone shows one page at a time" }
        if single { return "Not enough room for another tile: widen the window" }
        guard tiles.tiles.count < Tiles.most else { return "A window holds \(Tiles.most) tiles at most" }
        guard size.width > 0, size.height > 0, let bibleTile = tiles.tiles.first(where: { $0.tabs.contains(where: Tiles.Tab.isBible) }) else { return nil }
        var after = tiles
        guard let made = after.openInNewTile(TabPage.passage(chapterTarget.id).id, beside: bibleTile.id, edge: .right) else { return nil }
        after.fit(in: size)
        return after.shown(in: size).tiles.contains { $0.id == made } ? nil : "Not enough room for another tile side by side: widen the window"
    }

    /// The chapter being read and the Bible on the page, as a passage tab's target.
    private var chapterTarget: PassageLinks.Target {
        PassageLinks.Target(passage: PassageRef(book: location.book, chapter: location.chapter, verse: readingVerse ?? 1), version: pageBible)
    }

    /// A passage tab turned a chapter on or back (its ‹ ›; Go's keys stay with the Bible, decision
    /// 130), across a book's end into the next book or the one before. Its tab, in its place.
    func turnPassageTab(_ id: String, by step: Int) {
        guard case .passage(let link)? = TabPage(id: id), let target = PassageLinks.target(of: link),
              let at = books.firstIndex(where: { $0.name == target.passage.book }) else { return }
        var book = at, chapter = target.passage.chapter + step
        if chapter < 1 {
            guard book > 0 else { return }
            book -= 1
            chapter = books[book].chapters
        } else if chapter > books[book].chapters {
            guard book + 1 < books.count else { return }
            book += 1
            chapter = 1
        }
        retargetPassageTab(id, to: PassageLinks.Target(passage: PassageRef(book: books[book].name, chapter: chapter), version: target.version))
    }

    /// A passage tab's own Bible (its menu): kept in its link, never the previews' choice.
    func setPassageTabBible(_ id: String, _ bible: String) {
        guard case .passage(let link)? = TabPage(id: id), let target = PassageLinks.target(of: link) else { return }
        retargetPassageTab(id, to: PassageLinks.Target(passage: target.passage, version: bible))
    }

    /// The tab turned into another passage in its place; one open already comes forward and this one
    /// goes (two tabs never hold one link, which the tiles would drop: Tiles.cleaned).
    private func retargetPassageTab(_ id: String, to target: PassageLinks.Target) {
        let new = TabPage.passage(target.id).id
        guard new != id else { return }
        if tiles.contains(new) {
            tiles.select(new)
            tiles.close(id)
        } else {
            tiles.replace(id, with: new)
        }
        saveTabs()
    }
}
