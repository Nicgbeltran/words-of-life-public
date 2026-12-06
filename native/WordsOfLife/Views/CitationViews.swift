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
    @State private var gathered: (place: VersePlace, groups: [Citations.Group])?
    /// Entries showing all their places, and groups showing all their entries.
    @State private var open: Set<String> = []
    /// Verses, Chapter or Book (CitationSpread.Scope), kept on this device.
    @AppStorage("everythingScope") private var scope = CitationSpread.Scope.verses.rawValue

    /// Everything on these verses, from the readers the app holds.
    static func gather(_ model: AppModel, _ place: VersePlace) -> [Citations.Group] {
        let sources = Citations.Sources(library: model.openLibrary, sermons: model.sermons, vault: model.vault, books: model.classicBooks,
                                        commentaries: model.commentaries(place.book, place.chapter, place.start, place.end),
                                        words: model.selectionWords(place.book, place.chapter, place.start, place.end))
        return Citations.gather(book: place.book, chapter: place.chapter, start: place.start, end: place.end, from: sources)
    }

    var body: some View {
        let groups = given ?? (gathered?.place == place ? gathered?.groups ?? [] : [])
        VStack(alignment: .leading, spacing: 12) {
            if given == nil { EverythingScopePicker(scope: $scope) }
            if given == nil && scope != CitationSpread.Scope.verses.rawValue {
                CitationSpreadView(book: place.book, chapter: scope == CitationSpread.Scope.book.rawValue ? nil : place.chapter, scope: $scope)
            } else if given == nil && gathered?.place != place {
                ProgressView().controlSize(.small)
            } else if groups.isEmpty {
                Text("Nothing in the library cites these verses.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(summary(groups)).font(.caption).foregroundStyle(.secondary)
                ForEach(groups) { group in
                    CitationGroupView(group: group, open: $open, go: go)
                }
                Attribution("Gathered from the other tabs’ sources; each names its own licence there.")
            }
        }
        .task(id: place) {
            guard given == nil else { return }
            // A moment after the verses settle (they change as he scrolls), then on a worker
            // (lane speed-audit, fix 3; this gathered on the main actor at once, every reader read).
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let groups = await Citations.gatherLater(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                     library: model.openLibrary,
                                                     words: model.selectionWords(place.book, place.chapter, place.start, place.end))
            guard !Task.isCancelled else { return }
            gathered = (place, groups)
            open = []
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

/// One kind of work: its works (or writers) in turn, the commentaries as chips.
struct CitationGroupView: View {
    let group: Citations.Group
    @Binding var open: Set<String>
    let go: (Citations.Open) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: group.icon).font(.caption).foregroundStyle(Theme.accent)
                Text(group.name).font(.callout.weight(.semibold))
                Text("\(group.entries.count)").font(.caption).foregroundStyle(.secondary)
            }
            if group.id == "commentaries" {
                // Many commentaries on most verses: each a chip opening the Commentary tab at it.
                FlowLayout {
                    ForEach(group.entries) { e in
                        Button { e.open.map(go) } label: { Chip(text: e.short ?? e.name, count: e.count > 1 ? e.count : nil) }
                            .buttonStyle(.plain)
                            .help(e.name)
                    }
                }
            } else {
                let all = open.contains(group.id)
                let limit = group.id == "fathers" ? 8 : 5
                ForEach(all ? group.entries : Self.first(group, limit)) { e in
                    CitationEntryView(entry: e, expanded: open.contains(e.id), expand: { open.insert(e.id) }, go: go)
                }
                if group.entries.count > limit && !all {
                    Button("All \(group.entries.count)") { open.insert(group.id) }.font(.caption).buttonStyle(.borderless)
                }
            }
        }
        .padding(.top, 2)
    }

    /// The first works to show: in order, except the fathers, where it's those citing the verses
    /// most (Augustine, say), still oldest first.
    static func first(_ group: Citations.Group, _ limit: Int) -> [Citations.Entry] {
        guard group.id == "fathers", group.entries.count > limit else { return Array(group.entries.prefix(limit)) }
        let most = Set(group.entries.enumerated().sorted { ($0.element.count, -$0.offset) > ($1.element.count, -$1.offset) }
            .prefix(limit).map(\.offset))
        return group.entries.enumerated().filter { most.contains($0.offset) }.map(\.element)
    }
}

/// A work or a writer: its name, what it has here, and its first places, each opening there.
struct CitationEntryView: View {
    let entry: Citations.Entry
    let expanded: Bool
    let expand: () -> Void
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
            ForEach(shown) { item in
                Button { go(item.open) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.callout).multilineTextAlignment(.leading).lineLimit(2)
                        let detail = item.detail + (item.inNote ? (item.detail.isEmpty ? "" : " · ") + "in a footnote" : "")
                        if !detail.isEmpty { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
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
