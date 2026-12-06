import SwiftUI

/// The Library tab (decision 115, docs/lanes/library.md): every work in one page, full size, found
/// by one search (a title, an author or a passage) and narrowed by filters (what it is, when and
/// who, what it covers, his reading), as covers or a list. A work picked turns this tab into it;
/// the library's own pages (a confession, the hymns, a dictionary) open inside the tab, with Back.
/// No title block: the search is the first line, so the works have the room.
struct LibraryTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if os(macOS)
        steps
        #else
        stack
        #endif
    }

    #if os(macOS)
    /// The Mac's tab keeps its pushed pages itself (AppModel.libraryStack, lane speed-audit-4): the
    /// Library page, or the top step, with the tab's own Back row over a pushed page. SwiftUI's
    /// navigation stack was half of the tab's open on his study.
    private var steps: some View {
        let depth = model.libraryDepth
        return ZStack {
            // Every page stays alive beneath the top one, as SwiftUI's stack kept them: Back returns
            // to the page as it was (its search, its picks, its scroll), not to a page rebuilt. A
            // page beneath is unseen, untouchable and disabled (no stray focus or key), and SwiftUI
            // leaves its body alone while nothing of its own changes.
            LibraryPage().modifier(BeneathStep(beneath: depth > 0))
            ForEach(Array(model.libraryStack.enumerated()), id: \.offset) { i, step in
                LibraryStepView(step: step, pop: pop).id(step).modifier(BeneathStep(beneath: i < depth - 1))
            }
        }
        .environment(\.libraryPushes, true)
        // The window has no toolbar row for the system's Back (decision 118): the tab's own, while a
        // page is pushed.
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.libraryDepth > 0 {
                HStack(spacing: 0) {
                    Button { pop() } label: {
                        Label(model.libraryDepth == 1 ? "Library" : "Back", systemImage: "chevron.left")
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.accent)
                    .help(model.libraryDepth == 1 ? "Back to the Library" : "Back")
                    .accessibilityIdentifier("library.back")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(height: 30)
                .background(Theme.deskStyle)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
            }
        }
        .background(Theme.deskStyle)
    }
    #endif

    private var stack: some View {
        @Bindable var model = model
        return NavigationStack(path: $model.libraryPath) {
            LibraryPage()
                #if os(iOS)
                // The iPhone's tab: work to continue from another device over the search (PhoneRoot).
                .modifier(OffersAboveOnPhone())
                #endif
                .navigationDestination(for: OpenLibrary.Page.self) { page in
                    switch page {
                    // A classic book's section or one of Spurgeon's sermons found here (a search, a
                    // link) opens in its reader tab, never as a page (Codex, 2026-10-18).
                    case .book, .sermon: ReaderRoute(page: page) { pop() }
                    default: LibraryPageView(page: page, close: { pop() }, inTab: true)
                    }
                }
                .navigationDestination(for: ReferenceData.Item.self) { item in ReferencePage(item: item, close: { pop() }) }
                // A word study's clause and referent links, as in its own stack (they led nowhere here).
                .navigationDestination(for: WordPlace.self) { p in
                    ReferencePage(item: .init(kind: .word, id: p.strong, name: p.original), at: p.at, close: { pop() })
                }
                .navigationDestination(for: OutlinePlace.self) { p in ClauseOutlinePage(place: p, close: { pop() }) }
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .about(let source): LibraryWorkPage(source: source)
                    case .facsimile(let id):
                        if let work = Facsimiles.shared.work(id) {
                            FacsimileReader(work: work, start: nil, close: { pop() })
                        } else {
                            Text("That scanned book isn’t on this device yet.").foregroundStyle(Theme.muted)
                        }
                    }
                }
        }
        // A person's or place's chips push here, on this tab's own path (they are buttons, not links).
        .environment(\.libraryPushes, true)
        .background(Theme.deskStyle)
    }

    private func pop() { model.popLibrary() }
}

#if os(macOS)
/// A Library step beneath the top one: kept, unseen, untouchable, disabled.
struct BeneathStep: ViewModifier {
    @Environment(\.tileFront) private var tileFront
    let beneath: Bool
    func body(content: Content) -> some View {
        content
            .environment(\.tileFront, tileFront && !beneath)
            .opacity(beneath ? 0 : 1).allowsHitTesting(!beneath).disabled(beneath).accessibilityHidden(beneath)
    }
}
#endif

/// A reader work's page pushed on a stack (the Library tab's, a look-up sheet's): it goes to its
/// reader tab instead, and the stack steps back (or the sheet closes).
struct ReaderRoute: View {
    @Environment(AppModel.self) private var model
    let page: OpenLibrary.Page
    let leave: () -> Void

    var body: some View {
        Color.clear
            .onAppear {
                leave()
                DispatchQueue.main.async { _ = model.openInReader(page) }
            }
    }
}

/// The Library's first page.
struct LibraryPage: View {
    @Environment(AppModel.self) private var model
    /// Add a Book… (lane own-books): the file picker, and the check sheet while a book is read.
    @State private var choosingBookFile = false
    @State private var showingAddBook = false
    @AppStorage("libraryView") private var view = "covers"
    @AppStorage("librarySort") private var sortName = Catalog.Sort.recent.rawValue
    @State private var width: CGFloat = 900
    @State private var inside = false
    /// Local search field buffer debounced into `model.libraryFilter.text` so typing doesn't
    /// re-filter and re-sort all works on every keystroke.
    @State private var searchInput = ""
    /// The works citing the passage typed (commentaries, books, sermons, the vault), worked out
    /// once per passage, not on every redraw.
    @State private var citing: (key: String, works: Set<String>)?
    /// The passage whose works couldn't be looked up: its spinner stops and says so.
    @State private var citingFailed: String?
    /// The words inside the classic books and his vault's books for the search (InsideBooks), looked
    /// for on a worker (never in the body: it ran at every keystroke and redraw; lane reader-fixes,
    /// wol-1015-library-body-queries).
    @State private var insideFound: (text: String, found: [InsideBooks.Hit])?
    /// The subjects and topics the search names, looked up after a pause on a worker, never in the
    /// body (wol-1015-topic-search-in-body; the Topics look-up field this replaces did the same).
    @State private var lookups: (text: String, subjects: [Subjects.Subject], topics: [OpenLibrary.TopicRow]) = ("", [], [])

    private var wide: Bool { width >= 760 }

    /// Under this width the wide search row doesn't fit (its View picker and Sort menu keep their
    /// own widths: about 500 points with the field).
    static let foldedBelow: CGFloat = 540

    /// The folded search row (the field, with covers or list, the order and inside the books under
    /// one Options menu): on the iPhone, and wherever the page is offered less than the wide row
    /// needs, such as a narrow tile on the Mac or the iPad (lane old-findings: the wide row, wider
    /// than its tile, was centred and cut off at the left). From the room offered (`width`, kept
    /// below), never a size the row measured of itself (native/AGENTS.md, Layout).
    static func foldsSearchRow(width: CGFloat, phone: Bool = Device.isPhone) -> Bool { phone || width < foldedBelow }
    private var folded: Bool { Self.foldsSearchRow(width: width) }

    #if DEBUG
    /// `WOL_LIB_OFF=facets,search,leftoff,menus,status,progress,cap` leaves parts of the page out, to time
    /// what each costs on his study (lane speed-audit-3's experiment; a release build has no switch).
    static let off: Set<String> = Set((ProcessInfo.processInfo.environment["WOL_LIB_OFF"] ?? "").split(separator: ",").map(String.init))
    #else
    static let off: Set<String> = []
    #endif

