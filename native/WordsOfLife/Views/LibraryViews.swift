import SwiftUI

/// The open library in the native app (OpenLibrary.swift), shown where the web app shows it
/// (src/Library.tsx): what each work says on the selected verses, in the study column's
/// Commentary and Context tabs; topics, dictionary articles, confessions and introductions in a
/// sheet (the web app's drawer); the day's devotional on Today; the UBS meanings in a word study.
/// The selected verses are a VersePlace (Model/StudyColumn.swift).

/// The open library on the selected verses, in the study column's Context tab (docs/redesign.md ›
/// The study column): each kind of work a titled group that folds, with how many there are, the
/// open groups kept on this device. The commentaries have a tab of their own (CommentaryInFull).
/// A group shows when the library holds that kind of work. Before the redesign these were tabs of
/// chips under the chapter's notes (the web app's VerseStudy): the same pages, re-homed.
struct LibrarySections: View {
    @Environment(AppModel.self) private var model
    /// A library page asked for from elsewhere: the Everything group's commentary or writer, or
    /// DebugScene's `tab=`. It's taken (that tab or group opened) and cleared, so asking again works.
    @AppStorage("nativeStudyTab") private var asked = ""
    @AppStorage(ContextGroups.openKey) private var openGroups = ContextGroups.openAtFirst
    let place: VersePlace
    /// The groups' counts, as a worker read them (nil until it has, or for other verses).
    @State private var counted: Counted?

    enum Tab: String, CaseIterable, Identifiable {
        case everything, compare, commentary, sermons, books, fathers, topics, dictionary, confessions, parallels
        var id: String { rawValue }
        var label: String {
            ["everything": "Everything", "compare": "Translations", "commentary": "Commentary", "sermons": "Sermons", "books": "Books", "fathers": "Fathers", "topics": "Topics",
             "dictionary": "Dictionary", "confessions": "Confessions", "parallels": "Parallels"][rawValue]!
        }
        var icon: String {
            ["everything": "square.stack.3d.up", "compare": "rectangle.split.2x1", "commentary": "text.book.closed", "sermons": "megaphone", "books": "book.closed", "fathers": "building.columns",
             "topics": "tag", "dictionary": "character.book.closed", "confessions": "scroll", "parallels": "arrow.left.arrow.right"][rawValue]!
        }
        /// The kind of source in the library's table that this tab reads.
        var kind: String { self == .compare ? "translation" : self == .confessions ? "creeds" : rawValue }
        func count(_ c: OpenLibrary.Counts) -> Int? {
            switch self {
            case .everything, .compare, .sermons, .books: nil
            case .commentary: c.commentary
            case .fathers: c.fathers
            case .topics: c.topics
            case .dictionary: c.dictionary
            case .confessions: c.confessions
            case .parallels: c.parallels
            }
        }
        /// Its group's id in the Context tab.
        var group: String { "library-" + rawValue }
    }

    var body: some View {
        if model.openLibrary.isAvailable {
            let tabs = Tab.allCases.filter { held($0) }
            // The groups' counts, read on a worker once per verses (lane speed-audit, fix 4: eight
            // queries ran in the body at every redraw); none shows until they're read.
            let counts = counted?.place == place ? counted : nil
            Group {
                ForEach(tabs) { t in
                    ContextGroup(id: t.group, title: t.label, symbol: t.icon, count: count(t, counts), kind: t == .sermons ? .sermon : .book) {
                        page(t)
                    }
                }
            }
            // A page left asked for by an earlier version (its last tab), or by DebugScene's `tab=`:
            // a group opens, but the Commentary tab isn't jumped to from here.
            .onAppear { if asked == Tab.commentary.rawValue { asked = "" } else { take(asked) } }
            .onChange(of: asked) { _, page in take(page) }
            .task(id: place) {
                let (library, sermons, place, folder) = (model.openLibrary, model.sermons, place, ReferenceData.folder)
                let read = await LatestSearch.onWorker { Counted.read(place, library: library, sermons: sermons, folder: folder) }
                guard !Task.isCancelled else { return }
                counted = read
            }
        }
    }

    /// The counts on the verses, read on a worker: the library's, Spurgeon's sermons, the classic
    /// books and the fathers' sections (the books get a reader of their own: the main actor's
    /// keeps a cache; the sermons' and the library's keep none).
    struct Counted {
        var place: VersePlace
        var counts: OpenLibrary.Counts?
        var sermons: Int
        var books: Int
        var fathersBooks: Int

        static func read(_ place: VersePlace, library: OpenLibrary, sermons: Sermons, folder: URL) -> Counted {
            let books = Books(folder: folder)
            return Counted(place: place,
                           counts: library.counts(book: place.book, chapter: place.chapter, start: place.start, end: place.end),
                           sermons: sermons.count(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
                               + sermons.index.count(book: place.book, chapter: place.chapter, start: place.start, end: place.end),
                           books: books.count(book: place.book, chapter: place.chapter, start: place.start, end: place.end),
                           fathersBooks: books.fathersCount(book: place.book, chapter: place.chapter, start: place.start, end: place.end))
        }
    }

    /// Whether the library (or the sermons' and books' own files) holds that kind of work.
    private func held(_ t: Tab) -> Bool {
        switch t {
        case .commentary: return false
        case .everything: return true
        case .sermons: return model.sermons.isAvailable || model.sermons.index.isAvailable
        case .books: return model.classicBooks.isAvailable
        default: return model.openLibrary.kinds.contains(t.kind)
        }
    }

    private func count(_ t: Tab, _ counted: Counted?) -> Int? {
        guard let counted else { return nil }
        switch t {
        // Spurgeon's sermons on the verses (his expositions count among the commentaries).
        case .sermons: return counted.sermons
        case .books: return counted.books
        // The fathers' comments on the verses, and the sections of their works citing them.
        case .fathers: return counted.counts.map { $0.fathers + counted.fathersBooks }
        default: return counted.counts.flatMap { t.count($0) }
        }
    }

    @ViewBuilder private func page(_ t: Tab) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch t {
            case .everything: EverythingTab(place: place)
            case .commentary: CommentaryTab(place: place)
            case .sermons: SermonsTab(place: place)
            case .books: BooksTab(place: place)
            case .compare: TranslationsTab(place: place).onAppear { FeatureUse.count(.compareTranslations) }
            case .fathers: FathersTab(place: place)
            case .topics: TopicsTab(place: place)
            case .dictionary: DictionaryTab(place: place)
            case .confessions: ConfessionsTab(place: place)
            case .parallels: ParallelsTab(place: place)
            }
        }
    }

    /// A commentary asked for opens the Commentary tab (its work already chosen); a writer opens
    /// the Fathers group and goes to it.
    private func take(_ page: String) {
        guard let t = Tab(rawValue: page) else { return }
        if t == .commentary {
            model.studyColumn.tab = .commentary
        } else if t != .everything {
            openGroups = ContextGroups.opening(t.group, in: openGroups)
            model.studyColumn.tab = .context
            model.studyColumn.scrollTarget = t.group
        }
        asked = ""
    }
}

