import Foundation
import SwiftData
import SwiftUI

/// Where a chosen book opens: in the reader's tabs, beside the reading tile, or beside the Bible.
enum BookPlacement: String, Identifiable {
    case reader, newTile, beside
    var id: String { rawValue }
}

/// How a book follows the Bible (lane BOOK, W1-72): each follows the other (Logos's link set, the
/// book leading the Bible as it's read), the book follows the Bible and never moves it, or neither.
enum BookFollow: String, CaseIterable, Identifiable {
    case both, bible, off
    var id: String { rawValue }

    /// Its name in the link menus (the author's to change).
    var name: String {
        switch self {
        case .both: "Each Follows the Other"
        case .bible: "Follows the Bible"
        case .off: "Unlinked"
        }
    }

    var symbol: String {
        switch self {
        case .both: "link.circle.fill"
        case .bible: "arrow.down.circle"
        case .off: "link.circle"
        }
    }

    /// What it does, for the button's help.
    var help: String {
        switch self {
        case .both: "Each follows the other: the book turns with the Bible, and reading the book moves the Bible"
        case .bible: "Follows the Bible: the book turns with the Bible; reading or searching the book leaves the Bible where it is"
        case .off: "Unlinked: the book and the Bible each stay where they are"
        }
    }
}

/// One book open in a window (Reading.swift): a tab of the reader, or a column beside the Bible.
/// Its page, the words selected in it, where it's scrolled to, and whether it's linked to the
/// Bible (Logos's link set: the Bible follows it as you read, and it follows the Bible).
@MainActor
@Observable
final class BookSession: Identifiable {
    let id = UUID()
    let book: Reading.BookID
    /// Its tab's id: the book's resource, or a sermon's id for a sermon's own tab (lane sermon-items),
    /// so a book's tab and its sermons' tabs never take each other's session.
    let tabID: String
    /// A sermon's tab: the one page it shows, the source's own (so notes and ink keep their keys); it
    /// never turns to another of the source's sermons.
    let pinned: Reading.PageID?
    /// A sermon's tab: where another of its source's pages goes (a tab of its own; SermonItemTabs.swift).
    @ObservationIgnored var openElsewhere: ((Reading.PageID) -> Void)?
    @ObservationIgnored let shelf: ReadingShelf
    private(set) var pageID: Reading.PageID
    private(set) var page: Reading.Page?
    var selection: AppModel.Selection?
    /// Bumped to select `selection` in the text and bring it into view.
    var revealToken = 0
    /// Bumped to clear the text's selection (after Make room, as the Bible's).
    var deselectToken = 0
    /// A paragraph to bring near the top without selecting it, when `scrollToken` changes.
    var scrollParagraph: Int?
    var scrollToken = 0
    /// The paragraph at the top, as last measured.
    var topParagraph = 1
    /// A reader on screen has measured `topParagraph` (a book restored behind another tab hasn't:
    /// its 1 isn't where it was read; Codex, lane Tab drop zones round 2).
    @ObservationIgnored var placeMeasured = false
    /// How it follows the Bible: both ways, only following, or not at all (lane BOOK, W1-72).
    var follow: BookFollow
    /// It follows the Bible (both ways or only following). Setting it is the old two-state link:
    /// on is both ways.
    var linked: Bool {
        get { follow != .off }
        set { follow = newValue ? .both : .off }
    }
    /// Pages before a jump (the contents, a link inside the book), for Back.
    var back: [Reading.PageID] = []
    /// The passage the book last moved the Bible to, so reading on within it doesn't move it again.
    @ObservationIgnored var lastLed: PassageRef?
    /// When you last moved it yourself (a page, the contents, a search, opening it): for a moment
    /// it leads the Bible and doesn't follow it, so the Bible's own settling can't pull it back.
    @ObservationIgnored var movedAt = Date.distantPast
    var movedByReader: Bool { Date.now.timeIntervalSince(movedAt) < 1.5 }
    /// The passage the Bible turned to that this book has nothing on, while it follows (lane BOOK,
    /// W1-61: it stopped there silently).
    var missing: PassageRef?
    /// A reference clicked while the Bible isn't on screen: seen here, in a peek.
    var peeking: PeekPassage?
    /// The paragraph whose notes are listed (its pen was clicked).
    var notesAt: Int?
    /// Writing beside and under this page's paragraphs (lane Pen on books; BookPen.swift): the
    /// blocks shown, worked out once per page and change; each paragraph's anchors, once per page's
    /// text; and the margin section last written in (it stays open on Fold all).
    @ObservationIgnored var writingCache: (key: String, blocks: [PageWritings.Block]) = ("", [])
    /// The page's leaves, kept while only margin sections and rooms change.
    @ObservationIgnored var leavesCache: (key: String, blocks: [PageWritings.Block]) = ("", [])
    @ObservationIgnored var anchorsCache: (key: String, anchors: [Int: WritingAnchor]) = ("", [:])
    @ObservationIgnored var writingIn: String?
    /// Paged view: a page turn asked for (`turnToken` bumped, +1 on or -1 back), and the page
    /// showing of how many.
    var turnToken = 0
    var turnDirection = 1
    private(set) var pageShown = 0
    private(set) var pageCount = 0

    func turn(_ direction: Int) {
        turnDirection = direction
        turnToken += 1
    }

    /// Only when it changed: setting it redraws the reader, which reports the page again.
    func showing(page: Int, of count: Int) {
        if page != pageShown { pageShown = page }
        if count != pageCount { pageCount = count }
    }