    var body: some View {
        @Bindable var model = model
        let works = model.catalog
        let reading = model.catalogReading()
        let sort = Catalog.Sort(rawValue: sortName) ?? .recent
        let passage = searchedPassage
        var filter = model.libraryFilter
        if let passage {
            filter.text = ""
            // Worked out on a worker (below): the passage's own works once found, none until then.
            filter.covering = citing?.key == passage.formatted ? citing?.works : []
        }
        // A passage's works still being found: a spinner, not "Nothing here".
        let failed = passage.map { citingFailed == $0.formatted } ?? false
        let looking = !failed && (passage.map { citing?.key != $0.formatted } ?? false)
        // Start here (lane w1-library): only for a new study (fewer than five works opened), or a
        // scratch run that asked for it by name; for his study nothing is picked and nothing changes.
        let tip = Catalog.StartHere.Tip.shared
        let startHere = Catalog.StartHere.isNew(reading) || tip.asked ? Catalog.StartHere.shelf(works) : []
        let shelfShows = !startHere.isEmpty && passage == nil && !Self.off.contains("leftoff")
            && Catalog.StartHere.shows(reading: reading, filterEmpty: model.libraryFilter.isEmpty,
                                       tipShowing: tip.shows, asked: tip.asked)
        var shown = Catalog.sorted(works.filter { Catalog.matches($0, filter, reading: reading) }, by: sort, reading: reading,
                                   startHere: startHere.map(\.work.id))
        // A subject chosen: the works most about it first.
        if let about = filter.about { shown.sort { ($0.about[about] ?? 0) > ($1.about[about] ?? 0) } }
        // Sermons one by one only where they're asked for; elsewhere one card for each source (lane
        // sermon-items). An author's or a subject's rows by kind show six of them and All.
        let byKind = filter.kind == nil && (filter.author != nil || filter.about != nil)
        if !Catalog.listsSermons(filter), !byKind { shown = Catalog.foldingSermons(shown) }
        // The Sermons kind with nothing narrowing it: each source's newest, then the sermon books.
        let sermonShelf = filter.kind == .sermons && { var f = filter; f.kind = nil; return f.isEmpty }()
        if Self.off.contains("cap") { shown = Array(shown.prefix(12)) }
        // The heading counts every work; the grid leaves out what Start here shows above it.
        let count = shown.count
        if shelfShows {
            let onShelf = Set(startHere.map(\.work.id))
            shown.removeAll { onShelf.contains($0.id) }
        }
        // The subjects and the topics (Nave's, Torrey's…) the search names, with or without each other.
        let typed = model.libraryFilter.text.trimmingCharacters(in: .whitespaces)
        let named = passage == nil && lookups.text == typed ? lookups.subjects : []
        let topics = passage == nil && lookups.text == typed ? lookups.topics : []
        return HStack(spacing: 0) {
            if wide, !Self.off.contains("facets") {
                ScrollView { LibraryFacets(works: works, reading: reading, chips: false).padding(.vertical, 10) }
                    .frame(width: 214)
                    .background(Theme.sheet)
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !Self.off.contains("search") { searchRow }
                    OwnBookStatusRows(showingSheet: $showingAddBook)
                    if !wide { LibraryFacets(works: works, reading: reading, chips: true) }
                    if model.libraryPlacement == .beside { besideBanner }
                    if let passage { passageRow(passage) }
                    if !named.isEmpty || !topics.isEmpty { subjectRows(named, topics: topics) }
                    if model.libraryFilter.kind == .mine, model.vault.isAvailable {
                        // The whole vault by words or by meaning, and Import (VaultViews.swift's browser),
                        // where the From my vault switch's button was (lane reshelving).
                        Button { model.browsingVault = true } label: {
                            Label("Search Your Vault…", systemImage: "cube")
                        }
                        .buttonStyle(.borderless).font(.callout)
                        .help("Your whole vault by words or by meaning, and Import")
                        .accessibilityIdentifier("library.searchVault")
                    }
                    if model.libraryFilter.isEmpty && passage == nil, !Self.off.contains("leftoff") { leftOff(reading) }
                    if shelfShows {
                        LibraryStartHere(picks: startHere, reading: reading, folded: folded) { tip.dismiss() }
                    }
                    heading(count, sort: sort)
                    if looking {
                        ProgressView().controlSize(.small).padding(.vertical, 20)
                    } else if failed {
                        Text("Couldn’t look this passage up.").font(.callout).foregroundStyle(Theme.muted).padding(.vertical, 20)
                    } else if count == 0 {
                        Text(model.libraryFilter.text.isEmpty ? "Nothing here with these filters." : "No work’s title or author has those words.")
                            .font(.callout).foregroundStyle(Theme.muted).padding(.vertical, 20)
                    } else if sermonShelf, passage == nil {
                        LibrarySermonShelf(works: shown, reading: reading, list: view == "list" || (wide ? width - 214 : width) < 500,
                                           compact: (wide ? width - 214 : width) < 700)
                    } else if model.libraryFilter.kind == nil, model.libraryFilter.author != nil || model.libraryFilter.about != nil {
                        // An author's works, or the works about a subject (Works About It), in rows by
                        // kind; about a subject, his own writing (Mine) first (lane reshelving).
                        LibraryKindRows(works: shown, reading: reading, list: view == "list",
                                        compact: (wide ? width - 214 : width) < 700, mineFirst: model.libraryFilter.about != nil)
                    } else if view == "list" {
                        LibraryList(works: shown, reading: reading, compact: (wide ? width - 214 : width) < 700)
                    } else {
                        LibraryCovers(works: shown, reading: reading)
                    }
                    if inside, !model.libraryFilter.text.isEmpty { insideBooks(model.libraryFilter.text) }
                    lookUps
                }
                .padding(.horizontal, wide ? 18 : (Device.isPhone ? 16 : 12)).padding(.vertical, 10)
            }
        }
        .background(Theme.page)
        // A card on the window on the iPad and the Mac; the screen itself on the iPhone.
        .clipShape(RoundedRectangle(cornerRadius: Device.isPhone ? 0 : 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.pageEdge, lineWidth: Device.isPhone ? 0 : 1))
        .padding(.horizontal, Device.isPhone ? 0 : 6).padding(.bottom, Device.isPhone ? 0 : 6)
        // The room offered, never a size measured of itself (native/AGENTS.md, Layout).
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Add a Book… (lane own-books): a file dropped on the Library, on the Mac and the iPad.
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    model.addBook(from: url)
                    showingAddBook = true
                }
            }
            return true
        }
        .fileImporter(isPresented: $choosingBookFile, allowedContentTypes: AddBookFiles.types) { result in
            if case .success(let url) = result {
                model.addBook(from: url)
                showingAddBook = true
            }
        }
        .sheet(isPresented: Binding(get: { showingAddBook && model.ownBookAdding != nil }, set: { showingAddBook = $0 })) {
            if let adding = model.ownBookAdding { AddBookSheet(adding: adding).environment(model) }
        }
        .sheet(item: Binding(get: { model.renamingOwnBook.map(OwnBookRename.init) }, set: { model.renamingOwnBook = $0?.uid })) { r in
            OwnBookRenameSheet(uid: r.uid).environment(model)
        }
        .onChange(of: model.addBookAsked, initial: true) { _, asked in
            if asked { model.addBookAsked = false; choosingBookFile = true }
        }
        .onAppear {
            searchInput = model.libraryFilter.text
            // Start here behaves as a first-use tip: a study that already has notes isn't a
            // newcomer's, so the first time it could show it counts as put away (lane w1-library).
            let tip = Catalog.StartHere.Tip.shared
            if !tip.settled { tip.settle(established: !model.lookup().words.isEmpty) }
        }
        .onChange(of: model.libraryFilter.text) { _, next in
            if searchInput != next { searchInput = next }
        }
        .task(id: searchInput) {
            if searchInput == model.libraryFilter.text { return }
            if searchInput.isEmpty {
                model.libraryFilter.text = ""
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            model.libraryFilter.text = searchInput
        }
        .task(id: model.libraryFilter.text) {
            let words = model.libraryFilter.text.trimmingCharacters(in: .whitespaces)
            guard words.count >= 3, searchedPassage == nil else { lookups = (words, [], []); return }
            let (subjects, library) = (model.subjects, model.openLibrary)
            await LatestSearch.run(after: .milliseconds(150), {
                (await subjects.namedLater(words), await library.topicsNamed(words, limit: 4))
            }) { phase in
                if case .found(let found) = phase { lookups = (words, found.0, found.1) }
            }
        }
        .task(id: passage?.formatted ?? "") {
            guard let passage, citing?.key != passage.formatted else { return }
            let sources = Citing(library: model.openLibrary, books: model.classicBooks, sermons: model.sermons, vault: model.vault)
            await LatestSearch.run(after: .milliseconds(150), {
                await LatestSearch.onWorker { sources.works(passage) }
            }) { phase in
                switch phase {
                case .found(let works): citing = (passage.formatted, works); citingFailed = nil
                case .failed: citingFailed = passage.formatted
                case .looking: break
                }
            }
        }
        // Covers' testament, book or chapter (W1-27): the commentaries with notes there, on a worker.
        .task(id: model.libraryFilter.covers) {
            let covers = model.libraryFilter.covers
            let books: [String]
            switch covers {
            case .any, .wholeBible:
                if model.libraryFilter.covering != nil, searchedPassage == nil { model.libraryFilter.covering = nil }
                return
            case .testament(let t): books = model.books.filter { $0.testament == t }.map(\.name)
            case .book(let b): books = [b]
            case .chapter(let b, let c):
                let library = model.openLibrary
                let found = await LatestSearch.onWorker { library.commentarySources(book: b, chapter: c) }
                guard !Task.isCancelled, model.libraryFilter.covers == covers else { return }
                model.libraryFilter.covering = Set(found.map { "commentary:" + $0 })
                return
            }
            let library = model.openLibrary
            let found = await LatestSearch.onWorker { library.commentarySources(books: books) }
            guard !Task.isCancelled, model.libraryFilter.covers == covers else { return }
            model.libraryFilter.covering = Set(found.map { "commentary:" + $0 })
        }
        // Inside the books: after a pause in the typing, on a worker.
        .task(id: inside ? model.libraryFilter.text : "") {
            let text = model.libraryFilter.text
            guard inside, !text.isEmpty, insideFound?.text != text else { return }
            let (books, vault) = (model.classicBooks, model.vault)
            await LatestSearch.run(after: .milliseconds(250), {
                await LatestSearch.onWorker { InsideBooks.search(text, books: books, vault: vault) }
            }) { phase in
                if case .found(let found) = phase { insideFound = (text, found) }
            }
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .accessibilityIdentifier("library.page")
        // Search's "Search the Library for …": Inside the books on, for the words it carried.
        .onAppear { takeInside() }
        .onChange(of: model.libraryInsideAsked) { takeInside() }
    }

    private func takeInside() {
        guard model.libraryInsideAsked else { return }
        model.libraryInsideAsked = false
        inside = true
    }

    /// The query as a passage ("Romans 8", "rom 8:28"), when it is one.
    private var searchedPassage: PassageRef? { model.librarySearchedPassage }

    /// What has something on a passage, read on a worker (the reference files, never the study):
    /// the commentaries, and the classic books, sermons and vault collections citing it
    /// (CitationSpread's rows), as Work ids.
    struct Citing: @unchecked Sendable {
        let library: OpenLibrary
        let books: Books
        let sermons: Sermons
        let vault: VaultData

        func works(_ p: PassageRef) -> Set<String> {
            var works = Set(library.commentarySources(book: p.book, chapter: p.chapter, verse: p.verse).map { "commentary:" + $0 })
            let rows = books.citing(book: p.book, chapter: p.chapter) + sermons.citing(book: p.book, chapter: p.chapter)
                + vault.citing(book: p.book, chapter: p.chapter)
            let low = OpenLibrary.position(p.chapter, p.verse ?? 0), high = OpenLibrary.position(p.chapter, p.endVerse ?? p.verse ?? 999)
            let hits = rows.filter { $0.start <= high && $0.finish >= low }
            for row in hits { works.insert(row.work) }
            // Each sermon citing it is its own item (lane sermon-items): Spurgeon's and SermonIndex's by id
            // (the file that holds it), the vault's by path.
            for row in hits where row.item.hasPrefix("sermon-") {
                if let n = Int(row.item.dropFirst(7)) { works.insert(SermonItems.id(Sermons.page(of: n))) }
            }
            let docs = hits.compactMap { $0.item.hasPrefix("vault-") ? Int($0.item.dropFirst(6)) : nil }
            for page in vault.sermonPages(ids: docs).values { works.insert(SermonItems.id(page)) }
            return works
        }
    }

    // MARK: Subjects named by the search

    /// The subjects the search names (Subjects.swift): each opens the Topic Guide on it, or filters
    /// the works to it; and the topics (Nave's, Torrey's) of that name, as the look-ups had them.
    @ViewBuilder private func subjectRows(_ found: [Subjects.Subject], topics: [OpenLibrary.TopicRow]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(found) { s in
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.3x3.topleft.filled").foregroundStyle(ContentKind.book.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.name).font(.reading(14).weight(.semibold))
                        Text("\(model.subjects.area(s.area)?.name ?? "") · in \(s.works) works, \(s.places.formatted()) places · \(s.about)")
                            .font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Button("Works About It") { choose(s) }.buttonStyle(.borderless).font(.callout)
                    Button("Topic Guide") {
                        model.closeLibraryTab()
                        model.libraryOpening = .guide(s.name)
                    }
                    .buttonStyle(.borderless).font(.callout)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.rule))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.subject")
            }
            if !topics.isEmpty {
                FlowLayout {
                    Text("Topics:").font(.caption).foregroundStyle(.secondary)
                    ForEach(topics) { t in
                        PushLink(value: OpenLibrary.Page.topic(t.id)) { Chip(text: "\(t.name) (\(t.index))") }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Filter the works to a subject (About), its area with it.
    private func choose(_ s: Subjects.Subject) {
        model.libraryFilter.text = ""
        model.libraryFilter.area = s.area
        model.libraryFilter.areaSubjects = Set(model.subjects.area(s.area)?.subjects.map(\.id) ?? [])
        model.libraryFilter.about = s.id
    }

    // MARK: The first line

    private var searchRow: some View {
        @Bindable var model = model
        return Group {
            if folded { phoneSearchRow } else { wideSearchRow }
        }
    }

    /// The iPhone, and a narrow tile anywhere (`folded`): the field has the line, and how the works
    /// show (covers or a list, the order, the words inside the books) is one Options menu beside it
    /// (docs/lanes/iphone-shell.md).
    private var phoneSearchRow: some View {
        @Bindable var model = model
        return HStack(spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.faint)
                TextField(inside ? "Search inside the books too" : "Title, author or passage", text: $searchInput)
                    .textFieldStyle(.plain)
                    .submitLabel(.search)
                    .accessibilityIdentifier("library.search")
                if !searchInput.isEmpty {
                    Button { searchInput = ""; model.libraryFilter.text = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint).frame(width: 32, height: Self.touch ? 44 : 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear the search")
                }
            }
            .padding(.horizontal, 10).frame(minHeight: Self.touch ? 44 : 30)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.rule))
            Menu {
                Picker("Show as", selection: $view) {
                    Label("Covers", systemImage: "square.grid.2x2").tag("covers")
                    Label("List", systemImage: "list.bullet").tag("list")
                }
                Picker("Sort by", selection: $sortName) {
                    ForEach(Catalog.Sort.allCases) { Text($0.name).tag($0.rawValue) }
                }
                Toggle("Search Inside the Books", isOn: $inside)
                Divider()
                Button("Add a Book…") { choosingBookFile = true }
            } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 18, weight: .medium))
                    .frame(width: Self.touch ? 44 : 30, height: Self.touch ? 44 : 30).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).foregroundStyle(Theme.accent)
            .accessibilityLabel("Options: covers or list, the order, search inside the books")
            .accessibilityIdentifier("library.options")
        }
    }

    private var wideSearchRow: some View {
        @Bindable var model = model
        return HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.faint)
                TextField("Search \(model.catalogCount) works: a title, an author or a passage", text: $searchInput)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("library.search")
                if !searchInput.isEmpty {
                    Button { searchInput = ""; model.libraryFilter.text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear the search")
                }
                Toggle("inside the books", isOn: $inside)
                    .toggleStyle(.button).controlSize(.small)
                    .help("Search the words inside the classic books and your vault’s books too")
            }
            .padding(.horizontal, 10).frame(minHeight: Self.touch ? 44 : 30)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.rule))
            Picker("View", selection: $view) {
                Text("Covers").tag("covers")
                Text("List").tag("list")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .accessibilityIdentifier("library.view")
            Menu {
                Picker("Sort by", selection: $sortName) {
                    ForEach(Catalog.Sort.allCases) { Text($0.name).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            } label: {
                Text("Sort: " + (Catalog.Sort(rawValue: sortName)?.name ?? "Recently opened")).font(.callout)
            }
            .menuStyle(.button).fixedSize()
            .accessibilityLabel("Sort the works")
            Button("Add a Book…") { choosingBookFile = true }
                .controlSize(.small)
                .help("Add your own PDF, EPUB or text file to the Library")
                .accessibilityIdentifier("library.addBook")
        }
    }

    static var touch: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// In a narrow tile (`folded`) its words stand over its buttons, and the buttons one over the
    /// other where even they don't fit side by side (a 280-point tile): one line would be cut off.
    private var besideBanner: some View {
        Group {
            if folded {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.split.2x1").foregroundStyle(Theme.accent)
                        Text("Pick a work to open in a new tile").font(.callout.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { besideBannerButtons }
                        VStack(alignment: .leading, spacing: 4) { besideBannerButtons }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.split.2x1").foregroundStyle(Theme.accent)
                    Text("Pick a work to open in a new tile").font(.callout.weight(.semibold))
                    Spacer()
                    besideBannerButtons
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.accentWash, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var besideBannerButtons: some View {
        Button("Open in the Reader Instead") { model.libraryPlacement = .reader }
            .buttonStyle(.borderless).font(.callout)
        Button("Cancel") { model.closeLibraryTab() }.buttonStyle(.borderless).font(.callout)
    }

    private func passageRow(_ passage: PassageRef) -> some View {
        HStack(spacing: 8) {
            Button {
                model.closeLibraryTab()
                model.show(passage)
            } label: { Label("Go to \(passage.formatted) in the Bible", systemImage: "book") }
            .buttonStyle(.borderless)
            Spacer()
            Text("Below: the works with something on it").font(.caption).foregroundStyle(Theme.muted)
        }
    }

    /// The books he's reading, slim (Today's "Where you left off", the same places).
    @ViewBuilder private func leftOff(_ reading: Catalog.ReadingState) -> some View {
        let places = Array(model.readingPlaces().prefix(Device.isPhone ? 6 : wide ? 3 : 2))
        if !places.isEmpty, folded {
            // The iPhone, and a narrow tile (beside the heading, two cards there had a few points
            // each): the heading over cards that scroll sideways, each wide enough to read.
            VStack(alignment: .leading, spacing: 6) {
                Text("Where you left off").font(Device.isPhone ? Font.subheadline.weight(.semibold) : Font.reading(13).weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { leftOffCards(places, stacked: true).frame(width: 230) }
                }
            }
        } else if !places.isEmpty {
            HStack(spacing: 8) {
                Text("Where you left off").font(.reading(13).weight(.semibold)).fixedSize()
                leftOffCards(places, stacked: false)
            }
        }
    }

    /// `stacked`: the place under the title (the heading over the cards), else beside it.
    @ViewBuilder private func leftOffCards(_ places: [ReadingPlace], stacked: Bool) -> some View {
                ForEach(places, id: \.uid) { place in
                    if let id = Reading.BookID(resource: place.uid), let info = model.shelf.info(id) {
                        Button {
                            if model.placeSermon(place) != nil { model.continueReading(place) }
                            else if let work = model.catalog.first(where: { $0.id == place.uid }) { model.open(work, exactly: id, library: true) } else { model.openBook(id) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                // The iPhone's card (a narrow tile's too): the place under the title, both readable.
                                let line = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(spacing: 6))
                                line {
                                    let titles = model.placeTitles(place)
                                    Text(titles?.title ?? info.title).font(.reading(Device.isPhone ? 15 : 13).weight(.semibold)).lineLimit(1)
                                    Text(titles?.detail ?? place.title).font(.study(Device.isPhone ? 13 : 11)).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                                ProgressLine(fraction: LibraryProgress.fraction(place, info))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .frame(maxWidth: .infinity, minHeight: Self.touch ? 44 : 0, alignment: .leading)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.rule))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("library.leftOff")
                    }
                }
    }

    private func heading(_ count: Int, sort: Catalog.Sort) -> some View {
        let f = model.libraryFilter
        // "All works · 387", never the sort's name as if it were a filter (W1-27); what filters, in words.
        let title = f.isEmpty ? "All works" : "Found"
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.reading(14).weight(.semibold))
                Text("· \(count)").font(.caption).foregroundStyle(Theme.muted)
                    .accessibilityLabel(count == 1 ? "1 work" : "\(count) works")
                // The sort said here only where its menu is folded under Options (the phone, a narrow tile).
                if folded { Text("Sort: \(sort.name)").font(.caption).foregroundStyle(Theme.faint).lineLimit(1) }
                if !f.isEmpty {
                    Button("Clear filters") { model.libraryFilter = Catalog.Filter() }.buttonStyle(.borderless).font(.caption)
                        .accessibilityIdentifier("library.clearFilters")
                }
            }
            if !f.isEmpty {
                Text(Catalog.summary(f, tradition: f.tradition.flatMap { t in Catalog.Traditions.bundled.list.first { $0.id == t }?.name },
                                     about: f.about.flatMap { model.subjects.subject($0)?.name }))
                    .font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                    .accessibilityIdentifier("library.filterSummary")
            }
        }
        .padding(.top, 2)
    }

    /// The words inside the classic books and his vault's books (InsideBooks), opening at the place.
    @ViewBuilder private func insideBooks(_ text: String) -> some View {
        // The last search's answer until this one's is ready (looked for in `.task`, above).
        let found = insideFound?.found ?? []
        VStack(alignment: .leading, spacing: 6) {
            Text("Inside the books").font(.reading(14).weight(.semibold))
            if insideFound == nil { ProgressView().controlSize(.small) }
            else if found.isEmpty, insideFound?.text == text { Text("Nothing in the books has those words.").font(.caption).foregroundStyle(Theme.muted) }
            ForEach(found) { f in
                Button {
                    model.closeLibraryTab()
                    switch f.opens {
                    case .classic(let book, let ord, let block): model.openClassic(book, ord: ord, block: block)
                    case .vault(let opening): model.vaultOpening = opening
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title).font(.callout.weight(.semibold))
                        Text(f.byline).font(.caption2).foregroundStyle(Theme.muted)
                        if !f.snippet.isEmpty { Text(f.snippet).font(.reading(13)).lineLimit(2) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 8)
    }

    /// Topics, dictionary articles and Spurgeon's sermons by their own search, under the kinds
    /// they belong to (the Open library page's look-ups, decision 115).
    @ViewBuilder private var lookUps: some View {
        switch model.libraryFilter.kind {
        case .reference?:
            VStack(alignment: .leading, spacing: 8) {
                Text("Look up").font(.reading(14).weight(.semibold))
                PageSection(title: "Bible dictionaries") { ArticleSearchField(inSheet: true) }
            }
            .padding(.top, 10)
        case .sermons?:
            if model.sermons.isAvailable {
                PageSection(title: "Spurgeon’s sermons by words or meaning") { SermonSearchField() }.padding(.top, 10)
            }
        default:
            EmptyView()
        }
    }
}

/// How far into a book his place is (a classic book's section of all its sections, a vault book's
/// chapter); nil where it has no order to measure (a commentary, sermons).
enum LibraryProgress {
    static func fraction(_ place: ReadingPlace, _ info: Reading.BookInfo) -> Double? {
        switch info.id.kind {
        case .classic: info.pages > 0 ? min(1, Double(place.number) / Double(info.pages)) : nil
        default: nil
        }
    }
}

struct ProgressLine: View {
    let fraction: Double?
    var body: some View {
        if let fraction {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.rule)
                    Capsule().fill(ContentKind.reading.color).frame(width: max(2, g.size.width * fraction))
                }
            }
            .frame(height: 2.5)
        }
    }
}

// MARK: Filters

/// The filters: a column beside the works when the page is wide enough, else a row of chips with
/// the rest in a menu (by width, not orientation: Split View too).
struct LibraryFacets: View {
    @Environment(AppModel.self) private var model
    let works: [Catalog.Work]
    let reading: Catalog.ReadingState
    let chips: Bool
    @State private var showAuthors = false

    var body: some View {
        if chips { chipRow } else { column }
    }

    private var counts: [Catalog.Kind: Int] { Catalog.counts(works) }
    private var traditions: [Catalog.Tradition] { Catalog.Traditions.bundled.list }
    private var here: String { "\(model.location.book == "Psalms" ? "Psalm" : model.location.book) \(model.location.chapter)" }

    private var column: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 1) {
            heading("What it is")
            // Each sermon source counts once (its sermons show one by one under Sermons; lane sermon-items).
            row("All works", count: Catalog.foldingSermons(works).count, chosen: model.libraryFilter.kind == nil, color: nil) { model.libraryFilter.kind = nil; clearSubFacets() }
            ForEach(Catalog.Kind.allCases) { kind in
                if let n = counts[kind], n > 0 {
                    row(kind.name, count: n, chosen: model.libraryFilter.kind == kind, color: color(kind)) {
                        model.libraryFilter.kind = model.libraryFilter.kind == kind ? nil : kind
                        clearSubFacets()
                    }
                    .accessibilityIdentifier("facet.kind." + kind.rawValue)
                }
            }
            if !traditions.isEmpty {
                heading("When and who")
                ForEach(traditions) { t in
                    row(t.name, count: nil, chosen: model.libraryFilter.tradition == t.id, color: nil) {
                        model.libraryFilter.tradition = model.libraryFilter.tradition == t.id ? nil : t.id
                    }
                }
            }
            authorsFacet
            switch model.libraryFilter.kind {
            case .commentaries?, .studyBibles?:
                heading("Covers")
                ForEach(coversChoices, id: \.self) { choice in
                    row(choice.name, count: nil, chosen: model.libraryFilter.covers == choice, color: nil) { choose(choice) }
                }
                if model.libraryFilter.kind == .commentaries {
                    heading("Approach")
                    ForEach(Catalog.approachNames, id: \.self) { a in
                        row(a, count: nil, chosen: model.libraryFilter.approach == a, color: nil) {
                            model.libraryFilter.approach = model.libraryFilter.approach == a ? nil : a
                        }
                    }
                }
            case .sermons?:
                // Where they come from (lane sermon-items): the same list as Search › Sermons' From.
                heading("From")
                ForEach(model.catalogFacets().sermons) { source in
                    row(source.name, count: source.count, chosen: model.libraryFilter.from == source.name, color: nil) {
                        model.libraryFilter.from = model.libraryFilter.from == source.name ? nil : source.name
                    }
                    .accessibilityIdentifier("facet.from." + source.name)
                }
            default:
                EmptyView()
            }
            aboutFacet
            heading("Yours")
            ForEach(Catalog.Status.allCases) { s in
                row(s.name, count: nil, chosen: model.libraryFilter.status == s, color: nil) {
                    model.libraryFilter.status = model.libraryFilter.status == s ? nil : s
                }
                .accessibilityIdentifier("facet.status." + s.rawValue)
            }
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.filters")
    }

    /// Authors…: every writer with a count, opened on demand; one chosen shows only theirs (lane
    /// reshelving). A chosen writer stays listed with ‹ All authors above.
    @ViewBuilder private var authorsFacet: some View {
        if let chosen = model.libraryFilter.author {
            row("‹ All authors", count: nil, chosen: false, color: nil) { model.libraryFilter.author = nil }
            row(chosen, count: works.filter { $0.authors.contains(chosen) }.count, chosen: true, color: nil) { model.libraryFilter.author = nil }
                .accessibilityIdentifier("facet.author.chosen")
        } else {
            row(showAuthors ? "Authors ▾" : "Authors…", count: nil, chosen: false, color: nil) { showAuthors.toggle() }
                .accessibilityIdentifier("library.authors")
            if showAuthors {
                ForEach(model.catalogFacets().authors, id: \.name) { a in
                    row("   " + a.name, count: a.count, chosen: false, color: nil) { model.libraryFilter.author = a.name; showAuthors = false }
                }
            }
        }
    }

    /// About: the areas (with how many works each has a subject in), then a chosen area's subjects.
    @ViewBuilder private var aboutFacet: some View {
        let areas = model.subjects.areas()
        let facets = model.catalogFacets()
        if !areas.isEmpty {
            heading("About")
            row("Browse all subjects…", count: nil, chosen: false, color: nil) { browseSubjects() }
                .accessibilityIdentifier("library.browseSubjects")
            if let chosen = model.libraryFilter.area, let area = areas.first(where: { $0.id == chosen }) {
                row("‹ All areas", count: nil, chosen: false, color: nil) { setArea(nil) }
                row(area.name, count: facets.areas[area.id] ?? 0,
                    chosen: model.libraryFilter.about == nil, color: nil) { model.libraryFilter.about = nil }
                ForEach(area.subjects) { s in
                    let n = facets.subjects[s.id] ?? 0
                    if n > 0 {
                        row("   " + s.name, count: n, chosen: model.libraryFilter.about == s.id, color: nil) {
                            model.libraryFilter.about = model.libraryFilter.about == s.id ? nil : s.id
                        }
                        .accessibilityIdentifier("facet.subject." + s.id)
                    }
                }
            } else {
                let counts = facets.areas
                ForEach(areas) { a in
                    let n = counts[a.id] ?? 0
                    if n > 0 {
                        row(a.name, count: n, chosen: false, color: nil) { setArea(a) }
                            .accessibilityIdentifier("facet.area." + a.id)
                    }
                }
            }
        }
    }

    /// The Topic Guide's first page: every area and subject (SubjectViews.swift).
    private func browseSubjects() {
        model.closeLibraryTab()
        model.libraryOpening = .guide("")
    }

    private func setArea(_ area: Subjects.Area?) {
        model.libraryFilter.area = area?.id
        model.libraryFilter.areaSubjects = Set(area?.subjects.map(\.id) ?? [])
        model.libraryFilter.about = nil
    }

    private func clearSubFacets() {
        model.libraryFilter.approach = nil
        model.libraryFilter.from = nil
        model.libraryFilter.covering = nil
        model.libraryFilter.covers = .any
    }

    /// Covers' choices (W1-27), one at a time: Whole Bible, the testaments, the book and the chapter
    /// being read.
    private var coversChoices: [Catalog.Covers] {
        [.wholeBible, .testament("OT"), .testament("NT"), .book(model.location.book),
         .chapter(book: model.location.book, chapter: model.location.chapter)]
    }

    /// One Covers choice, or Any again when it's chosen twice; what it narrows to is found on a
    /// worker (`.task(id: covers)`), nothing shown from another choice meanwhile.
    private func choose(_ choice: Catalog.Covers) {
        let next: Catalog.Covers = model.libraryFilter.covers == choice ? .any : choice
        model.libraryFilter.covers = next
        switch next {
        case .any, .wholeBible: model.libraryFilter.covering = nil
        default: model.libraryFilter.covering = []
        }
    }


    /// The kind's cover line: one colour for a kind everywhere in the Library (lane w1-library).
    private func color(_ kind: Catalog.Kind) -> Color { kind.coverLine }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted).tracking(0.5)
            .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 3)
    }

    private func row(_ title: String, count: Int?, chosen: Bool, color: Color?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9) }
                Text(title).font(.callout.weight(chosen ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                if let count { Text("\(count)").font(.caption).foregroundStyle(Theme.faint).monospacedDigit() }
                if chosen, count == nil { Image(systemName: "checkmark").font(.caption2.weight(.bold)) }
            }
            .foregroundStyle(chosen ? Theme.accent : Theme.ink)
            .padding(.horizontal, 8)
            .frame(minHeight: LibraryPage.touch ? 40 : 24)
            .background(chosen ? Theme.accentWash : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Narrow: the kinds as chips, the rest in Filters.
    private var chipRow: some View {
        @Bindable var model = model
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("All", chosen: model.libraryFilter.kind == nil) { model.libraryFilter.kind = nil; clearSubFacets() }
                ForEach(Catalog.Kind.allCases) { kind in
                    if (counts[kind] ?? 0) > 0 {
                        chip(kind.name, chosen: model.libraryFilter.kind == kind) {
                            model.libraryFilter.kind = model.libraryFilter.kind == kind ? nil : kind
                            clearSubFacets()
                        }
                        .accessibilityIdentifier("facet.kind." + kind.rawValue)
                    }
                }
                // Author: every writer, as the column's Authors… (lane reshelving).
                let facets = model.catalogFacets()
                Menu {
                    Picker("Author", selection: $model.libraryFilter.author) {
                        Text("Any author").tag(String?.none)
                        ForEach(facets.authors, id: \.name) { Text("\($0.name) · \($0.count)").tag(Optional($0.name)) }
                    }
                } label: {
                    chipLabel(model.libraryFilter.author ?? "Author", chosen: model.libraryFilter.author != nil)
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()
                .accessibilityIdentifier("library.authorChip")
                Menu {
                    Picker("When and who", selection: $model.libraryFilter.tradition) {
                        Text("Any time").tag(String?.none)
                        ForEach(traditions) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Picker("Yours", selection: $model.libraryFilter.status) {
                        Text("Any").tag(Catalog.Status?.none)
                        ForEach(Catalog.Status.allCases) { Text($0.name).tag(Optional($0)) }
                    }
                    let areas = model.subjects.areas()
                    if !areas.isEmpty {
                        Menu("About") {
                            Button("Browse All Subjects…") { browseSubjects() }
                            Button("Anything") { setArea(nil) }
                            ForEach(areas) { a in
                                Menu(a.name) {
                                    Button("All of \(a.name)") { setArea(a) }
                                    ForEach(a.subjects.filter { (facets.subjects[$0.id] ?? 0) > 0 }) { s in
                                        Button(s.name) {
                                            setArea(a)
                                            model.libraryFilter.about = s.id
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if model.libraryFilter.kind == .sermons {
                        Picker("From", selection: Binding(get: { model.libraryFilter.from ?? "" }, set: { model.libraryFilter.from = $0.isEmpty ? nil : $0 })) {
                            Text("Any").tag("")
                            ForEach(facets.sermons) { Text($0.name).tag($0.name) }
                        }
                    }
                    if model.libraryFilter.kind == .commentaries || model.libraryFilter.kind == .studyBibles {
                        Picker("Covers", selection: Binding(get: { model.libraryFilter.covers }, set: { choose($0 == model.libraryFilter.covers ? .any : $0) })) {
                            Text("Any").tag(Catalog.Covers.any)
                            ForEach(coversChoices, id: \.self) { Text($0.name).tag($0) }
                        }
                    }
                } label: {
                    Label("Filters", systemImage: "line.3.horizontal.decrease.circle").font(.callout)
                        .frame(minHeight: 36)
                }
                .menuStyle(.button).fixedSize()
                .accessibilityIdentifier("library.moreFilters")
            }
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("library.chips")
    }

    private func chip(_ title: String, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { chipLabel(title, chosen: chosen) }
            .buttonStyle(.plain)
    }

    private func chipLabel(_ title: String, chosen: Bool) -> some View {
        Text(title).font(.callout.weight(chosen ? .semibold : .regular))
            .padding(.horizontal, 12).frame(minHeight: 36)
            .background(chosen ? Theme.accentWash : Theme.card, in: Capsule())
            .overlay(Capsule().strokeBorder(chosen ? Theme.accent.opacity(0.5) : Theme.rule))
            .foregroundStyle(chosen ? Theme.accent : Theme.ink)
            .contentShape(Capsule())
    }
}

// MARK: Covers and the list

/// The works as covers on the adaptive grid (each one a `LibraryCover`).
struct LibraryCovers: View {
    @Environment(AppModel.self) private var model
    let works: [Catalog.Work]
    let reading: Catalog.ReadingState

    /// The covers' columns: 128 points at least (158 by touch), 200 at most.
    static var columns: [GridItem] { [GridItem(.adaptive(minimum: LibraryPage.touch ? 158 : 128, maximum: 200), spacing: 14)] }

    var body: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
            ForEach(works) { work in
                LibraryCoverButton(work: work, reading: reading)
            }
        }
    }
}

/// A cover that opens its work, with the work's menu (the grid's and Start here's).
struct LibraryCoverButton: View {
    @Environment(AppModel.self) private var model
    let work: Catalog.Work
    let reading: Catalog.ReadingState

    var body: some View {
        Button { model.open(work, library: true) } label: {
            LibraryCover(work: work, reading: reading)
        }
            .buttonStyle(.plain)
            .modifier(WorkMenu(work: work, reading: reading))
            .accessibilityLabel("\(work.title), \(work.author), \(work.kind.name)")
            .accessibilityIdentifier("work." + work.id)
    }
}

/// Each work as a cover: its cover image where coverimages.sqlite3 has one (LibraryCoverImage, lane
/// library-covers), else drawn in its kind's colours (lane w1-library, newcomer audit S23): a spine of
/// the kind's line down the leading edge on the kind's ground; the author large at the top in the
/// kind's colour, the title clear under it in ink (a work with no author keeps its title at the top);
/// its kind and when along the bottom; how far he is; and under either, his status (Up next,
/// Reading, Notes). Bibles take the binding's accent and wash. Two dictionary reads for its colours,
/// nothing measured.
struct LibraryCover: View {
    @Environment(AppModel.self) private var model
    let work: Catalog.Work
    let reading: Catalog.ReadingState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let key = work.shownCoverImage {
                LibraryCoverImage(key: key, work: work, height: LibraryPage.touch ? 182 : 140, progress: placeFraction(work),
                                  label: AnyView(drawnCover))
            } else {
                // Joined through AnyView like the image's label (native/AGENTS.md › Layout), so the two
                // branches don't make a _ConditionalContent of the drawn cover's whole generic type.
                AnyView(drawnCover)
            }
            status
        }
        .contentShape(Rectangle())
    }

    /// The drawn label: a work with no cover image (lane library-covers), Mine and single sermons.
    private var drawnCover: some View {
        let line = work.kind.coverLine
        let ground = work.kind.coverGround
        let touch = LibraryPage.touch
        return HStack(spacing: 0) {
            Rectangle().fill(line).frame(width: 6)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    if !work.author.isEmpty {
                        Text(work.author).font(.reading(touch ? 17 : 15).weight(.semibold)).foregroundStyle(line)
                            .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                    }
                    Text(work.mainTitle).font(.reading(touch ? 16 : 14.5).weight(work.author.isEmpty ? .semibold : .regular))
                        .lineLimit(4).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                        .foregroundStyle(Theme.ink)
                    if let sub = work.subtitle {
                        Text(sub).font(.reading(touch ? 12.5 : 11)).foregroundStyle(Theme.muted)
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).padding(.top, 10)
                HStack {
                    Text(work.kind.label).tracking(0.6).foregroundStyle(line)
                    Spacer(minLength: 2)
                    Text(work.when).lineLimit(1).foregroundStyle(Theme.muted)
                }
                .font(.system(size: Device.isPhone ? 11 : 9, weight: .medium))
                .padding(.horizontal, 10).padding(.bottom, 7)
                if let place = placeFraction(work) {
                    ProgressLine(fraction: place)
                }
            }
        }
        .frame(height: touch ? 220 : 172)
        .background(ground)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 8, topTrailingRadius: 8))
        .overlay(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 8, topTrailingRadius: 8)
            .strokeBorder(Theme.ink.opacity(0.08)))
    }

    /// Up next, Reading or Finished, Notes and "your vault", under either kind of cover.
    @ViewBuilder private var status: some View {
        if !LibraryPage.off.contains("status") {
            HStack(spacing: 6) {
                if reading.isUpNext(work) {
                    Text("Up next").font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6).background(Theme.accentWash, in: Capsule())
                }
                if reading.isFinished(work) {
                    Text("Finished").font(.caption2).foregroundStyle(Theme.muted)
                } else if reading.isReading(work) {
                    Text("Reading").font(.caption2).foregroundStyle(ContentKind.reading.color)
                }
                if reading.hasNotes(work) {
                    Text("Notes").font(.caption2).foregroundStyle(ContentKind.note.color)
                        .padding(.horizontal, 6).background(ContentKind.note.wash, in: Capsule())
                }
                if work.alsoInVault || work.fromVault, work.kind != .mine { Text("your vault").font(.caption2).foregroundStyle(Theme.faint) }
                if work.addedByMe { Text("added by you").font(.caption2).foregroundStyle(Theme.faint) }
            }
            .frame(minHeight: 14)
        }
    }

    private func placeFraction(_ work: Catalog.Work) -> Double? {
        guard !LibraryPage.off.contains("progress"), let id = work.book, !reading.isFinished(work),
              let place = reading.places[id.resource],
              let info = model.shelf.info(id) else { return nil }
        return LibraryProgress.fraction(place, info)
    }
}