/// A rounded chip (a commentary, a writer, a place), as the board draws them: an outlined capsule
/// on the card colour, the chosen one filled with its kind's wash and written in its colour
/// (Barnes in copper among the commentaries).
struct Chip: View {
    var text: String
    var icon: String?
    var count: Int?
    var active = false
    var faint = false
    /// The kind a chosen chip is coloured by; the accent when nil.
    var kind: ContentKind?

    var body: some View {
        let tint = kind?.color ?? Theme.accent
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.caption2) }
            Text(text)
            if let count { Text("\(count)").foregroundStyle(active ? tint : Theme.muted) }
        }
        .font(.caption.weight(active ? .semibold : .regular))
        .foregroundStyle(active ? tint : Theme.ink)
        .lineLimit(1)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(active ? (kind?.wash ?? Theme.accentWash) : Theme.card))
        .overlay(Capsule().strokeBorder(active ? tint.opacity(0.45) : Theme.rule, lineWidth: 0.75))
        .opacity(faint && !active ? 0.55 : 1)
        .contentShape(Capsule())
    }
}

/// Text that may run long: the first lines, then the rest on request. `linked`, when given, is the
/// same text with its links (a commentary's Greek); its Scripture references are links either way,
/// previewed and followed as everywhere (PassageText), "v. 5" read against `context`.
struct LongText: View {
    @Environment(AppModel.self) private var model
    let text: String
    var lines = 8
    var size: CGFloat = 14
    var initiallyOpen = false
    var linked: AttributedString?
    /// The words already made ready, links and all (CommentTextMemo): shown as they are, so a
    /// redraw scans nothing (lane speed-audit).
    var ready: AttributedString? = nil
    /// The passage the words are on (a commentary entry's verses), for "v. 5" and a bare "12:3".
    var context: PassageRef? = nil
    var options: References.ScanOptions = .prose
    @State private var open = false

    var body: some View {
        let long = text.count > lines * 90
        VStack(alignment: .leading, spacing: 3) {
            PassageText(ready ?? model.linked(linked ?? AttributedString(text), context: context, options: options))
                .font(.study(size)).lineSpacing(size * 0.22).lineLimit(long && !open ? lines : nil).textSelection(.enabled)
            if long {
                Button(open ? "Show less" : "Read more") { open.toggle() }.font(.caption).buttonStyle(.borderless)
            }
        }
        .onAppear { if initiallyOpen { open = true } }
    }
}

extension View {
    /// A commentary's linked Greek (CommentGreek) opens its word study.
    func opensWordStudies() -> some View { modifier(OpensWordStudies()) }
}

struct OpensWordStudies: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.pagePush) private var pagePush
    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            if model.followGloss(url) { return .handled }
            guard let word = CommentGreek.word(from: url) else { return .systemAction }
            let item = ReferenceData.Item(kind: .word, id: word.strong, name: word.name)
            if let pagePush { pagePush.word(item, nil) }
            else { model.openWordLink(item) }
            return .handled
        })
    }
}

/// A passage the library points to, with your NASB95 words; it opens in the reader.
struct PassageButton: View {
    @Environment(AppModel.self) private var model
    let passage: OpenLibrary.Passage
    var lines = 3
    /// Called before the reader opens it (a sheet closes).
    var leaving: () -> Void = {}

    var body: some View {
        Button {
            leaving()
            model.show(passage.opening)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(passage.label + (passage.continues ? " …" : "")).font(.caption.bold()).foregroundStyle(ContentKind.crossReference.color)
                if !passage.verses.isEmpty {
                    Text(passage.text).font(.reading(13)).lineLimit(lines).multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A reference with no words shown (past the first few), as a small link.
struct RefLink: View {
    @Environment(AppModel.self) private var model
    let ref: OpenLibrary.Ref
    var leaving: () -> Void = {}

    var body: some View {
        Button(ref.label) {
            leaving()
            model.show(ref.opening)
        }
        .font(.caption).buttonStyle(.borderless)
    }
}

struct Attribution: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption2).foregroundStyle(.secondary) }
}

// MARK: - The tabs

/// What each commentary says on the verses, one at a time from a menu (the choice remembered), with
/// its overview of the chapter, Tyndale's profiles and themes, its introduction to the book, and on
/// the Mac and iPad a way to read it beside the text.
struct CommentaryTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("nativeCommentary") private var chosen = "tyndale"
    @State private var choosing = false
    let place: VersePlace
    /// The verses' commentaries, read once per verses (they were read in the body at every redraw).
    @State private var memo = CommentaryMemo()

