import SwiftUI

// The pages that were sheets, drawn in their tabs (Model/TabPages.swift, lane Every tab). The views
// are the sheets' own; in a tab (`inTab`) they leave out Done (the tab's × closes it, Back takes a
// pushed page out) and their least sheet size (the tile gives the size). A page that leads to others
// (a Library page, a word study, a vault document) is in a stack of its own, with Back above it on
// the Mac, whose window has no toolbar row for the system's (decision 118).

/// One page's tab.
struct TabPageView: View {
    @Environment(AppModel.self) private var model
    let page: TabPage

    var body: some View {
        content
            .environment(\.inTab, true)
            .environment(\.pageTab, page.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.page)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .search: SearchTabPage()
        case .verseStory(let reference): VerseStoryView(reference: reference)
        case .unanchored(let reference): UnanchoredMarksView(reference: reference)
        case .clippings: ClippingsView()
        case .drafts: DraftsSheet()
        case .sermons: SermonShelfSheet()
        case .sermonScroll(let uid): SermonBoxTab(sermonUID: uid)
        case .leaf(let uid): LeafBoxTab(leafUID: uid)
        case .trash: TrashSheet()
        case .readiness: ReadinessSheet()
        case .myWords: MyWordsPage()
        case .askNotes: AskMyNotesSheet()
        case .manuscripts: ManuscriptsList()  // w1-writing
        case .manuscript(let uid): ManuscriptPage(uid: uid)
        case .sermonPreps: SermonPrepShelf()
        case .sermonPrep(let uid): SermonPrepPage(uid: uid)
        case .vault: VaultBrowser()
        case .vaultDocument(let id, let at, let block): PageTabStack(id: page.id) { push in
            VaultDocumentPage(opening: .init(id: id, at: at, clippingBlock: block), follow: { push($0) }, close: {})
        }
        // As it was asked for (a clipping's lexicon card to scroll to isn't kept in the tab's id).
        case .reference(let item): PageTabStack(id: page.id) { _ in
            ReferencePage(item: model.studiedLast.flatMap { $0.kind == item.kind && $0.id == item.id ? $0 : nil } ?? item, close: {})
        }
        case .library(let p): PageTabStack(id: page.id) { _ in LibraryPageView(page: p, close: {}, inTab: true) }
        case .about(let source): PageTabStack(id: page.id) { _ in LibraryWorkPage(source: source) }
        case .column(let id): ColumnTabPage(id: id)
        case .word: WordTabPage()
        case .passage(let link): PassageTabPage(id: page.id, link: link)
        // Lane w1-lesson
        case .lessons: LessonsPage()
        case .lesson(let uid): LessonPage(lessonUID: uid)
        // Lane journal: the list of journal days (a day's own page is a `sermonScroll`, above).
        case .journal: JournalPage()
        // Lane faster-stats: what the behaviours on his journal days show.
        case .fasterStats: FasterStatsPage()
        case .facsimile(let id, let start):
            if let work = Facsimiles.shared.work(id) {
                FacsimileReader(work: work, start: start, close: {})
            } else {
                Text("That scanned book isn’t on this device yet.").foregroundStyle(Theme.muted).padding()
            }
        }
    }
}

