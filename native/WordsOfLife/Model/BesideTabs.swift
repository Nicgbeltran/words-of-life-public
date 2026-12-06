import Foundation

// The tabs beside the text (docs/lanes/beside-tabs.md), as Logos keeps panels in a tile: any number
// of things open there (commentaries, books, Every work, his handwriting, a sermon's outline), one or
// two of them showing at once, each with its link to the Bible. Before this the column held one or
// two "columns" (`besideColumns`) and whatever else he had open was gone when he chose another; now
// choosing another opens it as a tab and the others wait in the strip.
//
// One strip for every tab rather than a strip per side: there are only ever two sides, and a phone's
// width has room for one strip. The tabs showing are `shown` (the first on the left, or on top); a
// tab chosen in the strip shows on the side that has the focus (`active`), or takes the focus if it's
// showing already. `besideColumns` (the old API, which ops, arrangements, debug steps and tests use)
// is `shown`: setting it re-tiles, showing exactly those and keeping every other tab open.
//
// What it isn't: sizes (ReaderLayout's shares, this device's preferences) or where it goes (beside or
// below the text: the reader's offered width, or `AppModel.besideBelow`). Each view lays the tabs out
// from the room it's given; nothing here depends on how big anything drew.

struct BesideTabs: Codable, Equatable {
    struct Tab: Codable, Hashable, Identifiable {
        /// A column's ID, as `besideColumns` held them: a commentary's source ("matthew-henry",
        /// "vault-…", "spurgeon-…"), "every-work", a book ("book:<resource>"), "handwriting:…", "outline:…".
        var id: String
        /// Follows the Bible's reading (Logos's link set A): a commentary keeps the verse being read at
        /// its top, a book turns with the Bible and leads it. Unlinked, it stays where it is.
        var linked = true
    }

    /// Every tab, in the strip's order.
    private(set) var tabs: [Tab] = []
    /// The tabs showing: one, or two side by side (or taking turns where there isn't room), by ID.
    private(set) var shown: [String] = []
    /// Which of `shown` has the focus: a tab chosen in the strip shows there.
    private(set) var active = 0

    /// The most tabs kept (the oldest not showing go first).
    static let most = 24

    init(tabs: [Tab] = [], shown: [String] = [], active: Int = 0) {
        self.tabs = tabs
        self.shown = shown
        self.active = active
        normalize()
    }

    /// From what was saved: the tabs (nil before there were any, when the shown columns are all of
    /// them), the shown columns, the unlinked tabs (nil before tabs had links of their own: then every
    /// one follows as the old "Follow your reading" said), the focus.
    static func restored(tabs saved: [String]?, shown: [String], unlinked: [String]?, active: Int, follow: Bool) -> BesideTabs {
        let ids = (saved ?? []) + shown
        let off = Set(unlinked ?? [])
        let all = ids.map { Tab(id: $0, linked: unlinked == nil ? follow : !off.contains($0)) }
        return BesideTabs(tabs: all, shown: shown, active: active)
    }

    /// The book a column holds: "book:<resource>" (BookSession's columns), or a book's resource
    /// itself ("book:institutes", "vault:…", "commentary:jfb", as ops and arrangements name them).
    static func book(_ column: String) -> Reading.BookID? {
        if column.hasPrefix("book:"), let id = Reading.BookID(resource: String(column.dropFirst(5))) { return id }
        return Reading.BookID(resource: column)
    }

    /// The column for something to open beside the text: a book's is "book:<resource>"; a
    /// commentary's ID, "every-work", his handwriting's or an outline's stays as it is.
    static func column(for id: String) -> String {
        book(id).map { "book:" + $0.resource } ?? id
    }

    // MARK: Reading it

    var isEmpty: Bool { tabs.isEmpty }
    var ids: [String] { tabs.map(\.id) }
    var activeID: String? { shown.indices.contains(active) ? shown[active] : shown.first }
    var unlinked: [String] { tabs.filter { !$0.linked }.map(\.id) }

