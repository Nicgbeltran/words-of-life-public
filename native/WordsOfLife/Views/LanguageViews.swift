import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Words and spans

/// An entry's spans as one Text: English in the notes' face, Hebrew in Times and Greek in Palatino
/// (which have their letters) and in the Greek and Hebrew's plum (ContentKind.original), Scripture
/// references and links to other entries as links, LSJ's citations folded under their dates (or in
/// full, smaller), BDB's pictures of other scripts inline.
extension LanguageText {
    @MainActor static func font(_ script: Script, size: CGFloat) -> Font {
        switch script {
        case .hebrew: .custom("Times New Roman", size: size * 1.22)
        case .greek: .custom("Palatino", size: size * 1.04)
        case .other: .study(size)
        }
    }

    @MainActor static func words(_ text: String, style: String, size: CGFloat, link: URL? = nil, muted: Bool = false) -> Text {
        var out = Text("")
        for (run, script) in runs(text) {
            var piece: Text
            if let link {
                var a = AttributedString(run)
                a.link = link
                // A reference blue and marked, previewed and followed as everywhere (PassageLinks.swift).
                if PassageLinks.target(of: link) != nil { a.foregroundColor = .passageLink }
                piece = Text(a).passageMark(link)
            } else {
                piece = Text(run)
            }
            switch style {
            // A left-to-right mark first, so a count after a Hebrew headword stays after it.
            case "sup": piece = Text("\u{200E}") + piece.font(.study(size * 0.66)).baselineOffset(size * 0.36)
            case "sub": piece = Text("\u{200E}") + piece.font(.study(size * 0.66)).baselineOffset(-size * 0.18)
            // Small capitals (LXX, A.D.): capitals a size down, a little apart.
            case "sc": piece = piece.font(font(script, size: size * 0.8)).tracking(size * 0.04)
            default:
                piece = piece.font(font(script, size: size))
                if style.contains("b") { piece = piece.bold() }
                if style.contains("i") && script == .other { piece = piece.italic() }
                // The original languages in their colour, unless a link's or muted.
                if script != .other && link == nil && !muted { piece = piece.foregroundColor(ContentKind.original.color) }
            }
            if muted { piece = piece.foregroundColor(Theme.muted) }
            out = out + piece
        }
        return out
    }

    /// Words with a work's own abbreviations in them (BDB's "Che", "ZMG"): a scholar's or a work's
    /// dotted under in the text's ink, a link that explains it (LexiconAbbreviations.swift).
    @MainActor static func abbreviated(_ text: String, style: String, size: CGFloat, muted: Bool,
                                       abbreviations: LanguageTools.Abbreviations?) -> Text {
        // A raised reference ("Nö" then "ZMG 1883" set small and high) keeps its look; the list under
        // the entry still names it.
        guard let abbreviations, style != "sup", style != "sub" else { return words(text, style: style, size: size, muted: muted) }
        let marked = abbreviations.matches(in: text).filter { $0.abbreviation.marked }
        guard !marked.isEmpty else { return words(text, style: style, size: size, muted: muted) }
        let ns = text as NSString
        var out = Text(""), at = 0
        for (range, a) in marked {
            if range.location > at {
                out = out + words(ns.substring(with: NSRange(location: at, length: range.location - at)), style: style, size: size, muted: muted)
            }
            var link = AttributedString(ns.substring(with: range))
            link.link = abbreviations.url(a)
            link.foregroundColor = muted ? Theme.muted : Theme.ink
            var piece = Text(link).font(font(.other, size: size)).underline(true, pattern: .dot, color: Theme.muted)
            if style.contains("b") { piece = piece.bold() }
            if style.contains("i") { piece = piece.italic() }
            out = out + piece
            at = NSMaxRange(range)
        }
        if at < ns.length { out = out + words(ns.substring(from: at), style: style, size: size, muted: muted) }
        return out
    }

