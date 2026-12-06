import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Search the Greek and Hebrew (docs/lanes/original-search.md): a field that reads a word, a parsing
/// and books together ("G25 aorist in John"; OriginalSearch.swift), then the uses found:
/// how many, a chart of them by book (a tap shows one book), the words and forms found (a tap shows
/// one), and each verse in your NASB95 with the English linked to the use marked (decision 94's
/// links, only where the verse's text is the one they were made for), its Greek or Hebrew and parsing
/// beside it. A tap opens the passage; on the Mac ⌘-click, and everywhere the context menu, opens it
/// in a new window. Built to docs/ipad-reliability.md: the search runs on a worker in `.task(id:)`,
/// the layout takes the width it's offered, the list is lazy, and each phase is its own AnyView.

/// The root sheet `AppModel.originalSearch` opens (from the Bible search, the word card).
struct OriginalSearchHost: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content.sheet(item: $model.originalSearchSheet) { opening in
            OriginalSearchSheet(opening: opening, study: { lemma in
                // Once the search's sheet has gone, so the word study's can open.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.study(lemma.strong, original: lemma.lemma) }
            })
        }
    }
}

/// The search in a sheet of its own, with Done. `opened` takes a passage chosen once the sheet has
/// gone (a word study's sheet underneath closes too); without it the reader shows it.
struct OriginalSearchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    /// Closes the sheet; in a tab (lane Every tab) the page stays: its tab's × closes it, and a
    /// dismiss there could take a collapsed iPad split back to the sidebar.
    private func leave() { if !inTab { dismiss() } }
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var multipleWindows
    let opening: OriginalSearch.Opening
    var opened: ((PassageRef) -> Void)? = nil
    var study: ((OriginalSearch.Lemma) -> Void)? = nil

    private func open(_ ref: PassageRef) {
        if let opened { opened(ref) } else { model.show(ref, from: .search) }
        leave()
    }

    /// Beside this one (another window on the Mac, Stage Manager on the iPad); the search stays open.
    private func newWindow(_ ref: PassageRef) {
        openWindow(value: WindowPlace(book: ref.book, chapter: ref.chapter, verse: ref.verse))
    }

    private func studyWord(_ lemma: OriginalSearch.Lemma) {
        leave()
        study?(lemma)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                KindIcon(kind: .original)
                Text("Search the Greek and Hebrew").font(.headline).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                SheetDone { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("original.done")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)
            OriginalSearchView(opening: opening, open: open, newWindow: multipleWindows ? newWindow : nil, study: study == nil ? nil : studyWord)
        }
        .background(Theme.page)
        .sheetSize(minWidth: 560, minHeight: 600)
        #if os(macOS)
        .frame(idealWidth: 880, idealHeight: 820)
        #else
        .presentationSizing(.page)
        #endif
    }
}

/// The field and what it finds.
struct OriginalSearchView: View {
    @Environment(AppModel.self) private var model
    let opening: OriginalSearch.Opening
    let open: (PassageRef) -> Void
    var newWindow: ((PassageRef) -> Void)?
    var study: ((OriginalSearch.Lemma) -> Void)?

    enum Phase {
        case idle
        case looking
        case failed(String)
        case found(OriginalSearch.Results)
    }

    /// What a search is run for: what was submitted, and what a tap has narrowed it to.
    struct Request: Hashable {
        var query: String
        var filter: OriginalSearch.Filter
    }

