import Foundation
import SwiftUI

// The window's tiles on the app model (Model/Tiles.swift, docs/lanes/tiles.md, decision 118). The
// tiles are the one record of which tabs are open in this window and where; what the rest of the
// app asked before ("is a book in front?", "is Today showing?", "is the Library?") is answered from
// the active tile, so `tab`, `showingLibrary`, `showingToday`, `showingPrayer` and `showingMemory`
// keep their meaning for every caller: get, that page is the active tile's front tab; set, open it
// (or bring it front where it is). Books' sessions stay in `openBooks`, the Bibles in `bibleTabs`.

extension AppModel {
    // MARK: The tab in front, from the active tile

    /// The book in the active tile's front (nil: a Bible, the Library, Notes or a page is there).
    var tab: Reading.BookID? {
        get { tiles.activeFront.flatMap { Tiles.Tab.isBible($0) ? nil : Reading.BookID(resource: $0) } }
        set {
            if let id = newValue {
                tiles.open(id.resource)
            } else {
                showBible()
            }
            saveTabs()
        }
    }

    var showingLibrary: Bool {
        get { tiles.activeFront == Tiles.Tab.library }
        set { show(page: Tiles.Tab.library, newValue) }
    }

    var showingToday: Bool {
        get { tiles.activeFront == Tiles.Tab.today }
        set { show(page: Tiles.Tab.today, newValue) }
    }

    var showingPrayer: Bool {
        get { tiles.activeFront == Tiles.Tab.prayer }
        set { show(page: Tiles.Tab.prayer, newValue) }
    }

    var showingMemory: Bool {
        get { tiles.activeFront == Tiles.Tab.memory }
        set { show(page: Tiles.Tab.memory, newValue) }
    }

    /// Opens a page's tab (one each: brought front where it is), or, set false while it's the
    /// active tile's front, brings back what was read before it.
    private func show(page: String, _ shown: Bool) {
        if shown {
            showingPhoneTabs = false
            tiles.open(page)
        } else if tiles.activeFront == page {
            showReading()
        } else {
            forgetPrayerRouteIfHidden()
            return
        }
        forgetPrayerRouteIfHidden()
        saveTabs()
    }

    /// Prayer's pending name and filter go once Prayer leaves the screen (behind another tab or
    /// closed), as they did when Today took the column back; a Prayer tab still showing in another
    /// tile keeps its filter.
    func forgetPrayerRouteIfHidden() {
        if prayerRoute != nil, !tiles.fronts.contains(Tiles.Tab.prayer) { prayerRoute = nil }
    }

    /// Back to reading: the tab read before in the active tile, else the tile read in last, else
    /// the Bible's tab (opened in the active tile when there's none).
    func showReading() {
        guard canLeaveSermonScroll() else { return }
        showingPhoneTabs = false
        // A Bible or a work, never the Library again (leaving the Library comes here too; Codex,
        // branch round 2: the iPhone's Reader tab read back as the Library).
        func text(_ tab: String) -> Bool { Tiles.Tab.reads(tab) && tab != Tiles.Tab.library }
        if let tile = tiles.activeTile, let back = tile.recent.dropFirst().first(where: text) {
            tiles.select(back)
        } else if let last = tiles.lastReading, let front = tiles.tiles.first(where: { $0.id == last })?.front, text(front) {
            tiles.select(front)
        } else {
            showBible()
        }
    }

    /// The Bible's tab in front: the Bible tab whose Bible is on the page, wherever it is; with no
    /// Bible tab open, the first opens in the active tile.
    func showBible() {
        guard canLeaveSermonScroll() else { return }
        showingPhoneTabs = false
        tiles = tilesShowingBible()
    }

    /// The same hand-off as `showBible`, without changing the window, so Search can tell whether
    /// its results will still be on screen after the hit opens (folded tiles included).
    func tilesShowingBible() -> Tiles {
        var tiles = tiles
        let id = frontBibleTab.map { "bible:" + $0 } ?? Tiles.Tab.bible
        if tiles.contains(id) {
            tiles.select(id)
        } else if let any = tiles.allTabs.first(where: Tiles.Tab.isBible) {
            tiles.select(any)
        } else {
            tiles.open(Tiles.Tab.bible, in: tiles.readingTile)
        }
        return tiles
    }

