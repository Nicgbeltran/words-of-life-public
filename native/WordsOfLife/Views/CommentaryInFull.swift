import SwiftUI

/// The Commentary tab: the commentaries with something on the verses as chips (the rest a tap
/// away, with what each has), and the chosen one read in full, Illuminated's "Barnes in full",
/// which the author loved on the redesign board ("illuminated barnes in full is super cool"): the
/// verse as a heading in the reading face, the work and the verses its note is on, its words in the
/// study face with the lemma heads bold and the references blue links (CommentaryText), and a foot
/// to quote it in a note, compare it with another beside the text, step to the verse before or
/// after, and say what the work is (its licence and dates, as the library has them). Read in full
/// folds Your writing so the source has the column.
struct CommentaryInFull: View {
    @Environment(AppModel.self) private var model
    /// The commentary chosen: the tab's own source, kept on this device (the column beside the
    /// text starts on it too).
    @AppStorage("nativeCommentary") private var chosen = "tyndale"
    /// Those chosen lately, first among the chips.
    @AppStorage("studyColumnRecentCommentaries") private var recent = ""
    /// The work compared with last (the column beside the text's Compare remembers it too).
    @AppStorage("besideCompareWith") private var lastCompared = ""
    /// Every work on the verse, one card each, rather than one work in full (decision 90).
    @AppStorage("commentaryEveryWork") private var everyWork = false
    let place: VersePlace?
    @State private var choosing = false
    @State private var comparing = false
    @State private var quoting: QuoteRequest?
    /// The verses' commentaries and their texts, made ready once.
    @State private var memo = CommentaryMemo()

    struct QuoteRequest: Identifiable {
        let id = UUID()
        var quotation: Quotation
        var passage: Daily.Passage
    }

    var body: some View {
        if let place {
            let here = model.studyColumn.commentaryPlace(for: place)
            if everyWork {
                // Its own reading of the library (one pass, not this view's as well).
                EveryWorkStack(place: here, oneWork: { everyWork = false })
            } else {
                let all = memo.commentaries(here, model: model)
                if let shown = all.first(where: { $0.source.id == chosen }) ?? all.first {
                    reading(shown, all: all, place: place, here: here)
                } else {
                    ResearchPage { ResearchHint(kind: .commentary, text: "No commentary in the library has a note on \(here.name).") }
                }
            }
        } else {
            ResearchPage {
                ResearchHint(kind: .commentary, text: "Select a verse, or \(ResearchHint.tapWord) its number, to read what the commentaries say on it, in full.")
            }
        }
    }

    private func reading(_ shown: OpenLibrary.Commentary, all: [OpenLibrary.Commentary], place: VersePlace, here: VersePlace) -> some View {
        VStack(spacing: 0) {
            chips(shown, all: all, here: here)
            Rectangle().fill(Theme.rule).frame(height: 0.5)
            ScrollViewReader { proxy in
                ScrollView {
                    page(shown, here: here)
                        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 28)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Another work or verse starts at its top; coming back to the tab keeps the place.
                .onChange(of: "\(shown.source.id)|\(here.label)") { proxy.scrollTo("commentary-top", anchor: .top) }
            }
            foot(shown, all: all, place: place, here: here)
        }
        .sheet(item: $quoting) { q in QuotationSheet(quotation: q.quotation, passage: q.passage) }
    }

    // MARK: The chips

