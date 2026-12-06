import SwiftUI

// Lane w1-inductive: Highlight “Spirit” through Romans… (the Styles menu's item and its sheet), the
// Styles popover's lead chip for a word kept that way, and Meanings…'s "Words highlighted through a
// book". The finding and writing are in Model/KeyWordsMarking.swift.

/// What the sheet starts from: the word, how to match it, and (from a selection) the verse to go on
/// from; from Meanings… › Highlight the rest, the kept look.
struct KeyWordSheetSource: Identifiable {
    let id = UUID()
    var book: String
    var word: String
    /// The Greek or Hebrew word behind it, when the selected word has a link (or it was kept so).
    var strong: String?
    var original: String
    var startMatch: KeyWordMatch
    /// "From 8:9 on", from a selection.
    var from: (chapter: Int, verse: Int)?
    var look: KeyWordLook?
}

/// The sheet asked for in each window (the Styles menu lives in the reader; the sheet on the root).
@MainActor
@Observable
final class KeyWordRequests {
    static let shared = KeyWordRequests()
    var asked: [ObjectIdentifier: KeyWordSheetSource] = [:]

    func ask(_ model: AppModel, anchor: Anchor) {
        let strong = model.keyWordStrong(anchor)
        asked[ObjectIdentifier(model)] = KeyWordSheetSource(
            book: anchor.book, word: anchor.quote.trimmingCharacters(in: .whitespacesAndNewlines), strong: strong,
            original: strong.map(model.keyWordOriginal) ?? "", startMatch: strong == nil ? .english : .original,
            from: (anchor.chapter, anchor.start), look: nil)
    }
}

/// The Styles menu's item, for exactly one NASB95 word.
struct MarkThroughBookMenuItem: View {
    @Environment(AppModel.self) private var model
    let anchor: Anchor?
    var done: (() -> Void)?

    var body: some View {
        if let anchor, StudyActions.isOneWord(anchor) {
            Button("Highlight “\(anchor.quote.trimmingCharacters(in: .whitespacesAndNewlines))” through \(anchor.book)…") {
                // From the highlight button's popover: that closes first, as two can't be open at once.
                PopoverHandoff.after(done) { KeyWordRequests.shared.ask(model, anchor: anchor) }
            }
            .accessibilityIdentifier("highlight-through-book")
        }
    }
}

/// One popover hands over to the next (the selection bar's menus, the Styles menu's item): close it,
/// then go on once it has gone, as two can't be open at once. One copy of the timing.
enum PopoverHandoff {
    /// Runs `next` at once, or once the popover `close` puts away has gone.
    @MainActor
    static func after(_ close: (() -> Void)?, _ next: @escaping () -> Void) {
        guard let close else { return next() }
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: next)
    }
}

/// Presents the sheet the Styles menu asked for in this window.
struct MarkThroughBookHost: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let key = ObjectIdentifier(model)
        let requests = KeyWordRequests.shared
        return content.sheet(item: Binding(get: { requests.asked[key] }, set: { requests.asked[key] = $0 })) { source in
            MarkThroughBookSheet(source: source)
        }
    }
}

