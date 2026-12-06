import PDFKit
import SwiftUI

// The scanned books (Model/Facsimiles.swift; docs/native-plan.md decision 69), read in PDFKit's
// own view on the Mac, iPhone and iPad: the page as printed, pinch (or trackpad) to zoom, the
// pages as thumbnails, the printed contents (and Charles's chapters, Moulton–Milligan's Greek
// words), a printed page or § to go to, and a search of the scan's own text layer where it has one.

/// The PDF view and its document, shared by the page, the thumbnails and the search.
@MainActor @Observable
final class FacsimileHost {
    @ObservationIgnored let view = PDFView()
    let document: PDFDocument?
    private(set) var page = 0
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(url: URL?, start: Int?) {
        document = url.flatMap(PDFDocument.init(url:))
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        #if os(iOS)
        view.backgroundColor = .secondarySystemBackground
        #endif
        if let start {
            go(start)
            settling = start
        }
        observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let current = self.view.currentPage, let document = self.document else { return }
                self.page = document.index(for: current)
            }
        }
    }

    /// The page it opened at, gone to again once the view is in its window.
    @ObservationIgnored private var settling: Int?

    /// The page it opened at has been gone to (PDFKit reports page 0 until then): only now is the
    /// page worth keeping as a reading place (the data-safety review, lane BOOK).
    private(set) var settled = false

    func settle() async {
        defer { settled = true }
        guard let start = settling else { return }
        for wait in [150, 400, 800] {
            try? await Task.sleep(for: .milliseconds(wait))
            if page != start || view.currentPage.flatMap({ document?.index(for: $0) }) != start { go(start) }
        }
        settling = nil
    }

    /// Opens at a page as `init(start:)` does, once the reader has looked up where it was read.
    func open(at index: Int) {
        go(index)
        settling = index
    }

    func go(_ index: Int) {
        guard let document, let target = document.page(at: max(0, min(index, document.pageCount - 1))) else { return }
        view.go(to: target)
        page = document.index(for: target)
    }

    func zoom(_ factor: CGFloat) {
        view.autoScales = false
        view.scaleFactor = max(view.minScaleFactor, min(view.maxScaleFactor, view.scaleFactor * factor))
    }

    func fit() { view.autoScales = true }

    struct Found: Identifiable {
        let id: Int
        let page: Int
        let snippet: String
        let selection: PDFSelection
    }

    /// The scan's own text layer searched (its OCR: it misreads, Greek and Hebrew most).
    func search(_ text: String, most: Int = 200) -> [Found] {
        guard let document, text.count >= 2 else { return [] }
        let found = document.findString(text, withOptions: [.caseInsensitive, .diacriticInsensitive])
        return found.prefix(most).enumerated().compactMap { n, selection in
            guard let page = selection.pages.first else { return nil }
            let context = selection.copy() as? PDFSelection
            context?.extendForLineBoundaries()
            let snippet = (context?.string ?? selection.string ?? "").replacingOccurrences(of: "\n", with: " ")
            return Found(id: n, page: document.index(for: page), snippet: String(snippet.prefix(160)), selection: selection)
        }
    }

    func show(_ found: Found) {
        view.go(to: found.selection)
        view.setCurrentSelection(found.selection, animate: true)
        page = found.page
    }
}

#if os(macOS)
struct FacsimilePDFView: NSViewRepresentable {
    let host: FacsimileHost
    func makeNSView(context: Context) -> PDFView { host.view }
    func updateNSView(_ view: PDFView, context: Context) {}
}

struct FacsimileThumbnails: NSViewRepresentable {
    let host: FacsimileHost
    func makeNSView(context: Context) -> PDFThumbnailView {
        let thumbnails = PDFThumbnailView()
        thumbnails.pdfView = host.view
        thumbnails.thumbnailSize = CGSize(width: 96, height: 136)
        return thumbnails
    }
    func updateNSView(_ view: PDFThumbnailView, context: Context) {}
}
#else
struct FacsimilePDFView: UIViewRepresentable {
    let host: FacsimileHost
    func makeUIView(context: Context) -> PDFView { host.view }
    func updateUIView(_ view: PDFView, context: Context) {}
}

