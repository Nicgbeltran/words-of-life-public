import SwiftUI

/// At a glance (Model/VerseGlance.swift): the tiles, then each kind on the verse. One column of plain stacks taking the width it's offered; nothing here measures itself.
struct VerseGlanceView: View {
    @Environment(AppModel.self) private var model
    /// The writer the Fathers view opens at, for these verses ("Romans 8:28|Ambrosiaster").
    @AppStorage("nativeFather") private var father = ""
    /// A writer's comments on the verse, in a sheet of their own (he has no place in his works here).
    @State private var fathersOpen = false
    let place: VersePlace
    let items: [EveryWork.Item]
    /// The Everything tab's groups on the verse, once gathered (nil: still gathering).
    let groups: [Citations.Group]?
    let differences: Differences.Found?
    let narrow: Bool
    let recent: [String]
    @Binding var differOpen: Bool
    /// A work's card in Every work, opened (at a quote from Where they differ).
    let showWork: (String, EveryWorkMark?) -> Void
    let everyWork: () -> Void
    /// All N at a card's foot: the rest of that kind, in Everything (lane Everything beside); nil
    /// where there's nowhere for it to go.
    var showAll: ((VerseGlance.Section) -> Void)? = nil

    var body: some View {
        let words = model.reference.hasWords
            ? VerseGlance.carrying(model.reference.verseWords(book: place.book, chapter: place.chapter, start: place.start, end: place.end).flatMap(\.words))
            : []
        let notes = model.scriptureNotes(book: place.book, chapter: place.chapter)
            .filter { model.noteIsAt($0, book: place.book, chapter: place.chapter, start: place.start, end: place.end) }
        let gathered = VerseGlance.lines(groups ?? [])
        let vaultNotes = VerseGlance.vaultNotes(groups ?? [])
        let vaultNoteCount = VerseGlance.vaultNotes(groups ?? [], most: .max).count
        let works = items.filter { $0.tier != .earlier }
        let tiles = VerseGlance.tiles(words: words.count, works: works.count,
                                      notes: notes.count + vaultNoteCount, lines: gathered)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: narrow ? 8 : 12) {
                    Color.clear.frame(height: 0).id("glance-top")
                    AnyView(GlanceTiles(tiles: tiles, gathering: groups == nil) { section in
                        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("glance-\(section.rawValue)", anchor: .top) }
                    })
                    if !words.isEmpty {
                        AnyView(GlanceWords(place: place, words: words).id("glance-words"))
                    }
                    if let differences {
                        AnyView(DifferencesBox(found: differences, narrow: true, open: $differOpen,
                                               name: { id in items.first { $0.id == id }?.source.short ?? id },
                                               show: { showWork($0.source, EveryWorkMark(quote: $0.quote, comment: $0.comment)) }))
                    }
                    if !works.isEmpty {
                        AnyView(GlanceWorks(place: place, works: VerseGlance.firstWorks(works, recent: recent), total: works.count,
                                            open: { showWork($0, nil) }, all: everyWork).id("glance-works"))
                    }
                    AnyView(GlanceNotes(place: place, notes: Array(notes.prefix(3)), more: max(0, notes.count - 3), vault: vaultNotes, go: go)
                        .id("glance-notes"))
                    ForEach([VerseGlance.Section.sermons, .confessions, .fathers, .books, .dictionaries]) { section in
                        if let found = gathered[section], !found.lines.isEmpty {
                            let all = VerseGlance.allCount(count: found.count, shown: found.lines.count) == nil ? nil : showAll.map { show in { show(section) } }
                            AnyView(GlanceLines(section: section, count: found.count, lines: found.lines, all: all, go: go).id("glance-\(section.rawValue)"))
                        }
                    }
                    if groups == nil {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Gathering sermons, books and the rest…").font(Theme.small).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .padding(.horizontal, narrow ? 10 : 16).padding(.vertical, narrow ? 10 : 14)
                .frame(maxWidth: 760, alignment: .leading)
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .onChange(of: place) { proxy.scrollTo("glance-top", anchor: .top) }
        }
        .sheet(isPresented: $fathersOpen) { GlanceFathersSheet(place: place) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("verse-glance")
    }