    init(book: Reading.BookID, page: Reading.PageID, shelf: ReadingShelf, follow: BookFollow, tab: String? = nil, pinned: Reading.PageID? = nil,
         lazy: Bool = false, paragraph: Int? = nil) {
        self.book = book
        self.tabID = tab ?? book.resource
        self.pinned = pinned
        self.pageID = page
        self.shelf = shelf
        self.follow = follow
        if let paragraph, paragraph > 1 {
            self.scrollParagraph = paragraph
            self.scrollToken = 1
        }
        if !lazy {
            self.page = shelf.page(page)
        }
    }

    /// Loads this session's page from SQLite when restored lazily behind another tab (Wave 1).
    func ensureLoaded() {
        guard page == nil else { return }
        page = shelf.page(pageID)
    }

    convenience init(book: Reading.BookID, page: Reading.PageID, shelf: ReadingShelf, linked: Bool) {
        self.init(book: book, page: page, shelf: shelf, follow: linked ? .both : .off)
    }

    var info: Reading.BookInfo? { shelf.info(book) }

    /// Turns to another page of the book, at a paragraph (else its top). `jump`: from the
    /// contents or a link, so Back returns; reading on page by page isn't a jump.
    func go(to page: Reading.PageID, paragraph: Int? = nil, jump: Bool = false, following: Bool = false) {
        // A sermon's tab stays on its sermon: another (its contents, the next or the previous) opens in
        // a tab of its own.
        if let pinned, page != pinned {
            if !following { openElsewhere?(page) }
            return
        }
        // Moved by the reader: its "has nothing on" line is about where the Bible led it, no longer.
        if !following { movedAt = .now; if missing != nil { missing = nil } }
        // Somewhere new: not measured until a reader says where its top is (Codex, round 3).
        placeMeasured = false
        if page != pageID || self.page == nil {
            if page != pageID {
                if jump { back.append(pageID); if back.count > 30 { back.removeFirst() } }
                pageID = page
                selection = nil
                topParagraph = 1
                lastLed = nil
            }
            self.page = shelf.page(page)
        }
        scrollParagraph = paragraph ?? 1
        scrollToken += 1
    }

    /// Opens a page at a search's words, selecting them: where its result's excerpt is (lane BOOK,
    /// W1-28: the first "Darby" on the page isn't the comment the result showed).
    func find(_ text: String, on found: ReadingShelf.Found) {
        find(text, on: found.page, excerpt: found.snippet, paragraph: found.paragraph)
    }

    func find(_ text: String, on page: Reading.PageID, excerpt: String? = nil, paragraph: Int? = nil) {
        go(to: page, paragraph: paragraph, jump: true)
        if paragraph != nil { selection = nil }
        let terms = ReadingShelf.terms(text)
        guard let first = terms.first, let paragraphs = self.page?.paragraphs else { return }
        let candidates: [Int]
        if let paragraph {
            guard paragraph >= 1, paragraph <= paragraphs.count else { return }
            candidates = [paragraph - 1]
        } else { candidates = Array(paragraphs.indices) }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let whole = terms.joined(separator: " ")
        // The excerpt's own words (its middle, without the "…" at its ends), as the page has them.
        let core = excerpt.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "… ")) }.flatMap { $0.count >= 12 ? String($0.prefix(60)) : nil }
        // The words together, else a paragraph with every word (as a result needs), else the
        // excerpt's paragraph, else the first word anywhere.
        let wanted: [(Reading.Paragraph) -> Bool] = [
            { $0.text.range(of: whole, options: options) != nil },
            { p in terms.allSatisfy { p.text.range(of: $0, options: options) != nil } },
            { p in core.map { p.text.replacingOccurrences(of: "\n", with: " ").range(of: $0, options: options) != nil } ?? false },
            { $0.text.range(of: first, options: options) != nil },
        ]
        for test in wanted {
            guard let i = candidates.first(where: { test(paragraphs[$0]) }) else { continue }
            let p = paragraphs[i]
            let term = p.text.range(of: whole, options: options) != nil ? whole : terms.first { p.text.range(of: $0, options: options) != nil } ?? first
            guard let r = p.text.range(of: term, options: options) else { continue }
            let from = p.text[..<r.lowerBound].utf16.count
            selection = AppModel.Selection(start: i + 1, end: i + 1, startOffset: from, endOffset: from + p.text[r].utf16.count)
            revealToken += 1
            return
        }
    }

    func goBack() {
        guard let previous = back.popLast() else { return }
        movedAt = .now
        placeMeasured = false
        pageID = previous
        page = shelf.page(previous)
        selection = nil
        scrollParagraph = 1
        scrollToken += 1
    }

    /// The text again (the reference files changed).
    func reload() { page = shelf.page(pageID) }

    #if DEBUG
    /// A test's stand-in for a page as a rebuilt book reads (BookPenTests).
    func show(_ shown: Reading.Page) {
        page = shown
        pageID = shown.id
    }
    #endif

    /// The selected words as an anchor on this book (the same checks as on Scripture).
    func selectedAnchor() -> Anchor? {
        guard let page, let s = selection else { return nil }
        return try? StudyActions.anchor(in: page.asChapter, start: s.start, end: s.end, startOffset: s.startOffset,
                                        endOffset: s.endOffset, resource: book.resource)
    }

    func quote(for s: AppModel.Selection) -> String? {
        guard let page, let anchor = try? StudyActions.anchor(in: page.asChapter, start: s.start, end: s.end, startOffset: s.startOffset,
                                                                endOffset: s.endOffset, resource: book.resource) else { return nil }
        return NoteMentions.quoted(anchor)
    }
}

/// A passage to peek at from a book.
struct PeekPassage: Identifiable, Equatable {
    var passage: Daily.Passage
    var id: String { passage.label }
}

