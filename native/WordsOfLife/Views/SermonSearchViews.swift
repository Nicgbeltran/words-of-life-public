import SwiftUI

/// Search's Sermons scope (lane sermon-search, Model/SermonSearch.swift): one field over the sermons
/// he heard, his vault's transcribed sermons and Spurgeon's, searched as he types.
struct SermonSearchPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    /// Words to start on, from Study › Search Sermons, Search's own group or the iPhone's sheet.
    var opening: SermonSearch.Opening?
    @State private var query = ""
    /// The From menu: "" every sermon, `heard` his own, or a source's name.
    @AppStorage("sermonSearchFrom", store: AppModel.viewDefaults) private var from = ""
    @State private var searched = ""
    @State private var found = SermonSearch.Found()
    @State private var heard: [SermonCard] = []
    @State private var writing: [HandwritingHit] = []
    @State private var close: [VaultData.Card] = []
    @State private var looking = false
    @State private var collections: [String] = []
    @FocusState private var focused: Bool

    private static let heardOnly = "heard"
    private func leave() { if !inTab { dismiss() } }
    private var includesHeard: Bool { from.isEmpty || from == Self.heardOnly }
    private var includesLibrary: Bool { from != Self.heardOnly }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("A topic, like ceremonial jars", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .accessibilityIdentifier("sermonSearch.field")
                if !inTab { SheetDone { dismiss() } }
            }
            .padding([.horizontal, .top])
            .padding(.bottom, 6)
            HStack(spacing: 8) {
                Picker("From", selection: $from) {
                    Text("All sermons").tag("")
                    Text("Sermons I heard").tag(Self.heardOnly)
                    Divider()
                    ForEach(collections, id: \.self) { Text(ReadingShelf.splitAuthor($0, fallback: "").0).tag($0) }
                    // One name for each source, as the Library's From says it (lane sermon-items); the
                    // saved choice keeps its tag.
                    if model.sermons.isAvailable { Text(SermonItems.spurgeon).tag(SermonSearch.spurgeon) }
                    if model.sermons.index.isAvailable { Text(SermonIndex.name).tag(SermonIndex.name) }
                }
                .fixedSize()
                .accessibilityIdentifier("sermonSearch.from")
                Spacer(minLength: 4)
                if !searched.isEmpty, includesLibrary { countLine }
            }
            .padding(.horizontal)
            .padding(.bottom, 6)
            // Sermons I heard are here all the same.
            if !model.vault.isAvailable, !model.sermons.isAvailable, !model.sermons.index.isAvailable {
                Text(StudyBible.isPublicEdition ? "Your own sermon notes are searched here."
                     : "The other sermon files aren’t on this device yet. They come from the Mac with the library.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .accessibilityIdentifier("sermonSearch.noFiles")
            }
            if searched.isEmpty {
                ScrollView { help.padding() }
            } else {
                results
            }
        }
        .sheetSize(minWidth: 460, minHeight: 420)
        .onAppear {
            collections = model.vault.sermonCollections()
            take(opening)
            focused = true
        }
        .onChange(of: opening) { take(opening) }
        .onChange(of: query) { model.keptSermonWords = query }
        // Words first, a moment after the typing stops; nothing here runs in the body.
        .task(id: "\(query)|\(from)") { await searchWords() }
        // His own change as he saves; the reference files don't, and this tab stays built behind others.
        .task(id: "\(query)|\(from)|\(model.revision)") { await searchHeard() }
        .task(id: "\(query)|\(from)") { await searchMeaning() }
        .task(id: "\(query)|\(from)|\(model.revision)|\(model.inkRevision)|\(model.writingRevision)") { await searchWriting() }
    }

    /// Words asked for elsewhere, or the last searched when none were asked for.
    private func take(_ opening: SermonSearch.Opening?) {
        if let words = opening?.query, !words.isEmpty { query = words } else if query.isEmpty { query = model.keptSermonWords }
    }

    private var countLine: some View {
        let shown = found.hits.count, total = found.total
        return Text(looking ? "Looking…" : total > shown ? "The closest \(shown) of \(total.formatted())"
                    : "\(total.formatted()) \(total == 1 ? "sermon" : "sermons")")
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            .accessibilityIdentifier("sermonSearch.count")
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Search every sermon by what it’s about.").font(.callout.weight(.semibold))
            Text("Sermons where the words come close together are listed first, and each opens at those words. Put words in \"quotes\" for just that phrase.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var results: some View {
        let together = found.hits.filter(\.closeness.isTogether), apart = found.hits.filter { !$0.closeness.isTogether }
        return List {
            if !heard.isEmpty {
                Section("Sermons I heard") {
                    ForEach(heard) { card in
                        Button { open { model.openSermon(card.id) } } label: { SermonCardView(card: card) }
                            .buttonStyle(.plain)
                    }
                }
            }
            if !writing.isEmpty {
                Section { ForEach(writing.prefix(5)) { HandwritingResultRow(hit: $0, opened: leave) } } header: {
                    Label("Your handwriting in sermons", systemImage: "scribble")
                }
            }
            if !together.isEmpty {
                Section(SermonSearch.ladder(searched).count == 1 ? "Found" : "Words together") { rows(together) }
            }
            if !apart.isEmpty { Section("Words further apart") { rows(apart) } }
            let listed = Set(found.hits.compactMap { hit -> Int? in if case .vault(let id, _, _) = hit.place { id } else { nil } })
            let closeOnly = close.filter { !listed.contains($0.id) }
            if !closeOnly.isEmpty {
                Section("By meaning") {
                    ForEach(closeOnly) { card in
                        Button { open { model.openSermonHit(.vault(id: card.id, at: card.at, block: nil)) } } label: { VaultRow(card: card) }
                            .buttonStyle(.plain)
                    }
                }
            }
            if heard.isEmpty, writing.isEmpty, found.hits.isEmpty, closeOnly.isEmpty, !looking {
                Text("No sermon has those words.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .accessibilityIdentifier("sermonSearch.results")
    }

    private func rows(_ hits: [SermonSearch.Hit]) -> some View {
        ForEach(hits) { hit in
            SermonHitRow(hit: hit, typed: searched) { open { model.openSermonHit(hit.place) } }
        }
    }

    /// Opens a result; from the iPhone's sheet, once the sheet has gone.
    private func open(_ action: @escaping () -> Void) {
        leave()
        if inTab { action() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: action) }
    }

    // MARK: Searching

    private func searchWords() async {
        let words = query.trimmingCharacters(in: .whitespaces), from = from
        guard !words.isEmpty else { (searched, found, looking) = ("", .init(), false); return }
        let (vault, sermons) = (model.vault, model.sermons)
        let includesLibrary = includesLibrary
        await LatestSearch.run(after: .milliseconds(200), {
            includesLibrary ? await Self.search(words, from: from, vault: vault, sermons: sermons) : SermonSearch.Found()
        }) { phase in
            switch phase {
            case .looking: looking = true
            case .found(let answer):
                (found, searched, looking) = (answer, words, false)
                FeatureUse.count(.searchSermons)
            case .failed: looking = false
            }
        }
    }

    /// His own sermons, by their typed words: after the pause, on the main actor as the shelf's is.
    private func searchHeard() async {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, includesHeard else { heard = []; return }
        await LatestSearch.run(after: .milliseconds(200), { model.findSermons(words) }) { phase in
            if case .found(let cards) = phase { heard = cards }
        }
    }

    /// The word search of every source chosen, closest first.
    static func search(_ words: String, from: String, vault: VaultData, sermons: Sermons, most: Int = SermonSearch.most) async -> SermonSearch.Found {
        // Side by side, each on a worker: Spurgeon's are the larger. Each From choice searches its own
        // file: Spurgeon's his only, SermonIndex's theirs only (lane content-sermonindex).
        let ownFile = from == SermonSearch.spurgeon || from == SermonIndex.name
        async let mine = ownFile ? SermonSearch.Found()
            : LatestSearch.onWorker { vault.sermonHits(words, collection: from.isEmpty ? nil : from, most: most) }
        async let his = from.isEmpty || from == SermonSearch.spurgeon ? LatestSearch.onWorker { sermons.hits(words, most: most) } : SermonSearch.Found()
        async let theirs = from.isEmpty || from == SermonIndex.name ? LatestSearch.onWorker { sermons.index.hits(words, most: most) } : SermonSearch.Found()
        return SermonSearch.merged([await mine, await his, await theirs])
    }

    private func searchMeaning() async {
        let words = query.trimmingCharacters(in: .whitespaces), from = from
        close = []
        guard Meaning.available, words.count > 2, includesLibrary, from != SermonSearch.spurgeon, from != SermonIndex.name else { return }
        let vault = model.vault
        await LatestSearch.run(after: .milliseconds(450), { try await vault.meaningSearch(words, group: "sermon", most: 12) }) { phase in
            guard case .found(let cards) = phase else { return }
            close = cards.filter { from.isEmpty || $0.collection == from }
        }
    }

    private func searchWriting() async {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, includesHeard else { writing = []; return }
        await LatestSearch.run(after: .milliseconds(200), { await model.findHandwriting(Library.query(words).notesQuery, facet: "sermon", kept: true) }) { phase in
            if case .found(let hits) = phase { writing = hits }
        }
    }
}

/// One sermon found: where it's from, its title, and the words where they are closest, lit.
struct SermonHitRow: View {
    let hit: SermonSearch.Hit
    let typed: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.line).font(.caption2).foregroundStyle(Theme.accent).lineLimit(1)
                Text(hit.title).font(.callout.weight(.semibold)).lineLimit(2)
                if !hit.excerpt.isEmpty {
                    Text(lit).font(.reading(13)).lineLimit(4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sermonSearch.hit")
    }

    private var lit: AttributedString {
        var out = AttributedString(hit.excerpt)
        for range in SermonSearch.lit(hit.excerpt, typed: typed) {
            guard let r = Range(range, in: out) else { continue }
            out[r].inlinePresentationIntent = .stronglyEmphasized
            out[r].foregroundColor = Theme.accent
        }
        return out
    }
}

/// Search's group of the sermons' words (his own are in Your notes and Your handwriting above it):
/// up to three with the words together, and a tap to them all, so "love" buries nothing below it.
struct SermonsSearchGroup: View {
    @Environment(AppModel.self) private var model
    @Environment(\.inTab) private var inTab
    let found: SermonSearch.Found
    let typed: String
    var opened: () -> Void = {}

    var body: some View {
        Section {
            ForEach(found.hits.filter(\.closeness.isTogether).prefix(3)) { hit in
                SermonHitRow(hit: hit, typed: typed) {
                    let model = model
                    leaving { model.openSermonHit(hit.place) }
                }
            }
            if found.total > found.hits.filter(\.closeness.isTogether).prefix(3).count {
                Button("All \(found.total.formatted()) in Sermons") {
                    let model = model, typed = typed
                    leaving { model.sermonSearch = .init(query: typed) }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("search.allSermons")
            }
        } header: {
            Text("Inside the sermons")
        }
    }

    /// Search's sheet (the iPhone's) closes first: another sheet can't open while it leaves.
    private func leaving(_ action: @escaping () -> Void) {
        opened()
        DispatchQueue.main.asyncAfter(deadline: .now() + (inTab ? 0 : 0.45), execute: action)
    }
}
