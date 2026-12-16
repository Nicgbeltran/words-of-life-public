import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Books in the reader, as Logos opens them (Reading.swift, BookSession.swift): tabs for the
/// books open beside NASB95; a book read on its own or with the Bible beside it (below it where
/// there isn't room); a book in the column beside the Bible; and the shelf to choose one from.

// The reader's column on the iPad and the Mac (ReadingPane: one strip, a book with the Bible forced
// beside it) is retired: every tab is in one of the window's tiles (TilesView.swift, decision 118).

#if os(iOS)
/// The iPhone's Reader tab (PhoneRoot, amending decision 117): one page at a time under its organized
/// swipeable tab strip, with horizontal left/right paging between open reading tabs (Bibles,
/// commentaries, books, sermons) and a book with the Bible below it while The Bible Below the Book is on.
struct ReadingPane: View {
    @Environment(AppModel.self) private var model
    @State private var room = CGSize(width: 400, height: 800)
    @AppStorage("bookPaged") private var bookPaged = false

    private var orderedTabs: [ReaderTab] {
        let found = PhoneReaderTabs.tabs(model)
        return found.isEmpty ? [.bible] : found
    }

    private var activeTab: ReaderTab {
        let tabs = orderedTabs
        if tabs.contains(model.readingFrontTab) { return model.readingFrontTab }
        return tabs.first ?? .bible
    }

    /// Horizontal paging is active whenever more than one reading tab is open and neither The Pen
    /// nor paged book mode needs horizontal swipes.
    private var pagingEnabled: Bool {
        orderedTabs.count > 1 && !model.showingLibrary && !model.scriptureInk.active && !bookPaged
    }

