import SwiftUI

/// Books outside the 66 (decision 73; lane notes-outside-the-66): the Apocrypha and the
/// Septuagint's own books, listed in groups with where each stands in the canons and the texts that
/// have it. A text's name opens that book in that text in the books' reader (Reading.Kind.otherBook),
/// a chapter a page, with notes, highlights and the Pen as any book; two texts side by side are two
/// book tabs in tiles. Each verse is at the KJV Apocrypha's numbering, a text's own number shown
/// where it differs.
struct OtherBooksPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let books = model.openLibrary.otherBooks()
        let groups = OpenLibrary.grouped(books, id: \.group, groups: Dictionary(uniqueKeysWithValues: Self.groupOrder.enumerated().map {
            ($0.element, (name: $0.element, order: $0.offset))
        }))
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Books outside the 66",
                       subtitle: "The Apocrypha and the Septuagint’s own books, in the KJV, the Douay–Rheims, the Vulgate and Brenton’s "
                           + "Septuagint. None is in the Hebrew Bible or the Protestant canon; where each stands is under its name. "
                           + "A text’s name opens the book in it, to read, mark and write on. On Mac and iPad, a text’s Open in a New Tile puts it beside another book.")
            if books.isEmpty {
                Text("Not loaded: they come with the open library (README › Open library).").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.name) { group in
                PageSection(title: group.name, count: group.items.count) {
                    ForEach(group.items) { book in row(book) }
                }
            }
            Attribution("Targum Onkelos is read beside the Pentateuch, in Compare and “Beside \(StudyBible.id)”. "
                        + "The texts are numbered as the KJV’s Apocrypha with STEPBible’s TVTMS (CC BY 4.0) and, for Brenton’s, by matching his English with the KJV’s.")
        }
    }

    static let groupOrder = ["Apocrypha", "Septuagint", "Vulgate appendix"]

    /// The text a book's name opens: the KJV's Apocrypha where it has the book, else the first text.
    static func usual(_ book: OpenLibrary.OtherBook) -> OpenLibrary.Source? {
        book.texts.first { $0.id == "KJVA" } ?? book.texts.first { $0.id == "LXX" } ?? book.texts.first
    }

    private func open(_ book: OpenLibrary.OtherBook, _ text: OpenLibrary.Source) {
        model.openBook(.other(text: text.id, book: book.id))
        if Device.isPhone { model.libraryOpening = nil }
    }

    @ViewBuilder private func row(_ book: OpenLibrary.OtherBook) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if let text = Self.usual(book) { open(book, text) }
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(book.id == "PS2" ? "Psalm 151" : book.name).font(.reading(16)).foregroundStyle(.primary)
                    Spacer()
                    Text(book.chapters == 1 ? "1 chapter" : "\(book.chapters) chapters").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Self.usual(book).map { "Open in the \($0.name)" } ?? "")
            .accessibilityIdentifier("other-book-\(book.id)")
            FlowLayout {
                ForEach(book.texts) { text in
                    Button { open(book, text) } label: { Chip(text: text.short, active: text.id == Self.usual(book)?.id) }
                        .buttonStyle(.plain)
                        .help("Open \(book.name) in the \(text.name)")
                        .accessibilityIdentifier("other-text-\(book.id)-\(text.id)")
                        .contextMenu {
                            if !Device.isPhone {
                                Button("Open in a New Tile") { model.openBook(.other(text: text.id, book: book.id), placement: .newTile) }
                            }
                        }
                }
            }
            Text(book.status).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
    }
}