    private func chips(_ shown: OpenLibrary.Commentary, all: [OpenLibrary.Commentary], here: VersePlace) -> some View {
        let ids = all.map(\.source.id)
        // His works lead (CommentaryOrder), then his recent picks.
        let picks = StudyColumn.picks(ids, chosen: shown.source.id, recent: model.commentaryOrder.leading(recent.split(separator: ",").map(String.init)), most: 5)
        let names = Dictionary(all.map { ($0.source.id, $0.source) }, uniquingKeysWith: { a, _ in a })
        return HStack(spacing: 6) {
            // Every work on the verse at once, one card each (decision 90).
            Button { everyWork = true } label: { Chip(text: "Every source · \(ids.count)", icon: "square.stack") }
                .buttonStyle(.plain)
                .help("Every commentary's words on \(here.name), one after another")
                .accessibilityIdentifier("commentary-every-work")
            // As many as the column has room for; "+42" opens the rest with what each has here.
            ViewThatFits(in: .horizontal) {
                chipRow(picks.prefix(5), total: ids.count, names: names, shown: shown.source.id, here: here)
                chipRow(picks.prefix(4), total: ids.count, names: names, shown: shown.source.id, here: here)
                chipRow(picks.prefix(3), total: ids.count, names: names, shown: shown.source.id, here: here)
                chipRow(picks.prefix(1), total: ids.count, names: names, shown: shown.source.id, here: here)
            }
            Spacer(minLength: 4)
            compareButton(shown, here: here)
            bookButton(shown, here: here)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.desk)
        .popover(isPresented: $choosing) {
            SourceChooser(title: "Commentary on \(here.name)", chapterLabel: chapterName(here), versesLabel: here.verses,
                          choices: SourceChoice.forVerses(all, groups: model.openLibrary.commentaryGroups), current: [shown.source.id]) { choose($0) }
        }
    }