/// One of the column's things as a tab (lane Every tab, E3; App/ColumnTabs.swift): a commentary's
/// column, Every work, his handwriting or a sermon's outline, each the column's own view. A linked one
/// keeps the verse being read at its top (the reader follows the Bible for it while it's in front).
struct ColumnTabPage: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var adding: BesideChooser?

    var body: some View {
        let linked = model.isBesideLinked(id)
        content(linked: linked)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.sheet)
            // Where it shows, as an element of its own behind it (an identifier on the page would
            // replace its own, Every work's "every-work"): "column.<id>".
            .background {
                Color.clear
                    .accessibilityElement()
                    .accessibilityLabel("Showing: \(model.besideTabTitle(id))")
                    .accessibilityIdentifier("column." + id)
            }
    }

    @ViewBuilder private func content(linked: Bool) -> some View {
        if HandwritingColumn.parse(id) != nil {
            HandwritingReader(column: id, close: { model.closeColumnTab(id) })
        } else if let uid = OutlineColumn.parse(id) {
            OutlineReader(uid: uid, close: { model.closeColumnTab(id) })
        } else if id == EveryWork.columnID {
            // The verse's cross references at the top (lane Cross refs in the column), then every work.
            WithColumnCrossRefs(place: model.crossRefsPlace(linked: linked)) {
                ObserveFirstGate {  // w1-inductive: Observe first
                EveryWorkStack(place: everyWorkPlace(linked: linked), beside: true, oneWork: {
                    model.replaceColumnTab(id, with: AppModel.usualCommentary)
                })
                }
            }
        } else if id == VerseByVerse.columnID {
            // Your works through the chapter, verse by verse (lane Verse by verse).
            ObserveFirstGate {  // w1-inductive: Observe first
            VerseByVerseColumn(focus: linked ? model.readingVerse : model.selection?.start, oneWork: {
                model.replaceColumnTab(id, with: AppModel.usualCommentary)
            }, everything: {
                // Everything alongside, in front in this tile: his works through the chapter stay a
                // tab away (lane Everything beside; never in this tab's place).
                FeatureUse.count(.everyWorkEverything)
                AppModel.viewDefaults.set(EveryWork.Mode.everything.rawValue, forKey: "verseColumnModeBeside")
                if model.tiles.contains(TabPage.column(EveryWork.columnID).id) {
                    model.revealColumnTab(EveryWork.columnID)
                } else if let tile = model.tiles.tile(holding: TabPage.column(id).id)?.id {
                    model.openColumnTab(EveryWork.columnID, in: tile)
                }
            }, accessory: AnyView(BesideAddMenu(adding: $adding)))
            }
        } else {
            // The verse's cross references at the top (lane Cross refs in the column), then the
            // commentary; the column's + at its head's end: another commentary, a second side by
            // side, Every work.
            WithColumnCrossRefs(place: model.crossRefsPlace(linked: linked)) {
            ObserveFirstGate(holds: ObserveFirst.holdsBack(column: id)) {  // w1-inductive: Observe first
            BesideColumn(source: id, focus: linked ? model.readingVerse : model.selection?.start, choose: { chosen in
                model.replaceColumnTab(id, with: chosen)
                if !chosen.hasPrefix("vault-"), chosen != Sermons.preached.id { AppModel.viewDefaults.set(chosen, forKey: "nativeCommentary") }
            }, accessory: AnyView(BesideAddMenu(adding: $adding)), everyWork: {
                // The cards, not At a glance: he asked for every work (Codex, Commentary order round 1).
                AppModel.viewDefaults.set("every", forKey: "verseColumnModeBeside")
                if model.tiles.contains(TabPage.column(EveryWork.columnID).id) { model.revealColumnTab(EveryWork.columnID) } else { model.replaceColumnTab(id, with: EveryWork.columnID) }
            }, verseByVerse: {
                if model.tiles.contains(TabPage.column(VerseByVerse.columnID).id) { model.revealColumnTab(VerseByVerse.columnID) } else { model.replaceColumnTab(id, with: VerseByVerse.columnID) }
            }, everything: {
                // The whole library on these verses: Every Source's third mode, in this tab's place
                // (or its own tab brought forward), as Every source's chip does (lane Everything beside).
                FeatureUse.count(.everyWorkEverything)
                AppModel.viewDefaults.set(EveryWork.Mode.everything.rawValue, forKey: "verseColumnModeBeside")
                if model.tiles.contains(TabPage.column(EveryWork.columnID).id) { model.revealColumnTab(EveryWork.columnID) } else { model.replaceColumnTab(id, with: EveryWork.columnID) }
            })
            }
            }
        }
    }

    /// The verses Every work is on: those selected, else the verse being read (linked), else the first.
    private func everyWorkPlace(linked: Bool) -> VersePlace {
        let book = model.location.book, chapter = model.location.chapter
        if let s = model.selection { return VersePlace(book: book, chapter: chapter, start: s.start, end: s.end) }
        let verse = (linked ? model.readingVerse : nil) ?? 1
        return VersePlace(book: book, chapter: chapter, start: verse, end: verse)
    }
}

/// The word tapped in the Bible, with its Greek or Hebrew sentence (decision 108's word beside the
/// text, as a tab): each tap turns it to the new word.
struct WordTabPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let word = model.wordBeside {
            // (The card names itself "wordBeside" in this style: an identifier here would replace its own.)
            WordBesidePanel.panel(word, model: model)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "character.book.closed").font(.largeTitle).foregroundStyle(Theme.muted)
                Text({
                    #if os(macOS)
                    "Click a word in the Bible: its Greek or Hebrew shows here, following each click."
                    #else
                    "Tap a word in the Bible: its Greek or Hebrew shows here, following each tap."
                    #endif
                }())
                    .font(.callout).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                Button("Words in a Card Instead") {
                    model.wordsBeside = false
                    model.closeWordTab()
                }
                .buttonStyle(.borderless)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A cross reference in the tile to the Bible's right (lane Cross-reference tabs): the reference
