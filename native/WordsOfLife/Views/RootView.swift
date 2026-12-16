import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// The columns are one stack (iPhone, a narrow iPad window), so the notes are a screen of their
    /// own. A column's own size class can't say this: the iPad's chapter column is compact while
    /// the notes stand beside it.
    @Entry var columnsCollapsed = false
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    /// The window's content with the word study popup over it, joined through AnyView so the long
    /// chain of modifiers below type-checks in time (the iOS debug build gave up on it).
    private var content: AnyView {
        AnyView(Group {
            #if os(iOS)
            // iPhone: tabs, not the iPad's columns folded into a stack (PhoneRoot.swift).
            if Device.isPhone { AnyView(PhoneRoot()) }
            // iPad: the app, with the drawing box beside it while it's open (DrawingBeside): one view
            // either way, so opening and closing the box builds neither the tiles nor the Bible's
            // page again (lane S1).
            else { AnyView(DrawingBeside { AppColumns() }) }
            #else
            AppColumns()
            #endif
        }
        .modifier(WordStudyPopupHost()))
    }

    /// The system text size for Scripture (ScriptureType), on its own: one more modifier in the
    /// body's chain was past what the iOS type checker finishes in time.
    private var scriptureSized: some View { content.modifier(ScriptureTypeEnvironment()) }

    var body: some View {
        @Bindable var model = model
        scriptureSized
        #if DEBUG && os(iOS)
        .modifier(DebugScene.Window())  // WOL_WINDOW: another window size, for screenshots
        #endif
        .onChange(of: model.revision) { _, _ in AudioPlayer.shared.refreshRecordingSource() }
        .onChange(of: model.drawing == nil) {
            // Empty-page and failed-save decisions close asynchronously, after finishBox returned.
            if model.drawing == nil { model.openQueuedSermonScroll() }
        }
        .onReceive(NotificationCenter.default.publisher(for: PrayerFocusFilter.changed)) { _ in
            Task { await model.refreshPrayerFocus() }
        }
        .task(id: "\(model.revision)/\(model.today)") { model.loadTodaySummary() }
        // The Library's catalog built on a worker once the launch is drawn, so its first open and
        // the sidebar's count find it ready (lane speed-audit, fix 9).
        .task {
            await model.afterLaunchHold()
            model.warmCatalog()
        }
        .task(id: "\(model.pulse.prayerAvailabilityRevision)/\(model.pulse.dayRevision)") { await model.loadPrayerAvailability() }
        .task(id: "\(model.pulse.prayerRevision)/\(model.pulse.dayRevision)") { model.loadPrayerSurfacePresentation(at: model.prayerClockDate(.now)) }
        .sheet(item: $model.prayerRecording) { PrayerRecordingReview(route: $0) }
        .sheet(item: $model.prayerCapture, onDismiss: { model.resumePrayerCaptureQueue() }) { PrayerCaptureReview(draft: $0) }
        .sheet(isPresented: $model.showingPrivacyDestinations) { PrivacyDestinationsView() }
        // Prayer from these verses… (lane prayer-plain). Over the iPhone's drawing box the box's own
        // cover presents it (below): one presenter at a time.
        .sheet(item: Binding(get: { prayerFromPassageHere ? model.prayerFromPassage : nil }, set: { model.prayerFromPassage = $0 })) {
            PrayerPassageSheet(passage: $0.passage)
        }
        .safeAreaInset(edge: .bottom) {
            // A sermon recording's bar, or a book page read aloud: at the window's foot, since it outlives its tab.
            if model.listening, AudioPlayer.shared.sermonSource != nil || AudioPlayer.shared.readsPage { ChapterAudioBar() }
            if model.showingPrayer || model.prayerSessionStarted != nil { PrayerStatusStrip() }
        }
        // Search, a word study, the vault and a Library page: tabs on the Mac and the iPad (lane Every
        // tab, App/TabPagesModel.swift); these sheets are the iPhone's, which shows one page at a time.
        .sheet(isPresented: $model.searchSheet) { SearchSheet() }
        .sheet(item: $model.sermonSearchSheet) { SermonSearchPage(opening: $0) }
        .modifier(OriginalSearchHost())  // Search the Greek and Hebrew (OriginalSearchViews.swift)
        .sheet(item: $model.studySheet, onDismiss: { model.studyingAt = nil }) { item in ReferenceSheet(root: item) }
        .sheet(item: $model.vaultSheet) { opening in VaultSheet(root: opening) }
        .sheet(isPresented: $model.vaultBrowserSheet) { VaultBrowser() }
        .sheet(item: $model.librarySheet) { page in LibrarySheet(root: page) }
        // The scanned books (FacsimileViews.swift).
        .modifier(FacsimilePresenter())
        .sheet(isPresented: $model.linking) { LinkSheet() }
        .sheet(isPresented: $model.draftsSheet) { DraftsSheet() }
        .writingSheet()  // w1-writing: manuscripts and sermon preparations on the iPhone (WritingTrash.swift)
        .sheet(isPresented: $model.showingSharedReading) {
            SharedReadingPanel(passage: model.sharedReadingPassage, route: model.sharedReadingRoute)
        }
        .sheet(isPresented: $model.sermonsSheet) { SermonShelfSheet() }
        .sheet(isPresented: $model.importingVault) { VaultImportSheet() }
        .sheet(isPresented: $model.editingStyles) { HighlightMeaningsSheet() }
        // w1-inductive: Highlight “Spirit” through Romans… (KeyWordsMarkingViews.swift).
        .modifier(MarkThroughBookHost())
        .sheet(item: $model.historyStory) { reference in VerseStoryView(reference: reference) }
        .sheet(item: $model.historyTarget) { target in VersionsView(target: target) }
        .sheet(isPresented: $model.historyDatePicker) { BibleDatePicker() }

        // Handwriting saved or shared as a PDF or picture (HandwritingExportSheet.swift), on every device.
        .sheet(item: $model.exportingHandwriting) { source in HandwritingExportSheet(source: source) }
        #if os(macOS)
        // A sermon's box is in its tab (SermonBoxTab), never here as well: and this binding can't end it.
        // So is the study board's (StudyBoardWriting.swift) while the board is on screen.
        .sheet(item: Binding(get: { model.boxHostedByPage(model.drawing) ? nil : model.drawing },
                             set: { if !model.boxHostedByPage(model.drawing) { model.drawing = $0 } })) { request in DrawingSheet(request: request) }
        #else
        // iPhone: over the whole screen.
        .fullScreenCover(item: Binding(get: { Self.drawsBeside || model.sermonScrollUID != nil ? nil : model.drawing }, set: { model.drawing = $0 })) { request in
            DrawingSheet(request: request).modifier(ChapterOver(enabled: true))  // the chapter slides in over it
                .sheet(item: Binding(get: { model.prayerFromPassage }, set: { model.prayerFromPassage = $0 })) { PrayerPassageSheet(passage: $0.passage) }
        }
        // The chapter is laid out afresh when the box opens beside it and when it closes: show the
        // words the note is on again.
        .onChange(of: model.drawing?.id) { if Self.drawsBeside { model.revealNoteWords() } }
        #endif
        // Moving between devices: the foreground, prompts and the readiness page (AcrossDevicesViews.swift).
        .modifier(AcrossDevices())
        // Ask my notes and Labs (AskMyNotesViews.swift).
        .modifier(AskMyNotesHost())
        // A switch the open note blocks asks what to do (EditorReplace.swift; lane ni-editor).
        .modifier(EditorReplaceDialog())
        .modifier(LeafRemovalDialog())
        .sheet(item: $model.handwritingReference) { HandwritingReferenceConfirmation(reference: $0) }
        .task(id: "\(model.revision)|\(model.inkRevision)|\(model.writingRevision)|\(model.handwritingIndex?.version ?? 0)|\(model.handwritingReveal?.id.uuidString ?? "")|\(model.sermonScrollUID ?? "")|\(model.sermonScrollInFront)") {
            await model.prepareHandwritingDecorations()
        }
        .alert("Words of Life", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") { model.problem = nil }
        } message: { Text(model.problem ?? "") }
        .overlay(alignment: .bottom) {
            if model.drawing == nil || model.sermonBoxInTab != nil || model.drawing?.leafTab != nil, let message = model.message {
                let token = model.messageToken
                HStack(spacing: 10) {
                    Text(message).allowsHitTesting(false)
                    if let action = model.messageAction {
                        Button(action.title) { action.perform() }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("message.action")
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background { Capsule().fill(.regularMaterial).allowsHitTesting(false) }
                .padding(.bottom, 70)
                .task(id: token) {
                    try? await Task.sleep(for: .seconds(model.messageSeconds))
                    if model.messageToken == token { model.message = nil }
                }
            }
        }
        .overlay(alignment: .bottom) { SermonEndCard() }  // w1-launch-sermon: the end card after End sermon (SermonEndCard.swift)
    }

    #if os(iOS)
    /// On iPad the drawing box opens beside the chapter, whatever the window's size (so a drawing
    /// in progress never moves between presentations and loses its strokes); on iPhone it covers
    /// the screen.
    static var drawsBeside: Bool { MainActor.assumeIsolated { UIDevice.current.userInterfaceIdiom == .pad } }
    #endif
    /// Whether the window's root presents Prayer from these verses…: not while the iPhone's drawing
    /// box covers it (its chapter has a selection bar of its own; the cover presents the sheet then).
    private var prayerFromPassageHere: Bool {
        #if os(iOS)
        return Self.drawsBeside || model.drawing == nil
        #else
        return true
        #endif
    }
}

/// The sidebar and the window's tiles: the app as it is on the Mac and the iPad, with the drawing box
/// beside it or not (RootView, DrawingBeside). Its own view, so on the iPad it reads the size class
/// of the room it's given.
struct AppColumns: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var windowSizeClass

    var body: some View { columns }

    /// On the iPad the sidebar slides over the tiles, as it does in Notes: opening it to go somewhere
    /// never moves or folds a tab (the author, 2026-11-02: "I click the side button and suddenly close it
    /// again and the tabs are all different"). On the Mac it stands beside them.
    #if os(iOS)
    static let sidebarTakesRoom = false
    #else
    static let sidebarTakesRoom = true
    #endif

    /// The sidebar starts hidden on the iPad, so the tiles have the room; its button (at the start
    /// of the first strip) and the menu bar's Go and Study menus bring everything in it within
    /// reach. On the Mac it shows.
    #if os(iOS)
    @State private var visibility = AppColumns.keepsSidebar ? NavigationSplitViewVisibility.all : .detailOnly

    /// A debug run with `WOL_SIDEBAR=1` starts with the sidebar showing and keeps it, so the rail
    /// can be seen in a simulator's screenshot (DebugScene+Daily.swift).
    nonisolated static var keepsSidebar: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["WOL_SIDEBAR"] == "1"
        #else
        false
        #endif
    }
    #else
    @State private var visibility = NavigationSplitViewVisibility.all
    #endif

    /// Collapsed (iPhone, a narrow iPad window), the sidebar or the tiles: every other column a
    /// tab now (decision 118), so asking for the reader or the notes is asking for the tiles.
    private var compactColumn: Binding<NavigationSplitViewColumn> {
        Binding(get: { model.column == .sidebar ? .sidebar : .detail },
                set: { model.column = $0 == .sidebar ? .sidebar : (model.column == .sidebar ? .content : model.column) })
    }

    /// The sidebar and the window's tiles (decision 118, TilesView.swift): the sage rail, then one
    /// or more tiles, each a strip of tabs over its page. On the Mac there's no title row: the
    /// strips are the window's top (WordsOfLifeApp's hidden title bar).
    private var columns: some View {
        @Bindable var model = model
        return NavigationSplitView(columnVisibility: $visibility, preferredCompactColumn: compactColumn) {
            LibrarySidebar(searching: $model.searching)
                .navigationSplitViewColumnWidth(min: 180, ideal: 230)
                #if os(macOS)
                // The sidebar's button is the first strip's (TileStrip), not the window toolbar's.
                .toolbar(removing: .sidebarToggle)
                // Without the toolbar's sidebar button the split view gave the rail 144 points (its
                // rows cut to "Clip…"): the rail's own least width keeps its names.
                .frame(minWidth: 210)
                #endif
        } detail: {
            TilesView(sidebarShown: Self.sidebarTakesRoom && visibility != .detailOnly && windowSizeClass != .compact)
                // Work to continue, or a place, from another device (AcrossDevicesViews.swift).
                .safeAreaInset(edge: .top, spacing: 0) { AcrossDevicesBanner() }
                // Behind the iPad's status bar and home bar: the Background under every binding. A
                // cover stops at the strips (lane Olive, O4): on its green the status bar's dark
                // clock couldn't be read in a light window, and SwiftUI gives no way to turn it pale.
                .background(Theme.deskStyle)
                #if os(macOS)
                .ignoresSafeArea(.container, edges: .top)
                #endif
        }
        .environment(\.columnsCollapsed, windowSizeClass == .compact)
        #if os(iOS)
        .navigationSplitViewStyle(.prominentDetail)
        #endif
        #if os(macOS)
        // No row above the tabs (decision 118): the split view's own toolbar row goes too, the traffic
        // lights over the sidebar's top or the first strip's start. Never `.toolbar(.hidden, for:
        // .windowToolbar)`: it hides the title bar's container, and the traffic lights with it
        // (0.91–0.100, 2026-10-21); an empty, clear toolbar keeps them and adds no row.
        .modifier(ClearWindowToolbar())
        #endif
        // The first strip's sidebar button (TileStrip), where the system's had a bar to sit in.
        // Collapsed (iPhone), visibility does nothing and the bar with its Back is hidden: the
        // button goes back to the sidebar column.
        .onChange(of: model.sidebarToggles) {
            if windowSizeClass == .compact { model.column = .sidebar } else { visibility = visibility == .detailOnly ? .all : .detailOnly }
        }
        #if os(iOS)
        .onChange(of: model.sidebarAway) { if windowSizeClass != .compact { visibility = .detailOnly } }
        // A scroll tab going behind another lets the index read again (HandwritingIndex.paused).
        .onChange(of: model.sermonScrollInFront) { _, now in
            if !now { model.settleScrollWriting() }
            if !now, model.readsHandwriting { model.handwritingIndex?.catchUp(model) }
        }
        // iPadOS brings the sidebar back when the window changes size (turning the iPad, Split
        // View): hide it again; its button still opens it.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
            // Once the turn is over: set during it, the change was lost.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if visibility == .all, !Self.keepsSidebar { visibility = .detailOnly }
            }
        }
        #endif
    }

}