    /// Where a line opens: a book's section, a sermon, a creed, an article, a vault document; a
    /// commentary's card; a writer's comments.
    private func go(_ target: Citations.Open) {
        switch target {
        case .page(let page): model.libraryOpening = page
        case .vault(let opening): model.vaultOpening = opening
        case .commentary(let id): showWork(id, nil)
        case .fathers(let name):
            father = "\(place.label)|\(name)"
            fathersOpen = true
        }
    }
}

/// The church fathers on the verse, at the writer chosen (FathersTab), from wherever At a glance is
/// (and from Everything beside the text, lane Everything beside).
struct GlanceFathersSheet: View {
    @Environment(\.dismiss) private var dismiss
    let place: VersePlace

    var body: some View {
        NavigationStack {
            ScrollView {
                FathersTab(place: place).padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Church fathers on \(place.name)")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(minWidth: 420, minHeight: 420)
    }
}

/// The tiles: each kind's count, a tap going to it.
private struct GlanceTiles: View {
    let tiles: [VerseGlance.Tile]
    let gathering: Bool
    let jump: (VerseGlance.Section) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(tiles) { tile in
                let kind = tile.section.kind
                let waiting = gathering && [.sermons, .confessions, .fathers, .books, .dictionaries].contains(tile.section)
                Button { jump(tile.section) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(waiting ? "…" : "\(tile.count)").font(.system(size: 19, weight: .bold)).monospacedDigit()
                        Text(tile.section.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(kind.color)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(kind.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .opacity(tile.count == 0 && !waiting ? 0.45 : 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(tile.count == 0)
                .accessibilityLabel("\(tile.section.title): \(waiting ? "gathering" : String(tile.count))")
                .accessibilityIdentifier("glance-tile-\(tile.section.rawValue)")
            }
        }
    }
}

/// A section's heading: its name in its kind's colour, and what it holds.
private struct GlanceHeading: View {
    let title: String
    let detail: String
    let kind: ContentKind

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title.uppercased()).font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(kind.color)
            Text(detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// The Greek (or Hebrew) words that carry the verse, each opening its word study.
private struct GlanceWords: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    let words: [ReferenceData.Word]

    var body: some View {
        let hebrew = words.first?.hebrew ?? false
        VStack(alignment: .leading, spacing: 8) {
            GlanceHeading(title: hebrew ? "Hebrew words" : "Greek words", detail: "the ones that carry it", kind: .original)
            FlowLayout(spacing: 5) {
                ForEach(words) { w in
                    Button {
                        model.study(w.strong, original: w.original, at: WordAt(book: place.book, chapter: place.chapter, verse: w.verse, position: w.position))
                    } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(w.original).font(Theme.original(16, hebrew: w.hebrew)).foregroundStyle(ContentKind.original.color)
                            Text(w.gloss).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .frame(minHeight: 40)
                        .background(ContentKind.original.wash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(w.original), \(w.gloss): word study")
                }
            }
        }
        .glanceCard()
    }
}

/// The commentaries, one line each (his picks first), and the way to all of them.
private struct GlanceWorks: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    let works: [EveryWork.Item]
    let total: Int
    let open: (String) -> Void
    let all: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GlanceHeading(title: "Commentaries", detail: "\(total) · your picks first", kind: .commentary).padding(.bottom, 4)
            ForEach(works) { item in
                // What the work says, not the verse it prints again before its note (lane printed-verse).
                CommentaryLineRow(name: item.source.name, short: item.source.short,
                                  line: item.line(place: place) {
                                      PrintedVerseMemo.shared.opening(source: item.id, book: place.book, chapter: place.chapter, verse: $0.verse,
                                                                      last: $0.last, text: $0.text, library: model.openLibrary)
                                  },
                                  identifier: "glance-work-\(item.id)") { open(item.id) }
            }
            Button(action: all) {
                HStack {
                    Text("All \(total), one card each")
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(Theme.label.weight(.semibold)).foregroundStyle(ContentKind.commentary.color)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
            .accessibilityIdentifier("glance-every-work")
        }
        .glanceCard()
    }
}

/// A commentary's one line: its short name, what it says on the verses (`EveryWork.Item.line`), and
/// how many notes it has there when more than one. At a glance's card and Everything's Commentaries
/// both draw it (lane Everything commentary card), so the two read alike.
struct CommentaryLineRow: View {
    let name: String
    let short: String
    let line: String
    /// Its notes here, in a column of its own so every line ends in one place (Everything); nil: no
    /// column (At a glance).
    var count: Int? = nil
    /// The line's type: At a glance's 13, Everything's own size beside its other works.
    var size: CGFloat = 13
    var height: CGFloat = 44
    let identifier: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                // Two lines rather than cut off: a touch screen has no tooltip for "Reformation Heritage".
                Text(short).font(Theme.label).foregroundStyle(Theme.ink).lineLimit(2).frame(width: Self.nameWidth, alignment: .leading)
                Text(line).font(.study(size)).foregroundStyle(Theme.muted).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let count {
                    Text(count > 1 ? "\(count)" : "").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 18, alignment: .trailing)
                }
            }
            .padding(.vertical, 3)
            .frame(minHeight: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
        .help(name)
        .accessibilityLabel([name, line, (count ?? 1) > 1 ? "\((count ?? 1)) comments" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityIdentifier(identifier)
    }

    /// The names' column: wide enough for "Reformation" or "Background" whole in each platform's type
    /// (84 on iOS broke "Ref-ormation").
    #if os(macOS)
    static let nameWidth: CGFloat = 84
    #else
    static let nameWidth: CGFloat = 108
    #endif
}

/// His notes on the verse (typed and handwritten), then his own study notes in the vault.
private struct GlanceNotes: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    let notes: [Note]
    let more: Int
    let vault: [VerseGlance.Line]
    let go: (Citations.Open) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GlanceHeading(title: "Your notes", detail: "on \(place.verses)", kind: .note)
            if notes.isEmpty && vault.isEmpty {
                Text("None on \(place.verses) yet.").font(Theme.small).foregroundStyle(Theme.muted)
            }
            ForEach(notes, id: \.uid) { note in
                Button { model.open(note) } label: { WritingCard(note: note) }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .contain)
            }
            if more > 0 { Text("\(more) more in Your writing").font(Theme.small).foregroundStyle(Theme.muted) }
            ForEach(vault) { line in
                GlanceLineButton(line: line, go: go)
            }
        }
        .glanceCard()
    }
}