/// preview at the tab's size, its whole chapter with the reference washed and scrolled to. Open goes
/// there in the Bible (Back returns); the tab stays until its ×.
struct PassageTabPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.passageLinks) private var passageLinks
    let id: String
    let link: String

    var body: some View {
        if let target = PassageLinks.target(of: link) {
            let model = model
            PassagePreview(target: target, controls: PassagePreviewControls(
                open: { model.goToPassage(target.passage) },
                newWindow: passageLinks.newWindow.map { open in { open(target) } },
                close: {},
                hover: { _ in }), section: true, inTab: true,
                follow: { inner in model.openPassageTab(inner, in: model.tiles.tile(holding: id)?.id) },
                turn: { model.turnPassageTab(id, by: $0) }, setBible: { model.setPassageTabBible(id, $0) })
                .id(link)
        } else {
            Text("That passage couldn’t be read.").foregroundStyle(Theme.muted).padding()
        }
    }
}

/// Search as a tab: the Bible and your notes, the Greek and Hebrew (the sheet that was its own), or sermons.
private struct SearchTabPage: View {
    @Environment(AppModel.self) private var model

    private enum Scope { case bible, original, sermons }
    private var scope: Binding<Scope> {
        Binding(get: { model.sermonScope != nil ? .sermons : model.originalScope != nil ? .original : .bible }, set: { chosen in
            model.originalScope = chosen == .original ? (model.originalScope ?? .init(query: "")) : nil
            model.sermonScope = chosen == .sermons ? (model.sermonScope ?? .init(query: "")) : nil
        })
    }

    private var scopes: some View {
        Picker("Search", selection: scope) {
            Text("The Bible and your notes").tag(Scope.bible)
            Text("The Greek and Hebrew").tag(Scope.original)
            Text("Sermons").tag(Scope.sermons)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Three segments where they fit; in a narrow tile a menu with the same words.
            ViewThatFits(in: .horizontal) {
                scopes.pickerStyle(.segmented).fixedSize()
                scopes.pickerStyle(.menu).fixedSize()
            }
            .frame(maxWidth: .infinity)
            .labelsHidden()
            .padding(.horizontal).padding(.top, 10)
            .accessibilityIdentifier("search.scope")
            if let opening = model.sermonScope {
                SermonSearchPage(opening: opening)
            } else if let opening = model.originalScope {
                OriginalSearchSheet(opening: opening, study: { lemma in model.study(lemma.strong, original: lemma.lemma) })
                    .id("\(opening.id)#\(model.originalAsks)")
            } else {
                SearchSheet()
            }
        }
    }
}

/// A page that leads to others, in a stack of its own: a Library page, a word, a vault document, and
/// what they open (another page, a word, a person, a work's About page), each with Back.
struct PageTabStack<Root: View>: View {
    @Environment(AppModel.self) private var model
    /// The tab's id: its stack is the model's (`pagePaths` / `pageStacks`), so a page opened from elsewhere while
    /// this tab is in front goes into it (AppModel.pushIntoFrontPage).
    let id: String
    @ViewBuilder let root: (@escaping (AnyHashable) -> Void) -> Root

    private var path: Binding<NavigationPath> {
        Binding(get: { model.pagePaths[id] ?? NavigationPath() }, set: { model.pagePaths[id] = $0 })
    }

    private var stack: [AnyHashable] { model.pageStacks[id] ?? [] }

    private var hasPushed: Bool {
        #if os(macOS)
        return !stack.isEmpty
        #else
        return !path.wrappedValue.isEmpty
        #endif
    }

    private func push<V: Hashable>(_ value: V) {
        model.pagePaths[id, default: NavigationPath()].append(value)
        model.pageStacks[id, default: []].append(AnyHashable(value))
    }

    /// Preserves concrete route types when pushing through the type-erased `root` closure so
    /// iOS/iPadOS `NavigationStack.navigationDestination(for:)` matches the destination type.
    private func pushBoxed(_ value: AnyHashable) {
        switch value.base {
        case let v as OpenLibrary.Page: push(v)
        case let v as ReferenceData.Item: push(v)
        case let v as WordPlace: push(v)
        case let v as OutlinePlace: push(v)
        case let v as VaultData.Opening: push(v)
        case let v as LibraryRoute: push(v)
        default: push(value)
        }
    }

