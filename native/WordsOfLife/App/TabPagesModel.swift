import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

// The pages that were sheets, as tabs (Model/TabPages.swift, lane Every tab). Every caller still
// says what it always said (`searching = true`, `studying = item`, `libraryOpening = .topic(12)`,
// `reviewingDrafts = true`…); on the Mac and the iPad that opens the page's tab in the tiles (its
// one tab brought forward where it is), and asks whether it's in front. The iPhone shows one page at
// a time (PhoneRoot), so there these stay the sheets they were (`searchSheet`…).
//
// Set false, a page's flag never closes its tab: the tab stays where it was put until its × (a
// caller that closed the sheet before showing a passage now leaves the page open beside the Bible).

extension AppModel {
    // MARK: Back from Search (W1-11)

    struct SearchReturn: Equatable {
        var tab: String?
        var tile: String?
        var state: SearchState
    }

    /// Only an explicit Search hit calls this, before the Bible is brought forward. Search still
    /// on screen beside the Bible needs no return entry. Nil tab and tile mean the iPhone's sheet.
    func searchReturn(onPhone: Bool = Device.isPhone) -> SearchReturn? {
        if onPhone { return SearchReturn(state: keptSearch) }
        func shown(_ tiles: Tiles) -> Tiles {
            tilesRoom.width > 0 && tilesRoom.height > 0 ? tiles.shown(in: tilesRoom, single: tilesSingle) : tiles
        }
        guard shown(tiles).fronts.contains(TabPage.search.id),
              !shown(tilesShowingBible()).fronts.contains(TabPage.search.id),
              let tile = tiles.tile(holding: TabPage.search.id) else { return nil }
        return SearchReturn(tab: TabPage.search.id, tile: tile.id, state: keptSearch)
    }

    /// An open tab comes back as it is now. The phone's sheet is rebuilt, running the kept search
    /// afresh; neither moves the Bible or makes a Forward entry.
    func returnToSearch(_ search: SearchReturn) -> Bool {
        if let tab = search.tab {
            guard tiles.contains(tab) else { return false }
            // The scroll's last lift saves first; a refused save keeps it showing, with its Retry.
            guard canLeaveSermonScroll(to: .search) else { return true }
            tiles.select(tab)
            column = .content
            saveTabs()
        } else {
            keptSearch = search.state
            if let original = search.state.original {
                originalSearchSheet = .init(query: search.state.query, book: original.book, filter: original)
            } else {
                searchSheet = true
            }
        }
        return true
    }

    // MARK: Opening a page's tab

    /// Opens a page's tab, in the tile read in (as Today, Prayer and Memory open), or brings it
    /// forward where it is. A kind a window holds one of (Search, Clippings, the Topic Guide…) is
    /// turned to this page where it's open.
    func openPage(_ page: TabPage, in tile: String? = nil, newTab: Bool = false) {
        guard canLeaveSermonScroll(to: page) else { return }
        FeatureUse.countPage(page)
        TimingLog.action(opened: TimingScreen(page))
        // A destination outside the popup must be usable immediately. Internal popup links use
        // its own NavigationPath instead, without asking for a tab.
        closeWordStudyPopup()
        if page.onePerWindow, let open = tiles.allTabs.first(where: { TabPage(id: $0).map { $0.kind == page.kind } ?? false }),
           open != page.id {
            tiles.replace(open, with: page.id)
        }
        #if os(macOS)
        // A ⌘-click opens a look-up in a tab of its own, as a browser's does.
        let newTab = newTab || NSEvent.modifierFlags.contains(.command)
        #endif
        if page.isLookUp, !newTab, let reused = lookUpTab(for: tile) {
            reuseLookUp(reused, for: page)
            return
        }
        tiles.open(page.id, in: tile)
        column = .content
        saveTabs()
    }

    // MARK: Look-ups reused (lane TABS, W1-25; D8)