/// The sidebar, as The Study's quiet rail (docs/redesign.md › "The window and the sidebar"), by
/// purpose since lane w1-navigation (Model/SidebarPlan.swift, the one list of its rows): Read
/// (Today, the Bible, the Library and the books being read, recent chapters, bookmarks, the Bible's
/// books), Write (Notes, Claude's drafts, sermons he heard, topic studies, saved filters, notebooks,
/// tags), Practice (Memory, Prayer, My words), Find (Search, Topic Guide), and Housekeeping folded
/// at the foot (Clippings, Layouts, readiness, sync, Trash, Export and Import). The rail's sage shows
/// through: the List's own background is hidden, and each row has no cell of its own (railRow).
struct LibrarySidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Binding var searching: Bool
    @State private var exporting: ExportFile?
    @State private var preparingExport = false
    @State private var importing = false
    @State private var studyImportReview: StudyImportReview?
    @State private var showingTrash = false
    @State private var showingClippings = false
    @State private var renaming: PromptRequest?
    /// The tag whose introduction is being written (OrganizeSidebarSections' menu).
    @State private var introducing: Tag?
    // Which sections are open, on this device (the sermons', notebooks' and tags' folds are their views').
    @AppStorage("railStudies", store: AppModel.viewDefaults) private var studiesOpen = true
    @AppStorage("railBoards", store: AppModel.viewDefaults) private var boardsOpen = true
    @AppStorage("railRecent", store: AppModel.viewDefaults) private var recentOpen = true
    @AppStorage("railBookmarks", store: AppModel.viewDefaults) private var bookmarksOpen = false
    @AppStorage("railBibleBooks", store: AppModel.viewDefaults) private var bibleBooksOpen = false
    // MARK: Lane w1-navigation: the sidebar by purpose (Model/SidebarPlan.swift)
    /// Housekeeping, folded at the foot at first, on this device.
    @AppStorage("railHousekeeping", store: AppModel.viewDefaults) private var housekeepingOpen = false

    #if os(macOS)
    /// Search's keys (the Study menu's Search the Bible), where there's a keyboard to press them.
    private static let searchKeys: String? = "⇧⌘F"
    #else
    private static let searchKeys: String? = nil
    #endif

    var body: some View {
        // A mark of the launch (LaunchPhases.swift): whether, and when, the sidebar is built in the window's
        // first build (on the iPad it starts hidden). One ask of its table from then on.
        let _ = LaunchPhases.mark(.sidebar)
        List {
            // By purpose (lane w1-navigation; the newcomer audit's S4): Read, Write, Practice, Find,
            // and Housekeeping folded at the foot. Every row is SidebarPlan's, drawn by `row(_:)`.
            ForEach(SidebarPlan.Group.allCases) { group in
                groupView(group)
            }
        }
        .scrollContentBackground(.hidden)
        // The binding's plate on the Mac and iPad, its rows drawn in the dark scheme so their ink,
        // counts and marks read on it (lane Binding). Only the rows: the sheets below keep the
        // window's scheme. The iPhone's Browse tab stays on the background (the author, 2026-10-19).
        // The cover's stitching, all round the plate and behind the rows (lane Olive, O3).
        .background { if Theme.onCover { CoverStitch().padding(8).allowsHitTesting(false).accessibilityHidden(true) } }
        .background(Device.isPhone ? AnyShapeStyle(Theme.deskStyle) : AnyShapeStyle(Theme.rail))
        .environment(\.colorScheme, Device.isPhone ? scheme : .dark)
        // What a sheet or popover opened from a row puts back (`windowScheme()`).
        .environment(\.windowColorScheme, scheme)
        .navigationTitle(Device.isPhone ? "Browse" : "Words of Life")
        .sheet(isPresented: $showingTrash) { TrashSheet() }
        .sheet(isPresented: $showingClippings) { ClippingsView().sheetSize(minWidth: 500, minHeight: 600) }
        .sheet(item: $renaming) { p in TextPrompt(title: p.title, detail: p.detail, placeholder: p.placeholder, action: p.action, text: p.initial, done: p.done) }
        .sheet(item: $introducing) { tag in
            IntroductionEditor(name: "#" + tag.name, text: tag.introduction) { value in
                model.save {
                    tag.introduction = value
                    tag.updatedAt = .now
                    try model.context.save()
                }
            }
        }
        .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
                      document: exporting, contentType: .json, defaultFilename: "words-of-life-study") { result in
            if case .failure(let error) = result { model.report(error) } else { model.message = "Study exported" }
        }
    }

    /// A group: its name over its rows, then its folding sections (a List can't nest them);
    /// Housekeeping is its own view (`HousekeepingSections`), the only part of the sidebar that reads
    /// the sync ledger, which moves at every save and sync event (review, w1-navigation). Joined
    /// through AnyView (the 1 MB Release stack rule).
    private func groupView(_ group: SidebarPlan.Group) -> AnyView {
        let phone = Device.isPhone
        guard group != .housekeeping else {
            return AnyView(HousekeepingSections(open: $housekeepingOpen, phone: phone, row: row))
        }
        let rows = SidebarPlan.rows(group, phone: phone)
        let sections = SidebarPlan.sections(group, phone: phone)
        return AnyView(Group {
            Section {
                ForEach(rows, id: \.self) { row($0) }
            } header: {
                RailGroupHeading(group.title)
            }
            .railFixed()
            ForEach(sections, id: \.self) { row($0) }
        })
    }

    /// Open in New Tab on a place's row (Mac and iPad): a tab of its own, never taken by the next.
    private func placeMenu<V: View>(_ view: V, _ place: SidebarPlace) -> AnyView {
        guard !Device.isPhone else { return AnyView(view) }
        return AnyView(view.contextMenu {
            Button("Open in New Tab") { model.openPlace(place, newTab: true) }
        })
    }

    /// One of the plan's rows or sections, as the sidebar always drew it; a place's row opens
    /// through `openPlace` (its tab passing to the next place unless kept).
    private func row(_ r: SidebarPlan.Row) -> AnyView {
        switch r {
        case .today:
            return placeMenu(RailRow(title: "Today", symbol: ContentKind.today.symbol, count: model.waitingToday, waiting: .today,
                                     chosen: model.showingToday) { model.openPlace(.today) }
                .accessibilityIdentifier(r.id), .today)
        case .bible:
            // The Bible, from Today or from a book in the reader's tabs (as Go › The Bible).
            return AnyView(RailRow(title: "Bible", detail: "\(model.location.book) \(model.location.chapter)", symbol: "book.pages",
                                   chosen: model.tiles.activeFront.map(Tiles.Tab.isBible) ?? false) {
                    model.tab = nil
                    model.leaveToday()
                }
                .accessibilityIdentifier(r.id))
        case .library:
            // The count once the catalog is built on its worker (warmCatalog), never built here.
            return placeMenu(RailRow(title: "Library", symbol: "books.vertical", note: model.catalogReady ? "\(model.catalogCount)" : "",
                                     chosen: model.showingLibrary && !model.showingToday && !model.showingPrayer && !model.showingMemory) {
                    model.openPlace(.library)
                }
                .help("Every Bible, commentary, book, sermon collection and reference work (⇧⌘L)")
                .accessibilityIdentifier(r.id), .library)
        case .readingBooks:
            return AnyView(readingBooks)
        case .recent:
            return AnyView(recent)
        case .bookmarks:
            return AnyView(bookmarks)
        case .bibleBooks:
            return AnyView(bibleBooks)
        case .notes:
            // Every note, in the notes column's All notes (iPhone: its own screen).
            return AnyView(RailRow(title: "Notes", symbol: ContentKind.note.symbol, count: model.railCount(NoteFilter(), notesOnly: true)) {
                    model.showAllNotes()
                }
                .accessibilityIdentifier(r.id))
        case .journal:
            // The journal (lane journal): the Journal page, a place; at the row's end the day the
            // journal is on now (it turns at 3 a.m., not midnight). The iPhone's Browse pushes the page.
            return placeMenu(RailRow(title: "Journal", symbol: TabPage.journalSymbol, note: JournalMonth.shortDay(model.journalToday),
                                     chosen: model.pageShows(.journal)) { model.openPlace(.journal) }
                .accessibilityIdentifier(r.id), .journal)
        case .drafts:
            guard !model.drafts().isEmpty else { return AnyView(EmptyView()) }
            // Notes and edits Claude proposed, waiting for review.
            return placeMenu(RailRow(title: "Drafts from Claude", symbol: ContentKind.claude.symbol, tint: .claude, count: model.pendingDrafts,
                                     waiting: .claude) { model.openPlace(.drafts) }
                .accessibilityIdentifier(r.id), .drafts)
        // w1-wave (the merger, CROSS-LANE › Sidebar rows): the writer's and teacher's list pages, as
        // places (one tab each, passing to the next place unless kept); the iPhone's Browse opens
        // each as its sheet.
        case .manuscripts:
            guard model.sidebarShows(r) else { return AnyView(EmptyView()) }  // w1-wave review: once there's one
            return placeMenu(RailRow(title: "Manuscripts", symbol: TabPage.manuscripts.symbol, chosen: model.pageShows(.manuscripts)) {
                    model.openPlace(.manuscripts)
                }
                .accessibilityIdentifier(r.id), .manuscripts)
        case .lessons:
            guard model.sidebarShows(r) else { return AnyView(EmptyView()) }
            return placeMenu(RailRow(title: "Group lessons", symbol: TabPage.lessons.symbol, chosen: model.pageShows(.lessons)) {
                    model.openPlace(.lessons)
                }
                .accessibilityIdentifier(r.id), .lessons)
        case .sermonPreps:
            guard model.sidebarShows(r) else { return AnyView(EmptyView()) }
            return placeMenu(RailRow(title: "Sermon preparations", symbol: TabPage.sermonPreps.symbol, chosen: model.pageShows(.sermonPreps)) {
                    model.openPlace(.sermonPreps)
                }
                .accessibilityIdentifier(r.id), .sermonPreps)
        case .sermons:
            // Sermons you heard and your notes on them (SermonPage.swift), apart from Spurgeon's.
            return AnyView(SermonsSidebarSection())
        case .topicStudies:
            return AnyView(topicStudies)
        case .studyBoards:
            return AnyView(studyBoards)
        case .notebooks:
            // Saved filters, notebooks (with counts) and tags (as chips): OrganizeViews.swift.
            return AnyView(OrganizeSidebarSections(prompt: $renaming, introducing: $introducing))
        case .memory:
            return placeMenu(RailRow(title: "Memory", symbol: ContentKind.memory.symbol, count: model.memoryDueCount, waiting: .memory,
                                     chosen: model.showingMemory, touchTarget: true) { model.openPlace(.memory) }
                .accessibilityIdentifier(r.id), .memory)
        case .prayer:
            return placeMenu(RailRow(title: "Prayer", symbol: ContentKind.prayer.symbol, tint: .prayer,
                                     chosen: model.showingPrayer) { model.openPlace(.prayer) }
                .accessibilityIdentifier(r.id), .prayer)
        case .myWords:
            // My words (lane my-words): no count (it is a keep-list, not a score).
            return placeMenu(RailRow(title: "My words", symbol: "star", chosen: model.pageShows(.myWords), touchTarget: true) {
                    model.openPlace(.myWords)
                }
                .accessibilityIdentifier(r.id), .myWords)
        case .search:
            return placeMenu(RailRow(title: "Search", symbol: "magnifyingglass", note: Self.searchKeys) {
                    if Device.isPhone { searching = true } else { model.openPlace(.search) }
                }
                .help("Search the Bible and your notes")
                .accessibilityIdentifier(r.id), .search)
        case .topicGuide:
            guard model.openLibrary.isAvailable else { return AnyView(EmptyView()) }
            // One page for a theme: your notes, key passages, topics, articles, confessions,
            // fathers (a tool, beside Search; decision 115 moved it from the Library rows).
            return placeMenu(RailRow(title: "Topic Guide", symbol: "safari") { model.openPlace(.topicGuide) }
                .accessibilityIdentifier(r.id), .topicGuide)
        case .clippings:
            return placeMenu(RailRow(title: "Clippings", symbol: "rectangle.stack") {
                    if Device.isPhone { showingClippings = true } else { model.openPlace(.clippings) }
                }
                .accessibilityIdentifier(r.id), .clippings)
        case .layouts:
            // The window's tiles set in one click, his own layouts, and as each device last closed
            // (a menu, not a tab: decision 118). The iPhone shows one page at a time: none. Its
            // identifier (`layouts.menu`) is the menu's own (LayoutsMenu.swift).
            return AnyView(LayoutsMenu()
                .help("Layouts: starting points, your layouts, and as it was last closed"))
        case .readiness:
            // What this device has without the internet (Readiness.swift).
            return AnyView(ReadinessRow(open: Device.isPhone ? nil : { model.openPlace(.readiness) })
                .accessibilityIdentifier(r.id))
        case .studySync:
            // The study's sync, in words that claim only what its events show (SyncLedger.swift).
            return AnyView(StudySyncLine().accessibilityIdentifier(r.id))
        case .librarySync:
            // The library's own sync (iCloud Drive), not just the study's.
            return AnyView(ReferenceSyncSidebarLine().accessibilityIdentifier(r.id))
        case .trash:
            return placeMenu(RailRow(title: "Trash", symbol: "trash", count: model.trashed().count, quiet: true) {
                    if Device.isPhone { showingTrash = true } else { model.openPlace(.trash) }
                }
                .accessibilityIdentifier(r.id), .trash)
        case .exportStudy:
            return AnyView(exportRow.accessibilityIdentifier(r.id))
        case .importStudy:
            return AnyView(importRow.accessibilityIdentifier(r.id))
        }
    }

    /// The books he's reading, under the Library row, where he is in each (on any of his devices).
    /// Everything else in the library is a filter on its page (decision 115).
    @ViewBuilder private var readingBooks: some View {
        let reading = Array(model.readingPlaces().prefix(6))
        let titles = reading.compactMap { Reading.BookID(resource: $0.uid).flatMap(model.shelf.info)?.title }
        ForEach(reading, id: \.uid) { place in
            if let id = Reading.BookID(resource: place.uid), let info = model.shelf.info(id) {
                if let page = model.placeSermon(place) {
                    // A sermon source: the sermon he's on, in its own tab (lane sermon-items).
                    let title = model.sermonTitle(page)
                    RailRow(title: title, symbol: ContentKind.sermon.symbol, note: model.placeTitles(place)?.detail,
                            chosen: model.currentBook?.tabID == SermonItems.id(page)) {
                        model.continueReading(place)
                    }
                    .help(title)
                    .contextMenu {
                        Button("Open in a New Tile") { model.continueReading(place, placement: .beside) }
                        Button("Finished") { model.finishSermon(page) }
                    }
                } else {
                // Both copies of one book (the Library's and his vault's): the vault's says so, as its tab does.
                let twin = id.kind == .vault && titles.filter { $0 == info.title }.count > 1
                RailRow(title: twin ? info.title + " · your vault" : info.title, symbol: ContentKind.reading.symbol,
                        note: place.title.isEmpty ? nil : place.title,
                        chosen: model.tab == id) {
                    model.openBook(id)
                }
                .help((place.title.isEmpty ? info.title : "\(info.title): \(place.title)") + (twin ? " · your vault" : ""))
                .contextMenu {
                    Button("Open in a New Tile") { model.openBook(id, placement: .beside) }
                    Button("Finished") { model.finishReading(id) }
                }
                }
            }
        }
    }
    // MARK: end lane w1-navigation (the rows' own views follow, unchanged)

    /// Always there, empty or not, with a + on its heading that makes a new one (the author, 2026-11-27).
    private var topicStudies: some View {
        let found = model.topicStudies().filter { $0.deletedAt == nil }
        return Section(isExpanded: $studiesOpen) {
            if found.isEmpty {
                RailRow(title: "New topic study", symbol: "plus", faded: true, staysOpen: true) { newTopicStudy() }
            }
            ForEach(found.prefix(8), id: \.uid) { s in
                RailRow(title: s.title, symbol: "list.bullet.rectangle") { model.libraryOpening = .study(s.uid) }
            }
            if found.count > 8 {
                RailRow(title: "All \(found.count)…", symbol: "ellipsis", faded: true) { model.libraryOpening = .studies }
            }
        } header: {
            RailHeading("Topic studies", open: $studiesOpen,
                        add: RailAdd(label: "New topic study", id: "rail.new.study") { newTopicStudy() })
        }
    }

    /// Study boards (lane sidebar-boards): always there, each board by its title and book, newest
    /// first; + on the heading (or the faded row while there's none) opens the Study Board page,
    /// whose New Board asks the book and title. The sidebar steps aside on the iPad, as a row's tap does.
    private var studyBoards: some View {
        let found = model.actions.studyBoards()
        return Section(isExpanded: $boardsOpen) {
            if found.isEmpty {
                RailRow(title: "New study board", symbol: "plus", faded: true) { openBoard(nil) }
                    .accessibilityIdentifier("rail.new.board")
            }
            ForEach(found.prefix(8), id: \.uid) { b in
                let book = model.actions.boardBook(b)
                RailRow(title: b.title.isEmpty ? "Untitled board" : b.title, detail: book.isEmpty || b.title.contains(book) ? nil : book,
                        symbol: "rectangle.3.group") { openBoard(b.uid) }
            }
            if found.count > 8 {
                RailRow(title: "All \(found.count)…", symbol: "ellipsis", faded: true) { openBoard(nil) }
            }
        } header: {
            RailHeading("Study boards", open: $boardsOpen,
                        add: RailAdd(label: "New study board", id: "rail.add.board") { openBoard(nil) })
        }
    }

    private func openBoard(_ uid: String?) {
        model.openLibraryPage(.studyBoard(uid))
        model.sidebarAway += 1
    }

    /// Asks its title, makes the study empty and opens it, where its introduction is written and
    /// "Add from the guide" fills it from the Topic Guide on that topic. The sidebar steps aside on
    /// the iPad once it's made, as a row's click does.
    private func newTopicStudy() {
        renaming = PromptRequest(title: "New topic study", detail: "Then add passages, notes and articles to it from the Topic Guide.",
                                 placeholder: "Title", action: "Create") { title in
            var made: TopicStudy?
            guard model.save({
                made = try model.actions.createStudy(title: title, query: title, introduction: "", items: [], library: model.library)
            }), let made else { return }
            let uid = made.uid
            if Device.isPhone {
                // The study is a sheet there: once the prompt's sheet has gone (as Search's topics wait).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.libraryOpening = .study(uid) }
            } else {
                model.libraryOpening = .study(uid)
            }
            model.sidebarAway += 1
        }
    }

    /// The chapters read lately on this device, then on the others, as chips.
    @ViewBuilder private var recent: some View {
        if model.recent.count > 1 || !model.recentElsewhere(most: 3).isEmpty {
            Section(isExpanded: $recentOpen) {
                FlowLayout(spacing: 6) {
                    // Every chapter kept on the iPhone's Browse (W1-89); five on the sidebar.
                    ForEach(Array(model.recent.dropFirst().prefix(Device.isPhone ? 9 : 5)), id: \.self) { r in
                        // At the line it was left at (W1-09).
                        Button { model.jump(to: r, resuming: true) } label: { RailChip(text: RailWords.chapter(r.book, r.chapter)) }
                            .buttonStyle(.plain)
                    }
                    // Then what the other devices read lately (ReadingAcrossDevices.swift).
                    RecentElsewhereRows()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .railRow()
            } header: {
                RailHeading("Recent", open: $recentOpen)
            }
        }
    }

    /// Folded at first, with how many there are.
    @ViewBuilder private var bookmarks: some View {
        let marks = model.bookmarks()
        if !marks.isEmpty {
            Section(isExpanded: $bookmarksOpen) {
                ForEach(marks, id: \.uid) { b in
                    RailRow(title: b.label.isEmpty ? place(b) : b.label, symbol: "bookmark", note: b.label.isEmpty ? nil : place(b)) {
                        model.show(PassageRef(book: b.book, chapter: b.chapter, verse: b.start, endVerse: b.end == b.start ? nil : b.end))
                    }
                    .contextMenu {
                        Button("Rename…") {
                            renaming = PromptRequest(title: "Name this bookmark", detail: place(b), action: "Rename", initial: b.label) { name in
                                model.save { try model.actions.rename(b, to: name) }
                            }
                        }
                        Button("Remove bookmark", role: .destructive) { model.removeBookmark(b.uid) }
                    }
                }
            } header: {
                RailHeading("Bookmarks", count: marks.count, open: $bookmarksOpen)
            }
        }
    }

    /// The 66 books in one section, folded at first (the passage picker, ⌘K, is the quicker way):
    /// the Old Testament, then the New, the book you're in in bold with its chapter.
    private var bibleBooks: some View {
        Section(isExpanded: $bibleBooksOpen) {
            ForEach(["OT", "NT"], id: \.self) { testament in
                let books = model.books.filter { $0.testament == testament }
                if !books.isEmpty {
                    Text(testament == "OT" ? "Old Testament" : "New Testament")
                        .font(Theme.small)
                        .foregroundStyle(Theme.faint)
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                        .railRow()
                    ForEach(books) { book in
                        let here = model.location.book == book.name
                        RailRow(title: book.name, note: here ? "\(model.location.chapter)" : nil, strong: here) {
                            model.jump(to: here ? model.location : .init(book: book.name, chapter: 1))
                        }
                    }
                }
            }
        } header: {
            RailHeading("Books of the Bible", count: model.books.count, open: $bibleBooksOpen)
        }
    }

    /// Export study… (Housekeeping): the whole study in one file.
    private var exportRow: some View {
            RailRow(title: "Export study…", symbol: "square.and.arrow.up", quiet: true, staysOpen: true) {
                guard !preparingExport else { return }
                preparingExport = true
                Task { @MainActor in
                    defer { preparingExport = false }
                    do {
                        let snapshot = try StudyExport.snapshot(model.context)
                        // The books the person added go with their files in an Export they choose (lane own-books).
                        let files = OwnBooksArchive.fileBytes(model.context)
                        let data = try await Task.detached(priority: .userInitiated) {
                            try OwnBooksArchive.withFiles(snapshot.object(), files)
                        }.value
                        exporting = ExportFile(data: data)
                    } catch { model.report(error) }
                }
            }
            .disabled(preparingExport)
            // What the file is (lane daily-plain, W1-53): not sync, and not the daily backup.
            .help("A full copy of your study in one file, to keep or move somewhere else; a copy you choose where to put."
                  + (Store.syncShown ? " (iCloud syncs your study between your devices.)" : "")
                  + (model.keepsArchive ? " (A daily backup also stays on this \(Device.kind).)" : ""))
    }

    /// Import or restore study… (Housekeeping).
    private var importRow: some View {
            // An export, a daily copy from Backups, or the web app's Archive/study.json: only
            // Review missing/conflicting records; a verified restore requires a fresh study.
            RailRow(title: "Import or restore study…", symbol: "square.and.arrow.down", quiet: true, staysOpen: true) { importing = true }
                // On the button itself: two file panels on one view can leave one that never opens.
                .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                    switch result {
                    case .success(let url):
                        let scoped = url.startAccessingSecurityScopedResource()
                        do {
                            let data = try Data(contentsOf: url)
                            studyImportReview = StudyImportReview(data: data, preview: try WebImport.preview(data, context: model.context),
                                                                  beside: url.deletingLastPathComponent())
                        } catch { model.report(error) }
                        if scoped { url.stopAccessingSecurityScopedResource() }
                    case .failure(let error):
                        model.report(error)
                    }
                }
                .sheet(item: $studyImportReview) { review in PrayerStudyImportReview(review: review).windowScheme() }
    }
}