    func tab(_ id: String) -> Tab? { tabs.first { $0.id == id } }
    func contains(_ id: String) -> Bool { tabs.contains { $0.id == id } }
    func isLinked(_ id: String) -> Bool { tab(id)?.linked ?? true }
    /// Where a tab shows: 0 (left or top), 1 (right or bottom), nil when it's waiting in the strip.
    func side(of id: String) -> Int? { shown.firstIndex(of: id) }

    // MARK: Changing it

    /// Opens a column as a tab (after the tab with the focus, if it isn't open yet) and shows it: on
    /// the side with the focus, or beside the one showing (`split`).
    mutating func open(_ id: String, linked: Bool, split: Bool = false) {
        guard !id.isEmpty else { return }
        if !contains(id) {
            let after = activeID.flatMap { a in tabs.firstIndex { $0.id == a } }
            tabs.insert(Tab(id: id, linked: linked), at: after.map { $0 + 1 } ?? tabs.endIndex)
        }
        if split { showBeside(id) } else { select(id) }
        normalize()
    }

    /// A tab chosen in the strip: one showing takes the focus; another shows where the focus is.
    mutating func select(_ id: String) {
        guard contains(id) else { return }
        if let side = side(of: id) {
            active = side
        } else if shown.isEmpty {
            shown = [id]
            active = 0
        } else {
            shown[min(active, shown.count - 1)] = id
        }
    }

    /// Exactly these showing (one, or two side by side), the first with the focus; new ones open as
    /// tabs, and every other tab stays open. The old `besideColumns = […]`.
    mutating func show(_ ids: [String], linked: (String) -> Bool = { _ in true }) {
        var wanted: [String] = []
        for id in ids where !id.isEmpty && !wanted.contains(id) { wanted.append(id) }
        wanted = Array(wanted.prefix(2))
        guard !wanted.isEmpty else { return }
        for id in wanted where !contains(id) {
            let after = activeID.flatMap { a in tabs.firstIndex { $0.id == a } }
            tabs.insert(Tab(id: id, linked: linked(id)), at: after.map { $0 + 1 } ?? tabs.endIndex)
        }
        shown = wanted
        active = 0
        normalize()
    }

    /// Shows a tab beside the one with the focus (two showing). Showing already: nothing changes.
    mutating func showBeside(_ id: String) {
        guard contains(id), side(of: id) == nil else { return }
        if shown.isEmpty {
            shown = [id]
            active = 0
        } else if shown.count == 1 {
            shown.append(id)
            active = 1
        } else {
            let other = active == 0 ? 1 : 0
            shown[other] = id
            active = other
        }
    }

    /// A tab put on a side (dropped there): it shows there with the focus, swapping with the other
    /// side if it was showing there; side 1 with one showing splits.
    mutating func place(_ id: String, side: Int) {
        guard contains(id), side >= 0 else { return }
        if let at = self.side(of: id) {
            if at != side, shown.count == 2 { shown.swapAt(0, 1) }
            active = min(side, shown.count - 1)
        } else if side < shown.count {
            shown[side] = id
            active = side
        } else {
            showBeside(id)
        }
    }

    /// Whether `toOtherSide` can do anything for this tab.
    func canMoveToOtherSide(_ id: String) -> Bool {
        guard contains(id) else { return false }
        if side(of: id) == nil || shown.count == 2 { return true }
        return tabs.count > 1
    }

    /// The tab to the other side: two showing swap places; one showing splits, the tab moving to the
    /// right and the nearest other tab taking its place; one waiting shows beside the one with the focus.
    mutating func toOtherSide(_ id: String) {
        guard contains(id) else { return }
        guard let side = side(of: id) else { showBeside(id); return }
        if shown.count == 2 {
            shown.swapAt(0, 1)
            active = side == 0 ? 1 : 0
            return
        }
        guard let other = nearest(to: id, excluding: [id]) else { return }
        shown = [other, id]
        active = 1
    }

    /// One showing again: the one with the focus (the other stays open in the strip).
    mutating func unsplit() {
        guard shown.count == 2 else { return }
        shown = [shown[min(active, 1)]]
        active = 0
    }