    /// The tab read in front: the front of the tile read last (the iPhone's one page, PhoneRoot).
    var readingFrontTab: ReaderTab {
        tiles.tiles.first { $0.id == tiles.readingTile }?.front.flatMap(ReaderTab.init(id:)) ?? currentBibleTab
    }

    /// The Bible's page is showing, to present the passage picker from: on the iPhone, which shows
    /// one page at a time (PhoneRoot), the Bible's tab read in front; elsewhere any tile's front
    /// (Codex, tiles round 2: another tile's Bible isn't on the iPhone's screen).
    func bibleShown(onPhone: Bool = Device.isPhone) -> Bool {
        onPhone ? phoneTab == .bible && readingFrontTab.isBible : bibleOnScreen
    }

    /// Whether any Bible tab is open in this window.
    var bibleOpen: Bool { tiles.allTabs.contains(where: Tiles.Tab.isBible) }

    /// The Bible's page is on screen: a Bible tab is its tile's front (Codex, round 1: what shows
    /// comes from each tile's front, not one tab in front).
    var bibleOnScreen: Bool { tiles.fronts.contains(where: Tiles.Tab.isBible) }

    /// Is this book its tile's front (so it reports its place and leads the Bible)?
    func onScreen(_ id: Reading.BookID) -> Bool { tiles.fronts.contains(id.resource) }

    // MARK: Notes (the study column)

    /// Shows the study column: its tab to the front where it is, or opened in a new tile at the
    /// right of the tile being read. Every place that asked for the notes column (`column =
    /// .detail`, the selection bar's Cross references, a note opened) comes here, and asking twice
    /// works (Codex, round 1).
    func revealStudyColumn() {
        if tiles.contains(Tiles.Tab.study) {
            tiles.select(Tiles.Tab.study)
        } else {
            tiles.openInNewTile(Tiles.Tab.study, beside: tiles.readingTile, edge: .right)
        }
        saveTabs()
    }

    /// The room TilesView was given, the first time: a tile added before it (a note recovered at
    /// launch halved the first tile, and the others folded away and stayed so) fits now.
    func tilesGotRoom(_ size: CGSize) {
        let first = tilesRoom == .zero
        tilesRoom = size
        // Opened in landscape with the tiles still as the iPad's turn upright moved them (iPadOS
        // closed the app while it was upright): they go back as he had them (lane turn-keeps-tiles).
        // Only the iPad keeps a turn, so the Mac never has one here.
        if first, let turn = tilesBeforeTurn, !turn.upright, size.width > 0, size.width >= size.height {
            columnFollowsTurn(upright: false)
        }
        guard tilesAwaitRoom, size.width > 0, size.height > 0 else { return }
        tilesAwaitRoom = false
        tiles.fit(in: size)
        saveTabs()
    }

    // MARK: The pill (a sermon or Writing into, with the Bible behind or closed)

    var sermonInProgress: Bool { currentSermon != nil }

    /// The note written into, by its title, while one is.
    var writingIntoTitle: String? {
        guard let note = writingIntoNote else { return nil }
        return note.title.isEmpty ? "a note" : "“\(note.title)”"
    }

    /// Sermon notes at once, with no Bible tab open: the Sermon button's whole rule (w1-wave review),
    /// so the front door's Take sermon notes and the empty window's pill bring a sermon's tab forward,
    /// else go back into today's sermon, and start a new one only when there's none to go back to.
    func beginSermonNotes() { sermonButton() }

    // MARK: Undo Close Tab

    /// Brings back the last tab closed in this window (its book where it was read; a page's tab),
    /// in the tile it was in at its place, or in a tile of its own where its tile stood (lane
    /// tabs-fixes: it came back after the front tab of the tile read).
    func undoCloseTab() {
        guard let last = closedTabs.popLast(), let tab = ReaderTab(id: last.id) else { return }
        // The tiles before it opens again: whether they still stand as its tile left them.
        let stood = tiles
        switch tab {
        case .book(let id): openBook(id)
        case .sermon(let page): openSermonTab(page)
        case .bible: showBible()
        case .bibleTab(let bible): openBibleTab(bible)
        default: select(tab)
        }
        if let token = last.token, tiles.contains(last.id) { reopenArrival(token, work: last.id) }
        if let place = last.place, tiles.contains(last.id) {
            // Its tile back at the size it left at (lane old-findings), in the room there is now.
            if tiles.putBack(last.id, at: place, from: stood), tilesRoom.width > 0, tilesRoom.height > 0 { tiles.fit(in: tilesRoom) }
            followBibleFront()
            saveTabs()
        }
    }