struct FacsimileThumbnails: UIViewRepresentable {
    let host: FacsimileHost
    func makeUIView(context: Context) -> PDFThumbnailView {
        let thumbnails = PDFThumbnailView()
        thumbnails.pdfView = host.view
        thumbnails.layoutMode = .vertical
        thumbnails.thumbnailSize = CGSize(width: 96, height: 136)
        thumbnails.backgroundColor = .clear
        return thumbnails
    }
    func updateUIView(_ view: PDFThumbnailView, context: Context) {}
}
#endif

/// Opens the scanned books where a window's model asks (the sidebar, the library, a word study):
/// a sheet on the Mac, the whole screen on iPhone and iPad.
struct FacsimilePresenter: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        #if os(macOS)
        content.sheet(item: $model.facsimileSheet) { FacsimileSheet(target: $0) }
        #else
        content.fullScreenCover(item: $model.facsimileSheet) { FacsimileSheet(target: $0) }
        #endif
    }
}

struct FacsimileSheet: View {
    @Environment(\.dismiss) private var dismiss
    let target: FacsimileTarget

    var body: some View {
        NavigationStack {
            if let id = target.facsimile, let work = Facsimiles.shared.work(id) {
                FacsimileReader(work: work, start: target.page, close: { dismiss() })
            } else {
                FacsimileShelf(close: { dismiss() })
            }
        }
        .sheetSize(minWidth: 980, minHeight: 760)
    }
}

/// The scanned books, each with what it opens by and its licence.
struct FacsimileShelf: View {
    let close: () -> Void