    /// The look-up tab a new look-up turns into: in the tile it would open in (the tile asked for, else
    /// the tile read in, Mac and iPad alike), its front when that's a look-up, else the look-up shown
    /// there last; never one he kept. Nil with none (a new tab, as before).
    func lookUpTab(for tile: String?) -> String? {
        let target = tile.flatMap { id in tiles.tiles.first { $0.id == id } } ?? tiles.tiles.first { $0.id == tiles.readingTile }
        guard let target else { return nil }
        let candidates = ([target.front].compactMap { $0 } + target.recent + target.tabs)
        return candidates.first { id in TabPage(id: id)?.isLookUp == true && !keptLookUps.contains(id) }
    }

    /// The look-up tab turned into another look-up, in its place and in front; the one before kept for Back.
    func reuseLookUp(_ old: String, for page: TabPage) {
        guard old != page.id else { tiles.select(old); return }
        if tiles.contains(page.id) {
            // Open already: that tab comes forward (two tabs never hold one look-up).
            tiles.select(page.id)
        } else {
            lookUpBack[page.id] = Array(((lookUpBack[old] ?? []) + [old]).suffix(20))
            lookUpBack[old] = nil
            pagePaths[old] = nil
            pageStacks[old] = nil
            tiles.replace(old, with: page.id)
            tiles.select(page.id)
        }
        column = .content
        saveTabs()
    }

    /// Back in a reused look-up tab: the look-up before, in its place.
    func lookUpGoBack(_ id: String) {
        guard var back = lookUpBack[id], let previous = back.popLast() else { return }
        // Open in a tab of its own since: that tab comes forward, this one keeps its look-up.
        if tiles.contains(previous) {
            lookUpBack[id] = back.isEmpty ? nil : back
            tiles.select(previous)
            saveTabs()
            return
        }
        lookUpBack[id] = nil
        lookUpBack[previous] = back.isEmpty ? nil : back
        if sermonHitTab == id { sermonHitTab = previous }
        tiles.replace(id, with: previous)
        tiles.select(previous)
        saveTabs()
    }

    /// A look-up tab kept as its own (its tab menu's Keep This Tab): never turned into another.
    func keepLookUp(_ id: String, _ keep: Bool = true) {
        if keep { keptLookUps.insert(id) } else { keptLookUps.remove(id) }
        saveTabs()
    }

    /// The page's tab is its tile's front, wherever (on screen).
    func pageShows(_ page: TabPage) -> Bool { tiles.fronts.contains(page.id) }

    /// A page's tab of this kind is open in the window.
    func pageOpen(kind: String) -> TabPage? {
        tiles.allTabs.lazy.compactMap(TabPage.init(id:)).first { $0.kind == kind }
    }

    // MARK: The pages' flags, as callers know them

    var searching: Bool {
        get { Device.isPhone ? searchSheet : pageShows(.search) && originalScope == nil && sermonScope == nil }
        set {
            if Device.isPhone { searchSheet = newValue; return }
            guard newValue else { return }
            originalScope = nil
            sermonScope = nil
            openPage(.search)
        }
    }

    /// Search the Greek and Hebrew on these words: the Search tab, in that scope.
    var originalSearch: OriginalSearch.Opening? {
        get { Device.isPhone ? originalSearchSheet : (pageShows(.search) ? originalScope : nil) }
        set {
            if Device.isPhone { originalSearchSheet = newValue; return }
            guard let newValue else { return }
            originalScope = newValue
            originalAsks += 1
            sermonScope = nil
            openPage(.search)
        }
    }

    /// Search the sermons on these words: the Search tab, in that scope; the iPhone's sheet.
    var sermonSearch: SermonSearch.Opening? {
        get { Device.isPhone ? sermonSearchSheet : (pageShows(.search) ? sermonScope : nil) }
        set {
            if Device.isPhone { sermonSearchSheet = newValue; return }
            guard let newValue else { return }
            originalScope = nil
            sermonScope = newValue
            openPage(.search)
        }
    }