    /// Closes a tab. Showing, its place goes to the nearest tab not showing on the other side, or the
    /// other side has it all. False when no tab is left.
    @discardableResult
    mutating func close(_ id: String) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return !tabs.isEmpty }
        if let side = side(of: id) {
            let other = shown.count == 2 ? shown[side == 0 ? 1 : 0] : nil
            let next = nearest(to: id, excluding: [id] + (other.map { [$0] } ?? []))
            if let next {
                shown[side] = next
            } else {
                shown.remove(at: side)
                active = 0
            }
        }
        tabs.remove(at: index)
        normalize()
        return !tabs.isEmpty
    }

    /// Closes every tab but this one, which shows alone.
    mutating func closeOthers(_ id: String) {
        guard let keep = tab(id) else { return }
        tabs = [keep]
        shown = [id]
        active = 0
    }

    /// Closes the tabs a test picks (his handwriting, an outline, once they close).
    mutating func close(where test: (String) -> Bool) {
        for id in ids where test(id) { close(id) }
    }

    /// Moves a tab in the strip, before another (nil: to the end).
    mutating func move(_ id: String, before target: String?) {
        guard id != target, let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: from)
        let to = target.flatMap { t in tabs.firstIndex { $0.id == t } } ?? tabs.endIndex
        tabs.insert(tab, at: to)
    }

    /// Another source in a tab's place (its source chosen in the column): the same tab, its place in
    /// the strip, link and side kept. Open already, that one shows there instead.
    mutating func replace(_ old: String, with new: String) {
        guard !new.isEmpty, old != new, let index = tabs.firstIndex(where: { $0.id == old }) else { return }
        if contains(new) {
            if let at = side(of: old), side(of: new) == nil { shown[at] = new; active = at }
            else { select(new) }
            return
        }
        tabs[index].id = new
        if let at = side(of: old) { shown[at] = new }
        normalize()
    }

    mutating func setLinked(_ id: String, _ linked: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].linked = linked
    }

    /// Every tab's link at once (an older arrangement's one "Follow your reading").
    mutating func setAllLinked(_ linked: Bool, where test: (String) -> Bool = { _ in true }) {
        for i in tabs.indices where test(tabs[i].id) { tabs[i].linked = linked }
    }

    /// The next (or previous) tab in the strip after the one with the focus (⌃Tab, ⌃⇧Tab), round
    /// to the start: it shows where the focus is, or takes the focus where it's showing already.
    mutating func step(_ by: Int) {
        guard !tabs.isEmpty else { return }
        let here = activeID.flatMap { a in tabs.firstIndex { $0.id == a } } ?? 0
        let n = tabs.count
        select(tabs[((here + by) % n + n) % n].id)
    }

    /// The tab nearest to one in the strip (after it first), not one of `excluding`.
    private func nearest(to id: String, excluding: [String]) -> String? {
        guard let at = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let order = Array(tabs[(at + 1)...]) + tabs[..<at].reversed()
        return order.first { !excluding.contains($0.id) }?.id
    }

    /// No empty or repeated tabs, the showing ones among them (two at most, one when they're the
    /// same), something showing while there are tabs, the focus on one showing, and no more than
    /// `most` tabs (the oldest not showing go).
    private mutating func normalize() {
        var seen = Set<String>()
        tabs = tabs.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        var visible: [String] = []
        for id in shown where seen.contains(id) && !visible.contains(id) { visible.append(id) }
        shown = Array(visible.prefix(2))
        while tabs.count > Self.most, let drop = tabs.firstIndex(where: { !shown.contains($0.id) }) { tabs.remove(at: drop) }
        if shown.isEmpty, let first = tabs.first { shown = [first.id] }
        active = shown.isEmpty ? 0 : min(max(0, active), shown.count - 1)
    }
}