private func place(_ b: Bookmark) -> String {
    "\(b.book) \(b.chapter)" + (b.start.map { ":\($0)" } ?? "") + ((b.end != nil && b.end != b.start) ? "–\(b.end!)" : "")
}

/// Notes moved to Trash wait here until restored (nothing is deleted for good).
struct TrashSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Trash").font(.headline)
                Spacer()
                SheetDone { dismiss() }
            }
            .padding()
            let notes = model.trashed()
            List {
                if notes.isEmpty { Text("No notes in Trash.").foregroundStyle(.secondary) }
                ForEach(notes, id: \.uid) { note in
                    HStack(alignment: .top) {
                        NoteCard(note: note)
                        Button("Restore") { model.trash(note.uid, restore: true) }
                    }
                }
                RemovedContainersSection()
                SermonTrashSection()
                WritingTrashSection()  // w1-writing
                OwnBooksTrashSection()  // lane own-books
            }
        }
        .sheetSize(minWidth: 460, minHeight: 420)
    }
}

extension View {
    /// A sheet's least size on the Mac, where a sheet is as big as its content asks. iPhone and iPad
    /// size a sheet to the screen themselves, and a Mac minimum wider than a narrow Split View or
    /// Slide Over cut its content off at the side.
    /// In a tab (lane Every tab) it's nothing: the tile gives the size (TabPageViews.swift).
    func sheetSize(minWidth: CGFloat? = nil, minHeight: CGFloat? = nil) -> some View {
        modifier(SheetSize(minWidth: minWidth, minHeight: minHeight))
    }
}