    /// Opens a sermon found at the paragraph that holds the words. Vault sermons share one tab, as
    /// look-ups do: Keep This Tab or a ⌘-click (the Mac's) keeps one.
    func openSermonHit(_ place: SermonSearch.Place) {
        switch place {
        case .vault(let id, let at, let block):
            let page = TabPage.vaultDocument(id: id, at: at, block: block)
            guard canLeaveSermonScroll(to: page) else { return }
            #if os(macOS)
            let newTab = NSEvent.modifierFlags.contains(.command)
            #else
            let newTab = false
            #endif
            if !Device.isPhone, !newTab, let old = sermonHitTab, tiles.contains(old), !keptLookUps.contains(old) {
                closeWordStudyPopup()
                reuseLookUp(old, for: page)
            } else {
                vaultOpening = .init(id: id, at: at, clippingBlock: block)
            }
            if !Device.isPhone, !newTab || sermonHitTab == nil { sermonHitTab = page.id }
        case .spurgeon(let id, let block):
            libraryOpening = .sermon(id, at: block)
        case .sermonIndex(let id, let block):
            // SermonIndex's open only in their own sermon tab, at the paragraph (lane content-sermonindex).
            openSermonTab(Sermons.page(of: id), block: block)
        }
    }

    var studying: ReferenceData.Item? {
        get {
            if Device.isPhone { return studySheet }
            if let popup = wordStudyPopup { return popup.shown ?? popup.item }
            return studiedLast.flatMap { tiles.contains(TabPage.reference($0).id) ? $0 : nil }
        }
        set {
            if Device.isPhone { studySheet = newValue; return }
            guard let item = newValue else {
                if wordStudyPopup != nil { closeWordStudyPopup() }
                return
            }
            if let popup = wordStudyPopup {
                popup.path.append(item)
                return
            }
            if item.kind == .word {
                wordStudyPopup = WordStudyPopupState(item: item, at: studyingAt)
                return
            }
            studiedLast = item
            openPage(.reference(item))
        }
    }

    var vaultOpening: VaultData.Opening? {
        get {
            if Device.isPhone { return vaultSheet }
            guard case .vaultDocument(let id, let at, let block)? = tiles.activeFront.flatMap(TabPage.init(id:)) else { return nil }
            return VaultData.Opening(id: id, at: at, clippingBlock: block)
        }
        set {
            // A chapter of one of his vault's books opens in that book's tab, as the Library opens a
            // classic book's section (decision 115's rule; lane BOOK, W1-65); sermons, notes and hubs
            // keep their page.
            if let o = newValue, openVaultBookChapter(o) { return }
            if Device.isPhone { vaultSheet = newValue; return }
            guard let o = newValue else { return }
            openPage(.vaultDocument(id: o.id, at: o.at, block: o.clippingBlock))
        }
    }

    /// A vault document of kind book in its book's reader tab, at the clipping's block where one is
    /// given; false for any other document.
    func openVaultBookChapter(_ opening: VaultData.Opening) -> Bool {
        guard let card = vault.document(opening.id)?.card, card.kind == "book" else { return false }
        let book = Reading.BookID(kind: .vault, id: card.collection)
        guard shelf.info(book) != nil else { return false }
        let page = Reading.PageID(book: book, key: card.path, number: 1)
        let paragraph = opening.clippingBlock.flatMap { b in shelf.page(page)?.paragraphs.firstIndex { ($0.block ?? -1) >= b }.map { $0 + 1 } }
        openBook(book, page: page, paragraph: paragraph)
        return true
    }

    var browsingVault: Bool {
        get { Device.isPhone ? vaultBrowserSheet : pageShows(.vault) }
        set { if Device.isPhone { vaultBrowserSheet = newValue } else if newValue { openPage(.vault) } }
    }

    /// A Library page as a look-up: a classic book or one of Spurgeon's sermons opens in its reader
    /// tab, never as a page (decision 115); the rest open as their own tab.
    var libraryOpening: OpenLibrary.Page? {
        get {
            if Device.isPhone { return librarySheet }
            guard case .library(let page)? = tiles.activeFront.flatMap(TabPage.init(id:)) else { return nil }
            return page
        }
        set {
            guard let page = newValue else {
                if Device.isPhone { librarySheet = nil }
                return
            }
            closeWordStudyPopup()
            if openInReader(page) { return }
            if Device.isPhone { librarySheet = page; return }
            // A page from a page goes into its tab; the Topic Guide and the studies, one a window, are
            // turned where they are instead.
            if !TabPage.library(page).onePerWindow, pushIntoFrontPage(page) { return }
            openPage(.library(page))
        }
    }