extension AppModel {
    // MARK: Opening books

    /// The book showing in the reader (its tab), if any.
    /// The work being read: the active tile's front, or with Notes, Today, Prayer or Memory active,
    /// the front of the tile read last, so clicking into Notes keeps "This page" (Codex, branch round 1).
    var currentBook: BookSession? {
        let front = tiles.tiles.first { $0.id == tiles.readingTile }?.front
        return front.flatMap { session(tab: $0) }
    }

    /// Opens a book in the reader's tabs or beside the Bible: at a page and paragraph, else where
    /// you were in it (on any device), else its beginning.
    func openBook(_ id: Reading.BookID, page: Reading.PageID? = nil, paragraph: Int? = nil, placement: BookPlacement = .reader) {
        // SermonIndex's is a source, never a book with contents: the sermon asked for, or the one he
        // was on, in its own tab (lane content-sermonindex).
        if id == SermonIndex.book {
            let place = readingPlace(id)
            guard let sermon = page ?? place.map({ Reading.PageID(book: id, key: id.id, number: $0.number) }) ?? shelf.firstPage(id) else {
                problem = "Those sermons aren’t on this device yet."
                return
            }
            openSermonTab(sermon, placement: placement)
            return
        }
        let place = page == nil ? readingPlace(id) : nil
        guard let start = page ?? place.map({ Reading.PageID(book: id, key: $0.key, number: $0.number) }) ?? shelf.firstPage(id) else {
            problem = "That book isn’t on this device yet."
            return
        }
        closeWordStudyPopup()
        showingPhoneTabs = false
        let at = paragraph ?? (page == nil ? place?.paragraph : nil)
        switch placement {
        case .reader:
            let session = self.session(tab: id.resource) ?? {
                let made = BookSession(book: id, page: start, shelf: shelf, follow: followDefault(id))
                openBooks.append(made)
                return made
            }()
            session.go(to: start, paragraph: at, jump: page != nil)
            tab = id
            showingToday = false
            column = .content
            saveTabs()
        case .newTile:
            // A text chip's new tile belongs beside the work being read. Never open the Bible
            // or select its tile: the book already showing must stay in front where it is.
            let readingTile = currentBook.flatMap { tiles.tile(holding: $0.tabID)?.id } ?? tiles.readingTile
            let session = self.session(tab: id.resource) ?? {
                let made = BookSession(book: id, page: start, shelf: shelf, follow: followDefault(id))
                openBooks.append(made)
                return made
            }()
            session.go(to: start, paragraph: at, jump: page != nil)
            tiles.openInNewTile(id.resource, beside: readingTile, edge: .right)
            column = .content
            saveTabs()
        case .beside:
            // A book beside the Bible is a tile of its own to the Bible's right (decision 118: books
            // leave the column beside the text, which keeps commentaries).
            let session = self.session(tab: id.resource) ?? {
                let made = BookSession(book: id, page: start, shelf: shelf, follow: followDefault(id))
                openBooks.append(made)
                return made
            }()
            session.go(to: start, paragraph: at, jump: page != nil)
            // Beside the Bible, a linked book opens on the passage being read, where it has it.
            if session.linked, page == nil {
                session.movedAt = .distantPast
                follow(session, to: PassageRef(book: location.book, chapter: location.chapter, verse: readingVerse ?? 1))
            }
            if !bibleOpen { showBible() }
            let bibleTile = tiles.tile(holding: currentBibleTab.id)?.id
                ?? tiles.tiles.first { $0.tabs.contains(where: Tiles.Tab.isBible) }?.id
            tiles.openInNewTile(id.resource, beside: bibleTile ?? tiles.readingTile, edge: .right)
            column = .content
            saveTabs()
        }
        rememberPlace(of: id, page: start, paragraph: at ?? 1, force: true)
        // Opening a finished book on purpose puts it back on the list he's reading (LibraryTab.swift).
        reopenIfFinished(id)
    }

    /// A classic book at a section (its place in the book) and the paragraph made from a block
    /// (as section_refs count them), in the reader or beside the Bible.
    func openClassic(_ book: String, ord: Int, block: Int?, placement: BookPlacement = .reader) {
        let id = Reading.BookID(kind: .classic, id: book)
        let page = Reading.PageID(book: id, key: book, number: ord + 1)
        let paragraph = block.flatMap { b in shelf.page(page)?.paragraphs.firstIndex { ($0.block ?? -1) >= b }.map { $0 + 1 } }
        openBook(id, page: page, paragraph: paragraph, placement: placement)
    }

    /// Closes a book's tab (its place is kept).
    func closeBook(_ id: Reading.BookID) { closeReaderTab(id.resource) }

    /// The reader session of a tab (a book's resource, a sermon's id).
    func session(tab: String) -> BookSession? { openBooks.first { $0.tabID == tab } }

    /// Closes a book's or a sermon's tab (its place is kept).
    func closeReaderTab(_ tab: String) {
        guard let i = openBooks.firstIndex(where: { $0.tabID == tab }) else { return }
        if surface === openBooks[i] { surface = nil }
        openBooks.remove(at: i)
        // A work that came from another window stays closed after a relaunch (lane tabs-fixes).
        if let token = arrivedTokens.removeValue(forKey: tab) { keepClosedArrival(token) }
        // Its tab only: the tile's next tab comes front; a tile left empty closes (Tiles.close).
        tiles.close(tab)
        saveTabs()
    }