/// Start here (lane w1-library, newcomer audit S24): five free works for a new study above All works,
/// each under its slot caption (`Catalog.StartHere`), with No thanks to put it away (TipCard's word for
/// a shelf; `Catalog.StartHere.Tip`, and Help › Show Tips Again brings it back). On the iPhone and in a narrow tile
/// (`folded`, from the room offered) one row that scrolls sideways; elsewhere the covers' grid.
struct LibraryStartHere: View {
    let picks: [Catalog.StartHere.Pick]
    let reading: Catalog.ReadingState
    let folded: Bool
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Start here").font(.reading(14).weight(.semibold))
                    Text("A few good places to begin").font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 4)
                Button("No thanks", action: dismiss)
                    .buttonStyle(.bordered).controlSize(.small)
                    .help("Put Start here away")
                    .accessibilityIdentifier("library.startHere.noThanks")
            }
            if folded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(picks) { pick in slot(pick).frame(width: LibraryPage.touch ? 158 : 136) }
                    }
                    .padding(.vertical, 2)
                }
            } else {
                LazyVGrid(columns: LibraryCovers.columns, alignment: .leading, spacing: 12) {
                    ForEach(picks) { pick in slot(pick) }
                }
            }
            Divider().padding(.top, 2)
        }
        .padding(.bottom, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.startHere")
    }

    private func slot(_ pick: Catalog.StartHere.Pick) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(pick.slot.caption).font(.caption.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
                .minimumScaleFactor(0.85)
            LibraryCoverButton(work: pick.work, reading: reading)
        }
    }
}