    /// A scanned book at a page (a word study's place in Gesenius or Trench): its tab, the one tab
    /// of that book turned to the page; the list of them, and anything on the iPhone, the cover it was.
    var facsimileOpening: FacsimileTarget? {
        get {
            // The cover asked for (the list of them) before a book's tab in front (Codex, round 2).
            if Device.isPhone || facsimileSheet != nil { return facsimileSheet }
            guard case .facsimile(let id, let page)? = tiles.activeFront.flatMap(TabPage.init(id:)) else { return nil }
            return FacsimileTarget(facsimile: id, page: page)
        }
        set {
            if newValue != nil { closeWordStudyPopup() }
            guard let target = newValue, let id = target.facsimile, !Device.isPhone else { facsimileSheet = newValue; return }
            let page = TabPage.facsimile(id, page: target.page)
            if let open = facsimileTab(id), open != page.id { tiles.replace(open, with: page.id) }
            openPage(page)
        }
    }

    /// The tab a scanned book is open in, at whatever page: one tab a book, however it was opened.
    func facsimileTab(_ id: String) -> String? {
        tiles.allTabs.first { tab in
            if case .facsimile(id, _)? = TabPage(id: tab) { return true } else { return false }
        }
    }

    var reviewingDrafts: Bool {
        get { Device.isPhone ? draftsSheet : pageShows(.drafts) }
        set { if Device.isPhone { draftsSheet = newValue } else if newValue { openPage(.drafts) } }
    }

    var browsingSermons: Bool {
        get { Device.isPhone ? sermonsSheet : pageShows(.sermons) }
        set { if Device.isPhone { sermonsSheet = newValue } else if newValue { openPage(.sermons) } }
    }

    var showingReadiness: Bool {
        get { Device.isPhone ? readinessSheet : pageShows(.readiness) }
        set { if Device.isPhone { readinessSheet = newValue } else if newValue { openPage(.readiness) } }
    }

    /// My words (lane my-words): a tab on the Mac and iPad, a sheet on the iPhone.
    var showingMyWords: Bool {
        get { Device.isPhone ? myWordsSheet : pageShows(.myWords) }
        set { if Device.isPhone { myWordsSheet = newValue } else if newValue { openPage(.myWords) } }
    }

    var askingNotes: Bool {
        get { Device.isPhone ? askingNotesSheet : pageShows(.askNotes) }
        set { if Device.isPhone { askingNotesSheet = newValue } else if newValue { openPage(.askNotes) } }
    }

    /// A page opened from a page (a topic from an article, a word from a topic) goes into the front
    /// page's own tab, with Back (choice 3 of the pitch), not a tab of its own each time.
    /// On the Mac, whose click makes a tile the active one; an iPad's tap doesn't, so there a page
    /// from a page's own links goes in through its view (`pagePush`) and the rest open as tabs.
    func pushIntoFrontPage(_ value: some Hashable) -> Bool {
        #if !os(macOS)
        return false
        #else
        guard let front = tiles.activeFront, let page = TabPage(id: front) else { return false }
        switch page {
        case .library, .reference, .vaultDocument, .about:
            pagePaths[front, default: NavigationPath()].append(value)
            pageStacks[front, default: []].append(AnyHashable(value))
            return true
        default:
            return false
        }
        #endif
    }