    private func chipRow(_ ids: ArraySlice<String>, total: Int, names: [String: OpenLibrary.Source], shown: String, here: VersePlace) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(ids), id: \.self) { id in
                if let source = names[id] {
                    Button { choose(id) } label: { Chip(text: source.short, active: id == shown, kind: .commentary) }
                        .buttonStyle(.plain)
                        .help(source.name)
                        .accessibilityLabel("\(source.short) on \(here.verses)")
                        .accessibilityAddTraits(id == shown ? .isSelected : [])
                }
            }
            if total > ids.count {
                Button { choosing = true } label: { Chip(text: "+\(total - ids.count)", icon: "chevron.down") }
                    .buttonStyle(.plain)
                    .help("Every commentary with a note here, grouped, with what each has on \(here.verses)")
                    .accessibilityLabel("\(total - ids.count) more commentaries")
            }
        }
    }

    private func choose(_ id: String) {
        chosen = id
        recent = StudyColumn.remembering(id, in: recent)
    }

    /// Two commentaries side by side beside the text, the second chosen with what each has here.
    private func compareButton(_ shown: OpenLibrary.Commentary, here: VersePlace) -> some View {
        Button { comparing = true } label: { Image(systemName: "rectangle.split.2x1") }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.muted)
            .help("Compare \(shown.source.short) with another commentary, side by side beside the text")
            .accessibilityLabel("Compare \(shown.source.short) with another commentary beside the text")
            .popover(isPresented: $comparing) {
                SourceChooser(title: "Compare \(shown.source.short) with", chapterLabel: chapterName(here), versesLabel: here.verses,
                              choices: model.columnChoices(book: here.book, chapter: here.chapter, start: here.start, end: here.end)
                                .filter { $0.id != shown.source.id },
                              suggested: lastCompared.isEmpty ? nil : lastCompared, suggestedLabel: "Compared last time") { id in
                    compare(shown.source.id, with: id, here: here)
                }
            }
    }

    /// The commentary read through as a book, a chapter a page, its words to select for notes.
    @ViewBuilder private func bookButton(_ shown: OpenLibrary.Commentary, here: VersePlace) -> some View {
        if shown.source.kind == "commentary" {
            Button {
                let book = Reading.BookID(kind: .commentary, id: shown.source.id)
                model.openBook(book, page: Reading.PageID(book: book, key: here.book, number: here.chapter), paragraph: nil)
            } label: { Image(systemName: "book") }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.muted)
            .help("Open \(shown.source.short) as a book: read it through, select its words for notes and highlights, linked to the Bible")
            .accessibilityLabel("Open \(shown.source.short) as a book")
        }
    }

    private func compare(_ first: String, with second: String, here: VersePlace) {
        // The iPhone has no room for two beside the text: one under the other, the column's tabs
        // unchanged (lane BOOK, W1-91).
        if Device.isPhone {
            model.phoneCompare = CommentaryPair(first: first, second: second, place: here)
            lastCompared = second
            return
        }
        if here.book != model.location.book || here.chapter != model.location.chapter {
            model.show(PassageRef(book: here.book, chapter: here.chapter, verse: here.start, endVerse: here.end == here.start ? nil : here.end))
        }
        model.besideColumns = [first, second]
        model.besideOpen = true
        model.readingVerse = here.start
        lastCompared = second
    }

    private func chapterName(_ here: VersePlace) -> String {
        (here.book == "Psalms" ? "Psalm" : here.book) + " \(here.chapter)"
    }

    // MARK: The page

    private func page(_ shown: OpenLibrary.Commentary, here: VersePlace) -> some View {
        let several = shown.comments.count > 1
        return VStack(alignment: .leading, spacing: 14) {
            Color.clear.frame(height: 0).id("commentary-top")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("◆").font(.system(size: 14)).foregroundStyle(ContentKind.commentary.color).accessibilityHidden(true)
                Text(here.name).font(Theme.display(26)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                readInFull
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(shown.source.short).font(Theme.cardTitle).foregroundStyle(Theme.ink)
                Text(shown.source.name).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 6)
                if !several, let c = shown.comments.first { capsule(span(c, here)) }
            }
            if let overview = shown.overview {
                DisclosureGroup(here.book == "Psalms" ? "On Psalm \(here.chapter) as a whole" : "On \(here.book) \(here.chapter) as a whole") {
                    LongText(text: overview, lines: 12, size: 14,
                             linked: CommentGreek.attributed(overview, source: shown.source.id, lexicon: model.reference.greekLexicon(for: overview)),
                             context: PassageLinks.context(here.book, here.chapter))
                        .opensWordStudies()
                }
                .font(.callout)
                .tint(ContentKind.commentary.color)
            }
            if !shown.articles.isEmpty { ArticleChips(articles: shown.articles) }
            ForEach(shown.comments) { c in comment(c, source: shown.source.id, here: here, several: several) }
            if shown.introduction {
                Button("\(shown.source.short)’s introduction to \(here.book)") {
                    model.libraryOpening = .introduction(book: here.book, source: shown.source.id)
                }
                .font(.callout).buttonStyle(.borderless)
            }
            Attribution(OpenLibrary.credit(shown.source))
        }
    }

    /// "on 8:28", "on 8:28–30", "on 8:26, the nearest before".
    private func span(_ c: OpenLibrary.Comment, _ here: VersePlace) -> String {
        StudyColumn.span(chapter: here.chapter, verse: c.verse, last: c.last) + (c.earlier ? ", the nearest before" : "")
    }

    private func capsule(_ text: String) -> some View {
        Text(text).font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.commentary.color)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(ContentKind.commentary.wash))
            .fixedSize()
    }

    private func comment(_ c: OpenLibrary.Comment, source: String, here: VersePlace, several: Bool) -> some View {
        // The verse a work prints again before its note is folded behind As printed (lane printed-verse).
        let printed = PrintedVerseMemo.shared.parts(source: source, book: here.book, chapter: here.chapter, verse: c.verse,
                                                    last: c.last, text: c.text, library: model.openLibrary)?.printed
        return VStack(alignment: .leading, spacing: 8) {
            if several || printed != nil {
                AsPrintedRow(printed: printed) { if several { capsule(span(c, here)) } }
            }
            if let sermon = c.sermon { SermonLinkButton(link: sermon) }
            // Its references previewed and followed as everywhere ("v. 5" on the entry's chapter).
            PassageText(model.linked(memo.text(c, source: source, place: here, model: model),
                                     context: PassageLinks.context(here.book, here.chapter, verse: c.verse, last: c.last)))
                .font(.study(15.5))
                .lineSpacing(4.5)
                .foregroundStyle(Theme.ink)
                .tint(ContentKind.crossReference.color)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in follow(url) })
        }
    }

    /// A reference opens in the reader (Back returns); a Greek word, its word study.
    private func follow(_ url: URL) -> OpenURLAction.Result {
        if model.followGloss(url) { return .handled }
        if let word = CommentGreek.word(from: url) {
            model.study(word.strong, original: word.name)
            return .handled
        }
        if let passage = VaultText.passage(from: url) {
            model.show(passage)
            return .handled
        }
        return .systemAction
    }

    private var readInFull: some View {
        let on = model.studyColumn.readingInFull
        return Button { model.studyColumn.readingInFull.toggle() } label: {
            Image(systemName: on ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.muted)
        .help(on ? "Show your writing again" : "Read in full: fold Your writing so the commentary has the column")
        .accessibilityLabel(on ? "Show your writing again" : "Read in full")
    }

    // MARK: The foot

    private func foot(_ shown: OpenLibrary.Commentary, all: [OpenLibrary.Commentary], place: VersePlace, here: VersePlace) -> some View {
        let last = model.library.verseText(here.book, here.chapter, here.end + 1) != nil ? here.end + 1 : here.end
        let previous = StudyColumn.neighbour(of: here, by: -1, last: last)
        let next = StudyColumn.neighbour(of: here, by: 1, last: last)
        let others = all.filter { $0.source.id != shown.source.id && $0.source.kind == "commentary" }
        let partner = others.first { $0.source.id == lastCompared } ?? others.first
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    quote(shown, here: here)
                    if let partner { compareWith(shown, partner: partner, here: here) }
                    Spacer(minLength: 8)
                    stepping(shown, place: place, here: here, previous: previous, next: next)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        quote(shown, here: here)
                        if let partner { compareWith(shown, partner: partner, here: here) }
                    }
                    HStack(spacing: 10) { stepping(shown, place: place, here: here, previous: previous, next: next) }
                }
            }
            // What the work is: its name and the first part of its licence (its dates, where the
            // library gives them); the whole credit is under the text.
            Text("\(shown.source.short) · \(StudyColumn.licenceLine(shown.source.licence))")
                .font(Theme.small).foregroundStyle(Theme.faint).lineLimit(1)
                .help(OpenLibrary.credit(shown.source))
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.desk)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
    }

    /// Into the open note, or a new note on the verses, with its work and place (QuotationSheet).
    @ViewBuilder private func quote(_ shown: OpenLibrary.Commentary, here: VersePlace) -> some View {
        if let c = shown.comments.first(where: { !$0.earlier }) ?? shown.comments.first {
            // The note as the column shows it: without the verse an older work prints before it.
            let words = PrintedVerseMemo.shared.note(source: shown.source.id, book: here.book, chapter: here.chapter, verse: c.verse,
                                                     last: c.last, text: c.text, library: model.openLibrary)
            KeepClippingButton(words: words, source: .commentary(c, source: shown.source, book: here.book, chapter: here.chapter))
            Button {
                let on = Quotation.place(book: here.book, chapter: here.chapter, verse: c.verse, last: c.last)
                    + (c.sermon.map { ", with the sermon “\($0.title)”" } ?? "")
                quoting = QuoteRequest(quotation: Quotation(words: words, work: shown.source.name, place: on),
                                       passage: Daily.Passage(book: here.book, chapter: here.chapter, start: here.start, end: here.end))
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "text.quote")
                    Text("Quote in a note")
                }
            }
            .buttonStyle(.pill)
            .help(model.editing != nil ? "Put these words in your note with where they come from (you choose the words first)"
                  : "Start a note on \(here.name) with these words and where they come from")
        }
    }

    private func compareWith(_ shown: OpenLibrary.Commentary, partner: OpenLibrary.Commentary, here: VersePlace) -> some View {
        Button { compare(shown.source.id, with: partner.source.id, here: here) } label: {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.split.2x1")
                Text("Compare with \(partner.source.short)")
            }
        }
        .buttonStyle(.pill)
        .help(Device.isPhone ? "\(shown.source.short) and \(partner.source.short), one under the other"
              : "\(shown.source.short) and \(partner.source.short) side by side beside the text")
    }

    /// ‹ the verse before, and the work on the verse after ›; back to the column's verses once stepped.
    @ViewBuilder private func stepping(_ shown: OpenLibrary.Commentary, place: VersePlace, here: VersePlace,
                                       previous: VersePlace?, next: VersePlace?) -> some View {
        if here != place {
            Button { model.studyColumn.stepped = nil } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.muted)
                .help("Back to \(place.name)")
                .accessibilityLabel("Back to \(place.name)")
        }
        if let previous {
            Button { model.studyColumn.step(from: place, to: previous) } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left").font(.caption.weight(.semibold))
                    Text(previous.verses)
                }
            }
            .buttonStyle(.borderless)
            .font(Theme.label)
            .foregroundStyle(Theme.muted)
            .help("\(shown.source.short) on \(previous.name)")
            .accessibilityLabel("\(shown.source.short) on \(previous.name)")
        }
        if let next {
            Button { model.studyColumn.step(from: place, to: next) } label: {
                HStack(spacing: 3) {
                    Text("\(shown.source.short) on \(next.verses)")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(.borderless)
            .font(Theme.label.weight(.semibold))
            .foregroundStyle(ContentKind.commentary.color)
            .help("\(shown.source.short) on \(next.name)")
        }
    }
}