    var body: some View {
        let tabs = orderedTabs
        let front = activeTab
        let activeIndex = tabs.firstIndex(of: front) ?? 0
        VStack(spacing: 0) {
            // The iPhone's organized strip, while more than one reading tab is open.
            if tabs.count > 1 { PhoneReaderTabs() }
            if model.showingLibrary {
                LibraryTabView()
            } else if pagingEnabled {
                TabView(selection: Binding(
                    get: { front.id },
                    set: { id in
                        if let target = tabs.first(where: { $0.id == id }), target != model.readingFrontTab {
                            model.select(target)
                        }
                    }
                )) {
                    ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                        Group {
                            if PhoneTabsLayout.shouldRenderPage(at: index, active: activeIndex) {
                                tabContent(tab, isFront: tab == front)
                            } else {
                                Color.clear
                            }
                        }
                        .tag(tab.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .accessibilityIdentifier("phone.reader.pager")
            } else {
                tabContent(front, isFront: true)
            }
        }
        // The room it's given, never what the book and the Bible below it ask for.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
    }

    @ViewBuilder
    private func tabContent(_ tab: ReaderTab, isFront: Bool) -> some View {
        switch tab {
        case .bible, .bibleTab:
            if isFront {
                ReaderView()
            } else {
                // Lightweight neighbor peek while swiping between two Bible translations; the moment
                // the swipe lands, `model.select(tab)` switches the live ReaderView to this Bible.
                VStack(spacing: 10) {
                    Image(systemName: "book.pages")
                        .font(.title2)
                        .foregroundStyle(Theme.accent)
                    Text(model.title(of: tab))
                        .font(Theme.display(20))
                        .foregroundStyle(Theme.ink)
                    Text("\(model.location.book) \(model.location.chapter)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.page)
            }
        case .book(let id):
            bookOrFallback(tabID: id.resource)
        case .sermon(let page):
            bookOrFallback(tabID: SermonItems.id(page))
        default:
            ReaderView()
        }
    }

    @ViewBuilder
    private func bookOrFallback(tabID: String) -> some View {
        if let session = model.session(tab: tabID) {
            VStack(spacing: 0) {
                BookReader(session: session)
                if model.bibleBeside {
                    Divider()
                    ReaderView(embedded: true)
                        .frame(height: ReaderLayout.belowHeight(share: 0.42, readerHeight: room.height))
                }
            }
        } else {
            ReaderView()
        }
    }
}
#endif

/// One book to read: where you are in it, its words (select them for a note or a highlight;
/// a reference goes to the Bible, or peeks at it), the pages before and after, its contents,
/// and whether it's linked to the Bible. `beside`: in the column beside the Bible.
struct BookReader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    /// References' previews and new windows (PassageLinks.swift), as everywhere.
    @Environment(\.passageLinks) private var links
    /// Behind another tab in its tile (kept built), it neither keeps its place nor leads the Bible.
    @Environment(\.tileFront) private var tileFront
    /// A link out of a book's words (lane listen-links) opens in the browser.
    @Environment(\.openURL) private var openURL
    let session: BookSession
    var beside = false
    var closeColumn: (() -> Void)? = nil
    /// The contents: a popover beside the Bible's column; in the reader a drawer at the text's
    /// left where there's room for both, opened by its button (never an edge swipe), kept open on this
    /// device (decision 115); else a sheet (`contentsSheet`).
    @State private var contentsPopover = false
    @State private var hiddenLayout = KeptWhileHidden<(key: String, layout: ChapterLayout)?>()
    @AppStorage("bookContentsOpen") private var contentsOpen = false
    /// The contents as a sheet over the page, half then full height, as a scanned book's are at compact
    /// width: on the iPhone, and wherever the drawer would lie over the text (a narrow tile; the tour
    /// saw the iPhone's do nothing, lane BOOK, W1-06). Never kept open from book to book.
    @State private var contentsSheet = false
    private var contentsAsSheet: Bool { Device.isPhone || drawerOver }
    @State private var bookWidth: CGFloat = 900
    @State private var searching = false
    /// Page by page rather than scrolling (this device's choice, as the text size is).
    @AppStorage("bookPaged") private var paged = false
    /// Lock to the Text (lane side-margins); Paged view holds the page still sideways too (its swipes turn pages).
    @AppStorage(MarginLane.lockKey, store: AppModel.viewDefaults) private var lockedToText = false
    /// Reader options' "Apple Pencil writes on the page": the iPad's Pencil writes on a book's page
    /// any time, as on the Bible (lane Pen on books).
    @AppStorage(ScriptureInks.pencilKey, store: AppModel.viewDefaults) private var pencilWrites = true
    /// Reader options › Writing margin, the Bible's setting: the margin beside the book's text where it
    /// fits (lane Pen on books).
    @AppStorage(MarginLane.key, store: AppModel.viewDefaults) private var writingMargin = MarginLane.note.rawValue

    /// What the page has room for beside the book's text: the writing margin where the text keeps its
    /// least beside it, as on the Bible (PageRoom); none beside the text (the iPhone's column) or on
    /// the iPhone.
    private var pagePlan: PageRoom.Plan {
        let width = !beside && contentsOpen && session.pinned == nil && !drawerOver ? bookWidth - 271 : bookWidth
        return PageRoom.plan(pageWidth: width, side: ReaderView.side, measure: beside ? nil : ReadingLook.shared.style.measure(for: model.bookFontSize),
                             map: .off, glosses: false, lane: beside || Device.isPhone ? .off : MarginLane.chosen(writingMargin),
                             narrow: ReadingStyle.Measure.narrow.ems.map { ($0 * model.bookFontSize).rounded() })
    }

    /// The drawer sits beside the text where there's room for both; else the contents is a sheet.
    private var drawerOver: Bool { bookWidth < 720 }

    var body: some View {
        VStack(spacing: 0) {
            if beside { compactHeader } else { header }
            Divider()
            missingLine
            if !beside, contentsOpen, !contentsAsSheet, session.pinned == nil {
                HStack(spacing: 0) {
                    drawer
                    Divider()
                    reading
                }
            } else {
                reading
            }
        }
        // The book's page is the Bible's: white or the dark page (decision 62).
        .background(ReadingPalette.of(scheme).color(ReadingPalette.of(scheme).page))
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bookWidth = $0 }
        .onChange(of: tileFront, initial: true) { _, now in if now { session.ensureLoaded() } }
        .sheet(isPresented: $contentsSheet) {
            BookContents(session: session) { contentsSheet = false }
                .presentationDetents([.medium, .large])
                .accessibilityIdentifier("book.contents")
        }
    }

    /// A following commentary while the Bible is in a book it has nothing on: says so, and offers
    /// its series' work that has it (lane BOOK, W1-61); the tab's work never changes by itself.
    @ViewBuilder private var missingLine: some View {
        if let line = model.missingHere(session), let passage = session.missing {
            HStack(spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(Theme.muted)
                Text(line).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                Spacer(minLength: 6)
                if let partner = model.seriesPartner(session) {
                    Button("Read \(model.shelf.info(Reading.BookID(kind: .commentary, id: partner))?.author ?? partner) on \(passage.book)") {
                        model.switchCommentary(session, to: partner, at: passage)
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 5)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("book.missingHere")
            Divider()
        }
    }

    private var drawer: some View {
        BookContents(session: session, drawer: true) {}
            .frame(width: 270)
            .background(Theme.sheet)
            .accessibilityIdentifier("book.contents")
    }

    private var reading: some View {
        @Bindable var session = session
        return VStack(spacing: 0) {
            if let page = session.page {
                RemovedLeaves(resource: page.id.book.resource, book: page.id.key, chapter: page.id.number)
                // The Pen's bar above the page while it's on (lane Pen on books): the window's one
                // Pen, its marks and Undo this page's. Not beside the text (the iPhone's column below
                // the Bible): the Bible's bar serves it.
                if model.scriptureInk.active, !beside, !page.paragraphs.isEmpty {
                    ScriptureInkBar(marks: model.inkOnPage(page).count, page: page.id.id, glosses: false)
                }
                if page.paragraphs.isEmpty {
                    parts(page)
                } else if let laid = hiddenLayout.value(front: tileFront, key: "\(session.id)|\(page.id.id)|\(model.bookFontSize)|\(scheme == .dark)|\(pagePlan)", make: {
                    model.layout(session, dark: scheme == .dark, plan: pagePlan)
                }) {
                    let plan = pagePlan
                    ChapterTextView(layout: laid.layout, key: laid.key,
                                    reveal: session.selection.flatMap { laid.layout.range(of: $0) }, revealToken: session.revealToken,
                                    deselectToken: session.deselectToken,
                                    scrollTo: session.scrollParagraph.flatMap { laid.layout.range(paragraph: $0) },
                                    scrollToken: session.scrollToken,
                                    onVisible: { first, last in
                                        if tileFront { model.bookRead(session, paragraph: first) }
                                        // Read aloud's following judges by the paragraphs on screen (lane read-aloud).
                                        if tileFront { model.spokenPageScreen = (session.pageID, first...max(first, last)) }
                                    },
                                    keysRest: !tileFront || model.drawing != nil || model.wordStudyPopup != nil,
                                    isFront: tileFront,
                                    onSelect: { s in
                                        session.selection = s
                                        if s != nil { model.surface = session } else if model.surface === session { model.surface = nil }
                                        // Selecting words in a book makes its tile the active one.
                                        if s != nil, let tile = model.tiles.tile(holding: session.tabID) { model.tiles.activate(tile.id) }
                                    },
                                    onTarget: { target(page, $0) },
                                    onKey: { key in
                                        model.surface = session
                                        if key == "h", session.selection != nil { model.repeatLastStyle() }
                                        if key == "undo" { model.undoHighlight() }
                                    },
                                    onCopy: {
                                        model.surface = session
                                        return model.copySelection()
                                    },
                                    undoesHighlights: model.drawing == nil && model.canUndoHighlight,
                                    onDrag: { session.quote(for: $0).map { CopiedText(plain: $0) } },
                                    // Make Room in the words' menu, as on the Bible (lane Pen on books).
                                    wordMenu: { [model, session] in model.roomMenu(session, for: $0) },
                                    paged: paged, turnToken: session.turnToken, turnDirection: session.turnDirection,
                                    onPage: { session.showing(page: $0, of: $1) },
                                    onPageEnd: { direction in
                                        // Past the last page, the next part; before the first, the previous one.
                                        // A sermon's tab stops at its sermon's ends (lane sermon-items).
                                        guard session.pinned == nil else { return }
                                        if direction > 0, let next = page.next { session.go(to: next) }
                                        if direction < 0, let previous = page.previous {
                                            // Back into the part before, at its end.
                                            session.go(to: previous)
                                            session.go(to: previous, paragraph: max(1, session.page?.paragraphs.count ?? 1))
                                        }
                                    },
                                    // The Bible's Pen on the book's words (lane Pen on books); a stroke is
                                    // kept on the page this handler was made for, whatever shows by then.
                                    ink: model.inkOnBook(session, dark: scheme == .dark, pencil: pencilWrites),
                                    onInk: { [drawnOn = model.inkPlace(session)] in model.ink($0, drawnOn: drawnOn) },
                                    onKeepInk: { [drawnOn = model.inkPlace(session)] in model.keepInk($0, drawnOn: drawnOn) },
                                    measure: beside ? nil : plan.lane == .note ? plan.measure : ReadingLook.shared.style.measure(for: model.bookFontSize),
                                    tint: ReadingPalette.of(scheme).platform(ReadingPalette.of(scheme).accent),
                                    // The writing margin beside the book's text, and the margin and rooms'
                                    // writing (lane Pen on books).
                                    margin: PageLaneMargin.margin(nil, plan: plan, locked: lockedToText || paged),
                                    writing: model.bookWritingSpec(session, plan: plan, dark: scheme == .dark),
                                    passagePreview: links.preview,
                                    onPassageWindow: links.newWindow.map { open in { open(PassageLinks.Target(passage: $0, version: nil)) } },
                                    clickPreviews: !model.bibleShowing)
                    .id(session.id)
                }
                if session.selection != nil, model.surface === session {
                    SelectionBar(book: true)
                } else {
                    footer(page)
                }
            } else {
                VStack(spacing: 8) {
                    Text("This page isn’t on this device.").foregroundStyle(.secondary)
                    Button("Go to the beginning") { if let first = model.shelf.firstPage(session.book) { session.go(to: first) } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Read the page again when this shows: a tab made while its file was being rebuilt
                // (or read from the replaced file, SQLiteReader) finds it now.
                .onAppear { session.reload() }
            }
        }
        // The book's page is the Bible's: white or the dark page (decision 62).
        .background(ReadingPalette.of(scheme).color(ReadingPalette.of(scheme).page))
        .popover(item: $session.peeking) { peek in PassagePeek(passage: peek.passage) }
        .sheet(item: Binding(get: { session.notesAt.map { VerseNumber(verse: $0) } }, set: { session.notesAt = $0?.verse })) { n in
            BookNotesSheet(session: session, paragraph: n.verse)
        }
    }

    private func target(_ page: Reading.Page, _ target: ChapterLayout.Target) {
        switch target {
        case .passage(let ref):
            // The Bible beside goes there (a linked Logos panel); with the book alone, its preview's
            // Open (a click previews first, ChapterTextView's clickPreviews) brings the Bible, Back returning.
            if model.bibleShowing { model.openReference(ref, from: session) } else { model.show(ref) }
        case .notes(let n):
            let here = model.notes(onPage: page, paragraph: n)
            if here.count == 1 { model.open(here[0].note) } else { session.notesAt = n }
        case .web(let url):
            model.openWebLink(url) { openURL($0) }
        default: break
        }
    }

    // MARK: Header

    /// One row (decision 115: the page keeps its room): Back, the work (a commentary's name is the
    /// menu of every commentary on this verse), the page's title and where it sits, the tools.
    private var header: some View {
        HStack(spacing: 10) {
            if !session.back.isEmpty {
                Button { session.goBack() } label: { Image(systemName: "chevron.backward") }
                    .help("Back to the page before")
                    .accessibilityLabel("Back")
            }
            if session.book.kind == .commentary {
                CommentaryMenu(session: session)
            } else {
                Text(byline).font(.caption).foregroundStyle(Theme.accent).lineLimit(1)
                    .help(byline)
            }
            if let page = session.page {
                Text(session.pinned.map(model.sermonTitle) ?? page.title).font(.reading(17).weight(.semibold)).lineLimit(1).layoutPriority(1)
                    .help(([page.title] + page.path).joined(separator: " · "))
                if !page.path.isEmpty {
                    Text(page.path.joined(separator: " › ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            // The iPhone keeps its link in ⋯: a mark says how it follows (lane BOOK, the integrator).
            if Device.isPhone, session.linked {
                Image(systemName: session.follow.symbol).font(.caption).foregroundStyle(Theme.accent)
                    .accessibilityLabel(session.follow.name)
            }
            tools
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: session.book.kind.icon).foregroundStyle(Theme.accent)
                // A commentary by its short name (JFB, Henry), a book by its title.
                Text(session.info.map { $0.kind == .commentary && !$0.author.isEmpty ? $0.author : $0.title } ?? session.page?.bookTitle ?? "")
                    .font(.callout.weight(.semibold)).lineLimit(1).layoutPriority(1)
                    .help(session.info?.title ?? "")
                Spacer(minLength: 4)
                tools
                if let closeColumn {
                    Button(action: closeColumn) { Image(systemName: "xmark.circle") }
                        .help("Close this column")
                        .accessibilityLabel("Close this column")
                }
            }
            .buttonStyle(.borderless)
            if let page = session.page {
                HStack(spacing: 6) {
                    if !session.back.isEmpty {
                        Button { session.goBack() } label: { Image(systemName: "chevron.backward") }.buttonStyle(.borderless)
                    }
                    Text(session.pinned.map(model.sermonTitle) ?? page.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var byline: String {
        guard let info = session.info else { return session.page?.bookTitle ?? "" }
        // A book outside the 66 names its text in its title ("Tobit · Douay").
        return [.commentary, .otherBook].contains(info.kind) ? info.title : info.title + (info.author.isEmpty ? "" : " · " + info.author)
    }

    /// Link, contents, the text's size, the Bible beside it, and where it's open.
    @ViewBuilder private var tools: some View {
        if Device.isPhone { AnyView(phoneTools) } else { AnyView(wideTools) }
    }

    /// The iPhone: Contents and one menu, each the 44 points a finger needs (five 20-point icons
    /// were too small to hit; docs/lanes/iphone-shell.md). Clippings is in Browse and the reader's ⋯.
    private var phoneTools: some View {
        @Bindable var model = model
        @Bindable var session = session
        return HStack(spacing: 0) {
            // A sermon's tab is that sermon alone: no contents, search or link to the Bible (lane sermon-items).
            if session.pinned == nil {
                Button {
                    if beside { contentsPopover.toggle() } else { contentsSheet = true }
                } label: {
                    Image(systemName: "list.bullet")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Contents")
                .accessibilityIdentifier("book.contentsButton")
                .popover(isPresented: $contentsPopover) { BookContents(session: session) { contentsPopover = false } }
            }
            Menu {
                Button { model.setInking(!model.scriptureInk.active) } label: {
                    Label(model.scriptureInk.active ? "Done with the Pen" : "Pen", systemImage: "pencil.tip.crop.circle")
                }
                .accessibilityIdentifier("book.inkOnText")
                listenItem
                if session.pinned == nil {
                    Button { searching = true } label: { Label("Search This Book", systemImage: "magnifyingglass") }
                }
                if session.book.kind != .otherBook, session.pinned == nil { followChoices }
                Section("Text · \(Int(model.bookFontSize)) point") {
                    bookSizes(larger: "Larger Text", smaller: "Smaller Text", usual: "Usual Size")
                    Toggle("Paged View", isOn: $paged)
                    // The margins either side stay with the text (lane side-margins); Paged view already does.
                    if !beside, MarginLane.chosen(writingMargin) != .off {
                        Toggle("Lock to the Text", isOn: $lockedToText).disabled(paged)
                            .accessibilityIdentifier("book.lockToText")
                    }
                }
                Section("Typeface · Bible and Books") { typefaces }
                Section {
                    if beside {
                        Button("Read in the Reader") {
                            closeColumn?()
                            model.openBook(session.book, page: session.pageID, paragraph: session.topParagraph)
                        }
                    } else {
                        Toggle("The Bible Below the Book", isOn: $model.bibleBeside)
                    }
                    // The iPhone's too (branch review: it has no View menu, and its chapter menu's row is the Bible's).
                    Button("Earlier Versions…") { model.openPageVersions(book: session) }
                        .disabled(session.page == nil)
                        .accessibilityIdentifier("book.pageVersions")
                    Button("Your Notes in This Book") {
                        model.showingAll = false
                        model.showNotes()
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 20))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .accessibilityLabel("Book options")
            .popover(isPresented: $searching) { BookSearch(session: session) { searching = false } }
        }
        .foregroundStyle(Theme.accent)
    }

    /// The book's text sizes along the Bible's ladder, down to 8 points (lane Smaller type; the
    /// floor was 13). The labels follow each menu's own capitals.
    @ViewBuilder private func bookSizes(larger: String, smaller: String, usual: String) -> some View {
        Button(larger) { model.bookFontSize = ReaderType.larger(model.bookFontSize) }
            .disabled(model.bookFontSize >= ReaderType.largest)
            .accessibilityIdentifier("book.largerText")
        Button(smaller) { model.bookFontSize = ReaderType.smaller(model.bookFontSize) }
            .disabled(model.bookFontSize <= ReaderType.smallest)
            .accessibilityIdentifier("book.smallerText")
        Button(usual) { model.bookFontSize = ReaderType.bookUsual }
            .accessibilityIdentifier("book.usualText")
    }

    /// The typeface the Bible and books share (Reader options' Typeface), one click from a book's
    /// Aa ("make it easy to change fonts too", 2026-11-05).
    private var typefaces: some View {
        Picker("Typeface", selection: Binding(get: { ReadingLook.shared.style.face }, set: { ReadingLook.shared.style.face = $0 })) {
            ForEach(ReadingStyle.Face.allCases) { Text($0.name).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    /// The book's three ways to follow the Bible, the one it has checked (its tools' menu and the
    /// iPhone's ⋯; the tab's menu has the same, BookTabs.swift).
    private var followChoices: some View {
        Picker("Link to the Bible", selection: Binding(get: { session.follow }, set: { model.setFollow(session, $0) })) {
            ForEach(BookFollow.allCases) { Label($0.name, systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.inline)
    }

    /// Listen (lane read-aloud): this page read aloud from the paragraph at its top, at once; Close
    /// the Player while it's this page being read. In the book's options menu, so a slim tile's head
    /// gains no control.
    @ViewBuilder private var listenItem: some View {
        if AudioPlayer.shared.canReadAloud {
            let reading = model.listening && AudioPlayer.shared.isReading(.page(session.pageID))
            Button { model.toggleBookListening(session) } label: {
                Label(reading ? "Close the Player" : "Listen", systemImage: reading ? "headphones.circle.fill" : "headphones")
            }
            .accessibilityIdentifier("book.listen")
        }
    }

    private var wideTools: some View {
        @Bindable var model = model
        @Bindable var session = session
        return HStack(spacing: 12) {
            ClippingsShelfButton().labelStyle(.iconOnly)
            // How it follows the Bible: three settings in one menu (lane BOOK, W1-72).
            if session.book.kind != .otherBook, session.pinned == nil {
                Menu { followChoices } label: { Image(systemName: session.follow.symbol) }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .foregroundStyle(session.linked ? Theme.accent : .secondary)
                    .help(session.follow.help)
                    .accessibilityLabel("Link to the Bible")
                    .accessibilityValue(session.follow.name)
            }
            if session.pinned == nil {
                Button { searching.toggle() } label: { Image(systemName: "magnifyingglass") }
                    .help("Search this book")
                    .accessibilityLabel("Search this book")
                    .popover(isPresented: $searching) { BookSearch(session: session) { searching = false } }
                Button {
                    if beside { contentsPopover.toggle() } else if contentsAsSheet { contentsSheet = true } else { contentsOpen.toggle() }
                } label: { Image(systemName: contentsOpen && !beside && !contentsAsSheet ? "list.bullet.rectangle.fill" : "list.bullet") }
                    .help("Contents")
                    .accessibilityLabel("Contents")
                    .accessibilityIdentifier("book.contentsButton")
                    .popover(isPresented: $contentsPopover) { BookContents(session: session) { contentsPopover = false } }
            }
            // The Pen (lane Pen on books): the Bible's own, the window's one, before the text's size
            // as the Bible's is before its Aa; the compact head beside the text has none.
            if !beside { PenButton(id: "book.inkOnText") }
            Menu {
                listenItem
                Section("Text · \(Int(model.bookFontSize)) point") {
                    bookSizes(larger: "Larger text", smaller: "Smaller text", usual: "Usual size")
                }
                Section("Typeface · Bible and books") { typefaces }
                Divider()
                Toggle("Paged view", isOn: $paged)
                if !beside, MarginLane.chosen(writingMargin) != .off {
                    Toggle("Lock to the Text", isOn: $lockedToText).disabled(paged)
                        .accessibilityIdentifier("book.lockToText")
                }
                Divider()
                if beside {
                    Button("Read in the reader") {
                        closeColumn?()
                        model.openBook(session.book, page: session.pageID, paragraph: session.topParagraph)
                    }
                } else {
                    // The Bible beside a book is a tile now (decision 118): this book in its own tile
                    // to the Bible's right.
                    Button("Open in a New Tile") {
                        if let pinned = session.pinned { model.openSermonTab(pinned, placement: .beside) }
                        else { model.openBook(session.book, page: session.pageID, paragraph: session.topParagraph, placement: .beside) }
                    }
                }
                Divider()
                // This page's margins, rooms and leaves with an earlier version (lane margin-writing):
                // wherever this menu shows, the column beside the Bible and a sermon's tab too.
                // A book's page has no dates: live whatever the Bible's page is showing, as its corner was.
                Button("Earlier Versions…") { model.openPageVersions(book: session) }
                    .disabled(session.page == nil)
                    .accessibilityIdentifier("book.pageVersions")
                Button("Your notes in this book") {
                    model.showingAll = false
                    model.showNotes()
                }
            } label: { Image(systemName: "textformat.size") }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Text size, typeface, the Paged view, where it’s open")
            .accessibilityLabel("Book options")
        }
    }

    // MARK: Pages

    private func footer(_ page: Reading.Page) -> some View {
        HStack {
            if paged {
                // Page by page: ← and → (and space) turn too, or a swipe on iPhone and iPad.
                Button { session.turn(-1) } label: { Image(systemName: "chevron.left.circle") }
                    .help("The page before (←)")
                    .accessibilityLabel("Previous page")
                Text(session.pageCount > 0 ? "\(session.pageShown) of \(session.pageCount)" : "")
                    .monospacedDigit().foregroundStyle(.secondary)
                Button { session.turn(1) } label: { Image(systemName: "chevron.right.circle") }
                    .help("The next page (→, space)")
                    .accessibilityLabel("Next page")
                Divider().frame(height: 14)
            }
            if session.pinned == nil, let previous = page.previous {
                Button { session.go(to: previous) } label: {
                    Label(model.shelf.pageTitle(previous) ?? "Previous", systemImage: "chevron.left").lineLimit(1)
                }
                .help("The page before")
            }
            Spacer(minLength: 12)
            if session.pinned == nil, let next = page.next {
                Button { session.go(to: next) } label: {
                    HStack(spacing: 4) { Text(model.shelf.pageTitle(next) ?? "Next").lineLimit(1); Image(systemName: "chevron.right") }
                }
                .help("The next page")
            }
        }
        .font(.caption)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16).padding(.vertical, 7)
        .background(.bar)
    }

    /// A part with no words of its own: what's in it.
    private func parts(_ page: Reading.Page) -> some View {
        List {
            Section(page.parts.isEmpty ? "Nothing to read here" : "In this part") {
                ForEach(page.parts) { row in
                    if let id = row.page {
                        Button { session.go(to: id, jump: true) } label: {
                            HStack {
                                Text(row.title).multilineTextAlignment(.leading)
                                Spacer()
                                if row.children > 0 { Text("\(row.children)").font(.caption2).foregroundStyle(.secondary) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text(page.credit).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// A book's contents, a level at a time; the page you're on is marked.
struct BookContents: View {
    @Environment(AppModel.self) private var model
    let session: BookSession
    /// The reader's drawer (no popover's size of its own).
    var drawer = false
    let done: () -> Void
    @State private var open: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(drawer ? "Contents" : session.info?.title ?? "Contents").font(drawer ? .caption.weight(.semibold) : .headline)
                .foregroundStyle(drawer ? Theme.muted : Theme.ink)
                .padding([.horizontal, .top], drawer ? 12 : 14).padding(.bottom, 6)
            if drawer {
                List {
                    about
                    rows(under: nil, depth: 0)
                }
                .scrollContentBackground(.hidden)
            } else {
                List {
                    about
                    rows(under: nil, depth: 0)
                }
                .frame(minWidth: 320, idealWidth: 380, minHeight: 360, idealHeight: 520)
            }
        }
    }

    /// What the book is about and where in the Bible it cites (Subjects.swift), over its contents.
    @ViewBuilder private var about: some View {
        if model.subjects.isAvailable {
            WorkSubjects(work: session.book.resource)
                .padding(.vertical, 4)
                .listRowSeparator(.hidden)
        }
    }

    private func rows(under: String?, depth: Int) -> AnyView {
        AnyView(ForEach(model.shelf.contents(session.book, under: under)) { row in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    if let key = row.under {
                        Button {
                            if open.contains(key) { open.remove(key) } else { open.insert(key) }
                        } label: { Image(systemName: open.contains(key) ? "chevron.down" : "chevron.right").font(.caption2) }
                        .buttonStyle(.plain)
                        .frame(width: 14)
                    } else {
                        Color.clear.frame(width: 14)
                    }
                    Button {
                        if let page = row.page {
                            session.go(to: page, jump: true)
                            done()
                        }
                    } label: {
                        Text(row.title).multilineTextAlignment(.leading)
                            .fontWeight(row.page == session.pageID ? .semibold : .regular)
                            .foregroundStyle(row.page == session.pageID ? Theme.accent : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(row.page == nil)
                }
                .padding(.leading, CGFloat(depth) * 14)
                if let key = row.under, open.contains(key) { rows(under: key, depth: depth + 1) }
            }
        })
    }
}

/// The notes on a paragraph (its pen was clicked).
struct BookNotesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: BookSession
    let paragraph: Int

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Your notes here").font(.headline)
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding()
            List {
                if let page = session.page {
                    if let target = try? StudyActions.anchor(in: page.asChapter, start: paragraph, end: paragraph, resource: session.book.resource) {
                        NoteAttachmentHereButton(target: target)
                    }
                    ForEach(model.notes(onPage: page, paragraph: paragraph), id: \.note.uid) { pair in
                        Button {
                            dismiss()
                            model.open(pair.note)
                        } label: {
                            VStack(alignment: .leading) {
                                NoteAttachmentMark(note: pair.note, resource: page.id.book.resource, book: page.id.key, chapter: page.id.number, start: paragraph, end: paragraph)
                                NoteCard(note: pair.note)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheetSize(minWidth: 420, minHeight: 360)
    }
}

/// A book's own search: its pages with the words, and the words around them; a result opens
/// there with the words selected.
struct BookSearch: View {
    @Environment(AppModel.self) private var model
    let session: BookSession
    let done: () -> Void
    @State private var query = ""
    @State private var found: [ReadingShelf.Found] = []
    @State private var searched = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search \(session.info?.title ?? "this book"): words, or \"a phrase\"", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit {
                    // On a worker: Spurgeon's reads each sermon listed for the paragraph with the words.
                    let shelf = model.shelf, book = session.book, words = query
                    Task {
                        let answer = await LatestSearch.onWorker { shelf.search(book, words) }
                        (searched, found) = (words, answer)
                    }
                }
            if !searched.isEmpty {
                Text(found.isEmpty ? "Nothing in this book has those words." : "\(found.count) page\(found.count == 1 ? "" : "s")\(found.count >= 60 ? ", the first 60" : "")")
                    .font(.caption).foregroundStyle(.secondary)
                // Whether opening a result moves the Bible (lane BOOK, W1-28).
                if !found.isEmpty, model.bibleShowing {
                    Text(session.follow == .both ? "A result opened here moves the Bible too (Each Follows the Other)."
                         : "The Bible stays where it is.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            List(found) { f in
                Button {
                    session.find(searched, on: f)
                    model.surface = session
                    done()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title).font(.callout.weight(.semibold)).lineLimit(2)
                        Text(f.snippet).font(.reading(13)).foregroundStyle(.secondary).lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 240)
        }
        .padding(12)
        .frame(minWidth: 340, idealWidth: 420, minHeight: 320, idealHeight: 480)
        .onAppear { focused = true }
    }
}
