import SwiftUI

/// The Everything tab on the selected verses (Citations.swift): every work citing or explaining
/// them, kind by kind and work by work, each place opening where it is (a book at the section and
/// paragraph, a sermon, a vault document, a commentary or a writer's comments in their tabs).

struct EverythingTab: View {
    @Environment(AppModel.self) private var model
    @AppStorage("nativeStudyTab") private var tab = "everything"
    @AppStorage("nativeCommentary") private var commentary = "tyndale"
    /// The writer the Fathers tab opens at, for these verses ("Romans 8:28|Augustine of Hippo").
    @AppStorage("nativeFather") private var father = ""
    let place: VersePlace
    /// Given, for an off-screen render (DebugScene), instead of gathered when shown.
    var given: [Citations.Group]?
    /// Beside the text (Every Source on This Verse's Everything, lane Everything beside): its host
    /// gathers once per verse for At a glance and for this, and hands the groups on (nil while it
    /// gathers), so this never gathers again.
    var hosted = false
    var hostGroups: [Citations.Group]? = nil
    /// Groups shown whole, every work and every place (an At a glance card's All N), beside the
    /// ones he opened here.
    var opened: [String] = []
    /// Where a line opens when the host has its own places for a commentary and a father; nil
    /// (Notes › Context): the study column's Commentary and Fathers tabs.
    var hostGo: ((Citations.Open) -> Void)? = nil
    @State private var gathered: (place: VersePlace, groups: [Citations.Group])?
    /// Entries showing all their places, and groups showing all their entries.
    @State private var open: Set<String> = []
    /// Verses, Chapter or Book (CitationSpread.Scope), kept on this device.
    @AppStorage("everythingScope") private var scope = CitationSpread.Scope.verses.rawValue
    /// Under 430 points wide, as Every source counts a column narrow: each work's few lines are two lines, not three.
    @State private var narrow = false
    /// Few lines read since, by a work's first place, for the works of a group shown whole (the
    /// gathering reads only those shown first).
    @State private var later: [String: String] = [:]
    /// His recent commentary picks, which lead after his works (Every source's and At a glance's).
    @AppStorage("studyColumnRecentCommentaries") private var recent = ""
    /// Commentaries' lines read since, by entry id ("" when a work has none), for those shown that
    /// the gathering didn't read (All N, or his order changed).
    @State private var laterCommentaries: [String: String] = [:]

    /// His works, then his recent picks: the commentaries that lead.
    private var leading: [String] { model.commentaryOrder.leading(recent.split(separator: ",").map(String.init)) }

    /// Everything on these verses, from the readers the app holds.
    static func gather(_ model: AppModel, _ place: VersePlace, leading: [String] = []) -> [Citations.Group] {
        let sources = Citations.Sources(library: model.openLibrary, sermons: model.sermons, vault: model.vault, books: model.classicBooks,
                                        commentaries: model.commentaries(place.book, place.chapter, place.start, place.end),
                                        words: model.selectionWords(place.book, place.chapter, place.start, place.end),
                                        around: model.aroundWords(place.book, place.chapter, place.start, place.end),
                                        leading: leading)
        return Citations.gather(book: place.book, chapter: place.chapter, start: place.start, end: place.end, from: sources)
    }

