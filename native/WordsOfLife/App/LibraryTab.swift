import Foundation
import SwiftData
import SwiftUI

/// A page of the Library tab's own (the library's pages, OpenLibrary.Page, are pushed as they
/// are): a work read verse by verse elsewhere, or a dictionary's or index's entries.
enum LibraryRoute: Hashable {
    case about(String)
    /// A scanned book read in the tab, full size, the tabs still there (Codex, 2026-10-18).
    case facsimile(String)
}

/// The kinds of page the Mac Library tab's own stack shows (LibraryStepView, lane speed-audit-4):
/// what the tab's navigation stack had destinations for.
enum LibraryStep {
    static func shows(_ value: AnyHashable) -> Bool {
        switch value.base {
        case is OpenLibrary.Page, is ReferenceData.Item, is WordPlace, is OutlinePlace, is LibraryRoute: true
        default: false
        }
    }
}

/// A window's tabs (decisions 115, 116 and 118): the Bible's (and any other Bible's, sharing one
/// page), the books', the Library's, and Notes (the study column), Today, Prayer and Memory, each in
/// one of the window's tiles (Model/Tiles.swift).
enum ReaderTab: Hashable, Identifiable {
    /// The first Bible tab; `bibleTab` another, holding one Bible by itself ("NIV", "NASB95").
    case bible, bibleTab(String), library, book(Reading.BookID), study, today, prayer, memory
    /// One sermon in a tab of its own (lane sermon-items, App/SermonTabs.swift).
    case sermon(Reading.PageID)
    /// A page that was a sheet, or one of the Library's pages (Model/TabPages.swift, lane Every tab).
    case page(TabPage)
    /// A tab this app doesn't know (a newer app's kind, synced in a layout): kept, and shown as such.
    case unknown(String)
    var id: String {
        switch self {
        case .bible: Tiles.Tab.bible
        case .bibleTab(let bible): "bible:" + bible
        case .library: Tiles.Tab.library
        case .book(let id): id.resource
        case .sermon(let page): SermonItems.id(page)
        case .study: Tiles.Tab.study
        case .today: Tiles.Tab.today
        case .prayer: Tiles.Tab.prayer
        case .memory: Tiles.Tab.memory
        case .page(let page): page.id
        case .unknown(let id): id
        }
    }
    /// A Bible's tab (the first or another): never dragged among the books', closed only if another.
    var isBible: Bool {
        switch self {
        case .bible, .bibleTab: true
        default: false
        }
    }
}

extension AppModel {
    // MARK: The catalog

    /// Every work (Catalog.swift), made once a window first shows the Library, or ahead of that by
    /// `warmCatalog` on a worker (lane speed-audit, fix 9: the first open built it on the main
    /// thread, every reader read).
    var catalog: [Catalog.Work] {
        _ = catalogRevision
        if let found = catalogCache { return found }
        let made = Self.buildCatalog(classic: classicBooks, vault: vault, library: openLibrary, sermons: sermons, subjects: subjects,
                                     facsimiles: Facsimiles.shared, coverImages: coverImages)
        catalogCache = made
        return made
    }

    /// Facet counts computed once per `catalogRevision` instead of scanning every work/area/subject on every redraw.
    func catalogFacets() -> (authors: [(name: String, count: Int)], areas: [String: Int], subjects: [String: Int], sermons: [Catalog.SermonSource]) {
        _ = catalogRevision
        if let memo = catalogFacetsMemo, memo.revision == catalogRevision {
            return (memo.authors, memo.areas, memo.subjects, memo.sermons)
        }
        let works = catalog
        let authors = Catalog.authorCounts(works)
        let areas = Catalog.areaCounts(subjects.areas(), works: works)
        let subjectCounts = Catalog.subjectCounts(works)
        let sermons = Catalog.sermonSources(works)
        catalogFacetsMemo = (catalogRevision, authors, areas, subjectCounts, sermons)
        return (authors, areas, subjectCounts, sermons)
    }

    /// How many works the Library has, each sermon source once (its sermons are one card where other
    /// kinds show; lane sermon-items): the sidebar's count and the search's.
    var catalogCount: Int {
        let works = catalog
        let sermons = works.filter { $0.sermonPage != nil }
        return works.count - sermons.count + Set(sermons.compactMap(\.from)).count
    }

    /// Whether the catalog is built (the sidebar's count waits for it rather than building it).
    var catalogReady: Bool {
        _ = catalogRevision
        return catalogCache != nil
    }

    /// Builds the catalog on a worker, once, so the Library opens on it ready. The readers are the
    /// window's (each one serialized connection; the shelf a fresh one, since the window's keeps
    /// caches of this actor's), the library's lazy groups read here first. The task, for the tests.
    @discardableResult
    func warmCatalog() -> Task<Void, Never>? {
        guard catalogCache == nil, !catalogWarming else { return nil }
        catalogWarming = true
        _ = openLibrary.commentaryGroups
        let (classic, vault, library, sermons, subjects, covers) = (classicBooks, self.vault, openLibrary, self.sermons, self.subjects, coverImages)
        return Task { [weak self] in
            let made = await LatestSearch.onWorker {
                Self.buildCatalog(classic: classic, vault: vault, library: library, sermons: sermons, subjects: subjects,
                                  facsimiles: Facsimiles.shared, coverImages: covers)
            }
            guard let self else { return }
            if catalogCache == nil { catalogCache = made }
            catalogWarming = false
            catalogRevision += 1
        }
    }