    var body: some View {
        Group {
            #if os(macOS)
            // Keep pushed pages in a ZStack (like LibraryTabView.steps) instead of a nested
            // NavigationStack so macOS doesn't hijack the tiles layout or toolbar chrome.
            let depth = stack.count
            ZStack {
                root(pushBoxed).modifier(BeneathStep(beneath: depth > 0))
                ForEach(Array(stack.enumerated()), id: \.offset) { i, step in
                    stepView(step).id(step).modifier(BeneathStep(beneath: i < depth - 1))
                }
            }
            #else
            NavigationStack(path: path) {
                root(pushBoxed)
                    .navigationDestination(for: OpenLibrary.Page.self) { page in
                        switch page {
                        // A reader work's page goes to its reader tab (decision 115).
                        case .book, .sermon: ReaderRoute(page: page) { pop() }
                        default: LibraryPageView(page: page, close: { pop() }, inTab: true)
                        }
                    }
                    .navigationDestination(for: ReferenceData.Item.self) { ReferencePage(item: $0, close: { pop() }) }
                    .navigationDestination(for: WordPlace.self) { p in
                        ReferencePage(item: .init(kind: .word, id: p.strong, name: p.original), at: p.at, close: { pop() })
                    }
                    .navigationDestination(for: OutlinePlace.self) { p in ClauseOutlinePage(place: p, close: { pop() }) }
                    .navigationDestination(for: VaultData.Opening.self) { o in
                        VaultDocumentPage(opening: o, follow: { push($0) }, close: { pop() })
                    }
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
            #endif
        }
        .environment(\.libraryPushes, false) // Its own stack, even when shown over the Library tab.
        .environment(\.pagePush, PagePush(page: { push($0) }, word: { item, at in model.openWordLink(item, at: at, from: id) }))
        // A reused look-up tab's Back: the look-up it was before (lane TABS, W1-25), when no page is
        // pushed in it; on the iPad too, whose pushed pages have the system's Back.
        .safeAreaInset(edge: .top, spacing: 0) {
            if !hasPushed, let before = model.lookUpBack[id]?.last {
                HStack(spacing: 0) {
                    Button { model.lookUpGoBack(id) } label: {
                        Label("Back to \(TabPage(id: before).map(model.title(of:)) ?? "the look-up before")", systemImage: "chevron.left")
                            .font(.callout.weight(.medium)).lineLimit(1)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("lookUp.back")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(minHeight: 30)
                .background(Theme.deskStyle)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
            }
        }
        #if os(macOS)
        // Back, while a page is pushed (no toolbar row for the system's, decision 118).
        .safeAreaInset(edge: .top, spacing: 0) {
            if hasPushed {
                HStack(spacing: 0) {
                    Button { pop() } label: { Label("Back", systemImage: "chevron.left").font(.callout.weight(.medium)) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("page.back")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(height: 30)
                .background(Theme.deskStyle)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
            }
        }
        #endif
    }

    #if os(macOS)
    @ViewBuilder private func stepView(_ step: AnyHashable) -> some View {
        switch step.base {
        case let page as OpenLibrary.Page:
            switch page {
            case .book, .sermon: ReaderRoute(page: page) { pop() }
            default: LibraryPageView(page: page, close: { pop() }, inTab: true)
            }
        case let item as ReferenceData.Item:
            ReferencePage(item: item, close: { pop() })
        case let p as WordPlace:
            ReferencePage(item: .init(kind: .word, id: p.strong, name: p.original), at: p.at, close: { pop() })
        case let p as OutlinePlace:
            ClauseOutlinePage(place: p, close: { pop() })
        case let o as VaultData.Opening:
            VaultDocumentPage(opening: o, follow: { push($0) }, close: { pop() })
        case let route as LibraryRoute:
            switch route {
            case .about(let source): LibraryWorkPage(source: source)
            case .facsimile(let id):
                if let work = Facsimiles.shared.work(id) {
                    FacsimileReader(work: work, start: nil, close: { pop() })
                } else {
                    Text("That scanned book isn’t on this device yet.").foregroundStyle(Theme.muted)
                }
            }
        default:
            EmptyView()
        }
    }
    #endif

    private func pop() {
        if !path.wrappedValue.isEmpty { path.wrappedValue.removeLast() }
        if var s = model.pageStacks[id], !s.isEmpty {
            s.removeLast()
            model.pageStacks[id] = s
        }
    }
}