    // MARK: Moving tabs

    /// The tab menu's and a drag's moves, then saved.
    func moveTab(_ id: String, to tile: String, at index: Int? = nil) {
        tiles.move(id, to: tile, at: index)
        followBibleFront()
        saveTabs()
    }

    @discardableResult
    func splitTab(_ id: String, beside tile: String, edge: Tiles.Edge) -> Bool {
        // Refused (the tab menu shows it disabled with the reason; a drag can still ask): said why.
        if let refused = tiles.splitRefusal(id, beside: tile) {
            message = refused
            return false
        }
        guard tiles.split(id, beside: tile, edge: edge) != nil else { return false }
        followBibleFront()
        saveTabs()
        return true
    }

    /// A tab let go along a whole side of the window's tiles (lane TABS, W1-66): a new tile there.
    @discardableResult
    func splitWindowTab(_ id: String, edge: Tiles.Edge, room: CGRect) -> Bool {
        if let refused = tiles.refusal(of: .window(edge), moving: id, room: room) {
            message = refused
            return false
        }
        guard tiles.splitWindow(id, edge: edge, room: room) != nil else { return false }
        followBibleFront()
        saveTabs()
        return true
    }

    /// Selects a tab by id from a strip (a click or a tap): the Bible tabs through `select`, which
    /// puts their Bible on the page.
    func selectTab(_ id: String) {
        TimingLog.action("tab.switch")
        guard let tab = ReaderTab(id: id) else { return }
        select(tab)
    }

    // MARK: Room (lane Write on the Bible)

    /// A line between tiles dragged to a point of the tiles' space (TileLines on the iPad, the Mac's
    /// TileClickWatcher): each tile beside it keeps what it needs. Saved when the drag ends.
    func dragLine(_ line: Tiles.Line, to point: CGPoint) {
        let columns = line.axis == .columns
        let length = columns ? line.split.width : line.split.height
        let start = columns ? line.split.minX : line.split.minY
        guard length > 0, let node = tiles.node(at: line.path),
              let shares = Tiles.dragged(node, line: line.index, to: Double(((columns ? point.x : point.y) - start) / length), length: length),
              shares != node.shares else { return }
        tiles.resize(path: line.path, shares: shares)
    }

    /// A line double-clicked (double-tapped): the two tiles beside it share their room evenly.
    func evenLine(_ line: Tiles.Line) {
        let length = line.axis == .columns ? line.split.width : line.split.height
        guard let node = tiles.node(at: line.path), let shares = Tiles.evened(node, line: line.index, length: length) else { return }
        tiles.resize(path: line.path, shares: shares)
        saveTabs()
    }

    /// View › Hide Other Tiles (⇧⌘↩) and the strip's button: the active tile (or `tile`) alone in the
    /// window, or the tiles back as they were.
    func toggleHideOtherTiles(_ tile: String? = nil) {
        tiles.toggleAlone(tile)
    }

    /// View › Arrange.
    func arrange(_ arrangement: Tiles.Arrangement) {
        tiles = tiles.arranged(arrangement)
        saveTabs()
    }

    /// After tiles change, the Bible on the page is the Bible tab in front of the Bibles' tile.
    func followBibleFront() {
        guard let bibles = tiles.tiles.first(where: { $0.tabs.contains(where: Tiles.Tab.isBible) }),
              let front = bibles.front, Tiles.Tab.isBible(front) else { return }
        let bible = front == Tiles.Tab.bible ? nil : String(front.dropFirst(6))
        if bible != frontBibleTab {
            if frontBibleTab == nil { firstBible = pageBible }
            frontBibleTab = bible
            readBible(bible ?? firstBible, quiet: true)
        }
    }

    // MARK: Keeping the tiles and the open tabs together