    /// The catalog from the readers, with what each work is about (subjects.sqlite3), its own
    /// subjects first; a Mine document by its own place on the subjects (lane reshelving), so Works
    /// About It can list his writing; and the key of each work's cover image (lane library-covers).
    nonisolated static func buildCatalog(classic: Books, vault: VaultData, library: OpenLibrary, sermons: Sermons, subjects: Subjects,
                                         facsimiles: Facsimiles, coverImages: CoverImages? = nil) -> [Catalog.Work] {
        let shelf = ReadingShelf(classic: classic, vault: vault, library: library, sermons: sermons)
        var made = Catalog.build(shelf: shelf, library: library, facsimiles: facsimiles)
        let about = subjects.allWorkScores()
        // A Mine document's and a sermon's own place on the subjects (lanes reshelving, sermon-items).
        let placed = Dictionary(uniqueKeysWithValues: Set(made.filter { $0.place != nil }.map(\.placeKind)).map { ($0, subjects.placedScores(kind: $0)) })
        for i in made.indices {
            for key in [made[i].id] + made[i].aliases { made[i].about.merge(about[key] ?? [:]) { max($0, $1) } }
            if let place = made[i].place { made[i].about.merge(placed[made[i].placeKind]?[place] ?? [:]) { max($0, $1) } }
        }
        let covered = coverImages?.keys() ?? []
        if !covered.isEmpty {
            for i in made.indices { made[i].coverImage = CoverImages.key(for: made[i], in: covered) }
        }
        return made
    }

    /// Works whose title or author has every word typed (the go-to box, ⌘K): his open tabs first,
    /// then what he's reading (latest first), then the rest, titles starting with the words first.
    func findWorks(_ text: String, limit: Int = 5) -> [Catalog.Work] {
        let words = Catalog.terms(text)
        guard !words.isEmpty else { return [] }
        let found = catalog.filter { $0.matchesSearchTerms(words) }
        guard !found.isEmpty else { return [] }
        let open = Set(openBooks.map(\.tabID))
        let reading = Dictionary(readingPlaces().map { ($0.uid, $0.updatedAt) }, uniquingKeysWith: max)
        let first = words[0]
        // Schwartzian transform: compute rank tuple once per hit instead of O(N log N) inside comparator.
        let ranked = found.map { w -> (work: Catalog.Work, key: (Int, Double, Int, String)) in
            let tier = open.contains(w.id) ? 0 : reading[w.id] != nil ? 1 : 2
            let when = -(reading[w.id]?.timeIntervalSince1970 ?? 0)
            let starts = Catalog.hasPrefixFolded(w.title, first) ? 0 : 1
            return (w, (tier, when, starts, w.title))
        }
        return ranked.sorted { $0.key < $1.key }.prefix(limit).map(\.work)
    }

    /// What the Library knows of his reading: when each book was last opened (by its reading
    /// place), which are finished, which hold his notes (written on the copy, or attached to it: a
    /// Bible note shown on his vault's copy), and what's on Up next.
    func catalogReading() -> Catalog.ReadingState {
        _ = revision
        // Read once per save of what it reads (lane speed-audit-3: the Library page asked for it at
        // every pass of its body, two or three at each open, three fetches each).
        let stamp = self.stamp(of: Self.catalogReadingEntities), clean = !actions.context.hasChanges
        if clean, let memo = catalogReadingMemo, memo.stamp == stamp { return memo.state }
        ReaderWork.count("catalogReadingBuilt")
        var state = Catalog.ReadingState()
        let places = actions.fetch(ReadingPlace.self)
        for (uid, copies) in Dictionary(grouping: places, by: \.uid) {
            if StudyActions.isFinished(copies) { state.finished.insert(uid) }
            // A sermon's own row carries only Finished: never opened, never Reading (lane sermon-items).
            if SermonItems.isSermon(uid) { continue }
            let at = copies.map(\.updatedAt).max()
            state.opened[uid] = at
            if let here = copies.max(by: { $0.updatedAt < $1.updatedAt }) {
                state.places[uid] = here
                // Where he is in a sermon source is on one sermon: that one is opened (Reading).
                if let book = Reading.BookID(resource: uid), book.kind == .vault || book.kind == .sermons {
                    state.opened[SermonItems.id(Reading.PageID(book: book, key: here.key, number: here.number))] = at
                }
            }
        }
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        for note in actions.fetch(Note.self, #Predicate { $0.deletedAt == nil && $0.resource != studyBibleID }) {
            state.withNotes.insert(note.resource)
            if let page = Self.sermonPage(resource: note.resource, book: note.book, chapter: note.chapter) { state.withNotes.insert(SermonItems.id(page)) }
        }
        let attached = NoteAttachments.resolved(actions.fetch(NoteAttachment.self))
        let live = liveNoteUIDs()
        state.withNotes.formUnion(Self.attachedResources(attached, liveNotes: live))
        // A note attached to a sermon's page marks that sermon, as one written on it does.
        for a in attached where a.deletedAt == nil && live.contains(a.noteUID) {
            if let page = Self.sermonPage(resource: a.resource, book: a.book, chapter: a.chapter) { state.withNotes.insert(SermonItems.id(page)) }
        }
        state.upNext = actions.upNextWorks(workID: workID)
        if clean { catalogReadingMemo = (stamp, state) }
        return state
    }
    static let catalogReadingEntities = ["ReadingPlace", "Note", "NoteAttachment", "UpNextEntry"]

