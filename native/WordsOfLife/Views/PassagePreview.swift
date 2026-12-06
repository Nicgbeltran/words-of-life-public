import SwiftUI

/// A reference's preview (docs/lanes/passage-links.md), where Logos's mobile popups fall short:
/// its verses with one on either side, scrolling, in the version the text names when the library
/// has it (else the preview Bible chosen here, NASB95 at first); references inside it are links
/// too; Open keeps Back. Then New window, Copy, Add to note and Add reference only, as the peek's.
/// A verse the Bible hasn't is said to be missing, never filled from another.
struct PassagePreview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @AppStorage(PreviewBible.key, store: AppModel.viewDefaults) private var chosen = PreviewBible.study
    let target: PassageLinks.Target
    let controls: PassagePreviewControls
    /// A cross reference's preview (decision 106; the author, 2026-10-17: "a small pop-up comes up
    /// with that verse and a section, the way Logos does it"): the verse inside its NASB section,
    /// the section's heading named, the verse washed and scrolled to, and the colours to highlight it.
    var section = false
    /// In a passage tab (lane Cross-reference tabs): the tab's size, not a popover's, and the
    /// reference's whole chapter (its section still named), scrolled to it.
    var inTab = false
    /// Where a reference inside it goes; nil: there, in the Bible (a popup closes first).
    var follow: ((PassageLinks.Target) -> Void)? = nil
    /// A passage tab read on (lane TABS, W1-71): its ‹ › turn its chapter, and its Bible menu sets
    /// the tab's own Bible (kept in its link), never the previews' choice.
    var turn: ((Int) -> Void)? = nil
    var setBible: ((String) -> Void)? = nil

    struct Line: Equatable {
        var chapter: Int
        var verse: Int
        var text: String?
        var inside: Bool
    }
    struct Loaded: Equatable {
        var bible: String
        var short: String
        var lines: [Line]
        var passage: Daily.Passage
        var quote: Bool
        var choices: [Choice]
        /// The version the text names isn't in the library: the preview says which it shows instead.
        var named: String?
        /// In section mode: the section's heading ("Believers Are Dead to Sin, Alive to God") and the
        /// verses shown ("Romans 6:1–14"), and the colour the passage is highlighted in, if it is.
        var heading: String? = nil
        var span: String? = nil
        var mark: String? = nil
    }
    struct Choice: Equatable, Hashable { var id: String; var short: String }

    @State private var loaded: Loaded?
    /// The Bible picked from the menu in this preview (and kept as the choice for the next ones).
    @State private var picked: String?

    /// RefTagger's popups are 400 points wide; narrower where there isn't room: on the iPhone the
    /// screen less 40 points, so the head, Open and Copy stay on it (lane reader-phone, W1-80: Gen
    /// 50:20's ran off a 402-point screen).
    #if os(iOS)
    @MainActor static var width: CGFloat { Device.isPhone ? min(400, UIScreen.main.bounds.width - 40) : 400 }
    #else
    static let width: CGFloat = 400
    #endif

    /// The verses' height at 16 points (about 50 letters in 372 points of line, 23 points a line),
    /// at least 60, at most 300; on the iPhone at most 160 in its narrower line, so the whole
    /// preview, its head and Open and Copy with it, fits the room above or below the reference
    /// (W1-80: at 300 the popover ran past both and showed only the middle of its verses).
    @MainActor static func height(_ lines: [Line]) -> CGFloat {
        let letters = lines.reduce(0) { $0 + ($1.text?.count ?? 28) + 4 }
        let chapters = Set(lines.map(\.chapter)).count - 1
        let perLine = max(30, (width - 28) / 7.44)
        return min(Device.isPhone ? 160 : 300, max(60, (Double(letters) / perLine).rounded(.up) * 23 + Double(chapters) * 40 + 8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading
            if let loaded, section, loaded.span != nil {
                sectionLine(loaded)
            }
            if let loaded {
                ScrollViewReader { proxy in
                    ScrollView {
                        // In section mode the verses before the passage are a paragraph of their own,
                        // so the passage can be scrolled to (a verse of context still shows above it).
                        let split = section ? Self.split(loaded.lines) : (before: [], from: loaded.lines)
                        VStack(alignment: .leading, spacing: 0) {
                            if !split.before.isEmpty { verses(loaded, lines: split.before) }
                            verses(loaded, lines: split.from).id(Self.passageID)
                        }
                        .font(.reading(inTab ? 17 : 16)).lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onAppear { if section { proxy.scrollTo(Self.passageID, anchor: .top) } }
                    .onChange(of: loaded.lines) { if section { proxy.scrollTo(Self.passageID, anchor: .top) } }
                }
                // As tall as the verses come to at the preview's width, up to 300 (then it scrolls):
                // reckoned from their letters, so nothing measured decides it (docs/ipad-reliability.md).
                // A popover sizes a scroll view small otherwise (the Mac's showed one line, 2026-10-16).
                // In a tab, the tab's height.
                .frame(height: inTab ? nil : Self.height(loaded.lines))
                .frame(maxHeight: inTab ? .infinity : nil)
                .environment(\.openURL, OpenURLAction { url in
                    // A reference inside the preview goes there (no preview over a preview); inside a
                    // tab, beside it.
                    guard let inner = PassageLinks.target(of: url) else { return .systemAction }
                    if let follow { follow(inner); return .handled }
                    controls.close()
                    model.goToPassage(inner.passage)
                    return .handled
                })
                if let named = loaded.named {
                    Text("\(named) isn’t in your library: this is \(loaded.short).")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                // A chapter turned to in a tab has nothing selected to colour (the integrator, lane TABS).
                if section, !inTab || target.passage.verse != nil, model.passageAnchor(loaded.passage) != nil {
                    highlightRow(loaded)
                }
                // One row; else Open, Show in a Tab and New window on one and the rest under them; else one a line.
                ViewThatFits(in: .horizontal) {
                    AnyView(HStack(spacing: 8) { going(loaded); keeping(loaded) })
                    AnyView(VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) { going(loaded) }
                        HStack(spacing: 8) { keeping(loaded) }
                    })
                    AnyView(VStack(alignment: .leading, spacing: 6) { going(loaded); keeping(loaded) })
                }
                .controlSize(.small)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)  // near its size: the popover grows less once the verses are in
            }
        }
        .padding(inTab ? 18 : 14)
        .frame(minWidth: 260, idealWidth: Self.width, maxWidth: inTab ? .infinity : Self.width,
               maxHeight: inTab ? .infinity : nil, alignment: inTab ? .topLeading : .leading)
        // Solid paper, as the passage picker's (decision 37): iOS 26's glass let the page show through.
        .background(Theme.page)
        .presentationBackground(Theme.page)
        .presentationCompactAdaptation(.popover)
        .onHover { controls.hover($0) }
        .task(id: "\(target.id)|\(chosen)|\(picked ?? "")") { load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("passage.preview")
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // The heading goes there too, as the reference itself would.
            Button(action: controls.open) {
                Text(PassageLinks.label(target)).font(.headline).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            .help("Go to \(PassageLinks.label(target)) (Back returns)")
            if let turn {
                Button { turn(-1) } label: { Image(systemName: "chevron.left").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.borderless)
                    .help("The chapter before, in this tab")
                    .accessibilityLabel("Previous chapter in this tab")
                    .accessibilityIdentifier("passage.tab.previous")
                Button { turn(1) } label: { Image(systemName: "chevron.right").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.borderless)
                    .help("The next chapter, in this tab")
                    .accessibilityLabel("Next chapter in this tab")
                    .accessibilityIdentifier("passage.tab.next")
            }
            Spacer(minLength: 6)
            if let loaded { bibleMenu(loaded) }
        }
    }

    private func bibleMenu(_ loaded: Loaded) -> some View {
        Menu {
            Picker("Preview Bible", selection: Binding(get: { loaded.bible }, set: { b in
                if let setBible { setBible(b) } else { picked = b; chosen = b }
            })) {
                Text(PreviewBible.study).tag(PreviewBible.study)
                ForEach(loaded.choices, id: \.self) { choice in Text(choice.short).tag(choice.id) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 2) {
                Text(loaded.short)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Preview Bible, \(loaded.short)")
        .help(setBible == nil ? "The Bible previews show (this device)" : "This tab’s Bible")
    }

    /// The section the passage sits in: its heading and the verses shown.
    private func sectionLine(_ loaded: Loaded) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let heading = loaded.heading {
                Text(heading).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
            }
            if let span = loaded.span {
                Text(span).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("passage.preview.section")
    }

    /// The usual five colours for the passage's whole verses (its colour ringed), and Remove.
    private func highlightRow(_ loaded: Loaded) -> some View {
        HStack(spacing: 8) {
            Text("Highlight").font(.caption).foregroundStyle(.secondary)
            ForEach(Self.colors, id: \.self) { color in
                let current = loaded.mark == color
                Button {
                    model.highlightPassage(loaded.passage, color: color)
                    load()
                } label: {
                    Circle().fill(Color(hex: ChapterLayout.highlightColors[color]?.light ?? "#f5e8aa")).frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Theme.rule))
                        .overlay(Circle().stroke(Theme.accent, lineWidth: current ? 2 : 0).padding(-3))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Highlight \(loaded.passage.label) \(color)" + (current ? ", its colour now" : ""))
                .accessibilityIdentifier("passage.preview.highlight.\(color)")
            }
            if loaded.mark != nil {
                Button("Remove") {
                    model.removePassageHighlight(loaded.passage)
                    load()
                }
                .font(.caption)
                .accessibilityIdentifier("passage.preview.highlight.remove")
            }
        }
        .help("Highlight \(loaded.passage.label) in your \(StudyBible.id), as a selection's colours do")
    }

    /// The selection bar's five usual colours.
    static let colors = ["gold", "green", "blue", "rose", "purple"]
    /// The passage's paragraph, scrolled to in section mode.
    static let passageID = "passage.preview.passage"

    /// Section mode's verses in two paragraphs (CrossReferencePreview.split), so the passage's can be
    /// scrolled to with a verse of context above it.
    static func split(_ lines: [Line]) -> (before: [Line], from: [Line]) {
        let cut = CrossReferencePreview.split(lines.map(\.inside))
        return (Array(lines[..<cut]), Array(lines[cut...]))
    }

    /// Where the passage goes: there (Open), a cross reference's tab beside the Bible (Show in a Tab,
    /// lane xref-popup), a window of its own.
    @ViewBuilder private func going(_ loaded: Loaded) -> some View {
        Button(action: controls.open) { Label("Open", systemImage: "arrow.right.circle") }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("passage.preview.open")
        if let tab = controls.tab {
            // Off, saying why, where its tab would have no place to show (as the word card's).
            let refused = model.passageTabRefusal(target)
            Button(action: tab) { Label("Show in a Tab", systemImage: "sidebar.right") }
                .buttonStyle(.bordered)
                .disabled(refused != nil)
                .help(refused ?? "This passage as a tab beside the Bible, to read on while you study (never over a sermon page)")
                .accessibilityIdentifier("passage.preview.tab")
        }
        if let newWindow = controls.newWindow {
            Button(action: newWindow) { Label("New window", systemImage: "macwindow.badge.plus") }
                .help("Open this passage in a window of its own")
        }
    }

    /// What's kept of it: Copy, Add to note, Add reference only.
    @ViewBuilder private func keeping(_ loaded: Loaded) -> some View {
        Button { model.copyPassage(loaded.passage); controls.close() } label: { Label("Copy", systemImage: "doc.on.doc") }
            .disabled(!loaded.quote)
            .help("The verses with their reference")
        if model.editing != nil {
            Button { model.addPassageToNote(loaded.passage); controls.close() } label: { Label("Add to note", systemImage: "text.badge.plus") }
                .disabled(!loaded.quote)
        }
        AddReferenceOnlyButton(passage: loaded.passage) { controls.close() }
    }

    /// The verses, numbered, with the verse before and after in grey; references in them are links.
    /// In section mode the passage's verses are washed: in their highlight's colour where they have
    /// one, else a pale wash of the link's blue (never a highlight colour they haven't).
    private func verses(_ loaded: Loaded, lines: [Line]) -> Text {
        let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
        var pieces: [Text] = []
        var chapter = loaded.lines.first?.chapter
        let wash: Color? = loaded.mark.flatMap { ChapterLayout.highlightColors[$0] }.map { Color(hex: scheme == .dark ? $0.dark : $0.light) }
            ?? Color.passageLink.opacity(scheme == .dark ? 0.28 : 0.13)
        for line in lines {
            if line.chapter != chapter {
                chapter = line.chapter
                pieces.append(Text("\n\(line.chapter == target.passage.chapter ? "" : "\(target.passage.book) \(line.chapter)")\n").font(.caption.bold()))
            }
            let number = Text("\(line.verse) ").font(.caption).baselineOffset(5).foregroundStyle(Theme.accent)
            guard let words = line.text else {
                if line.inside {
                    pieces.append(number + Text("[\(loaded.bible == PreviewBible.study ? "missing in the source" : "not in \(loaded.short)")] ")
                        .foregroundStyle(.secondary))
                }
                continue
            }
            var linked = PassageLinks.attributed(words, books: books, options: [.versions])
            linked.foregroundColor = line.inside ? .primary : .secondary
            // A chapter turned to in a tab is read, not pointed at: no wash (lane TABS).
            if section, line.inside, !inTab || target.passage.verse != nil, let wash { linked.backgroundColor = wash }
            pieces.append(number + Text(linked) + Text(" "))
        }
        // Joined two by two (a whole chapter is many pieces; PassageText.text's reason).
        var texts = pieces
        while texts.count > 1 {
            var joined: [Text] = []
            var i = 0
            while i < texts.count {
                joined.append(i + 1 < texts.count ? texts[i] + texts[i + 1] : texts[i])
                i += 2
            }
            texts = joined
        }
        return texts.first ?? Text("")
    }

    /// The verses read once per passage and Bible (never in the body: the library is SQLite).
    private func load() {
        let p = target.passage
        let choices = model.openLibrary.readingChoices().map { Choice(id: $0.id, short: $0.short.isEmpty ? $0.id : $0.short) }
        var held: [String: String] = [:]
        for c in choices { held[c.id.uppercased()] = c.id; held[c.short.uppercased()] = c.id }
        // One picked from the menu here wins over the version the text names.
        let bible = picked.flatMap { held[$0.uppercased()] ?? ($0 == PreviewBible.study ? $0 : nil) }
            ?? PreviewBible.choose(version: target.version, chosen: chosen, held: held)
        let short = bible == PreviewBible.study ? PreviewBible.study : choices.first { $0.id == bible }?.short ?? bible
        // The chapters and verses to show: the passage and a verse either side (a chapter alone,
        // or a passage into the next chapter, in full, at most 60 verses).
        func last(_ chapter: Int) -> Int { model.library.chapter(p.book, chapter)?.verses.last?.number ?? 0 }
        var wanted: [(chapter: Int, from: Int, to: Int, inside: ClosedRange<Int>)] = []
        var sectionHeading: String?, sectionSpan: String?
        let firstLast = last(p.chapter)
        if let endChapter = p.endChapter {
            let start = p.verse ?? 1
            wanted.append((p.chapter, max(1, start - 1), firstLast, start...max(start, firstLast)))
            for c in (p.chapter + 1)...min(endChapter, p.chapter + 2) {
                let end = c == endChapter ? (p.endVerse ?? last(c)) : last(c)
                wanted.append((c, 1, min(last(c), end + 1), 1...max(1, end)))
            }
        } else if let verse = p.verse, section {
            // The verse inside its NASB section (its headings come from the translators' notes).
            let end = p.endVerse ?? verse
            let headings = model.library.chapter(p.book, p.chapter).flatMap {
                model.reference.nasb(book: p.book, chapter: p.chapter, hash: $0.sha256)?.headings
            } ?? []
            let found = CrossReferencePreview.section(of: verse...max(verse, end), headings: headings, last: firstLast)
            sectionHeading = found.heading
            sectionSpan = "\(p.book == "Psalms" ? "Psalm" : p.book) \(p.chapter):\(found.from)" + (found.to != found.from ? "–\(found.to)" : "")
            // A tab has room for the whole chapter around it.
            wanted.append((p.chapter, inTab ? 1 : found.from, inTab ? firstLast : found.to, verse...max(verse, end)))
        } else if let verse = p.verse {
            let end = p.endVerse ?? verse
            wanted.append((p.chapter, max(1, verse - 1), min(max(firstLast, end), end + 1), verse...end))
        } else {
            wanted.append((p.chapter, 1, firstLast, 1...max(1, firstLast)))
        }
        var lines: [Line] = []
        for w in wanted where w.to >= w.from {
            let texts: [Int: String]
            if bible == PreviewBible.study {
                texts = Dictionary(model.library.verses(p.book, w.chapter, w.from, w.to, 200).map { ($0.verse, $0.text) }, uniquingKeysWith: { a, _ in a })
            } else {
                texts = model.openLibrary.bibleChapter(book: p.book, chapter: w.chapter, source: bible)?.verses ?? [:]
            }
            for n in w.from...w.to where lines.count < (inTab ? 200 : 62) {
                let inside = w.inside.contains(n)
                // Context verses only where the Bible has them; a missing verse inside is said so.
                if !inside, texts[n] == nil { continue }
                lines.append(Line(chapter: w.chapter, verse: n, text: texts[n], inside: inside))
            }
        }
        let passage = PassageLinks.verses(p) { _, chapter in chapter == p.chapter ? firstLast : nil }
        // A version named that the library hasn't: said, with what's shown instead.
        let named = target.version.map { $0.uppercased() }.flatMap { v in
            ["NASB95", "NASB", "NASB1995"].contains(v) || held[v] != nil ? nil : v
        }
        loaded = Loaded(bible: bible, short: short, lines: lines, passage: passage,
                        quote: model.passageQuote(passage) != nil, choices: choices, named: named,
                        heading: sectionHeading, span: sectionSpan, mark: section ? model.passageHighlight(passage) : nil)
        model.walkthroughSawPeek()
    }
}

/// Every window's references act alike: the root gives them where to go (this window's reader),
/// a new window, and the preview. Links not in a `PassageText` (a peek's own words, a page's
/// links) still reach a `wol-passage:` handler: this one, when nothing nearer took them.
struct PassageLinkRoot: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var multipleWindows

    func body(content: Content) -> some View {
        let model = model, openWindow = openWindow
        content
            .environment(\.passageLinks, PassageLinkActions(
                go: { model.goToPassage($0.passage) },
                newWindow: multipleWindows ? { target in
                    let p = PassageLinks.windowPlace(target.passage)
                    openWindow(value: WindowPlace(book: p.book, chapter: p.chapter, verse: p.verse, endVerse: p.endVerse))
                } : nil,
                preview: { target, controls in AnyView(PassagePreview(target: target, controls: controls).environment(model)) }))
            .environment(\.openURL, OpenURLAction { url in
                guard let target = PassageLinks.target(of: url) else { return .systemAction }
                model.goToPassage(target.passage)
                return .handled
            })
    }
}