    @State private var text = ""
    @State private var request = Request(query: "", filter: .init())
    @State private var phase = Phase.idle
    /// Verses after the first page, and each verse's NASB95 text (read on the main actor, a page at a time).
    @State private var more: [OriginalSearch.VerseHits] = []
    @State private var texts: [String: String] = [:]
    @State private var loadingMore = false
    @State private var allForms = false
    /// The opening's query has been put in the field: once, so a field cleared since isn't filled
    /// again when the view comes back (its tab brought to the front).
    @State private var filled = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            field
            Rectangle().fill(Theme.rule).frame(height: 0.5)
            content
        }
        .onAppear {
            guard !filled else { return }
            filled = true
            text = opening.query
            request = Request(query: opening.query, filter: opening.filter ?? .init(book: opening.book))
            model.keptSearch = .init(query: request.query, original: request.filter)
            focused = opening.query.isEmpty
        }
        .onChange(of: request) { model.keptSearch = .init(query: request.query, original: request.filter) }
        // A cleared field is no search: the Try examples come back (`run` shows them for no query).
        .onChange(of: text) {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !request.query.isEmpty {
                request = Request(query: "", filter: .init())
            }
        }
        // What every search reads first (the codes, each number's count, the dictionary), on a worker.
        .task { await Task.detached(priority: .utility) { OriginalSearch.Engine.shared.warm() }.value }
        .task(id: request) { await run(request) }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField(OriginalSearch.placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.body)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($focused)
                .onSubmit(submit)
                .accessibilityIdentifier("original.field")
            if case .looking = phase { ProgressView().controlSize(.small) }
            Button("Search", action: submit)
                .buttonStyle(.pill(.original, compact: true))
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("original.search")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func submit() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A new query starts unnarrowed; the same one again keeps what was chosen.
        request = Request(query: typed, filter: typed == request.query ? request.filter : .init())
    }

    private var content: some View {
        switch phase {
        case .idle:
            return AnyView(ScrollView { OriginalSearchHelp(pick: tryExample).padding(16).frame(maxWidth: 860, alignment: .leading) })
        case .looking:
            return AnyView(ProgressView("Looking…").frame(maxWidth: .infinity, maxHeight: .infinity))
        case .failed(let message):
            return AnyView(ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(message, systemImage: "exclamationmark.bubble")
                        .font(.callout)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("original.problem")
                    OriginalSearchHelp(pick: tryExample)
                }
                .padding(16)
                .frame(maxWidth: 860, alignment: .leading)
            })
        case .found(let results):
            return AnyView(found(results))
        }
    }

    private func tryExample(_ example: String) {
        text = example
        submit()
    }

    private func found(_ r: OriginalSearch.Results) -> some View {
        let verses = r.page + more
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                OriginalSearchSummary(results: r, query: request.query, filter: request.filter, study: study)
                    .padding(.bottom, 14)
                if r.byBook.count > 0 {
                    OriginalBooksChart(books: r.byBook, chosen: request.filter.book) { book in
                        request.filter.book = request.filter.book == book ? nil : book
                    }
                    .padding(.bottom, 14)
                }
                if r.lemmas.count > 1 {
                    OriginalWordsFound(lemmas: r.lemmas, chosen: request.filter.strong) { strong in
                        request.filter.strong = request.filter.strong == strong ? nil : strong
                    }
                    .padding(.bottom, 14)
                }
                if !r.forms.isEmpty {
                    OriginalFormsList(forms: r.forms, formCount: r.formCount, chosen: request.filter.form, all: $allForms) { form in
                        request.filter.form = request.filter.form == form ? nil : form
                    }
                    .padding(.bottom, 14)
                }
                if !request.filter.isEmpty {
                    OriginalFilterBar(filter: $request.filter, lemmas: r.lemmas, forms: r.forms).padding(.bottom, 10)
                }
                if verses.isEmpty {
                    Text(r.total == 0 ? "No uses found." : "No verses.").font(.callout).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("original.none")
                }
                ForEach(verses) { v in
                    OriginalVerseRow(verse: v, text: texts[v.id], open: open, newWindow: newWindow)
                    Rectangle().fill(Theme.rule).frame(height: 0.5)
                }
                if verses.count < r.verses {
                    Button {
                        Task { await loadMore(after: verses.count) }
                    } label: {
                        Text(loadingMore ? "Looking…" : "Show \(min(OriginalSearch.Engine.pageSize, r.verses - verses.count)) more of \(r.verses.formatted()) verses")
                    }
                    .buttonStyle(.pill)
                    .disabled(loadingMore)
                    .padding(.top, 12)
                    .accessibilityIdentifier("original.more")
                }
                Text(ReferenceData.wordAttribution + ". The English marked in each verse is linked to the Greek or Hebrew by rules from open data (decision 94), not Lockman’s tagging.")
                    .font(.caption2).foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
            }
            .padding(16)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Running

    private func run(_ request: Request) async {
        let typed = request.query
        guard !typed.isEmpty else {
            phase = .idle
            return
        }
        more = []
        let engine = OriginalSearch.Engine.shared
        await LatestSearch.run(after: .milliseconds(40), {
            let query = try OriginalSearch.parse(typed)
            let filter = request.filter
            return try await Task.detached(priority: .userInitiated) { try engine.search(query, filter: filter) }.value
        }, show: { found in
            switch found {
            case .looking:
                // The last results stay while a tap narrows them; a new search shows it's looking.
                if case .found = phase {} else { phase = .looking }
            case .found(let results):
                readTexts(results.page)
                phase = .found(results)
            case .failed(let message):
                phase = .failed(message)
            }
        })
    }

    private func loadMore(after offset: Int) async {
        guard !loadingMore, let query = try? OriginalSearch.parse(request.query) else { return }
        loadingMore = true
        defer { loadingMore = false }
        let filter = request.filter, engine = OriginalSearch.Engine.shared, asked = request
        let page = (try? await Task.detached(priority: .userInitiated) { try engine.page(query, filter: filter, offset: offset) }.value) ?? []
        guard asked == request, !Task.isCancelled else { return }
        readTexts(page)
        more += page
    }

    /// The verses' NASB95 text from the library, a page at a time (small keyed reads).
    private func readTexts(_ verses: [OriginalSearch.VerseHits]) {
        for v in verses where v.verse >= 1 && texts[v.id] == nil {
            texts[v.id] = model.library.verseText(v.book, v.chapter, v.verse)
        }
    }
}