/// A work's cover image (lane library-covers, CoverImages.swift): the image at its own shape, fitted inside
/// the cell's width and height and standing at its foot at the leading edge, the reading progress line along
/// its foot, and its title on two lines under it on every device (the iPad and iPhone have no hover, and a set
/// sharing one image, the MacArthur Study Bible's notes and charts, is told apart by it). Read and decoded on
/// a worker when the cover first shows; the kind's ground at a book's shape until then (lane w1-library). The
/// cover keeps no image of its own (a lazy grid keeps every cell's state it has made, so a shelf scrolled
/// through would hold them all): it reads `CoverImageCache` as it draws. When the file has no image for it
/// after all (a rebuild took it out), the drawn label comes back.
struct LibraryCoverImage: View {
    @Environment(AppModel.self) private var model
    let key: String
    let work: Catalog.Work
    let height: CGFloat
    let progress: Double?
    let label: AnyView
    /// Moves when a load finishes, to draw again with what the cache now holds.
    @State private var loaded = 0
    @State private var missing = false

    var body: some View {
        let _ = loaded
        if missing {
            label
        } else {
            VStack(alignment: .leading, spacing: 3) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                    if let image = CoverImageCache.cached(key) {
                        Image(platform: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .overlay(alignment: .bottom) { ProgressLine(fraction: progress) }
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.ink.opacity(0.12)))
                            .accessibilityHidden(true)
                    } else {
                        RoundedRectangle(cornerRadius: 3).fill(work.kind.coverGround)
                            .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .bottomLeading)
                .frame(height: height)
                // The whole title on two lines, always kept: a set's members differ at their titles' ends
                // ("MacArthur Study Bible articles", "…: Key Bible Doctrines"), and every cover in a row stays one height.
                Text(work.title).font(.reading(LibraryPage.touch ? 13 : 11.5).weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
            #if os(macOS)
            .help(work.author.isEmpty ? work.title : work.title + " · " + work.author)
            #endif
            // Runs each time the cover comes into view (a cell scrolled back to), and asks the file which image
            // the key shows now, so a picture changed by a rebuild is drawn, and one emptied from the cache comes back.
            .task(id: key) {
                let shown = CoverImageCache.cached(key)
                let image = await CoverImageCache.load(key, from: model.coverImages)
                if Task.isCancelled { return }
                if image == nil { missing = true } else if image !== shown { loaded &+= 1 }
            }
        }
    }
}