    /// The sermon a book note's page is (a vault sermon's path, a Spurgeon sermon's id); nil for a book's.
    static func sermonPage(resource: String, book: String, chapter: Int) -> Reading.PageID? {
        guard let id = Reading.BookID(resource: resource) else { return nil }
        switch id.kind {
        case .sermons: return Reading.PageID(book: id, key: id.id, number: chapter)
        // A vault book's page gives an id no work has: harmless.
        case .vault: return Reading.PageID(book: id, key: book, number: 1)
        default: return nil
        }
    }

    /// The uids of his notes not removed.
    private func liveNoteUIDs() -> Set<String> {
        Set(actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).map(\.uid))
    }

    /// The copies notes are attached to, by resource: the resolved attachments only (a detach made on
    /// another device beats a late copy of the attach), live, on a live note, never the Bible's.
    static func attachedResources(_ rows: [NoteAttachment], liveNotes: Set<String>) -> Set<String> {
        Set(NoteAttachments.resolved(rows).filter { $0.deletedAt == nil && $0.resource != StudyBible.id && liveNotes.contains($0.noteUID) }.map(\.resource))
    }

    // MARK: Up next

    /// Puts a work on Up next, or takes it off: on its work id, across every copy (lane reshelving).
    func setUpNext(_ work: Catalog.Work, on: Bool) {
        do {
            if on { try actions.addToUpNext(work.id, copies: work.aliases, title: work.title) }
            else { try actions.removeFromUpNext(work.id, copies: work.aliases) }
        } catch { report(error); return }
        changed()
        message = on ? "Added to Up Next: \(work.title)" : "Removed from Up Next: \(work.title)"
    }

    /// Which edition a work opens: one open in a tab, else the copy he has written in, else the one
    /// he read last, else the work's own (lane reshelving, Editions).
    func preferredEdition(_ work: Catalog.Work) -> Catalog.Edition? {
        guard work.editions.count > 1 else { return nil }
        if let open = work.editions.first(where: { tiles.contains($0.id) }) { return open }
        if let written = catalogReading().writtenIn(work), let found = work.editions.first(where: { $0.id == written }) { return found }
        let read = work.editions.compactMap { e in Reading.BookID(resource: e.id).flatMap(readingPlace).map { (e, $0.updatedAt) } }
        return read.max { $0.1 < $1.1 }?.0 ?? work.editions.first
    }

    // MARK: The Library tab

    /// Every tab in this window, tile by tile in order (the Go menu, the overview, ⌘1–⌘9).
    var readerTabs: [ReaderTab] { tiles.allTabs.compactMap(ReaderTab.init(id:)) }

    /// The active tile's front tab.
    var currentReaderTab: ReaderTab {
        tiles.activeFront.flatMap(ReaderTab.init(id:)) ?? currentBibleTab
    }

    /// Whether the Library's tab is open in this window (one each, decision 118).
    var libraryTabIndex: Int? { readerTabs.firstIndex(of: .library) }

    /// Opens the Library (⇧⌘L, ⌘O, the sidebar's row, the Library in a strip's +): its tab, front
    /// where it is, else a new one in the active tile. `tile`: a strip's + brings it into that tile.
    /// `placement` beside: a work picked opens in a new tile to the Bible's right (A Book…, ⌥⌘O).
    /// `kind`: opened already filtered (⇧⌘B, ⇧⌘H…).
    func openLibrary(placement: BookPlacement = .reader, kind: Catalog.Kind? = nil, page: OpenLibrary.Page? = nil, in tile: String? = nil) {
        libraryPlacement = placement
        if let kind { libraryFilter = Catalog.Filter(kind: kind) }
        libraryPath = NavigationPath(); libraryStack.removeAll()
        // A page asked for by name (Study › Hymns…, Books Outside the 66…): its own tab, beside
        // the Library (lane Every tab); the iPhone pushes it in the Library's stack.
        if let page, !Device.isPhone {
            openPage(.library(page), in: tile)
            return
        }
        if let page { libraryPath.append(page) }
        if let tile, let holder = tiles.tile(holding: Tiles.Tab.library), holder.id != tile {
            tiles.move(Tiles.Tab.library, to: tile)
        } else {
            tiles.open(Tiles.Tab.library, in: tile)
        }
        showFrontLibrary()
    }

    /// How many pages the Library tab has pushed (the Mac's own stack, the others' path).
    var libraryDepth: Int {
        #if os(macOS)
        libraryStack.count
        #else
        libraryPath.count
        #endif
    }

    /// Pushes a page in the Library tab: on the Mac onto its own stack (a page it can show; another
    /// kind is left where it was, as a link to it led nowhere in the stack either), elsewhere onto the path.
    func pushLibrary(_ value: AnyHashable) {
        #if os(macOS)
        guard LibraryStep.shows(value) else { return }
        libraryStack.append(value)
        #else
        if let page = value.base as? OpenLibrary.Page { libraryPath.append(page) }
        else if let item = value.base as? ReferenceData.Item { libraryPath.append(item) }
        else if let place = value.base as? WordPlace { libraryPath.append(place) }
        else if let place = value.base as? OutlinePlace { libraryPath.append(place) }
        else if let route = value.base as? LibraryRoute { libraryPath.append(route) }
        #endif
    }

    /// Back in the Library tab.
    func popLibrary() {
        #if os(macOS)
        if !libraryStack.isEmpty { libraryStack.removeLast() }
        #else
        if !libraryPath.isEmpty { libraryPath.removeLast() }
        #endif
    }

    /// The Library tab to the front as it was left.
    func showFrontLibrary() {
        showingPhoneTabs = false
        closeWordStudyPopup()
        tiles.open(Tiles.Tab.library)
        column = .content
        saveTabs()
    }

    /// Opens one of the library's own pages inside the Library tab (a confession, the hymns, the
    /// harmony), in place of the sheet these opened in.
    func openLibraryPage(_ page: OpenLibrary.Page) {
        openLibrary(page: page)
    }

    func closeLibraryTab() {
        guard tiles.contains(Tiles.Tab.library) else { return }
        tiles.close(Tiles.Tab.library)
        libraryPlacement = .reader
        libraryPath = NavigationPath(); libraryStack.removeAll()
        saveTabs()
    }

    /// Opens a work picked in the Library. A reader work's tab takes the Library tab's place (as a
    /// browser's new tab page turns into the page chosen); `newTab` opens it in a tab of its own and
    /// keeps the Library; in a new tile to the Bible's right when the Library was opened for that
    /// (or `beside`).
    /// A book both in the Library and in his vault is one entry (Catalog's `aliases`): it opens the
    /// copy already in a tab, else the one he read last, else the Library's, so his place in the
    /// vault's copy isn't left for the Library's first page (two Mere Christianity tabs, 2026-10-19).
    func readingCopy(of work: Catalog.Work, _ id: Reading.BookID) -> Reading.BookID {
        let copies = [id] + work.aliases.compactMap(Reading.BookID.init(resource:))
        guard copies.count > 1 else { return id }
        if let open = copies.first(where: { tiles.contains($0.resource) }) { return open }
        return copies.compactMap { c in readingPlace(c).map { (c, $0.updatedAt) } }.max { $0.1 < $1.1 }?.0 ?? id
    }

    /// `exactly`: that copy, as a "Where you left off" card names it (not the copy read last).
    func open(_ work: Catalog.Work, newTab: Bool = false, beside: Bool? = nil, exactly: Reading.BookID? = nil, library: Bool? = nil) {
        closeWordStudyPopup()
        // Only a pick made in the Library tab turns it into the work (⌘K opens a work elsewhere). The
        // Library's own views say so (`library`): an iPad tap in its tile doesn't make the tile active,
        // so the Library is brought to the front first (Codex, Every tab round 2).
        if library == true, tiles.contains(Tiles.Tab.library), !showingLibrary { tiles.select(Tiles.Tab.library) }
        let fromLibrary = library ?? showingLibrary
        let besidePick = beside ?? (fromLibrary && libraryPlacement == .beside)
        let opens = exactly == nil ? (preferredEdition(work)?.opens ?? work.opens) : work.opens
        switch opens {
        case .reader(let listed):
            let id = exactly ?? (work.editions.isEmpty ? readingCopy(of: work, listed) : listed)
            // The passage searched for, where it has it (lane BOOK, W1-28), however it opens.
            let searched = fromLibrary ? librarySearchedPassage.flatMap { shelf.page(in: id, for: $0) } : nil
            if besidePick {
                // Opened for picking one to read beside the Bible, the Library tab's job is done.
                if fromLibrary, libraryPlacement == .beside { closeLibraryTab() }
                openBook(id, page: searched?.page, paragraph: searched?.paragraph, placement: .beside)
            } else if newTab {
                openInBackground(id, at: searched)
            } else if !fromLibrary {
                openBook(id, page: passagePage(id)?.page, paragraph: passagePage(id)?.paragraph)
            } else {
                libraryPath = NavigationPath(); libraryStack.removeAll()
                libraryPlacement = .reader
                let here = libraryPage(id)
                // Opened after the Library (the active tile's front), then the Library closed: the
                // work stands where the Library was.
                openBook(id, page: here?.page, paragraph: here?.paragraph)
                closeLibraryTab()
                saveTabs()
            }
        case .bible(let source):
            // A Bible picked in the Library opens in a tab of its own (decision 116), as a book does;
            // the Bible menu's picker is the one that changes the Bible in the tab in front.
            if fromLibrary { closeLibraryTab() }
            openBibleTab(source)
        // A Library page, a scanned book, a work's About page: a tab of its own, in the Library's
        // place when picked there (lane Every tab, App/TabPagesModel.swift).
        case .page(let page):
            if openInReader(page) { return }
            openFromLibrary(.library(page), newTab: newTab)
        case .facsimile(let id):
            openFromLibrary(.facsimile(id), newTab: newTab)
        case .about(let source):
            openFromLibrary(.about(source), newTab: newTab)
        case .vault(let document):
            openFromLibrary(.vaultDocument(id: document, at: nil), newTab: newTab)
        // One sermon, in a tab of its own, as a book opens (lane sermon-items).
        case .sermon(let page):
            if besidePick {
                if fromLibrary, libraryPlacement == .beside { closeLibraryTab() }
                openSermonTab(page, placement: .beside)
            } else if newTab {
                openSermonTab(page, background: true)
            } else if !fromLibrary {
                openSermonTab(page)
            } else {
                libraryPath = NavigationPath(); libraryStack.removeAll()
                libraryPlacement = .reader
                openSermonTab(page)
                closeLibraryTab()
                saveTabs()
            }
        // A source's card: the Sermons kind from it.
        case .from(let source):
            libraryFilter = Catalog.Filter(kind: .sermons, from: source)
        }
    }

    /// One edition of a work, as its Editions menu picks it.
    func open(_ work: Catalog.Work, edition: Catalog.Edition) {
        var copy = work
        copy.opens = edition.opens
        copy.editions = []
        if case .reader(let id) = edition.opens { open(copy, exactly: id, library: true) } else { open(copy, library: true) }
    }

    /// The Library's search as a passage ("Romans 8", "rom 8:28"), when it is one.
    var librarySearchedPassage: PassageRef? {
        let text = libraryFilter.text.trimmingCharacters(in: .whitespaces)
        guard text.count >= 3, text.contains(where: \.isNumber),
              case .passage(let ref)? = References.parse(text, books: shelf.bible) else { return nil }
        return ref
    }

    /// Where a work picked in the Library opens: on the passage searched for, where it has it (a
    /// commentary found by "Romans 5" opened at Matthew 1; lane BOOK, W1-28), else as `passagePage`.
    func libraryPage(_ id: Reading.BookID) -> (page: Reading.PageID, paragraph: Int?)? {
        if let searched = librarySearchedPassage, let found = shelf.page(in: id, for: searched) { return found }
        return passagePage(id)
    }

    /// A commentary opens on the passage being read, where it has something on it (as a linked
    /// commentary opens in Logos), so it never pulls the Bible back to its first page; a book opens
    /// where he was in it (openBook's own rule).
    func passagePage(_ id: Reading.BookID) -> (page: Reading.PageID, paragraph: Int?)? {
        guard id.kind == .commentary else { return nil }
        let here = PassageRef(book: location.book, chapter: location.chapter, verse: readingVerse ?? 1)
        guard let (page, paragraph) = shelf.page(in: id, for: here) else { return nil }
        return (page, paragraph)
    }

    /// A book in a new tab beside the Library, which stays in front.
    func openInBackground(_ id: Reading.BookID, at searched: (page: Reading.PageID, paragraph: Int?)? = nil) {
        closeWordStudyPopup()
        guard !openBooks.contains(where: { $0.tabID == id.resource }) else { return }
        let place = readingPlace(id)
        guard let start = place.map({ Reading.PageID(book: id, key: $0.key, number: $0.number) }) ?? shelf.firstPage(id) else {
            problem = "That book isn’t on this device yet."
            return
        }
        let session = BookSession(book: id, page: start, shelf: shelf, follow: followDefault(id))
        if let searched { session.go(to: searched.page, paragraph: searched.paragraph) } else if let place { session.go(to: start, paragraph: place.paragraph) }
        openBooks.append(session)
        // Before the Library, which stays in front (as a browser's new tab opened from its page).
        tiles.open(id.resource, in: tiles.tile(holding: Tiles.Tab.library)?.id, front: false, before: Tiles.Tab.library)
        reopenIfFinished(id)
        message = "Opened in a new tab: \(shelf.info(id)?.title ?? "")"
        saveTabs()
    }

    /// A library page that is a reader work's page (a classic book's section, one of Spurgeon's
    /// sermons) opens in its tab instead; false for look-ups, which keep their sheet.
    func openInReader(_ page: OpenLibrary.Page) -> Bool {
        switch page {
        case .book(let book, let section, let at):
            guard classicBooks.isAvailable else { return false }
            if let section, let row = classicBooks.section(section)?.row {
                openClassic(book, ord: row.order, block: at)
            } else {
                openBook(Reading.BookID(kind: .classic, id: book))
            }
            return true
        case .sermon(let id, let at) where SermonIndex.holds(id):
            // SermonIndex's: only ever its own sermon tab, keyed sermons:sermonindex (lane content-sermonindex).
            guard sermons.index.isAvailable else { return false }
            openSermonTab(Sermons.page(of: id), block: at)
            return true
        case .sermon(let id, let at):
            guard sermons.isAvailable else { return false }
            let spurgeon = ReadingShelf.spurgeon
            let page = Reading.PageID(book: spurgeon, key: spurgeon.id, number: id)
            let paragraph = at.flatMap { b in shelf.page(page)?.paragraphs.firstIndex { ($0.block ?? -1) >= b }.map { $0 + 1 } }
            openBook(spurgeon, page: page, paragraph: paragraph)
            return true
        default:
            return false
        }
    }

    // MARK: Tabs (each tile's strip, the overview, the Go menu)

    func select(_ tab: ReaderTab) {
        let page: TabPage? = if case .page(let page) = tab { page } else { nil }
        guard canLeaveSermonScroll(to: page) else { return }
        showingPhoneTabs = false
        closeWordStudyPopup()
        switch tab {
        case .bible:
            if frontBibleTab != nil {
                frontBibleTab = nil
                readBible(firstBible, quiet: true)
            }
            tiles.open(Tiles.Tab.bible)
        case .bibleTab(let bible):
            // The first tab's Bible is kept while another Bible tab is in front.
            if frontBibleTab == nil { firstBible = pageBible }
            frontBibleTab = bible
            readBible(bible, quiet: true)
            tiles.open("bible:" + bible)
        case .library: showFrontLibrary()
        case .book(let id):
            session(tab: id.resource)?.ensureLoaded()
            tiles.open(id.resource)
        case .sermon(let page):
            session(tab: SermonItems.id(page))?.ensureLoaded()
            tiles.open(SermonItems.id(page))
        case .study: revealStudyColumn()
        case .today: tiles.open(Tiles.Tab.today)
        case .prayer: tiles.open(Tiles.Tab.prayer)
        case .memory: tiles.open(Tiles.Tab.memory)
        case .page(let page): openPage(page)
        case .unknown(let id): tiles.open(id)
        }
        column = tab == .study ? .detail : .content
        saveTabs()
    }

    // MARK: Bible tabs (decision 116)

    /// The Bible tab whose Bible is on the page (in front of the Bibles' tile, or behind).
    var currentBibleTab: ReaderTab { frontBibleTab.map { .bibleTab($0) } ?? .bible }

    /// The Bible on the page now, by id ("NASB95" for the study text).
    var pageBible: String { readerOptions.bible.isEmpty ? Self.studyBible : readerOptions.bible }

    /// The Bible a Bible tab holds: the first's, or another's.
    func bible(of tab: ReaderTab) -> String? {
        switch tab {
        case .bible: frontBibleTab == nil ? pageBible : firstBible
        case .bibleTab(let bible): bible
        default: nil
        }
    }

    /// A Bible in a tab of its own (the Bible menu's Open in a New Tab, a Bible picked in the
    /// Library): its tab if one holds it already, else a new one after the other Bible tabs. It
    /// reads the passage being read, as every Bible tab does.
    func openBibleTab(_ id: String) {
        let bible = id.isEmpty ? Self.studyBible : id
        guard bible == Self.studyBible || openLibrary.readingChoices().contains(where: { $0.id == bible }) else {
            problem = "That Bible isn’t in the library on this device yet."
            return
        }
        if let open = readerTabs.first(where: { $0.isBible && self.bible(of: $0) == bible }) {
            select(open)
            return
        }
        bibleTabs.append(bible)
        select(.bibleTab(bible))
        message = "\(shortName(ofBible: bible)) in a new tab · every Bible tab reads the same passage"
    }

    /// A Bible tab's Bible changed from its own page (the Bible menu, Next Bible, an arrangement,
    /// Claude): the tab in front takes the new Bible, or gives way to a tab that holds it already.
    func bibleChangedInFront(to bible: String) {
        guard let front = frontBibleTab, front != bible, let i = bibleTabs.firstIndex(of: front) else { return }
        if bibleTabs.contains(bible) {
            bibleTabs.remove(at: i)
            tiles.close("bible:" + front)
        } else {
            bibleTabs[i] = bible
            tiles.replace("bible:" + front, with: "bible:" + bible)
        }
        frontBibleTab = bible
        tiles.select("bible:" + bible)
        saveTabs()
    }

    func closeBibleTab(_ bible: String) {
        guard let i = bibleTabs.firstIndex(of: bible) else { return }
        bibleTabs.remove(at: i)
        tiles.close("bible:" + bible)
        if frontBibleTab == bible {
            // The Bible tab before it (another, or the first) takes its place.
            frontBibleTab = i > 0 ? bibleTabs[i - 1] : nil
            readBible(frontBibleTab ?? firstBible, quiet: true)
            if let front = frontBibleTab { tiles.select("bible:" + front) } else if tiles.contains(Tiles.Tab.bible) { tiles.select(Tiles.Tab.bible) }
        }
        saveTabs()
    }

    /// The Bible's tabs all closed (the Bible isn't required, decision 118): the sidebar's Bible
    /// row, ⌘K's passages or a strip's + bring it back, in the active tile.
    func closeBible() {
        for b in bibleTabs { tiles.close("bible:" + b) }
        bibleTabs = []
        tiles.close(Tiles.Tab.bible)
        if frontBibleTab != nil {
            frontBibleTab = nil
            readBible(firstBible, quiet: true)
        }
        saveTabs()
    }

    /// The Pen from another Bible's page: ink goes on NASB95's words, so the tab holding NASB95
    /// comes to the front; with none, the NIV tab (say) stays and the first tab turns to NASB95, as
    /// the page did before there were Bible tabs.
    func toNasbForInk() {
        if let nasb = readerTabs.first(where: { $0.isBible && bible(of: $0) == Self.studyBible }) {
            select(nasb)
        } else if frontBibleTab != nil {
            firstBible = Self.studyBible
            select(.bible)
        } else {
            readBible(Self.studyBible, quiet: true)
        }
        message = "Ink goes on \(StudyBible.id)’s words: \(StudyBible.id)’s tab"
    }

    /// A Bible's short name for a tab ("NIV", "NASB95").
    func shortName(ofBible bible: String) -> String {
        bible == Self.studyBible ? Self.studyBible : (openLibrary.readingChoices().first { $0.id == bible }?.short ?? bible)
    }

    /// `onPhone`: the iPhone keeps the tab it was on (lane TABS, W1-83: closing Robertson threw it to
    /// Today, the one tile's next tab coming forward).
    func close(_ tab: ReaderTab, onPhone: Bool = Device.isPhone) {
        if case .page(.sermonScroll(let uid)) = tab {
            guard closeSermonTab(uid) else { return }
        }
        if case .page(.leaf) = tab {
            guard closeLeafTab(tab.id) else { return }
        }
        let was = onPhone ? phoneTab : nil
        defer { if let was { keepPhoneTab(was) } }
        prunePhoneTabOrder(tab.id)
        // A look-up tab's Back and its keeping go with it (lane TABS).
        lookUpBack[tab.id] = nil
        keptLookUps.remove(tab.id)
        passingPlaces.remove(tab.id)  // lane w1-navigation: a closed place tab passes no more
        closedTabs = Array((closedTabs.filter { $0.id != tab.id } + [ClosedTab(id: tab.id, place: tiles.place(of: tab.id), token: arrivedTokens[tab.id])]).suffix(10))
        switch tab {
        case .bible: closeBible()
        case .bibleTab(let bible): closeBibleTab(bible)
        case .library: closeLibraryTab()
        case .book(let id): closeBook(id)
        case .sermon(let page): closeReaderTab(SermonItems.id(page))
        case .study, .today, .prayer, .memory, .page, .unknown:
            // A page's tab only: what's written in it stays (decision 118, closing never saves; a
            // topic study's or a clipping's unsaved words stay in their recovery files).
            switch tab {
            // The column's things (lane Every tab, E3): their own close.
            case .page(.column(let id)): closeColumnTab(id)
            case .page(.word): closeWordTab()
            // Parked behind another tab: the tab it took comes back (Model/SermonBox.swift).
            case .page(.sermonScroll(let uid)):
                leaveSermonTab(uid)
                saveTabs()
            // The same for a leaf's (Model/BoxTabs.swift): its tile, or the tab it took, comes back.
            case .page(.leaf):
                leaveLeafTab(tab.id)
                saveTabs()
            default:
                tiles.close(tab.id)
                if case .page(.search) = tab { originalScope = nil; sermonScope = nil }
                saveTabs()
            }
        }
    }

    /// Drag a tab onto another: it goes where that one is, in that one's tile.
    func moveTab(_ moving: ReaderTab, before target: ReaderTab) {
        guard moving != target, let tile = tiles.tile(holding: target.id) else { return }
        moveTab(moving.id, to: tile.id, at: tile.tabs.firstIndex(of: target.id))
    }

    /// The next or previous tab in the active tile (⌃⌘] and ⌃⌘[).
    func stepTab(_ direction: Int) {
        guard let tile = tiles.activeTile, tile.tabs.count > 1, let front = tile.front,
              let i = tile.tabs.firstIndex(of: front) else { return }
        selectTab(tile.tabs[(i + direction + tile.tabs.count) % tile.tabs.count])
    }

    /// A tab's name in the strip and the overview.
    func title(of tab: ReaderTab) -> String {
        switch tab {
        case .bible, .bibleTab:
            let place = "\(location.book == "Psalms" ? "Psalm" : location.book) \(location.chapter)"
            // The tab in front names what its page shows ("ESV · with NASB95"); the others their Bible.
            let id = bible(of: tab) ?? Self.studyBible
            if id != Self.studyBible, !openLibrary.bible(id, has: location.book) {
                // A Bible without this book shows NASB95: never "JPS · Romans 8", never a real NASB95 tab's title.
                return "\(Self.studyBible) · \(place) (\(shortName(ofBible: id)) has no \(location.book))"
            }
            let name = tab == currentBibleTab ? pageBibleName : shortName(ofBible: id)
            return "\(name) · \(place)"
        case .library: return libraryPlacement == .beside ? "Library: pick one for a new tile" : "Library"
        case .sermon(let page): return sermonTitle(page)
        case .book(let id):
            let session = self.session(tab: id.resource)
            let name = session?.info?.title ?? session?.page?.bookTitle ?? id.id
            // Two copies of one book open, the Library's and his vault's (Mere Christianity, 2026-10-19):
            // the vault's says so.
            if id.kind == .vault, openBooks.contains(where: { $0.book != id && Catalog.same($0.info?.title ?? $0.page?.bookTitle ?? "", name) }) {
                return name + " · your vault"
            }
            // A commentary read through as a work beside its tab linked to the Bible: "as a book"
            // (two kinds of commentary tab until E4 of lane Every tab, the integrator's review).
            if id.kind == .commentary, tiles.contains(TabPage.column(id.id).id) { return name + " · as a book" }
            return name
        case .study: return notesTabTitle
        case .today: return "Today"
        case .prayer: return "Prayer"
        case .memory: return "Memory"
        case .page(let page): return title(of: page)
        case .unknown: return "Needs a newer Words of Life"
        }
    }

    // MARK: Finished (reading places, synced)

    /// Finished across every copy of its place (StudyActions' one rule).
    func isFinished(_ id: Reading.BookID) -> Bool {
        _ = revision
        let uid = id.resource
        return StudyActions.isFinished(actions.fetch(ReadingPlace.self, #Predicate { $0.uid == uid }))
    }

    /// Takes a book off the list he's reading as Finished; its place, notes and highlights stay,
    /// and opening it again puts it back on the list.
    /// Every copy with a place is finished, so the book leaves the list, not just the row's copy (lane BOOK).
    func finishReading(_ id: Reading.BookID) {
        let at = Date.now
        do {
            for copy in copies(of: id.resource) { _ = try actions.setFinished(copy, finished: true, at: at) }
            // Finished takes it off Up next, once for the work, saved by itself (lane reshelving).
            let work = workID(id.resource)
            try actions.removeFromUpNext(work, copies: copies(of: work).filter { $0 != work })
        } catch { report(error); return }
        changed()  // the archive and every window hear of it (Codex, 2026-10-18)
        message = "Finished: \(shelf.info(id)?.title ?? id.id)"
    }

    /// Opening a finished book on purpose puts it back on the list: every finished copy of it (the
    /// Library's opened, his vault's finished: lane BOOK, W1-65), at one time, one change heard.
    func reopenIfFinished(_ id: Reading.BookID) {
        let finished = copies(of: id.resource).filter { uid in StudyActions.isFinished(actions.fetch(ReadingPlace.self, #Predicate { $0.uid == uid })) }
        guard !finished.isEmpty else { return }
        let at = Date.now
        do { for copy in finished { _ = try actions.setFinished(copy, finished: false, at: at) } } catch { report(error); return }
        changed()
    }

    // MARK: Commentaries at the same verse (Previous/Next Commentary)

    /// The verse a commentary tab is at, and every commentary with something on it, his usual ones
    /// (those he has a place in, latest first) before the rest in the library's order.
    func commentaryChoices(_ session: BookSession) -> (passage: PassageRef, sources: [String])? {
        guard session.book.kind == .commentary, let passage = session.page?.passage(at: session.topParagraph) else { return nil }
        let all = openLibrary.commentarySources(book: passage.book, chapter: passage.chapter, verse: passage.verse)
        let used = Dictionary(actions.fetch(ReadingPlace.self).filter { $0.uid.hasPrefix("commentary:") }
            .map { (String($0.uid.dropFirst(11)), $0.updatedAt) }, uniquingKeysWith: max)
        let usual = all.filter { used[$0] != nil }.sorted { used[$0]! > used[$1]! }
        return (passage, usual + all.filter { used[$0] == nil })
    }

    /// The commentary tab turns to another commentary at the same verse, in place; `at`: a passage of
    /// its own (its series partner on the book the Bible turned to, lane BOOK).
    func switchCommentary(_ session: BookSession, to source: String, at: PassageRef? = nil) {
        guard let passage = at ?? session.page?.passage(at: session.topParagraph) else { return }
        let id = Reading.BookID(kind: .commentary, id: source)
        guard id != session.book else { return }
        if let open = self.session(tab: id.resource) {
            // Already in a tab: that tab, at the same verse (Codex's branch review, 2026-10-18).
            if let (page, paragraph) = shelf.page(in: id, for: passage) { open.go(to: page, paragraph: paragraph, jump: true) }
            tab = id
            return
        }
        guard let (page, paragraph) = shelf.page(in: id, for: passage) else {
            // A known gap in its source says so, as the commentary place does (lane Data honest).
            problem = id.kind == .commentary && openLibrary.hasGap(source: id.id, book: passage.book)
                ? BibleCoverage.gap("That commentary", book: passage.book) : "That commentary has nothing on \(passage.formatted)."
            return
        }
        let made = BookSession(book: id, page: page, shelf: shelf, follow: session.follow)
        made.go(to: page, paragraph: paragraph)
        if let i = openBooks.firstIndex(where: { $0 === session }) {
            if surface === session { surface = nil }
            openBooks[i] = made
            // Its tab turns into the other commentary, in its place (no tab left without a session;
            // Codex, branch round 1).
            tiles.replace(session.book.resource, with: id.resource)
        } else {
            openBooks.append(made)
        }
        tab = id
        rememberPlace(of: id, page: page, paragraph: paragraph ?? 1, force: true)
        saveTabs()
    }

    /// Go › Previous/Next Commentary (decision 100's naming, beside Previous/Next Bible).
    func stepCommentary(_ direction: Int) {
        guard let session = currentBook, let choices = commentaryChoices(session), choices.sources.count > 1 else { return }
        let i = choices.sources.firstIndex(of: session.book.id) ?? -1
        let next = choices.sources[(i + direction + choices.sources.count) % choices.sources.count]
        switchCommentary(session, to: next)
    }

    var canStepCommentary: Bool { currentBook?.book.kind == .commentary }
}