// MARK: - The summary

/// "143 uses in 110 verses", what was searched, and the word found (or a hint).
private struct OriginalSearchSummary: View {
    let results: OriginalSearch.Results
    let query: String
    let filter: OriginalSearch.Filter
    let study: ((OriginalSearch.Lemma) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(results.total.formatted()) use\(results.total == 1 ? "" : "s")")
                    .font(.title2.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("in \(results.verses.formatted()) verse\(results.verses == 1 ? "" : "s")")
                    .font(.title3).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("original.total")
            Text("“\(query)”" + (filter.isEmpty ? "" : ", narrowed below")).font(Theme.small).foregroundStyle(Theme.muted)
            ForEach(results.notes, id: \.self) { note in
                Label(note, systemImage: "lightbulb").font(Theme.small).foregroundStyle(Theme.muted)
            }
            if results.lemmas.count == 1, let word = results.lemmas.first { OriginalWordLine(lemma: word, study: study) }
        }
    }
}

/// The one word found, as a lexicon heads it: the word in plum, how it's said, its gloss, its number.
private struct OriginalWordLine: View {
    let lemma: OriginalSearch.Lemma
    let study: ((OriginalSearch.Lemma) -> Void)?

    var body: some View {
        let hebrew = lemma.strong.hasPrefix("H")
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(lemma.lemma.isEmpty ? lemma.strong : lemma.lemma)
                .font(Theme.original(hebrew ? 28 : 24, hebrew: hebrew)).foregroundStyle(ContentKind.original.color)
            VStack(alignment: .leading, spacing: 1) {
                if !lemma.translit.isEmpty { Text(lemma.translit).font(.callout).italic().foregroundStyle(Theme.muted) }
                Text([lemma.gloss, lemma.strong].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.small).foregroundStyle(Theme.ink)
            }
            Spacer(minLength: 6)
            if let study {
                Button("Word study") { study(lemma) }
                    .buttonStyle(.pill(.original, compact: true))
                    .accessibilityIdentifier("original.study")
            }
        }
    }
}