    var body: some View {
        let waiting = hosted ? hostGroups == nil : gathered?.place != place
        let gatheredGroups = given ?? (hosted ? hostGroups ?? [] : gathered?.place == place ? gathered?.groups ?? [] : [])
        let whole = Set(opened)
        let showing = gatheredGroups.filter { whole.contains($0.id) || open.contains($0.id) }
        let groups = Citations.with(commentaries: laterCommentaries, Self.with(later, gatheredGroups))
        let leading = self.leading
        let commentaryLines = Citations.linesToRead(groups, whole: whole, open: open, leading: leading, read: laterCommentaries)
        VStack(alignment: .leading, spacing: 12) {
            if given == nil { EverythingScopePicker(scope: $scope) }
            if given == nil && scope != CitationSpread.Scope.verses.rawValue {
                CitationSpreadView(book: place.book, chapter: scope == CitationSpread.Scope.book.rawValue ? nil : place.chapter, scope: $scope)
            } else if given == nil && waiting {
                ProgressView().controlSize(.small)
            } else if groups.isEmpty {
                Text("Nothing in the library cites these verses.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(summary(groups)).font(.caption).foregroundStyle(.secondary)
                ForEach(groups) { group in
                    CitationGroupView(group: group, open: $open, whole: whole.contains(group.id), blurbLines: narrow ? 2 : 3,
                                      leading: group.id == "commentaries" ? leading : [],
                                      go: hostGo ?? go)
                        .id(Self.groupID(group.id))
                }
                Attribution("Gathered from the other tabs’ sources; each names its own licence there.")
            }
        }
        // The width it is given (a flexible frame first, so the lines never change what it measures).
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width < 430 } action: { narrow = $0 }
        .task(id: LaterLines(place: place, groups: showing.map(\.id), ready: !waiting)) {
            // A group shown whole: its other works' few lines, read on a worker.
            guard given == nil, !waiting, !showing.isEmpty else { return }
            let entries = showing.flatMap(\.entries).filter { e in e.items.first.map { later[$0.id] == nil } ?? false }
            let found = await Citations.linesLater(entries, library: model.openLibrary,
                                                   words: model.selectionWords(place.book, place.chapter, place.start, place.end),
                                                   around: model.aroundWords(place.book, place.chapter, place.start, place.end))
            guard !Task.isCancelled, !found.isEmpty else { return }
            later.merge(found) { old, _ in old }
        }
        .task(id: CommentaryLines(place: place, ids: commentaryLines, ready: !waiting)) {
            // The commentaries shown that have no line yet, read on a worker.
            guard given == nil, !waiting, !commentaryLines.isEmpty else { return }
            var found = await Citations.commentaryLinesLater(Set(commentaryLines), place: place, library: model.openLibrary)
            guard !Task.isCancelled else { return }
            for id in commentaryLines where found["commentary-\(id)"] == nil { found["commentary-\(id)"] = "" }
            laterCommentaries.merge(found) { old, _ in old }
        }
        .task(id: place) {
            later = [:]
            laterCommentaries = [:]
            guard given == nil else { return }
            // Hosted, the host gathered: only what he opened here starts again with the verses.
            guard !hosted else { open = []; return }
            // A moment after the verses settle (they change as he scrolls), then on a worker
            // (lane speed-audit, fix 3; this gathered on the main actor at once, every reader read).
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let groups = await Citations.gatherLater(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                     library: model.openLibrary,
                                                     words: model.selectionWords(place.book, place.chapter, place.start, place.end),
                                                     around: model.aroundWords(place.book, place.chapter, place.start, place.end),
                                                     leading: leading)
            guard !Task.isCancelled else { return }
            gathered = (place, groups)
            open = []
        }
    }

    /// A group's place in the list, for a host's scroll to it (All N).
    static func groupID(_ group: String) -> String { "everything-group-\(group)" }

    /// What the later read waits on: the verses, the groups shown whole, and the gathering done.
    private struct LaterLines: Hashable {
        var place: VersePlace
        var groups: [String]
        var ready: Bool
    }

    /// What the commentaries' later read waits on: the verses, the works still to read, the gathering done.
    private struct CommentaryLines: Hashable {
        var place: VersePlace
        var ids: [String]
        var ready: Bool
    }

    /// The groups with the few lines read since put in their places (`Citations.linesAt`).
    static func with(_ later: [String: String], _ groups: [Citations.Group]) -> [Citations.Group] {
        guard !later.isEmpty else { return groups }
        return groups.map { g in
            var g = g
            for i in g.entries.indices {
                guard let at = Citations.linesAt(g.entries[i]), let lines = later[g.entries[i].items[at].id] else { continue }
                g.entries[i].items[at].blurb = lines
            }
            return g
        }
    }