    /// The session of a column beside the Bible ("book:…"), made when first shown.
    func besideSession(_ column: String) -> BookSession? {
        if let found = besideBooks[column] { return found }
        guard column.hasPrefix("book:"), let id = Reading.BookID(resource: String(column.dropFirst(5))) else { return nil }
        let place = readingPlace(id)
        guard let start = place.map({ Reading.PageID(book: id, key: $0.key, number: $0.number) }) ?? shelf.firstPage(id) else { return nil }
        // Its tab's link (BesideTabs.swift), else as the book usually opens.
        let session = BookSession(book: id, page: start, shelf: shelf, follow: besideTabs.tab(column).map { $0.linked ? .both : .off } ?? followDefault(id))
        if let place { session.go(to: start, paragraph: place.paragraph) }
        besideBooks[column] = session
        return session
    }

    /// Opens a note's or highlight's words in their book (a tab), selected.
    func revealInBook(_ anchor: Anchor) {
        guard let page = Reading.PageID(anchor: anchor) else { return }
        openBook(page.book, page: page, paragraph: anchor.start)
        guard let session = currentBook, let shown = session.page, let at = Reading.locate(anchor, in: shown) else { return }
        session.selection = Selection(start: at.start, end: at.end, startOffset: at.startOffset, endOffset: at.endOffset)
        session.revealToken += 1
        surface = session
    }

    // MARK: Tabs (this device's, per window)

    private var tabsKey: String { "readingTabs" + (slot == 0 ? "" : "#\(slot)") }

    func saveTabs() {
        // Lane w1-navigation: marks of place tabs no longer open go, in debug copies too (in memory).
        forgetGonePassingPlaces()
        guard Self.keepsViewSettings else { return }
        UserDefaults.standard.set(openBooks.map(\.tabID), forKey: tabsKey)
        // The Bible tabs after the first and the one in front (decision 116); the first's own Bible
        // is readerOptions' (AppModel saves it so).
        UserDefaults.standard.set(bibleTabs, forKey: tabsKey + ".bibles")
        UserDefaults.standard.set(frontBibleTab ?? "", forKey: tabsKey + ".frontBible")
        // Where every tab is and which is in front: the window's tiles (decision 118).
        if let data = try? JSONEncoder().encode(tiles) { UserDefaults.standard.set(data, forKey: tabsKey + ".tiles") }
        // The column's tabs that stay where they are (lane Every tab, E3).
        UserDefaults.standard.set(unlinkedColumns.sorted(), forKey: tabsKey + ".unlinked")
        // The look-up tabs kept as their own (lane TABS, W1-25).
        UserDefaults.standard.set(keptLookUps.filter(tiles.contains).sorted(), forKey: tabsKey + ".kept")
        // Lane w1-navigation: the place tabs the sidebar opened and nobody kept (App/PlaceTabs.swift).
        UserDefaults.standard.set(passingPlaces.filter(tiles.contains).sorted(), forKey: tabsKey + ".passing")
        // The tiles as they stood before the iPad turned upright (columnFollowsTurn), so the turn
        // back still finds them after iPadOS closed the app meanwhile (lane turn-keeps-tiles).
        if let turn = tilesBeforeTurn, let data = try? JSONEncoder().encode(turn.tiles) {
            UserDefaults.standard.set(data, forKey: tabsKey + ".beforeTurn")
            UserDefaults.standard.set(turn.upright, forKey: tabsKey + ".beforeTurnUpright")
        } else {
            UserDefaults.standard.removeObject(forKey: tabsKey + ".beforeTurn")
            UserDefaults.standard.removeObject(forKey: tabsKey + ".beforeTurnUpright")
        }
        // The commentary's tile's size while ⌥⌘C has it put away (lane old-findings): this window's
        // own, under its own key, never inside the tiles (layouts sync and export `Tiles`).
        if let room = columnRoom, let data = try? JSONEncoder().encode(room) {
            UserDefaults.standard.set(data, forKey: tabsKey + ".columnRoom")
        } else {
            UserDefaults.standard.removeObject(forKey: tabsKey + ".columnRoom")
        }
    }