    var body: some View {
        let facsimiles = Facsimiles.shared
        List {
            Section {
                Text("Scanned books, kept as their printed pages. Their own text layers are the scans’ OCR: searched, never shown as checked text.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(facsimiles.works()) { work in
                NavigationLink {
                    FacsimileReader(work: work, start: nil, close: close)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(work.title).font(.reading(17))
                        Text("\(work.author) · \(work.edition)").font(.caption).foregroundStyle(.secondary)
                        Text(work.about).font(.study(13))
                        Text("\(work.pages) pages · opens by \(work.opens) · \(megabytes(work.bytes))"
                             + (work.searchable ? "" : " · page images, not searchable")
                             + (facsimiles.url(of: work) == nil ? " · not on this device yet" : ""))
                            .font(.caption2).foregroundStyle(.secondary)
                        Text(work.licence).font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Facsimiles")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
    }
}

/// One scanned book: its pages, and beside them its contents, thumbnails or a search.
struct FacsimileReader: View {
    @Environment(AppModel.self) private var model
    let work: Facsimiles.Work
    let close: () -> Void
    /// The page it was asked to open at (a word study's place); nil opens where it was last read.
    private let asked: Int?
    @State private var host: FacsimileHost
    @State private var pane = Pane.contents
    @State private var typed = ""
    @State private var missed = false
    @State private var showsSide = true
    /// iPhone (and a narrow window): contents, pages and search in a sheet over the page.
    @State private var showsPanel = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    private let labels: [Int: String]

    enum Pane: String, CaseIterable, Identifiable {
        case contents = "Contents", pages = "Pages", search = "Search"
        var id: String { rawValue }
    }

    init(work: Facsimiles.Work, start: Int?, close: @escaping () -> Void) {
        self.work = work
        self.close = close
        asked = start
        _host = State(initialValue: FacsimileHost(url: Facsimiles.shared.url(of: work), start: start))
        labels = Facsimiles.shared.labels(work.id)
    }

    var body: some View {
        Group {
            if host.document == nil {
                ContentUnavailableView("\(work.short) isn’t on this device yet", systemImage: "icloud.and.arrow.down",
                                       description: Text("The scans come from the Mac with the library, through iCloud Drive (\(megabytes(work.bytes))). Open Words of Life on the Mac, then reopen it here once they’ve come."))
            } else if sizeClass == .compact {
                pdf.sheet(isPresented: $showsPanel) {
                    NavigationStack { side.navigationTitle(work.short).toolbar { Button("Done") { showsPanel = false } } }
                        .presentationDetents([.medium, .large])
                }
            } else {
                HStack(spacing: 0) {
                    if showsSide {
                        side.frame(width: 300)
                        Divider()
                    }
                    pdf
                }
            }
        }
        .navigationTitle(work.short)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) }
            ToolbarItemGroup { controls }
        }
        #else
        // The Mac window has no toolbar row (decision 118): the reader's own bar, in a tile or a sheet.
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 12) {
                controls
                Spacer(minLength: 8)
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12).frame(height: 34)
            .background(Theme.deskStyle)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
        }
        #endif
        // Where it was last read on any device, its reading place (lane BOOK, W1-29); PDFKit's view
        // on iPhone and iPad goes to a page only once it's laid out in its window.
        .task {
            if asked == nil, let place = model.facsimileStart(work.id, asked: nil), let count = host.document?.pageCount, count > 0 {
                host.open(at: min(max(0, place), count - 1))
            }
            await host.settle()
        }
        // The page kept as its reading place once it has settled for a moment, not every page
        // scrolled past (a place is a synced row).
        .task(id: host.page) {
            guard host.document != nil, host.settled else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            model.rememberFacsimilePage(work.id, page: host.page, label: labels[host.page].map { "p. \($0)" } ?? "scan page \(host.page + 1)")
        }
    }

    /// Contents, the page to go to, and the size: the toolbar's on the iPad, the bar's on the Mac.
    @ViewBuilder private var controls: some View {
        Button { if sizeClass == .compact { showsPanel.toggle() } else { showsSide.toggle() } } label: { Label("Contents", systemImage: "sidebar.left") }
            .help("Contents, pages and search")
        goField
        Button { host.zoom(1 / 1.25) } label: { Label("Smaller", systemImage: "minus.magnifyingglass") }
        Button { host.fit() } label: { Label("Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") }
            .help("Fit the page to the window")
        Button { host.zoom(1.25) } label: { Label("Larger", systemImage: "plus.magnifyingglass") }
    }

    private var pdf: some View {
        VStack(spacing: 0) {
            FacsimilePDFView(host: host)
            HStack(spacing: 8) {
                Text(pageLabel(host.page)).font(.caption.monospacedDigit())
                Spacer()
                Text(work.licence).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(work.licence)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.bar)
        }
    }

    /// A printed page, a §, or (Charles) a work and chapter.
    private var goField: some View {
        TextField(placeholder, text: $typed)
            .textFieldStyle(.roundedBorder)
            .frame(width: 170)
            .onSubmit {
                if let place = Facsimiles.shared.find(work.id, typed) {
                    host.go(place.page)
                    missed = false
                } else {
                    missed = true
                }
            }
            .foregroundStyle(missed ? Color.orange : Color.primary)
            .help(placeholder + ": Return goes there")
    }

    private var placeholder: String {
        switch work.id {
        case "charles-pseudepigrapha": "Page, or 1 Enoch 6"
        case "gesenius-kautzsch-cowley": "Page, or § 52"
        case "trench-synonyms": "Page, or § xii"
        default: "Page"
        }
    }

    private func pageLabel(_ page: Int) -> String {
        let printed = labels[page].map { "p. \($0)" } ?? "an unnumbered page"
        return "\(printed) · scan page \(page + 1) of \(host.document?.pageCount ?? work.pages)"
    }

    private var side: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $pane) {
                ForEach(Pane.allCases.filter { $0 != .search || work.searchable }) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            switch pane {
            case .contents: FacsimileContents(work: work, host: host, labels: labels, done: { showsPanel = false })
            case .pages: FacsimileThumbnails(host: host)
            case .search: FacsimileSearch(host: host, labels: labels, done: { showsPanel = false })
            }
        }
    }
}

/// The contents as printed (indented by depth); Charles's works open on to their chapters, and
/// Moulton–Milligan takes a Greek word.
struct FacsimileContents: View {
    let work: Facsimiles.Work
    let host: FacsimileHost
    let labels: [Int: String]
    let done: () -> Void
    @State private var word = ""
    @State private var open: Set<String> = []