    /// "In 3 of your books, 6 classic books, 14 fathers, 41 commentaries…"
    private func summary(_ groups: [Citations.Group]) -> String {
        let parts = groups.map { g -> String in
            let n = g.entries.count
            switch g.id {
            case "mine": return g.total == 1 ? "1 of your own" : "\(g.total) of your own"
            case "books": return n == 1 ? "1 book" : "\(n) books"
            case "fathers": return n == 1 ? "1 church father" : "\(n) church fathers"
            case "commentaries": return n == 1 ? "1 commentary" : "\(n) commentaries"
            case "sermons": return g.total == 1 ? "1 sermon" : "\(g.total) sermons"
            case "confessions": return n == 1 ? "1 confession" : "\(n) confessions and catechisms"
            case "dictionary": return n == 1 ? "1 dictionary" : "\(n) dictionaries"
            default: return n == 1 ? "1 topical index" : "\(n) topical indexes"
            }
        }
        return "\(place.label) in " + parts.joined(separator: ", ") + "."
    }

    private func go(_ target: Citations.Open) {
        switch target {
        case .page(let page): model.libraryOpening = page
        case .vault(let opening): model.vaultOpening = opening
        case .commentary(let id):
            commentary = id
            tab = "commentary"
        case .fathers(let name):
            father = "\(place.label)|\(name)"
            tab = "fathers"
        }
    }
}

/// One kind of work: its works (or writers) in turn; the commentaries a line each, as At a glance's card.
struct CitationGroupView: View {
    let group: Citations.Group
    @Binding var open: Set<String>
    /// Shown whole from outside: every work, and every place of each (All N from At a glance).
    var whole = false
    /// How many lines each work's few lines take (lane Everything blurbs).
    var blurbLines = 3
    /// The commentaries that lead: his works, then his recent picks (`CommentaryOrder.Template.leading`).
    var leading: [String] = []
    let go: (Citations.Open) -> Void

    /// A commentary's row: a finger's on the iPad and the iPhone, the pointer's on the Mac.
    #if os(macOS)
    static let lineHeight: CGFloat = 28
    #else
    static let lineHeight: CGFloat = 44
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: group.icon).font(.caption).foregroundStyle(Theme.accent)
                Text(group.name).font(.callout.weight(.semibold))
                Text("\(group.entries.count)").font(.caption).foregroundStyle(.secondary)
            }
            if group.id == "commentaries" {
                // At a glance's card (lane Everything commentary card): a line each, his works first,
                // the first five, then All N; each opens the work (its card, or the Commentary tab).
                let all = whole || open.contains(group.id)
                let shown = all ? Citations.inHisOrder(group.entries, leading: leading) : Citations.firstCommentaries(group.entries, leading: leading)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { e in
                        CommentaryLineRow(name: e.name, short: e.short ?? e.name, line: e.blurb, count: e.count,
                                          size: CitationEntryView.blurbSize, height: Self.lineHeight,
                                          identifier: "everything-commentary-\(Citations.commentaryID(e) ?? e.id)") {
                            if !e.blurb.isEmpty { FeatureUse.count(.everythingBlurbOpen) }
                            e.open.map(go)
                        }
                    }
                }
                if group.entries.count > shown.count && !all {
                    Button("All \(group.entries.count)") { open.insert(group.id) }.font(.caption).buttonStyle(.borderless)
                        .accessibilityIdentifier("everything-commentaries-all")
                }
            } else {
                let all = whole || open.contains(group.id)
                let limit = Citations.shownFirst(group.id)
                ForEach(all ? group.entries : Citations.firstShown(group)) { e in
                    CitationEntryView(entry: e, expanded: whole || open.contains(e.id), expand: { open.insert(e.id) }, blurbLines: blurbLines, go: go)
                }
                if group.entries.count > limit && !all {
                    Button("All \(group.entries.count)") { open.insert(group.id) }.font(.caption).buttonStyle(.borderless)
                }
            }
        }
        .padding(.top, 2)
    }
}