    @MainActor static func text(_ spans: [LanguageTools.Span], size: CGFloat, source: String, citations: Bool,
                                picture: (String) -> Image?, bold: Bool = false, muted: Bool = false,
                                books: [(name: String, chapters: Int)] = [],
                                abbreviations: LanguageTools.Abbreviations? = nil) -> Text {
        var out = Text("")
        for span in spans {
            switch span {
            case .words(let t, let style):
                // References the data didn't mark ("cf. Gn 1:2") are links too (References.scan).
                let style = bold && style.isEmpty ? "b" : style
                let found = books.isEmpty ? [] : PassageLinks.found(in: t, books: books)
                let ns = t as NSString
                var at = 0
                for f in found {
                    if f.range.location > at {
                        out = out + abbreviated(ns.substring(with: NSRange(location: at, length: f.range.location - at)), style: style, size: size,
                                                muted: muted, abbreviations: abbreviations)
                    }
                    out = out + words(ns.substring(with: f.range), style: style, size: size, link: PassageLinks.url(f.passage, version: f.version), muted: muted)
                    at = NSMaxRange(f.range)
                }
                if at < ns.length {
                    out = out + abbreviated(at == 0 ? t : ns.substring(from: at), style: style, size: size, muted: muted, abbreviations: abbreviations)
                }
            case .ref(let label, let ref):
                out = out + words(label, style: bold ? "b" : "", size: size, link: VaultText.passageURL(ref.opening))
            case .link(let label, let key, let anchor, let headword):
                let target = key.map { url(entry: $0, anchor: anchor, source: source) } ?? headword.map { url(headword: $0, source: source) }
                out = out + words(label, style: bold ? "b" : "", size: size, link: target, muted: muted)
            case .citation(let label, let inner):
                if citations {
                    out = out + Text(" [").font(.study(size * 0.84)).foregroundColor(Theme.muted)
                        + text(inner, size: size * 0.84, source: source, citations: true, picture: picture, muted: true, books: books)
                        + Text("]").font(.study(size * 0.84)).foregroundColor(Theme.muted)
                } else {
                    out = out + words("[\(label)]", style: "", size: size * 0.8, link: citationsURL, muted: true)
                }
            case .picture(let name, let alt):
                if let image = picture(name) {
                    out = out + Text(image).accessibilityLabel("a word in \(alt)")
                } else {
                    out = out + words("⟨\(alt)⟩", style: "i", size: size, muted: true)
                }
            case .web(let label, let link):
                out = out + words(label, style: "", size: size, link: link)
            case .gloss(let label, let key, let style):
                // A starred word: in the text's own ink, dotted under, opening its glossary entry.
                var a = AttributedString(label)
                a.link = StyledText.glossURL(key)
                a.foregroundColor = Theme.ink
                var piece = Text(a).font(font(.other, size: size)).underline(true, pattern: .dot, color: Theme.muted)
                if style.contains("b") || bold { piece = piece.bold() }
                if style.contains("i") { piece = piece.italic() }
                out = out + piece
            }
        }
        return out
    }
}

/// A word study's language data, read once per entry: blocks, pictures.
final class LanguageMemo {
    private var blocks: [Int: [LanguageTools.Block]] = [:]
    private var pictures: [String: Image?] = [:]
    private var entries: [String: [LanguageTools.Entry]] = [:]

    func blocks(_ id: Int, library: OpenLibrary) -> [LanguageTools.Block] {
        if let found = blocks[id] { return found }
        let found = library.languageBlocks(id)
        blocks[id] = found
        return found
    }

    func entries(_ strong: String, lemma: String?, library: OpenLibrary) -> [LanguageTools.Entry] {
        let key = strong + "|" + (lemma ?? "")
        if let found = entries[key] { return found }
        let found = library.lexiconEntries(strong: strong, lemma: lemma)
        entries[key] = found
        return found
    }

    /// BDB's picture of a word in another script, sized to the words around it.
    func picture(_ name: String, source: String, size: CGFloat, library: OpenLibrary) -> Image? {
        let key = "\(source)|\(name)|\(Int(size))"
        if let found = pictures[key] { return found }
        var image: Image?
        if let data = library.languagePicture(source: source, name: name) {
            #if os(macOS)
            if let ns = NSImage(data: data), ns.size.height > 0 {
                let height = size * 1.15
                ns.size = CGSize(width: ns.size.width * height / ns.size.height, height: height)
                image = Image(nsImage: ns)
            }
            #else
            if let probe = UIImage(data: data), probe.size.height > 0, let ui = UIImage(data: data, scale: probe.size.height / (size * 1.15)) {
                image = Image(uiImage: ui)
            }
            #endif
        }
        pictures[key] = image
        return image
    }
}