    /// The tiles hold exactly what's open: each open book, each Bible tab, and the pages' tabs they
    /// already hold. Called after a restore and when books change outside the tiles' own moves.
    func reconcileTiles() {
        let books = Set(openBooks.map(\.tabID))
        let bibles: [String] = bibleOpen ? [Tiles.Tab.bible] + bibleTabs.map { "bible:" + $0 } : []
        for id in tiles.allTabs {
            let keep = Tiles.Tab.isBible(id) ? bibles.contains(id)
                : Reading.BookID(resource: id) != nil || SermonItems.isSermon(id) ? books.contains(id) : true
            if !keep { tiles.close(id) }
        }
        for id in bibles where !tiles.contains(id) { tiles.open(id, front: false) }
        for session in openBooks where !tiles.contains(session.tabID) { tiles.open(session.tabID, front: false) }
    }

    // MARK: A window of its own

    /// Whether a tab may leave for a window of its own (a drag out of the window on the Mac, the tab
    /// menu's Open in New Window; lane Tab drop zones): what reads, a work or the Library. The
    /// Bible's page and Notes are each window's own, Today, Prayer and Memory hold writing kept in
    /// their page, and a page's tab keeps its unsaved words per window (StudyDrafts), so they stay.
    func leavesWindow(_ id: String) -> Bool {
        switch ReaderTab(id: id) {
        case .book?, .sermon?, .library?: true
        default: false
        }
    }

    /// The new window for a tab leaving this one: this window's passage, and the tab to open there
    /// (a work where it was read, `BookSession`'s reading place). Each one new, so a second move of
    /// the same work never brings an older window forward instead.
    func windowPlace(taking tab: String) -> WindowPlace {
        var place = WindowPlace(book: location.book, chapter: location.chapter)
        place.tab = tab
        let token = UUID().uuidString
        place.token = token
        WindowPlace.arrivals.insert(token)
        // A work goes on exactly where it's read here, followed or not (its saved place can be a
        // few seconds old: Codex, branch round 1); one never shown here opens at its saved place.
        if case .book(let id)? = ReaderTab(id: tab), let session = self.session(tab: id.resource) {
            if session.placeMeasured {
                place.page = session.pageID
                place.paragraph = session.topParagraph
            }
            place.linked = session.linked
            place.follow = session.follow.rawValue
        }
        return place
    }

    /// After its new window was asked for: the tab leaves this one (Undo Close Tab brings it back).
    /// A work read here has its place saved now, and its own waiting save let go, so none lands
    /// later over the place the new window keeps. Other works are left alone (Codex, round 2: a
    /// book restored behind another tab hasn't measured its place).
    func leftForNewWindow(_ tab: String) {
        guard leavesWindow(tab), let reader = ReaderTab(id: tab) else { return }
        if case .book(let id) = reader { settlePlace(of: id) }
        close(reader)
    }

    /// One work's place saved at once if a reader measured it here, its waiting save let go.
    func settlePlace(of id: Reading.BookID) {
        if placeTaskBook == id {
            placeTask?.cancel()
            placeTask = nil
            placeTaskBook = nil
        }
        guard let session = self.session(tab: id.resource), session.placeMeasured else { return }
        if let kept = readingPlace(id), kept.key == session.pageID.key, kept.number == session.pageID.number,
           kept.paragraph == session.topParagraph { return }
        rememberPlace(of: id, page: session.pageID, paragraph: session.topParagraph, force: true)
    }

    /// In a new window: the tab that left another for it, where it was read there. One closed
    /// since in the window it went to doesn't come back when that window is restored at launch
    /// (lane tabs-fixes; the tab-drop-zones review: StudyWindows' first-window fallback reopened it).
    func openArrived(_ place: WindowPlace) {
        guard let tab = place.tab else { return }
        if let token = place.token, closedArrivals().contains(token) { return }
        switch ReaderTab(id: tab) {
        case .book(let id)?:
            openBook(id, page: place.page, paragraph: place.paragraph)
            if let token = place.token { arrivedTokens[id.resource] = token }
            if let session = self.session(tab: id.resource) {
                if let follow = place.follow.flatMap(BookFollow.init(rawValue:)) { session.follow = follow }
                else if let linked = place.linked { session.linked = linked }
                session.back = []
            }
        case .sermon(let page)?:
            openSermonTab(page)
            if let token = place.token { arrivedTokens[SermonItems.id(page)] = token }
        case .library?: select(.library)
        default: break
        }
    }

    /// The tokens of works closed in the window they were sent to (newest last, at most 50): a
    /// view setting of this device, like the tabs.
    /// In the model's own defaults (a debug copy's suite, a test's), never the app's standard ones.
    static let closedArrivalsKey = "readingTabs.closedArrivals"