/// A work or a writer: its name, what it has here, and its first places, each opening there.
struct CitationEntryView: View {
    let entry: Citations.Entry
    let expanded: Bool
    let expand: () -> Void
    var blurbLines = 3
    let go: (Citations.Open) -> Void

    var body: some View {
        let shown = expanded ? entry.items : Array(entry.items.prefix(3))
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let open = entry.open {
                    Button { go(open) } label: { Text(entry.name).font(.caption.weight(.semibold)).multilineTextAlignment(.leading) }
                        .buttonStyle(.plain)
                } else {
                    Text(entry.name).font(.caption.weight(.semibold))
                }
                Spacer(minLength: 4)
                Text("\(entry.count)").font(.caption2).foregroundStyle(.secondary)
            }
            if !entry.byline.isEmpty { Text(entry.byline).font(.caption2).foregroundStyle(.secondary) }
            // A writer's first comment on the verses stands for him (the church fathers').
            if !entry.blurb.isEmpty, let open = entry.open {
                Button { opened(open) } label: {
                    blurb(entry.blurb).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("everything.blurb")
            }
            ForEach(shown) { item in
                Button { item.blurb.isEmpty ? go(item.open) : opened(item.open) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.callout).multilineTextAlignment(.leading).lineLimit(2)
                        let detail = item.detail + (item.inNote ? (item.detail.isEmpty ? "" : " · ") + "in a footnote" : "")
                        if !detail.isEmpty { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                        if !item.blurb.isEmpty { blurb(item.blurb).padding(.top, 1).accessibilityIdentifier("everything.blurb") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 10)
            }
            if entry.items.count > shown.count {
                Button("\(entry.items.count - shown.count) more") { expand() }.font(.caption2).buttonStyle(.borderless).padding(.leading, 10)
            } else if entry.count > entry.items.count, let open = entry.open {
                Button(entry.items.isEmpty ? "Open" : "All \(entry.count)") { go(open) }.font(.caption2).buttonStyle(.borderless)
                    .padding(.leading, entry.items.isEmpty ? 0 : 10)
            }
        }
    }

    /// A work's few lines, in the take's look (Every source on this verse): on the Mac a size under
    /// the place's title, as the iPad's is.
    private func blurb(_ text: String) -> some View {
        Text(text).font(.study(Self.blurbSize)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).lineLimit(blurbLines)
    }

    #if os(macOS)
    static let blurbSize: CGFloat = 11.5
    #else
    static let blurbSize: CGFloat = 13.5
    #endif

    /// Opened from its few lines: counted for the trial (docs/trials.md).
    private func opened(_ target: Citations.Open) {
        FeatureUse.count(.everythingBlurbOpen)
        go(target)
    }
}

/// In the Fathers tab, under their comments: the sections of the Fathers' own works citing the
/// verses (the Early Church Fathers), writer by writer, each opening at the paragraph.
struct FathersInTheirWorks: View {
    @Environment(AppModel.self) private var model
    let writers: [Books.Writer]
    @State private var more: Set<String> = []