    var body: some View {
        let commentaries = memo.commentaries(place, model: model)
        if let shown = commentaries.first(where: { $0.source.id == chosen }) ?? commentaries.first {
            // In the library's groups (study notes, whole Bible, preaching, Greek New Testament…), as
            // Logos lists them, each saying what it has on the verses (newcomer walkthrough, idea 37).
            let choices = SourceChoice.forVerses(commentaries, groups: model.openLibrary.commentaryGroups)
            let chapterLabel = place.book == "Psalms" ? "Psalm \(place.chapter)" : "\(place.book) \(place.chapter)"
            let versesLabel = "\(place.chapter):\(place.start)" + (place.end != place.start ? "–\(place.end)" : "")
            SourceChooserButton(current: choices.first { $0.id == shown.source.id }, fallback: shown.source.short,
                                chapterLabel: chapterLabel, versesLabel: versesLabel, open: $choosing)
                .popover(isPresented: $choosing) {
                    SourceChooser(title: "Commentary on \(place.label)", chapterLabel: chapterLabel, versesLabel: versesLabel,
                                  choices: choices, current: [shown.source.id]) { chosen = $0 }
                }
            HStack {
                Text(shown.source.name).font(.caption.weight(.semibold))
                Spacer()
                if sizeClass != .compact {
                    Button { model.showBeside(shown.source.id) } label: { Label("Beside the text", systemImage: "sidebar.right") }
                        .font(.caption).buttonStyle(.borderless)
                        .help("Read \(shown.source.short) beside the text, the whole chapter")
                }
            }
            if let overview = shown.overview {
                DisclosureGroup(place.book == "Psalms" ? "Overview of Psalm \(place.chapter)" : "Introduction to \(place.book) \(place.chapter)") {
                    LongText(text: overview, lines: 10, linked: CommentGreek.attributed(overview, source: shown.source.id,
                                                                                         lexicon: model.reference.greekLexicon(for: overview)),
                             context: PassageLinks.context(place.book, place.chapter))
                }
                .font(.caption)
            }
            if !shown.articles.isEmpty { ArticleChips(articles: shown.articles) }
            if shown.comments.isEmpty {
                Text("Nothing on these verses in \(shown.source.short).").font(.caption).foregroundStyle(.secondary)
            }
            // A word study's headings bold, and its Greek linked to the word study (src/CommentText.tsx).
            let greek = shown.comments.contains { CommentGreek.hasGreek($0.text) }
                ? model.reference.chapterGreek(book: place.book, chapter: place.chapter) : []
            ForEach(shown.comments) { c in
                // The verse a work prints again before its note is folded behind As printed (lane printed-verse).
                let parts = PrintedVerseMemo.shared.parts(source: shown.source.id, book: place.book, chapter: place.chapter,
                                                          verse: c.verse, last: c.last, text: c.text, library: model.openLibrary)
                let note = parts?.note ?? c.text
                VStack(alignment: .leading, spacing: 3) {
                    AsPrintedRow(printed: parts?.printed, work: shown.source.short, spaced: false) {
                        Text(c.label).font(.caption2.weight(.semibold)).foregroundStyle(ContentKind.commentary.color)
                        Spacer(minLength: 6)
                        // Into the note with its source (idea 42); a new note goes on the selected verses.
                        QuoteButton(quotation: Quotation(words: note, work: shown.source.name,
                                                         place: Quotation.place(book: place.book, chapter: place.chapter, verse: c.verse, last: c.last)
                                                             + (c.sermon.map { ", with the sermon “\($0.title)”" } ?? "")),
                                    passage: Daily.Passage(book: place.book, chapter: place.chapter, start: place.start, end: place.end),
                                    clippingSource: c.sermon.flatMap { model.sermons.sermon($0.id).map { ClippingSource.sermon($0.card, paragraph: c.sermon?.at ?? 0) } } ?? ClippingSource.commentary(source: shown.source.id, title: shown.source.name, book: place.book, chapter: place.chapter, start: c.verse, end: c.last))
                    }
                    if let sermon = c.sermon { SermonLinkButton(link: sermon) }
                    // The words made once per note (styled, Greek linked, references linked): CommentTextMemo.
                    LongText(text: note, lines: 10,
                             ready: CommentTextMemo.shared.text(source: shown.source.id, book: place.book, chapter: place.chapter,
                                                                verse: c.verse, last: c.last, text: c.text, greek: greek, model: model),
                             context: PassageLinks.context(place.book, place.chapter, verse: c.verse, last: c.last))
                        .opensWordStudies()
                }
            }
            if shown.introduction {
                Button("\(shown.source.short)’s introduction to \(place.book)") {
                    model.libraryOpening = .introduction(book: place.book, source: shown.source.id)
                }
                .font(.caption).buttonStyle(.borderless)
            }
            Attribution(OpenLibrary.credit(shown.source))
        } else {
            Text("No commentary on these verses.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Tyndale's profiles and themes on a passage, as chips that open the article.
struct ArticleChips: View {
    @Environment(AppModel.self) private var model
    let articles: [OpenLibrary.ArticleLink]

    var body: some View {
        FlowLayout {
            ForEach(articles) { a in
                Button { model.libraryOpening = .article(a.id) } label: {
                    Chip(text: a.title, icon: ["tyndale-profiles": "person", "macarthur-charts": "tablecells"][a.source] ?? "lightbulb")
                }
                .buttonStyle(.plain)
                .help(a.source.hasPrefix("macarthur") ? "MacArthur’s chart: \(a.title)"
                      : a.source.hasPrefix("rhb") ? "Reformation Heritage article: \(a.title)"
                      : "Tyndale’s \(a.kindName.lowercased()) on \(a.title)")
            }
        }
    }
}

/// The verses in the other translations, beside your NASB95.
struct TranslationsTab: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    @State private var all = false
    /// Compare (word by word with the base, TextComparisonView) or every text as it reads, with its
    /// footnotes and Read beside: this device's choice.
    @AppStorage("translationsMode") private var mode = "compare"

    var body: some View {
        Picker("Translations", selection: $mode) {
            Text("Compare").tag("compare")
            Text("All texts").tag("texts")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("translations.mode")
        if comparing {
            TextComparisonView(place: place)
        } else {
            texts
        }
    }

    private var comparing: Bool {
        #if DEBUG
        if TextComparisonView.debugVersions != nil { return true }
        #endif
        return mode != "texts"
    }

    @ViewBuilder private var texts: some View {
        let renderings = model.openLibrary.translations(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
        if renderings.isEmpty { Text("No other translation has these verses.").font(.caption).foregroundStyle(.secondary) }
        ForEach(renderings.prefix(all ? 20 : 4)) { r in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(r.source.short).font(.caption2.weight(.semibold)).foregroundStyle(ContentKind.book.color).help("\(r.source.name) · \(r.source.licence)")
                    // A text numbered otherwise (the Vulgate's Psalm 22 at Psalm 23) says its own number.
                    if let own = r.verses.lazy.compactMap({ r.numbers[$0.verse] }).first {
                        Text(r.verses.count > 1 ? "from \(own)" : own).font(.caption2).foregroundStyle(.secondary)
                            .help("\(r.source.short) numbers these verses as its tradition does")
                    }
                    Spacer()
                    ReadBesideButton(id: r.source.id)
                }
                // A Greek text to compare (SBLGNT, the Statistical Restoration) keeps the Greek face, as the Septuagint's does.
                Text(r.verses.map { (r.verses.count > 1 ? "\($0.verse) \($0.text)" : $0.text) + ($0.notes.isEmpty ? "" : " †") }.joined(separator: " "))
                    .font(r.greek ? .custom("Palatino", size: 15) : .reading(14)).textSelection(.enabled)
                // The translators' footnotes, as the web app's † shows them on hover.
                let notes = r.verses.flatMap { v in v.notes.map { (r.verses.count > 1 ? "\(v.verse): " : "") + $0 } }
                if !notes.isEmpty {
                    Text("† " + notes.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        if renderings.count > 4 && !all {
            Button("All \(renderings.count) translations") { all = true }.font(.caption).buttonStyle(.borderless)
        }
        // In the Old Testament, Brenton's Septuagint (his Greek and English) at the verses mapped to these,
        // with its own number where it differs and ≈ where the match is loose.
        let lxx = model.openLibrary.septuagintVerses(book: place.book, chapter: place.chapter, start: place.start, end: min(place.end, place.start + 29))
        if !lxx.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("LXX").font(.caption2.weight(.semibold)).foregroundStyle(ContentKind.book.color)
                        .help("Brenton’s Septuagint, numbered as \(StudyBible.id)")
                    Spacer()
                    ReadBesideButton(id: "LXX")
                }
                ForEach(Array(lxx.enumerated()), id: \.offset) { _, v in
                    VStack(alignment: .leading, spacing: 1) {
                        if lxx.count > 1 || v.renumbered {
                            Text(v.renumbered ? v.lxx : "\(v.verse)").font(.caption2).foregroundStyle(.secondary)
                                .help(v.renumbered ? "Numbered \(v.lxx) in the Septuagint" : "")
                        }
                        if !v.greek.isEmpty { Text(v.greek).font(.custom("Palatino", size: 14)).textSelection(.enabled) }
                        if !v.english.isEmpty || v.loose {
                            Text(v.english + (v.loose ? " ≈" : "")).font(.reading(14)).foregroundStyle(.secondary).textSelection(.enabled)
                                .help(v.loose ? "A loose match: the Septuagint’s text differs here" : "")
                        }
                    }
                }
            }
        }
        Attribution("Beside your \(StudyBible.id); \(StudyBible.id) is never filled from them. † marks a translator’s footnote"
                    + (lxx.isEmpty ? "." : "; Brenton’s Septuagint (public domain), ≈ marks a loose match."))
    }
}

/// Reads a translation under each verse of the chapter (or stops, if it's the one there now).
struct ReadBesideButton: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        let reading = model.readerOptions.parallel == id
        Button(reading ? "Reading beside \(StudyBible.id)" : "Read beside \(StudyBible.id)") {
            model.readerOptions.parallel = reading ? "" : id
        }
        .font(.caption2)
        .buttonStyle(.borderless)
        .help(reading ? "Stop reading it under each verse" : "Read this translation in small type under each verse of the chapter")
    }
}

/// The church fathers on the verses, oldest first, ten at a time; all of them or one writer's.
struct FathersTab: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    /// Which page and writer, for these verses (another selection starts again from the first).
    @State private var paging: (place: VersePlace?, offset: Int, father: String) = (nil, 0, "")
    /// A writer chosen in the Everything tab, for its verses ("Romans 8:28|Augustine of Hippo").
    @AppStorage("nativeFather") private var chosen = ""

    var body: some View {
        let offset = paging.place == place ? paging.offset : 0
        let father = paging.place == place ? paging.father
            : chosen.hasPrefix(place.label + "|") ? String(chosen.dropFirst(place.label.count + 1)) : ""
        // The sections of their own works citing the verses (the Early Church Fathers, books.sqlite3).
        let inWorks = model.classicBooks.fathers(book: place.book, chapter: place.chapter, start: place.start, end: place.end, most: 40)
        if let data = model.openLibrary.fathers(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                father: father, offset: offset) {
            if data.total == 0 && father.isEmpty && inWorks.isEmpty {
                Text("No church fathers on these verses.").font(.caption).foregroundStyle(.secondary)
            } else {
                let writers = FathersInTheirWorks.writers(data.writers, inWorks, library: model.openLibrary)
                FlowLayout {
                    Button { paging = (place, 0, "") } label: {
                        Chip(text: "All", count: writers.reduce(0) { $0 + $1.count }, active: father.isEmpty)
                    }
                    .buttonStyle(.plain)
                    ForEach(writers, id: \.name) { w in
                        Button { paging = (place, 0, w.name) } label: { Chip(text: w.name, count: w.count, active: father == w.name) }
                            .buttonStyle(.plain)
                    }
                }
                ForEach(data.entries) { e in
                    VStack(alignment: .leading, spacing: 3) {
                        (Text(e.father).bold() + Text(e.note + (e.year.map { " · AD \($0)" } ?? "") + " · on \(e.on)"))
                            .font(.caption2).foregroundStyle(ContentKind.book.color)
                        LongText(text: e.text, lines: 7, context: PassageLinks.context(place.book, place.chapter, verse: place.start, last: place.end))
                        if let url = URL(string: e.url), !e.url.isEmpty {
                            Link(destination: url) { Label(e.title.isEmpty ? "Source" : e.title, systemImage: "arrow.up.right.square") }
                                .font(.caption2)
                        } else if !e.title.isEmpty {
                            Text(e.title).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if data.total > data.entries.count {
                    HStack {
                        Button("Earlier") { paging = (place, max(0, offset - 10), father) }.disabled(offset == 0)
                        Spacer()
                        Text("\(offset + 1)–\(offset + data.entries.count) of \(data.total)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("More") { paging = (place, offset + 10, father) }.disabled(offset + data.entries.count >= data.total)
                    }
                    .font(.caption).buttonStyle(.borderless)
                }
                FathersInTheirWorks(writers: father.isEmpty ? inWorks : inWorks.filter { $0.name == father })
                Attribution(model.openLibrary.licence(kind: "fathers") + ". Translations are those of the Ante-Nicene and Nicene Fathers series and similar public-domain editions; some later medieval texts in this collection were translated by machine.")
            }
        }
    }
}

/// Topics (Nave's, Torrey's) that list the verses, those the verses name first; and topic search.
struct TopicsTab: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace

    var body: some View {
        let words = model.selectionWords(place.book, place.chapter, place.start, place.end)
        let topics = model.openLibrary.topics(book: place.book, chapter: place.chapter, start: place.start, end: place.end, words: words)
        if topics.isEmpty { Text("No topic lists these verses.").font(.caption).foregroundStyle(.secondary) }
        ForEach(topics) { TopicRowButton(topic: $0) }
        TopicSearchField()
        Attribution(model.openLibrary.sources(kind: "topics").map { "\($0.name): \($0.licence)" }.joined(separator: "; ") + ".")
    }
}

struct TopicRowButton: View {
    @Environment(AppModel.self) private var model
    let topic: OpenLibrary.TopicRow
    var showCount = false
    /// In a sheet, a topic opens on the sheet's own stack.
    var inSheet = false

    var body: some View {
        if inSheet {
            PushLink(value: OpenLibrary.Page.topic(topic.id)) { label }.buttonStyle(.plain)
        } else {
            Button { model.libraryOpening = .topic(topic.id) } label: { label }.buttonStyle(.plain)
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(topic.name).font(.callout.weight(.semibold))
                Text(topic.index).font(.caption2).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).background(Capsule().stroke(.secondary.opacity(0.35)))
            }
            if showCount {
                Text("\(topic.refs) passages").font(.caption).foregroundStyle(.secondary)
            } else if !topic.headings.isEmpty {
                Text(topic.headings.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Find a topic by name: searched once the typing pauses, on a worker (LatestSearch), never in the
/// body, where it ran at every keystroke and redraw (wol-1015-topic-search-in-body).
struct TopicSearchField: View {
    @Environment(AppModel.self) private var model
    var inSheet = false
    @State private var text = ""
    @State private var found: [OpenLibrary.TopicRow] = []

    var body: some View {
        TextField("Find a topic (adoption, prayer, Abraham)", text: $text).textFieldStyle(.roundedBorder)
            .task(id: text) {
                let words = text.trimmingCharacters(in: .whitespaces), library = model.openLibrary
                guard !words.isEmpty else { found = []; return }
                await LatestSearch.run(after: .milliseconds(150), { await library.topicsNamed(words) }) {
                    if case .found(let rows) = $0 { found = rows }
                }
            }
        ForEach(found) { TopicRowButton(topic: $0, showCount: true, inSheet: inSheet) }
    }
}

/// Dictionary articles (Tyndale's, ISBE, Smith's) that cite the verses; and article search.
struct DictionaryTab: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace

    var body: some View {
        let words = model.selectionWords(place.book, place.chapter, place.start, place.end)
        let articles = model.openLibrary.articles(book: place.book, chapter: place.chapter, start: place.start, end: place.end, words: words)
        if articles.isEmpty { Text("No dictionary article cites these verses.").font(.caption).foregroundStyle(.secondary) }
        ForEach(articles) { ArticleRowButton(article: $0) }
        ArticleSearchField()
        Attribution(model.openLibrary.sources(kind: "dictionary").map { "\($0.name) (\($0.licence))" }.joined(separator: "; ") + ".")
    }
}

struct ArticleRowButton: View {
    @Environment(AppModel.self) private var model
    let article: OpenLibrary.ArticleRow
    var inSheet = false

    var body: some View {
        if inSheet {
            PushLink(value: OpenLibrary.Page.article(article.id)) { label }.buttonStyle(.plain)
        } else {
            Button { model.libraryOpening = .article(article.id) } label: { label }.buttonStyle(.plain)
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(article.title).font(.callout.weight(.semibold))
                Text(model.openLibrary.dictionaryName(article.source)).font(.caption2).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).background(Capsule().stroke(.secondary.opacity(0.35)))
            }
            if !article.snippet.isEmpty { Text(article.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Look up an article by title, searched as TopicSearchField searches.
struct ArticleSearchField: View {
    @Environment(AppModel.self) private var model
    var inSheet = false
    @State private var text = ""
    @State private var found: [OpenLibrary.ArticleRow] = []

    var body: some View {
        TextField("Look up an article (Ephod, Pharisees, Corinth)", text: $text).textFieldStyle(.roundedBorder)
            .task(id: text) {
                let words = text.trimmingCharacters(in: .whitespaces), library = model.openLibrary
                guard !words.isEmpty else { found = []; return }
                await LatestSearch.run(after: .milliseconds(150), { await library.articlesTitled(words) }) {
                    if case .found(let rows) = $0 { found = rows }
                }
            }
        ForEach(found) { ArticleRowButton(article: $0, inSheet: inSheet) }
    }
}

/// Confession sections and catechism answers that cite the verses as proof.
struct ConfessionsTab: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace

    var body: some View {
        let items = model.openLibrary.confessions(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
        if items.isEmpty { Text("No confession or catechism cites these verses.").font(.caption).foregroundStyle(.secondary) }
        ForEach(items) { i in
            Button { model.libraryOpening = .creed(i.creed, item: i.ord) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text([i.document, i.label, i.title].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption2).foregroundStyle(ContentKind.book.color)
                    if !i.question.isEmpty { Text(i.question).font(.callout.weight(.semibold)) }
                    Text(i.text).font(.reading(13)).lineLimit(4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        Attribution(model.openLibrary.licence(kind: "creeds") + ". Proof texts as the documents give them.")
    }
}

/// Parallel passages: the same events or words elsewhere, and Old Testament words quoted in the New
/// (with the Septuagint, whose wording the New Testament often follows).
struct ParallelsTab: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace

    var body: some View {
        let sets = model.openLibrary.parallels(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
        // Robertson's Harmony: the sections setting these verses beside the other Gospels.
        let harmony = model.openLibrary.harmonySections(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
        if !harmony.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("In Robertson’s Harmony of the Gospels").font(.caption2).foregroundStyle(.secondary)
                ForEach(harmony.prefix(4)) { s in
                    Button { model.libraryOpening = .harmony(s.id) } label: {
                        Label("§ \(s.label) \(s.title)", systemImage: "rectangle.split.3x1").font(.callout).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        if sets.isEmpty {
            Text("No parallel passages for these verses (they’re listed for the Gospels, Samuel–Kings–Chronicles and Old Testament words quoted in the New).")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Button {
                model.openLibraryPage(.synopsis(book: place.book, chapter: place.chapter, start: place.start, end: place.end))
            } label: {
                Label("Open Side-by-Side Synopsis & Diff", systemImage: "rectangle.split.3x1.fill")
                    .font(.callout.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("parallels.openSynopsis")
        }
        ForEach(sets) { set in
            VStack(alignment: .leading, spacing: 6) {
                Text("\(set.here) ∥").font(.caption2).foregroundStyle(.secondary)
                ForEach(set.refs) { ref in
                    let p = model.passage(ref, most: 4)
                    PassageButton(passage: p, lines: 4)
                    if let lxx = model.openLibrary.septuagint(book: ref.book, chapter: p.chapter, start: p.start, end: p.end), !lxx.english.isEmpty {
                        (Text("Septuagint (\(lxx.label)) ").font(.caption2.weight(.semibold)) + Text(lxx.english).font(.reading(13)))
                            .foregroundStyle(.secondary)
                            .help("Where the New Testament quotes the Old, it often follows the Septuagint")
                    }
                }
            }
        }
        Attribution(model.openLibrary.licence(kind: "parallels"))
    }
}

// MARK: - The library's pages (the web app's drawer cards)

/// A library page, and any it leads to, with Back and Done.
struct LibrarySheet: View {
    @Environment(\.dismiss) private var dismiss
    let root: OpenLibrary.Page

    var body: some View {
        NavigationStack {
            LibraryPageView(page: root, close: { dismiss() })
                .navigationDestination(for: OpenLibrary.Page.self) { page in
                    switch page {
                    // A reader work's page reached from a look-up goes to its reader tab (decision 115).
                    case .book, .sermon: ReaderRoute(page: page) { dismiss() }
                    default: LibraryPageView(page: page, close: { dismiss() })
                    }
                }
                .navigationDestination(for: ReferenceData.Item.self) { ReferencePage(item: $0, close: { dismiss() }) }
        }
        .environment(\.libraryPushes, false) // Its own stack, even when shown over the Library tab.
        .sheetSize(minWidth: minWidth, minHeight: 640)
    }

    /// Wide pages on the Mac.
    private var minWidth: CGFloat {
        switch root {
        case .harmony, .synopsis, .timeline, .studyBoard, .heatmap, .sermonReplay, .discourseArc: return 1000
        case .bookOverview(_, .chart): return 1000 // w1-bookpage
        default: return 520
        }
    }
}

struct LibraryPageView: View {
    let page: OpenLibrary.Page
    let close: () -> Void
    /// Inside the Library tab (LibraryPage.swift): Back takes you out, so no Done.
    var inTab = false
    /// The Topic Guide's ticks and title, shared with the bar pinned at this page's foot (W1-90).
    @State private var guide = GuideSelection()

    private var isGuide: Bool {
        switch page {
        case .guide, .addTo: true
        default: false
        }
    }

    var body: some View {
        Group {
            if !Device.isPhone, case .studyBoard(let id) = page {
                // The Study board fills its tab, tile or sheet as the sermon's box does: a GeometryReader in a
                // vertical ScrollView is given no height and took only its 540 minimum, an empty band under it
                // (lane board-fill-pan, the author 2026-12-07). The iPhone's read-only board keeps scrolling.
                StudyBoardPage(initialBoardUID: id, close: close)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    #if os(iOS)
                    // The ScrollView took the keyboard; the board (and Book notes' canvas) must not shrink under it,
                    // as DrawingSheet keeps the sermon's box.
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    #endif
            } else {
                scrolling
            }
        }
        .environment(\.guideSelection, isGuide ? guide : nil)
        // The Topic Guide's one save place, at the foot while anything is ticked (a bottom inset: the last
        // row stays reachable).
        .safeAreaInset(edge: .bottom) { if isGuide { GuideSaveBar(selection: guide) } }
        .navigationTitle(title)
        .toolbar { if !inTab { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } } }
        .background(inTab ? Theme.page : Color.clear)
    }

    /// Every page but the Mac's and iPad's Study board: in a scroll view, at a reading width.
    private var scrolling: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    switch page {
                    case .topic(let id): TopicPage(id: id, close: close)
                    case .article(let id): ArticlePage(id: id, close: close)
                    case .creed(let id, let item): CreedPage(id: id, item: item, close: close, scroll: { target in
                        withAnimation { proxy.scrollTo(target, anchor: .top) }
                    })
                    case .introduction(let book, let source): IntroductionPage(book: book, source: source)
                    case .domain(let language, let code): DomainPage(language: language, code: code)
                    case .sermon(let id, let at): SermonPage(id: id, at: at, close: close, scroll: { target in
                        DispatchQueue.main.async { withAnimation { proxy.scrollTo(target, anchor: .top) } }
                    })
                    case .guide(let query): GuidePage(start: query, close: close)
                    case .studies: TopicStudiesPage()
                    case .study(let uid): TopicStudyPage(uid: uid, close: close)
                    case .addTo(let uid): GuidePage(start: "", into: uid, close: close)
                    case .journeys: JourneysPage()
                    case .journey(let id): JourneyPage(id: id, close: close)
                    case .books: BooksPage()
                    case .book(let id, let section, let at): BookPage(bookID: id, sectionID: section, at: at, close: close, scroll: { target in
                        DispatchQueue.main.async { withAnimation { proxy.scrollTo(target, anchor: .top) } }
                    })
                    case .picture(let id): PicturePage(id: id, close: close)
                    case .maps: MapsPage()
                    case .hymns: HymnsPage(close: close)
                    case .hymn(let id): HymnPage(id: id, close: close)
                    case .otherBooks: OtherBooksPage()
                    case .pictures: PicturesPage()
                    case .collection(let id): CollectionPage(id: id)
                    case .placePhoto(let id): PlacePhotoPage(id: id)
                    case .language(let id, let anchor): LanguageEntryPage(id: id, anchor: anchor, close: close, scroll: { target in
                        DispatchQueue.main.async { withAnimation { proxy.scrollTo(target, anchor: .top) } }
                    })
                    case .grammar(let source): GrammarContentsPage(source: source)
                    case .harmony(nil): HarmonyPage()
                    case .harmony(let id?): HarmonySectionPage(id: id, close: close)
                    case .synopsis(let book, let chapter, let start, let end):
                        SynopsisPage(book: book, chapter: chapter, start: start, end: end, close: close)
                    case .timeline:
                        BiblicalTimelinePage(close: close)
                    case .studyBoard(let id):
                        StudyBoardPage(initialBoardUID: id, close: close)
                    case .voiceCapture:
                        VoiceCapturePage(close: close)
                    case .topicalPlans:
                        TopicalPlanPage(close: close)
                    case .heatmap:
                        StudyHeatmapPage(close: close)
                    case .sermonReplay(let uid):
                        SermonReplayPage(sermonUID: uid, close: close)
                    case .discourseArc(let book, let chapter, let start, let end):
                        DiscourseArcPage(book: book, chapter: chapter, start: start, end: end, close: close)
                    case .bookOverview(let book, let part): BookOverviewPage(book: book, part: part) // w1-bookpage
                    case .doctrine(let id): DoctrinePage(id: id, close: close) // w1-doctrine
                    }
                }
                .padding(18)
                .frame(maxWidth: page.isWide ? 1240 : 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var title: String { Self.title(page) }

    /// A page's name where it has no name of its own (OpenLibrary.Page.name, Model/TabPages.swift).
    static func title(_ page: OpenLibrary.Page) -> String { page.name }
}

struct PageHeader: View {
    let title: String
    var subtitle = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.reading(26))
            if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct PageSection<Content: View>: View {
    let title: String
    var count: Int?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.headline)
                if let count { Text("\(count)").font(.caption).foregroundStyle(.secondary) }
            }
            content
        }
        .padding(.top, 8)
    }
}

/// One topic: its headings with every passage under them (your NASB95 for the first 150), the same
/// name in the other index, and your notes on any of them.
struct TopicPage: View {
    @Environment(AppModel.self) private var model
    let id: Int
    let close: () -> Void

    var body: some View {
        if let topic = model.openLibrary.topic(id) {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(title: topic.row.name, subtitle: "\(topic.source?.name ?? topic.row.index) · \(topic.row.refs) passages")
                if let about = topic.about {
                    // The index's own short definition (Manser's), read-only, no heading of its own.
                    Text(about).font(.study(15)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(topic.also) { a in
                    PushLink(value: OpenLibrary.Page.topic(a.id)) { Text("Also in \(a.index)’s (\(a.refs))") }.font(.caption)
                }
                PushLink(value: OpenLibrary.Page.guide(topic.row.name)) { Label("Topic Guide on “\(topic.row.name)”", systemImage: "safari") }
                    .font(.caption).buttonStyle(.borderless)
                YourNotesOn(places: topic.places, close: close, empty: "None of your notes are on these passages yet.")
                ForEach(Array(topic.sections.enumerated()), id: \.offset) { n, section in
                    // Your words for the topic's first 150 passages, as the web app gives them.
                    let before = topic.sections[..<n].reduce(0) { $0 + $1.refs.count }
                    let withText = max(0, min(section.refs.count, 150 - before))
                    VStack(alignment: .leading, spacing: 6) {
                        if !section.heading.isEmpty {
                            Text(section.heading).font(section.level == 0 ? .headline : .subheadline.weight(.semibold))
                        }
                        ForEach(Array(section.refs.prefix(withText).enumerated()), id: \.offset) { _, ref in
                            PassageButton(passage: model.passage(ref, most: 3), lines: 2, leaving: close)
                        }
                        if section.refs.count > withText {
                            FlowLayout {
                                ForEach(Array(section.refs.dropFirst(withText).enumerated()), id: \.offset) { _, ref in RefLink(ref: ref, leaving: close) }
                            }
                        }
                    }
                    .padding(.leading, CGFloat(section.level) * 14)
                }
                Attribution("\(topic.source?.name ?? ""): \(topic.source?.licence ?? ""). Passages in your \(StudyBible.id).")
            }
        } else {
            Text("That topic isn’t in the library.").foregroundStyle(.secondary)
        }
    }
}

/// Your notes on any of these verses, to open in the reader.
struct YourNotesOn: View {
    @Environment(AppModel.self) private var model
    let places: [ReferenceData.Place]
    let close: () -> Void
    let empty: String

    var body: some View {
        let notes = model.notes(on: places)
        PageSection(title: "Your notes here", count: notes.count) {
            if notes.isEmpty { Text(empty).font(.caption).foregroundStyle(.secondary) }
            ForEach(notes, id: \.uid) { note in
                Button {
                    close()
                    model.reveal(note)
                } label: { NoteCard(note: note, showReference: true) }
                .buttonStyle(.plain)
            }
        }
    }
}

/// One dictionary article: its text, the passages it cites (your NASB95 for the first 40), and the
/// same title in the other dictionaries.
struct ArticlePage: View {
    @Environment(AppModel.self) private var model
    let id: Int
    let close: () -> Void
    @State private var allRefs = false

    var body: some View {
        if let article = model.openLibrary.article(id) {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(title: article.row.title, subtitle: article.source?.name ?? "")
                if let source = model.clippingArticleSource(id, title: article.row.title, work: article.source?.name ?? article.row.source, source: article.row.source) {
                    KeepClippingButton(words: article.text, source: source)
                }
                FlowLayout {
                    ForEach(article.also) { a in
                        PushLink(value: OpenLibrary.Page.article(a.id)) { Chip(text: "Also in \(model.openLibrary.dictionaryName(a.source))") }
                            .buttonStyle(.plain)
                    }
                    PushLink(value: OpenLibrary.Page.guide(article.row.title)) { Chip(text: "Topic Guide on “\(article.row.title)”", icon: "safari") }
                        .buttonStyle(.plain)
                }
                // Its references ("Ga 4:5; Ro 8:15,23; 9:4") are links into the reader (LongText's
                // PassageText: previewed, then followed, the sheet closing first).
                LongText(text: article.text, lines: 18, size: 15,
                         linked: model.openLibrary.styled(kind: "article", key: String(id)).map(StyledText.attributed))
                    .passageGo { close(); model.show($0.passage) }
                    .opensWordStudies()
                if !article.refs.isEmpty {
                    PageSection(title: "Passages it cites", count: article.row.refs) {
                        let shown = allRefs ? article.refs : Array(article.refs.prefix(12))
                        ForEach(Array(shown.enumerated()), id: \.offset) { n, ref in
                            if n < 40 { PassageButton(passage: model.passage(ref, most: 2), lines: 2, leaving: close) } else { RefLink(ref: ref, leaving: close) }
                        }
                        if article.refs.count > shown.count {
                            Button("All \(article.refs.count)" + (article.row.refs > article.refs.count ? " (of \(article.row.refs))" : "")) { allRefs = true }
                                .font(.caption).buttonStyle(.borderless)
                        }
                    }
                }
                Attribution("\(article.source?.name ?? ""): \(article.source?.licence ?? "").")
            }
        } else {
            Text("That article isn’t in the library.").foregroundStyle(.secondary)
        }
    }

    /// The article's words with each Scripture reference a link (References.inText).
    static func linked(_ text: String, books: [(name: String, chapters: Int)]) -> AttributedString {
        var out = AttributedString()
        for piece in References.inText(text, books: books) {
            switch piece {
            case .text(let words):
                out += AttributedString(words)
            case .passage(let label, let ref):
                var link = AttributedString(label)
                link.link = VaultText.passageURL(ref)
                out += link
            }
        }
        return out
    }
}

/// A whole confession or catechism; the chosen item open with its proof texts in your NASB95, the
/// others with their references. Tapping another opens it.
struct CreedPage: View {
    @Environment(AppModel.self) private var model
    let id: String
    let close: () -> Void
    let scroll: (Int) -> Void
    @State private var chosen: Int?

    init(id: String, item: Int?, close: @escaping () -> Void, scroll: @escaping (Int) -> Void) {
        self.id = id
        self.close = close
        self.scroll = scroll
        _chosen = State(initialValue: item)
    }

    var body: some View {
        if let creed = model.openLibrary.creed(id) {
            VStack(alignment: .leading, spacing: 10) {
                PageHeader(title: creed.row.title, subtitle: [creed.row.year, creed.authors, "\(creed.items.count) \(creed.format == "Catechism" ? "questions" : "sections")"]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                ForEach(Array(creed.items.enumerated()), id: \.offset) { n, item in
                    if creed.format == "Confession", !item.title.isEmpty, n == 0 || creed.items[n - 1].title != item.title {
                        Text(item.title).font(.headline).padding(.top, 6)
                    }
                    let open = item.ord == chosen
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.label + (creed.format == "Canon" && !item.title.isEmpty ? " · \(item.title)" : "")).font(.caption2).foregroundStyle(Theme.accent)
                        if !item.question.isEmpty { Text(item.question).font(.callout.weight(.semibold)) }
                        PassageText(model.linked(item.text)).font(.reading(14)).lineLimit(open ? nil : 3).textSelection(.enabled)
                        if open {
                            ForEach(Array(item.proofs.enumerated()), id: \.offset) { _, ref in
                                PassageButton(passage: model.passage(ref, most: 4), lines: 4, leaving: close)
                            }
                        } else if !item.proofs.isEmpty {
                            Text(item.proofs.map(\.label).joined(separator: "; ")).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(open ? Theme.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                    .onTapGesture { if !open { chosen = item.ord } }
                    .id(item.ord)
                }
                Attribution(model.openLibrary.licence(kind: "creeds"))
            }
            .task(id: chosen) {
                guard let chosen else { return }
                try? await Task.sleep(for: .milliseconds(150))
                scroll(chosen)
            }
        } else {
            Text("That document isn’t in the library.").foregroundStyle(.secondary)
        }
    }
}

/// A commentary's introduction to a book, with the others that introduce it.
struct IntroductionPage: View {
    @Environment(AppModel.self) private var model
    let book: String
    @State private var source: String

    init(book: String, source: String) {
        self.book = book
        _source = State(initialValue: source)
    }

    var body: some View {
        if let intro = model.openLibrary.introduction(book: book, source: source) {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(title: book, subtitle: "Introduction · \(intro.source.name)")
                BookOverviewLink(book: book) // w1-bookpage: the Library's way to the book's own page
                if intro.others.count > 1 {
                    FlowLayout {
                        ForEach(intro.others) { o in
                            Button { source = o.id } label: { Chip(text: o.short, active: o.id == intro.source.id) }.buttonStyle(.plain)
                        }
                    }
                }
                // A work kept with its book's look (the IVP commentary's): its headings and italics as printed.
                let styled = model.openLibrary.styled(kind: "intro", key: "\(intro.source.id)|\(book)").map(StyledText.attributed)
                PassageText(styled.map { model.linked($0) } ?? model.linked(intro.text)).font(.study(15)).lineSpacing(styled == nil ? 0 : 3)
                    .textSelection(.enabled)
                    .opensWordStudies()
                if model.openLibrary.introductionCutShort(source: intro.source.id, book: book) {
                    Text(BibleCoverage.cutShort).font(Theme.small).foregroundStyle(Theme.muted)
                }
                Attribution(OpenLibrary.credit(intro.source))
            }
        } else {
            Text("No introduction to \(book) in the library.").foregroundStyle(.secondary)
        }
    }
}

/// Every word given a meaning in one semantic domain (Louw–Nida for Greek, SDBH for Hebrew).
struct DomainPage: View {
    @Environment(AppModel.self) private var model
    let language: String
    let code: String

    var body: some View {
        if let d = model.openLibrary.domain(language: language, code: code) {
            let hebrew = language == "H"
            VStack(alignment: .leading, spacing: 12) {
                if !d.parents.isEmpty {
                    FlowLayout {
                        ForEach(d.parents, id: \.code) { p in
                            PushLink(value: OpenLibrary.Page.domain(language: language, code: p.code)) { Text(p.label) }.font(.caption)
                        }
                    }
                }
                PageHeader(title: d.label.isEmpty ? "Domain \(code)" : d.label,
                           subtitle: "\(hebrew ? "Hebrew" : "Greek") meanings in this domain · \(d.words.count)\(d.words.count == 300 ? "+" : "")")
                if !d.description.isEmpty { Text(d.description).font(.callout) }
                FlowLayout {
                    ForEach(Array(d.words.enumerated()), id: \.offset) { _, w in
                        WordStudyLink(item: ReferenceData.Item(kind: .word, id: w.strong, name: w.lemma)) {
                            VStack(spacing: 1) {
                                Text(w.lemma).font(.custom(hebrew ? "Times New Roman" : "Palatino", size: hebrew ? 19 : 16))
                                Text(w.gloss).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: 130)
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.35)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Attribution(d.attribution)
            }
        } else {
            Text("That domain isn’t in the library.").foregroundStyle(.secondary)
        }
    }
}

// MARK: - In a word study: the UBS meanings

/// A Hebrew or Greek word's meanings from the UBS dictionaries, each with its domains (which open
/// the other words with a meaning there) and its verses.
struct WordMeaningsSection: View {
    @Environment(AppModel.self) private var model
    let strong: String
    let close: () -> Void
    /// The meanings' domain codes (25.43): the word study shows them with its grammar and counts.
    var codes = true
    /// The verse the word was chosen in: the meanings it has there are marked Here.
    var here: ReferenceData.Place?
    var hereLabel: String?
    /// The word study's own way (lane word-study-learner): no heading of its own, each meaning its
    /// glosses, how often, two example verses and a short definition; the domains with the codes.
    var compact = false
    @State private var open: String?
    /// Meanings whose long remarks are open.
    @State private var remarks = Set<String>()

    var body: some View {
        if compact {
            compactBody
        } else if let found = model.openLibrary.senses(strong, at: here) {
            let most = found.senses.map(\.count).max() ?? 0
            let total = found.senses.reduce(0) { $0 + $1.count }
            Section("Meanings (\(found.senses.count))") {
                if found.senses.contains(where: \.here), let hereLabel {
                    Text("Marked Here: the meaning the dictionary gives it in \(hereLabel).").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(found.senses.enumerated()), id: \.element.id) { index, s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if found.senses.count > 1 { Text("\(index + 1).").font(.callout.weight(.semibold)).foregroundStyle(.secondary) }
                            if codes, !s.code.isEmpty { Text(s.code).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                            Text(s.glosses.isEmpty ? s.lemma : s.glosses.joined(separator: "; ")).font(.callout.weight(.semibold))
                            if s.here { HereBadge() }
                            if s.machine {
                                Text("machine-drafted").font(.caption2).padding(.horizontal, 5).background(ContentKind.today.wash, in: Capsule())
                            }
                        }
                        // How much of its use has this meaning, beside the others.
                        if found.senses.count > 1, total > 0, s.count > 0 {
                            HStack(spacing: 8) {
                                MeaningShare(count: s.count, most: most, here: s.here)
                                Text("\(s.count.formatted()) time\(s.count == 1 ? "" : "s") · \(max(1, Int((Double(s.count) / Double(total) * 100).rounded())))%")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                            }
                        }
                        // The verses they name ("Galatians 4:24, 25") open in the reader.
                        if !s.definition.isEmpty { PassageText(model.linked(s.definition)).font(.callout) }
                        if !s.comments.isEmpty {
                            // The dictionary's longer remarks: their first lines, the rest on request.
                            let long = s.comments.count > 320
                            PassageText(model.linked(s.comments)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(long && !remarks.contains(s.id) ? 3 : nil)
                            if long {
                                Button(remarks.contains(s.id) ? "Show less" : "Read the remarks") {
                                    if remarks.contains(s.id) { remarks.remove(s.id) } else { remarks.insert(s.id) }
                                }
                                .font(.caption).buttonStyle(.borderless)
                            }
                        }
                        FlowLayout {
                            ForEach(s.domains, id: \.self) { d in
                                PushLink(value: OpenLibrary.Page.domain(language: found.language, code: d.code)) { Chip(text: d.label) }
                                    .buttonStyle(.plain)
                                    .help("Other words with a meaning in this domain")
                            }
                            if s.count > 0 {
                                Button("\(s.count) verse\(s.count == 1 ? "" : "s")") { open = open == s.id ? nil : s.id }
                                    .font(.caption).buttonStyle(.borderless)
                            }
                        }
                        if open == s.id {
                            FlowLayout {
                                ForEach(s.refs) { r in
                                    Button(r.id) {
                                        close()
                                        model.show(PassageRef(book: r.book, chapter: r.chapter, verse: r.verse))
                                    }
                                    .font(.caption).buttonStyle(.borderless)
                                }
                                if s.count > s.refs.count { Text("and \(s.count - s.refs.count) more").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                Attribution(found.attribution)
            }
            .passageGo { close(); model.show($0.passage) }
        }
    }

    private var bookList: [(name: String, chapters: Int)] { model.books.map { (name: $0.name, chapters: $0.chapters) } }

    /// The meanings as the word study lists them under "What else it can mean".
    @ViewBuilder private var compactBody: some View {
        if let found = model.openLibrary.senses(strong, at: here) {
            let most = found.senses.map(\.count).max() ?? 0
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(found.senses.enumerated()), id: \.element.id) { index, s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(s.glosses.isEmpty ? s.lemma : s.glosses.joined(separator: ", ")).font(.callout.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            if s.here { HereBadge() }
                            if codes, !s.code.isEmpty { Text(s.code).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                        }
                        if found.senses.count > 1, s.count > 0 {
                            HStack(spacing: 8) {
                                MeaningShare(count: s.count, most: most, here: s.here)
                                Text("\(s.count.formatted()) time\(s.count == 1 ? "" : "s")").font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                            }
                        }
                        // The meaning here is spelled out at the top of the page; the others here.
                        if !s.here, !s.definition.isEmpty {
                            PassageText(model.linked(WordMeaning.definition(s))).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                        let examples = s.refs.filter { $0.id != here?.id }.prefix(2)
                        if !examples.isEmpty {
                            HStack(spacing: 6) {
                                Text("e.g.").font(.caption).foregroundStyle(.secondary)
                                ForEach(Array(examples)) { r in
                                    Button(r.id) {
                                        close()
                                        model.show(PassageRef(book: r.book, chapter: r.chapter, verse: r.verse))
                                    }
                                    .font(.caption).buttonStyle(.borderless)
                                }
                            }
                        }
                        if codes, !s.domains.isEmpty {
                            FlowLayout {
                                ForEach(s.domains, id: \.self) { d in
                                    PushLink(value: OpenLibrary.Page.domain(language: found.language, code: d.code)) { Chip(text: d.label) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Theme.rule).frame(height: 0.5) } }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(s.here ? "wordStudy.meaningHere" : "wordStudy.meaning")
                }
                Attribution(found.attribution)
            }
        }
    }
}

/// Dictionary articles with a person's or place's name, as chips on its page. Each chip is a button
/// of its own that opens its one article through the page (`open`): as links in one row of the
/// page's list, a tap on the iPad followed every one of them, and the page that showed was the last
/// dictionary's, eight Backs deep (lane old-findings, W1; test_native_source holds it).
struct ArticlesNamed: View {
    @Environment(AppModel.self) private var model
    let name: String
    /// Opens an article on the stack the page is in (ReferencePage.pushPage).
    let open: (OpenLibrary.Page) -> Void

    var body: some View {
        let found = model.openLibrary.findArticles(name, exact: true)
        if !found.isEmpty {
            Section("In the Bible dictionaries") {
                FlowLayout {
                    ForEach(found) { a in
                        Button { open(.article(a.id)) } label: { Chip(text: model.openLibrary.dictionaryName(a.source), icon: "character.book.closed") }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("reference.dictionary." + a.source)
                    }
                }
            }
        }
    }
}