    func restoreTabs() {
        guard Self.keepsViewSettings else { return }
        let savedTiles: Tiles? = UserDefaults.standard.data(forKey: tabsKey + ".tiles")
            .flatMap { try? JSONDecoder().decode(Tiles.self, from: $0) }
            .flatMap { $0.allTabs.isEmpty ? nil : $0 }
        let showing = UserDefaults.standard.string(forKey: tabsKey + ".showing") ?? ""
        var frontTabs = Set(savedTiles?.fronts ?? [])
        if frontTabs.isEmpty, !showing.isEmpty { frontTabs.insert(showing) }

        let resources = UserDefaults.standard.stringArray(forKey: tabsKey) ?? []
        // Batch-fetch saved ReadingPlaces only when there are book/sermon tabs to restore.
        var placesByUID: [String: ReadingPlace] = [:]
        if !resources.isEmpty {
            for place in actions.fetch(ReadingPlace.self) {
                if let existing = placesByUID[place.uid], existing.updatedAt >= place.updatedAt { continue }
                placesByUID[place.uid] = place
            }
        }
        for resource in resources {
            // A sermon's own tab (lane sermon-items): its one page, where its source has it.
            if let page = SermonItems.page(resource) {
                if session(tab: resource) == nil {
                    let isFront = frontTabs.contains(resource)
                    if isFront {
                        if shelf.page(page) != nil {
                            openBooks.append(sermonTabSession(page, place: placesByUID[page.book.resource], lazy: false))
                        }
                    } else {
                        openBooks.append(sermonTabSession(page, place: placesByUID[page.book.resource], lazy: true))
                    }
                }
                continue
            }
            guard let id = Reading.BookID(resource: resource), !openBooks.contains(where: { $0.tabID == id.resource }) else { continue }
            let place = placesByUID[id.resource]
            guard let start = place.map({ Reading.PageID(book: id, key: $0.key, number: $0.number) }) ?? shelf.firstPage(id) else { continue }
            let isFront = frontTabs.contains(id.resource)
            let session = BookSession(book: id, page: start, shelf: shelf, follow: followDefault(id), lazy: !isFront, paragraph: place?.paragraph)
            openBooks.append(session)
        }
        // Everything read before anything is set: setting `tab` saves the tabs, which would write
        // over the Library's place before it was read (Codex's branch review, 2026-10-18).
        let library = UserDefaults.standard.object(forKey: tabsKey + ".library") as? Int ?? -1
        columnRoom = UserDefaults.standard.data(forKey: tabsKey + ".columnRoom").flatMap { try? JSONDecoder().decode(Tiles.KeptRoom.self, from: $0) }
        tilesBeforeTurn = UserDefaults.standard.data(forKey: tabsKey + ".beforeTurn")
            .flatMap { try? JSONDecoder().decode(Tiles.self, from: $0) }
            .map { ($0, UserDefaults.standard.bool(forKey: tabsKey + ".beforeTurnUpright")) }
        // Bible tabs whose Bible this device has (the page's Bible is the front one's, in readerOptions).
        let savedBibles = UserDefaults.standard.stringArray(forKey: tabsKey + ".bibles") ?? []
        var bibles: [String] = []
        if !savedBibles.isEmpty {
            let has = Set(openLibrary.readingChoices().map(\.id)).union([Self.studyBible])
            for b in savedBibles where has.contains(b) && !bibles.contains(b) {
                bibles.append(b)
            }
        }
        bibleTabs = bibles
        // readerOptions was saved with the first tab's Bible; the tab in front brings its own back.
        let front = UserDefaults.standard.string(forKey: tabsKey + ".frontBible") ?? ""
        if frontBibleTab == nil { firstBible = pageBible }  // (restored once already: the first's is kept)
        if bibles.contains(front), frontBibleTab != front {
            frontBibleTab = front
            readBible(front, quiet: true)
        }
        if let saved = savedTiles {
            placingTiles = true
            tiles = saved
            // A scanned book's tab opens where it was last read, not at the page a word study once
            // turned it to: a relaunch isn't a jump (lane BOOK, W1-29).
            for tab in tiles.allTabs {
                if case .facsimile(let id, let page?)? = TabPage(id: tab), page >= 0 { tiles.replace(tab, with: TabPage.facsimile(id).id) }
            }
            placingTiles = false
        } else {
            // Before tiles (0.89 and earlier): the one strip's tabs in one tile, the Library where
            // it was, the tab that was showing in front, and Notes at the right, as the column was.
            var strip = [Tiles.Tab.bible] + bibleTabs.map { "bible:" + $0 }
            var books = openBooks.map(\.tabID)
            if library >= 0 { books.insert(Tiles.Tab.library, at: min(library, books.count)) }
            strip += books
            let inFront = showing == "library" ? Tiles.Tab.library
                : Reading.BookID(resource: showing).map(\.resource).flatMap { strip.contains($0) ? $0 : nil }
                ?? (bibles.contains(front) ? "bible:" + front : Tiles.Tab.bible)
            tiles = Self.startingTiles(tabs: strip, front: inFront)
        }
        unlinkedColumns = Set((UserDefaults.standard.stringArray(forKey: tabsKey + ".unlinked") ?? []).filter { columnTabIDs.contains($0) })
        keptLookUps = Set((UserDefaults.standard.stringArray(forKey: tabsKey + ".kept") ?? []).filter(tiles.contains))
        // Lane w1-navigation: passing place tabs, read back beside the kept look-ups.
        passingPlaces = Set((UserDefaults.standard.stringArray(forKey: tabsKey + ".passing") ?? []).filter(tiles.contains))
        passingRestored()
        reconcileTiles()
        // 0.89's books beside the text: tiles at the Bible's right (Codex, branch round 1).
        moveBesideBooksIntoTiles()
        // The column as it was before its things were tabs, once (lane Every tab, E3).
        bringColumnIntoTilesOnce()
        followBibleFront()
        saveTabs()
    }

    // MARK: Where you are in each book (synced)

    /// The newest place kept for a book; any older copies (made on two devices before they
    /// synced) are removed.
    func readingPlace(_ id: Reading.BookID) -> ReadingPlace? { readingPlace(uid: id.resource) }