/// The stock arrangements (Logos's tile arrangements): they re-tile what's open, opening and closing
/// nothing.
enum BesideTiling: String, CaseIterable, Identifiable {
    /// The Bible alone (the tabs stay open, put away).
    case bible
    /// The Bible and one tab beside it (or below it where there isn't room).
    case beside
    /// The Bible and two tabs side by side.
    case two
    /// The Bible and one tab below it, whatever the room.
    case below

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bible: "The Bible Alone"
        case .beside: "The Bible and One Beside"
        case .two: "The Bible and Two Side by Side"
        case .below: "The Bible and One Below"
        }
    }

    var symbol: String {
        switch self {
        case .bible: "rectangle"
        case .beside: "rectangle.split.2x1"
        case .two: "rectangle.split.3x1"
        case .below: "rectangle.split.1x2"
        }
    }
}

extension AppModel {
    // MARK: The tabs beside the text

    /// The preferences the tabs are kept in (this device's; the first window's only, so another
    /// window's tabs never become the ones the app reopens with).
    enum BesideKeys {
        static let shown = "besideColumns", tabs = "besideTabs", unlinked = "besideUnlinked", active = "besideActive"
        static let below = "besideBelow", follow = "besideFollow"
        /// Sizes (CommentaryBeside's @AppStorage, in `AppModel.viewDefaults`): shares of the room offered.
        static let share = "besideShare", split = "besideSplit", heightShare = "besideHeightShare", legacyWidth = "besideWidth"
        /// The tapped word's panel at the column's top (decision 108): its share of the column's height.
        static let wordShare = "besideWordShare"
    }

    /// The tabs as this device last had them (`besideColumns` alone, from before there were tabs).
    static func restoredBesideTabs(_ defaults: UserDefaults = .standard) -> BesideTabs {
        let shown = defaults.stringArray(forKey: BesideKeys.shown)
            ?? [defaults.string(forKey: "nativeCommentary") ?? "matthew-henry"]
        let follow = (viewDefaults.object(forKey: BesideKeys.follow) ?? defaults.object(forKey: BesideKeys.follow)) as? Bool ?? true
        return BesideTabs.restored(tabs: defaults.stringArray(forKey: BesideKeys.tabs), shown: shown,
                                   unlinked: defaults.stringArray(forKey: BesideKeys.unlinked),
                                   active: defaults.integer(forKey: BesideKeys.active), follow: follow)
    }

    func saveBesideTabs() {
        guard Self.keepsViewSettings, slot == 0 else { return }
        let d = UserDefaults.standard
        d.set(columnTabs.shown, forKey: BesideKeys.shown)
        d.set(columnTabs.ids, forKey: BesideKeys.tabs)
        d.set(Self.columnsAreTabs ? columnTabs.unlinked : besideUnlinked, forKey: BesideKeys.unlinked)
        d.set(columnTabs.active, forKey: BesideKeys.active)
    }

    /// The tabs that stay where they are: a book's own link (BookSession) where it's open.
    var besideUnlinked: [String] {
        besideTabs.tabs.filter { !isBesideLinked($0.id) }.map(\.id)
    }

    /// A new tab's link: a book as it usually opens (Reading's `follows`), anything else linked.
    func defaultLink(_ id: String) -> Bool {
        if id.hasPrefix("book:"), let book = BesideTabs.book(id) { return shelf.follows(book) }
        return true
    }

    /// Whether a tab follows the Bible: a book's own session where it has one.
    func isBesideLinked(_ id: String) -> Bool {
        if let session = besideBooks[id] { return session.linked }
        return besideTabs.isLinked(id)
    }

    /// His handwriting or a sermon's outline: personal, read where it is, never "following" anything.
    static func besideHasLink(_ id: String) -> Bool { !OutlineColumn.isPersonal(id) }

    /// Opens a column as a tab beside the text and shows it (on the side with the focus, or beside
    /// the one showing), opening the column if it was put away.
    func openBesideTab(_ id: String, split: Bool = false) {
        closeWordStudyPopup()
        // A book isn't a tab beside the text any more: a tile at the Bible's right (decision 118).
        if let book = BesideTabs.book(id) {
            openBook(book, placement: .beside)
            return
        }
        besideTabs.open(id, linked: besideTabs.tab(id)?.linked ?? defaultLink(id), split: split)
        // On the Mac and the iPad an explicit open brings its tab forward, even one behind the Bible
        // (a link change leaves the fronts; Codex, E3 round 2); it's open, so nothing more to show.
        if Self.columnsAreTabs { revealColumnTab(id) } else { besideOpen = true }
        if let start = selection?.start { readingVerse = start }
    }