// MARK: - Blocks

/// An entry's blocks: paragraphs indented by level (BDB's stems and senses, LSJ's divisions),
/// headings, lists, notes, tables (paradigms, the Greek grammar's word-by-word examples) and the
/// Hebrew and Aramaic grammars' examples, the original first and right to left.
struct LanguageBlocksView: View {
    @Environment(AppModel.self) private var model
    let blocks: [LanguageTools.Block]
    let source: String
    var size: CGFloat = 14
    var citations = false
    let memo: LanguageMemo
    /// The work's own abbreviations (BDB's), dotted under where a scholar's or a work's stands.
    var abbreviations: LanguageTools.Abbreviations? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
                    .padding(.leading, block.kind == "h" ? 0 : CGFloat(min(block.level, 6)) * 14)
                    .id(block.anchor ?? "")
            }
        }
        .textSelection(.enabled)
    }

    private func picture(_ name: String) -> Image? { memo.picture(name, source: source, size: size, library: model.openLibrary) }

    /// A block's words; its references previewed and followed as everywhere (PassageLinks.swift).
    private func line(_ spans: [LanguageTools.Span], size: CGFloat? = nil, bold: Bool = false, muted: Bool = false) -> some View {
        LanguageText.text(spans, size: size ?? self.size, source: source, citations: citations, picture: picture, bold: bold, muted: muted,
                          books: model.referenceBooks, abbreviations: abbreviations)
            .passageLinks()
    }

    @ViewBuilder private func blockView(_ block: LanguageTools.Block) -> some View {
        switch block.kind {
        case "hr":
            Rectangle().fill(Theme.rule).frame(height: 0.75).padding(.vertical, 2)
        case "h":
            line(block.spans, size: size * (block.level <= 1 ? 1.22 : block.level == 2 ? 1.08 : 1), bold: true)
                .padding(.top, block.level <= 1 ? 8 : 4)
        case "li":
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(block.marker.isEmpty ? "•" : block.marker).font(.study(size)).foregroundStyle(Theme.muted)
                line(block.spans).fixedSize(horizontal: false, vertical: true)
            }
        case "note":
            VStack(alignment: .leading, spacing: 3) {
                Text(block.note.isEmpty ? "Note" : block.note).font(Theme.small.weight(.semibold)).foregroundStyle(Theme.muted)
                line(block.spans).fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.sheet))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.5))
        case "tb":
            if block.example { example(block) } else { table(block) }
        default:
            line(block.spans).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The original (right to left when Hebrew or Aramaic), its transliteration, a word-for-word
    /// gloss and a translation, under the example's reference.
    private func example(_ block: LanguageTools.Block) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !block.caption.isEmpty { line(block.caption, size: size * 0.86, bold: true) }
            ForEach(Array(block.rows.enumerated()), id: \.offset) { n, row in
                let spans = row.flatMap(\.spans)
                let rtl = LanguageTools.plain(spans).unicodeScalars.contains { LanguageText.script($0) == .hebrew }
                if n == 0 && rtl {
                    line(spans, size: size * 1.12)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .environment(\.layoutDirection, .rightToLeft)
                } else {
                    line(spans, size: n == 1 ? size * 0.92 : size, muted: n == 1 || n == 2)
                        .italic(n == 1)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(ContentKind.original.wash))
    }

    /// A paradigm or word-by-word table; it scrolls sideways when wider than the room.
    private func table(_ block: LanguageTools.Block) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !block.caption.isEmpty { line(block.caption, size: size * 0.86, bold: true) }
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    ForEach(Array(block.rows.enumerated()), id: \.offset) { r, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                line(cell.spans, size: size * 0.93, bold: r < block.header)
                                    .fixedSize()
                                    .gridCellColumns(cell.columns)
                            }
                        }
                        if r + 1 == block.header { Divider() }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
    }
}

// MARK: - An entry, folded or whole

