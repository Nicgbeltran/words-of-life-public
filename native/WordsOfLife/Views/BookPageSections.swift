import SwiftUI

// Book Overview's sections (lane w1-bookpage) and its ways in. Every list here is a summary that ends
// in the existing full view (All notes narrowed to the book; the questions' own list with Show all;
// the IntroductionPage), never a second list of its own (integrator change 4).

// MARK: Ways in

/// "Romans · Book Overview" on a commentary's introduction (the Library's way in).
struct BookOverviewLink: View {
    @Environment(AppModel.self) private var model
    let book: String

    var body: some View {
        if model.books.contains(where: { $0.name == book }) {
            BookPartLink(book: book, part: .overview).font(.caption)
        }
    }
}

/// The passage picker's line over a book's chapter grid: "Book Overview · Whole Book · Book Chart".
struct BookPagePickerLine: View {
    @Environment(AppModel.self) private var model
    let book: String

    var body: some View {
        HStack(spacing: 12) {
            ForEach(BookOverviewPart.allCases, id: \.self) { part in
                Button {
                    model.pickingPassage = false
                    #if os(macOS)
                    DispatchQueue.main.async { model.openBookOverview(book, part: part) }
                    #else
                    // Once the picker has gone (a sheet on the iPhone), so the page's sheet can open,
                    // as the picker's own search() waits.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.openBookOverview(book, part: part) }
                    #endif
                } label: { Label(part.name, systemImage: part.symbol) }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("picker.bookpage.\(part.rawValue)")
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Introduction

/// The first lines of one source's introduction, chips for the others, and Read the Introduction
/// (the existing IntroductionPage). The source chosen last is remembered on this device.
struct BookIntroductionSummary: View {
    @Environment(AppModel.self) private var model
    let book: String
    @AppStorage("bookOverviewIntroSource", store: AppModel.viewDefaults) private var chosen = "tyndale"

    var body: some View {
        if let intro = model.openLibrary.introduction(book: book, source: chosen) {
            PageSection(title: "Introduction") {
                if intro.others.count > 1 {
                    FlowLayout {
                        ForEach(intro.others) { o in
                            Button { chosen = o.id } label: { Chip(text: o.short, active: o.id == intro.source.id) }.buttonStyle(.plain)
                        }
                    }
                }
                Text(Self.opening(intro.text)).font(.study(15)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                let page = OpenLibrary.Page.introduction(book: book, source: intro.source.id)
                if Device.isPhone {
                    PushLink(value: page) { Text("Read the Introduction · \(intro.source.short)") }.font(.callout)
                } else {
                    Button("Read the Introduction · \(intro.source.short)") { model.openPage(.library(page)) }
                        .buttonStyle(.borderless).font(.callout)
                }
            }
        }
    }

    /// The first two or three sentences, at most about 420 characters.
    static func opening(_ text: String) -> String {
        let plain = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard plain.count > 420 else { return plain }
        let cut = String(plain.prefix(420))
        if let end = cut.range(of: ". ", options: .backwards), end.lowerBound > cut.index(cut.startIndex, offsetBy: 120) {
            return String(cut[..<end.lowerBound]) + "."
        }
        return cut + "…"
    }
}

// MARK: Purpose and key verses

struct BookPurposeSection: View {
    @Environment(AppModel.self) private var model
    let book: String
    let outline: BookOutline.Built
    @State private var purpose = ""
    @State private var basedOn: String?
    @State private var newKey = ""
    @FocusState private var focused: Bool

    var body: some View {
        PageSection(title: "Purpose and key verses") {
            TextField("The book's purpose, in one line", text: $purpose)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(save)
                .onChange(of: focused) { was, now in
                    if now { basedOn = outline.purposeVersion } else if was { save() }
                }
                .onAppear { purpose = outline.purpose; basedOn = outline.purposeVersion }
                .onChange(of: outline.purpose) { if !focused { purpose = outline.purpose } }
                .onDisappear(perform: save)
                .accessibilityIdentifier("bookoverview.purpose")
            FlowLayout {
                ForEach(outline.keyVerses) { k in
                    HStack(spacing: 4) {
                        Button(k.reference(book)) { model.leaveBookPage { model.goTo(k.reference(book)) } }.buttonStyle(.borderless)
                        Button { change { try model.actions.keyVerse(book: book, from: k.from, to: k.to, add: false) } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove key verse \(k.reference(book))")
                    }
                    .font(.callout)
                }
                TextField("Add a key verse (8:28)", text: $newKey)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                    .onSubmit(addKey)
            }
        }
    }

    private func save() {
        let text = StudyActions.outlineText(purpose, limit: 400)
        guard text != outline.purpose else { return }
        // Return keeps the field focused on the Mac: the next save is based on the version just made.
        do { basedOn = try model.actions.setPurpose(book: book, text: text, basedOn: basedOn).uid; model.changed() }
        catch { model.report(error) }
    }

    private func addKey() {
        let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
        guard case .passage(let ref)? = References.parse("\(book) \(newKey)", books: books), ref.book == book, let verse = ref.verse else {
            model.problem = "Type a verse of \(book), as 8:28 or 8:28–30"
            return
        }
        let from = BookPlace(chapter: ref.chapter, verse: verse)
        let to = BookPlace(chapter: ref.endChapter ?? ref.chapter, verse: ref.endVerse ?? verse)
        change { try model.actions.keyVerse(book: book, from: from, to: to, add: true) }
        newKey = ""
    }

    private func change(_ work: () throws -> Void) {
        do { try work(); model.changed() } catch { model.report(error) }
    }
}

// MARK: Notes, chapter by chapter

struct BookNotesSection: View {
    @Environment(AppModel.self) private var model
    let book: String
    let data: AppModel.BookOverviewData
    @State private var open = Set<Int>()

    var body: some View {
        PageSection(title: "Your notes, chapter by chapter", count: data.noteCount) {
            if data.notes.isEmpty {
                Text("No notes on \(book) yet. Select words in the Bible and choose Note.").font(.callout).foregroundStyle(Theme.muted)
            } else {
                ForEach(data.notes) { group in
                    DisclosureGroup(isExpanded: Binding(get: { open.contains(group.chapter) }, set: { if $0 { open.insert(group.chapter) } else { open.remove(group.chapter) } })) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(group.notes.prefix(8), id: \.uid) { note in
                                Button { model.leaveBookPage { model.open(note) } } label: {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text(note.anchor.reference).font(.caption).foregroundStyle(Theme.muted)
                                        Text(firstLine(note)).lineLimit(1).foregroundStyle(Theme.ink)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            if group.notes.count > 8 { Text("and \(group.notes.count - 8) more").font(.caption).foregroundStyle(Theme.muted) }
                        }
                        .padding(.leading, 4)
                    } label: {
                        Text("Chapter \(group.chapter) · \(group.notes.count) note\(group.notes.count == 1 ? "" : "s")").font(.callout)
                    }
                }
                Button("All Notes in \(book)") { model.leaveBookPage { model.showBookNotes(book) } }
                    .buttonStyle(.borderless).font(.callout)
            }
        }
    }

    private func firstLine(_ note: Note) -> String {
        if !note.title.isEmpty { return note.title }
        let body = model.actions.body(note)
        let words = DrawingFormat.parts(of: body).compactMap { part -> String? in
            if case .text(let t) = part { return t } else { return nil }
        }.joined(separator: " ")
        let line = words.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return line.isEmpty ? "Handwritten note" : line
    }
}

// MARK: Open questions

struct BookQuestionsSection: View {
    let book: String
    let items: [QuestionItem]

    var body: some View {
        let open = items.filter { !$0.isAnswered }
        PageSection(title: "Open questions in \(book)", count: open.count) {
            if items.isEmpty {
                Text("No questions in your notes on \(book). Start a line in a note with “?” to ask one.").font(.callout).foregroundStyle(Theme.muted)
            } else {
                // The questions' own list (QuestionViews.swift), three shown with its Show all.
                OpenAndAnswered(items: items, limit: 3)
            }
        }
    }
}

// MARK: Read and studied

/// The Bible map's two rows for the book, in its shades and with its names: Reading (days read, its
/// greens), then Notes & highlights (its golds).
struct BookReadSection: View {
    @Environment(AppModel.self) private var model
    let book: String
    let data: AppModel.BookOverviewData

    var body: some View {
        PageSection(title: "Read and studied") {
            if let read = data.read { row(Self.label(notes: false), read, notes: false) }
            if let studied = data.studied { row(Self.label(notes: true), studied, notes: true) }
        }
    }

    /// The map's own names for its two colourings (TodayView's BibleMap picker).
    static func label(notes: Bool) -> String { notes ? "Notes & highlights" : "Reading" }

    private func row(_ label: String, _ row: Daily.MapRow, notes: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(Theme.muted)
            FlowLayout(spacing: 2) {
                ForEach(row.cells, id: \.chapter) { cell in
                    Button { model.leaveBookPage { model.jump(to: .init(book: book, chapter: cell.chapter)) } } label: {
                        RoundedRectangle(cornerRadius: 2).fill(Self.shade(cell.level, notes: notes)).frame(width: 14, height: 14)
                    }
                    .buttonStyle(.plain)
                    .help(cell.title)
                    .accessibilityLabel(cell.title)
                }
            }
        }
    }

    /// The Bible map's shade for a level (TodayView's BibleMap): its greens for reading, its golds for
    /// notes and highlights; nil for none (drawn as the map draws an empty square).
    static func shadeHex(_ level: Int, notes: Bool) -> String? {
        guard level > 0 else { return nil }
        let shades = notes ? BibleMap.noteShades : BibleMap.readShades
        return shades[min(shades.count, level) - 1]
    }

    static func shade(_ level: Int, notes: Bool) -> Color {
        shadeHex(level, notes: notes).map { Color(hex: $0) } ?? Color.secondary.opacity(0.15)
    }
}

// MARK: The book's layout

/// Open my layout: the existing Layouts menu (LayoutsMenuItems), with "Use <layout>" for the book's
/// own and "Use for Romans", which marks the book's layout with a checkmark. A pointer to one of his
/// layouts, never a new kind of layout.
struct BookLayoutMenu: View {
    @Environment(AppModel.self) private var model
    let book: String
    let outline: BookOutline.Built

    var body: some View {
        let layouts = model.actions.arrangements()
        let mine = BookOverview.layout(outline.layoutUID, among: layouts)
        Menu {
            if let mine {
                Button("Use \(mine.name)") { model.use(mine) }
                Divider()
            }
            Menu("Use for \(book)") {
                ForEach(layouts, id: \.uid) { a in
                    Button { set(a.uid) } label: {
                        if a.uid == mine?.uid { Label(a.name, systemImage: "checkmark") } else { Text(a.name) }
                    }
                }
                if layouts.isEmpty { Text("Save Layout… first") }
                if mine != nil { Divider(); Button("None") { set(nil) } }
            }
            Divider()
            LayoutsMenuItems(model: model)
        } label: {
            Label(mine.map { "Open my layout · \($0.name)" } ?? "Open my layout", systemImage: "rectangle.3.group")
        }
        .fixedSize()
        .accessibilityIdentifier("bookoverview.layout")
    }

    private func set(_ uid: String?) {
        do { try model.actions.setBookLayout(book: book, layoutUID: uid); model.changed() } catch { model.report(error) }
    }
}