// MARK: - By book

/// The uses by book as bars in the Bible's order, each with its count and short name; a tap shows
/// only that book, another tap all of them. Bars keep a fixed width and scroll sideways when there
/// are more than fit, so nothing is laid out from a measured width.
struct OriginalBooksChart: View {
    let books: [OriginalSearch.BookCount]
    let chosen: String?
    /// The identifiers' start: "original" here, "search" in Search's Bible group (lane search).
    var id = "original"
    /// What a bar counts ("use"; "verse" in Search) and its colour.
    var unit = "use"
    var tint = ContentKind.original.color
    let choose: (String) -> Void

    var body: some View {
        let most = max(1, books.map(\.count).max() ?? 1)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("By book").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                Text("\(books.count) book\(books.count == 1 ? "" : "s")").font(.callout).foregroundStyle(Theme.muted)
                Spacer(minLength: 6)
                // Always there, so choosing a book doesn't grow the head under the finger and move the
                // bars (W1-30); hidden while no book is chosen.
                Button("All books") { if let chosen { choose(chosen) } }
                    .buttonStyle(.pill(.original, compact: true))
                    .disabled(chosen == nil)
                    .opacity(chosen == nil ? 0 : 1)
                    .accessibilityHidden(chosen == nil)
                    .accessibilityIdentifier("\(id).allBooks")
            }
            ScrollView(.horizontal, showsIndicators: books.count > 20) {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(books) { b in
                        OriginalBookBar(book: b, share: Double(b.count) / Double(most), chosen: chosen == b.book, dimmed: chosen != nil && chosen != b.book, id: id, unit: unit, tint: tint) {
                            choose(b.book)
                        }
                    }
                }
                .padding(.bottom, 2)
            }
            .accessibilityIdentifier("\(id).chart")
        }
    }
}

struct OriginalBookBar: View {
    let book: OriginalSearch.BookCount
    let share: Double
    let chosen: Bool
    let dimmed: Bool
    var id = "original"
    var unit = "use"
    var tint = ContentKind.original.color
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 3) {
                Text("\(book.count)").font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(chosen ? tint : tint.opacity(dimmed ? 0.25 : 0.6))
                    .frame(width: 20, height: max(3, 84 * share))
                Text(OriginalSearch.shortNames[book.book] ?? book.book)
                    .font(.system(size: 10, weight: chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? tint : Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: 32, height: 122, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(book.book): \(book.count) \(unit)\(book.count == 1 ? "" : "s")")
        .accessibilityLabel("\(book.book), \(book.count) \(unit)\(book.count == 1 ? "" : "s")")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("\(id).book.\(book.book)")
    }
}

// MARK: - Words and forms

/// More than one word found ("el", or "agapao or phileo"): each with its count, a tap showing only it.
private struct OriginalWordsFound: View {
    let lemmas: [OriginalSearch.Lemma]
    let chosen: String?
    let choose: (String) -> Void

    var body: some View {
        // A dictionary form two numbers share (ἀφίημι's meanings) is told apart by its number.
        let shared = Set(Dictionary(grouping: lemmas, by: \.lemma).filter { $0.value.count > 1 }.keys)
        VStack(alignment: .leading, spacing: 6) {
            Text("Words").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
            FlowLayout(spacing: 6) {
                ForEach(lemmas.prefix(40)) { w in
                    Button { choose(w.strong) } label: {
                        Chip(text: "\(w.lemma.isEmpty ? w.strong : w.lemma) \(w.translit)" + (shared.contains(w.lemma) ? " \(w.strong)" : ""),
                             count: w.count, active: chosen == w.strong, kind: .original)
                    }
                    .buttonStyle(.plain)
                    .help([w.gloss, w.strong].filter { !$0.isEmpty }.joined(separator: " · "))
                    .accessibilityIdentifier("original.word.\(w.strong)")
                }
            }
            if lemmas.count > 40 {
                Text("and \(lemmas.count - 40) more").font(Theme.small).foregroundStyle(Theme.muted)
            }
        }
    }
}

/// The forms found, the most used first: the spelling, its parsing in words, how often; a tap shows
/// only that form.
private struct OriginalFormsList: View {
    let forms: [OriginalSearch.Form]
    let formCount: Int
    let chosen: OriginalSearch.FormKey?
    @Binding var all: Bool
    let choose: (OriginalSearch.FormKey) -> Void

    var body: some View {
        let shown = Array(forms.prefix(all ? 60 : 8))
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Forms").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                Text("\(formCount.formatted())").font(.callout).foregroundStyle(Theme.muted)
            }
            VStack(spacing: 0) {
                ForEach(shown) { f in
                    OriginalFormRow(form: f, chosen: chosen == f.key) { choose(f.key) }
                    if f.id != shown.last?.id { Rectangle().fill(Theme.rule).frame(height: 0.5) }
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.rule.opacity(0.8), lineWidth: 0.5))
            if formCount > 8 {
                Button(all ? "Fewer forms" : formCount <= 60 ? "Show all \(formCount) forms" : "Show 60 of \(formCount.formatted()) forms") { all.toggle() }
                    .buttonStyle(.pill)
            }
        }
    }
}