/// One entry: its first blocks (BDB's headword and its first stem; LSJ's first divisions), the
/// whole on request, LSJ's citations shown or folded, its credit and Quote. Links open the reader
/// (a passage) or another entry (`open`).
struct LanguageEntryCard: View {
    @Environment(AppModel.self) private var model
    let entry: LanguageTools.Entry
    let memo: LanguageMemo
    /// The study's word, for the Quote line ("on בָּרָא (H1254A)").
    var place: String = ""
    var folded = 6
    let leaving: () -> Void
    let open: (OpenLibrary.Page) -> Void
    @State private var whole = false
    @State private var citations = false
    /// A tapped abbreviation ("Che"), explained beside the entry.
    @State private var explained: LanguageTools.Abbreviation?

    var body: some View {
        let blocks = memo.blocks(entry.id, library: model.openLibrary)
        let shown = whole ? blocks : Array(blocks.prefix(folded))
        let abbreviations = model.openLibrary.languageAbbreviations(source: entry.source)
        let source = model.openLibrary.sources(kind: entry.isGrammar ? "grammar" : "lexicon").first { $0.id == entry.source }
        let hasCitations = blocks.contains { $0.spans.contains { if case .citation = $0 { true } else { false } } }
        VStack(alignment: .leading, spacing: 8) {
            if entry.language == "arc" {
                Text("ARAMAIC").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(ContentKind.original.color)
            }
            LanguageBlocksView(blocks: shown, source: entry.source, citations: citations, memo: memo, abbreviations: abbreviations)
                .popover(item: $explained) { AbbreviationCard(abbreviation: $0) }
            if let abbreviations {
                AbbreviationsUsed(used: abbreviations.used(in: LanguageTools.plainText(shown, citations: citations)))
            }
            HStack(spacing: 14) {
                if blocks.count > shown.count {
                    Button("Read the whole entry (\(blocks.count - shown.count) more)") { whole = true }
                } else if whole && blocks.count > folded {
                    Button("Show less") { whole = false }
                }
                if hasCitations {
                    Button(citations ? "Fold the citations" : "Show the citations") { citations.toggle() }
                        .help("LSJ’s sources for each sense, by date: authors, works and places, the New Testament’s as links")
                }
            }
            .font(Theme.small.weight(.medium)).buttonStyle(.borderless)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if let source { Attribution(LanguageTools.credit(source)) }
                Spacer(minLength: 0)
                QuoteButton(quotation: Quotation(words: LanguageTools.plainText(blocks, citations: citations), work: source?.name ?? entry.source,
                                                 place: place.isEmpty ? "on \(entry.title)" : place),
                            clippingSource: ClippingSource(kind: "language", resource: "library:" + entry.source, title: source?.name ?? entry.source, place: place.isEmpty ? entry.title : place, key: entry.key))
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if url == LanguageText.citationsURL {
                citations = true
                return .handled
            }
            if let a = abbreviations?.abbreviation(from: url) {
                explained = a
                return .handled
            }
            if let passage = VaultText.passage(from: url) {
                leaving()
                model.show(passage)
                return .handled
            }
            if let page = LanguageText.page(url, library: model.openLibrary) {
                open(page)
                return .handled
            }
            return .systemAction
        })
        .passageGo { leaving(); model.show($0.passage) }
    }
}

// MARK: - In the word study

/// The unabridged BDB (Hebrew and Aramaic words) or the full LSJ (Greek) in a word study, as cards
/// among What the sources say: the entry for the word folded to its first senses, then any other
/// entry its number brings (BDB's mapping to Strong's is many to many), each opening whole.
struct LexiconSections: View {
    @Environment(AppModel.self) private var model
    let strong: String
    let lemma: String?
    let hebrew: Bool
    let close: () -> Void
    let open: (OpenLibrary.Page) -> Void
    let memo: LanguageMemo

