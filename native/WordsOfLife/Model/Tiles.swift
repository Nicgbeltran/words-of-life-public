import CoreGraphics
import Foundation

// The window's tiles (docs/lanes/tiles.md, decision 118), as Logos tiles its panels: right of the
// sidebar, one or more tiles side by side or stacked, each a strip of tabs with one in front. Any
// tab goes in any tile: the Bible (its Bible tabs together: one Bible page, decision 116), a work
// (book, commentary, sermons, a vault book), the Library, Today, Prayer, Memory and the study
// column. Dragging a tab onto another strip moves it there; onto a tile's edge makes a new tile.
//
// This is the arrangement only: which tile holds which tab, which tab is in front of each, which
// tile is active. What a tab shows lives where it always has (BookSession, the Bible's reader, the
// Library's page, NotesPane). Pure and Codable: a window keeps its tiles as a view setting, and a
// layout (`StudyArrangement`, Model/StudySetups.swift) keeps them in its setup.
//
// Sizes are shares of the room offered (decision 99): `frames(in:)` gives each tile's rectangle
// from the size the window gives, never from what a view asks for, and `shown(in:)` folds tiles
// that wouldn't have their room into a neighbour (worked out each time, never saved).

struct Tiles: Codable, Equatable {
    /// One tile: a strip of tabs, one in front.
    struct Tile: Codable, Equatable, Identifiable {
        var id: String
        /// Tab ids, in the strip's order (`Tiles.Tab`'s ids).
        var tabs: [String]
        /// The tab in front (one of `tabs`).
        var front: String?
        /// The tabs most recently in front, newest first, the front's included: which stay built.
        var recent: [String] = []

        init(id: String = Tiles.newID(), tabs: [String], front: String? = nil) {
            self.id = id
            self.tabs = tabs
            self.front = front ?? tabs.first
            self.recent = self.front.map { [$0] } ?? []
        }
    }

    enum Axis: String, Codable {
        /// Side by side, left to right.
        case columns
        /// Stacked, top to bottom.
        case rows
    }

    /// A tile, or tiles split side by side or stacked, each with its share of the room.
    struct Node: Codable, Equatable {
        var tile: Tile?
        var axis: Axis?
        var children: [Node]?
        var shares: [Double]?

        static func leaf(_ tile: Tile) -> Node { Node(tile: tile) }
        static func split(_ axis: Axis, _ children: [Node], _ shares: [Double]? = nil) -> Node {
            Node(axis: axis, children: children, shares: shares ?? Array(repeating: 1 / Double(max(1, children.count)), count: children.count))
        }

        var tiles: [Tile] { tile.map { [$0] } ?? (children ?? []).flatMap(\.tiles) }
    }

    /// Where a tab dropped on a tile goes: onto its strip, or a new tile at one of its edges.
    enum Edge: String, Codable, CaseIterable {
        case left, right, top, bottom
        var axis: Axis { self == .left || self == .right ? .columns : .rows }
        var before: Bool { self == .left || self == .top }
    }

    var root: Node
    /// The active tile: what ⌘K, the sidebar's rows, +, Next/Previous Tab and Close Tab act on.
    var active: String
    /// Hide Other Tiles (lane Write on the Bible): this tile alone in the window, the others kept as
    /// they are and brought back by the same button, or by a tab of theirs brought forward (a word
    /// tapped while its tab is hidden shows its card instead: `hides`). View state only: never
    /// encoded, so a saved window or a layout is always the tiles themselves.
    var alone: String?

    /// What's kept (`alone` never is).
    enum CodingKeys: String, CodingKey { case root, active, lastReading }

    /// The most tiles a window holds.
    static let most = 6
    /// The narrowest a tile is drawn: Notes' 300 (its minimum today, ReaderLayout.macNotesMin), the
    /// Bible's page 440 (its reading measure).
    static let minWidth: CGFloat = 280
    static let notesMinWidth: CGFloat = 300
    static let bibleMinWidth: CGFloat = 440

    /// How wide a tile showing this tab in front must be.
    static func minWidth(front: String?) -> CGFloat {
        guard let front else { return minWidth }
        if front == TabPage.sermonScroll("").id || TabPage(id: front)?.kind == TabPage.sermonScroll("").kind { return sermonMinWidth }
        if case .leaf? = TabPage(id: front) { return leafMinWidth }
        return Tab.isBible(front) ? bibleMinWidth : front == Tab.study ? notesMinWidth : minWidth
    }
    /// A sermon's drawing box: End sermon stays in its head (`sermonTitleRow`'s 480), and its strip holds
    /// the Bible's tab whole beside the sermon's, not scrolled to a sliver (the author's screenshot, 2026-11-03).
    static let sermonMinWidth: CGFloat = 525
    /// A leaf's drawing box in its tab (lane leaf-tabs): its slim head's name, Tools, Page only and Done.
    static let leafMinWidth: CGFloat = 420
    static let minHeight: CGFloat = 220

    /// The line between tiles.
    static let divider: CGFloat = 1

    static func newID() -> String { "tile-" + UUID().uuidString.prefix(8).lowercased() }

    init(root: Node, active: String? = nil) {
        self.root = root
        self.active = active ?? root.tiles.first?.id ?? ""
        normalize()
    }