    /// A Library page, a scanned book or a work's About page picked in the Library (Catalog.Work's
    /// `opens`): the Library tab turns into it, as it does into a work (decision 118); `newTab` (Open
    /// in New Tab, a ⌘-click) keeps the Library and opens it beside; picked for a new tile (⌥⌘O),
    /// in a new tile to the Bible's right.
    func openFromLibrary(_ page: TabPage, newTab: Bool = false) {
        closeWordStudyPopup()
        let fromLibrary = showingLibrary
        #if os(macOS)
        // A ⌘-click opens it beside, as a browser's does.
        let newTab = newTab || NSEvent.modifierFlags.contains(.command)
        #endif
        // A scanned book open already (at a word study's page, say): that tab, brought forward.
        if !Device.isPhone, case .facsimile(let id, _) = page, let open = facsimileTab(id) {
            tiles.select(open)
            column = .content
            saveTabs()
            return
        }
        if Device.isPhone {
            // The Library tab to the front first, so the page shows (a Library work's link from another tab).
            if !fromLibrary { showFrontLibrary() }
            switch page {
            case .library(let p): libraryPath.append(p)
            case .about(let s): libraryPath.append(LibraryRoute.about(s))
            case .facsimile(let id, _): libraryPath.append(LibraryRoute.facsimile(id))
            default: break
            }
            return
        }
        if fromLibrary, libraryPlacement == .beside {
            closeLibraryTab()
            let bible = tiles.tile(holding: tiles.allTabs.first(where: Tiles.Tab.isBible) ?? "")?.id ?? tiles.readingTile
            tiles.openInNewTile(page.id, beside: bible, edge: .right)
            saveTabs()
        } else if fromLibrary, !newTab, tiles.contains(Tiles.Tab.library) {
            libraryPath = NavigationPath(); libraryStack.removeAll()
            libraryPlacement = .reader
            tiles.replace(Tiles.Tab.library, with: page.id)
            saveTabs()
        } else {
            openPage(page, in: newTab ? tiles.tile(holding: Tiles.Tab.library)?.id : nil)
            if newTab, tiles.contains(Tiles.Tab.library) { tiles.select(Tiles.Tab.library); saveTabs() }
        }
    }

    /// The sidebar's Clippings and Trash, and the iPad's More › Clippings.
    func showClippings() { openPage(.clippings) }
    func showTrash() { openPage(.trash) }

    /// The Journal page (lane journal), the list of journal days: its tab on the Mac and the iPad;
    /// on the iPhone, which shows one page at a time, pushed on Browse (PhoneRoot), where its row is.
    /// A day's own page opens through `openJournalDay` (App/JournalModel.swift), never from here.
    func showJournal() {
        if Device.isPhone {
            phoneTab = .browse
            JournalRoutes.shared.phonePage = true
        } else {
            openPage(.journal)
        }
    }

    /// FASTER Scale Statistics (lane faster-stats), from its row on the Journal page: a tab beside the
    /// Journal's on the Mac and the iPad; on the iPhone pushed after the Journal page, Back to it.
    func showFasterStats() {
        guard showsFasterStats else { return }
        if Device.isPhone {
            JournalRoutes.shared.statsPage = true
        } else {
            openPage(.fasterStats)
        }
    }

    /// Whether the statistics are offered: his edition, with the behaviours' file on the device.
    var showsFasterStats: Bool { JournalDays.printsFaster && !FasterScale.stages.isEmpty }

    /// The journal days' behaviours, read for the statistics page (one per study).
    var fasterCheckIns: FasterCheckIns { FasterCheckIns.of(context) }

    func refreshFasterStats(period: Int, today: String) async {
        await fasterCheckIns.refresh(actions, period: period, today: today)
    }