    var body: some View {
        let facsimiles = Facsimiles.shared
        List {
            if work.id == "moulton-milligan" {
                Section {
                    TextField("A Greek word, e.g. λόγος", text: $word).textFieldStyle(.roundedBorder)
                    ForEach(matches(word), id: \.id) { place in
                        row(place.title, page: place, note: place.certain ? nil : "where it falls alphabetically")
                    }
                }
            }
            ForEach(facsimiles.contents(work.id)) { place in
                let opens = work.id == "charles-pseudepigrapha" && !place.key.isEmpty && !place.key.contains(" ")
                let chapters = opens ? facsimiles.chapters(of: place.key) : []
                if !chapters.isEmpty {
                    DisclosureGroup(isExpanded: Binding(get: { open.contains(place.key) }, set: { if $0 { open.insert(place.key) } else { open.remove(place.key) } })) {
                        FlowLayout {
                            ForEach(chapters) { c in
                                Button(c.key.split(separator: " ").last.map(String.init) ?? "") {
                                    host.go(c.page)
                                    done()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(c.certain ? "\(c.title), \(c.pageLabel(facsimiles))" : "\(c.title): about \(c.pageLabel(facsimiles)) (no running head shows where it starts)")
                            }
                        }
                    } label: {
                        row(place.title, page: place, depth: place.depth)
                    }
                } else {
                    row(place.title, page: place, depth: place.depth)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ title: String, page: Facsimiles.Place, depth: Int = 0, note: String? = nil) -> some View {
        Button {
            host.go(page.page)
            done()
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(depth == 0 ? .callout.weight(.semibold) : .callout)
                    .foregroundStyle(host.page == page.page ? Theme.accent : Color.primary)
                    .lineLimit(3)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(page.printed.isEmpty ? "" : page.printed).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if let note { Text(note).font(.caption2).foregroundStyle(.tertiary) }
                }
            }
            .padding(.leading, CGFloat(max(0, depth - 1)) * 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func matches(_ typed: String) -> [Facsimiles.Place] {
        let key = Facsimiles.plainGreek(typed)
        guard key.count >= 2 else { return [] }
        return Facsimiles.shared.places(lemmaStartingWith: key, in: work.id, most: 12)
    }
}

/// The scan's own text searched, a result opening at its words.
struct FacsimileSearch: View {
    let host: FacsimileHost
    let labels: [Int: String]
    let done: () -> Void
    @State private var text = ""
    @State private var results: [FacsimileHost.Found] = []
    @State private var searched = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Words in the scan", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    results = host.search(text)
                    searched = text
                }
                .padding(.horizontal, 10)
            Text("The scan’s own text (OCR) is searched: it misreads, Greek and Hebrew most, so a word can be missed.")
                .font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 10)
            List(results) { found in
                Button {
                    host.show(found)
                    done()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(labels[found.page].map { "p. \($0)" } ?? "scan page \(found.page + 1)").font(.caption.bold()).foregroundStyle(Theme.accent)
                        Text(found.snippet).font(.caption).lineLimit(3)
                    }
                }
                .buttonStyle(.plain)
            }
            .overlay { if !searched.isEmpty && results.isEmpty { Text("Not found in the scan’s text").foregroundStyle(.secondary) } }
        }
    }
}

/// In a word study: the scanned lexicons on the word (Moulton–Milligan's entry, Trench's group of
/// synonyms) and, for a Hebrew verb, Gesenius's §§ on its stem and form.
struct FacsimileWordSection: View {
    @Environment(AppModel.self) private var model
    let strong: String
    /// The word's grammar where it was chosen ("HVpw3ms"), for Gesenius.
    var code: String?
    let close: () -> Void

    var body: some View {
        let facsimiles = Facsimiles.shared
        let places = facsimiles.places(strong: strong).filter { $0.certain || $0.last - $0.page <= 1 }
        let sections = (code.map(Facsimiles.gkcSections(forCode:)) ?? []).compactMap { facsimiles.section("gesenius-kautzsch-cowley", $0) }
        if !places.isEmpty || !sections.isEmpty {
            Section("Facsimiles") {
                ForEach(places) { place in
                    let work = facsimiles.work(place.facsimile)
                    open(place, title: work?.short ?? place.facsimile,
                         detail: place.facsimile == "trench-synonyms" ? facsimiles.contents(place.facsimile).first { $0.page == place.page && $0.key != "" }?.title ?? place.title : place.title,
                         note: place.certain ? nil : "found by where it falls alphabetically, not by its heading: look a page either side")
                }
                ForEach(sections) { place in
                    open(place, title: "Gesenius–Kautzsch–Cowley", detail: place.title, note: nil)
                }
                Text("Scanned pages (public domain); opens at the page.").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func open(_ place: Facsimiles.Place, title: String, detail: String, note: String?) -> some View {
        Button {
            let target = FacsimileTarget(facsimile: place.facsimile, page: place.page)
            if Device.isPhone {
                close()
                // Once the word study's sheet has gone, so the scan's can open.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.facsimileOpening = target }
            } else {
                // Its tab beside the word study's (lane Every tab).
                model.facsimileOpening = target
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.callout.weight(.semibold))
                    Spacer()
                    Text(place.pageLabel(Facsimiles.shared)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let note { Text(note).font(.caption2).foregroundStyle(.orange) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