    func closedArrivals() -> [String] {
        defaults.stringArray(forKey: Self.closedArrivalsKey) ?? []
    }

    func keepClosedArrival(_ token: String) {
        defaults.set(Array((closedArrivals().filter { $0 != token } + [token]).suffix(50)), forKey: Self.closedArrivalsKey)
    }

    /// A closed arrival brought back (Undo Close Tab): open here again, so a relaunch brings it back.
    func reopenArrival(_ token: String, work: String) {
        defaults.set(closedArrivals().filter { $0 != token }, forKey: Self.closedArrivalsKey)
        arrivedTokens[work] = token
    }

    /// A new window's tiles: the Bible (and any tabs) on the left, Notes on the right.
    static func startingTiles(tabs: [String] = [Tiles.Tab.bible], front: String? = nil) -> Tiles {
        let reading = Tiles.Tile(tabs: tabs, front: front)
        let notes = Tiles.Tile(tabs: [Tiles.Tab.study])
        return Tiles(root: .split(.columns, [.leaf(reading), .leaf(notes)], [0.7, 0.3]), active: reading.id)
    }
}

extension ReaderTab {
    /// The tab a tile's id stands for; an id this app doesn't know is `.unknown` (kept, never read
    /// as another tab: before lane Every tab it fell back to the Bible's, and its × closed the Bible).
    /// Nil only for an empty id.
    init?(id: String) {
        switch id {
        case "": return nil
        case Tiles.Tab.bible: self = .bible
        case Tiles.Tab.library: self = .library
        case Tiles.Tab.study: self = .study
        case Tiles.Tab.today: self = .today
        case Tiles.Tab.prayer: self = .prayer
        case Tiles.Tab.memory: self = .memory
        default:
            if id.hasPrefix("bible:") { self = .bibleTab(String(id.dropFirst(6))) }
            else if let page = SermonItems.page(id) { self = .sermon(page) }
            else if let book = Reading.BookID(resource: id) { self = .book(book) }
            else if let page = TabPage(id: id) { self = .page(page) }
            else { self = .unknown(id) }
        }
    }
}

// MARK: Starting points (the Layouts menu, LayoutsMenu.swift)

/// A layout to start from, set in one click.
enum StartingPoint: String, CaseIterable, Identifiable {
    case bibleAndNotes, bibleCommentaryNotes, readingABook, twoBooks, bibleCommentaryBookNotes
    var id: String { rawValue }
    var name: String {
        switch self {
        case .bibleAndNotes: "Bible and Notes"
        case .bibleCommentaryNotes: "Bible, Commentary and Notes"
        case .readingABook: "Reading a Book"
        case .twoBooks: "Two Books Side by Side"
        case .bibleCommentaryBookNotes: "Bible, Commentary over a Book, and Notes"
        }
    }
}

