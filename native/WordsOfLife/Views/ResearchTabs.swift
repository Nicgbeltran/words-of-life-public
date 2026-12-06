import SwiftUI

// The research tabs of the study column (docs/redesign.md › The study column; decision 80):
// Cross refs, Commentary, Context and Words under Your writing (Cross refs first and chosen at
// first, the Greek and Hebrew last, since 2026-10-16), each with its count and what it holds, the
// chosen one marked in its kind's colour, and each keeping its own source and place: going to
// Words and back finds Barnes where he was. What they show is what the notes pane showed
// under the chapter's notes before the redesign (ChapterStudySections, the library's tabs, the
// pictures and hymns), re-homed. The column's state is Model/StudyColumn.swift.

extension ResearchTab {
    /// The kind it holds, whose colour marks the tab and what's in it.
    var kind: ContentKind {
        switch self {
        case .commentary: .commentary
        case .words: .original
        case .crossrefs: .crossReference
        case .context: .context
        }
    }

    /// The section of the notes pane it took over (VerseStudyStrip's ids).
    var section: String {
        switch self {
        case .commentary: VerseStudyStrip.library
        case .words: VerseStudyStrip.words
        case .crossrefs: VerseStudyStrip.crossrefs
        case .context: "study-context"
        }
    }
}