    func selectBesideTab(_ id: String) {
        besideTabs.select(id)
        if Self.columnsAreTabs { revealColumnTab(id) } else { besideOpen = true }
    }

    /// Closes a tab (a book's place in it is kept, as a book tab's is). The last one closes the column.
    func closeBesideTab(_ id: String) {
        let personal = OutlineColumn.isPersonal(id)
        let left = besideTabs.close(id)
        besideBooks[id] = nil
        if personal { forgetPersonalColumn() }
        // The iPhone's column goes, the usual commentary waiting (on the Mac and the iPad the last
        // tab closed is all: nothing's left open).
        if !left, !Self.columnsAreTabs {
            besideTabs.show([Self.usualCommentary])
            besideOpen = false
        }
    }

    func closeOtherBesideTabs(_ id: String) {
        for other in besideTabs.ids where other != id { besideBooks[other] = nil }
        if besideTabs.ids.contains(where: OutlineColumn.isPersonal), !OutlineColumn.isPersonal(id) { forgetPersonalColumn() }
        besideTabs.closeOthers(id)
    }

    /// His handwriting or an outline was closed some other way than its own ×: what was beside the
    /// text before it no longer comes back over what he chose since.
    func forgetPersonalColumn() {
        defaults.removeObject(forKey: "besideBeforeHandwriting")
        defaults.removeObject(forKey: "besideOpenBeforeHandwriting")
    }

    func setBesideLink(_ id: String, _ linked: Bool) {
        besideTabs.setLinked(id, linked)
        if let session = besideBooks[id] {
            session.linked = linked
            session.lastLed = nil
        }
        // Linked again: it turns to where the Bible is.
        if linked, let session = besideBooks[id] {
            session.movedAt = .distantPast
            follow(session, to: PassageRef(book: location.book, chapter: location.chapter, verse: readingVerse ?? 1))
        }
    }

    /// The next or previous tab (⌃Tab, ⌃⇧Tab, ⇧⌘], ⇧⌘[), opening the column if it was put away.
    func stepBesideTab(_ by: Int) {
        guard !besideTabs.isEmpty else { return }
        if besideOpen { besideTabs.step(by) }
        besideOpen = true
    }

    /// The tab with the focus closed (⌃W).
    func closeActiveBesideTab() {
        guard besideOpen, let id = besideTabs.activeID else { return }
        closeBesideTab(id)
    }

    /// The commentary the column opens with when nothing else is open.
    static var usualCommentary: String {
        let chosen = viewDefaults.string(forKey: "nativeCommentary") ?? UserDefaults.standard.string(forKey: "nativeCommentary") ?? ""
        return chosen.isEmpty || chosen == EveryWork.columnID || chosen == VerseByVerse.columnID ? "matthew-henry" : chosen
    }

    /// A stock arrangement: re-tiles what's open (nothing opens or closes). Two side by side with
    /// only one tab open does nothing and says false (the view offers a second to choose).
    @discardableResult
    func tile(_ tiling: BesideTiling) -> Bool {
        // The Mac and the iPad: the column's tabs in the tiles, moved for real (Codex, E3 round 1).
        if Self.columnsAreTabs {
            switch tiling {
            case .bible: besideOpen = false
            case .beside, .below:
                besideOpen = true
                guard joinColumnTiles() else { return false }
                moveColumnTiles(below: tiling == .below)
                besideBelow = tiling == .below
                return tiling == .below ? columnTilesBelow : !columnTilesBelow
            case .two:
                let ids = besideTabs.ids.filter(Self.besideHasLink)
                guard ids.count > 1 else { return false }
                var column = besideTabs
                let here = column.activeID.flatMap { ids.contains($0) ? $0 : nil } ?? ids[0]
                let other = ids.first { $0 != here } ?? ids[1]
                column.show([here, other])
                placeColumns(column)
            }
            return true
        }
        switch tiling {
        case .bible:
            besideOpen = false
        case .beside, .below:
            besideTabs.unsplit()
            besideBelow = tiling == .below
            besideOpen = true
        case .two:
            guard besideTabs.tabs.count > 1 else { return false }
            if besideTabs.shown.count < 2, let here = besideTabs.activeID {
                let ids = besideTabs.ids
                let at = ids.firstIndex(of: here) ?? 0
                besideTabs.showBeside(ids[at + 1 < ids.count ? at + 1 : max(0, at - 1)])
            }
            besideBelow = false
            besideOpen = true
        }
        return true
    }

