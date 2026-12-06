import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Your Obsidian vault in the native app (VaultData.swift): what cites the selected verses, a
/// document to read, and the whole vault to search, by words or by meaning.

/// One vault document in a list: what it is, where it speaks to the passage, and the words there.
struct VaultRow: View {
    let card: VaultData.Card
    var showsExcerpt = true

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(card.described + (card.label.map { " · on \($0)" } ?? "") + (card.at.map { " · at \(VaultText.clock($0))" } ?? ""))
                    .font(.caption2).foregroundStyle(Theme.accent).lineLimit(1)
                if let score = card.score {
                    Spacer(minLength: 4)
                    Closeness(score: score)
                }
            }
            Text(card.title).font(.callout.weight(.semibold)).lineLimit(2)
            if showsExcerpt, !card.excerpt.isEmpty {
                Text(card.excerpt).font(.reading(13)).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

/// How close in meaning, as a short bar (0.4 to 0.8 fills it).
struct Closeness: View {
    let score: Double
    var body: some View {
        let fill = min(1, max(0.08, (score - 0.35) / 0.45))
        Capsule().fill(.secondary.opacity(0.2)).frame(width: 34, height: 4)
            .overlay(alignment: .leading) { Capsule().fill(Theme.accent).frame(width: 34 * fill, height: 4) }
            .help(String(format: "Closeness %.2f", score))
    }
}

/// Under the chapter's notes: the vault's notes, sermons and books on the selected verses.
struct VaultPassageSection: View {
    @Environment(AppModel.self) private var model
    @State private var all = false

    var body: some View {
        if let s = model.selection, model.vault.isAvailable {
            let groups = model.vault.forPassage(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end)
            let total = groups.reduce(0) { $0 + $1.total }
            if total > 0 {
                Section("Obsidian vault · \(total)") {
                    ForEach(groups) { group in
                        Text("\(group.name) \(group.total)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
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
                        Button("Show all \(total)") { all = true }.font(.caption)
                    }
                    Text("From your Obsidian vault, read only. Most sermon transcripts are machine captions; each sermon says how its own was made.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .onChange(of: "\(s.start)-\(s.end)") { all = false }
            }
        }
    }
}

/// A vault document, and any it links to, with Back and Done.
struct VaultSheet: View {
    @Environment(\.dismiss) private var dismiss
    let root: VaultData.Opening
    @State private var path: [VaultData.Opening] = []

    var body: some View {
        NavigationStack(path: $path) {
            VaultDocumentPage(opening: root, follow: { path.append($0) }, close: { dismiss() })
                .navigationDestination(for: VaultData.Opening.self) { o in
                    VaultDocumentPage(opening: o, follow: { path.append($0) }, close: { dismiss() })
                }
        }
        .sheetSize(minWidth: 520, minHeight: 640)
    }
}

/// One document to read: Scripture links open in the reader, embedded verses show in NASB95, a
/// sermon opens at the moment its passage comes up, a topic hub lists what's tagged with it.
struct VaultDocumentPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.pagePush) private var pagePush
    let opening: VaultData.Opening
    let follow: (VaultData.Opening) -> Void
    let close: () -> Void
    @State private var citing = false
    /// The document and its blocks, read on a worker once per opening (lane speed-audit, fix 7: a
    /// transcript was read and parsed in the body at every redraw).
    @State private var loaded: (opening: VaultData.Opening, doc: VaultData.Document?, blocks: [VaultText.Block])?

    var body: some View {
        let loaded = self.loaded?.opening == opening ? self.loaded : nil
        let doc = loaded?.doc
        let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
        ScrollViewReader { proxy in
            ScrollView {
                if let doc, let blocks = loaded?.blocks {
                    let here = opening.clippingBlock ?? opening.at.flatMap { at in blocks.lastIndex { if case .paragraph(_, let t?) = $0 { t <= at } else { false } } }
                    // Lazy: a transcript's hundreds of blocks are built as they come into view.
                    LazyVStack(alignment: .leading, spacing: 10) {
                        header(doc)
                        ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                            VaultBlockView(block: block, title: doc.card.title, first: i == 0, books: books, highlighted: i == here,
                                           folder: model.vault.vaultFolder, path: doc.card.path)
                                .id(i)
                            if case .paragraph(let text, _) = block {
                                KeepClippingButton(words: text, source: .vault(doc.card, paragraph: i))
                            }
                        }
                        if !doc.tagged.isEmpty {
                            Divider()
                            Text("Tagged \(doc.card.title) in the vault (\(doc.tagged.count))").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(doc.tagged) { c in
                                Button { follow(.init(id: c.id, at: nil)) } label: { VaultRow(card: c, showsExcerpt: false) }.buttonStyle(.plain)
                            }
                        }
                        Text(doc.sourceLine)
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(18)
                    .frame(maxWidth: 760, alignment: .leading)
                    .task(id: opening) {
                        if let here {
                            try? await Task.sleep(for: .milliseconds(150))
                            proxy.scrollTo(here, anchor: .center)
                        }
                    }
                } else if loaded != nil {
                    Text("This document isn’t in the vault any more.").foregroundStyle(.secondary).padding()
                } else {
                    ProgressView().controlSize(.small).padding()
                }
            }
        }
        .task(id: opening) {
            // A reader of its own on the worker (the window's keeps a cache of the main actor's).
            let (id, folder) = (opening.id, ReferenceData.folder)
            let read = await LatestSearch.onWorker { () -> (doc: VaultData.Document?, blocks: [VaultText.Block]) in
                let doc = VaultData(folder: folder).document(id)
                return (doc, doc.map { VaultText.blocks($0.body) } ?? [])
            }
            guard !Task.isCancelled else { return }
            self.loaded = (opening, read.doc, read.blocks)
        }
        .environment(\.openURL, OpenURLAction { url in
            if let word = CommentGreek.word(from: url) {
                let item = ReferenceData.Item(kind: .word, id: word.strong, name: word.name)
                if let pagePush { pagePush.word(item, nil) } else { model.openWordLink(item) }
                return .handled
            }
            if let p = VaultText.passage(from: url) {
                close()
                model.show(p)
                return .handled
            }
            if url.scheme == "wol-doc", let id = Int(url.host() ?? "") {
                follow(.init(id: id, at: nil))
                return .handled
            }
            return .systemAction
        })
        .passageGo { close(); model.show($0.passage) }
        .navigationTitle(doc?.card.kindName ?? "Obsidian")
        .toolbar { ToolbarItem(placement: .confirmationAction) { SheetDone(action: close) } }
    }

    /// The sermon on YouTube from the moment this page opened at.
    private func watchURL(_ card: VaultData.Card) -> URL? {
        var c = card
        c.at = opening.at
        return c.watch
    }

    @ViewBuilder private func header(_ doc: VaultData.Document) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(doc.card.described + (doc.card.author.map { doc.card.kind == "lesson" ? "" : " · \($0)" } ?? ""))
                .font(.caption).foregroundStyle(Theme.accent)
            Text(doc.card.title).font(.reading(22).weight(.semibold))
            HStack(spacing: 14) {
                if doc.card.kind == "book" || doc.card.kind == "sermon" {
                    // One of your books (or a sermon collection): read it in the reader, notes and all, or in a new tile.
                    let id = Reading.BookID(kind: .vault, id: doc.card.collection)
                    let page = Reading.PageID(book: id, key: doc.card.path, number: 1)
                    Button {
                        close()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.openBook(id, page: page) }
                    } label: { Label("Read in the reader", systemImage: "book") }
                    .buttonStyle(.borderless)
                    Button {
                        close()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.openBook(id, page: page, placement: .beside) }
                    } label: { Label("Open in a New Tile", systemImage: "rectangle.split.2x1") }
                    .buttonStyle(.borderless)
                }
                if let watch = watchURL(doc.card) {
                    Link(destination: watch) {
                        Label(opening.at.map { "Watch from \(VaultText.clock($0))" } ?? "Watch", systemImage: "play.circle")
                    }
                }
                if !doc.refs.isEmpty {
                    Button(citing ? "Hide the passages" : "Cites \(doc.refs.count) passage\(doc.refs.count == 1 ? "" : "s")") { citing.toggle() }
                        .buttonStyle(.borderless)
                }
            }
            .font(.caption)
            if !doc.topics.isEmpty {
                FlowLayout {
                    ForEach(doc.topics, id: \.self) { t in
                        Text(t).font(.caption2).padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().stroke(.secondary.opacity(0.35)))
                    }
                }
            }
            if citing {
                FlowLayout {
                    ForEach(doc.refs) { r in
                        Button {
                            close()
                            model.show(r.passage)
                        } label: {
                            Text(r.label + (r.at.map { " · \(VaultText.clock($0))" } ?? "")).font(.caption)
                                .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().stroke(Theme.accent.opacity(0.5)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

#if os(iOS)
struct VaultPicture: Identifiable {
    let id = UUID()
    let name: String
    let image: UIImage
}
#endif

/// One block of a vault note.
struct VaultBlockView: View {
    @Environment(AppModel.self) private var model
    let block: VaultText.Block
    let title: String
    let first: Bool
    let books: [(name: String, chapters: Int)]
    var highlighted = false
    var folder: URL?
    var path: String
    #if os(iOS)
    /// A picture tapped open, to pinch and zoom.
    @State private var zoomed: VaultPicture?
    #endif

    var body: some View {
        content
        #if os(iOS)
            .fullScreenCover(item: $zoomed) { picture in
                NavigationStack {
                    ZoomableImage(image: picture.image)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(picture.name)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { zoomed = nil } } }
                }
            }
        #endif
    }

    @ViewBuilder private var content: some View {
        switch block {
        case .heading(let level, let text):
            if !(first && level == 1 && text.trimmingCharacters(in: .whitespaces) == title) {
                PassageText(inline(text)).font(level <= 2 ? .title3.weight(.semibold) : .headline).padding(.top, 6)
            }
        case .paragraph(let text, _):
            // Its references (wikilinks and words) previewed and followed as everywhere (PassageText).
            PassageText(inline(text)).font(.reading(15)).textSelection(.enabled)
                .padding(highlighted ? 6 : 0)
                .background(highlighted ? Color.yellow.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered ? "\(i + 1)." : "•").foregroundStyle(.secondary)
                        PassageText(inline(item.text)).font(.reading(15))
                    }
                    .padding(.leading, CGFloat(item.depth) * 14)
                }
            }
        case .quote(let callout, let heading, let body):
            VStack(alignment: .leading, spacing: 4) {
                if let heading, !heading.isEmpty { Text(inline(heading)).font(.caption.weight(.semibold)) }
                ForEach(Array(VaultText.blocks(body).enumerated()), id: \.offset) { _, inner in
                    VaultBlockView(block: inner, title: title, first: false, books: books, folder: folder, path: path)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .leading) {
                Rectangle().fill(callout == "warning" ? Color.orange : callout == nil ? Color.secondary.opacity(0.4) : Theme.accent).frame(width: 3)
            }
        case .table(let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                PassageText(inline(cell)).font(r == 0 ? .caption.weight(.semibold) : .caption)
                            }
                        }
                    }
                }
            }
        case .embed(let raw):
            embed(raw)
        case .rule:
            Divider()
        }
    }

    @ViewBuilder private func embed(_ raw: String) -> some View {
        if let target = VaultText.markdownImage(raw) {
            picture(at: VaultText.markdownImagePath(target, note: path))
        } else if let link = VaultText.links(in: raw).first {
            if let p = VaultText.passage(link, books: books) {
                let last = p.endVerse ?? p.verse ?? 1
                let verses = (p.verse ?? 1)...max(p.verse ?? 1, last)
                VStack(alignment: .leading, spacing: 4) {
                    Link(link.label, destination: VaultText.passageURL(p)).font(.caption.bold())
                    Text(verses.compactMap { v in model.library.verseText(p.book, p.chapter, v).map { verses.count > 1 ? "\(v) \($0)" : $0 } }
                        .joined(separator: " "))
                        .font(.reading(15))
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
            } else if ["png", "jpg", "jpeg", "gif", "webp"].contains((link.target as NSString).pathExtension.lowercased()) {
                image(link.target)
            } else {
                Text(inline(raw))
            }
        }
    }

    /// An embedded picture (a scanned page, a canvas): on the Mac from the vault itself, as it is now;
    /// otherwise the copy server/vault.py keeps in vault.sqlite3, so iPhone and iPad show it too.
    @ViewBuilder private func image(_ target: String) -> some View {
        picture(at: target.contains("/") ? target : ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(target))
    }

    @ViewBuilder private func picture(at rel: String) -> some View {
        VaultPictureView(rel: rel, folder: folder) { picture in
            #if os(iOS)
            zoomed = VaultPicture(name: (rel as NSString).lastPathComponent, image: picture)
            #endif
        }
    }

    private func inline(_ text: String) -> AttributedString {
        let markdown = VaultText.markdown(text) { link in
            if let p = VaultText.passage(link, books: books) { return VaultText.passageURL(p) }
            return model.vault.documentID(linking: link.target).map { URL(string: "wol-doc://\($0)")! }
        }
        let parsed = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        // References written as words ("Rom 8:28", not a wikilink) are links too (PassageLinks).
        return PassageLinks.linking(parsed, books: books)
    }
}