/// The Commentary tab's reading, made once: every commentary is read for each verse chosen (some
/// fifty works), and a long note's heads, references and Greek are found once for each verse.
final class CommentaryMemo {
    private var lists: [VersePlace: [OpenLibrary.Commentary]] = [:]
    private var texts: [String: AttributedString] = [:]

    @MainActor func commentaries(_ place: VersePlace, model: AppModel) -> [OpenLibrary.Commentary] {
        if let known = lists[place] { return known }
        if lists.count > 40 { lists.removeAll() }
        let found = model.commentaries(place.book, place.chapter, place.start, place.end)
        lists[place] = found
        return found
    }

    @MainActor func text(_ c: OpenLibrary.Comment, source: String, place: VersePlace, model: AppModel) -> AttributedString {
        let key = "\(source)|\(place.book)|\(place.chapter)|\(c.id)"
        if let known = texts[key] { return known }
        if texts.count > 200 { texts.removeAll() }
        // A work kept with its book's look (the IVP commentary): its headings, lemmas and italics as printed.
        if let blocks = model.openLibrary.styledComment(source: source, book: place.book, chapter: place.chapter,
                                                        verse: c.verse, last: c.last, text: c.text) {
            let text = StyledText.attributed(blocks)
            texts[key] = text
            return text
        }
        // The verses the note is on, as the commentary quotes them, for its heads.
        let last = c.last >= 999 ? max(c.verse, place.end) : max(c.verse, c.last)
        let quoted = model.quotedWords(book: place.book, chapter: place.chapter, start: max(1, c.verse), end: last)
        let greek = CommentGreek.hasGreek(c.text) ? model.reference.chapterGreek(book: place.book, chapter: place.chapter) : []
        let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
        func words(_ text: String) -> AttributedString {
            CommentaryText.attributed(text, source: source, quoted: quoted, books: books,
                                      index: greek.isEmpty ? nil : CommentGreek.index(greek, from: c.verse, to: max(c.verse, min(c.last, 200))),
                                      lexicon: model.reference.greekLexicon(for: text))
        }
        // A note that prints the verse again starts at the writer's words (PrintedVerse); Geneva's
        // notes each beside the words their key marks.
        let parts = PrintedVerseMemo.shared.parts(source: source, book: place.book, chapter: place.chapter, verse: c.verse,
                                                  last: c.last, text: c.text, library: model.openLibrary)
        let text = parts.map { $0.keyed.isEmpty ? words($0.note) : PrintedVerse.attributed($0.keyed, note: words) } ?? words(c.text)
        texts[key] = text
        return text
    }
}
