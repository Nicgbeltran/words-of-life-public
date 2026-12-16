import SwiftUI

/// Your writing, at the top of the study column (docs/redesign.md › The study column): your notes
/// on the verses the column is on (or the chapter's, with none selected) as cards, typed or written
/// by hand, side by side where the column is wide, with + Note and Write by hand; what's written on
/// the page itself there (ink on the words, writing beside or under them) in one row that goes to
/// it; then your notes elsewhere that name these verses. It folds (kept on this device), and folds
/// away while a source is read in full. Everything the chapter's notes list did is here: a card
/// opens its note, holding one reads its handwriting or puts it in the sermon you're in, the folder
/// files new notes and highlights in a notebook. One way to start a note (lane w1-navigation, the
/// newcomer audit's S7, F5): + Note, a menu titled with its place (Typed, By Hand, Attach a Note
/// Here…, No Passage Yet); with nothing selected, a one-line hint under it.
struct YourWriting: View {
    @Environment(AppModel.self) private var model
    @Environment(\.columnsCollapsed) private var collapsed
    let place: VersePlace?
    /// The tallest the cards stand before they scroll, so the research below keeps its room.
    let cap: CGFloat
    @AppStorage("studyColumnWritingFolded") private var folded = false
    @State private var cardsHeight: CGFloat = 0
    /// + Note › Attach a Note Here… (the chooser this row used to open; lane w1-navigation).
    @State private var attaching = false

    private var book: String { place?.book ?? model.location.book }
    private var chapter: Int { place?.chapter ?? model.location.chapter }
    private var chapterName: String { (book == "Psalms" ? "Psalm" : book) + " \(chapter)" }
    /// The column's chapter is the one the reader has (it can be locked on another).
    private var inReader: Bool { book == model.location.book && chapter == model.location.chapter && model.currentBook == nil }