    /// The newest place kept under a resource: a book's, or a scanned book's ("facsimile:<id>").
    func readingPlace(uid: String) -> ReadingPlace? {
        actions.fetch(ReadingPlace.self, #Predicate { $0.uid == uid }).max { $0.updatedAt < $1.updatedAt }
    }

    /// Books you're reading, the latest first, one row a book: a book read in two copies (the
    /// Library's and his vault's) is the copy read last (lane BOOK, W1-65). Only books: a scanned
    /// book's place opens it and counts in the Library, but takes no reading list's row. Finished ones
    /// leave the list (LibraryTab.swift's `finishReading` keeps the place; decision 115 retired the old
    /// way off the list, which deleted it).
    func readingPlaces() -> [ReadingPlace] {
        _ = revision
        let stamp = self.stamp(of: ["ReadingPlace"]), clean = !actions.context.hasChanges
        if clean, let memo = readingPlacesMemo, memo.stamp == stamp { return memo.places }
        let all = actions.fetch(ReadingPlace.self).filter { Reading.BookID(resource: $0.uid) != nil }
        let finished = Set(Dictionary(grouping: all, by: \.uid).filter { StudyActions.isFinished($0.value) }.keys)
        var seen = Set<String>()
        let built = all.sorted { $0.updatedAt > $1.updatedAt }.filter { !finished.contains($0.uid) && seen.insert(workID($0.uid)).inserted }
        if clean { readingPlacesMemo = (stamp, built) }
        return built
    }

    /// The copies of a book that are one book (Catalog.aliasMap), by resource.
    var bookAliases: [String: String] {
        if let found = aliasCache { return found }
        // The launch's worker has it, or is working it out and is waited for, or hasn't begun and it is worked
        // out here as it always was (`warmAliases`, LaunchHold.swift): the same map either way.
        let made = LaunchPhases.span(.aliases) { aliasWarm.value { Catalog.aliasMap(shelf: shelf) } }
        aliasCache = made
        return made
    }

    /// The one book a copy is: the classic book's resource for his vault's copy, else itself.
    func workID(_ resource: String) -> String { bookAliases[resource] ?? resource }

    /// Every copy of the book a resource is, itself first.
    func copies(of resource: String) -> [String] {
        let work = workID(resource)
        return [resource] + ([work] + bookAliases.filter { $0.value == work }.map(\.key).sorted()).filter { $0 != resource }
    }

    /// Keeps the place you're at in a book: at once when it's opened or the page turns, else a
    /// few seconds after the last scroll, so reading isn't a stream of saves to sync.
    func rememberPlace(of id: Reading.BookID, page: Reading.PageID, paragraph: Int, force: Bool = false) {
        let title = shelf.pageTitle(page) ?? ""
        let place = readingPlace(id)
        let samePage = place?.key == page.key && place?.number == page.number
        if samePage, place?.paragraph == paragraph, !force { return }
        if samePage, !force, let place, Date.now.timeIntervalSince(place.updatedAt) < 4 {
            placeTask?.cancel()
            placeTaskBook = id
            placeTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.rememberPlace(of: id, page: page, paragraph: paragraph, force: true)
            }
            return
        }
        keepPlace(uid: id.resource, place: place, key: page.key, number: page.number, paragraph: paragraph, title: title)
    }