    var body: some View {
        let entries = memo.entries(strong, lemma: lemma, library: model.openLibrary)
        if let first = entries.first {
            VStack(alignment: .leading, spacing: 12) {
                WordSourceCard(kind: .original, tag: hebrew ? "BDB" : "LSJ",
                               title: hebrew ? "Brown–Driver–Briggs, unabridged" : "Liddell–Scott–Jones, full entry") {
                    LanguageEntryCard(entry: first, memo: memo, place: "on \(first.title) (\(strong))", folded: hebrew ? 3 : 4,
                                      leaving: close, open: open)
                }
                .id("lexicon")
                if entries.count > 1 {
                    WordSourceCard(kind: .original, tag: hebrew ? "BDB" : "LSJ",
                                   title: hebrew ? "Also in BDB under \(strong)" : "Also in LSJ under \(strong)") {
                        ForEach(entries.dropFirst()) { e in
                            Button { open(.language(e.id, anchor: nil)) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(e.title).font(LanguageText.font(hebrew ? .hebrew : .greek, size: 15))
                                            .foregroundStyle(ContentKind.original.color)
                                        Text(snippet(e)).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(2)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func snippet(_ e: LanguageTools.Entry) -> String {
        let words = LanguageTools.plainText(Array(memo.blocks(e.id, library: model.openLibrary).prefix(1)))
        let flat = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(flat.prefix(140)) + (flat.count > 140 ? "…" : "")
    }
}

/// A word's parsing with each term the grammars explain as a chip; a chip opens its article, in a
/// popover on the Mac and a sheet on the iPad and iPhone.
struct GrammarTermsRow: View {
    @Environment(AppModel.self) private var model
    let code: String
    let hebrew: Bool
    @State private var showing: GrammarShown?

    struct GrammarShown: Identifiable, Hashable {
        var entry: LanguageTools.Entry
        var term: String
        var id: Int { entry.id }
    }

    var body: some View {
        let parsing = Morphology.parsing(code, hebrew: hebrew).full
        let terms = model.openLibrary.grammarArticles(code).filter { $0.entry != nil }
        VStack(alignment: .leading, spacing: 5) {
            if !parsing.isEmpty { Text(parsing).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
            if !terms.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(terms, id: \.term) { t in
                        Button { showing = GrammarShown(entry: t.entry!, term: t.term.label) } label: {
                            Label(t.term.label, systemImage: "text.book.closed")
                        }
                        .buttonStyle(.pill(.original, compact: true))
                        .help("The \(grammarName(t.term.source)) on the \(t.term.label)")
                        .accessibilityLabel("Explain \(t.term.label)")
                    }
                }
                #if os(macOS)
                .popover(item: $showing, arrowEdge: .bottom) { shown in
                    GrammarStack(entry: shown.entry, close: { showing = nil })
                        .environment(model)
                        .frame(width: 520, height: 560)
                }
                #else
                .sheet(item: $showing) { shown in
                    GrammarStack(entry: shown.entry, close: { showing = nil })
                        .environment(model)
                }
                #endif
            }
        }
        .onAppear {
            #if DEBUG
            if let wanted = DebugScene.openGrammar, let t = terms.first(where: { $0.term.key == wanted }), let entry = t.entry {
                DebugScene.openGrammar = nil
                showing = GrammarShown(entry: entry, term: t.term.label)
            }
            #endif
        }
    }

    private func grammarName(_ source: String) -> String {
        ["uhg": "Hebrew grammar", "uag": "Aramaic grammar", "ugg": "Greek grammar"][source] ?? "grammar"
    }
}

/// A grammar article in its own navigation, for the popover and the sheet: links to other
/// articles go on within it, a passage opens the reader.
struct GrammarStack: View {
    @Environment(AppModel.self) private var model
    let entry: LanguageTools.Entry
    let close: () -> Void
    @State private var path: [OpenLibrary.Page] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                ScrollView {
                    LanguageEntryPage(id: entry.id, anchor: nil, close: close, scroll: { a in
                        DispatchQueue.main.async { withAnimation { proxy.scrollTo(a, anchor: .top) } }
                    }, open: { path.append($0) })
                    .padding(16)
                }
                .background(Theme.sheet)
            }
            // The page names the article itself; the bar keeps to a short title.
            .navigationTitle(entry.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
            .navigationDestination(for: OpenLibrary.Page.self) { page in
                LibraryPageView(page: page, close: close)
            }
        }
        .environment(\.libraryPushes, false) // Its own stack, even when shown over the Library tab.
    }
}

// MARK: - Pages

/// An entry of BDB or LSJ, or a grammar article, whole: its work, its parent article and the
/// articles before and after it (a grammar), its blocks, its credit. Under construction says so.
struct LanguageEntryPage: View {
    @Environment(AppModel.self) private var model
    let id: Int
    let anchor: String?
    let close: () -> Void
    var scroll: (String) -> Void = { _ in }
    /// Opens another entry; nil pushes it in this page's navigation.
    var open: ((OpenLibrary.Page) -> Void)?
    @State private var memo = LanguageMemo()
    @State private var citations = false
    /// A tapped abbreviation ("Che"), explained beside the entry.
    @State private var explained: LanguageTools.Abbreviation?
    @State private var next: OpenLibrary.Page?
    /// In a page's tab, an entry opened from here goes onto the tab's stack (Back on the Mac).
    @Environment(\.pagePush) private var pagePush

    var body: some View {
        if let entry = model.openLibrary.languageEntry(id) {
            let blocks = memo.blocks(entry.id, library: model.openLibrary)
            let source = model.openLibrary.sources(kind: entry.isGrammar ? "grammar" : "lexicon").first { $0.id == entry.source }
            let hasCitations = blocks.contains { $0.spans.contains { if case .citation = $0 { true } else { false } } }
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        KindIcon(kind: .original, size: 13)
                        Text((source?.name ?? entry.source).uppercased())
                            .font(.system(size: 10.5, weight: .semibold)).tracking(1.2)
                            .foregroundStyle(ContentKind.original.color)
                            .lineLimit(1)
                        if entry.unfinished {
                            Text("Under construction").font(.caption2.weight(.semibold)).foregroundStyle(ContentKind.today.color)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(ContentKind.today.wash))
                        }
                    }
                    Text(entry.title)
                        .font(entry.isGrammar ? Theme.display(28) : LanguageText.font(entry.isHebrew ? .hebrew : .greek, size: 28))
                        .foregroundStyle(entry.isGrammar ? Theme.ink : ContentKind.original.color)
                        .textSelection(.enabled)
                    if entry.isGrammar, let parent = entry.parent, let up = model.openLibrary.languageEntry(source: entry.source, key: parent) {
                        Button("Part of: \(up.title)") { go(.language(up.id, anchor: nil)) }.font(Theme.small.weight(.medium)).buttonStyle(.borderless)
                    }
                }
                if entry.unfinished {
                    Text("The Greek grammar is still being written; this page is marked unfinished by its editors.")
                        .font(Theme.small).foregroundStyle(Theme.muted)
                }
                if hasCitations {
                    Button(citations ? "Fold the citations" : "Show the citations") { citations.toggle() }
                        .font(Theme.small.weight(.medium)).buttonStyle(.borderless)
                }
                let abbreviations = model.openLibrary.languageAbbreviations(source: entry.source)
                LanguageBlocksView(blocks: blocks, source: entry.source, size: 15, citations: citations, memo: memo, abbreviations: abbreviations)
                    .popover(item: $explained) { AbbreviationCard(abbreviation: $0) }
                if let abbreviations {
                    AbbreviationsUsed(used: abbreviations.used(in: LanguageTools.plainText(blocks, citations: citations)))
                }
                if entry.isGrammar {
                    let around = model.openLibrary.grammarNeighbours(entry)
                    Rectangle().fill(Theme.rule).frame(height: 0.75)
                    HStack(alignment: .firstTextBaseline) {
                        if let p = around.previous { Button("‹ \(p.title)") { go(.language(p.id, anchor: nil)) } }
                        Spacer()
                        if let n = around.next { Button("\(n.title) ›") { go(.language(n.id, anchor: nil)) } }
                    }
                    .font(Theme.small.weight(.medium)).buttonStyle(.borderless)
                    Button("All the articles") { go(.grammar(entry.source)) }.buttonStyle(.pill(.original, compact: true))
                }
                if let source { Attribution(LanguageTools.credit(source)) }
            }
            .environment(\.openURL, OpenURLAction { url in
                if url == LanguageText.citationsURL {
                    citations = true
                    return .handled
                }
                if let a = model.openLibrary.languageAbbreviations(source: entry.source)?.abbreviation(from: url) {
                    explained = a
                    return .handled
                }
                if let passage = VaultText.passage(from: url) {
                    close()
                    model.show(passage)
                    return .handled
                }
                if let page = LanguageText.page(url, library: model.openLibrary) {
                    if case .language(let target, let a) = page, target == id, let a {
                        scroll(a)
                    } else {
                        go(page)
                    }
                    return .handled
                }
                return .systemAction
            })
            .passageGo { close(); model.show($0.passage) }
            .navigationDestination(item: $next) { page in LibraryPageView(page: page, close: close) }
            .onAppear { if let anchor { scroll(anchor) } }
        } else {
            Text("That entry isn’t in the library.").foregroundStyle(Theme.muted)
        }
    }

