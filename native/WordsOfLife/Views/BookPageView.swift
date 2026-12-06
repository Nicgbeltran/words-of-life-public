import SwiftUI

// A book's own page (lane w1-bookpage, docs/lanes/w1-bookpage.md): one Library page in three parts,
// each its own tab ("Romans · Book Overview", "Romans · Whole Book", "Romans · Book Chart"), on the
// iPhone the page sheet. Book Overview gathers what was spread over six places: the introductions, his
// outline, his notes chapter by chapter, open questions, chapters read and studied, the purpose and key
// verses, and the book's layout.

/// The page for a part (LibraryPageView shows it inside its scroll view).
struct BookOverviewPage: View {
    let book: String
    let part: BookOverviewPart

    var body: some View {
        switch part {
        case .overview: AnyView(BookOverviewView(book: book))
        case .wholeBook: AnyView(WholeBookPage(book: book))
        case .chart: AnyView(BookChartPage(book: book))
        }
    }
}

/// Book Overview.
struct BookOverviewView: View {
    @Environment(AppModel.self) private var model
    let book: String
    @State private var outline: BookOutline.Built?
    @State private var versions: [BookOutline.Version] = []
    @State private var facts: BookOverview.TextFacts?
    @State private var data: AppModel.BookOverviewData?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            head
            BookIntroductionSummary(book: book)
            if let outline {
                AnyView(BookOutlineSection(book: book, outline: outline, versions: versions, lastVerses: facts?.lastVerses ?? [:]))
                AnyView(BookPurposeSection(book: book, outline: outline))
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if let data {
                AnyView(BookNotesSection(book: book, data: data))
                AnyView(BookQuestionsSection(book: book, items: data.questions))
                AnyView(BookReadSection(book: book, data: data))
            }
        }
        // Contains its children's ids (an id on a container replaces them otherwise).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bookoverview.page")
        // The outline is quick (its versions and the headings); the notes, questions and map rows read
        // more, so they come a turn later (frontTask paces them), once per study change.
        .frontTask(id: "outline|\(book)|\(model.revision)") {
            facts = model.bookFacts(book)
            versions = model.actions.outlineVersions(book: book)
            outline = model.bookOutline(book)
            TimingLog.action("bookOverview")
        }
        .frontTask(id: "data|\(book)|\(model.revision)") { data = model.bookOverviewData(book) }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(book).font(.reading(28))
            if let facts, facts.words > 0 {
                Text("\(BookOverview.readingTime(words: facts.words)) · NASB95").font(.caption).foregroundStyle(Theme.muted)
            }
            FlowLayout {
                BookPartLink(book: book, part: .wholeBook)
                BookPartLink(book: book, part: .chart)
                if !Device.isPhone, let outline { BookLayoutMenu(book: book, outline: outline) }
            }
        }
    }
}

/// A button to another part of the book's page: its tab on the Mac and the iPad, a push in the sheet
/// on the iPhone.
struct BookPartLink: View {
    @Environment(AppModel.self) private var model
    let book: String
    let part: BookOverviewPart

    var body: some View {
        let label = Label(part.name, systemImage: part.symbol)
        if Device.isPhone {
            PushLink(value: OpenLibrary.Page.bookOverview(book: book, part: part)) { label }
                .buttonStyle(.bordered)
        } else {
            Button { model.openBookOverview(book, part: part) } label: { label }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("bookoverview.open.\(part.rawValue)")
        }
    }
}

extension AppModel {
    /// Leaving the book's page for the Bible, a note or All notes: on the iPhone its sheet closes first.
    func leaveBookPage(_ then: @escaping () -> Void) {
        if Device.isPhone, librarySheet != nil {
            librarySheet = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { then() }
        } else {
            then()
        }
    }
}