    /// Writes a resource's place: its newest copy turned there, else a new one.
    private func keepPlace(uid: String, place: ReadingPlace?, key: String, number: Int, paragraph: Int, title: String) {
        // Copies made on two devices before they synced: one again, the newest kept.
        let extras = actions.fetch(ReadingPlace.self, #Predicate { $0.uid == uid }).filter { $0 !== place }
        // Finished and reopened travel with the copy kept, so a scroll saved on one device never
        // wipes a Finished made on another (Codex's plan review, 2026-10-18).
        if let place, !extras.isEmpty { StudyActions.mergeFinish(into: place, from: extras) }
        for extra in extras { context.delete(extra) }
        if let place {
            place.key = key
            place.number = number
            place.paragraph = paragraph
            place.title = title
            place.updatedAt = .now
        } else {
            context.insert(ReadingPlace(uid: uid, key: key, number: number, paragraph: paragraph, title: title))
        }
        try? context.save()
    }

    // MARK: Where you are in a scanned book (lane BOOK, W1-29)

    /// Where a scanned book opens: the page asked for (a word study's place), else where it was last
    /// read on any device (its reading place), else its first page.
    func facsimileStart(_ id: String, asked: Int?) -> Int? {
        asked ?? readingPlace(uid: "facsimile:" + id)?.number
    }

    /// Keeps the page a scanned book is at as its reading place: the scan's id, the page's index, its
    /// printed label. The reader calls it once the page has settled, not on every page scrolled past.
    func rememberFacsimilePage(_ id: String, page: Int, label: String) {
        let uid = "facsimile:" + id
        let place = readingPlace(uid: uid)
        if place?.number == page, place?.title == label { return }
        keepPlace(uid: uid, place: place, key: id, number: page, paragraph: 1, title: label)
    }

    // MARK: Notes and highlights on a page

    /// Live notes on a page, each with its words as the page now has them (Reading.locate),
    /// in reading order.
    func notes(onPage page: Reading.Page, paragraph: Int? = nil) -> [(note: Note, anchor: Anchor)] {
        var seen = Set<String>()
        return notePlaces(onPage: page).filter { pair in
            (paragraph.map { pair.anchor.start <= $0 && pair.anchor.end >= $0 } ?? true) && seen.insert(pair.note.uid).inserted
        }
    }

    /// All places on a page before deduplication, so a note attached to paragraphs 2 and 8
    /// has a pen and opens at both paragraphs, while the page's list shows the note once.
    func notePlaces(onPage page: Reading.Page) -> [(note: Note, anchor: Anchor)] {
        _ = revision
        guard let lookup = attachmentLookup() else { return [] }
        let resource = page.id.book.resource, key = page.id.key, number = page.id.number
        let pageKey = NoteAttachmentLookup.key(resource, key, number)
        var places: [(note: Note, anchor: Anchor)] = []
        for n in lookup.originalByPage[pageKey] ?? [] {
            if let located = Reading.locate(n.anchor, in: page) { places.append((n, located)) }
        }
        for row in lookup.byPage[pageKey] ?? [] {
            guard let note = lookup.notes[row.noteUID] else { continue }
            // A vanished quote stays unresolved, as an ordinary note does. Never put its
            // marker on whichever unrelated paragraph inherited the old numeric position.
            if let located = Reading.locate(row.anchor, in: page),
               !places.contains(where: { $0.note.uid == note.uid && $0.anchor == located }) {
                places.append((note, located))
            }
        }
        return places.sorted { ($0.anchor.start, $0.anchor.startOffset, $1.note.createdAt) < ($1.anchor.start, $1.anchor.startOffset, $0.note.createdAt) }
    }

    func marks(onPage page: Reading.Page) -> [(mark: Mark, anchor: Anchor)] {
        _ = revision
        let resource = page.id.book.resource, key = page.id.key, number = page.id.number
        return actions.liveMarks(#Predicate { $0.resource == resource && $0.book == key && $0.chapter == number })
            .compactMap { m in Reading.locate(m.anchor, in: page).map { (m, $0) } }
    }

    /// Every live note in a book, in reading order of its pages as far as they're known.
    func notes(inBook id: Reading.BookID) -> [Note] {
        _ = revision
        let resource = id.resource
        guard let lookup = attachmentLookup() else { return [] }
        let attached = Set(lookup.rows.filter { $0.resource == resource && $0.deletedAt == nil }.map(\.noteUID))
        return lookup.notes.values.filter { $0.resource == resource || attached.contains($0.uid) }
            .sorted { ($0.book, $0.chapter, $0.start, $0.startOffset) < ($1.book, $1.chapter, $1.start, $1.startOffset) }
    }

    /// The page laid out for its text view, with the key it redraws on. `plan`: the page's room
    /// beside the text (the writing margin; Study sets the text smaller), and the room opened after
    /// paragraphs for writing under them (lane Pen on books).
    func layout(_ session: BookSession, dark: Bool, plan: PageRoom.Plan? = nil) -> (key: String, layout: ChapterLayout)? {
        guard let page = session.page else { return nil }
        let look = ReadingLook.shared.style
        let fontSize = plan.map { PageRoom.textSize(CGFloat(bookFontSize), plan: $0) } ?? CGFloat(bookFontSize)
        let measureEms = plan.flatMap { ($0.writingWidth ?? $0.measure).map { Double($0 / fontSize) } }
        let room = bookRoomSpacing(session, fontSize: fontSize, measureEms: measureEms)
        let roomKey = room.sorted { $0.key < $1.key }.map { "\($0.key):\(Int($0.value))" }.joined(separator: ",")
        // Key the layout on this page's actual marks and notes rather than global `revision`, so
        // unrelated Bible highlights, prayers, or sync imports never re-layout open books (Wave 1).
        let pageMarks = marks(onPage: page)
        let pageNotes = notePlaces(onPage: page)
        let markStamp = pageMarks.map { "\($0.mark.uid):\($0.mark.color):\($0.mark.style):\($0.anchor.start)-\($0.anchor.end):\($0.anchor.startOffset)-\($0.anchor.endOffset)" }.joined(separator: ",")
        let noteStamp = pageNotes.map { "\($0.note.uid):\($0.anchor.start)-\($0.anchor.end):\($0.anchor.startOffset)-\($0.anchor.endOffset)" }.joined(separator: ",")
        let key = "\(page.id.id)#\(fontSize)-\(dark)-\(look.key)-\(page.sha256.prefix(12))-\(roomKey)-\(markStamp)-\(noteStamp)"
        if let cached = bookLayouts[session.id], cached.key == key { return cached }
        // A note on overlapping ranges still counts once at each paragraph's pen.
        var seenMarkers = Set<String>()
        var markers: [Anchor] = []
        for pair in pageNotes where pair.anchor.start <= pair.anchor.end {
            for paragraph in pair.anchor.start...pair.anchor.end where seenMarkers.insert("\(pair.note.uid):\(paragraph)").inserted {
                var marker = pair.anchor
                marker.start = paragraph; marker.end = paragraph
                markers.append(marker)
            }
        }
        let layout = ChapterLayout(page: page, marks: pageMarks, notes: markers,
                                   fontSize: fontSize, dark: dark, look: look, room: room,
                                   pictures: { [vault] path in vault.image(path).flatMap { PlatformImage(data: $0) } },
                                   books: referenceBooks) { [library] ref in
            Self.preview(ref, library: library)
        }
        bookLayouts[session.id] = (key, layout)
        return (key, layout)
    }

    /// A reference's verses for its tooltip (the first few, in your NASB95).
    nonisolated static func preview(_ ref: PassageRef, library: Library) -> String? {
        let last = ref.endChapter != nil ? 999 : (ref.endVerse ?? ref.verse ?? 999)
        let verses = library.verses(ref.book, ref.chapter, ref.verse ?? 1, last, 4)
        guard !verses.isEmpty else { return nil }
        let words = verses.map { "\($0.verse) \($0.text)" }.joined(separator: " ")
        return ref.formatted + "\n" + words + (verses.count == 4 && (ref.verse ?? 1) + 3 < last ? " …" : "")
    }

    // MARK: Linked: the Bible and books following each other

    /// The Bible is on screen: a Bible tab is its tile's front (decision 118; Codex: what shows comes
    /// from each tile's front, not one tab in front).
    var bibleShowing: Bool { bibleOnScreen }

    /// Books on screen that follow the Bible: books in front of their tiles, and the column beside
    /// the text's while the Bible is on screen.
    var linkedBooksShowing: [BookSession] {
        var shown = openBooks.filter { $0.pinned == nil && onScreen($0.book) }
        if bibleOnScreen, besideOpen {
            shown += besideColumns.compactMap { besideBooks[$0] }
        }
        return shown.filter(\.linked)
    }

    private func locked(against from: String) -> Bool {
        guard let lock = followLock, lock.until > .now else { return false }
        return lock.from != from
    }

    /// The Bible's reader settled on a verse (scrolling, a new chapter): linked books on screen
    /// turn to it, unless a book just moved the Bible there.
    func bibleRead(verse: Int) {
        guard !locked(against: "bible"), Date.now.timeIntervalSince(launchedAt) > 2 else { return }
        let here = PassageRef(book: location.book, chapter: location.chapter, verse: verse)
        for session in linkedBooksShowing where !session.movedByReader {
            follow(session, to: here)
        }
    }

    func follow(_ session: BookSession, to passage: PassageRef) {
        if session.missing != nil { session.missing = nil }
        if let page = session.page, let n = page.paragraph(for: passage) {
            // Already on the page: to the paragraph, unless it's on screen at the top already.
            if session.page?.passage(at: session.topParagraph).map({ $0.book == passage.book && $0.chapter == passage.chapter && ($0.verse ?? 1) == (passage.verse ?? 1) }) == true { return }
            guard n != session.topParagraph else { return }
            followLock = ("bible", .now.addingTimeInterval(0.9))
            session.go(to: page.id, paragraph: n, following: true)
            return
        }
        guard let (page, paragraph) = shelf.page(in: session.book, for: passage) else {
            // Nothing on the book now read: say so (BookReader's line) rather than stop silently.
            if session.book.kind == .commentary, !shelf.commentaryHas(session.book.id, book: passage.book, chapter: passage.chapter) {
                session.missing = passage
            }
            return
        }
        followLock = ("bible", .now.addingTimeInterval(0.9))
        session.go(to: page, paragraph: paragraph, following: true)
    }

    /// "Darby has nothing on Genesis": a following commentary's line while the Bible is in a book it lacks.
    func missingHere(_ session: BookSession) -> String? {
        guard let passage = session.missing else { return nil }
        let name = session.info.map { $0.kind == .commentary && !$0.author.isEmpty ? $0.author : $0.title } ?? session.book.id
        return "\(name) has nothing on \(passage.book)"
    }

    /// The work of a missing commentary's series that has the passage (CommentarySeries), by source id.
    func seriesPartner(_ session: BookSession) -> String? {
        guard let passage = session.missing, session.book.kind == .commentary else { return nil }
        return CommentarySeries.partner(of: session.book.id, book: passage.book) {
            self.shelf.commentaryHas($0, book: passage.book, chapter: passage.chapter)
        }
    }

    /// A linked book was scrolled to a paragraph: the Bible goes to the passage it's on.
    func bookRead(_ session: BookSession, paragraph: Int) {
        session.topParagraph = paragraph
        session.placeMeasured = true
        rememberPlace(of: session.book, page: session.pageID, paragraph: paragraph)
        // Only a book that follows both ways leads the Bible (Follows the Bible never moves it).
        guard session.follow == .both, bibleShowing, session.movedByReader || (!locked(against: session.id.uuidString) && Date.now.timeIntervalSince(launchedAt) > 2),
              let passage = session.page?.passage(at: paragraph), passage != session.lastLed else { return }
        session.lastLed = passage
        followLock = (session.id.uuidString, .now.addingTimeInterval(0.9))
        lead(to: passage)
    }

    /// How a work opens: as it was last set to follow on this device; else a commentary follows the
    /// Bible without moving it (the author, 2026-10-29: "default commentaries to Follows the Bible"), a
    /// book that follows Scripture page by page follows both ways, and the rest are unlinked. Only a
    /// new tab's start: each tab keeps its own (the integrator, lane BOOK).
    func followDefault(_ id: Reading.BookID) -> BookFollow {
        if id.kind == .otherBook { return .off }
        if let saved = (defaults.dictionary(forKey: Self.followKey)?[id.resource] as? String).flatMap(BookFollow.init(rawValue:)) { return saved }
        if id.kind == .commentary { return .bible }
        return shelf.follows(id) ? .both : .off
    }

    static let followKey = "bookFollow"

    /// A book tab's following, chosen: that tab's, and how the work opens next on this device.
    func setFollow(_ session: BookSession, _ follow: BookFollow) {
        session.follow = follow
        session.lastLed = nil
        if follow == .off { session.missing = nil }
        let resource = session.book.resource
        if besideBooks.values.contains(where: { $0 === session }) { besideTabs.setLinked("book:" + resource, follow != .off) }
        guard Self.keepsViewSettings || defaults !== UserDefaults.standard else { return }
        var saved = defaults.dictionary(forKey: Self.followKey) ?? [:]
        saved[resource] = follow.rawValue
        defaults.set(saved, forKey: Self.followKey)
    }

    /// Moves the Bible to a passage without selecting it (it isn't a jump: no Back).
    private func lead(to passage: PassageRef) {
        if location != Location(book: passage.book, chapter: passage.chapter) {
            guard books.contains(where: { $0.name == passage.book }) else { return }
            location = Location(book: passage.book, chapter: passage.chapter)
        }
        let verse = passage.verse ?? 1
        if readingVerse != verse { readingVerse = verse }
        bibleScrollVerse = verse
        bibleScrollToken += 1
    }

    /// A reference clicked in a book: the Bible goes there when it's on screen (as a link in a
    /// linked Logos panel does); else a peek at it, with Open.
    func openReference(_ ref: PassageRef, from session: BookSession) {
        if bibleShowing {
            followLock = (session.id.uuidString, .now.addingTimeInterval(1.2))
            let surfaceBefore = surface
            show(ref)
            surface = surfaceBefore
        } else {
            let end = ref.endChapter != nil ? (library.chapter(ref.book, ref.chapter)?.verses.last?.number ?? 999) : (ref.endVerse ?? ref.verse ?? 1)
            session.peeking = PeekPassage(passage: Daily.Passage(book: ref.book, chapter: ref.chapter, start: ref.verse ?? 1, end: max(ref.verse ?? 1, end)))
        }
    }
}