struct LibraryList: View {
    @Environment(AppModel.self) private var model
    let works: [Catalog.Work]
    let reading: Catalog.ReadingState
    /// Narrow (an iPhone, a narrow iPad window): the title over one line of the rest, no columns
    /// (Codex, 2026-10-18: the columns alone took 448 points).
    var compact = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(works) { work in
                Button { model.open(work, library: true) } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2).fill(work.kind.coverLine).frame(width: 8, height: 8)
                        if compact {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(work.title).font(.reading(14).weight(.semibold)).lineLimit(2)
                                Text([work.author, work.kind.name, work.when, status(work)].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(work.title).font(.reading(13.5).weight(.semibold)).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(work.title)
                            Text(work.author).font(.study(12)).foregroundStyle(Theme.muted).lineLimit(1)
                                .frame(width: 170, alignment: .leading)
                            Text(work.kind.name).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                                .frame(width: 130, alignment: .leading)
                            Text(work.when).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                                .frame(width: 84, alignment: .leading)
                            Text(status(work)).font(.caption).foregroundStyle(Theme.muted).frame(width: 64, alignment: .leading)
                        }
                    }
                    .padding(.vertical, LibraryPage.touch ? 11 : 5).padding(.horizontal, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modifier(WorkMenu(work: work, reading: reading))
                .accessibilityIdentifier("work." + work.id)
                Divider().opacity(0.5)
            }
        }
    }

    private func status(_ work: Catalog.Work) -> String {
        let state = reading.isFinished(work) ? "Finished" : (reading.isReading(work) ? "Reading" : "")
        return reading.isUpNext(work) ? (state.isEmpty ? "Up next" : "Up next · " + state) : state
    }
}