    private func go(_ page: OpenLibrary.Page) {
        if let open { open(page) } else if let pagePush { pagePush.page(page) } else { next = page }
    }
}

/// A grammar's articles in its own order, each under the one it belongs to.
struct GrammarContentsPage: View {
    @Environment(AppModel.self) private var model
    let source: String

    var body: some View {
        let rows = model.openLibrary.grammarContents(source)
        let work = model.openLibrary.sources(kind: "grammar").first { $0.id == source }
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: work?.name ?? "Grammar", subtitle: "\(rows.count) articles, in the grammar’s own order")
            ForEach(rows) { e in
                PushLink(value: OpenLibrary.Page.language(e.id, anchor: nil)) {
                    HStack(spacing: 6) {
                        Text(e.title).font(e.parent == nil ? Theme.cardTitle : .callout).foregroundStyle(Theme.ink)
                        if e.unfinished { Text("under construction").font(.caption2).foregroundStyle(ContentKind.today.color) }
                        Spacer()
                    }
                    .padding(.leading, e.parent == nil ? 0 : 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let work { Attribution(LanguageTools.credit(work)) }
        }
    }
}

/// The grammars to read through, for the Library page.
struct GrammarList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let grammars = model.openLibrary.sources(kind: "grammar")
        if !grammars.isEmpty {
            PageSection(title: "Hebrew, Aramaic and Greek grammars", count: grammars.count) {
                Text("Reference grammars arranged by the terms a word’s parsing names; in a word study, tap a term (Qal, perfect, aorist…) for its article.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
                ForEach(grammars) { g in
                    PushLink(value: OpenLibrary.Page.grammar(g.id)) {
                        HStack {
                            KindIcon(kind: .original, size: 12)
                            Text(g.name).font(Theme.cardTitle).foregroundStyle(Theme.ink)
                            Spacer()
                            CountBadge(count: g.rows)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - A work's abbreviations

/// The abbreviations an entry uses, under it, as the Enhanced BDB footnotes each page's:
/// "Che T. K. Cheyne  ·  ZMG Z. d. deutsch. Morgenländ. Gesellschaft".
struct AbbreviationsUsed: View {
    let used: [LanguageTools.Abbreviation]

    var body: some View {
        if !used.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("Abbreviations").font(Theme.small.weight(.semibold)).foregroundStyle(Theme.muted)
                used.enumerated().reduce(Text("")) { text, item in
                    text + (item.offset > 0 ? Text("  ·  ").foregroundColor(Theme.muted) : Text(""))
                        + Text(item.element.abbr).bold().foregroundColor(Theme.ink)
                        + Text(" " + item.element.meaning).foregroundColor(Theme.muted)
                }
                .font(Theme.small)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lexicon.abbreviations")
        }
    }
}

/// One abbreviation, tapped in the text: what it stands for.
struct AbbreviationCard: View {
    let abbreviation: LanguageTools.Abbreviation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(abbreviation.abbr).font(.study(17).weight(.semibold)).foregroundStyle(Theme.ink)
            Text(abbreviation.meaning).font(.study(14)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text("From BDB’s list of abbreviations").font(Theme.small).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .presentationCompactAdaptation(.popover)
        .accessibilityIdentifier("lexicon.abbreviation")
    }
}