    /// Which stock arrangement the window is in now, if any.
    var tiling: BesideTiling {
        guard besideOpen else { return .bible }
        if Self.columnsAreTabs {
            if besideTabs.shown.filter(Self.besideHasLink).count > 1 { return .two }
            return columnTilesBelow ? .below : .beside
        }
        if besideTabs.shown.count > 1 { return .two }
        return besideBelow ? .below : .beside
    }

    /// A tab's name in the strip and in menus: a commentary's short name, a book's title (a
    /// commentary read through by its author), Every work, his handwriting, an outline.
    func besideTabTitle(_ id: String) -> String {
        if id == EveryWork.columnID { return "Every source on this verse" }
        if id == VerseByVerse.columnID { return "Verse by verse" }
        if HandwritingColumn.parse(id) != nil { return "Your handwriting" }
        if OutlineColumn.parse(id) != nil { return "Sermon outline" }
        if let book = BesideTabs.book(id), let info = shelf.info(book) {
            return info.kind == .commentary && !info.author.isEmpty ? info.author : info.title
        }
        // A source's name doesn't change: looked up once (the strip draws on every chapter turned).
        if let known = BesideTabTitles.names[id] { return known }
        let sources = openLibrary.sources(kind: "commentary") + [Sermons.expositions, Sermons.preached]
        let name = sources.first { $0.id == id }?.short ?? VaultData.column.first { $0.id == id }?.short ?? id
        if name != id { BesideTabTitles.names[id] = name }
        return name
    }
}

/// The tabs' names as looked up (sources' names, which a launch doesn't change).
@MainActor
enum BesideTabTitles {
    static var names: [String: String] = [:]
}