/// An embedded picture (a scanned page, a canvas), read and decoded on a worker (lane speed-audit,
/// fix 7: it was decoded in the body at every redraw): on the Mac from the vault itself, as it is
/// now; otherwise the copy server/vault.py keeps in vault.sqlite3, so iPhone and iPad show it too.
struct VaultPictureView: View {
    let rel: String
    let folder: URL?
    /// Tapped (iOS): the picture opened to pinch and zoom.
    let zoom: (PlatformImage) -> Void
    @State private var loaded: (rel: String, picture: PlatformImage?)?

    var body: some View {
        Group {
            if let picture = loaded?.rel == rel ? loaded?.picture : nil {
                Image(platform: picture).resizable().scaledToFit().frame(maxHeight: 520)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    #if os(iOS)
                    .onTapGesture { zoom(picture) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(ZoomableImage.hint)
                    #endif
            } else if loaded?.rel == rel {
                Label("Canvas: \(rel) (in the vault)", systemImage: "photo").font(.caption).foregroundStyle(.secondary)
            } else {
                // Its place while it's read, so the page doesn't jump.
                Color.clear.frame(height: 120)
            }
        }
        .task(id: rel) {
            let (rel, vaultFolder, folder) = (rel, self.folder, ReferenceData.folder)
            let decoded = await LatestSearch.onWorker { () -> ImageDecoding.Decoded? in
                #if os(macOS)
                if let vaultFolder, let data = try? Data(contentsOf: vaultFolder.appending(path: rel)), let found = ImageDecoding.decode(data) {
                    return found
                }
                #endif
                return VaultData(folder: folder).image(rel).flatMap(ImageDecoding.decode)
            }
            guard !Task.isCancelled else { return }
            loaded = (rel, decoded.map(ImageDecoding.platformImage))
        }
    }
}

/// The whole vault: search it by words or by meaning (Meaning.available), browse by group.
struct VaultBrowser: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Closes the sheet; in a tab (lane Every tab) the page stays: its tab's × closes it, and a
    /// dismiss there could take a collapsed iPad split back to the sidebar.
    private func leave() { if !inTab { dismiss() } }
    /// Its tab (lane Every tab): the search in the page (the Mac's window has no toolbar row), and a
    /// document opened as a tab of its own.
    @Environment(\.inTab) private var inTab
    @State private var query = ""
    @State private var group = ""
    @AppStorage("vaultByMeaning") private var byMeaning = false
    @State private var results: [VaultData.Card] = []
    @State private var note: String?
    @State private var looking = false
    @State private var path: [VaultData.Opening] = []

