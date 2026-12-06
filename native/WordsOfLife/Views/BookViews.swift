import SwiftUI

/// The classic books (Books.swift): a Books tab on the selected verses (the sections citing
/// them, book by book), the books to browse and search in the library's sheet, and a reader with
/// each book's contents, a section's paragraphs (its Scripture opening in the reader), and the
/// sections before and after.

/// The Books tab: the sections citing these verses, book by book, each opening at the paragraph.
struct BooksTab: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    @State private var more: Set<String> = []

    var body: some View {
        let found = model.classicBooks.forPassage(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                  most: 40)
        if found.isEmpty {
            Text("No classic book here cites these verses.").font(.caption).foregroundStyle(.secondary)
        }
        ForEach(found) { group in
            let shown = more.contains(group.book.id) ? group.hits : Array(group.hits.prefix(4))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(group.book.title).font(.caption.weight(.semibold))
                    Text(group.book.author).font(.caption).foregroundStyle(.secondary)
                    Text("\(group.total)").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(shown) { hit in
                    Button { model.openClassic(group.book.id, ord: hit.section.order, block: hit.para) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(hit.section.title).font(.callout).multilineTextAlignment(.leading)
                            if !hit.path.isEmpty || hit.inNote {
                                Text(hit.path.joined(separator: " › ") + (hit.inNote ? (hit.path.isEmpty ? "" : " · ") + "in a footnote" : ""))
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if group.hits.count > shown.count || group.total > group.hits.count {
                    Button(group.hits.count > shown.count ? "All \(group.total)" : "The first \(group.hits.count) of \(group.total)") {
                        more.insert(group.book.id)
                    }
                    .font(.caption).buttonStyle(.borderless)
                    .disabled(group.hits.count <= shown.count)
                }
            }
            .padding(.top, 4)
        }
        Attribution(Books.attribution)
    }
}

/// The books in the library's sheet: by group, with search across all of them.
struct BooksPage: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var searched = ""
    /// The search's answer, found after a pause on a worker (lane speed-audit, fix 6: the search
    /// ran in the body, at every redraw).
    @State private var found: LatestSearch.Phase<[Books.Found]>?

    var body: some View {
        let books = model.classicBooks.books()
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Classic books", subtitle: "Calvin, Hodge, Owen, Edwards, Edersheim, Josephus, Philo, the Early Church Fathers and more: public-domain works, some in editions free for personal study. Select verses for the books that cite them (the Books tab).")
            TextField("Search the books: words, or \"a phrase\"", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { searched = query }
            if case .looking? = found {
                ProgressView().controlSize(.small)
            } else if case .found(let found)? = found, !searched.trimmingCharacters(in: .whitespaces).isEmpty {
                PageSection(title: "Found", count: found.count) {
                    if found.isEmpty { Text("Nothing in the books has those words.").font(.caption).foregroundStyle(.secondary) }
                    ForEach(found) { f in
                        PushLink(value: OpenLibrary.Page.book(f.book.id, section: f.section.id, at: f.at)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.section.title).font(.callout.weight(.semibold))
                                Text("\(f.book.title) · \(f.book.author)").font(.caption2).foregroundStyle(.secondary)
                                if !f.snippet.isEmpty { Text(f.snippet).font(.reading(13)).lineLimit(3) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            ForEach(Books.groups, id: \.self) { group in
                let here = books.filter { $0.group == group }
                if !here.isEmpty {
                    PageSection(title: group, count: here.count) {
                        ForEach(here) { book in
                            PushLink(value: OpenLibrary.Page.book(book.id, section: nil, at: nil)) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(book.title).font(.callout.weight(.semibold))
                                    Text("\(book.author) · \(book.written) · \(book.words.formatted()) words")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Attribution(Books.attribution)
        }
        // The search after a pause, on a worker (a reader of its own: the window's keeps a cache).
        .task(id: searched) {
            let text = searched.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { found = nil; return }
            let folder = ReferenceData.folder
            await LatestSearch.run(after: .milliseconds(150), { await LatestSearch.onWorker { Books(folder: folder).search(text) } }, show: { found = $0 })
        }
    }
}

/// A book: its title page and contents, or one section to read (opened at a paragraph), with the
/// sections inside it and those before and after.
struct BookPage: View {
    @Environment(AppModel.self) private var model
    let bookID: String
    let sectionID: Int?
    let at: Int?
    let close: () -> Void
    var scroll: (String) -> Void = { _ in }

    var body: some View {
        if let id = sectionID, let section = model.classicBooks.section(id) {
            reader(section)
        } else if let book = model.classicBooks.book(bookID) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.author).font(.caption).foregroundStyle(Theme.accent)
                    Text(book.title).font(.reading(26))
                    Text("\(book.written) · \(book.words.formatted()) words · \(book.refs.formatted()) Scripture references")
                        .font(.caption).foregroundStyle(.secondary)
                    Button {
                        close()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.openBook(Reading.BookID(kind: .classic, id: book.id)) }
                    } label: { Label("Read in the reader", systemImage: "book") }
                    .font(.caption).buttonStyle(.borderless)
                }
                Contents(book: book.id, parent: nil)
                Attribution("\(book.title): \(book.licence).")
            }
        } else {
            Text("That book isn’t on this device.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func reader(_ section: Books.Section) -> some View {
        let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
        VStack(alignment: .leading, spacing: 12) {
            // Where it is: the book, then each section above it.
            FlowLayout(spacing: 4) {
                PushLink(value: OpenLibrary.Page.book(section.book.id, section: nil, at: nil)) { Text(section.book.title) }
                ForEach(section.path.filter { $0.title != section.book.title }) { p in
                    Text("›").foregroundStyle(.secondary)
                    PushLink(value: OpenLibrary.Page.book(section.book.id, section: p.id, at: nil)) { Text(p.title) }
                }
            }
            .font(.caption).buttonStyle(.borderless)
            Text(section.row.title).font(.reading(24))
            HStack(spacing: 14) {
                Button {
                    close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.openClassic(section.book.id, ord: section.row.order, block: at) }
                } label: { Label("Read in the reader", systemImage: "book") }
                Button {
                    close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        model.openClassic(section.book.id, ord: section.row.order, block: at, placement: .beside)
                    }
                } label: { Label("Open in a New Tile", systemImage: "rectangle.split.2x1") }
            }
            .font(.caption).buttonStyle(.borderless)
            .help("Read it with notes and highlights, its references going to the Bible")
            if section.row.children > 0 {
                Contents(book: section.book.id, parent: section.row.id)
            }
            if !section.blocks.isEmpty {
                Divider()
                // The section's page built once, its chapter form too, and each block's paragraph
                // looked up (it was built again and searched for every block, O(blocks²); lane
                // speed-audit, fix 5).
                let page = model.shelf.page(Reading.PageID(book: Reading.BookID(kind: .classic, id: section.book.id), key: section.book.id, number: section.row.order + 1))
                let chapter = page?.asChapter
                let paragraphs = page?.paragraphByBlock ?? [:]
                ForEach(Books.shown(section.blocks, title: section.row.title), id: \.offset) { i, block in
                    VStack(alignment: .leading, spacing: 4) {
                        SermonBlockView(block: block, books: books, marked: i == at)
                        if let page, let chapter, let n = paragraphs[i],
                           let anchor = try? StudyActions.anchor(in: chapter, start: n, end: n, resource: page.id.book.resource) {
                            KeepClippingButton(words: block.plain, source: ClippingSource(resource: anchor.resource, title: section.book.title, author: section.book.author, place: section.row.title, anchor: anchor))
                        }
                    }.id("para-\(i)")
                }
                .environment(\.openURL, OpenURLAction { url in
                    guard let passage = VaultText.passage(from: url) else { return .systemAction }
                    close()
                    model.show(passage)
                    return .handled
                })
                .passageGo { close(); model.show($0.passage) }
            }
            Divider()
            HStack {
                if let previous = section.previous {
                    PushLink(value: OpenLibrary.Page.book(section.book.id, section: previous.id, at: nil)) {
                        Label(previous.title, systemImage: "chevron.left")
                    }
                }
                Spacer()
                if let next = section.next {
                    PushLink(value: OpenLibrary.Page.book(section.book.id, section: next.id, at: nil)) {
                        Text(next.title) + Text(" ") + Text(Image(systemName: "chevron.right"))
                    }
                }
            }
            .font(.caption).buttonStyle(.borderless)
            Attribution("\(section.book.title), \(section.book.author) (\(section.book.written)): \(section.book.licence).")
        }
        .onAppear { if let at { scroll("para-\(at)") } }
    }
}

/// A book's contents, or a section's, one level at a time (the Fathers run to 20,000 sections).
struct Contents: View {
    @Environment(AppModel.self) private var model
    let book: String
    let parent: Int?

    var body: some View {
        let rows = model.classicBooks.children(book: book, parent: parent)
        if !rows.isEmpty {
            PageSection(title: "Contents", count: rows.count) {
                ForEach(rows) { row in
                    PushLink(value: OpenLibrary.Page.book(book, section: row.id, at: nil)) {
                        HStack {
                            Text(row.title).multilineTextAlignment(.leading)
                            Spacer()
                            if row.children > 0 {
                                Text("\(row.children)").font(.caption2).foregroundStyle(.secondary)
                            } else if row.words > 0 {
                                Text("\(row.words.formatted()) words").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                }
            }
        }
    }
}