/// A work's menu on its cover or row (left out by the experiment's `menus`, LibraryPage.off).
private struct WorkMenu: ViewModifier {
    let work: Catalog.Work
    let reading: Catalog.ReadingState
    func body(content: Content) -> some View {
        if LibraryPage.off.contains("menus") { content } else { content.contextMenu { LibraryWorkMenu(work: work, reading: reading) } }
    }
}

/// A work's menu (right-click, or a long press on the iPad): every work has the same actions.
struct LibraryWorkMenu: View {
    @Environment(AppModel.self) private var model
    let work: Catalog.Work
    /// The page's reading state, passed in (never fetched again for each menu).
    let reading: Catalog.ReadingState

    var body: some View {
        if case .from(let source) = work.opens {
            LibrarySourceMenu(source: source)
        } else {
            workMenu
        }
    }

    @ViewBuilder private var workMenu: some View {
        Button("Open") { model.open(work, library: true) }
        // One sermon: its own tab, as a book's; Finished is the sermon's, never its source's (lane sermon-items).
        if let page = work.sermonPage {
            Button("Open in New Tab") { model.open(work, newTab: true, library: true) }
            Button("Open in a New Tile") { model.openSermonTab(page, placement: .newTile) }
            if reading.isFinished(work) {
                Button("Take Up Again") { model.finishSermon(page, finished: false) }
            } else {
                Button("Finished") { model.finishSermon(page) }
            }
        }
        switch work.opens {
        // A page, a work's About page, a scanned book or his own document: beside the Library, which
        // stays (lane Every tab).
        case .page, .about, .facsimile, .vault: if !Device.isPhone { Button("Open in New Tab") { model.open(work, newTab: true, library: true) } }
        default: EmptyView()
        }
        if let id = work.book {
            Button("Open in New Tab") { model.open(work, newTab: true, library: true) }
            Button("Open in a New Tile") { model.open(work, beside: true, library: true) }
            if !model.isFinished(id), model.readingPlace(id) != nil {
                Button("Finished") { model.finishReading(id) }
            }
        }
        // A book the person added, or their copy among a work's editions (lane own-books).
        if let uid = ([work.id] + work.aliases).first(where: { $0.hasPrefix("book:own-") }).map({ String($0.dropFirst(5)) }) {
            Divider()
            Button("Rename…") { model.renamingOwnBook = uid }
            Button(work.id.hasPrefix("book:own-") ? "Move to Trash" : "Move Your Copy to Trash") { model.trashOwnBook(uid) }
        }
        // Each copy of a work that exists twice (lane reshelving).
        if work.editions.count > 1 {
            Menu("Editions") {
                ForEach(work.editions) { e in Button(e.name) { model.open(work, edition: e) } }
            }
        }
        if work.kind != .mine {
            Divider()
            if reading.isUpNext(work) {
                Button("Remove from Up Next") { model.setUpNext(work, on: false) }
            } else {
                Button("Add to Up Next") { model.setUpNext(work, on: true) }
            }
            ForEach(work.authors, id: \.self) { a in
                Button("Works by \(a)") {
                    model.libraryFilter = Catalog.Filter(author: a)
                }
            }
        }
    }
}