/// Highlight “Spirit” through Romans: how, matched how, where, the places, and one button.
struct MarkThroughBookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let source: KeyWordSheetSource

    @State private var meaningUID = ""
    @State private var color = "purple"
    @State private var style = "fill"
    @State private var match = KeyWordMatch.original
    @State private var fromHere = false
    @State private var found: [KeyWordMatch: [KeyWordPlace]] = [:]
    @State private var done: Set<String> = []
    @State private var unticked: Set<String> = []
    @State private var loading = true
    @State private var line: String?
    @State private var problem: String?
    @State private var started = false

    private var target: KeyWordTarget {
        KeyWordTarget(book: source.book, word: source.word, strong: match == .original ? source.strong : nil,
                      match: match == .original && source.strong != nil ? .original : .english, original: source.original)
    }
    /// Nil while the meaning chosen was removed since (Restore this meaning first).
    private var chosenLook: KeyWordLook? {
        KeyWordLook.chosen(meaningUID: meaningUID, color: color, style: style, live: model.actions.meanings())
    }
    /// What's shown and counted: a removed meaning still counts its own highlights, and
    /// highlightEveryOccurrence refuses it.
    private var look: KeyWordLook {
        chosenLook ?? KeyWordLook(color: color, style: style, meaningUID: meaningUID.isEmpty ? nil : meaningUID)
    }
    private var meaningRemoved: Bool { chosenLook == nil }
    private var places: [KeyWordPlace] { found[target.match] ?? [] }
    /// Ticked and not highlighted this way yet, in book order; at most 400 at once.
    private var toDo: [KeyWordPlace] { places.filter { !done.contains($0.id) && !unticked.contains($0.id) } }

    var body: some View {
        NavigationStack {
            AnyView(form)
                .navigationTitle("Highlight “\(source.word)” through \(source.book)")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(line == nil ? "Cancel" : "Done") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(buttonTitle) { highlight() }
                            .disabled(loading || toDo.isEmpty || meaningRemoved)
                            .accessibilityIdentifier("highlight-through-book-go")
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 360, idealWidth: 560, minHeight: 520)
        #endif
        .task {
            guard !started else { return }
            started = true
            if let kept = source.look { meaningUID = kept.meaningUID ?? ""; color = kept.color; style = kept.style }
            match = source.startMatch
            try? model.actions.useMeaningKey()
            await load()
        }
        .onChange(of: look) { refreshDone() }
        .onChange(of: fromHere) { Task { await load() } }
    }

    private var buttonTitle: String {
        KeyWordPlan.buttonTitle(toDo: toDo.count, book: source.book, compact: compact)
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    #else
    private var compact: Bool { false }
    #endif


    private var form: some View {
        Form {
            Section("Highlight as") {
                Picker("Meaning", selection: $meaningUID) {
                    Text("Just colour").tag("")
                    ForEach(model.actions.meanings(), id: \.meaningUID) { m in Text(m.name).tag(m.meaningUID) }
                    if meaningRemoved { Text("Removed meaning").tag(meaningUID) }
                }
                if meaningRemoved {
                    Text("Restore this meaning first (Meanings…), or choose another.")
                        .font(.callout).foregroundStyle(.red)
                }
                if meaningUID.isEmpty {
                    Picker("Colour", selection: $color) {
                        ForEach(DrawingFormat.highlightColors.sorted(), id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Style", selection: $style) {
                        // The Key word style is one word of one verse (decision 161): never through a book.
                        ForEach(HighlightStyle.all.filter { $0.id != HighlightStyle.keyWord }) { Text($0.menuTitle).tag($0.id) }
                    }
                }
                HStack(spacing: 8) {
                    StyleSwatch(color: look.color, style: look.style)
                    Text(source.word).font(.callout)
                }
            }
            if source.strong != nil {
                Section {
                    Picker("Match", selection: $match) {
                        Text("The \(target.language) word \(source.original)" + count(.original)).tag(KeyWordMatch.original)
                        Text("The English word “\(source.word)”" + count(.english)).tag(KeyWordMatch.english)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: { Text("Match") } footer: {
                    let english = (found[.original] ?? []).filter(\.byEnglish).count
                    if match == .original, english > 0 {
                        Text("\(english) of these are in verses with no \(target.language) links here, found by the English word.")
                    }
                }
            }
            if let from = source.from {
                Section("Where") {
                    Picker("Where", selection: $fromHere) {
                        Text("Whole book").tag(false)
                        Text("From \(from.chapter):\(from.verse) on").tag(true)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            if let line {
                Section { Text(line).font(.callout) }
            }
            if let problem {
                Section { Text(problem).font(.callout).foregroundStyle(.red) }
            }
            if loading {
                Section { ProgressView("Finding every place…") }
            } else if places.isEmpty {
                Section { Text("“\(source.word)” isn't found anywhere else in \(source.book).").foregroundStyle(.secondary) }
            } else {
                let chapters = Array(Set(places.map(\.chapter))).sorted()
                ForEach(chapters, id: \.self) { chapter in
                    Section("\(source.book) \(chapter)") {
                        ForEach(places.filter { $0.chapter == chapter }) { place in row(place) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func count(_ m: KeyWordMatch) -> String {
        guard let list = found[m] else { return "" }
        return " · \(list.count)"
    }

    private func row(_ place: KeyWordPlace) -> some View {
        let words = Text("\(place.verse) ").font(.caption.weight(.semibold)).foregroundColor(.secondary)
            + Text(place.before.isEmpty ? "" : "… " + place.before + " ")
            + Text(place.quote).bold()
            + Text(place.afterShown)
        return Group {
            if done.contains(place.id) {
                HStack { words.font(.callout); Spacer(); Text("Already highlighted").font(.caption).foregroundStyle(.secondary) }
            } else {
                Toggle(isOn: Binding(get: { !unticked.contains(place.id) },
                                     set: { if $0 { unticked.remove(place.id) } else { unticked.insert(place.id) } })) {
                    words.font(.callout)
                }
            }
        }
        .accessibilityIdentifier("highlight-through-place-\(place.id)")
    }

    // MARK: Finding and highlighting

    private func load() async {
        loading = true
        let chapters = StudyActions.keyWordChapters(source.book, library: model.library)
        let links = KeyWordLinks(reference: model.reference)
        let from = fromHere ? source.from : nil
        let word = source.word, book = source.book, strong = source.strong, original = source.original
        let lists = await Task.detached(priority: .userInitiated) { () -> [KeyWordMatch: [KeyWordPlace]] in
            var out: [KeyWordMatch: [KeyWordPlace]] = [:]
            if let strong {
                out[.original] = KeyWordFinder.find(KeyWordTarget(book: book, word: word, strong: strong, match: .original, original: original),
                                                    chapters: chapters, from: from, links: links.chapter)
            }
            out[.english] = KeyWordFinder.find(KeyWordTarget(book: book, word: word, strong: nil, match: .english),
                                               chapters: chapters, from: from, links: links.chapter)
            return out
        }.value
        guard !Task.isCancelled else { return }
        found = lists
        refreshDone()
        loading = false
    }

    private func refreshDone() {
        done = model.actions.keyWordDone(places, book: source.book, look: look)
    }

    private func highlight() {
        guard model.historyReturnToNow() else { return }
        problem = nil
        let plan = KeyWordPlan(target: target, places: places, done: done)
        // Ticked places past the first 400 wait for the next run (one Highlight change stays small).
        let later = Set(toDo.dropFirst(KeyWordFinder.most).map(\.id))
        do {
            let result = try model.actions.highlightEveryOccurrence(plan, look: look, skip: unticked.union(later), library: model.library,
                                                                     notebookUID: model.filingNotebookUID)
            try model.actions.saveMarkedWord(target, look: look)
            model.changed()
            let n = result.made.count
            line = "Highlighted \(n) place\(n == 1 ? "" : "s") in \(source.book). Undo highlight change takes them all back."
                + (later.isEmpty ? "" : " \(later.count) more are ticked: Highlight again for them.")
            refreshDone()
        } catch let stale as KeyWordsStale {
            problem = stale.localizedDescription
            Task { await load() }
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// The Styles popover's first chip: a word kept for this book, offered where it's selected and not
/// highlighted that way yet. One tap makes an ordinary highlight there, beside any it has.
struct KeyWordLeadChip: View {
    @Environment(AppModel.self) private var model
    var done: (() -> Void)?

    var body: some View {
        _ = model.revision
        guard let anchor = model.selectedAnchor(), anchor.resource == StudyBible.id,
              let row = model.actions.markedWordOffer(for: anchor, library: model.library, reference: model.reference) else {
            return AnyView(EmptyView())
        }
        return AnyView(Button { apply(row, anchor: anchor) } label: {
            HStack(spacing: 4) {
                StyleSwatch(color: row.color, style: row.style)
                Text("\(row.word) · \(row.book)").font(.caption)
            }
            .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .help("Highlight it as you highlight “\(row.word)” through \(row.book)")
        .accessibilityLabel("Highlight as \(row.word) through \(row.book)")
        .accessibilityIdentifier("highlight-through-book-chip"))
    }

    private func apply(_ row: MarkedWord, anchor: Anchor) {
        guard model.historyReturnToNow() else { return }
        let meaning = row.meaningUID.flatMap { id in model.actions.meanings(includingRemoved: true).first { $0.meaningUID == id } }
        do {
            _ = try model.actions.highlighting(anchor, color: row.color, style: row.style, additive: true, notebookUID: model.filingNotebookUID,
                                               meaning: meaning, in: model.library.chapter(anchor.book, anchor.chapter))
            model.changed()
            done?()
        } catch { model.report(error) }
    }
}

/// Meanings…'s "Words highlighted through a book": each with how many places are highlighted,
/// Highlight the rest, and Stop offering (every highlight stays).
struct MarkedWordsSection: View {
    @Environment(AppModel.self) private var model
    @State private var counts: [String: (done: Int, all: Int)] = [:]
    @State private var rest: KeyWordSheetSource?

    var body: some View {
        _ = model.revision
        let rows = model.actions.markedWords()
        return Group {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Words highlighted through a book").font(.headline)
                    ForEach(rows, id: \.uid) { row in
                        HStack(spacing: 8) {
                            StyleSwatch(color: row.color, style: row.style)
                            Text(label(row)).font(.callout)
                            Spacer()
                            Button("Highlight the rest") {
                                rest = KeyWordSheetSource(book: row.book, word: row.word, strong: row.strong.isEmpty ? nil : row.strong,
                                                          original: row.original, startMatch: row.target.match, from: nil, look: row.look)
                            }
                            Button("Stop offering") {
                                do { try model.actions.stopOffering(row); model.changed() } catch { model.report(error) }
                            }
                            .help("No more offers for this word. Its highlights stay where they are.")
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                    }
                }
                .task(id: rows.map { "\($0.uid)|\($0.updatedAt.timeIntervalSince1970)" }.joined() + "|\(model.revision)") { await count(rows) }
                .sheet(item: $rest) { MarkThroughBookSheet(source: $0) }
            }
        }
    }

    private func label(_ row: MarkedWord) -> String {
        guard let c = counts[row.uid] else { return "\(row.word) · \(row.book)" }
        return "\(row.word) · \(row.book) · \(c.done) of \(c.all) highlighted"
    }

    private func count(_ rows: [MarkedWord]) async {
        let links = KeyWordLinks(reference: model.reference)
        for row in rows {
            let chapters = StudyActions.keyWordChapters(row.book, library: model.library)
            let target = row.target
            let places = await Task.detached(priority: .utility) {
                KeyWordFinder.find(target, chapters: chapters, links: links.chapter)
            }.value
            guard !Task.isCancelled else { return }
            counts[row.uid] = (model.actions.keyWordDone(places, book: row.book, look: row.look).count, places.count)
        }
    }
}