/// Sermons, confessions, the fathers, books or dictionaries: a line each.
private struct GlanceLines: View {
    let section: VerseGlance.Section
    let count: Int
    let lines: [VerseGlance.Line]
    /// The rest of this kind, in Everything (nil: every one is shown, or nowhere to go).
    var all: (() -> Void)? = nil
    let go: (Citations.Open) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GlanceHeading(title: section == .fathers ? "Church fathers" : section.title, detail: "\(count)", kind: section.kind).padding(.bottom, 4)
            ForEach(lines) { line in GlanceLineButton(line: line, go: go) }
            if let all {
                // The card was a dead end: its count, four lines, and no way on (lane Everything beside).
                Button(action: all) {
                    Text("All \(count)").font(Theme.label).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
                .help("Every one of them, in Everything")
                .accessibilityLabel("All \(count) \(section == .fathers ? "church fathers" : section.title.lowercased())")
                .accessibilityIdentifier("glance-all-\(section.rawValue)")
            }
        }
        .glanceCard()
    }
}

private struct GlanceLineButton: View {
    let line: VerseGlance.Line
    let go: (Citations.Open) -> Void

    var body: some View {
        Button { line.open.map(go) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(line.title).font(Theme.label).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                if !line.detail.isEmpty { Text(line.detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(line.open == nil)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
    }
}

private extension View {
    /// A section's card on the desk.
    func glanceCard() -> some View {
        padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}