    /// Read back (a window's saved tiles, a layout from another device) made whole as any other:
    /// shares that don't match their tiles, an empty tile or a front that isn't there never reach the
    /// screen (Codex, branch round 1: a two-tile split with `shares: []` folded to nothing).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        root = try c.decode(Node.self, forKey: .root)
        active = try c.decodeIfPresent(String.self, forKey: .active) ?? ""
        lastReading = try c.decodeIfPresent(String.self, forKey: .lastReading)
        normalize()
    }

    /// One tile holding these tabs.
    init(tabs: [String], front: String? = nil) {
        let tile = Tile(tabs: tabs, front: front)
        self.init(root: .leaf(tile), active: tile.id)
    }

    // MARK: Tabs

    /// The kinds of tab, by id.
    enum Tab {
        static let bible = "bible"
        static let library = "library"
        static let study = "study"
        static let today = "today"
        static let prayer = "prayer"
        static let memory = "memory"
        /// The first Bible tab and the others ("bible:NIV"), which share one Bible page.
        static func isBible(_ id: String) -> Bool { id == bible || id.hasPrefix("bible:") }
        /// Tabs that read something (the Bible, a work, the Library): where works and the Bible open.
        /// Not Notes, Today, Prayer, Memory, a page (lane Every tab) or a tab this app doesn't know.
        static func reads(_ id: String) -> Bool {
            isBible(id) || id == library || (Reading.BookID(resource: id) != nil && !id.hasPrefix(TabPage.prefix))
        }
    }

    var tiles: [Tile] { root.tiles }

    /// Where a tab dropped on a strip goes: before the first tab whose middle is right of the point
    /// (the strip's tabs' faces, in order), or after the last. Before the faces are laid out (nil),
    /// the strip is shared equally among its tabs and one more.
    static func insertion(at x: CGFloat, among faces: [CGRect?], in strip: CGRect) -> Int {
        let laidOut = faces.compactMap { $0 }
        if laidOut.count == faces.count {
            return laidOut.firstIndex { $0.midX > x } ?? faces.count
        }
        let each = max(1, strip.width / CGFloat(max(1, faces.count + 1)))
        return max(0, min(Int((x - strip.minX) / each), faces.count))
    }

    /// What the tiles hold and how they're arranged, without their ids or sizes: two windows (or a
    /// layout and the window it was kept from) with the same signature are the same study.
    var signature: String { Self.signature(root) }

    private static func signature(_ node: Node) -> String {
        if let t = node.tile { return "[" + t.tabs.joined(separator: ",") + "|" + (t.front ?? "") + "]" }
        return (node.axis?.rawValue ?? "") + "(" + (node.children ?? []).map(signature).joined(separator: ";") + ")"
    }
    /// Every tab, tile by tile in order.
    var allTabs: [String] { tiles.flatMap(\.tabs) }
    var activeTile: Tile? { tiles.first { $0.id == active } }
    /// The active tile's front tab.
    var activeFront: String? { activeTile?.front }
    /// Every tile's front tab (what's on screen).
    var fronts: [String] { tiles.compactMap(\.front) }

    func tile(holding tab: String) -> Tile? { tiles.first { $0.tabs.contains(tab) } }
    func contains(_ tab: String) -> Bool { tile(holding: tab) != nil }

    /// The tile at a tile's right or below it (lane Cross-reference tabs): the nearest past that
    /// edge that shares some of its height (or width), the one sharing most when two are as near.
    /// From these tiles' shares in the room given, never a measured view; call it on the tiles as
    /// shown (`shown(in:)`), so a tile folded for room isn't there. Nil with none there, or with Hide
    /// Other Tiles on.
    func tile(beside id: String, edge: Edge, in size: CGSize) -> Tile? {
        guard alone == nil, edge == .right || edge == .bottom else { return nil }
        let frames = frames(in: size)
        guard let here = frames[id] else { return nil }
        let across = edge == .right
        let found = tiles.compactMap { t -> (tile: Tile, at: CGFloat, shared: CGFloat)? in
            guard t.id != id, let f = frames[t.id] else { return nil }
            let at = across ? f.minX : f.minY
            guard at >= (across ? here.maxX : here.maxY) - 0.5 else { return nil }
            let shared = across ? min(f.maxY, here.maxY) - max(f.minY, here.minY)
                                : min(f.maxX, here.maxX) - max(f.minX, here.minX)
            return shared > 0.5 ? (t, at, shared) : nil
        }
        return found.min { a, b in a.at != b.at ? a.at < b.at : a.shared > b.shared }?.tile
    }

    /// The tile a work, the Library or the Bible opens in: the active tile, unless it holds the
    /// study column (or Today, Prayer or Memory) in front and another tile reads; then the tile
    /// read in last. Clicking into a note and then opening a book never puts the book among the
    /// notes.
    var readingTile: String {
        guard let activeTile, let front = activeTile.front, !Tab.reads(front) else { return active }
        return lastReading.flatMap { id in tiles.contains { $0.id == id } ? id : nil }
            ?? tiles.first { $0.front.map(Tab.reads) ?? false }?.id ?? active
    }
    /// The last tile made active with a reading tab in front.
    var lastReading: String?

    // MARK: Changes

    /// Brings a tab to the front of its tile, and that tile becomes active.
    mutating func select(_ tab: String) {
        guard let tile = tile(holding: tab) else { return }
        // A tab of a hidden tile coming forward brings the tiles back (Hide Other Tiles).
        if let alone, alone != tile.id { self.alone = nil }
        update(tile.id) { t in
            t.front = tab
            t.recent = [tab] + t.recent.filter { $0 != tab }
        }
        activate(tile.id)
    }

    /// Makes a tile the active one.
    mutating func activate(_ id: String) {
        guard tiles.contains(where: { $0.id == id }) else { return }
        if let alone, alone != id { self.alone = nil }
        active = id
        if let front = tiles.first(where: { $0.id == id })?.front, Tab.reads(front) { lastReading = id }
    }

    /// Opens a tab: brought to the front if it's open anywhere, else added after the front tab of
    /// `tile` (the reading tile when nil; another Bible tab beside the Bibles; before `before` when
    /// that's in the tile) and brought front.
    mutating func open(_ tab: String, in tileID: String? = nil, front: Bool = true, before: String? = nil) {
        if contains(tab) {
            if front { select(tab) }
            return
        }
        let target: String
        if Tab.isBible(tab), let bibles = tiles.first(where: { $0.tabs.contains(where: Tab.isBible) }) {
            target = bibles.id
        } else {
            target = tileID.flatMap { id in tiles.contains { $0.id == id } ? id : nil } ?? readingTile
        }
        update(target) { t in
            if Tab.isBible(tab), let last = t.tabs.lastIndex(where: Tab.isBible) {
                t.tabs.insert(tab, at: last + 1)
            } else if let before, let i = t.tabs.firstIndex(of: before) {
                t.tabs.insert(tab, at: i)
            } else if let f = t.front, let i = t.tabs.firstIndex(of: f) {
                t.tabs.insert(tab, at: i + 1)
            } else {
                t.tabs.append(tab)
            }
            if t.front == nil { t.front = tab }
        }
        if front { select(tab) }
        normalize()
    }

    /// A tab at the end of a tile's strip, behind its front (a layout's tabs past its places).
    mutating func append(_ tab: String, in tileID: String) {
        guard !contains(tab), tiles.contains(where: { $0.id == tileID }) else { return }
        update(tileID) { t in
            t.tabs.append(tab)
            if t.front == nil { t.front = tab }
        }
        normalize()
    }

    /// Puts `new` where `old` is, in its place in the strip (the Library tab turning into a work).
    mutating func replace(_ old: String, with new: String) {
        guard let tile = tile(holding: old) else { open(new); return }
        if contains(new) {
            close(old)
            select(new)
            return
        }
        let wasFront = tile.front == old
        update(tile.id) { t in
            if let i = t.tabs.firstIndex(of: old) { t.tabs[i] = new }
            t.recent = t.recent.map { $0 == old ? new : $0 }
            if t.front == old { t.front = new }
        }
        if wasFront { select(new) }
        normalize()
    }

    /// Closes a tab: in front, the tab after it comes to the front (the one before when it was
    /// last), as the strips have always done; a tile left empty closes, its room going to the
    /// Bible's tile beside it, else shared among its neighbours.
    mutating func close(_ tab: String) {
        guard let tile = tile(holding: tab) else { return }
        // A tile closing (a hidden one too) is a change of the tiles: they all come back (Codex's
        // branch review of lane Write on the Bible).
        if alone != nil, tile.tabs == [tab] { alone = nil }
        update(tile.id) { t in
            let i = t.tabs.firstIndex(of: tab) ?? 0
            t.tabs.removeAll { $0 == tab }
            t.recent.removeAll { $0 == tab }
            if t.front == tab {
                t.front = t.tabs.isEmpty ? nil : t.tabs[min(i, t.tabs.count - 1)]
                if let f = t.front { t.recent = [f] + t.recent.filter { $0 != f } }
            }
        }
        // A tile left empty gives its room to the Bible's tile beside it, when there's one in its
        // split (lane TABS, W1-84: each close widened Notes). Only here: saved layouts read back keep
        // their shares (`cleaned`).
        if tiles.first(where: { $0.id == tile.id })?.tabs.isEmpty == true { root = Self.givingRoom(of: tile.id, in: root) }
        normalize()
    }

    /// The split holding an empty tile, without it, its share added to the sibling holding a Bible
    /// (unchanged when no sibling does: `cleaned` then shares it out as before).
    private static func givingRoom(of id: String, in node: Node) -> Node {
        guard let axis = node.axis, let children = node.children else { return node }
        if let i = children.firstIndex(where: { $0.tile?.id == id }) {
            var shares = node.shares ?? Array(repeating: 1 / Double(children.count), count: children.count)
            guard shares.count == children.count,
                  let bible = children.indices.first(where: { $0 != i && children[$0].tiles.contains { $0.tabs.contains(where: Tab.isBible) } })
            else { return node }
            shares[bible] += shares[i]
            var kids = children
            kids.remove(at: i)
            shares.remove(at: i)
            return .split(axis, kids, shares)
        }
        var n = node
        n.children = children.map { givingRoom(of: id, in: $0) }
        return n
    }

    /// The tabs that move with `tab`: the Bibles move together (one Bible page), anything else alone.
    func moving(_ tab: String) -> [String] {
        guard Tab.isBible(tab), let tile = tile(holding: tab) else { return [tab] }
        return tile.tabs.filter(Tab.isBible)
    }

    /// Where a tab stood, kept when it's closed so Undo Close Tab puts it back there (lane
    /// tabs-fixes; GAP-MENUS-7, CRAWL-TILES-15: it came back by its id alone, after the front tab
    /// of the tile read, its own tile gone). Its tile, its index and the tabs either side; when it
    /// was all its tile held, a neighbouring tile and the edge of it where its tile stood.
    struct Place: Equatable {
        var tile: String
        var index: Int
        var after: String?
        var before: String?
        var beside: String?
        var edge: Edge?
        /// Its tile's size and its neighbours', when it was all its tile held (lane old-findings: its
        /// tile came back at half its neighbour). In memory only, like the rest of a place.
        var room: KeptRoom?
    }

    /// The sizes a tile leaves behind when it goes, put back if it comes back where it stood (lane
    /// old-findings: Undo Close Tab, ⌥⌘C off and on): the tiles with it there (how they stood by id,
    /// its own as `gone`, and every split's shares) and once it had gone. A window's own, in memory
    /// (`Place`) or beside its saved tiles (BookSession's `saveTabs`): never part of `Tiles`, which
    /// layouts sync and export.
    struct KeptRoom: Codable, Equatable {
        var with: String
        var shares: [[Double]]
        var without: String
        var left: [[Double]]

        /// The tile that left, in `with`: one that comes back has another id.
        static let gone = "*"
    }

    /// How the tiles stand, by id: the splits and the tiles in them, not what they hold or their
    /// sizes (`marking` one as `KeptRoom.gone`).
    func standing(marking id: String? = nil) -> String { Self.standing(root, marking: id) }

    private static func standing(_ node: Node, marking id: String?) -> String {
        if let t = node.tile { return t.id == id ? KeptRoom.gone : t.id }
        return (node.axis?.rawValue ?? "") + "(" + (node.children ?? []).map { standing($0, marking: id) }.joined(separator: ";") + ")"
    }

    /// What a tile about to close leaves behind (nil when it's the window's only tile).
    func roomKept(leaving id: String) -> KeptRoom? {
        guard tiles.count > 1, let leaving = tiles.first(where: { $0.id == id }) else { return nil }
        var after = self
        for tab in leaving.tabs { after.close(tab) }
        return KeptRoom(with: standing(marking: id), shares: allShares, without: after.standing(), left: after.allShares)
    }

    /// The tiles stand as the tile left them: the same tiles in the same splits, and no line between
    /// them dragged since (`leaveSermonTab`'s rule, Model/SermonBox.swift).
    func stands(asLeftBy kept: KeptRoom) -> Bool {
        standing() == kept.without && Self.sameShares(allShares, kept.left)
    }

    /// The sizes the tiles had before a tile left, now that `tile` stands where it did. False, and
    /// nothing changed, when it stands anywhere else.
    @discardableResult
    mutating func takeBack(_ kept: KeptRoom, for tile: String) -> Bool {
        guard standing(marking: tile) == kept.with else { return false }
        restoreShares(kept.shares)
        return true
    }

    /// The same shares, but for what dividing leaves in the last places (`cleaned` divides again at
    /// every change); a line dragged a point moves a share far more.
    static func sameShares(_ a: [[Double]], _ b: [[Double]]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { x, y in
            x.count == y.count && zip(x, y).allSatisfy { abs($0 - $1) < 1e-6 }
        }
    }

    func place(of tab: String) -> Place? {
        guard let holder = tile(holding: tab), let i = holder.tabs.firstIndex(of: tab) else { return nil }
        var place = Place(tile: holder.id, index: i, after: i > 0 ? holder.tabs[i - 1] : nil,
                          before: i + 1 < holder.tabs.count ? holder.tabs[i + 1] : nil)
        if holder.tabs.allSatisfy(moving(tab).contains), let (beside, edge) = Self.neighbour(of: holder.id, in: root) {
            place.beside = beside
            place.edge = edge
            place.room = roomKept(leaving: holder.id)
        }
        return place
    }

    /// The tile next to a tile in its split, and the edge of that one it stands at.
    private static func neighbour(of id: String, in node: Node) -> (String, Edge)? {
        guard let axis = node.axis, let kids = node.children else { return nil }
        if let i = kids.firstIndex(where: { $0.tile?.id == id }) {
            if i + 1 < kids.count, let next = kids[i + 1].tiles.first { return (next.id, axis == .columns ? .left : .top) }
            if i > 0, let prior = kids[i - 1].tiles.last { return (prior.id, axis == .columns ? .right : .bottom) }
            return nil
        }
        for kid in kids { if let found = neighbour(of: id, in: kid) { return found } }
        return nil
    }

    /// A tab (open again) put back where it stood: in its tile beside the tabs it stood between, or,
    /// its tile gone, in a tile of its own where that tile stood. In front, its tile active.
    /// That tile at the size it left at, and its neighbours at theirs (true then), when the tiles
    /// stood as it left them until it opened again (`before`: the tiles then; else worked out by
    /// taking the tab away) and its new tile stands where the old one did (lane old-findings: it
    /// came back at half its neighbour). Otherwise it shares its neighbour's room, as a new tile does.
    @discardableResult
    mutating func putBack(_ tab: String, at place: Place, from before: Tiles? = nil) -> Bool {
        guard let holder = tile(holding: tab) else { return false }
        if let home = tiles.first(where: { $0.id == place.tile }) {
            let rest = home.tabs.filter { !moving(tab).contains($0) }
            let index = place.after.flatMap { a in rest.firstIndex(of: a).map { $0 + 1 } }
                ?? place.before.flatMap { b in rest.firstIndex(of: b) }
                ?? min(place.index, rest.count)
            // `move` counts its index among the strip's tabs as they stand.
            let at = home.id == holder.id ? Self.index(index, skipping: moving(tab), in: home.tabs) : index
            move(tab, to: home.id, at: at)
        } else if let beside = place.beside, let edge = place.edge, tiles.contains(where: { $0.id == beside }),
                  holder.id != beside || holder.tabs.count > moving(tab).count {
            var stood = self
            if before == nil { for moved in moving(tab) { stood.close(moved) } }
            let untouched = place.room.map((before ?? stood).stands(asLeftBy:)) ?? false
            if let made = split(tab, beside: beside, edge: edge), untouched, let kept = place.room {
                return takeBack(kept, for: made)
            }
        } else {
            select(tab)
        }
        return false
    }

    /// The index among `tabs` before which `n` tabs that aren't `skipping` stand.
    private static func index(_ n: Int, skipping: [String], in tabs: [String]) -> Int {
        var seen = 0
        for (i, t) in tabs.enumerated() where !skipping.contains(t) {
            if seen == n { return i }
            seen += 1
        }
        return tabs.count
    }

    /// Moves a tab onto another tile's strip, before the tab at `index` (the end when nil).
    mutating func move(_ tab: String, to tileID: String, at index: Int? = nil) {
        guard let from = tile(holding: tab), tiles.contains(where: { $0.id == tileID }) else { return }
        let group = moving(tab)
        if from.id == tileID {
            // Along its own strip.
            update(tileID) { t in
                var rest = t.tabs.filter { !group.contains($0) }
                let before = index.map { i in t.tabs.prefix(i).filter { !group.contains($0) }.count } ?? rest.count
                rest.insert(contentsOf: group, at: min(before, rest.count))
                t.tabs = rest
            }
            select(tab)
            return
        }
        let target = tiles.first { $0.id == tileID }!
        let insertAt = index.map { i in target.tabs.prefix(i).count } ?? target.tabs.count
        alone = nil
        remove(group, from: from.id)
        update(tileID) { t in
            t.tabs.insert(contentsOf: group, at: min(insertAt, t.tabs.count))
        }
        normalize()
        select(tab)
    }

    /// Why `split` refuses to move a tab into a new tile at an edge of `tileID`, in words for the tab's
    /// menu (lane tabs-fixes: the command shows disabled with this, never enabled and inert); nil when
    /// it doesn't. Past `most` tiles, or when its own tile would be left with nothing (its only tab,
    /// or only Bibles: they move together, `moving`).
    func splitRefusal(_ tab: String, beside tileID: String) -> String? {
        guard let from = tile(holding: tab), tiles.contains(where: { $0.id == tileID }) else { return "That tab isn’t open in this window" }
        guard tiles.count < Self.most else { return "A window holds \(Self.most) tiles at most" }
        // On its own tile's edge: only if the tile keeps something.
        let group = moving(tab)
        if from.id == tileID, from.tabs.count <= group.count {
            return group.count > 1 ? "All Bibles share one tile" : "It’s this tile’s only tab"
        }
        return nil
    }

    /// Why Move to a New Tile at `edge` would do nothing to be seen: `split`'s refusal, or, in a room
    /// of `size` (the tiles' room as given, never measured), a new tile that would fold straight back
    /// for room (`fit`, then `shown`: the tiles' own answer, no second one). Nil when it would show.
    func newTileRefusal(_ tab: String, beside tileID: String, edge: Edge, in size: CGSize = .zero, single: Bool = false) -> String? {
        if let refused = splitRefusal(tab, beside: tileID) { return refused }
        guard size.width > 0, size.height > 0 else { return nil }
        let room = edge.axis == .columns ? "Not enough room for another tile side by side: widen the window"
                                         : "Not enough room for another tile below: make the window taller"
        if single { return "Not enough room for another tile: widen the window" }
        var after = self
        guard let made = after.split(tab, beside: tileID, edge: edge) else { return room }
        after.fit(in: size)
        return after.shown(in: size).tiles.contains { $0.id == made } ? nil : room
    }

    /// Moves a tab into a new tile at an edge of another tile (or of its own, when it has others).
    /// Refused (nil) for `splitRefusal`'s reasons.
    @discardableResult
    mutating func split(_ tab: String, beside tileID: String, edge: Edge) -> String? {
        guard splitRefusal(tab, beside: tileID) == nil, let from = tile(holding: tab) else { return nil }
        let group = moving(tab)
        alone = nil
        remove(group, from: from.id)
        var fresh = Tile(tabs: group, front: tab)
        fresh.recent = [tab]
        root = Self.insert(.leaf(fresh), beside: tileID, edge: edge, in: root) ?? root
        normalize()
        select(tab)
        return fresh.id
    }

    /// Moves a tab into a new tile along a whole side of the window's tiles (lane TABS, W1-66): a new
    /// root split, the tile beside all the others, taking `windowShare` of the room. Refused (nil) past
    /// `most` tiles. A tab that was its tile's only one leaves that tile, which closes.
    @discardableResult
    mutating func splitWindow(_ tab: String, edge: Edge, room: CGRect) -> String? {
        guard edge != .top, let from = tile(holding: tab) else { return nil }
        let group = moving(tab)
        guard tiles.count < Self.most || from.tabs.allSatisfy(group.contains) else { return nil }
        alone = nil
        remove(group, from: from.id)
        var fresh = Tile(tabs: group, front: tab)
        fresh.recent = [tab]
        var seen = Set<String>()
        let rest = Self.cleaned(root, seen: &seen) ?? .leaf(Tile(tabs: []))
        let share = Double(Self.windowShare(edge, room: room, front: tab))
        let kids: [Node] = edge.before ? [.leaf(fresh), rest] : [rest, .leaf(fresh)]
        root = .split(edge.axis, kids, edge.before ? [share, 1 - share] : [1 - share, share])
        normalize()
        select(tab)
        return fresh.id
    }

    /// A tab in a new tile at an edge of another (Notes opened at the right of the tile read, Open in
    /// a New Tile); one open already moves there. Past `most` tiles it opens in that tile instead.
    @discardableResult
    mutating func openInNewTile(_ tab: String, beside tileID: String, edge: Edge) -> String? {
        if contains(tab) {
            if let made = split(tab, beside: tileID, edge: edge) { return made }
            select(tab)
            return nil
        }
        guard tiles.count < Self.most, tiles.contains(where: { $0.id == tileID }) else {
            open(tab, in: tileID)
            return nil
        }
        var fresh = Tile(tabs: [tab], front: tab)
        fresh.recent = [tab]
        alone = nil
        root = Self.insert(.leaf(fresh), beside: tileID, edge: edge, in: root) ?? root
        normalize()
        select(tab)
        return fresh.id
    }

    /// Sets the shares of the split at `path` (child indexes from the root; the line between two
    /// tiles dragged). Shares too small for a tile are refused by the view, not here.
    mutating func resize(path: [Int], shares: [Double]) {
        root = Self.reshare(root, path: path[...], shares: shares)
    }

    /// The split's shares with the line after child `line` dragged to `at` (a fraction of the split's
    /// `length`): the two tiles beside it share their room, each keeping what it needs (the Bible's
    /// 440, Notes' 300, a stack's widest; the numbers the fold uses), so a drag stops at a tile's
    /// least and never folds tiles together (lane Write on the Bible: in 0.97 the line let a Bible
    /// go to 280, the tiles folded mid-drag, the line went and the narrow share was kept). Nil when
    /// the two haven't the room for both.
    static func dragged(_ node: Node, line: Int, to at: Double, length: CGFloat) -> [Double]? {
        guard let axis = node.axis, let children = node.children, children.indices.contains(line + 1), length > 0 else { return nil }
        let shares = node.shares ?? Array(repeating: 1 / Double(children.count), count: children.count)
        let before = shares.prefix(line).reduce(0, +)
        let pair = shares[line] + shares[line + 1]
        let usable = Double(max(1, length - divider * CGFloat(children.count - 1)))
        let first = Double(least(children[line], along: axis)) / usable
        let second = Double(least(children[line + 1], along: axis)) / usable
        guard pair >= first + second else { return nil }
        let mine = min(max(at - before, first), pair - second)
        var next = shares
        next[line] = mine
        next[line + 1] = pair - mine
        return next
    }

    /// The two tiles beside the line after child `line` sharing their room evenly (a double-click on
    /// the line), each still keeping what it needs.
    static func evened(_ node: Node, line: Int, length: CGFloat) -> [Double]? {
        guard let children = node.children, children.indices.contains(line + 1) else { return nil }
        let shares = node.shares ?? Array(repeating: 1 / Double(children.count), count: children.count)
        let before = shares.prefix(line).reduce(0, +)
        return dragged(node, line: line, to: before + (shares[line] + shares[line + 1]) / 2, length: length)
    }

    /// A line between two tiles: the split it's in (by `path`), after which child, and where it is.
    struct Line: Equatable {
        var path: [Int]
        /// The line comes after this child of the split.
        var index: Int
        var axis: Axis
        /// The split's rectangle (the room its children share).
        var split: CGRect
        /// The line's x (columns) or y (rows).
        var at: CGFloat
    }

    /// Every line between tiles in `size`, placed as `frames(in:)` places the tiles.
    func lines(in size: CGSize) -> [Line] {
        var out: [Line] = []
        Self.lines(root, in: CGRect(origin: .zero, size: size), path: [], into: &out)
        return out
    }

    private static func lines(_ node: Node, in rect: CGRect, path: [Int], into out: inout [Line]) {
        guard let axis = node.axis, let children = node.children, !children.isEmpty else { return }
        let shares = node.shares ?? Array(repeating: 1 / Double(children.count), count: children.count)
        let length = max(0, (axis == .columns ? rect.width : rect.height) - divider * CGFloat(children.count - 1))
        var at = axis == .columns ? rect.minX : rect.minY
        for (i, child) in children.enumerated() {
            let share = i < shares.count ? shares[i] : 1 / Double(children.count)
            let size = i == children.count - 1 ? (axis == .columns ? rect.maxX : rect.maxY) - at : (length * share).rounded()
            let r = axis == .columns
                ? CGRect(x: at, y: rect.minY, width: size, height: rect.height)
                : CGRect(x: rect.minX, y: at, width: rect.width, height: size)
            lines(child, in: r, path: path + [i], into: &out)
            if i < children.count - 1 { out.append(Line(path: path, index: i, axis: axis, split: rect, at: at + size + divider / 2)) }
            at += size + divider
        }
    }

    /// The lines between the tiles as `shown(in:)` draws them in `size`. With tiles folded for want
    /// of room, the lines between the tiles still showing stay, each naming its split in these
    /// tiles: the fold only drops a split's last children (their room going to the one before, so
    /// the lines before them stay put) or a split down to one child, so a drag resizes the tiles as
    /// it would unfolded (the author, 2026-10-31: tiles stacked beside the drawing box couldn't be
    /// resized once another tile had folded, since no line was drawn with any tile folded). None
    /// with one tile showing (Hide Other Tiles).
    func shownLines(in size: CGSize) -> [Line] {
        guard alone == nil || tiles.count < 2 else { return [] }
        var out: [Line] = []
        Self.shownLines(root, in: CGRect(origin: .zero, size: size), room: size, path: [], into: &out)
        return out
    }

    /// `room` is the size `fold` tests a split in (no lines taken out); `rect` where it's drawn.
    private static func shownLines(_ node: Node, in rect: CGRect, room: CGSize, path: [Int], into out: inout [Line]) {
        guard let axis = node.axis, let all = node.children, !all.isEmpty else { return }
        var shares = node.shares ?? Array(repeating: 1 / Double(all.count), count: all.count)
        let along = axis == .columns ? room.width : room.height
        // fold's test, child for child, each as it is.
        var kept = all.count
        while kept > 1, zip(all.prefix(kept), shares).contains(where: { CGFloat($1) * along < needs($0, along: axis) }) {
            let share = shares.removeLast()
            shares[shares.count - 1] += share
            kept -= 1
        }
        let total = shares.reduce(0, +)
        shares = shares.map { $0 / (total > 0 ? total : 1) }
        if kept == 1 {
            shownLines(all[0], in: rect, room: room, path: path + [0], into: &out)
            return
        }
        let length = max(0, (axis == .columns ? rect.width : rect.height) - divider * CGFloat(kept - 1))
        var at = axis == .columns ? rect.minX : rect.minY
        for i in 0..<kept {
            let size = i == kept - 1 ? (axis == .columns ? rect.maxX : rect.maxY) - at : (length * shares[i]).rounded()
            let r = axis == .columns
                ? CGRect(x: at, y: rect.minY, width: size, height: rect.height)
                : CGRect(x: rect.minX, y: at, width: rect.width, height: size)
            let childRoom = axis == .columns ? CGSize(width: room.width * shares[i], height: room.height)
                                             : CGSize(width: room.width, height: room.height * shares[i])
            shownLines(all[i], in: r, room: childRoom, path: path + [i], into: &out)
            if i < kept - 1 { out.append(Line(path: path, index: i, axis: axis, split: rect, at: at + size + divider / 2)) }
            at += size + divider
        }
    }

    /// Each of `saved`'s tiles paired with one tile now, by its id: first the pairs sharing most tabs,
    /// then, one tile left on each side, those two (a commentary swapped for another in its tile).
    /// Nil unless the tiles pair one to one: a tile made or gone since isn't the same arrangement.
    func pairing(with saved: Tiles) -> [String: Tile]? {
        let now = tiles, then = saved.tiles
        guard now.count == then.count, !now.isEmpty else { return nil }
        var out: [String: Tile] = [:]
        var taken = Set<Int>()
        let pairs = then.indices.flatMap { i in now.indices.map { j in
            (i: i, j: j, shared: Set(then[i].tabs).intersection(now[j].tabs).count)
        } }
        .filter { $0.shared > 0 }
        .sorted { ($0.shared, -$0.i, -$0.j) > ($1.shared, -$1.i, -$1.j) }
        for p in pairs where out[then[p.i].id] == nil && !taken.contains(p.j) {
            out[then[p.i].id] = now[p.j]
            taken.insert(p.j)
        }
        let leftThen = then.filter { out[$0.id] == nil }
        let leftNow = now.indices.filter { !taken.contains($0) }
        if leftThen.count == 1, leftNow.count == 1 { out[leftThen[0].id] = now[leftNow[0]] }
        return out.count == then.count ? out : nil
    }

    /// `saved`'s arrangement (where each tile stood, its size, its id), with each tile's tabs as they
    /// are now: their order, what's in front, a tab opened, closed or moved between tiles meanwhile
    /// (lane turn-keeps-tiles: a tab opened upright made the turn back rebuild every tile). Nil when
    /// the tiles don't pair with `saved`'s (`pairing`).
    func arranged(as saved: Tiles) -> Tiles? {
        guard let pairs = pairing(with: saved) else { return nil }
        func put(_ node: Node) -> Node {
            if let tile = node.tile {
                guard let now = pairs[tile.id] else { return node }
                var kept = now; kept.id = tile.id
                return .leaf(kept)
            }
            return .split(node.axis ?? .columns, (node.children ?? []).map(put), node.shares ?? [])
        }
        var out = self
        out.root = put(saved.root)
        out.alone = nil  // it names a tile by its id, and these ids are the arrangement's
        if let front = activeTile, let there = pairs.first(where: { $0.value.id == front.id }) { out.active = there.key }
        return out
    }

    /// A tab waiting in a tile hidden by Hide Other Tiles.
    func hides(_ tab: String) -> Bool {
        guard let alone, let holder = tile(holding: tab) else { return false }
        return holder.id != alone
    }

    /// The split at `path` (child indexes from the root), if there is one.
    func node(at path: [Int]) -> Node? {
        var node = root
        for i in path {
            guard let kids = node.children, kids.indices.contains(i) else { return nil }
            node = kids[i]
        }
        return node.axis == nil ? nil : node
    }

    /// Hide Other Tiles: the tile alone in the window, or (alone already) the tiles back as they
    /// were. Only while there are two or more tiles.
    mutating func toggleAlone(_ id: String? = nil) {
        if alone != nil { alone = nil; return }
        let id = id ?? active
        guard tiles.count > 1, tiles.contains(where: { $0.id == id }) else { return }
        alone = id
        activate(id)
    }

    // MARK: Arrange

    /// View › Arrange: the tiles to deal the open tabs into.
    enum Arrangement: String, CaseIterable, Identifiable, Codable {
        case one, twoSideBySide, twoStacked, three, four, twoOverOne
        var id: String { rawValue }
        var name: String {
            switch self {
            case .one: "One Tile"
            case .twoSideBySide: "Two Side by Side"
            case .twoStacked: "Two Stacked"
            case .three: "Three: One Beside Two"
            case .four: "Four"
            case .twoOverOne: "Two Over One"
            }
        }
        var count: Int {
            switch self {
            case .one: 1
            case .twoSideBySide, .twoStacked: 2
            case .three, .twoOverOne: 3
            case .four: 4
            }
        }
        var symbol: String {
            switch self {
            case .one: "rectangle"
            case .twoSideBySide: "rectangle.split.2x1"
            case .twoStacked: "rectangle.split.1x2"
            case .three: "rectangle.split.3x1"
            case .four: "rectangle.split.2x2"
            case .twoOverOne: "rectangle.split.1x2"
            }
        }
    }

    /// The tabs dealt into an arrangement's tiles: the Bibles together and first, then each tile's
    /// front tab (what's on screen stays on screen), then the rest in strip order; Notes in the last
    /// tile. The active tab stays active.
    func arranged(_ arrangement: Arrangement) -> Tiles {
        let keep = activeFront
        // Groups to deal: the Bibles as one, the study column last.
        var groups: [[String]] = []
        let bibles = allTabs.filter(Tab.isBible)
        let fronts = self.fronts
        let order = bibles + fronts + allTabs.filter { !fronts.contains($0) }
        for tab in order where !groups.contains(where: { $0.contains(tab) }) {
            if Tab.isBible(tab) { groups.append(bibles) } else { groups.append([tab]) }
        }
        let study = groups.firstIndex { $0 == [Tab.study] }.map { groups.remove(at: $0) }
        let n = max(1, min(arrangement.count, groups.count + (study == nil ? 0 : 1)))
        var buckets = Array(repeating: [String](), count: n)
        let dealt = study == nil ? n : max(1, n - 1)
        for (i, g) in groups.enumerated() { buckets[i < dealt ? i : (dealt - 1)] += g }
        if let study { buckets[n - 1] += study }
        let made = buckets.filter { !$0.isEmpty }.map { Tile(tabs: $0, front: $0.first { fronts.contains($0) } ?? $0.first) }
        let nodes = made.map(Node.leaf)
        let root: Node
        switch (arrangement, nodes.count) {
        case (_, 1): root = nodes[0]
        case (.twoStacked, 2): root = .split(.rows, nodes)
        case (.three, 3): root = .split(.columns, [nodes[0], .split(.rows, [nodes[1], nodes[2]])], [0.55, 0.45])
        case (.twoOverOne, 3): root = .split(.rows, [.split(.columns, [nodes[0], nodes[1]]), nodes[2]], [0.6, 0.4])
        case (.four, 4): root = .split(.columns, [.split(.rows, [nodes[0], nodes[2]]), .split(.rows, [nodes[1], nodes[3]])])
        default: root = .split(.columns, nodes)
        }
        var out = Tiles(root: root)
        out.lastReading = nil
        if let keep { out.select(keep) }
        return out
    }

    // MARK: Room

    /// Each tile's rectangle in `size`, by shares, the dividers between them taken out.
    func frames(in size: CGSize) -> [String: CGRect] {
        var out: [String: CGRect] = [:]
        Self.place(root, in: CGRect(origin: .zero, size: size), into: &out)
        return out
    }

    /// The tiles as drawn in `size`: a split whose tiles wouldn't have their room (280 points
    /// wide, the Bible's 440, 220 high) has its last tiles folded into the one before (their tabs
    /// joining its strip, its front kept); a compact window (`single`) shows the active tile alone
    /// with every tab. Never saved: the tiles come back when there's room.
    func shown(in size: CGSize, single: Bool = false) -> Tiles {
        if !single, let alone, tiles.count > 1, let tile = tiles.first(where: { $0.id == alone }) {
            // Hide Other Tiles: this tile alone, with its own tabs; the others wait as they are.
            var out = self
            out.root = .leaf(tile)
            out.active = tile.id
            return out
        }
        if single || tiles.count == 1 {
            guard tiles.count > 1 else { return self }
            let into = activeTile ?? tiles[0]
            var all = into.tabs
            for t in tiles where t.id != into.id { all += t.tabs }
            var tile = Tile(id: into.id, tabs: all, front: into.front)
            tile.recent = into.recent
            var out = self
            out.root = .leaf(tile)
            out.active = tile.id
            return out
        }
        var out = self
        out.root = Self.fold(root, in: size)
        if !out.tiles.contains(where: { $0.id == active }), let front = activeFront,
           let holder = out.tiles.first(where: { $0.tabs.contains(front) }) {
            // The active tile folded into a neighbour: that one is active, with the same front (a
            // folded tab clicked comes forward; Codex, branch round 1).
            out.active = holder.id
            out.update(holder.id) { t in
                t.front = front
                t.recent = [front] + t.recent.filter { $0 != front }
            }
        }
        return out
    }

    /// How wide a tile must be: the Bible's page needs 440 for its reading measure, Notes 300.
    func minWidth(of tile: Tile) -> CGFloat { Self.minWidth(of: tile) }

    /// How wide a tile must be, by every tab it holds, not the one in front: tapping a tab must never
    /// fold the other tiles away (a Bible behind Today needed 280, in front 440; lane ipad-repair).
    static func minWidth(of tile: Tile) -> CGFloat {
        (tile.tabs + [tile.front].compactMap { $0 }).map { minWidth(front: $0) }.max() ?? minWidth
    }

    // MARK: Keeping it whole

    /// Empty tiles out, a split of one replaced by its child, a split inside one of the same axis
    /// flattened into it, shares summing to one, each tile's front one of its tabs, a tab in one
    /// tile only, the Bibles in one tile, the active tile one that's there.
    mutating func normalize() {
        var seen = Set<String>()
        root = Self.cleaned(root, seen: &seen) ?? .leaf(Tile(tabs: []))
        // The Bibles together, in the tile holding the first of them.
        let bibleTiles = tiles.filter { $0.tabs.contains(where: Tab.isBible) }
        if bibleTiles.count > 1 {
            let home = bibleTiles[0].id
            let strays = bibleTiles.dropFirst().flatMap { $0.tabs.filter(Tab.isBible) }
            for t in bibleTiles.dropFirst() { remove(t.tabs.filter(Tab.isBible), from: t.id) }
            update(home) { t in t.tabs.append(contentsOf: strays) }
            var again = Set<String>()
            root = Self.cleaned(root, seen: &again) ?? .leaf(Tile(tabs: []))
        }
        if !tiles.contains(where: { $0.id == active }) { active = tiles.first?.id ?? "" }
        if let last = lastReading, !tiles.contains(where: { $0.id == last }) { lastReading = nil }
        if let alone, tiles.count < 2 || !tiles.contains(where: { $0.id == alone }) { self.alone = nil }
    }

    // MARK: Helpers

    private mutating func update(_ id: String, _ change: (inout Tile) -> Void) {
        root = Self.map(root) { tile in
            guard tile.id == id else { return tile }
            var t = tile
            change(&t)
            return t
        }
    }

    private mutating func remove(_ tabs: [String], from id: String) {
        update(id) { t in
            t.tabs.removeAll { tabs.contains($0) }
            t.recent.removeAll { tabs.contains($0) }
            if let f = t.front, tabs.contains(f) {
                t.front = t.recent.first(where: t.tabs.contains) ?? t.tabs.first
            }
        }
    }

    private static func map(_ node: Node, _ f: (Tile) -> Tile) -> Node {
        if let tile = node.tile { return .leaf(f(tile)) }
        var n = node
        n.children = node.children?.map { map($0, f) }
        return n
    }

    private static func cleaned(_ node: Node, seen: inout Set<String>) -> Node? {
        if var tile = node.tile {
            tile.tabs = tile.tabs.filter { seen.insert($0).inserted }
            guard !tile.tabs.isEmpty else { return nil }
            if tile.front == nil || !tile.tabs.contains(tile.front!) { tile.front = tile.recent.first(where: tile.tabs.contains) ?? tile.tabs.first }
            tile.recent = tile.recent.filter(tile.tabs.contains)
            if let f = tile.front, tile.recent.first != f { tile.recent = [f] + tile.recent.filter { $0 != f } }
            return .leaf(tile)
        }
        guard let axis = node.axis, let children = node.children else { return nil }
        var kids: [Node] = [], shares: [Double] = []
        let given = node.shares ?? []
        for (i, child) in children.enumerated() {
            guard let c = cleaned(child, seen: &seen) else { continue }
            let share = i < given.count && given[i] > 0 ? given[i] : 1 / Double(children.count)
            if c.tile == nil, c.axis == axis, let inner = c.children {
                // Same axis inside: its children take this one's share between them.
                let innerShares = c.shares ?? Array(repeating: 1 / Double(inner.count), count: inner.count)
                kids += inner
                shares += innerShares.map { $0 * share }
            } else {
                kids.append(c)
                shares.append(share)
            }
        }
        guard !kids.isEmpty else { return nil }
        if kids.count == 1 { return kids[0] }
        let total = shares.reduce(0, +)
        return .split(axis, kids, shares.map { $0 / (total > 0 ? total : 1) })
    }

    private static func insert(_ new: Node, beside id: String, edge: Edge, in node: Node) -> Node? {
        if let tile = node.tile {
            guard tile.id == id else { return nil }
            return .split(edge.axis, edge.before ? [new, node] : [node, new])
        }
        guard let axis = node.axis, var children = node.children else { return nil }
        var shares = node.shares ?? Array(repeating: 1 / Double(children.count), count: children.count)
        for (i, child) in children.enumerated() {
            if child.tile?.id == id, axis == edge.axis {
                // Beside a tile in a split along the same axis: a sibling, sharing that tile's room.
                let half = shares[i] / 2
                shares[i] = half
                let at = edge.before ? i : i + 1
                children.insert(new, at: at)
                shares.insert(half, at: at)
                return .split(axis, children, shares)
            }
            if let replaced = insert(new, beside: id, edge: edge, in: child) {
                children[i] = replaced
                return .split(axis, children, shares)
            }
        }
        return nil
    }

    private static func reshare(_ node: Node, path: ArraySlice<Int>, shares: [Double]) -> Node {
        guard let children = node.children, let axis = node.axis else { return node }
        guard let i = path.first else {
            return children.count == shares.count ? .split(axis, children, shares) : node
        }
        guard children.indices.contains(i) else { return node }
        var kids = children
        kids[i] = reshare(children[i], path: path.dropFirst(), shares: shares)
        return .split(axis, kids, node.shares)
    }

    private static func place(_ node: Node, in rect: CGRect, into out: inout [String: CGRect]) {
        if let tile = node.tile {
            out[tile.id] = rect
            return
        }
        guard let axis = node.axis, let children = node.children, !children.isEmpty else { return }
        let shares = node.shares ?? Array(repeating: 1 / Double(children.count), count: children.count)
        let lines = divider * CGFloat(children.count - 1)
        let length = max(0, (axis == .columns ? rect.width : rect.height) - lines)
        var at = axis == .columns ? rect.minX : rect.minY
        for (i, child) in children.enumerated() {
            let share = i < shares.count ? shares[i] : 1 / Double(children.count)
            // The last child takes what's left, so rounding never leaves a gap.
            let size = i == children.count - 1 ? (axis == .columns ? rect.maxX : rect.maxY) - at : (length * share).rounded()
            let r = axis == .columns
                ? CGRect(x: at, y: rect.minY, width: size, height: rect.height)
                : CGRect(x: rect.minX, y: at, width: rect.width, height: size)
            place(child, in: r, into: &out)
            at += size + divider
        }
    }

    /// Folds a split's last children into the one before while they wouldn't have their room.
    private static func fold(_ node: Node, in size: CGSize) -> Node {
        guard let axis = node.axis, var children = node.children else { return node }
        var shares = node.shares ?? Array(repeating: 1 / Double(children.count), count: children.count)
        let length = axis == .columns ? size.width : size.height
        // Each child judged as it is, not with what's folded into it: as shownLines judges it.
        let asTheyAre = children
        while children.count > 1, zip(asTheyAre.prefix(children.count), shares).contains(where: { CGFloat($1) * length < needs($0, along: axis) }) {
            let last = children.removeLast()
            let share = shares.removeLast()
            shares[shares.count - 1] += share
            children[children.count - 1] = merge(last, into: children[children.count - 1])
        }
        let total = shares.reduce(0, +)
        let normal = shares.map { $0 / (total > 0 ? total : 1) }
        let sized = zip(children, normal).map { child, share in
            fold(child, in: axis == .columns ? CGSize(width: size.width * share, height: size.height)
                                             : CGSize(width: size.width, height: size.height * share))
        }
        return sized.count == 1 ? sized[0] : .split(axis, sized, normal)
    }

    /// The room a node needs along an axis: a tile its least (the Bible's 440, Notes' 300, 280; 220
    /// high); a split along the other axis its widest child's; along the same, the sum.
    static func needs(_ n: Node, along axis: Axis) -> CGFloat {
        if let t = n.tile { return axis == .columns ? Tiles.minWidth(of: t) : minHeight }
        let inner = (n.children ?? []).map { needs($0, along: axis) }
        return n.axis == axis ? inner.reduce(0, +) : (inner.max() ?? minWidth)
    }

    /// Every split's shares, in the tree's order: what fitting or a divider's drag changes.
    var allShares: [[Double]] { Self.shares(in: root) }

    private static func shares(in node: Node) -> [[Double]] {
        guard let kids = node.children else { return [] }
        return [node.shares ?? []] + kids.flatMap { shares(in: $0) }
    }

    /// Shares from `allShares` put back, if the tree is still that shape.
    mutating func restoreShares(_ saved: [[Double]]) {
        var left = saved[...]
        guard let node = Self.withShares(root, &left), left.isEmpty else { return }
        root = node
    }

    private static func withShares(_ node: Node, _ left: inout ArraySlice<[Double]>) -> Node? {
        guard let axis = node.axis, let kids = node.children else { return node }
        guard let shares = left.popFirst(), shares.isEmpty || shares.count == kids.count else { return nil }
        var made: [Node] = []
        for kid in kids {
            guard let done = withShares(kid, &left) else { return nil }
            made.append(done)
        }
        return .split(axis, made, shares)
    }

    /// Every split's shares made to give each child at least what it needs in `size`, where the
    /// split has room for them all (else left as they are: those tiles fold, as before): a child
    /// short of its least is raised to it, the room coming from the others' room above theirs, in
    /// proportion. Children of a split are fitted in the room they then get.
    mutating func fit(in size: CGSize) {
        root = Self.fitted(root, in: size)
    }

    private static func fitted(_ node: Node, in size: CGSize) -> Node {
        guard let axis = node.axis, let kids = node.children, kids.count > 1 else { return node }
        let given = node.shares ?? Array(repeating: 1 / Double(kids.count), count: kids.count)
        let total = given.reduce(0, +)
        var shares = given.map { $0 / (total > 0 ? total : 1) }
        // The room as `place` deals it: the lines between the children taken out first.
        let length = Double(max(1, (axis == .columns ? size.width : size.height) - divider * CGFloat(kids.count - 1)))
        let least = kids.map { Double(fitNeeds($0, along: axis)) / length }
        // A little play for rounding (Codex, tiles-fit round 2: 1117 points summed to 1.0000000000000002).
        if least.reduce(0, +) <= 1 + 1e-9, zip(shares, least).contains(where: { $0 < $1 }) {
            var raised = zip(shares, least).map { max($0, $1) }
            let excess = raised.reduce(0, +) - 1
            let spare = zip(raised, least).map { $0 - $1 }
            let allSpare = spare.reduce(0, +)
            if allSpare > 0 { raised = zip(raised, spare).map { $0 - excess * $1 / allSpare } }
            shares = raised
        }
        let fittedKids = zip(kids, shares).map { kid, share in
            fitted(kid, in: axis == .columns ? CGSize(width: CGFloat(length * share), height: size.height)
                                             : CGSize(width: size.width, height: CGFloat(length * share)))
        }
        return .split(axis, fittedKids, shares)
    }

    /// The room a node needs along an axis once fitted: `needs`, with the lines between a split's
    /// children counted (Codex, tiles-fit round 1: a stack's inner line left Notes a point short).
    static func fitNeeds(_ n: Node, along axis: Axis) -> CGFloat {
        if let t = n.tile { return axis == .columns ? Tiles.minWidth(of: t) : minHeight }
        let inner = (n.children ?? []).map { fitNeeds($0, along: axis) }
        guard n.axis == axis else { return inner.max() ?? minWidth }
        return inner.reduce(0, +) + divider * CGFloat(max(0, inner.count - 1))
    }

    /// The least room a node takes along an axis without any tile in it folding, by its own shares
    /// (a drag's stop): a tile its least; a split along the axis its child that needs most for its
    /// share (a 30% child of 280 needs 933); along the other, its widest child's. Codex's branch
    /// review of lane Write on the Bible: the plain sum let a 30/70 stack fold its smaller tile.
    static func least(_ n: Node, along axis: Axis) -> CGFloat {
        if let t = n.tile { return axis == .columns ? Tiles.minWidth(of: t) : minHeight }
        let kids = n.children ?? []
        guard !kids.isEmpty else { return axis == .columns ? minWidth : minHeight }
        guard n.axis == axis else { return kids.map { least($0, along: axis) }.max() ?? 0 }
        let shares = n.shares ?? Array(repeating: 1 / Double(kids.count), count: kids.count)
        let total = shares.reduce(0, +)
        return zip(kids, shares).map { kid, share in
            least(kid, along: axis) / CGFloat(max(share / (total > 0 ? total : 1), 0.001))
        }.max() ?? 0
    }

    /// A folded node's tabs joined to the last tile of `node`, its front kept.
    private static func merge(_ folded: Node, into node: Node) -> Node {
        let tabs = folded.tiles.flatMap(\.tabs)
        guard let lastID = node.tiles.last?.id else { return node }
        return map(node) { tile in
            guard tile.id == lastID else { return tile }
            var t = tile
            t.tabs += tabs.filter { !t.tabs.contains($0) }
            return t
        }
    }
}