extension AppModel {
    /// Sets a starting point's tiles: the Bible (its tabs together), the usual commentary at the
    /// passage being read, the books read last (the Library where there's none), Notes at the
    /// right. Works open here stay open, behind (applyTiles).
    func start(_ point: StartingPoint) {
        let bibles = [Tiles.Tab.bible] + bibleTabs.map { "bible:" + $0 }
        let notes = Tiles.Tile(tabs: [Tiles.Tab.study])
        // "Commentary" is the commentary's tab linked to the Bible, as the head's Commentary and ⌥⌘C
        // open it (lane Every tab, E3; the integrator's review): not its work tab, read as a book.
        var commentary: String?
        if [.bibleCommentaryNotes, .bibleCommentaryBookNotes].contains(point), openLibrary.kinds.contains("commentary") {
            commentary = TabPage.column(Self.usualCommentary).id
            unlinkedColumns.remove(Self.usualCommentary)
        }
        // The books read last (not commentaries), newest first: only the ones this starting point
        // shows are opened (Codex, branch round 1: not every book ever read).
        let wanted = point == .twoBooks ? 2 : [.readingABook, .bibleCommentaryBookNotes].contains(point) ? 1 : 0
        var books: [String] = []
        for place in readingPlaces().sorted(by: { $0.updatedAt > $1.updatedAt }) where books.count < wanted {
            // A sermon source's place: the sermon he's on, in its own tab (lane sermon-items).
            if let page = placeSermon(place) {
                let tab = SermonItems.id(page)
                if self.session(tab: tab) == nil, shelf.page(page) != nil { openBooks.append(sermonTabSession(page)) }
                if self.session(tab: tab) != nil, !books.contains(tab) { books.append(tab) }
                continue
            }
            guard let id = Reading.BookID(resource: place.uid), id.kind != .commentary, shelf.info(id) != nil,
                  !books.contains(id.resource), session(for: id) != nil else { continue }
            books.append(id.resource)
        }
        func tile(_ tabs: [String]) -> Tiles.Node { .leaf(Tiles.Tile(tabs: tabs)) }
        let root: Tiles.Node
        switch point {
        case .bibleAndNotes:
            root = .split(.columns, [tile(bibles), .leaf(notes)], [0.7, 0.3])
        case .bibleCommentaryNotes:
            root = .split(.columns, [tile(bibles), tile([commentary ?? Tiles.Tab.library]), .leaf(notes)], [0.42, 0.33, 0.25])
        case .readingABook:
            root = .split(.columns, [tile([books.first ?? Tiles.Tab.library]), .leaf(notes)], [0.66, 0.34])
        case .twoBooks:
            // The Library once (one per window), in the tile that lacks a book (lane tabs-fixes: with
            // none it went in twice and folded to one tile); with no book at all, the Library alone.
            let two = Array(books.prefix(2))
            root = two.isEmpty ? tile([Tiles.Tab.library])
                : .split(.columns, [tile([two[0]]), tile([two.count > 1 ? two[1] : Tiles.Tab.library])])
        case .bibleCommentaryBookNotes:
            root = .split(.columns, [tile(bibles),
                                     .split(.rows, [tile([commentary ?? Tiles.Tab.library]), tile([books.first ?? Tiles.Tab.library])]),
                                     .leaf(notes)], [0.4, 0.35, 0.25])
        }
        if !bibleOpen, root.tiles.contains(where: { $0.tabs.contains(where: Tiles.Tab.isBible) }) { bibleTabs = [] }
        let before = tiles.allTabs, layout = Tiles(root: root)
        applyTiles(layout)
        // A starting point's shares are a guess for a wide window, not sizes he chose: fitted to the
        // room there is, so each tile keeps its least where the window has room for them all (lane
        // old-findings: in the Mac's default window Notes folded into the commentary). A saved
        // layout's shares stay its own (`applyTiles`, `placingTiles`).
        if tilesRoom.width > 0, tilesRoom.height > 0 {
            tiles.fit(in: tilesRoom)
            saveTabs()
        }
        let kept = keptTabs(before: before, layout: layout)
        message = Self.startedMessage(point, books: books.count, kept: kept.count, keptIn: keptHolder(kept))
    }

    /// What a starting point says once set: the books it still lacks, asked for in the Library (Two
    /// Books Side by Side, Reading a Book), and where the tabs it doesn't hold were kept (behind the
    /// tab named), so nothing goes without a word (lane tabs-fixes).
    static func startedMessage(_ point: StartingPoint, books: Int, kept: Int, keptIn: String?) -> String {
        var words = "Arranged: \(point.name)"
        let wanted = point == .twoBooks ? 2 : [.readingABook, .bibleCommentaryBookNotes].contains(point) ? 1 : 0
        if books < wanted {
            words += point == .twoBooks
                ? (books == 0 ? ". Open a book from the Library, then another, to read two side by side"
                              : ". Open the second book from the Library")
                : ". Open a book from the Library"
        }
        return words + (keptWords(kept, behind: keptIn) ?? "")
    }

    /// ". Your other 3 tabs are kept behind Romans 8": where a layout kept the tabs it doesn't hold.
    static func keptWords(_ kept: Int, behind: String?) -> String? {
        guard kept > 0 else { return nil }
        let tabs = kept == 1 ? "Your other tab is" : "Your other \(kept) tabs are"
        return ". \(tabs) kept" + (behind.map { " behind \($0)" } ?? "")
    }
}

/// A tab closed in a window (Undo Close Tab): its id, where it stood, and, for a work that came
/// from another window, that window's token (`arrivedTokens`), open again if it comes back.
struct ClosedTab: Equatable {
    var id: String
    var place: Tiles.Place?
    var token: String? = nil
}

// MARK: Manage Layouts… (LayoutsMenu.swift)

