import SwiftUI

/// Spurgeon's sermons in the native app (Sermons.swift), shown where the web app shows them
/// (src/Sermons.tsx): a Sermons tab on the selected verses, a sermon to read in the library's
/// sheet (opened at a paragraph), and search by words or number on the library's page.

/// The Sermons tab: his sermons on these verses, his expositions taking them in, and the sermons
/// citing them, a page at a time.
struct SermonsTab: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    @State private var allTexts = false
    @State private var quoting = 12

    var body: some View {
        if let found = model.sermons.forPassage(book: place.book, chapter: place.chapter, start: place.start, end: place.end, quotingLimit: quoting) {
            if found.isEmpty {
                Text("No sermon of Spurgeon’s is on these verses or cites them.").font(.caption).foregroundStyle(.secondary)
            }
            if !found.texts.isEmpty {
                SermonGroup(title: "Spurgeon’s sermons on this text", count: found.texts.count) {
                    ForEach(allTexts ? found.texts : Array(found.texts.prefix(5))) { SermonRow(card: $0, showText: true) }
                    if found.texts.count > 5 && !allTexts {
                        Button("All \(found.texts.count)") { allTexts = true }.font(.caption).buttonStyle(.borderless)
                    }
                }
            }
            if !found.expositions.isEmpty {
                SermonGroup(title: "His expositions of the passage", count: found.expositions.count) {
                    ForEach(found.expositions, id: \.exposition) { SermonRow(card: $0, why: "exposition of \($0.on ?? "")") }
                }
            }
            if !found.quoting.isEmpty {
                SermonGroup(title: "Sermons citing these verses", count: found.quotingTotal) {
                    ForEach(found.quoting) { SermonRow(card: $0, why: "cites \($0.on ?? "")") }
                    if found.quotingTotal > found.quoting.count {
                        Button("More") { quoting += 12 }.font(.caption).buttonStyle(.borderless)
                    }
                }
            }
            Attribution(Sermons.attribution + ". Each passage is shown in your \(StudyBible.id); Spurgeon’s quotations stay as printed.")
        } else {
            Text("Spurgeon’s sermons aren’t on this device yet (README › Open library).").font(.caption).foregroundStyle(.secondary)
        }
        // SermonIndex's chosen preachers, a heading of their own (lane content-sermonindex).
        if let theirs = model.sermons.index.forPassage(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                      quotingLimit: quoting), !theirs.isEmpty {
            let listed = theirs.texts + theirs.quoting
            SermonGroup(title: "SermonIndex’s sermons on these verses", count: theirs.texts.count + theirs.quotingTotal) {
                ForEach(listed) { card in
                    SermonRow(card: card, why: [card.preacher, card.on.map { (card.at == nil ? "on " : "cites ") + $0 } ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                }
            }
            Attribution(SermonIndex.licence + ".")
        }
    }
}

struct SermonGroup<Content: View>: View {
    let title: String
    let count: Int
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.caption.weight(.semibold))
                Text("\(count)").font(.caption).foregroundStyle(.secondary)
            }
            content
        }
        .padding(.top, 4)
    }
}

/// A sermon in a list: its number, title, when and where, and his text or why it's listed. It opens
/// in the library's sheet, at the paragraph it's listed for.
struct SermonRow: View {
    @Environment(AppModel.self) private var model
    let card: Sermons.Card
    var why: String?
    var showText = false
    /// In the library's sheet: open the sermon there rather than in a new sheet.
    var inSheet = false