    var body: some View {
        let column = model.studyColumn
        let all = model.scriptureNotes(book: book, chapter: chapter)
        let here = place.map { p in all.filter { model.noteIsAt($0, book: book, chapter: chapter, start: p.start, end: p.end) } } ?? all
        let shown = place == nil || column.wholeChapter ? all : here
        let closed = folded || column.readingInFull
        let marks = model.pageMarks(place)
        VStack(alignment: .leading, spacing: 8) {
            heading(here: here.count, all: all.count, onPage: !marks.isEmpty, closed: closed)
            if !closed {
                if let line = marks.line(chapter: chapter) { onThePage(line, marks: marks) }
                if !shown.isEmpty || startHere(all: all, marks: marks) || (place != nil && all.count > here.count) {
                    ScrollView {
                        cards(shown, all: all, here: here, marks: marks)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardsHeight = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(max(cardsHeight, 1), cap))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, closed ? 6 : 12)
    }

    private var attachmentTarget: Anchor? {
        guard let source = model.library.chapter(book, chapter) else { return nil }
        if let place { return try? StudyActions.anchor(in: source, start: place.start, end: place.end) }
        return StudyActions.chapterAnchor(in: source)
    }

    // MARK: The heading

    /// "2 on 8:28", "nothing on 8:2 yet", "3 in Romans 8"; never "none yet" while there's writing
    /// on the page there (`onPage`), which has its own row under it.
    private func heading(here: Int, all: Int, onPage: Bool, closed: Bool) -> some View {
        let detail = place.map { here > 0 ? "\(here) on \($0.verses)" : onPage ? "" : "nothing on \($0.verses) yet" }
            ?? (all > 0 ? "\(all) in \(chapterName)" : onPage ? "" : "none in \(chapterName) yet")
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button {
                if closed {
                    folded = false
                    model.studyColumn.readingInFull = false
                } else {
                    folded = true
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(closed ? 0 : 90))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(closed ? "Show your writing" : "Fold your writing")
            .accessibilityLabel(closed ? "Show your writing" : "Fold your writing")
            ZoneHeading("Your writing", detail: detail) {
                filing
                // One + Note menu (lane w1-navigation, S7): never inside a fitting layout, nothing
                // measured (repeated sizing of a Menu can stall layout).
                noteMenu(short: Device.isPhone)
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
        .sheet(isPresented: $attaching) {
            if let target = attachmentTarget { NoteAttachmentChooser(target: target) }
        }
    }

    /// Whether a note can start here: on the column's verses in the reader's chapter, or on the
    /// whole chapter with none selected; never while the drawing box is open.
    private var canWrite: Bool {
        guard model.drawing == nil, inReader else { return false }
        return place != nil || model.chapter.flatMap { StudyActions.chapterAnchor(in: $0) } != nil
    }

    /// + Note: the one way the column starts a note. Its title names where the note goes ("On Romans
    /// 8:28", "On Romans 8"), then typed or by hand, a note he already has attached here, or a note on
    /// no passage yet. The selection bar's Note and Write by hand stay: they're the selection's.
    private func noteMenu(short: Bool) -> some View {
        let target = attachmentTarget
        return Menu {
            Section(YourWritingStart.title(place: place?.name, chapter: chapterName)) {
                Button { FeatureUse.count(.noteWay51); newNote() } label: { Label("Typed", systemImage: "square.and.pencil") }
                    .disabled(!canWrite)
                Button { FeatureUse.count(.noteWay52); writeByHand() } label: { Label("By Hand", systemImage: "pencil.tip") }
                    .disabled(!canWrite)
                    .accessibilityLabel("Write a note by hand")
                if target != nil {
                    // The same chooser, by the same name, as This Verse's Story's and a book page's.
                    Button { FeatureUse.count(.noteWay53); attaching = true } label: { Label("Attach a Note Here…", systemImage: "paperclip") }
                        .accessibilityIdentifier("noteAttachment.chooseHere")
                }
            }
            Divider()
            Button("No Passage Yet") { FeatureUse.count(.noteWay51); model.newNoteWithoutPassage() }
                .disabled(!canWrite)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.caption.weight(.bold))
                if !short { Text("Note") }
            }
        }
        .buttonStyle(.prominentPill)
        .disabled(!canWrite && target == nil)
        .help(place.map { "A note on \($0.name): typed, by hand, or one you have" } ?? "A note on \(chapterName), the whole chapter: typed, by hand, or one you have")
        .accessibilityLabel("Add a note")
        .accessibilityIdentifier("yourWriting.newNote")
    }

    /// New notes and highlights go in this notebook until it's changed (a note on a highlight
    /// follows the highlight), as the chapter's list offered above its notes.
    @ViewBuilder private var filing: some View {
        let notebooks = model.actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
        if !notebooks.isEmpty {
            let targetUID = model.filingNotebookUID
            let current = targetUID.flatMap { uid in notebooks.first { $0.uid == uid } }
            Menu {
                Picker("File new notes & highlights in", selection: Binding(get: { targetUID ?? "" }, set: { model.fileNewIn = $0 })) {
                    Text("Unfiled").tag("")
                    ForEach(notebooks, id: \.uid) { Text($0.name).tag($0.uid) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: current == nil ? "folder" : "folder.fill")
                    .foregroundStyle(current == nil ? Theme.muted : ContentKind.note.color)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(current.map { "New notes and highlights go in “\($0.name)”" } ?? "File new notes and highlights in a notebook")
            .accessibilityLabel("File new notes and highlights in")
        }
    }

    // MARK: On the page

    /// "On the page: 1 underline · writing under 8:2", going to it in the chapter.
    private func onThePage(_ line: String, marks: PageMarksHere) -> some View {
        Button { goToPage(marks) } label: {
            HStack(spacing: 6) {
                Image(systemName: ContentKind.handwriting.symbol).font(.caption.weight(.semibold))
                    .foregroundStyle(ContentKind.handwriting.color)
                Text(line).font(Theme.small).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ContentKind.handwriting.wash, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Your writing on the page itself. A click goes to it in the chapter")
        .accessibilityLabel(line)
        .accessibilityHint("Goes to it in the chapter")
        .accessibilityIdentifier("yourWriting.onPage")
    }

    /// The chapter at the writing: the column's verses brought into view when it's on them, else
    /// the first verse with writing on it; the reader forward where the columns are one stack.
    private func goToPage(_ marks: PageMarksHere) {
        if inReader, let place, let s = model.selection, s.start == place.start, s.end == place.end {
            model.revealToken += 1
        } else if let first = marks.first {
            model.show(PassageRef(book: book, chapter: chapter, verse: first))
        }
        if collapsed { model.column = .content }
    }

    // MARK: Writing

    private func newNote() {
        guard let place else {
            model.noteOnChapter()
            return
        }
        select(place)
        model.noteOnSelection()
    }

    private func writeByHand() {
        guard let place else {
            model.noteOnChapter(handwritten: true)
            return
        }
        select(place)
        model.handwrite()
    }

    /// The column's verses selected in the reader, when it's locked on others in the chapter.
    private func select(_ place: VersePlace) {
        if let s = model.selection, s.start == place.start, s.end == place.end { return }
        model.selection = AppModel.Selection(start: place.start, end: place.end)
    }

    // MARK: The cards

    private static let grid = [GridItem(.adaptive(minimum: 210), spacing: 10, alignment: .top)]

    private func cards(_ shown: [Note], all: [Note], here: [Note], marks: PageMarksHere) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if shown.isEmpty, startHere(all: all, marks: marks) { ChapterEmptyActions() }
            LazyVGrid(columns: Self.grid, alignment: .leading, spacing: 10) {
                ForEach(shown, id: \.uid) { note in
                    VStack(alignment: .leading, spacing: 4) {
                    NoteNamedPlaces(note: note, mentions: namedHere(note))
                    Button { model.open(note) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            NoteAttachmentMark(note: note, book: book, chapter: chapter, start: place?.start ?? 1, end: place?.end ?? Int.max)
                            WritingCard(note: note, mentions: namedHere(note))
                        }
                    }
                        .buttonStyle(.plain)
                        // Its title and words each read on their own (VoiceOver; the UI tests find a
                        // note's card by its title), as the chapter's list rows had them.
                        .accessibilityElement(children: .contain)
                        .contextMenu {
                            // The handwriting reader and Put in sermon, in one menu: a view's
                            // second .contextMenu would hide the first.
                            HandwritingMenuItems(note: note)
                            PutInSermonMenu(note: note)
                        }
                    }
                }
            }
            if let place, all.count > here.count {
                Button(model.studyColumn.wholeChapter ? "Only those on \(place.verses)" : "All \(all.count) in \(chapterName), in verse order") {
                    model.studyColumn.wholeChapter.toggle()
                }
                .buttonStyle(.borderless)
                .font(Theme.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// With nothing selected and nothing of his in the chapter: a one-line hint naming + Note
    /// (FirstUseViews.swift). With verses selected the heading's line and + Note say it all.
    private func startHere(all: [Note], marks: PageMarksHere) -> Bool {
        place == nil && all.isEmpty && marks.isEmpty && model.editing == nil && inReader
    }

    private func namedHere(_ note: Note) -> [Daily.Passage] {
        guard !note.anchor.overlaps(resource: StudyBible.id, book: book, chapter: chapter, start: place?.start ?? 1, end: place?.end ?? Int.max),
              !model.attachments(of: note.uid).contains(where: { $0.overlaps(resource: StudyBible.id, book: book, chapter: chapter, start: place?.start ?? 1, end: place?.end ?? Int.max) }) else { return [] }
        return (model.noteMentions()[note.uid] ?? []).filter { $0.book == book && $0.chapter == chapter && $0.start <= (place?.end ?? Int.max) && $0.end >= (place?.start ?? 1) }
    }
}

/// A note as a card on the desk (the board's): a typed note's title, its first lines in the study
/// face, then its verses, notebook, tags and date, with the green edge; a note written by hand,
/// the top of its page, the sermon it's in, "By hand · 8:28 · Oct 5 · 2 pages".
struct WritingCard: View {
    @Environment(AppModel.self) private var model
    let note: Note
    /// The verses here it names, when it's listed for naming them (it's on others).
    var mentions: [Daily.Passage] = []

    /// The note's typed words, its drawings left out.
    static func typed(_ body: String) -> String {
        DrawingFormat.parts(of: body).compactMap { part -> String? in
            if case .text(let words) = part { return words }
            return nil
        }
        .joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "8:28", "8:28–30"; the whole reference for a note listed from another chapter.
    private var verses: String {
        if note.anchor.isNoPassage { return model.noteOrigin(note) }
        if note.endChapter != nil { return note.anchor.reference }
        return mentions.isEmpty ? "\(note.chapter):\(note.start)" + (note.end > note.start ? "–\(note.end)" : "") : note.anchor.reference
    }

    var body: some View {
        // From the study's lookup (made once per change), not fetches for each card.
        let lookup = model.lookup()
        let words = model.noteCardWords(note.uid)
        let text = words?.body ?? ""
        let drawings = DrawingFormat.references(in: text)
        let typed = Self.typed(text)
        let byHand = typed.isEmpty && !drawings.isEmpty
        let date = (words?.written ?? note.createdAt).formatted(date: .abbreviated, time: .omitted)
        VStack(alignment: .leading, spacing: 6) {
            if (words?.heads ?? 0) > 1 {
                Text("Edited on two devices").font(.caption2)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(ContentKind.today.wash, in: Capsule())
            }
            if byHand {
                handwritten(drawings, date: date)
            } else {
                typedCard(typed, drawings: drawings.count, date: date, lookup: lookup)
            }
        }
        .studyCard(byHand ? ContentKind.handwriting : ContentKind.note, padding: 11)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func typedCard(_ typed: String, drawings: Int, date: String, lookup: AppModel.Lookup) -> some View {
        if !note.title.isEmpty {
            Text(note.title).font(Theme.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
        } else if !note.quote.isEmpty {
            Text(Quotation.marked(note.anchor.fullQuote)).font(.reading(13.5).italic()).foregroundStyle(Theme.muted).lineLimit(1)
        }
        if !typed.isEmpty {
            Text(NoteBody.formatted(typed)).font(.study(13.5)).foregroundStyle(Theme.ink).lineLimit(4)
                .multilineTextAlignment(.leading)
        }
        if drawings > 0 {
            Label(drawings == 1 ? "1 page by hand" : "\(drawings) pages by hand", systemImage: ContentKind.handwriting.symbol)
                .font(Theme.small).foregroundStyle(ContentKind.handwriting.color)
        }
        footer(date: date, lookup: lookup)
    }

    @ViewBuilder private func handwritten(_ drawings: [String], date: String) -> some View {
        if !note.title.isEmpty {
            Text(note.title).font(Theme.cardTitle).foregroundStyle(Theme.ink).lineLimit(1)
        }
        if let first = drawings.first {
            // The top of what's written (DrawingCard), or "still arriving" while iCloud brings it.
            let key = note.uid + "/" + first + "/" + model.historyMode.key
            // Read in a task, a card at a time (CardDrawingPreview, lane speed-audit-10).
            CardDrawingPreview(key: key, uid: first, noteUID: note.uid)
                .frame(maxHeight: 110, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        if let sermon = model.sermon(of: note) {
            Label(sermon.displayTitle, systemImage: ContentKind.sermon.symbol)
                .font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.sermon.color).lineLimit(1)
        }
        Text("By hand · \(verses) · \(date) · " + (drawings.count == 1 ? "1 page" : "\(drawings.count) pages"))
            .font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
    }

    /// Its verses, notebook, tags and date, in a line.
    private func footer(date: String, lookup: AppModel.Lookup) -> some View {
        let tags = lookup.tags[note.uid] ?? []
        let notebook = note.notebookUID.flatMap { lookup.notebooks[$0] }
        return HStack(spacing: 5) {
            Text(verses).fontWeight(.semibold).foregroundStyle(ContentKind.note.color)
            if let notebook {
                Text("·")
                Label(notebook, systemImage: "folder").labelStyle(.titleAndIcon)
            }
            ForEach(tags.prefix(2), id: \.uid) { tag in
                Text("·")
                Text("#" + tag.name).foregroundStyle(ContentKind.note.color)
            }
            Text("·")
            Text(date)
        }
        .font(Theme.small)
        .foregroundStyle(Theme.muted)
        .lineLimit(1)
    }
}
