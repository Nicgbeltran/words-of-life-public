import SwiftUI
import UniformTypeIdentifiers

/// The kinds of file Add a Book… takes (lane own-books).
enum AddBookFiles {
    static let types: [UTType] = [.pdf, .epub, .plainText, UTType(filenameExtension: "md") ?? .plainText]
}

/// Add a Book…'s check (lane own-books, docs/lanes/own-books.md): while the file is read, how far
/// it has got (the sheet can be closed and the read goes on; the Library shows it); then what was
/// found: title and author to change, how many chapters and references, the first page, and any
/// warning, with Add or Cancel. Nothing is in the study until Add.
struct AddBookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Bindable var adding: OwnBookAdding

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Add a Book").font(.headline)
                Spacer()
                if adding.isReading {
                    Button("Close") { dismiss() }
                        .help("The book goes on being read; the Library shows how far")
                }
            }
            switch adding.phase {
            case .reading(let fraction):
                VStack(alignment: .leading, spacing: 8) {
                    Text("Reading \(adding.fileName)…").font(.callout)
                    ProgressView(value: fraction).accessibilityIdentifier("addBook.progress")
                    Text("Finding its chapters and every Scripture reference it cites.").font(.caption).foregroundStyle(Theme.faint)
                }
                buttons(add: false)
            case .failed(let why):
                Text(why).font(.callout).accessibilityIdentifier("addBook.failed")
                buttons(add: false)
            case .ready:
                if let book = adding.book { found(book) }
                buttons(add: true)
            }
        }
        .padding(20)
        .frame(minWidth: 0, maxWidth: 560, alignment: .leading)
        .sheetSize(minWidth: 460, minHeight: 300)
        .accessibilityIdentifier("addBook.sheet")
    }

    @ViewBuilder private func found(_ book: OwnBookReader.Book) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Title", text: $adding.title)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("addBook.title")
            TextField("Author", text: $adding.author)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("addBook.author")
            Text(summary(book)).font(.callout).foregroundStyle(Theme.faint)
                .accessibilityIdentifier("addBook.summary")
            if let here = adding.alreadyHere {
                warning("Already in your Library: \(here). Adding this makes it one of that work’s editions.")
            }
            ForEach(Array(book.warnings.enumerated()), id: \.offset) { _, w in
                switch w {
                case .noText:
                    warning("Most pages have no text to read: this may be a scan, which can’t be read yet.")
                case .oneChapter:
                    HStack(spacing: 10) {
                        warning("Only one chapter was found in a long book.")
                        Button("Split Every \(OwnBookReader.pagesPerRun) Pages") {
                            adding.split = .pages
                            model.read(adding)
                        }
                        .accessibilityIdentifier("addBook.splitPages")
                    }
                }
            }
            if let first = book.sections.first(where: { !$0.blocks.isEmpty }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(first.title).font(.subheadline.weight(.semibold))
                    ForEach(Array(first.blocks.prefix(2).enumerated()), id: \.offset) { _, block in
                        Text(block.plain).font(.callout).lineLimit(4)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.rule))
            }
        }
    }

    private func warning(_ words: String) -> some View {
        Label(words, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(Theme.accent)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func summary(_ book: OwnBookReader.Book) -> String {
        let chapters = book.sections.count == 1 ? "1 section" : "\(book.sections.count) sections"
        let refs = book.references == 1 ? "1 Scripture reference" : "\(book.references.formatted()) Scripture references"
        let how: String
        switch book.split {
        case .outline: how = "chapters from the file’s own contents"
        case .headings: how = "chapters from its headings"
        case .pages: how = "in runs of \(OwnBookReader.pagesPerRun) pages"
        case .whole: how = "as one section"
        }
        return "\(chapters) (\(how)) · \(refs) · \(book.words.formatted()) words"
    }

    @ViewBuilder private func buttons(add: Bool) -> some View {
        HStack {
            Spacer()
            Button("Cancel", role: .cancel) {
                model.cancelAddBook()
                dismiss()
            }
            .accessibilityIdentifier("addBook.cancel")
            if add {
                Button("Add") {
                    model.confirmAddBook()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(adding.title.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("addBook.add")
            }
        }
    }
}

/// At the Library's top while a book is read or waits to be added, and for reads the app's quitting
/// stopped: "Reading… 40%", "Ready to add", "Reading stopped" with Try Again.
struct OwnBookStatusRows: View {
    @Environment(AppModel.self) private var model
    @Binding var showingSheet: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let adding = model.ownBookAdding, !showingSheet {
                HStack(spacing: 10) {
                    Image(systemName: "book.closed").foregroundStyle(Theme.accent)
                    switch adding.phase {
                    case .reading(let f): Text("\(adding.fileName): Reading… \(Int(f * 100))%").font(.callout)
                    case .ready: Text("\(adding.title.isEmpty ? adding.fileName : adding.title): ready to add").font(.callout)
                    case .failed: Text("\(adding.fileName) couldn’t be read").font(.callout)
                    }
                    Spacer()
                    Button("Show") { showingSheet = true }.accessibilityIdentifier("addBook.show")
                }
                .accessibilityIdentifier("addBook.statusRow")
            }
            ForEach(model.ownBooksStopped, id: \.self) { url in
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.accent)
                    Text("\(AppModel.fileName(ofPending: url, fallback: url.lastPathComponent)): reading stopped").font(.callout)
                    Spacer()
                    Button("Try Again") {
                        model.tryAgain(stopped: url)
                        showingSheet = true
                    }
                    Button("Discard", role: .destructive) { model.discard(stopped: url) }
                }
                .accessibilityIdentifier("addBook.stoppedRow")
            }
        }
    }
}

/// Rename… on a book the person added.
struct OwnBookRenameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let uid: String
    @State private var title = ""
    @State private var author = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Book").font(.headline)
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).accessibilityIdentifier("renameBook.title")
            TextField("Author", text: $author).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Rename") {
                    model.renameOwnBook(uid, title: title, author: author)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .sheetSize(minWidth: 380)
        .onAppear {
            if let shown = OwnBooks.current(model.maintenanceActions.ownBookCopies(uid)) {
                title = shown.title
                author = shown.author
            }
        }
    }
}

/// Books the person moved to Trash, with Restore (the Trash sheet; manuscripts and sermon
/// preparations are restored here too).
struct OwnBooksTrashSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let trashed = model.maintenanceActions.trashedOwnBooks()
        if !trashed.isEmpty {
            Section("Books you added") {
                ForEach(trashed, id: \.uid) { book in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(book.title)
                            if !book.author.isEmpty { Text(book.author).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Button("Restore") { model.restoreOwnBook(book.uid) }
                            .accessibilityIdentifier("trash.restoreBook")
                    }
                }
            }
        }
    }
}