private struct OriginalFormRow: View {
    let form: OriginalSearch.Form
    let chosen: Bool
    let choose: () -> Void

    var body: some View {
        let hebrew = form.key.strong.hasPrefix("H")
        let parsing = Morphology.parsing(form.key.grammar, hebrew: hebrew)
        Button(action: choose) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(form.spelling)
                    .font(Theme.original(hebrew ? 19 : 16.5, hebrew: hebrew))
                    .foregroundStyle(ContentKind.original.color)
                    .lineLimit(1)
                    .frame(minWidth: 70, alignment: .leading)
                Text(parsing.full.isEmpty ? form.key.grammar : parsing.full)
                    .font(Theme.small).foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(form.count)").font(Theme.small.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(chosen ? ContentKind.original.wash : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(form.key.grammar) · \(form.key.strong)" + (form.spellings > 1 ? " · \(form.spellings) spellings" : ""))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("original.form.\(form.id)")
    }
}

/// What a tap narrowed the list to, each with a way back.
private struct OriginalFilterBar: View {
    @Binding var filter: OriginalSearch.Filter
    let lemmas: [OriginalSearch.Lemma]
    let forms: [OriginalSearch.Form]

    var body: some View {
        FlowLayout(spacing: 6) {
            Text("Showing").font(Theme.small).foregroundStyle(Theme.muted)
            if let book = filter.book {
                Button { filter.book = nil } label: { Chip(text: book, icon: "xmark", active: true, kind: .original) }.buttonStyle(.plain)
            }
            if let strong = filter.strong {
                let lemma = lemmas.first { $0.strong == strong }?.lemma ?? ""
                Button { filter.strong = nil } label: { Chip(text: lemma.isEmpty ? strong : lemma, icon: "xmark", active: true, kind: .original) }
                    .buttonStyle(.plain)
            }
            if let form = filter.form {
                let found = forms.first { $0.key == form }
                Button { filter.form = nil } label: { Chip(text: "\(found?.spelling ?? "") \(form.grammar)", icon: "xmark", active: true, kind: .original) }
                    .buttonStyle(.plain)
            }
            Button("Show all") { filter = .init() }.buttonStyle(.pill(.original, compact: true))
                .accessibilityIdentifier("original.clear")
        }
    }
}

// MARK: - A verse

/// A verse: its reference, each use's Greek or Hebrew with its parsing and gloss, and the verse in
/// NASB95 with the English linked to the uses marked.
private struct OriginalVerseRow: View {
    let verse: OriginalSearch.VerseHits
    let text: String?
    let open: (PassageRef) -> Void
    let newWindow: ((PassageRef) -> Void)?