    /// A page's name in its tab. A name read from a reference file is read once per window.
    func title(of page: TabPage) -> String {
        switch page {
        case .verseStory: return "This verse's history"
        case .unanchored: return "Unanchored marks"
        case .search: return sermonScope != nil ? "Search Sermons" : originalScope == nil ? "Search" : "Search the Greek and Hebrew"
        case .clippings: return "Clippings"
        case .drafts: return "Drafts from Claude"
        case .sermons: return "Sermons I heard"
        case .sermonScroll(let uid):
            // A journal day's tab is named by its day, "Journal, Wed 2 Dec" (lane journal): read from
            // the uid, never the record, and kept, since a day's name never changes.
            guard let day = JournalDays.day(of: uid) else { return actions.sermon(uid)?.displayTitle ?? "Sermon" }
            if let known = pageTitles[page.id] { return known }
            let made = JournalDays.tabTitle(day)
            pageTitles[page.id] = made
            return made
        case .leaf(let uid): return leafTabTitle(uid)
        case .journal: return "Journal"
        case .fasterStats: return FasterStats.title
        case .trash: return "Trash"
        case .readiness: return "Ready for Sunday"
        case .myWords: return "My words"
        case .askNotes: return "Ask my notes"
        case .manuscripts: return "Manuscripts"  // w1-writing
        case .manuscript(let uid): return actions.manuscript(uid)?.title ?? "Manuscript"
        case .sermonPreps: return "Sermon preparations"
        case .sermonPrep(let uid): return actions.sermonPrep(uid)?.displayTitle ?? "Sermon preparation"
        case .vault: return "Obsidian vault"
        case .word: return wordBeside.map { "Word: " + $0.info.label } ?? "Word"
        case .passage(let link): return PassageLinks.target(of: link).map(PassageLinks.label) ?? "Passage"
        // Lane w1-lesson
        case .lessons: return "Group lessons"
        case .lesson(let uid): return actions.lesson(uid).map { l in
            let title = actions.lessonText(uid, .title)
            // w1-wave review: the passage first, so a shortened tab still says which lesson.
            return title.isEmpty ? l.passage.label + " · Group lesson" : title
        } ?? "Group lesson"
        case .reference(let item): return item.name.isEmpty ? item.id : item.name
        case .library(.guide(let q)): return q.isEmpty ? "Topic Guide" : "Topic Guide: \(q)"
        case .library(.study(let uid)): return topicStudy(uid)?.title ?? "Topic study"
        case .library(.addTo(let uid)): return "Add to \(topicStudy(uid)?.title ?? "a study")"
        default:
            if let known = pageTitles[page.id] { return known }
            let name: String?
            switch page {
            case .vaultDocument(let id, _, _): name = vault.document(id)?.card.title
            case .library(.topic(let id)): name = openLibrary.topic(id)?.row.name
            case .library(.article(let id)): name = openLibrary.article(id)?.row.title
            case .library(.creed(let id, _)): name = openLibrary.creed(id)?.row.title
            case .library(.doctrine(let id)) where !id.isEmpty: name = subjects.subject(id).map { "\($0.name) · Doctrine" } // w1-doctrine
            case .library(.hymn(let id)): name = openLibrary.hymn(id)?.row.title
            case .library(.picture(let id)): name = openLibrary.picture(id)?.row.title
            case .about(let source): name = catalog.first { $0.commentarySource == source || $0.id == source }?.title
            case .facsimile(let id, _): name = Facsimiles.shared.work(id)?.title
            case .column(let id): return besideTabTitle(id)
            default: name = nil
            }
            let made = name ?? {
                switch page {
                case .library(let p): return p.name
                case .about: return "About"
                case .facsimile: return "Scanned book"
                default: return "Obsidian vault"
                }
            }()
            pageTitles[page.id] = made
            return made
        }
    }
}

extension TabPage {
    /// What a window holds one of is matched by kind: the Topic Guide on any theme is the one guide.
    var kind: String {
        switch self {
        case .verseStory: "verse-story"
        case .unanchored: "unanchored"
        case .search: "search"
        case .clippings: "clippings"
        case .drafts: "drafts"
        case .sermons: "sermons"
        case .sermonScroll: "sermon-scroll"
        case .leaf: "leaf"
        case .trash: "trash"
        case .readiness: "readiness"
        case .myWords: "mywords"
        case .askNotes: "ask"
        case .manuscripts: "manuscripts"  // w1-writing
        case .manuscript: "manuscript"
        case .sermonPreps: "sermon-preps"
        case .sermonPrep: "sermon-prep"
        case .vault: "vault"
        case .vaultDocument: "vaultdoc"
        case .reference: "ref"
        case .library(.guide): "lib/guide"
        case .library(.studies): "lib/studies"
        case .library: "lib"
        case .about: "about"
        case .facsimile: "facsimile"
        case .column(EveryWork.columnID): "everywork"
        case .column(VerseByVerse.columnID): "versebyverse"
        case .column: "column"
        case .word: "word"
        case .passage: "passage"
        case .lessons: "lessons"  // Lane w1-lesson
        case .lesson: "lesson"
        case .journal: "journal"  // Lane journal
        case .fasterStats: "faster"  // Lane faster-stats
        }
    }
}

/// The iPhone's Journal page, pushed on Browse (PhoneRoot; lane journal). Where he is in the app, on
/// this device, for this run: nothing of the journal itself, and never kept.
@MainActor @Observable final class JournalRoutes {
    static let shared = JournalRoutes()
    var phonePage = false
    /// FASTER Scale Statistics, pushed after the Journal page (lane faster-stats).
    var statsPage = false
}