    var body: some View {
        if !writers.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Cited in their works").font(.caption.weight(.semibold))
                ForEach(writers) { w in
                    let shown = more.contains(w.name) ? w.hits : Array(w.hits.prefix(3))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(w.name).font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                            Text(w.total == 1 ? "1 place" : "\(w.total) places").font(.caption2).foregroundStyle(.secondary)
                        }
                        ForEach(shown) { hit in
                            Button { model.libraryOpening = .book(Citations.fathersBook, section: hit.section.id, at: hit.para) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(hit.section.title).font(.callout).multilineTextAlignment(.leading)
                                    let location = hit.path.joined(separator: " › ") + (hit.inNote ? (hit.path.isEmpty ? "" : " · ") + "in a footnote" : "")
                                    if !location.isEmpty { Text(location).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        if w.hits.count > shown.count {
                            Button("\(w.hits.count - shown.count) more") { more.insert(w.name) }.font(.caption2).buttonStyle(.borderless)
                        } else if w.total > w.hits.count {
                            Text("The first \(w.hits.count) of \(w.total)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("From the Ante-Nicene and Nicene and Post-Nicene Fathers (1885–1900), where they or their editors cite these verses.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.top, 6)
        }
    }

    /// The writers for the tab's chips, oldest first: those with comments on the verses and those
    /// citing them in their works, each counted once with both added together.
    static func writers(_ commenting: [(name: String, count: Int, year: Int?)], _ citing: [Books.Writer],
                        library: OpenLibrary) -> [(name: String, count: Int, year: Int?)] {
        var byName: [String: (name: String, count: Int, year: Int?)] = [:]
        for w in commenting { byName[w.name] = w }
        for w in citing { byName[w.name, default: (w.name, 0, nil)].count += w.total }
        let years = Citations.writerYears(byName.values.filter { $0.year == nil }.map(\.name), in: library)
        return byName.values.map { w in (w.name, w.count, w.year ?? years[w.name]) }
            .sorted { ($0.year ?? 9999, $0.name) < ($1.year ?? 9999, $1.name) }
    }
}

// MARK: Chapter and Book (CitationSpread)

/// Verses · Chapter · Book over the Everything group (docs/lanes/library-topics.md): the scope is
/// kept on this device; Chapter and Book show where the library cites them.
struct EverythingScopePicker: View {
    @Binding var scope: String
    /// No verses selected: only Chapter and Book.
    var versesToo = true

    var body: some View {
        Picker("Show", selection: $scope) {
            ForEach(CitationSpread.Scope.allCases.filter { versesToo || $0 != .verses }) { Text($0.title).tag($0.rawValue) }
        }
        .pickerStyle(.segmented).labelsHidden()
        .frame(maxWidth: 320)
        .accessibilityIdentifier("everything.scope")
    }
}

/// Where the books, sermons and vault cite a chapter (a bar a verse) or a whole book (a bar a
/// chapter), then the works citing it most. A verse's bar selects it (back to Verses); a
/// chapter's goes to it (Chapter).
struct CitationSpreadView: View {
    @Environment(AppModel.self) private var model
    let book: String
    /// Nil: the whole book.
    let chapter: Int?
    var scope: Binding<String>?
    @State private var gathered: (key: String, spread: CitationSpread.Spread)?
    @State private var showAll = false

    private var key: String { "\(book)|\(chapter ?? 0)" }
    private var name: String { chapter.map { "\(book == "Psalms" ? "Psalm" : book) \($0)" } ?? book }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let spread = gathered?.key == key ? gathered?.spread : nil {
                if spread.isEmpty {
                    Text("Nothing in the library cites \(name).").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(summary(spread)).font(.caption).foregroundStyle(.secondary)
                    CitationBars(bars: spread.bars, last: last(spread), label: label, tap: tap)
                    mostCited(spread)
                    works(spread)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: key) {
            // Its own readers, off the main thread (a whole book's rows can take a moment).
            let (folder, book, chapter) = (ReferenceData.folder, book, chapter)
            let spread = await Task.detached(priority: .userInitiated) {
                CitationSpread.gather(book: book, chapter: chapter, books: Books(folder: folder), sermons: Sermons(folder: folder),
                                      vault: VaultData(folder: folder))
            }.value
            guard !Task.isCancelled else { return }
            gathered = (key, spread)
            showAll = false
        }
    }

    private func summary(_ s: CitationSpread.Spread) -> String {
        let places = s.places == 1 ? "1 place" : "\(s.places.formatted()) places"
        let works = s.works.count == 1 ? "1 work" : "\(s.works.count) works"
        let whole = chapter != nil && s.whole > 0 ? "; \(s.whole) on the whole chapter" : ""
        return "\(name) in the library: \(places) in \(works)\(whole). " + (chapter != nil ? "A bar a verse; tap one to select it." : "A bar a chapter; tap one to go to it.")
    }

    private func last(_ s: CitationSpread.Spread) -> Int {
        if let chapter {
            if model.location.book == book, model.location.chapter == chapter, let n = model.chapter?.verses.last?.number { return n }
            return max(s.bars.keys.max() ?? 1, 1)
        }
        return model.books.first { $0.name == book }?.chapters ?? max(s.bars.keys.max() ?? 1, 1)
    }

    private func label(_ n: Int) -> String { chapter.map { "\($0):\(n)" } ?? "\(book == "Psalms" ? "Psalm" : book) \(n)" }

    private func tap(_ n: Int) {
        if let chapter {
            if model.location.book != book || model.location.chapter != chapter {
                model.show(PassageRef(book: book, chapter: chapter, verse: n))
            } else {
                model.selectVerse(n, extend: false)
            }
            scope?.wrappedValue = CitationSpread.Scope.verses.rawValue
        } else {
            model.show(PassageRef(book: book, chapter: n))
            scope?.wrappedValue = CitationSpread.Scope.chapter.rawValue
        }
    }

    @ViewBuilder private func mostCited(_ s: CitationSpread.Spread) -> some View {
        let most = s.most(6)
        if most.count > 1 {
            FlowLayout {
                Text(chapter == nil ? "Most cited:" : "Cited most:").font(.caption).foregroundStyle(.secondary)
                ForEach(most, id: \.at) { m in
                    Button { tap(m.at) } label: { Chip(text: label(m.at), count: m.count) }.buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func works(_ s: CitationSpread.Spread) -> some View {
        let shown = showAll ? s.works : Array(s.works.prefix(8))
        VStack(alignment: .leading, spacing: 6) {
            Text(chapter == nil ? "The works citing \(name) most" : "The works citing \(name) most")
                .font(.callout.weight(.semibold))
            ForEach(shown) { w in
                Button { open(w.first) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(w.name).font(.callout).multilineTextAlignment(.leading)
                            Text("\(w.byline) · first: \(w.firstTitle)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text("\(w.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("spread.work")
            }
            if s.works.count > shown.count {
                Button("All \(s.works.count)") { showAll = true }.font(.caption).buttonStyle(.borderless)
            }
        }
    }

    private func open(_ target: Citations.Open) {
        switch target {
        case .page(let page): model.libraryOpening = page
        case .vault(let opening): model.vaultOpening = opening
        case .commentary, .fathers: break
        }
    }
}

/// A bar for each verse (or chapter), its height the places citing it, each a button; sideways
/// scrolling when there are many (Psalm 119's 176, the Psalms' 150); a number under every fifth.
struct CitationBars: View {
    let bars: [Int: Int]
    let last: Int
    let label: (Int) -> String
    let tap: (Int) -> Void
    @State private var pressed: Int?

    private var wide: CGFloat { LibraryPage.touch ? 11 : 8 }

    var body: some View {
        let top = max(1, bars.values.max() ?? 1)
        VStack(alignment: .leading, spacing: 3) {
            ScrollView(.horizontal, showsIndicators: last > 40) {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(1...max(1, last), id: \.self) { n in
                        let count = bars[n] ?? 0
                        Button {
                            pressed = n
                            tap(n)
                        } label: {
                            VStack(spacing: 2) {
                                Rectangle()
                                    .fill(count == 0 ? Theme.rule : ContentKind.book.color.opacity(0.35 + 0.65 * Double(count) / Double(top)))
                                    .frame(width: wide, height: max(2, 56 * CGFloat(count) / CGFloat(top)))
                                Text(n == 1 || n % 5 == 0 ? "\(n)" : " ").font(.system(size: 8)).foregroundStyle(Theme.faint)
                                    .fixedSize().frame(width: wide)
                            }
                            .frame(height: 70, alignment: .bottom)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(label(n)): \(count) \(count == 1 ? "place" : "places")")
                        .accessibilityLabel("\(label(n)), \(count) \(count == 1 ? "place" : "places")")
                        .accessibilityIdentifier("spread.bar")
                    }
                }
                .padding(.vertical, 2)
            }
            if let pressed {
                Text("\(label(pressed)): \(bars[pressed] ?? 0) places").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