    var body: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(WordConcordance.shortReference(book: verse.book, chapter: verse.chapter, verse: verse.verse))
                        .font(Theme.label)
                        .foregroundStyle(ContentKind.crossReference.color)
                        .lineLimit(1)
                    FlowLayout(spacing: 10) {
                        ForEach(verse.hits) { OriginalHitLabel(hit: $0) }
                    }
                }
                passage
            }
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(verse.passage.formatted)" + (newWindow == nil ? "" : "; ⌘-click for a new window"))
        .contextMenu {
            Button { open(verse.passage) } label: { Label("Open", systemImage: "arrow.right.circle") }
            if let newWindow {
                Button { newWindow(verse.passage) } label: { Label("New window", systemImage: "macwindow.badge.plus") }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("original.row.\(verse.id)")
    }

    private func tap() {
        #if os(macOS)
        if let newWindow, NSEvent.modifierFlags.contains(.command) {
            newWindow(verse.passage)
            return
        }
        #endif
        open(verse.passage)
    }

    @ViewBuilder private var passage: some View {
        if verse.verse == 0 {
            Text("The psalm’s title").font(Theme.small).italic().foregroundStyle(Theme.muted)
        } else if let text {
            Text(Self.marked(text, verse: verse))
                .font(Theme.display(15))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The verse with the English linked to its uses in bold, in the Greek and Hebrew's plum, on its wash.
    static func marked(_ text: String, verse: OriginalSearch.VerseHits) -> AttributedString {
        let words = Set(verse.hits.flatMap(\.nasbWords))
        var out = AttributedString()
        for run in OriginalSearch.runs(text, hash: verse.nasbHash, words: words) {
            var piece = AttributedString(run.text)
            if run.marked {
                piece.foregroundColor = ContentKind.original.color
                piece.backgroundColor = ContentKind.original.wash
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            out += piece
        }
        return out
    }
}

/// A use: the word in plum, its parsing in short, its gloss.
private struct OriginalHitLabel: View {
    let hit: OriginalSearch.Hit

    var body: some View {
        let parsing = Morphology.parsing(hit.grammar, hebrew: hit.hebrew)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(hit.original).font(Theme.original(hit.hebrew ? 18 : 16, hebrew: hit.hebrew)).foregroundStyle(ContentKind.original.color)
            Text(parsing.short.isEmpty ? hit.grammar : parsing.short).font(Theme.small).foregroundStyle(Theme.muted)
            if !hit.gloss.isEmpty { Text("“\(hit.gloss)”").font(Theme.small).foregroundStyle(Theme.ink) }
        }
        .help(parsing.full)
    }
}

// MARK: - How to search

/// What the field reads, with examples to try.
struct OriginalSearchHelp: View {
    let pick: (String) -> Void

    private let ways: [(String, String)] = [
        ("A Strong’s number", "G25, H2617 (a plain number takes in all its meanings)"),
        ("A word", "ἀγαπάω, חסד, or spelled out: agapao, chesed. Any form of a word finds it in all its forms; add a parsing, or tap a form in the results, for one form"),
        ("A parsing", "aorist imperative, perfect passive participle, qal perfect 3ms, genitive singular; or a code: V-AAM, HVqp"),
        ("Where", "in John, in Rom–Gal, in NT, in the Gospels, in Paul, in the Prophets"),
        ("Either word", "agapao or phileo"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Every use of a Greek or Hebrew word, a parsing, or both, as Logos’s morph search finds them.")
                .font(.callout).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ways, id: \.0) { way in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(way.0).font(Theme.label).foregroundStyle(Theme.ink)
                        Text(way.1).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Try").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
            FlowLayout(spacing: 6) {
                ForEach(OriginalSearch.examples, id: \.self) { example in
                    Button { pick(example) } label: { Chip(text: example) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("original.example.\(example)")
                }
            }
        }
    }
}