/// Manage Layouts… lands on Ready for Sunday's Layouts section, where the layouts are kept, renamed
/// and removed (lane tabs-fixes; GAP-MENUS-10, CRAWL-TILES-6: it opened the page at its top, the
/// layouts two screens down). The page scrolls there as it opens, or at once when it's open.
@MainActor
enum ManageLayouts {
    /// The Layouts section's first row (ReadinessSheet, Views/AcrossDevicesViews.swift).
    static let section = "readiness.layouts"
    static let asked = Notification.Name("wol.manageLayouts")
    /// The window (its model, held weakly) that asked and when, until its page has scrolled there
    /// (the page may be built after the ask): another window's Ready for Sunday stays where it is,
    /// and an ask whose window went away, or that's older than `wait`, lands nowhere (the branch
    /// review's rounds 1 and 2).
    static weak var pending: AppModel?
    static var askedAt = Date.distantPast
    static let wait: TimeInterval = 10

    static func open(_ model: AppModel) {
        pending = model
        askedAt = .now
        model.showingReadiness = true
        NotificationCenter.default.post(name: asked, object: nil)
    }

    /// This window's Ready for Sunday is the one asked to show its Layouts, just now.
    static func lands(in model: AppModel, now: Date = .now) -> Bool {
        pending === model && now.timeIntervalSince(askedAt) < wait
    }

    /// Ready for Sunday scrolls to its Layouts when its window asked for them.
    static func land(_ proxy: ScrollViewProxy, in model: AppModel) {
        guard lands(in: model) else { return }
        // On the next turn, once the list holds its rows.
        DispatchQueue.main.async {
            withAnimation { proxy.scrollTo(section, anchor: .top) }
            pending = nil
        }
    }
}

// MARK: The iPhone's tabs (PhoneRoot.swift, decision 117)

/// The iPhone's tabs (docs/lanes/iphone-tabs-dock.md, amending decision 117): Today, Reader, Tabs,
/// Notes, Library and Browse, in a compact always-visible bottom bar where the iPad and the Mac
/// have their columns. Each tab is a state the app model already keeps (`AppModel.phoneTab`), so
/// every jump in the app (a note opened, a book picked, Prayer from Today, "Back to Romans 8")
/// lands on its tab by itself. Browse is the iPad's sidebar (less the rows the tabs are), with
/// Prayer and Memory pushed on it; Tabs shows every open reading tab holistically from anywhere.
enum PhoneTab: Hashable, CaseIterable {
    case today, bible, tabs, notes, library, browse
}

extension AppModel {
    /// The tab showing, read from what the model shows: the holistic Tabs screen when open, then
    /// the notes column (an open note, All notes), Today, Prayer and Memory (on Browse), the Library,
    /// the sidebar (Browse), else the reader.
    var phoneTab: PhoneTab {
        get {
            if showingPhoneTabs { return .tabs }
            if column == .detail { return .notes }
            if showingToday { return .today }
            if showingPrayer || showingMemory { return .browse }
            if showingLibrary { return .library }
            if column == .sidebar { return .browse }
            return .bible
        }
        set {
            TimingLog.action("phone tab.switch")  // named for the stalls after it // w1-launch-sermon
            switch newValue {
            case .today:
                showingPhoneTabs = false
                showToday()
            case .bible:
                showingPhoneTabs = false
                showingToday = false
                showingPrayer = false
                showingMemory = false
                // The reader tab in front stays (a book, another Bible); only the Library leaves.
                showingLibrary = false
                column = .content
            case .tabs:
                showingPhoneTabs = true
            case .notes:
                showingPhoneTabs = false
                showingToday = false
                column = .detail
            case .library:
                showingPhoneTabs = false
                showingPrayer = false
                showingMemory = false
                showFrontLibrary()
            case .browse:
                showingPhoneTabs = false
                showingToday = false
                showingLibrary = false
                column = .sidebar
            }
        }
    }

    /// The iPhone's open reading tabs in the author's free drag-and-drop order (lane iphone-tabs-reorder).
    var phoneReadingTabs: [ReaderTab] {
        PhoneTabsLayout.ordered(readerTabs, customOrder: phoneTabOrder)
    }

