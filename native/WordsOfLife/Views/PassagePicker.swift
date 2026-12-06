import SwiftData
import SwiftUI
#if os(iOS)
import GameController
import UIKit
#endif

/// Going to a book, chapter or verse, as Logos's picker does (PassagePicking.swift has the rules):
/// opened from the reader's title or ⌘K. Books in their groups' colours, then the chapters, then
/// the verses under NASB's section headings; your notes, highlights and reading are marked, with the
/// chapter you were last in each book. What's typed drives the same grid, and Return goes.
struct PassagePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var tab = Tab.books
    /// The book, chapter or verse under the pointer, for the line at the foot.
    @State private var hovered: Hovered?
    @State private var cache = Cache()
    @FocusState private var focused: Bool

    enum Tab: String, CaseIterable, Identifiable {
        case books = "Books", contents = "Contents", recent = "Recent", bookmarks = "Bookmarks"
        var id: String { rawValue }
    }
    enum Hovered: Equatable { case book(String), chapter(Int), verse(Int) }

    /// What a picker reads more than once while it's open (not observed, so filling it never redraws).
    final class Cache {
        var hashes: [String: String]?
        var sections: [String: [PassagePicking.Section]] = [:]
        var verses: (key: String, text: [Int: String])?
        var found: (text: String, sections: [PassagePicking.Section])?
    }

    private var books: [PassagePicking.BookInfo] { model.books.map { (name: $0.name, chapters: $0.chapters) } }

    /// What's typed, with a bare verse or chapter and verse read against the chapter being read
    /// ("28" in Romans 8 is Romans 8:28; lane reader-nav, W1-10, decision D3).
    private var resolved: String {
        PassagePicking.resolve(text, current: (book: model.location.book, chapter: model.location.chapter),
                               lastVerse: model.chapter?.verses.last?.number, chapters: model.book?.chapters)
    }

    var body: some View {
        let stage = PassagePicking.stage(resolved, books: books)
        VStack(spacing: 0) {
            Picker("Show", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.top, 12)
            field(stage)
            if tab == .books || tab == .contents { level(stage) }
            Divider()
            Group {
                switch tab {
                case .books: grid(stage)
                case .contents: contents(stage)
                case .recent: recentList
                case .bookmarks: bookmarkList
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            // Works whose title or author has the words (decision 115), after the Bible's own
            // matches: Return still does what it did ("jo" is John); a click opens the work.
            if tab == .books, text.trimmingCharacters(in: .whitespaces).count >= 2 { works(text) }
            if tab == .books { footer(stage) }
        }
        .frame(minWidth: 320, idealWidth: Self.width, maxWidth: .infinity, minHeight: 420, idealHeight: Self.height, maxHeight: .infinity)
        // Solid, not the glass a popover has on iPad: the chapter showed through the grid.
        .background(Self.paper)
        .presentationBackground(Self.paper)
        .onAppear {
            if !model.pickingText.isEmpty {
                text = model.pickingText
                model.pickingText = ""
            }
            #if DEBUG
            if let shown = Self.debugTab { tab = shown }
            #endif
            #if os(macOS)
            focused = true
            #else
            // From ⌘K, or on an iPad with a keyboard attached (both tours typed into the field
            // unfocused, W1-10); never by itself on an iPhone without one, whose grid a keyboard covers.
            focused = model.pickingFromKeyboard || (!Device.isPhone && GCKeyboard.coalesced != nil)
            #endif
        }
        #if os(iOS)
        // A keyboard attached while the picker is open (GCKeyboard knows of one only once it has
        // connected): the field takes it then.
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
            if !Device.isPhone { focused = true }
        }
        #endif
        // Typing is going somewhere: back to the grid.
        .onChange(of: text) { if !text.isEmpty, tab == .recent || tab == .bookmarks { tab = .books } }
    }

    #if DEBUG
    /// The tab a DebugScene `picktab=` step opens on.
    static var debugTab: Tab?
    #endif

    /// Tall enough for all 66 books without scrolling (the window may give less).
    #if os(macOS)
    static let width: CGFloat = 430, height: CGFloat = 720
    static let cellHeight: CGFloat = 34
    #else
    static let width: CGFloat = 460, height: CGFloat = 980
    static let cellHeight: CGFloat = 50
    #endif

    // MARK: The field and the level

    private func field(_ stage: PassagePicking.Stage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "text.magnifyingglass").foregroundStyle(.secondary)
            TextField("Type a reference, a book, or words to search", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                #endif
                .onSubmit { submit() }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
        .padding(12)
    }

    /// Back, where the grid is, and Go (to the book's first chapter, or the chapter).
    @ViewBuilder private func level(_ stage: PassagePicking.Stage) -> some View {
        let title: String? = switch stage {
        case .chapters(let book, _): book
        case .verses(let book, let chapter, _): books.first { $0.name == book }?.chapters == 1 ? book : "\(book) \(chapter)"
        default: nil
        }
        if let title {
            HStack {
                Button { text = PassagePicking.back(from: stage, books: books) } label: {
                    Image(systemName: "chevron.left").font(.body.weight(.semibold)).frame(width: 32, height: 28)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Back")
                .help("Back")
                Spacer()
                Text(title).font(.headline)
                Spacer()
                Button("Go") { go() }
                    .buttonStyle(.borderedProminent)
                    // The binding's light accent: white reads on it in both schemes (lane Binding).
                    .tint(Color(hex: LookChoice.shared.currentBinding.accent.light))
                    .help(goHelp)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private var goHelp: String {
        PassagePicking.goTarget(resolved, books: books).map { "Open \($0.formatted)" } ?? ""
    }

    // MARK: Going

    private func submit() {
        switch PassagePicking.action(resolved, books: books) {
        case .go(let ref): model.open(ref)
        case .complete(let next): text = next
        case .search(let words): search(words)
        case .problem, .nothing: break  // the line at the foot says what's wrong
        }
    }

    /// Go: the chapter (or the book's first) while choosing by tapping, the verses once typed.
    private func go() {
        if let ref = PassagePicking.goTarget(resolved, books: books) { model.open(ref) } else { submit() }
    }

    private func search(_ words: String) {
        model.pickingPassage = false
        #if os(macOS)
        DispatchQueue.main.async {
            model.searchQuery = words
            model.searching = true
        }
        #else
        // Once the picker has gone, so the search sheet can open.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            model.searchQuery = words
            model.searching = true
        }
        #endif
    }

    // MARK: Works

    @ViewBuilder private func works(_ text: String) -> some View {
        let found = model.findWorks(text, limit: 5)
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                Text("WORKS").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 2)
                ForEach(found) { work in
                    Button {
                        model.pickingPassage = false
                        model.open(work, beside: false)
                    } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2).fill(work.kind.coverLine).frame(width: 8, height: 8)
                            Text(work.title).font(.callout.weight(.semibold)).lineLimit(1)
                            Text(work.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 4)
                            if let id = work.book, model.openBooks.contains(where: { $0.tabID == id.resource }) {
                                Text("open tab").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: Self.cellHeight - 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("picker.work." + work.id)
                }
            }
            .padding(.bottom, 4)
        }
    }

    // MARK: The grids

    @ViewBuilder private func grid(_ stage: PassagePicking.Stage) -> some View {
        switch stage {
        case .books(let found): bookGrid(found)
        case .chapters(let book, let typed): chapterGrid(book, typed: typed)
        case .verses(let book, let chapter, let typed): verseGrid(book, chapter, typed: typed)
        case .search(let words): searchResults(words)
        case .problem: bookGrid(PassagePicking.matches("", in: books))
        }
    }

    private func bookGrid(_ found: [String]) -> some View {
        let all = found.count == books.count
        let testament = Dictionary(model.books.map { ($0.name, $0.testament) }, uniquingKeysWith: { a, _ in a })
        return ScrollView {
            if model.books.isEmpty {
                Text("No Scripture yet.").foregroundStyle(.secondary).padding()
            } else if all {
                // The Old Testament, then the New on a row of its own, as in Logos.
                VStack(spacing: 10) {
                    bookCells(found.filter { testament[$0] != "NT" }, target: nil)
                    bookCells(found.filter { testament[$0] == "NT" }, target: nil)
                }
                .padding(12)
            } else {
                bookCells(found, target: found.first).padding(12)
            }
        }
    }

    private func bookCells(_ names: [String], target: String?) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 5), spacing: 2) {
            ForEach(names, id: \.self) { name in
                let here = model.location.book == name
                Button { text = PassagePicking.text(book: name) } label: {
                    Text(PassagePicking.abbreviation(name))
                        .font(.system(size: 15, weight: here ? .bold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: Self.cellHeight)
                        .background(Self.shade(PassagePicking.group(of: name)?.shade, scheme))
                        .overlay(Rectangle().strokeBorder(Self.green(scheme), lineWidth: here || name == target ? 2 : 0))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(bookLine(name))
                .accessibilityLabel(bookLine(name))
                .onHover { hover(.book(name), $0) }
            }
        }
    }

    private func bookLine(_ name: String) -> String {
        let chapters = books.first { $0.name == name }?.chapters ?? 0
        var line = "\(name) · \(chapters) chapter\(chapters == 1 ? "" : "s")"
        if let group = PassagePicking.group(of: name) { line += " · \(group.name)" }
        if let last = model.lastChapters[name], chapters > 1 { line += " · last read: \(last)" }
        return line
    }

    private func chapterGrid(_ book: String, typed: Int?) -> some View {
        let count = books.first { $0.name == book }?.chapters ?? 0
        let notes = noteVerses(book)
        let reads = readChapters(book)
        let sections = sections(book)
        let here = model.location.book == book ? model.location.chapter : nil
        let last = model.lastChapters[book]
        return ScrollViewReader { proxy in
            ScrollView {
                BookPagePickerLine(book: book) // w1-bookpage: the book's own page, over its chapters
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cellHeight + 8), spacing: 2)], spacing: 2) {
                    ForEach(Array(1...max(1, count)), id: \.self) { n in
                        Button { text = PassagePicking.text(book: book, chapter: n) } label: {
                            NumberCell(number: n, height: Self.cellHeight, filled: n == here, ringed: n == typed || (n == last && n != here),
                                       note: notes[n] != nil, read: reads.contains(n), scheme: scheme)
                        }
                        .buttonStyle(.plain)
                        .id(n)
                        .help(chapterLine(book, n, sections, last: last))
                        .accessibilityLabel(chapterLine(book, n, sections, last: last))
                        .onHover { hover(.chapter(n), $0) }
                        .contextMenu { Button("Open \(book) \(n)") { model.open(PassageRef(book: book, chapter: n)) } }
                    }
                }
                .padding(12)
                legend(here: true, note: true, read: true, marks: false)
            }
            .onAppear { if let n = typed ?? here ?? last, n > 20 { proxy.scrollTo(n, anchor: .center) } }
            .onChange(of: typed) { if let typed { withAnimation { proxy.scrollTo(typed, anchor: .center) } } }
        }
    }

    private func chapterLine(_ book: String, _ n: Int, _ sections: [PassagePicking.Section], last: Int?) -> String {
        let titles = sections.filter { $0.chapter == n }.map(\.title)
        var line = "\(book) \(n)"
        if !titles.isEmpty { line += " · " + titles.prefix(3).joined(separator: " · ") + (titles.count > 3 ? " …" : "") }
        if n == last { line += " (last read)" }
        return line
    }

    private func verseGrid(_ book: String, _ chapter: Int, typed: ClosedRange<Int>?) -> some View {
        let verses = verseTexts(book, chapter)
        let count = verses.keys.max() ?? 0
        let notes = noteVerses(book)[chapter] ?? []
        let marks = markColors(book, chapter)
        let runs = PassagePicking.runs(verses: count, sections: sections(book).filter { $0.chapter == chapter })
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                        if let title = run.title, let first = run.verses.first {
                            // A heading opens the chapter at its first verse.
                            Button { model.open(PassageRef(book: book, chapter: chapter, verse: first)) } label: {
                                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }
                            .buttonStyle(.plain)
                            .help("Go to \(book) \(chapter):\(first)")
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cellHeight + 8), spacing: 2)], spacing: 2) {
                            ForEach(run.verses, id: \.self) { v in
                                Button { model.open(PassageRef(book: book, chapter: chapter, verse: v)) } label: {
                                    NumberCell(number: v, height: Self.cellHeight, filled: false, ringed: typed?.contains(v) ?? false,
                                               note: notes.contains(v), read: false, mark: marks[v], scheme: scheme)
                                }
                                .buttonStyle(.plain)
                                .id(v)
                                .help(verses[v].map { "\(chapter):\(v) \($0)" } ?? "\(chapter):\(v)")
                                .accessibilityLabel("Verse \(v)")
                                .onHover { hover(.verse(v), $0) }
                            }
                        }
                    }
                }
                .padding(12)
                legend(here: false, note: true, read: false, marks: true)
            }
            .onAppear { if let v = typed?.lowerBound, v > 20 { proxy.scrollTo(v, anchor: .center) } }
            .onChange(of: typed) { if let v = typed?.lowerBound { withAnimation { proxy.scrollTo(v, anchor: .center) } } }
        }
    }

    private func legend(here: Bool, note: Bool, read: Bool, marks: Bool) -> some View {
        HStack(spacing: 14) {
            if here {
                Label { Text("reading now") } icon: { RoundedRectangle(cornerRadius: 2).fill(Self.green(scheme)).frame(width: 10, height: 10) }
                Label { Text("last read") } icon: { RoundedRectangle(cornerRadius: 2).strokeBorder(Self.green(scheme), lineWidth: 2).frame(width: 10, height: 10) }
            }
            if note { Label { Text("note") } icon: { Circle().fill(Self.gold(scheme)).frame(width: 6, height: 6) } }
            if read { Label { Text("read") } icon: { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Self.green(scheme)) } }
            if marks { Label { Text("highlight") } icon: { Capsule().fill(Self.gold(scheme)).frame(width: 12, height: 3) } }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    /// Text that names no book: Search the Bible, and NASB's section headings holding the words.
    private func searchResults(_ words: String) -> some View {
        List {
            Button { search(words) } label: {
                Label("Search the Bible for “\(words)”", systemImage: "magnifyingglass")
            }
            let found = foundSections(words)
            if !found.isEmpty {
                Section("Sections") {
                    ForEach(found) { s in sectionRow(s, showBook: true) }
                }
            }
        }
        .listStyle(.plain)
    }

    // MARK: The line at the foot

    private func footer(_ stage: PassagePicking.Stage) -> some View {
        Group {
            switch stage {
            case .problem(let message):
                Text(message).foregroundStyle(.red)
            case .search(let words):
                Text("Return searches the Bible for “\(words)”").foregroundStyle(.secondary)
            case .books(let found):
                if case .book(let name)? = hovered { Text(bookLine(name)) }
                else if let first = found.first, !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("Return: \(first)").foregroundStyle(.secondary)
                } else { Text("Pick a book, or type one: “hag 2:7”, “jn 3”, “1 cor 13”").foregroundStyle(.secondary) }
            case .chapters(let book, let typed):
                let n: Int? = if case .chapter(let c)? = hovered { c } else { typed }
                if let n { Text(chapterLine(book, n, sections(book), last: model.lastChapters[book])) }
                else {
                    #if os(macOS)
                    Text("Return opens \(book) 1 · click a chapter for its verses").foregroundStyle(.secondary)
                    #else
                    Text("Return opens \(book) 1 · tap a chapter for its verses").foregroundStyle(.secondary)
                    #endif
                }
            case .verses(let book, let chapter, let typed):
                let v: Int? = if case .verse(let n)? = hovered { n } else { typed?.lowerBound }
                if let v, let words = verseTexts(book, chapter)[v] {
                    (Text("\(chapter):\(v)  ").bold().foregroundColor(Self.green(scheme)) + Text(words))
                } else {
                    Text("Return opens \(book) \(chapter) · tap a verse to go to it").foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .lineLimit(2)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
        // A number read as a verse here can still be searched for, as it was before (W1-10).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let typed = text.trimmingCharacters(in: .whitespaces)
            if resolved != text, !typed.isEmpty {
                Button { search(typed) } label: {
                    Label("Search the Bible for “\(typed)”", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .background(.bar)
                .accessibilityIdentifier("picker.searchNumber")
            }
        }
    }

    private func hover(_ thing: Hovered, _ inside: Bool) {
        if inside { hovered = thing } else if hovered == thing { hovered = nil }
    }

    // MARK: Contents, Recent, Bookmarks

    /// NASB's section headings for the book typed or tapped (else the one being read), chapter by
    /// chapter; for words, the headings holding them anywhere in the Bible.
    @ViewBuilder private func contents(_ stage: PassagePicking.Stage) -> some View {
        switch stage {
        case .search(let words):
            List {
                let found = foundSections(words)
                if found.isEmpty { Text("No section heading holds “\(words)”.").foregroundStyle(.secondary) }
                ForEach(found) { s in sectionRow(s, showBook: true) }
            }
            .listStyle(.plain)
        default:
            let book: String = switch stage {
            case .chapters(let b, _), .verses(let b, _, _): b
            default: model.location.book
            }
            let all = sections(book)
            let chapters = Dictionary(grouping: all, by: \.chapter)
            ScrollViewReader { proxy in
                List {
                    if all.isEmpty {
                        Text(model.reference.hasNasbNotes ? "\(book) has no section headings here."
                             : "Section headings come from NASB’s notes (nasb95-notes.sqlite3), which aren’t on this device yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(chapters.keys.sorted(), id: \.self) { n in
                        Section {
                            ForEach(chapters[n] ?? []) { s in sectionRow(s, showBook: false) }
                        } header: {
                            Text("\(book) \(n)").foregroundStyle(model.location.book == book && model.location.chapter == n ? Self.green(scheme) : Color.secondary)
                        }
                        .id(n)
                    }
                }
                .listStyle(.plain)
                .onAppear {
                    let n = model.location.book == book ? model.location.chapter : model.lastChapters[book]
                    if let n, chapters[n] != nil { proxy.scrollTo(n, anchor: .top) }
                }
            }
        }
    }

    private func sectionRow(_ s: PassagePicking.Section, showBook: Bool) -> some View {
        Button { model.open(PassageRef(book: s.book, chapter: s.chapter, verse: s.verse)) } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(s.title).foregroundStyle(.primary)
                Spacer()
                Text(showBook ? s.reference : "\(s.chapter):\(s.verse)").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var recentList: some View {
        // This device's chapters, then what the other devices read lately (ReadingAcrossDevices.swift).
        let elsewhere = model.recentElsewhere(most: 10)
        return List {
            Section(elsewhere.isEmpty ? "" : "On this \(Device.name)") {
                if model.recent.isEmpty { Text("Chapters you read show here.").foregroundStyle(.secondary) }
                ForEach(model.recent, id: \.self) { r in
                    // At the line it was left at (W1-09).
                    Button {
                        model.pickingPassage = false
                        model.jump(to: r, resuming: true)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(r.book) \(r.chapter)").fontWeight(r == model.location ? .semibold : .regular)
                            let titles = sections(r.book).filter { $0.chapter == r.chapter }.map(\.title)
                            if !titles.isEmpty { Text(titles.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !elsewhere.isEmpty {
                Section("On your other devices") {
                    ForEach(elsewhere, id: \.uid) { visit in
                        Button { model.open(visit.ref) } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Text(visit.reference)
                                Spacer()
                                Text("\(Device.phrase(visit.device)) · \(ReadingAcross.when(visit.visitedAt))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private var bookmarkList: some View {
        List {
            let marks = model.bookmarks()
            if marks.isEmpty { Text("Bookmark a chapter or verses (⌘D) to keep them here.").foregroundStyle(.secondary) }
            ForEach(marks, id: \.uid) { b in
                let place = "\(b.book) \(b.chapter)" + (b.start.map { ":\($0)" } ?? "") + ((b.end != nil && b.end != b.start) ? "–\(b.end!)" : "")
                Button {
                    model.open(PassageRef(book: b.book, chapter: b.chapter, verse: b.start, endVerse: b.end == b.start ? nil : b.end))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.label.isEmpty ? place : b.label)
                        if !b.label.isEmpty { Text(place).font(.caption).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Taken off by its uid (never an index into a list that re-sorts; W1-64), Browse's own words.
                .contextMenu {
                    Button("Remove bookmark", systemImage: "bookmark.slash", role: .destructive) { [uid = b.uid] in model.removeBookmark(uid) }
                }
                .swipeActions {
                    Button("Remove bookmark", systemImage: "bookmark.slash", role: .destructive) { [uid = b.uid] in model.removeBookmark(uid) }
                }
            }
        }
        .listStyle(.plain)
    }

    // MARK: What the grids mark

    private func hashes() -> [String: String] {
        if let h = cache.hashes { return h }
        let h = model.library.hashes()
        cache.hashes = h
        return h
    }

    private func sections(_ book: String) -> [PassagePicking.Section] {
        if let s = cache.sections[book] { return s }
        let s = model.reference.sections(book: book, hashes: hashes())
        cache.sections[book] = s
        return s
    }

    private func foundSections(_ words: String) -> [PassagePicking.Section] {
        if let f = cache.found, f.text == words { return f.sections }
        let order = model.bookOrder
        let found = model.reference.findSections(words, hashes: hashes())
            .sorted { (order[$0.book] ?? 99, $0.chapter, $0.verse) < (order[$1.book] ?? 99, $1.chapter, $1.verse) }
        cache.found = (words, found)
        return found
    }

    private func verseTexts(_ book: String, _ chapter: Int) -> [Int: String] {
        let key = "\(book) \(chapter)"
        if let v = cache.verses, v.key == key { return v.text }
        var text: [Int: String] = [:]
        for verse in model.library.chapter(book, chapter)?.verses ?? [] { text[verse.number] = verse.text }
        cache.verses = (key, text)
        return text
    }

    /// The verses your live notes are on, by chapter.
    private func noteVerses(_ book: String) -> [Int: Set<Int>] {
        _ = model.revision
        var found: [Int: Set<Int>] = [:]
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        for note in model.actions.fetch(Note.self, #Predicate { $0.book == book && $0.deletedAt == nil && $0.resource == studyBibleID }) where note.end >= note.start {
            for number in note.chapter...max(note.chapter, note.endChapter ?? note.chapter) {
                guard let chapter = model.library.chapter(book, number), let a = note.anchor.projected(in: chapter), a.start <= a.end else { continue }
                found[number, default: []].formUnion(a.start...a.end)
            }
        }
        return found
    }

    /// Each highlighted verse's colour (the first mark's).
    private func markColors(_ book: String, _ chapter: Int) -> [Int: String] {
        _ = model.revision
        var found: [Int: String] = [:]
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        for mark in model.actions.liveMarks(#Predicate { $0.book == book && $0.chapter == chapter && $0.resource == studyBibleID }) where mark.end >= mark.start {
            for v in mark.start...mark.end where found[v] == nil { found[v] = mark.color }
        }
        return found
    }

    /// Chapters in your reading log, any day.
    private func readChapters(_ book: String) -> Set<Int> {
        _ = model.revision
        return Set(model.actions.readDays().keys.compactMap { key -> Int? in
            let parts = key.split(separator: "|")
            return parts.count == 2 && parts[0] == book ? Int(parts[1]) : nil
        })
    }

    // MARK: Colours

    /// The five group colours, as Logos's: olive, teal, brown, green, plum.
    static func shade(_ index: Int?, _ scheme: ColorScheme) -> Color {
        let shades: [(light: String, dark: String)] = [
            ("#ebe4bd", "#4a4626"), ("#cfe4e2", "#23403e"), ("#f0dccb", "#54392a"), ("#d8e8d0", "#2d472b"), ("#efd6df", "#4b2a39"),
        ]
        guard let index, shades.indices.contains(index) else { return Color.secondary.opacity(0.15) }
        return Color(hex: scheme == .dark ? shades[index].dark : shades[index].light)
    }

    #if os(macOS)
    static let paper = Theme.page
    #else
    static let paper = Theme.page
    #endif

    /// The binding's accent (lane Binding).
    static func green(_ scheme: ColorScheme) -> Color {
        let accent = LookChoice.shared.currentBinding.accent
        return Color(hex: scheme == .dark ? accent.dark : accent.light)
    }
    static func gold(_ scheme: ColorScheme) -> Color { Color(hex: scheme == .dark ? "#e3c25a" : "#b08800") }
}

/// A chapter or verse number in the grid: filled where you are, ringed for what's typed (or the
/// chapter last read), a dot for a note, a tick for a chapter read, a bar in a highlight's colour.
private struct NumberCell: View {
    var number: Int
    var height: CGFloat
    var filled: Bool
    var ringed: Bool
    var note: Bool
    var read: Bool
    var mark: String? = nil
    var scheme: ColorScheme

    var body: some View {
        let green = PassagePicker.green(scheme)
        Text("\(number)")
            .font(.system(size: 15, weight: filled ? .semibold : .regular).monospacedDigit())
            .foregroundStyle(filled ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(filled ? green : Color.secondary.opacity(scheme == .dark ? 0.18 : 0.1))
            .overlay(Rectangle().strokeBorder(green, lineWidth: ringed ? 2 : 0))
            .overlay(alignment: .topTrailing) {
                if note { Circle().fill(PassagePicker.gold(scheme)).frame(width: 6, height: 6).padding(4) }
            }
            .overlay(alignment: .topLeading) {
                if read { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(filled ? Color.white : green).padding(4) }
            }
            .overlay(alignment: .bottom) {
                if let mark {
                    let ink = ChapterLayout.inkColors[mark] ?? ChapterLayout.inkColors["gold"]!
                    Capsule().fill(Color(hex: scheme == .dark ? ink.dark : ink.light)).frame(width: 14, height: 3).padding(.bottom, 5)
                }
            }
            .contentShape(Rectangle())
    }
}