/// Works in rows by kind (lane reshelving): one writer's (Keller's Books, then his Devotionals,
/// then his Sermons), or the works about a subject (Works About It), his own writing first; each
/// row as covers or a list, in the order given.
struct LibraryKindRows: View {
    @Environment(AppModel.self) private var model
    let works: [Catalog.Work]
    let reading: Catalog.ReadingState
    let list: Bool
    let compact: Bool
    var mineFirst = false

    private var kinds: [Catalog.Kind] { Catalog.kindOrder(mineFirst: mineFirst) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(kinds) { kind in
                let all = works.filter { $0.kind == kind }
                // An author's or a subject's sermons: six, and All (lane sermon-items).
                let these = kind == .sermons ? Array(all.prefix(6)) : all
                if !these.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(kind.name.uppercased()).font(.caption2.weight(.semibold)).tracking(0.5).foregroundStyle(Theme.muted)
                            Text("\(all.count)").font(.caption2).foregroundStyle(Theme.faint)
                            if all.count > these.count {
                                Spacer()
                                Button("All \(all.count.formatted())") { model.libraryFilter.kind = .sermons }
                                    .buttonStyle(.borderless).font(.caption)
                                    .accessibilityIdentifier("library.authorKind.sermons.all")
                            }
                        }
                        Divider()
                        if list { LibraryList(works: these, reading: reading, compact: compact) } else { LibraryCovers(works: these, reading: reading) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("library.authorKind." + kind.rawValue)
                }
            }
        }
    }
}