    var body: some View {
        if inSheet {
            PushLink(value: OpenLibrary.Page.sermon(card.id, at: card.at)) { label }.buttonStyle(.plain)
        } else {
            Button { model.libraryOpening = .sermon(card.id, at: card.at) } label: { label }.buttonStyle(.plain)
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(card.title).font(.callout.weight(.semibold)).multilineTextAlignment(.leading)
            Text([card.line, why ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
            if showText || card.snippet != nil && why == nil, let words = card.snippet, !words.isEmpty {
                Text(words).font(.reading(13)).italic(showText).lineLimit(3).multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The sermon a commentary note or column entry names, as a small link that opens it there.
struct SermonLinkButton: View {
    @Environment(AppModel.self) private var model
    let link: Sermons.Link

    var body: some View {
        Button { model.libraryOpening = .sermon(link.id, at: link.at) } label: {
            Label(link.line + (link.on.map { " · on \($0)" } ?? ""), systemImage: "text.book.closed")
                .multilineTextAlignment(.leading)
        }
        .font(.caption2).buttonStyle(.borderless)
        .help("Read the sermon this is from")
    }
}

/// One sermon to read: its heading, his text in your NASB95 and as printed, the expositions printed
/// with it, every paragraph (references open in the reader), and the sermons before and after it.
struct SermonPage: View {
    @Environment(AppModel.self) private var model
    let id: Int
    let at: Int?
    let close: () -> Void
    var scroll: (String) -> Void = { _ in }

    var body: some View {
        if let sermon = model.sermons.sermon(id) {
            let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text([sermon.card.label, Sermons.longDate(sermon.card.preached ?? sermon.card.published), sermon.card.place ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(Theme.accent)
                    Text(sermon.card.title).font(.reading(26))
                    if !sermon.occasion.isEmpty { Text(sermon.occasion).font(.caption).foregroundStyle(.secondary) }
                }
                ForEach(sermon.texts) { ref in
                    PassageButton(passage: model.passage(ref, most: 6), lines: 8, leaving: close)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
                }
                if !sermon.quote.isEmpty {
                    PassageText(PassageLinks.attributed(sermon.quote, books: books, context: sermon.texts.first?.opening))
                        .font(.reading(14)).italic()
                        .help("The text as the sermon prints it")
                        .passageGo { close(); model.show($0.passage) }
                }
                HStack(spacing: 12) {
                    ForEach(sermon.expositions, id: \.id) { e in
                        Button("Exposition of \(e.label)") { scroll("para-\(e.para)") }.font(.caption).buttonStyle(.borderless)
                    }
                    Spacer()
                    Text("\(sermon.words.formatted()) words · volume \(sermon.card.volume)").font(.caption2).foregroundStyle(.secondary)
                }
                Divider()
                ForEach(Array(sermon.blocks.enumerated()), id: \.offset) { i, block in
                    VStack(alignment: .leading, spacing: 4) {
                        SermonBlockView(block: block, books: books, marked: i == at, context: sermon.texts.first?.opening)
                        KeepClippingButton(words: block.plain, source: .sermon(sermon.card, paragraph: i))
                    }.id("para-\(i)")
                }
                .environment(\.openURL, OpenURLAction { url in
                    guard let passage = VaultText.passage(from: url) else { return .systemAction }
                    close()
                    model.show(passage)
                    return .handled
                })
                .passageGo { close(); model.show($0.passage) }
                Divider()
                HStack {
                    if let previous = sermon.previous {
                        PushLink(value: OpenLibrary.Page.sermon(previous.id, at: nil)) {
                            Label("\(previous.label) \(previous.title)", systemImage: "chevron.left")
                        }
                    }
                    Spacer()
                    if let next = sermon.next {
                        PushLink(value: OpenLibrary.Page.sermon(next.id, at: nil)) {
                            Text("\(next.label) \(next.title)") + Text(" ") + Text(Image(systemName: "chevron.right"))
                        }
                    }
                }
                .font(.caption).buttonStyle(.borderless)
                Attribution(Sermons.attribution + ". " + (sermon.originalWording
                    ? "This volume keeps the wording first printed."
                    : "This volume is CCEL’s lightly modernized edition (“gives” for “giveth”, capitals for pronouns of God), Spurgeon’s quotations of Scripture with it.")
                    + " The passages above are your \(StudyBible.id).")
            }
            .onAppear { if let at { scroll("para-\(at)") } }
        } else {
            Text("That sermon isn’t in the library.").foregroundStyle(.secondary)
        }
    }
}

/// A paragraph: headings bold, a hymn's lines as lines, the edition's notes small; italics as
/// printed, and his references (that could be placed) links into the reader.
struct SermonBlockView: View {
    let block: Sermons.Block
    let books: [(name: String, chapters: Int)]
    var marked = false
    /// The sermon's text, for "v. 5" in his words (and any reference the edition didn't mark).
    var context: PassageRef? = nil

    var body: some View {
        // His references previewed and followed as everywhere (PassageText), those the edition
        // didn't mark found in the words too.
        let text = PassageLinks.linking(Self.attributed(block, books: books), books: books, context: context)
        Group {
            switch block.kind {
            case "h": PassageText(text).font(.reading(18).weight(.semibold)).padding(.top, 6)
            case "q": PassageText(text).font(.reading(14)).italic().padding(.leading, 24)
            case "n": PassageText(text).font(.reading(12)).foregroundStyle(.secondary)
            default: PassageText(text).font(.reading(15)).lineSpacing(3)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(marked ? 6 : 0)
        .background(marked ? Color.yellow.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }

    static func attributed(_ block: Sermons.Block, books: [(name: String, chapters: Int)]) -> AttributedString {
        var out = AttributedString()
        for span in block.spans {
            switch span {
            case .text(let words):
                out += AttributedString(words)
            case .italic(let words):
                var piece = AttributedString(words)
                piece.inlinePresentationIntent = .emphasized
                out += piece
            case .ref(let label, let ref):
                var piece = AttributedString(label)
                if let ref { piece.link = VaultText.passageURL(ref.opening) }
                out += piece
            case .web(let label, let url):
                var piece = AttributedString(label)
                piece.link = url
                out += piece
            }
        }
        return out
    }
}

/// Spurgeon's sermons by words ("a phrase" kept together, title words counting most) or by
/// number, a page at a time; each opens at the paragraph that matched. Once their passages are
/// indexed (`python3 -m server.meaning --sermons`), by meaning too (✦).
struct SermonSearchField: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var searched = ""
    @State private var offset = 0
    @State private var byMeaning = false
    @State private var progress: (indexed: Int, total: Int, noun: String)?
    @State private var closest: [Sermons.Card]?
    @State private var problem: String?
    @State private var found = Sermons.Found()
    var inSheet = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(byMeaning ? "What it is about (by meaning)" : "Words, \"a phrase\", or a number (1762)", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        searched = query
                        offset = 0
                    }
                if Meaning.available, let progress, progress.indexed > 0 {
                    Toggle(isOn: $byMeaning) { Image(systemName: "sparkles") }
                        .toggleStyle(.button)
                        .help("Search by meaning (\(progress.indexed.formatted()) of \(progress.total.formatted()) \(progress.noun) indexed)")
                        .accessibilityLabel("Search by meaning")
                }
            }
            if byMeaning, !searched.trimmingCharacters(in: .whitespaces).isEmpty {
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.secondary)
                } else if let closest, let progress {
                    Text("Closest in meaning" + (progress.indexed < progress.total
                        ? " (\(progress.indexed.formatted()) of \(progress.total.formatted()) \(progress.noun) indexed so far)" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(closest) { SermonRow(card: $0, inSheet: inSheet) }
                } else {
                    ProgressView().controlSize(.small)
                }
            } else if !searched.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(found.total == 1 ? "1 sermon" : "\(found.total) sermons").font(.caption).foregroundStyle(.secondary)
                ForEach(found.results) { SermonRow(card: $0, inSheet: inSheet) }
                if found.total > found.results.count {
                    HStack {
                        Button("Earlier") { offset = max(0, offset - 15) }.disabled(offset == 0)
                        Text("\(offset + 1)–\(offset + found.results.count) of \(found.total)").font(.caption2).foregroundStyle(.secondary)
                        Button("Later") { offset += 15 }.disabled(offset + found.results.count >= found.total)
                    }
                    .font(.caption).buttonStyle(.borderless)
                }
            }
        }
        // Off the body and the main actor: each sermon listed is read for the paragraph with the words.
        .task(id: "\(searched)|\(offset)") {
            let words = searched.trimmingCharacters(in: .whitespaces), offset = offset, sermons = model.sermons
            guard !words.isEmpty else { found = .init(); return }
            await LatestSearch.run(after: .zero, { await LatestSearch.onWorker { sermons.search(words, offset: offset) } }) { phase in
                if case .found(let answer) = phase { found = answer }
            }
        }
        .task {
            // Counted once: prefer passage-level vectors (`sermon`), else whole-sermon (`sermondoc`).
            let passages = model.meaning.indexed("sermon")
            if passages > 0 {
                progress = (passages, model.sermons.passageCount(), "passages")
            } else {
                let docs = model.meaning.indexed("sermondoc")
                progress = (docs, docs > 0 ? model.sermons.sermonCount() : 0, "sermons")
            }
        }
        .task(id: byMeaning ? searched : "") {
            closest = nil
            problem = nil
            let text = searched.trimmingCharacters(in: .whitespaces)
            guard byMeaning, !text.isEmpty else { return }
            do {
                closest = try await model.sermonsByMeaning(text)
            } catch {
                #if os(macOS)
                problem = (error as? LocalizedError)?.errorDescription ?? "Search by meaning needs Ollama running on this Mac."
                #else
                problem = (error as? LocalizedError)?.errorDescription ?? "Search by meaning needs its model from the Mac."
                #endif
            }
        }
    }
}