    /// Reorders `movingID` onto `targetID` in the iPhone's flat reading tab list (without touching
    /// Mac/iPad tile splits or forcing Bibles/books into separate silos).
    func reorderPhoneTab(_ movingID: String, to targetID: String) {
        let updated = PhoneTabsLayout.reordered(tabs: readerTabs, customOrder: phoneTabOrder, moving: movingID, to: targetID)
        guard updated != phoneTabOrder else { return }
        phoneTabOrder = updated
        defaults.set(updated, forKey: PhoneTabsLayout.orderKey)
    }

    /// A drag on the iPhone's Tabs screen let go: counted once when the order it left differs from
    /// `before`, the order the drag began on (a card carried round and put back is no reorder; the
    /// cards move while the drag is still going, so `reorderPhoneTab` itself can't be the count).
    /// The count holds no tab and no order, only that it happened (`FeatureCatalog.phoneTabsReorder`).
    @discardableResult
    func finishPhoneTabReorder(from before: [String]) -> Bool {
        guard phoneReadingTabs.map(\.id) != before else { return false }
        FeatureUse.count(.phoneTabsReorder)
        return true
    }

    /// The tab one place before (`step` -1) or after (+1) `tab` in the iPhone's order, whatever its
    /// kind; nil at either end. A card offers Move Up or Move Down only when this finds one.
    func phoneTabNeighbour(of tab: ReaderTab, step: Int) -> ReaderTab? {
        PhoneTabsLayout.adjacent(to: tab, in: readerTabs, customOrder: phoneTabOrder, step: step)
    }

    /// Move Up and Move Down on a tab's card (its accessibility actions: the way to reorder without
    /// a drag, for VoiceOver, Switch Control and Voice Control). The tab changes places with its
    /// neighbour, and the move is counted as one reorder, as a drag let go is. False, with nothing
    /// changed or counted, when there is no neighbour that way.
    @discardableResult
    func movePhoneTab(_ tab: ReaderTab, by step: Int) -> Bool {
        guard let neighbour = phoneTabNeighbour(of: tab, step: step) else { return false }
        let before = phoneReadingTabs.map(\.id)
        reorderPhoneTab(tab.id, to: neighbour.id)
        return finishPhoneTabReorder(from: before)
    }

    /// Optional one-tap sort on the iPhone Tabs screen: Bibles → Commentaries → Books → Sermons.
    func sortPhoneTabsByKind() {
        let sorted = PhoneTabsLayout.grouped(readerTabs).map(\.id)
        phoneTabOrder = sorted
        defaults.set(sorted, forKey: PhoneTabsLayout.orderKey)
    }

    /// Prunes a closed tab id from the iPhone's saved custom order.
    func prunePhoneTabOrder(_ id: String) {
        guard phoneTabOrder.contains(id) else { return }
        phoneTabOrder.removeAll { $0 == id }
        defaults.set(phoneTabOrder, forKey: PhoneTabsLayout.orderKey)
    }

    /// Prayer or Memory pushed on Browse: while its tab is open, whichever tile is active, so going
    /// to Notes or the Library and back keeps the page and what's typed in it (Codex, tiles round 2:
    /// the active tile's front popped Memory with a half-typed answer). Back closes its tab.
    func browseHolds(_ page: String) -> Bool { tiles.contains(page) }

    /// ‹ from Prayer or Memory: back to Browse, whatever tab the one tile brings forward (lane TABS,
    /// W1-83: from Memory it opened the Bible, from Prayer Today).
    func leaveBrowsePage(_ page: String, onPhone: Bool = Device.isPhone) {
        tiles.close(page)
        if onPhone { keepPhoneTab(.browse) }
        saveTabs()
    }

    /// After a tab closed on the iPhone, the tab it was on again: the Bible (a tab that reads comes
    /// forward, the Bible's first) or Browse (the reading tab forward under the sidebar). The others
    /// are where they are. `phoneTab`'s own reading of the tiles is unchanged.
    func keepPhoneTab(_ tab: PhoneTab) {
        guard tab == .bible || tab == .browse, phoneTab != tab else { return }
        showingPhoneTabs = false
        let reading = tiles.allTabs.filter(Tiles.Tab.reads)
        if let front = tiles.activeFront, !Tiles.Tab.reads(front) || front == Tiles.Tab.library,
           let pick = reading.first(where: Tiles.Tab.isBible) ?? reading.first(where: { $0 != Tiles.Tab.library }) {
            tiles.select(pick)
        }
        column = tab == .browse ? .sidebar : .content
    }
}