/// The Sermons kind with nothing narrowing it (lane sermon-items): each source's heading with its
/// count and six of its sermons (the ones he's reading or wrote in first), All to see the rest, a
/// menu that continues where he is in it; then the printed sermon books, still books.
struct LibrarySermonShelf: View {
    @Environment(AppModel.self) private var model
    let works: [Catalog.Work]
    let reading: Catalog.ReadingState
    let list: Bool
    let compact: Bool

    var body: some View {
        let sermons = works.filter { $0.sermonPage != nil }
        let books = works.filter { $0.sermonPage == nil }
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Catalog.sermonSources(sermons)) { source in
                let these = Self.firstSix(sermons.filter { $0.from == source.name }, reading: reading)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(source.name.uppercased()).font(.caption2.weight(.semibold)).tracking(0.5).foregroundStyle(Theme.muted)
                        if !source.preacher.isEmpty { Text(source.preacher).font(.caption2).foregroundStyle(Theme.faint) }
                        Text(source.count.formatted()).font(.caption2).foregroundStyle(Theme.faint)
                        Spacer()
                        Menu { LibrarySourceMenu(source: source.name) } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.button).buttonStyle(.borderless).fixedSize()
                            .accessibilityLabel("\(source.name): more")
                        if source.count > these.count {
                            Button("All \(source.count.formatted())") { model.libraryFilter.from = source.name }
                                .buttonStyle(.borderless).font(.caption)
                                .accessibilityIdentifier("library.sermons.all." + source.name)
                        }
                    }
                    Divider()
                    if list { LibraryList(works: these, reading: reading, compact: compact) } else { LibraryCovers(works: these, reading: reading) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.sermons." + source.name)
            }
            if !books.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("SERMON BOOKS").font(.caption2.weight(.semibold)).tracking(0.5).foregroundStyle(Theme.muted)
                        Text("\(books.count)").font(.caption2).foregroundStyle(Theme.faint)
                    }
                    Divider()
                    if list { LibraryList(works: books, reading: reading, compact: compact) } else { LibraryCovers(works: books, reading: reading) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.sermons.books")
            }
        }
    }

    /// The six a source's heading shows: the one he's reading, then those he has written in, then the
    /// rest in the source's order (his vault's newest first, Spurgeon's by number).
    static func firstSix(_ works: [Catalog.Work], reading: Catalog.ReadingState) -> [Catalog.Work] {
        let rank: (Catalog.Work) -> Int = { reading.isReading($0) ? 0 : reading.hasNotes($0) ? 1 : 2 }
        return Array(works.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.prefix(6).map(\.element))
    }
}

/// A sermon source's menu (its heading, its card): what its one row in the Library carried before
/// each sermon was its own (lane sermon-items): Continue where he is in it, and an older Up next or
/// Finished on the whole source taken off.
struct LibrarySourceMenu: View {
    @Environment(AppModel.self) private var model
    let source: String

    var body: some View {
        let book = model.sermonSourceBook(source)
        Button("Show Its Sermons") { model.libraryFilter = Catalog.Filter(kind: .sermons, from: source) }
        if let book, model.readingPlace(book) != nil {
            Button("Continue Where You Left Off") { model.openBook(book) }
        }
        if let book, model.actions.isOnUpNext([book.resource]) {
            Button("Remove from Up Next") { model.removeSourceFromUpNext(book) }
        }
        if let book, model.isFinished(book) {
            Button("Take Up Again") { model.reopenIfFinished(book) }
        }
    }
}

// MARK: A work read elsewhere

/// A library source with no page of its own to read through: a dictionary's articles or an index's
/// topics to pick from, else where it shows (Context, Today, a word's card).
struct LibraryWorkPage: View {
    @Environment(AppModel.self) private var model
    let source: String
    @State private var text = ""
    /// The entries the field's words find, looked for after a pause on a worker (lane
    /// reader-fixes): the last answer stays until a newer one is ready.
    @State private var entries: (text: String, list: [(id: Int, title: String)])?
    /// The work, read once when the page shows, not at every keystroke in its field.
    @State private var work: (loaded: Bool, source: OpenLibrary.Source?) = (false, nil)

    var body: some View {
        let found = work.source
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let found {
                    Text(found.name).font(.reading(24).weight(.semibold))
                    if !found.short.isEmpty, found.short != found.name { Text(found.short).font(.study(13)).foregroundStyle(Theme.muted) }
                    switch found.kind {
                    case "dictionary", "topics":
                        TextField(found.kind == "topics" ? "Find a topic" : "Find an article", text: $text)
                            .textFieldStyle(.roundedBorder)
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(entries?.list ?? [], id: \.id) { entry in
                                PushLink(value: found.kind == "topics" ? OpenLibrary.Page.topic(entry.id) : OpenLibrary.Page.article(entry.id)) {
                                    Text(entry.title).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, LibraryPage.touch ? 10 : 4).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Divider().opacity(0.4)
                            }
                        }
                    default:
                        Text(shownWhere(found.kind)).font(.callout).foregroundStyle(Theme.ink)
                        if found.kind == "devotional" || found.kind == "calendar" {
                            Button("Open Today") { model.showToday() }
                        }
                    }
                    if !found.licence.isEmpty { Text(found.licence).font(.caption2).foregroundStyle(Theme.muted).padding(.top, 8) }
                } else if work.loaded {
                    Text("This work isn’t on this device yet.").foregroundStyle(Theme.muted)
                }
            }
            .padding(18)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.page)
        .navigationTitle(found?.name ?? "Library")
        .task { if !work.loaded { work = (true, model.openLibrary.allSources().first { $0.id == source }) } }
        .task(id: "\(text)|\(work.loaded)") {
            guard let kind = found?.kind, kind == "dictionary" || kind == "topics", entries?.text != text else { return }
            let (library, source, words) = (model.openLibrary, source, text)
            await LatestSearch.run(after: entries == nil ? .zero : .milliseconds(200), {
                await library.entriesLater(source: source, kind: kind, matching: words)
            }) { phase in
                if case .found(let list) = phase { entries = (words, list) }
            }
        }
    }

    private func shownWhere(_ kind: String) -> String {
        switch kind {
        case "lexicon": "Opens from a word: tap a Greek or Hebrew word on the page, or choose Word Study on selected words."
        case "senses", "parallels", "fathers": "Shown verse by verse: select verses, and it’s in the study column’s Context tab."
        case "devotional", "calendar": "Today’s reading from it is on Today."
        case "translation", "septuagint": "Read it in Compare, beside your \(StudyBible.id)."
        default: "Shown where it applies as you read."
        }
    }
}

#if os(iOS)
/// PhoneRoot's offer line on the iPhone; nothing on the iPad, whose reader shows it above the tabs.
private struct OffersAboveOnPhone: ViewModifier {
    func body(content: Content) -> some View {
        if Device.isPhone { content.modifier(OffersAbove()) } else { content }
    }
}
#endif

/// Rename…'s sheet item (lane own-books).
struct OwnBookRename: Identifiable {
    var uid: String
    var id: String { uid }
}