/// The tab bar and the tab showing, filling the column under Your writing. A tab once shown stays
/// alive, hidden, while another shows, so each keeps its scroll and its word study; on the Theme's
/// sheet, the colour of a source read in full.
struct ResearchTabs: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace?

    var body: some View {
        let column = model.studyColumn
        VStack(spacing: 0) {
            ResearchTabBar(place: place)
            ZStack(alignment: .top) {
                ForEach(ResearchTab.shown) { tab in
                    let showing = tab == column.tab
                    if showing || column.visited.contains(tab) {
                        page(tab)
                            .opacity(showing ? 1 : 0)
                            .allowsHitTesting(showing)
                            .accessibilityHidden(!showing)
                            .zIndex(showing ? 1 : 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.sheet)
        }
    }

    @ViewBuilder private func page(_ tab: ResearchTab) -> some View {
        switch tab {
        // w1-inductive: Observe first holds the commentary back while a study observes.
        case .commentary: ObserveFirstGate { CommentaryInFull(place: place) }
        case .words: WordsResearch(place: place)
        case .crossrefs: CrossRefsResearch(place: place)
        case .context: ContextResearch(place: place)
        }
    }
}

/// The four tabs in a row, each with its mark, name, count and what it holds ("Gen 50:20 +22",
/// "Barnes · 8:28", people, places, hymns and pictures, "προέγνω +2"), the chosen one standing on
/// the sheet with its kind's colour along its top. They keep the study strip's identifiers.
struct ResearchTabBar: View {
    @Environment(AppModel.self) private var model
    /// The Commentary tab's work, which its label names.
    @AppStorage("nativeCommentary") private var chosen = "tyndale"
    let place: VersePlace?
    /// Told the section a tab holds once it's chosen (VerseStudyStrip's ids).
    var jump: (String) -> Void = { _ in }

    var body: some View {
        let column = model.studyColumn
        let summary = model.researchSummary(place, commentary: chosen)
        HStack(spacing: 0) {
            ForEach(ResearchTab.shown) { tab in
                let holds = detail(tab, summary)
                ResearchTabButton(tab: tab, count: summary.count(tab), detail: holds.text, spoken: holds.spoken,
                                  chosen: column.tab == tab, first: tab == ResearchTab.shown.first) {
                    column.tab = tab
                    jump(tab.section)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.desk)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
    }

    /// What a tab holds, as its second line and as VoiceOver reads it.
    private func detail(_ tab: ResearchTab, _ s: ResearchSummary) -> (text: Text, spoken: String) {
        switch tab {
        case .commentary:
            let line = place == nil ? "Select a verse" : s.commentary.isEmpty ? "None here" : s.commentary
            return (Text(line), line)
        case .words:
            guard !s.word.isEmpty else {
                let line = place == nil ? "Greek, Hebrew" : "None here"
                return (Text(line), line)
            }
            return (Text(s.word).font(Theme.original(13)).foregroundStyle(ContentKind.original.color), s.word)
        case .crossrefs:
            let line = place == nil ? "Select a verse" : s.crossref.isEmpty ? "None here" : s.crossref
            return (Text(line), line)
        case .context:
            var text = Text("")
            var spoken: [String] = []
            for (symbol, n, name) in [("person.2", s.people, "people"), ("mappin", s.places, "places"),
                                      ("music.note", s.hymns, "hymns"), ("photo", s.pictures, "pictures")] where n > 0 {
                text = text + Text(Image(systemName: symbol)) + Text("\(n) ")
                spoken.append("\(n) \(name)")
            }
            return spoken.isEmpty ? (Text("Library"), "the library") : (text, spoken.joined(separator: ", "))
        }
    }
}

/// One research tab: its mark, name and count over what it holds; when chosen, on the sheet with
/// its kind's colour along the top.
struct ResearchTabButton: View {
    let tab: ResearchTab
    let count: Int?
    let detail: Text
    let spoken: String
    let chosen: Bool
    /// The first tab draws no rule on its left.
    let first: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                // Narrow columns (the iPad's) drop the mark, then the count, before the name shrinks.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) { KindIcon(kind: tab.kind, size: 12); title; countText }
                    HStack(spacing: 4) { title; countText }
                    title.minimumScaleFactor(0.7)
                }
                detail.font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .padding(.horizontal, 9).padding(.top, 8).padding(.bottom, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(chosen ? Theme.sheet : Color.clear)
            .overlay(alignment: .top) {
                if chosen { Rectangle().fill(tab.kind.color).frame(height: 2.5) }
            }
            .overlay(alignment: .leading) {
                if !first { Rectangle().fill(Theme.rule).frame(width: 0.5) }
            }
            .overlay(alignment: .bottom) {
                if !chosen { Rectangle().fill(Theme.rule).frame(height: 0.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tab.title): \(spoken)")
        .accessibilityLabel("\(tab.title)" + (count.map { ", \($0)" } ?? "") + ": \(spoken)")
        .accessibilityIdentifier(tab.identifier)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var title: some View {
        Text(tab.title).font(Theme.label.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
    }

    @ViewBuilder private var countText: some View {
        if let count { Text("\(count)").font(Theme.small).monospacedDigit().foregroundStyle(Theme.muted) }
    }
}

/// A research tab's page: what it holds, scrolling, going to a section asked for from outside
/// (`StudyColumnState.scrollTarget`) when it has it.
struct ResearchPage<Content: View>: View {
    @Environment(AppModel.self) private var model
    var spacing: CGFloat = 18
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) { content }
                    .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.studyColumn.scrollTarget) { _, target in
                guard let target else { return }
                withAnimation { proxy.scrollTo(target, anchor: .top) }
            }
            .onAppear {
                // A tab opened to go somewhere in it: once its rows are there.
                guard let target = model.studyColumn.scrollTarget else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { proxy.scrollTo(target, anchor: .top) }
            }
        }
    }
}

/// What a tab will hold, said where it has nothing yet (no verses selected, nothing on them).
struct ResearchHint: View {
    /// "click" with a pointer, "tap" on the iPad and iPhone (lane reader-phone, W1-46).
    #if os(macOS)
    static let tapWord = "click"
    #else
    static let tapWord = "tap"
    #endif
    let kind: ContentKind
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            KindTile(kind: kind, size: 26)
            Text(text).font(.callout).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Words

/// The Words tab: the selected verses' Greek or Hebrew words, each with its gloss and your notes'
/// count, and where they differ (textual variants). On the Mac a word chosen opens its study here,
/// under a breadcrumb back (AppModel.study routes it while the column shows); on the iPad it opens
/// in the word study sheet as before.
struct WordsResearch: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace?

    var body: some View {
        words
    }

    private var words: some View {
        ResearchPage {
            if let place {
                OriginalWordsSection(place: place)
                variants(place)
            } else {
                ResearchHint(kind: .original, text: "Select a verse, or \(ResearchHint.tapWord) its number, for its Greek or Hebrew words, each opening its word study.")
            }
        }
    }

    /// Where the Hebrew or Greek differs on these verses (TextualVariantsViews.swift), NASB95's own
    /// notes on manuscripts with them while the verses are the chapter the reader has.
    @ViewBuilder private func variants(_ place: VersePlace) -> some View {
        if model.reference.variants.isAvailable {
            let found = model.reference.variants.passage(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
            let inReader = place.book == model.location.book && place.chapter == model.location.chapter
            let notes = inReader ? TextualVariantsPanel.nasbNotes(model, start: place.start, end: place.end) : []
            if !found.isEmpty || !notes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ZoneHeading("Textual variants", detail: place.name, kind: .original)
                    TextualVariantsPanel(book: place.book, chapter: place.chapter, start: place.start, end: place.end, found: found, nasbNotes: notes)
                }
                .id(VerseStudyStrip.variants)
            }
        }
    }
}

// MARK: - Cross refs

/// The Cross refs tab: the passages that speak to the selected verses with their words, then your
/// own links touching the chapter (and those your notes make by naming verses).
struct CrossRefsResearch: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace?
    /// Where the New Testament uses these verses (lane used-in-the-nt), read on a worker per place.
    @State private var uses: NTUsesRead?

    struct NTUsesRead {
        var place: VersePlace
        var found: OpenLibrary.NTUses?
    }

    var body: some View {
        ResearchPage {
            if let place {
                if let read = uses, read.place == place, let found = read.found { NTUsesRow(found: found) }
                CrossReferencesSection(place: place)
            } else {
                ResearchHint(kind: .crossReference, text: "Select a verse, or \(ResearchHint.tapWord) its number, for the passages that speak to it.")
            }
            // Your links (TodayView.swift's section, as the chapter's notes list had it).
            ChapterLinksSection()
        }
        .task(id: place) {
            guard let place else { return }
            let library = model.openLibrary
            let found = await LatestSearch.onWorker {
                library.ntUses(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
            }
            guard !Task.isCancelled else { return }
            uses = NTUsesRead(place: place, found: found)
        }
    }
}

// MARK: - Context

/// The Context tab: the people and places the chapter names, with its map and journeys; pictures
/// and hymns; then the rest of the library on the verses (translations, Spurgeon's sermons, classic
/// books, the fathers, topics, dictionaries, confessions, parallels), links to read them elsewhere
/// online, and your Obsidian vault, each a titled group that folds.
struct ContextResearch: View {
    @Environment(AppModel.self) private var model
    @AppStorage("nativeCommentary") private var chosen = "tyndale"
    let place: VersePlace?

    var body: some View {
        let book = place?.book ?? model.location.book, chapter = place?.chapter ?? model.location.chapter
        let s = model.researchSummary(place, commentary: chosen)
        ResearchPage(spacing: 0) {
            if model.reference.hasPeople {
                ContextGroup(id: "people", title: "People and places", symbol: "person.2", count: s.people + s.places) {
                    PeopleAndPlacesSection(book: book, chapter: chapter, place: place)
                }
            }
            FlowLayout(spacing: 8) {
                Button { model.openLibraryPage(.studyBoard(nil)) } label: {
                    Label("Study Board", systemImage: "rectangle.3.group")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("contextResearch.openStudyBoard")

                Button {
                    let s = place?.start ?? model.selection?.start ?? 1
                    let e = place?.end ?? model.selection?.end ?? s
                    model.openLibraryPage(.discourseArc(book: book, chapter: chapter, start: s, end: e))
                } label: {
                    Label("Discourse Arc", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("contextResearch.openDiscourseArc")

                Button {
                    model.openLibraryPage(.sermonReplay(model.sermonToWriteIn?.uid))
                } label: {
                    Label("Sermon Replay", systemImage: "waveform.and.mic")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("contextResearch.openSermonReplay")

                Button { model.openLibraryPage(.voiceCapture) } label: {
                    Label("Voice Note", systemImage: "mic.circle")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("contextResearch.openVoiceCapture")

                Button { model.openLibraryPage(.heatmap) } label: {
                    Label("Study Heatmap", systemImage: "square.grid.3x3.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("contextResearch.openHeatmap")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            if model.openLibrary.isAvailable || model.reference.hasAtlas {
                ContextGroup(id: "pictures", title: "Pictures", symbol: ContentKind.picture.symbol, count: s.pictures, kind: .picture) {
                    PicturesSection(book: book, chapter: chapter, place: place)
                }
            }
            if model.openLibrary.isAvailable {
                ContextGroup(id: "hymns", title: "Hymns", symbol: ContentKind.hymn.symbol, count: s.hymns, kind: .hymn) {
                    HymnsSection(book: book, chapter: chapter, place: place)
                }
            }
            if place == nil, model.classicBooks.isAvailable || model.sermons.isAvailable || model.vault.isAvailable {
                // No verses selected: where the library cites the chapter, or the whole book.
                ContextGroup(id: "library-everything", title: "Everything", symbol: LibrarySections.Tab.everything.icon, kind: .book) {
                    ChapterEverything(book: book, chapter: chapter)
                }
            }
            if let place {
                LibrarySections(place: place)
                ContextGroup(id: "online", title: "Elsewhere online", symbol: "arrow.up.right.square") {
                    // The same verses elsewhere online, free to read (links only).
                    FlowLayout {
                        ForEach(LinksOut.links(book: place.book, chapter: place.chapter, verse: place.start, end: place.end)) { link in
                            Link(destination: link.url) { Chip(text: link.title, icon: "arrow.up.right.square") }
                                .help(link.detail)
                        }
                    }
                }
                vault(place)
            } else {
                ResearchHint(kind: .context, text: "Select a verse, or \(ResearchHint.tapWord) its number, for what the library has on it: translations, sermons, books, the fathers, topics and more.")
                    .padding(.top, 14)
            }
        }
    }

    /// Your Obsidian vault's notes, sermons and books on the verses (VaultData.forPassage).
    @ViewBuilder private func vault(_ place: VersePlace) -> some View {
        if model.vault.isAvailable {
            let groups = model.vault.forPassage(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
            let total = groups.reduce(0) { $0 + $1.total }
            if total > 0 {
                ContextGroup(id: "vault", title: "Obsidian vault", symbol: "books.vertical", count: total, kind: .note) {
                    VaultOnVerses(groups: groups, place: place)
                }
            }
        }
    }
}

/// The vault's documents on the verses, a few of each kind until all are asked for.
struct VaultOnVerses: View {
    @Environment(AppModel.self) private var model
    let groups: [VaultData.Group]
    let place: VersePlace
    @State private var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(groups) { group in
                Text("\(group.name) \(group.total)").font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
                ForEach(group.items.prefix(all ? 40 : (group.id == "mine" ? 4 : 3))) { card in
                    HStack(alignment: .top) {
                        Button { model.vaultOpening = .init(id: card.id, at: card.at) } label: { VaultRow(card: card) }
                            .buttonStyle(.plain)
                        if let watch = card.watch {
                            Link(destination: watch) { Image(systemName: "play.circle") }
                                .help("Watch from \(card.at.map(VaultText.clock) ?? "the start") (YouTube)")
                        }
                    }
                }
            }
            if !all, groups.contains(where: { $0.items.count > ($0.id == "mine" ? 4 : 3) }) {
                Button("Show all") { all = true }.font(.caption).buttonStyle(.borderless)
            }
            Text("From your Obsidian vault, read only. Most sermon transcripts are machine captions; each sermon says how its own was made.")
                .font(.caption2).foregroundStyle(Theme.muted)
        }
        .onChange(of: place) { all = false }
    }
}

/// Which of the Context tab's groups are open, kept on this device as one line of ids.
enum ContextGroups {
    static let openKey = "studyColumnOpenGroups"
    /// Open the first time: what the chapter names and shows; the library's groups wait to be asked.
    static let openAtFirst = "people,pictures,hymns"

    static func isOpen(_ id: String, in line: String) -> Bool { line.split(separator: ",").contains { $0 == id } }

    static func opening(_ id: String, in line: String) -> String {
        isOpen(id, in: line) ? line : (line.isEmpty ? id : line + "," + id)
    }

    static func closing(_ id: String, in line: String) -> String {
        line.split(separator: ",").filter { $0 != id }.joined(separator: ",")
    }
}

/// A titled group in the Context tab: its mark, name and count, folding (the choice kept).
struct ContextGroup<Content: View>: View {
    let id: String
    let title: String
    let symbol: String
    var count: Int?
    var kind: ContentKind = .context
    @ViewBuilder let content: Content
    @AppStorage(ContextGroups.openKey) private var openGroups = ContextGroups.openAtFirst

    var body: some View {
        let open = ContextGroups.isOpen(id, in: openGroups)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                openGroups = open ? ContextGroups.closing(id, in: openGroups) : ContextGroups.opening(id, in: openGroups)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(Theme.faint)
                        .frame(width: 12)
                    Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(kind.color).frame(width: 18)
                    Text(title).font(Theme.label.weight(.semibold)).foregroundStyle(Theme.ink)
                    if let count, count > 0 { CountBadge(count: count) }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title + (count.map { $0 > 0 ? ", \($0)" : "" } ?? ""))
            .accessibilityHint(open ? "Folds this group" : "Shows this group")
            if open {
                content
                    .padding(.leading, 20)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
        .id(id)
    }
}

/// The Everything group with no verses selected: Chapter or Book (CitationSpread), the same scope
/// as with verses, Chapter standing in for Verses.
struct ChapterEverything: View {
    @AppStorage("everythingScope") private var scope = CitationSpread.Scope.verses.rawValue
    let book: String
    let chapter: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            EverythingScopePicker(scope: Binding(get: { scope == CitationSpread.Scope.book.rawValue ? scope : CitationSpread.Scope.chapter.rawValue },
                                                 set: { scope = $0 }), versesToo: false)
            CitationSpreadView(book: book, chapter: scope == CitationSpread.Scope.book.rawValue ? nil : chapter, scope: $scope)
        }
    }
}