/// The study as web archive v7 JSON, for the file exporter.
struct ExportFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Search, one entrance (lane search: W1-14, W1-67, W1-68, W1-76): your notes, by meaning, inside
/// the books and the Bible, each by its own engine on a worker, the last answer kept until the next
/// is ready (LatestSearch, W1-15). Where (the notes list's Book choices) narrows the Bible and your
/// notes; the Bible is read explicitly (phrases, OR, words left out), every verse a page at a time,
/// the words FTS5 matched lit, each book's count in the Greek search's By book chart.
struct SearchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    /// Closes the sheet; in a tab (lane Every tab) the page stays: its tab's × closes it, and a
    /// dismiss there could take a collapsed iPad split back to the sidebar.
    private func leave() { if !inTab { dismiss() } }
    @State private var query = ""
    /// What a search found: the Bible's first page and total, each book's count, your notes, the books.
    struct Answer {
        /// The words and place this answers (the count line and groups say these, not the field's).
        var searched = ""
        var place = ""
        var hits: [Library.Hit] = []
        var total = 0
        var books: [OriginalSearch.BookCount] = []
        var notes: [AskHit] = []
        var noteTotal = 0
        var inBooks: [InsideBooks.Hit] = []
        var inSermons = SermonSearch.Found()
    }
    @State private var answer = Answer()
    /// The Bible's verses past the first page, a page at a time.
    @State private var more: [Library.Hit] = []
    @State private var loadingMore = false
    /// What was last searched for, and where (the notes list's Book choice: "", "ot", "nt",
    /// "group:…" or a book): the search runs on a worker for it (`.task(id:)`).
    @State private var searched = ""
    @State private var place = ""
    /// The Nave's and Torrey's topics named like the search (at most six).
    @State private var topics: [OpenLibrary.TopicRow] = []
    /// Bumped by each search asked for (Return, Where chosen, words asked for elsewhere), so the same
    /// words asked again search again; the last answer stays until the newer one is ready.
    @State private var searches = 0
    /// The search `answer` answers: the Search tab coming back with its state kept doesn't search again.
    @State private var answeredSearch = -1
    @State private var allBooks = false
    @State private var allHandwriting: HandwritingSearchRequest?
    @State private var helpShown = false
    @FocusState private var focused: Bool

    /// Words asked for elsewhere (the passage picker's "Search for…", Claude's open op) searched here,
    /// in all books.
    private func takeAskedSearch() {
        guard !model.searchQuery.isEmpty else { return }
        query = model.searchQuery
        model.searchQuery = ""
        place = ""
        search()
    }

    private func search() {
        searched = query
        model.keptSearch = .init(query: searched, place: place)
        searches += 1
    }

    /// The topic words of a search: without its quotes and prefix stars.
    static func topicWords(_ searched: String) -> String {
        searched.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces)
    }

    /// The answer's words as read (the line beside Where, the groups).
    private var read: Library.BibleQuery { Library.query(answer.searched) }

    /// OR and words left out are the Bible's: your notes and the books match every word.
    static func bibleOnly(_ query: String) -> Bool {
        let q = Library.query(query)
        return q.hasOr || q.hasLeftOut
    }

    /// The notes list's filter for these words in this place (what All notes shows): the words and
    /// phrases as read, prefix stars off, operators out.
    private func notesFilter(_ words: String, _ place: String) -> NoteFilter {
        var filter = NoteFilter()
        filter.query = Library.query(words).notesQuery
        filter.book = place
        filter.view = "All"
        return filter
    }

    private var highlightFilter: NoteFilter {
        var filter = NoteFilter(); filter.view = "Highlights"; filter.query = searched; filter.book = place; return filter
    }

    var body: some View {
        let byMeaning = !highlightFilter.highlightNames.isEmpty
        let marks = byMeaning ? model.allHighlights(highlightFilter) : []
        return VStack(spacing: 0) {
            HStack {
                TextField("Words, a \"phrase\", or a prefix*", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .accessibilityIdentifier("search.field")
                    .onSubmit { search() }
                    .onAppear {
                        if !model.searchQuery.isEmpty { takeAskedSearch() }
                        else if searched.isEmpty, model.keptSearch.original == nil {
                            query = model.keptSearch.query
                            place = model.keptSearch.place
                            if !query.isEmpty { search() }
                        }
                        focused = true
                    }
                    // Search's tab stays open (lane Every tab): a search asked again while it shows.
                    .onChange(of: model.searchQuery) { takeAskedSearch() }
                SheetDone { dismiss() }
            }
            .padding([.horizontal, .top])
            .padding(.bottom, 6)
            whereRow
            // A Strong's number, Greek or Hebrew letters or a parsing: the Greek and Hebrew search (OriginalSearch.swift).
            if OriginalSearch.looksOriginal(query) {
                Button {
                    let typed = query
                    leave()
                    if inTab {
                        DispatchQueue.main.async { model.originalSearch = .init(query: typed) }
                    } else {
                        #if os(macOS)
                        DispatchQueue.main.async { model.originalSearch = .init(query: typed) }
                        #else
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.originalSearch = .init(query: typed) }
                        #endif
                    }
                } label: { Label("Search the Greek and Hebrew for “\(query)”", systemImage: "character.book.closed") }
                .buttonStyle(.borderless)
                .padding(.horizontal)
                .accessibilityIdentifier("search.original")
            }
            // Topics (Nave's, Torrey's) named like the search, as the web app offers them.
            let words = Self.topicWords(searched)
            if !byMeaning, words.count > 2, model.openLibrary.isAvailable {
                Button {
                    leave()
                    if inTab {
                        DispatchQueue.main.async { model.libraryOpening = .guide(words) }
                    } else {
                        #if os(macOS)
                        DispatchQueue.main.async { model.libraryOpening = .guide(words) }
                        #else
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.libraryOpening = .guide(words) }
                        #endif
                    }
                } label: { Label("Topic Guide for “\(words)”", systemImage: "safari") }
                .buttonStyle(.borderless)
                .padding(.horizontal)
            }
            if !topics.isEmpty {
                FlowLayout {
                    Label("Topics:", systemImage: "tag").font(.caption).foregroundStyle(.secondary)
                    ForEach(topics) { t in
                        Button {
                            leave()
                            if inTab {
                                DispatchQueue.main.async { model.libraryOpening = .topic(t.id) }
                            } else {
                                #if os(macOS)
                                DispatchQueue.main.async { model.libraryOpening = .topic(t.id) }
                                #else
                                // Once this sheet has gone, so the topic's sheet can open.
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.libraryOpening = .topic(t.id) }
                                #endif
                            }
                        } label: { Chip(text: t.name) }
                        .buttonStyle(.plain)
                        .help("\(t.name) in \(t.index)’s (\(t.refs) passages)")
                    }
                }
                .padding(.horizontal)
            }
            if byMeaning {
                Text("\(marks.count) highlights").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal).padding(.vertical, 6)
                    .accessibilityIdentifier("search.count")
            } else { countLine }
            if searched.isEmpty {
                ScrollView { BibleSearchHelp(pick: tryExample).padding() }
            } else {
                List {
                    if byMeaning {
                        ForEach(marks, id: \.uid) { mark in HighlightCard(mark: mark) }
                    } else {
                        if answer.searched.isEmpty {
                            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking…").font(.caption).foregroundStyle(.secondary) }
                        } else if Self.bibleOnly(answer.searched) {
                            Text("OR and left-out words search only the Bible.").font(.caption).foregroundStyle(.secondary)
                        } else if !answer.notes.isEmpty {
                            AnyView(notesSection)
                        }
                        // Your handwriting, beside Your notes (lane N6), obeying Where.
                        if !answer.searched.isEmpty, !Self.bibleOnly(answer.searched) {
                            AnyView(HandwritingSearchGroup(query: Library.query(answer.searched).notesQuery, whereBook: answer.place, opened: leave, showAll: { allHandwriting = $0 }))
                        }
                        // The verses and notes close in meaning (on iPhone and iPad too, once the model has come from the Mac).
                        if Meaning.available { MeaningResults(query: searched, verses: true, limit: 5, origin: .search, opened: { leave() }) }
                        if !answer.searched.isEmpty, !Self.bibleOnly(answer.searched), answer.inSermons.total > 0 {
                            AnyView(SermonsSearchGroup(found: answer.inSermons, typed: Library.query(answer.searched).notesQuery, opened: leave))
                        }
                        if !answer.searched.isEmpty, !Self.bibleOnly(answer.searched), model.classicBooks.isAvailable { AnyView(booksSection) }
                        if !answer.hits.isEmpty { AnyView(bibleSection) }
                    }
                }
            }
        }
        .sheetSize(minWidth: 460, minHeight: 420)
        // A List section can be recycled when the keyboard or a rotation changes its viewport.
        // All belongs to Search, so that recycling cannot dismiss the sheet it just opened.
        .sheet(item: $allHandwriting) { request in
            HandwritingAllResults(query: request.query, whereBook: request.whereBook, opened: leave)
        }
        // Every group on a worker after the words are asked: in the body they ran at every redraw, on the
        // main actor (lane reader-fixes, wol-1015-library-body-queries).
        .task(id: searches) {
            let words = searched, named = Self.topicWords(searched), asked = searches, place = place
            guard !words.isEmpty, searches != answeredSearch else { return }
            if byMeaning { answer = Answer(searched: words, place: place); topics = []; answeredSearch = asked; return }
            FeatureUse.count(.searchBible)
            let (library, open, books, vault, sermons) = (model.library, model.openLibrary, model.classicBooks, model.vault, model.sermons)
            let scope = Library.Scope(place), only = Self.bibleOnly(words), filter = notesFilter(words, place)
            await LatestSearch.run(after: .zero, {
                async let verses = LatestSearch.onWorker { (library.search(words, scope: scope), library.bookCounts(words, scope: scope)) }
                async let found = named.count >= 3 ? open.topicsNamed(named, limit: 6) : []
                async let inBooks = !only && books.isAvailable ? LatestSearch.onWorker { InsideBooks.search(filter.query, books: books, vault: vault, limit: Self.booksMost) } : []
                async let inSermons = only ? SermonSearch.Found() : SermonSearchPage.search(filter.query, from: "", vault: vault, sermons: sermons, most: 3)
                let notes: (hits: [AskHit], total: Int) = only ? ([], 0) : model.searchNotes(filter, limit: 5)
                let v = await verses
                return (Answer(searched: words, place: place, hits: v.0.hits, total: v.0.total,
                               books: v.1.map { OriginalSearch.BookCount(book: $0.book, count: $0.count) },
                               notes: notes.hits, noteTotal: notes.total, inBooks: await inBooks, inSermons: await inSermons), await found)
            }) { phase in
                if case .found(let found) = phase {
                    (answer, topics, answeredSearch) = (found.0, found.1, asked)
                    more = []
                    allBooks = false
                }
            }
        }
    }

    /// The most the books' search brings back here.
    static let booksMost = 20

    private func tryExample(_ example: String) {
        query = example
        search()
    }

    // MARK: Where, and how to search

    /// The notes list's Book choices (W1-67): All books, the testaments, the groups, the book being
    /// read, every book. Narrows the Bible and your notes; the help beside it.
    private var whereRow: some View {
        let reading = model.location.book
        return HStack(spacing: 8) {
            Picker("Where", selection: Binding(get: { place }, set: { place = $0; if !query.isEmpty { search() } })) {
                Text("All books").tag("")
                Text("Old Testament").tag("ot")
                Text("New Testament").tag("nt")
                ForEach(NoteFilter.groups, id: \.name) { Text($0.name).tag("group:" + $0.name) }
                Text("Books outside the 66").tag("other")
                Divider()
                if model.books.contains(where: { $0.name == reading }) { Text(reading).tag(reading) }
                ForEach(model.books.filter { $0.name != reading }) { Text($0.name).tag($0.name) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("search.where")
            .help("Where the Bible and your notes are searched")
            if let problem = read.problem, !answer.searched.isEmpty {
                Label(problem, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(Theme.accent)
                    .lineLimit(2)
                    .accessibilityIdentifier("search.problem")
            }
            Spacer(minLength: 4)
            Button { helpShown.toggle() } label: { Image(systemName: "questionmark.circle") }
                .buttonStyle(.borderless)
                .accessibilityLabel("How to search")
                .accessibilityIdentifier("search.help")
                .popover(isPresented: $helpShown) {
                    BibleSearchHelp(pick: { helpShown = false; tryExample($0) })
                        .padding()
                        .frame(maxWidth: 380, alignment: .leading)
                        .presentationCompactAdaptation(.popover)
                }
        }
        .padding(.horizontal)
    }

    static func placeName(_ place: String) -> String {
        switch place {
        case "": "All books"
        case "ot": "the Old Testament"
        case "nt": "the New Testament"
        // A group of one book (Acts, Revelation) is the book; "&" reads as "and" in a sentence.
        case let g where g.hasPrefix("group:"):
            ["Acts", "Revelation"].contains(String(g.dropFirst(6))) ? String(g.dropFirst(6))
                : "the " + g.dropFirst(6).replacingOccurrences(of: "&", with: "and")
        default: place
        }
    }

    /// How many verses, in how many books (or where), at the top (W1-14), for the answer shown (the last
    /// answer stays while a newer search looks); what to do when there are none.
    private var countLine: some View {
        let text: String
        let place = answer.place
        if searched.isEmpty {
            text = "All the words must be in one verse"
        } else if answer.searched.isEmpty {
            text = "Looking…"
        } else if answer.total == 0 {
            text = read.expression.isEmpty ? "Nothing to look for" : "No verse \(place.isEmpty ? "" : "in \(Self.placeName(place)) ")has all of these words"
        } else {
            let books = answer.books.count
            text = "\(answer.total) verse\(answer.total == 1 ? "" : "s"), "
                + (place.isEmpty ? "in \(books) book\(books == 1 ? "" : "s")" : "in \(Self.placeName(place))")
        }
        return Text(text)
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal).padding(.vertical, 6)
            .accessibilityIdentifier("search.count")
    }

    // MARK: The groups

    /// Your notes holding every word (W1-76), the newest first; all of them in All notes.
    private var notesSection: some View {
        Section {
            ForEach(Array(answer.notes.enumerated()), id: \.offset) { i, hit in
                Button {
                    let model = model
                    let source = AskSource(number: i + 1, target: hit.target, kind: hit.kind, heading: hit.heading, detail: hit.detail, text: hit.text)
                    leave()
                    DispatchQueue.main.async { _ = AskMyNotes.open(source, in: model) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(hit.kind) · \(hit.heading)").font(.caption.bold()).foregroundStyle(ContentKind.note.color)
                        Text(hit.text).font(.callout).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search.note.\(i)")
            }
            if answer.noteTotal > answer.notes.count {
                Button("All \(answer.noteTotal) in Notes") {
                    let model = model, filter = notesFilter(answer.searched, answer.place)
                    leave()
                    DispatchQueue.main.async { _ = model.showAllNotes(filter) }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("search.allNotes")
            }
        } header: {
            Text("Your notes")
        }
    }

    /// The words inside the classic books and his vault's books (InsideBooks): four, then all it
    /// found; the Library's own Inside the books a tap away.
    private var booksSection: some View {
        let shown = allBooks ? answer.inBooks : Array(answer.inBooks.prefix(4))
        return Section {
            if answer.inBooks.isEmpty {
                Text("Nothing in the books has those words.").font(.caption).foregroundStyle(Theme.muted)
            }
            ForEach(shown) { f in
                Button {
                    leave()
                    let model = model
                    DispatchQueue.main.async {
                        switch f.opens {
                        case .classic(let book, let ord, let block): model.openClassic(book, ord: ord, block: block)
                        case .vault(let opening): model.vaultOpening = opening
                        }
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
            if !allBooks, answer.inBooks.count > 4 {
                // Each books' search stops at `booksMost`: the Library's Inside the books has them all.
                Button("Show \(answer.inBooks.count - 4)\(answer.inBooks.count >= Self.booksMost ? "+" : "") more") { allBooks = true }
                    .buttonStyle(.borderless)
            }
            Button("Search the Library for “\(answer.searched)”") {
                let model = model, words = Library.query(answer.searched).notesQuery
                leave()
                DispatchQueue.main.async {
                    model.libraryFilter.text = words
                    model.libraryInsideAsked = true
                    model.openLibrary()
                    // Taken by the Library page as it shows; never left for a later, unrelated opening.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.libraryInsideAsked = false }
                }
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("search.library")
        } header: {
            Text("Inside the books")
        }
    }

    private var bibleSection: some View {
        let shown = answer.hits + more
        let place = answer.place
        let book = place.isEmpty || place == "ot" || place == "nt" || place.hasPrefix("group:") ? nil : place
        return Section {
            if answer.books.count > 1 || book != nil {
                OriginalBooksChart(books: answer.books, chosen: book, id: "search", unit: "verse", tint: Theme.accent) { chosen in
                    self.place = place == chosen ? "" : chosen
                    search()
                }
            }
            ForEach(shown, id: \.self) { hit in verseRow(hit) }
            if shown.count < answer.total {
                Button(loadingMore ? "Looking…" : "Show \(min(50, answer.total - shown.count)) more of \(answer.total.formatted()) verses") {
                    loadMore(after: shown.count)
                }
                .buttonStyle(.borderless)
                .disabled(loadingMore)
                .accessibilityIdentifier("search.more")
            }
        } header: {
            Text("The Bible")
        }
    }

    /// A verse found: a tap goes there; a long press (iPhone, iPad) peeks at it in its passage first.
    private func verseRow(_ hit: Library.Hit) -> some View {
        let passage = PassageRef(book: hit.book, chapter: hit.chapter, verse: hit.verse)
        let row = Button {
            model.show(passage, from: .search)
            leave()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(hit.book) \(hit.chapter):\(hit.verse)").font(.caption.bold()).foregroundStyle(Theme.accent)
                Text(lit(hit)).font(.reading(15))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(iOS)
        let model = model
        return row.contextMenu {
            Button { model.show(passage, from: .search); leave() } label: { Label("Open", systemImage: "arrow.right.circle") }
        } preview: {
            PassagePreview(target: PassageLinks.Target(passage: passage, version: nil),
                           controls: PassagePreviewControls(open: {}, newWindow: nil, close: {}, hover: { _ in }))
                .environment(model)
                .frame(width: 360)
        }
        #else
        return row
        #endif
    }

    // MARK: Doing

    /// The verse with the words FTS5 matched lit (its own highlight, so nothing is lit it didn't match).
    private func lit(_ hit: Library.Hit) -> AttributedString {
        var out = AttributedString(hit.text)
        for range in hit.lit {
            guard let r = Range(range, in: hit.text), let a = Range(r, in: out) else { continue }
            out[a].inlinePresentationIntent = .stronglyEmphasized
            out[a].foregroundColor = Theme.accent
        }
        return out
    }

    private func loadMore(after offset: Int) {
        guard !loadingMore else { return }
        loadingMore = true
        let words = searched, scope = Library.Scope(place), asked = searches, library = model.library
        Task {
            let page = await LatestSearch.onWorker { library.search(words, scope: scope, offset: offset).hits }
            loadingMore = false
            // A newer search, or Where chosen meanwhile: this page is another search's.
            guard asked == searches, answer.hits.count + more.count == offset else { return }
            more += page
        }
    }
}

/// How Search reads the Bible's words, with examples to try (laid out as OriginalSearchHelp is):
/// the empty search, and the "?" beside Where.
struct BibleSearchHelp: View {
    let pick: (String) -> Void
    private let ways: [(String, String)] = [
        ("Words", "grace faith: verses with every word"),
        ("A phrase", "\"the lord is my shepherd\": the words together, in that order"),
        ("A prefix", "redeem*: redeem, redeemed, redeemer, redeems"),
        ("Either", "faith OR trust (or: faith or trust)"),
        ("Leave out", "love -money, or love NOT money"),
        ("Where", "the menu under the field: a testament, a group of books or one book"),
    ]
    /// Plain words, each finding verses in NASB95 (checked 2026-10-29 with `wol bible`: 11, 1, 102, and
    /// "belief", found in none, replaced by "trust").
    static let examples = ["grace faith", "\"the lord is my shepherd\"", "redeem*", "faith OR trust", "love -money"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The Bible, your notes and the books, by their words. OR and left-out words search only the Bible; Where narrows the Bible and your notes.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ways, id: \.0) { way in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(way.0).font(Theme.label).foregroundStyle(Theme.ink)
                        Text(way.1).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Try").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
            FlowLayout(spacing: 6) {
                ForEach(Self.examples, id: \.self) { example in
                    Button { pick(example) } label: { Chip(text: example) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search.example.\(example)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(macOS)
/// The window toolbar with no title and no background, so the strips stand in its place and the
/// traffic lights stay over them (RootView). Before macOS 15, a clear background only.
private struct ClearWindowToolbar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.toolbar(removing: .title).toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content.toolbarBackground(.hidden, for: .windowToolbar)
        }
    }
}
#endif

/// A verse number, for a sheet about one verse.
struct VerseNumber: Identifiable {
    var verse: Int
    var id: Int { verse }
}