/// Claude's op for the tabs beside the text (docs/claude-ops.md): `{"op": "beside", "tab": id}` opens
/// a column as a tab and shows it (`"split": true` beside the one showing), with `"close": true`
/// closes it, with `"linked": false` (or true) unlinks (links) it; `{"op": "beside", "tile": …}`
/// re-tiles what's open (`bible`, `beside`, `two`, `below`). The window's view only: nothing in the
/// study changes, and a tab closed opens again as it was.
extension ClaudeOps {
    func besideStep(_ op: [String: Any], step: StepMaker, skip: (String) -> Step,
                    did: @escaping (String, [String: String]) -> Outcome) throws -> Step {
        func text(_ key: String) -> String? {
            guard let value = op[key], !(value is NSNull) else { return nil }
            let t = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let name = text("tile") {
            guard let tiling = BesideTiling(rawValue: name) else {
                throw Problem.message("“tile”: bible, beside, two (side by side) or below")
            }
            if tiling == .two, model.besideTabs.tabs.count < 2 { throw Problem.message("Two side by side needs two tabs open beside the text") }
            if model.tiling == tiling, tiling != .two || model.besideTabs.shown.count == 2 { return skip("The window is arranged so already") }
            return step("Arrange the window: \(tiling.title.lowercased())") {
                guard model.tile(tiling) else {
                    throw Problem.message("The commentary’s tabs couldn’t be put \(tiling == .below ? "below" : "beside") the Bible (the window holds six tiles)")
                }
                return did("Arranged the window: \(tiling.title.lowercased())", [:])
            }
        }
        guard let given = text("tab") else {
            throw Problem.message("Give the tab (“tab”: a commentary's ID such as matthew-henry, every-work, verse-by-verse, or a book as book:…) or “tile”")
        }
        let open = model.besideTabs.ids
        var id = BesideTabs.column(for: given)
        if !open.contains(id) {
            // Open already under another name? A commentary's short name or a book's title.
            if let found = open.first(where: { StudyActions.nameKey(model.besideTabTitle($0)) == StudyActions.nameKey(given) }) {
                id = found
            } else if let book = BesideTabs.book(given) {
                guard model.shelf.info(book) != nil else { throw Problem.message("“\(given)” isn’t a book here") }
            } else if id != EveryWork.columnID, id != VerseByVerse.columnID {
                let known = Set(model.allColumnSources(book: model.location.book, chapter: model.location.chapter).map(\.id))
                guard known.isEmpty || known.contains(id) else {
                    throw Problem.message("“\(given)” isn’t a commentary here (an ID such as matthew-henry, every-work, verse-by-verse, or a book as book:…)")
                }
            }
        }
        let name = model.besideTabTitle(id)
        // A book opens in a tile at the Bible's right, not beside the text (decision 118; Codex,
        // branch round 1); closing one closes its tab.
        if let book = BesideTabs.book(id), !open.contains(id) {
            if op["close"] as? Bool == true {
                guard model.tiles.contains(book.resource) else { return skip("“\(name)” isn’t open") }
                return step("Close the tab “\(name)”") {
                    model.closeBook(book)
                    return did("Closed the tab “\(name)” (its place is kept)", ["tab": book.resource])
                }
            }
            let linked = op["linked"] as? Bool
            // Open already: its link changed in place, or nothing to do (Codex, tiles round 2).
            if let linked, model.tiles.contains(book.resource), let session = model.session(tab: book.resource) {
                if session.linked == linked { return skip("“\(name)” is \(linked ? "linked" : "unlinked") already") }
                return step("\(linked ? "Link" : "Unlink") “\(name)”") {
                    session.linked = linked
                    session.lastLed = nil
                    return did(linked ? "“\(name)” follows the Bible's reading" : "“\(name)” stays where it is", ["tab": book.resource])
                }
            }
            if model.onScreen(book), linked == nil { return skip("“\(name)” is open in a tile already") }
            return step("Open “\(name)” in a tile at the Bible's right") {
                model.openBook(book, placement: .beside)
                if let linked { model.session(for: book)?.linked = linked }
                return did("Opened “\(name)” in a tile at the Bible's right", ["tab": book.resource])
            }
        }
        if op["close"] as? Bool == true {
            guard open.contains(id) else { return skip("“\(name)” isn’t open beside the text") }
            return step("Close the tab “\(name)” beside the text") {
                model.closeBesideTab(id)
                return did("Closed the tab “\(name)” beside the text (opening it again brings it back)", ["tab": id])
            }
        }
        if let linked = op["linked"] as? Bool {
            guard AppModel.besideHasLink(id) else { throw Problem.message("“\(name)” isn’t linked to anything: it stays as it is") }
            if open.contains(id), model.isBesideLinked(id) == linked { return skip("“\(name)” is \(linked ? "linked" : "unlinked") already") }
            return step("\(linked ? "Link" : "Unlink") “\(name)”") {
                if !model.besideTabs.contains(id) { model.openBesideTab(id) }
                model.setBesideLink(id, linked)
                return did(linked ? "“\(name)” follows the Bible's reading" : "“\(name)” stays where it is", ["tab": id])
            }
        }
        let split = op["split"] as? Bool == true
        if model.besideOpen, model.besideTabs.side(of: id) != nil, !split || model.besideTabs.shown.count == 2 {
            return skip("“\(name)” is showing beside the text already")
        }
        return step("Show “\(name)” beside the text" + (split ? ", beside the one showing" : "")) {
            if split, model.besideTabs.contains(id) { model.besideTabs.showBeside(id); model.besideOpen = true }
            else { model.openBesideTab(id, split: split) }
            if let book = BesideTabs.book(id) { _ = model.besideSession("book:" + book.resource) }
            return did("Showed “\(name)” beside the text", ["tab": id])
        }
    }
}