    var body: some View {
        NavigationStack(path: $path) {
            let status = model.vault.status()
            List {
                Section {
                    if inTab {
                        TextField(byMeaning ? "What you’re looking for, in your own words" : "Search sermons, notes and books", text: $query)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("vault.search")
                    }
                    Text("\(status.documents) documents and \(status.references) Scripture references from \((status.vault as NSString).lastPathComponent), read \(status.builtAt.replacingOccurrences(of: "T", with: " at ")). Read only: edit in Obsidian.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Show", selection: $group) {
                        Text("Everything").tag("")
                        ForEach(VaultData.groups, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .pickerStyle(.segmented)
                    if Meaning.available {
                        Toggle("By meaning", isOn: $byMeaning)
                        if byMeaning, status.passages > 0, status.indexed < status.passages {
                            Text("\(status.indexed) of \(status.passages) passages indexed for meaning so far.").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                    if !model.vault.importItems().isEmpty {
                        Button {
                            leave()
                            // Once this sheet has gone, so the import's can open.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.importingVault = true }
                        } label: { Label("Bring your own writing into your study", systemImage: "square.and.arrow.down.on.square") }
                        .buttonStyle(.borderless)
                    }
                }
                Section(looking ? "Looking…" : "\(results.count) \(query.isEmpty ? "documents" : (byMeaning ? "close in meaning" : "found"))") {
                    ForEach(results) { card in
                        Button {
                            let opening = VaultData.Opening(id: card.id, at: card.at, clippingBlock: card.block)
                            if inTab { model.vaultOpening = opening } else { path.append(opening) }
                        } label: { VaultRow(card: card) }.buttonStyle(.plain)
                    }
                }
            }
            .modifier(SearchableUnlessInTab(query: $query, prompt: byMeaning ? "What you’re looking for, in your own words" : "Search sermons, notes and books"))
            .task(id: "\(query)|\(group)|\(byMeaning)") { await search() }
            .navigationTitle("Obsidian vault")
            .navigationDestination(for: VaultData.Opening.self) { o in
                VaultDocumentPage(opening: o, follow: { path.append($0) }, close: { leave() })
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { SheetDone { dismiss() } } }
        }
        .sheetSize(minWidth: 560, minHeight: 680)
    }

    private func search() async {
        let words = query.trimmingCharacters(in: .whitespaces)
        try? await Task.sleep(for: .milliseconds(words.isEmpty ? 0 : 300))
        if Task.isCancelled { return }
        note = nil
        if byMeaning, Meaning.available, !words.isEmpty {
            looking = true
            defer { looking = false }
            do {
                let found = try await model.vault.meaningSearch(words, group: group.isEmpty ? nil : group)
                if !Task.isCancelled { results = found }
                return
            } catch {
                note = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
        // Sermons in the same order as Search's Sermons, each opening at the words (lane sermon-search).
        if group == "sermon", !words.isEmpty {
            let vault = model.vault
            let found = await LatestSearch.onWorker { vault.sermonHits(words, most: 50).hits.compactMap(\.card) }
            if !Task.isCancelled { results = found }
            return
        }
        results = model.vault.search(words, group: group.isEmpty ? nil : group)
    }
}

/// The system's search field, except in a tab, where the page has its own (the Mac's window has no
/// toolbar row to hold it).
struct SearchableUnlessInTab: ViewModifier {
    @Environment(\.inTab) private var inTab
    @Binding var query: String
    let prompt: String

    func body(content: Content) -> some View {
        if inTab { content } else { content.searchable(text: $query, prompt: prompt) }
    }
}
