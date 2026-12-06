import SwiftUI

/// The Translations tab's comparison (Model/TextComparison.swift, as Logos's Text Comparison): the
/// selected verses in each chosen version, with the words that differ from the base coloured, a red
/// dot where the base's words differ or are left out (tap or click it for them), and how much of
/// each verse differs. The base is NASB95, or the Bible on the page while it follows the page.
///
/// Laid out in the width it's offered (the study column, the iPad's notes desk, an iPhone): each
/// version's words wrap as one text, with no layout chosen from a measured size. The library is
/// read in a task, off the main actor, never while the view's body is drawn.
struct TextComparisonView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    let place: VersePlace

    /// Which versions, and how they're compared: this device's view settings (the window's
    /// `defaultAppStorage`, AppModel.viewDefaults).
    @AppStorage("compareVersions") private var kept = ""
    @AppStorage("compareShowDifferences") private var showDifferences = true
    @AppStorage("compareShowBase") private var showBase = false
    @AppStorage("compareFollowsPage") private var followsPage = true
    @AppStorage("compareIgnoreCase") private var ignoreCase = true
    @AppStorage("compareIgnorePunctuation") private var ignorePunctuation = true
    @AppStorage("compareIgnoreMarks") private var ignoreMarks = true

    @State private var loaded: Loaded?
    /// The red dot opened (its block, row and place in the row).
    @State private var opened: Mark?

    struct Loaded: Equatable {
        var key: String
        var base: Base
        var offered: [OpenLibrary.Source]
        var coverage: [String: String]
        var blocks: [TextComparison.Block]
        var absent: [TextComparison.Version]
        var shown: Int
    }

    struct Base: Equatable {
        var id: String
        var short: String
    }

    struct Mark: Hashable {
        var verse: Int
        var row: String
        var index: Int
    }

    private var options: TextComparison.Options {
        .init(ignoreCase: ignoreCase, ignorePunctuation: ignorePunctuation, ignoreMarks: ignoreMarks)
    }

    /// The page's Bible when the comparison follows it, else NASB95.
    private var baseID: String {
        guard followsPage, place.book == model.chapter?.book, place.chapter == model.chapter?.chapter else { return AppModel.studyBible }
        return model.shownBible?.source.id ?? AppModel.studyBible
    }

    private var key: String {
        "\(place.book)|\(place.chapter)|\(place.start)|\(place.end)|\(baseID)|\(versions)|\(ignoreCase)\(ignorePunctuation)\(ignoreMarks)"
    }

    private var versions: String {
        #if DEBUG
        if let debug = Self.debugVersions { return debug }
        #endif
        return kept
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let loaded, loaded.key == key {
                content(loaded)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .task(id: key) { await load() }
        .environment(\.openURL, OpenURLAction { url in
            guard let mark = Self.mark(from: url) else { return .systemAction }
            opened = opened == mark ? nil : mark
            return .handled
        })
    }

    // MARK: The controls

    private var header: some View {
        let base = loaded?.base.short ?? (baseID == AppModel.studyBible ? AppModel.studyBible : baseID)
        // The versions shown: those chosen, less any without these verses (listed under them).
        let count = loaded.map { TextComparison.chosen(versions, offered: $0.offered.map(\.id), base: baseID).count - $0.absent.count }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                // The count in words, where the iPhone shows it (W1-32); the base it's compared with.
                Text(count.map { "Comparing \($0) version\($0 == 1 ? "" : "s") with \(base)" } ?? "Comparing with \(base)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ContentKind.book.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("compare.head")
                    .help(baseID == AppModel.studyBible ? "Each version is compared with \(StudyBible.id), your study text"
                          : "Each version is compared with \(base), the Bible on the page (Follow the page's Bible is on)")
                Spacer(minLength: 4)
                versionsMenu
                optionsMenu
            }
        }
    }

    private var versionsMenu: some View {
        let offered = loaded?.offered ?? []
        let ids = offered.map(\.id)
        let chosen = Set(TextComparison.chosen(versions, offered: ids, base: baseID))
        return Menu {
            ForEach(offered.filter { $0.id != baseID }) { source in
                Toggle(isOn: Binding(get: { chosen.contains(source.id) },
                                     set: { _ in kept = TextComparison.toggled(source.id, in: versions, offered: ids, base: baseID) })) {
                    Text("\(source.short) · \(source.name)" + (loaded?.coverage[source.id].map { " (\($0))" } ?? ""))
                }
            }
            Divider()
            Button("The usual five (BSB, KJV, ASV, YLT, ESV)") { kept = "" }
        } label: {
            Label("Versions", systemImage: "rectangle.split.2x1")
                .font(.caption)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize()
        .accessibilityIdentifier("compare.versions")
        .help("The versions compared with the base")
    }

    private var optionsMenu: some View {
        Menu {
            Toggle("Show differences", isOn: $showDifferences)
            Toggle("Show base text", isOn: $showBase)
            Toggle("Follow the page’s Bible", isOn: $followsPage)
            Divider()
            Toggle("Ignore capitals", isOn: $ignoreCase)
            Toggle("Ignore punctuation", isOn: $ignorePunctuation)
            Toggle("Ignore accents and marks", isOn: $ignoreMarks)
        } label: {
            Image(systemName: "slider.horizontal.3").font(.caption)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityIdentifier("compare.options")
        .accessibilityLabel("Comparison options")
        .help("Show differences, the base text inline, follow the page’s Bible, and what counts as a difference")
    }

    // MARK: The verses

    @ViewBuilder private func content(_ loaded: Loaded) -> some View {
        if loaded.blocks.isEmpty {
            Text(loaded.absent.isEmpty ? "No versions chosen to compare." : "None of the versions chosen has these verses.")
                .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(loaded.blocks) { block in
            VStack(alignment: .leading, spacing: 6) {
                if loaded.blocks.count > 1 {
                    Text("\(place.book == "Psalms" ? "Psalm" : place.book) \(place.chapter):\(block.verse)")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                row(label: loaded.base.short, text: block.base.map { Text($0).foregroundStyle(Theme.muted) }
                    ?? Text("The \(loaded.base.short) source is missing this verse; the versions are shown as they read.").italic().foregroundStyle(.secondary),
                    greek: OpenLibrary.isGreek(block.base ?? ""), help: "The base text")
                ForEach(block.rows) { r in
                    versionRow(r, block: block, base: loaded.base)
                }
            }
            .padding(.bottom, 4)
        }
        if loaded.shown < place.end - place.start + 1 {
            Text("The first \(loaded.shown) verses of the selection.").font(.caption2).foregroundStyle(.secondary)
        }
        if !loaded.absent.isEmpty {
            Text("Not in these verses: " + loaded.absent.map { v in v.short + (loaded.coverage[v.id].map { " (\($0) only)" } ?? "") }.joined(separator: ", "))
                .font(.caption2).foregroundStyle(.secondary)
        }
        Attribution("Words that differ from \(loaded.base.short) are coloured; a red dot marks where its words differ or are left out (tap it to see them); the % is how much of each verse differs. Every text is at \(StudyBible.id)’s verse numbers (its own shown where it numbers otherwise), and none is filled from another.")
    }

    @ViewBuilder private func versionRow(_ r: TextComparison.Row, block: TextComparison.Block, base: Base) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let text = r.text {
                let words = r.result.map { attributed($0, verse: block.verse, row: r.id) } ?? AttributedString(text)
                row(label: r.short, text: Text(words), greek: r.greek, help: r.name + (r.result.map { help($0, base: base.short) } ?? ""))
                if let own = r.own {
                    Text("\(own) in \(r.short)’s numbering").font(.caption2).foregroundStyle(.secondary).padding(.leading, stacked ? 0 : 60)
                }
                if let opened, opened.verse == block.verse, opened.row == r.id, let result = r.result,
                   let piece = Self.markedPiece(result, index: opened.index) {
                    callout(piece, base: base.short, version: r.short)
                }
            } else {
                row(label: r.short, text: Text("hasn’t this verse at \(StudyBible.id)’s numbers").italic().foregroundStyle(.secondary),
                    greek: false, help: "\(r.name) has no text at this verse; nothing is filled in from another version")
            }
        }
    }

    /// A version's label in a column of its own, its words wrapping beside it; at compact width (the
    /// iPhone) the label over its words, a readable stack (W1-32), chosen by the size class, never a
    /// measured width.
    @ViewBuilder private func row(label: String, text: Text, greek: Bool, help: String) -> some View {
        let name = Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(ContentKind.book.color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        // Not selectable: a selectable text takes the click a red dot needs (All texts is for copying).
        let words = text
            .font(greek ? .custom("Palatino", size: 15) : .reading(14))
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        if stacked {
            VStack(alignment: .leading, spacing: 2) { name; words }.help(help)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) { name.frame(width: 52, alignment: .leading); words }.help(help)
        }
    }

    /// The labels over the words: an iPhone's compact width.
    private var stacked: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    /// What NASB95 (the base) has at the dot opened.
    private func callout(_ piece: (words: [String], base: [String]), base: String, version: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text("\(base): ").bold() + Text("“\(piece.base.joined(separator: " "))”"))
            if piece.words.isEmpty {
                Text("\(version) leaves these words out here.").foregroundStyle(.secondary)
            } else {
                (Text("\(version): ").bold() + Text("“\(piece.words.joined(separator: " "))”"))
            }
        }
        .font(.caption)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
        .padding(.leading, stacked ? 0 : 60)
        .accessibilityIdentifier("compare.callout")
    }

    // MARK: The words, coloured

    static let changed = Theme.adaptive("#315f94", "#8eb4de")
    static let changedWash = Theme.adaptive("#e1e9f3", "#232d3a")
    static let dot = Theme.adaptive("#b3261e", "#f2b8b5")

    /// A version's words: the same as the base's plain, its own coloured, a red dot (a link to open
    /// the base's words) where the base differs or has words it leaves out, the base's struck through
    /// in grey before them with Show base text, then the verse's % difference.
    private func attributed(_ result: TextComparison.Result, verse: Int, row: String) -> AttributedString {
        var out = AttributedString()
        func space() { if !out.characters.isEmpty { out += AttributedString(" ") } }
        var mark = 0
        for piece in result.pieces {
            switch piece {
            case .same(let words):
                space()
                out += AttributedString(words.joined(separator: " "))
            case .differs(let words, let base):
                guard showDifferences else {
                    if !words.isEmpty { space(); out += AttributedString(words.joined(separator: " ")) }
                    continue
                }
                if !base.isEmpty {
                    space()
                    var dot = AttributedString("•")
                    dot.foregroundColor = Self.dot
                    dot.link = Self.url(Mark(verse: verse, row: row, index: mark))
                    dot.font = .system(size: 13, weight: .black)
                    out += dot
                    mark += 1
                    if showsBase {
                        var struck = AttributedString(base.joined(separator: " "))
                        struck.strikethroughStyle = .single
                        struck.foregroundColor = Theme.faint
                        out += AttributedString(" ") + struck
                    }
                }
                if !words.isEmpty {
                    space()
                    var own = AttributedString(words.joined(separator: " "))
                    own.foregroundColor = Self.changed
                    own.backgroundColor = Self.changedWash
                    out += own
                }
            }
        }
        if showDifferences {
            var percent = AttributedString("  \(result.difference)%")
            percent.foregroundColor = result.difference == 0 ? Theme.faint : Theme.muted
            percent.font = .caption2.weight(.semibold)
            out += percent
        }
        return out
    }

    /// The row's hover help: what the base has at each difference (the Mac shows it on hover).
    private func help(_ result: TextComparison.Result, base: String) -> String {
        let places = result.pieces.compactMap { p -> String? in
            guard case .differs(let words, let b) = p, !b.isEmpty else { return nil }
            return "“\(b.joined(separator: " "))”" + (words.isEmpty ? " (left out)" : " for “\(words.joined(separator: " "))”")
        }
        guard !places.isEmpty else { return result.difference == 0 ? ": the same words as \(base)" : "" }
        return ": \(result.difference)% differs. \(base) has " + places.prefix(6).joined(separator: "; ") + (places.count > 6 ? "; …" : "")
    }

    static func url(_ mark: Mark) -> URL {
        var parts = URLComponents()
        parts.scheme = "wol-compare"
        parts.host = "mark"
        parts.queryItems = [URLQueryItem(name: "v", value: "\(mark.verse)"), URLQueryItem(name: "r", value: mark.row),
                            URLQueryItem(name: "i", value: "\(mark.index)")]
        return parts.url!
    }

    static func mark(from url: URL) -> Mark? {
        guard url.scheme == "wol-compare", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func item(_ n: String) -> String? { items.first { $0.name == n }?.value }
        guard let v = item("v").flatMap(Int.init), let r = item("r"), let i = item("i").flatMap(Int.init) else { return nil }
        return Mark(verse: v, row: r, index: i)
    }

    /// The `index`th place where the base's words differ (the dots, in order).
    static func markedPiece(_ result: TextComparison.Result, index: Int) -> (words: [String], base: [String])? {
        let marked = result.pieces.compactMap { p -> (words: [String], base: [String])? in
            guard case .differs(let words, let base) = p, !base.isEmpty else { return nil }
            return (words, base)
        }
        return marked.indices.contains(index) ? marked[index] : nil
    }

    // MARK: Reading the texts

    private func load() async {
        let key = key, place = place, baseID = baseID, options = options, versions = versions
        let library = model.openLibrary
        // NASB95 from this device's own library (on the main actor, which owns it; a chapter's read).
        let nasb = model.library.chapter(place.book, place.chapter)
        let nasbVerses = Dictionary(uniqueKeysWithValues: (nasb?.verses ?? []).filter { !$0.missing }.map { ($0.number, $0.text) })
        let last = min(place.end, place.start + 29)
        let found = await Task.detached(priority: .userInitiated) { () -> Loaded in
            let offered = library.readingChoices()
            var coverage: [String: String] = [:]
            for s in offered { if let c = library.coverage(s) { coverage[s.id] = c } }
            let ids = offered.map(\.id)
            let chosen = TextComparison.chosen(versions, offered: ids, base: baseID)
            var texts = chosen.compactMap { library.comparisonText(book: place.book, chapter: place.chapter, source: $0) }
            let baseText: [Int: String]
            let base: Base
            if baseID == AppModel.studyBible {
                baseText = nasbVerses
                base = Base(id: baseID, short: baseID)
            } else {
                let other = library.comparisonText(book: place.book, chapter: place.chapter, source: baseID)
                baseText = other?.verses ?? [:]
                base = Base(id: baseID, short: other?.short ?? baseID)
                // NASB95 is compared too, first, when another Bible is the base.
                texts.insert(TextComparison.Version(id: AppModel.studyBible, short: AppModel.studyBible, name: "\(StudyBible.id), your study text",
                                                    verses: nasbVerses), at: 0)
            }
            let made = TextComparison.blocks(first: place.start, last: last, base: baseText, versions: texts, options: options)
            return Loaded(key: key, base: base, offered: offered, coverage: coverage, blocks: made.blocks, absent: made.absent,
                          shown: last - place.start + 1)
        }.value
        guard !Task.isCancelled else { return }
        loaded = found
        opened = nil
    }

    private var showsBase: Bool {
        #if DEBUG
        if Self.debugShowBase { return true }
        #endif
        return showBase
    }

    #if DEBUG
    /// DebugScene's `compare=BSB+KJV` and `compare-base` for this run only (no setting is saved).
    static var debugVersions: String?
    static var debugShowBase = false
    #endif
}
