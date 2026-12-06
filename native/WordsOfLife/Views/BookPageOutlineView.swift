import SwiftUI

/// Book Overview's outline (lane w1-bookpage): his divisions and the outline paragraphs in each.
/// A paragraph title is his (NASB95's section heading shows muted until he writes one); Rename saves on
/// Return, on leaving the field and when the page goes; each paragraph's menu has Split Here, Join with
/// the One Before, Start a Division Here and Earlier Titles; a division's has Ungroup; Removed lists
/// what Restore brings back. Every change is a new version (BookPageOutline.swift): nothing is lost.
struct BookOutlineSection: View {
    @Environment(AppModel.self) private var model
    let book: String
    let outline: BookOutline.Built
    let versions: [BookOutline.Version]
    let lastVerses: [Int: Int]
    @State private var showRemoved = false

    var body: some View {
        PageSection(title: "Outline", count: outline.paragraphs.count) {
            Text("Paragraph titles in italics are NASB95's headings until you write your own.")
                .font(.caption).foregroundStyle(Theme.muted)
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(outline.paragraphs.enumerated()), id: \.element.id) { i, p in
                    if let d = outline.divisions.first(where: { $0.paragraphs.lowerBound == i }) {
                        BookDivisionRow(book: book, division: d)
                            .padding(.top, i == 0 ? 0 : 8)
                    }
                    BookParagraphRow(book: book, index: i, paragraph: p, outline: outline, versions: versions,
                                     lastVerses: lastVerses, inDivision: outline.division(of: i) != nil)
                }
            }
            if !outline.removed.isEmpty {
                DisclosureGroup("Removed (\(outline.removed.count))", isExpanded: $showRemoved) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(outline.removed) { r in
                            HStack {
                                Text(r.label).font(.callout).foregroundStyle(Theme.muted)
                                Spacer()
                                Button("Restore") {
                                    do { try model.actions.restoreOutline(r.entryID); model.changed() } catch { model.report(error) }
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                .font(.callout)
            }
        }
    }
}

/// A division's title, renamed in place, with Ungroup.
struct BookDivisionRow: View {
    @Environment(AppModel.self) private var model
    let book: String
    let division: BookOutline.Division
    @State private var title = ""
    @State private var editing: BookOutlineTitleField.Session?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.split.3x1").foregroundStyle(Theme.accent).font(.caption)
            TextField("Division title", text: $title)
                .textFieldStyle(.plain)
                .font(.headline)
                .foregroundStyle(Theme.accent)
                .focused($focused)
                .onSubmit { save(ending: false) }
                .onChange(of: focused) { was, now in
                    if now { editing = .init(start: division.start, basedOn: division.version, was: division.title) } else if was { save(ending: true) }
                }
                .onAppear { title = division.title }
                .onChange(of: division.title) { if !focused { title = division.title } }
                .onDisappear { save(ending: true) }
            Menu {
                Button("Ungroup") {
                    // A name still being typed is saved first (a menu doesn't take the field's focus),
                    // so Ungroup carries it and Restore brings it back.
                    save(ending: false)
                    do { try model.actions.ungroupDivision(book: book, entryID: division.entryID); model.changed() } catch { model.report(error) }
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.button).buttonStyle(.borderless).fixedSize()
            .accessibilityLabel("Division menu")
        }
    }

    private func save(ending: Bool) {
        let entryID = division.entryID
        BookOutlineTitleField.save(&editing, typed: title, ending: ending, model: model) { s, text in
            try model.actions.renameDivision(book: book, entryID: entryID, title: text, basedOn: s.basedOn).uid
        }
    }
}

/// One outline paragraph: its reference (opens the Bible there), its title field and its menu. The
/// field keeps the book, the paragraph's start and the version it was typed against from when editing
/// began, so a save that comes late (the tab closed mid-edit) lands on that paragraph, and a newer
/// version from another device meanwhile stays as an earlier title.
struct BookParagraphRow: View {
    @Environment(AppModel.self) private var model
    let book: String
    let index: Int
    let paragraph: BookOutline.Paragraph
    let outline: BookOutline.Built
    let versions: [BookOutline.Version]
    let lastVerses: [Int: Int]
    let inDivision: Bool
    @State private var title = ""
    @State private var editing: BookOutlineTitleField.Session?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(paragraph.range) { model.leaveBookPage { model.goTo("\(book) \(paragraph.start.label)") } }
                .buttonStyle(.borderless)
                .font(.caption.monospacedDigit())
                .frame(minWidth: 64, alignment: .leading)
            TextField(paragraph.heading ?? "Paragraph title", text: $title)
                .textFieldStyle(.plain)
                .italic(title.isEmpty)
                .focused($focused)
                .onSubmit { save(ending: false) }
                .onChange(of: focused) { was, now in
                    if now { editing = .init(start: paragraph.start, basedOn: paragraph.version, was: paragraph.title) } else if was { save(ending: true) }
                }
                .onAppear { title = paragraph.title }
                .onChange(of: paragraph.title) { if !focused { title = paragraph.title } }
                .onDisappear { save(ending: true) }
                .accessibilityIdentifier("bookoverview.title.\(paragraph.start.label)")
            if paragraph.byClaude, paragraph.isHis {
                Image(systemName: "sparkles").font(.caption2).foregroundStyle(Theme.faint).help("Titled by Claude when you asked")
            }
            menu
        }
        .padding(.leading, inDivision ? 18 : 0)
    }

    private var menu: some View {
        Menu {
            let verses = Self.verses(in: paragraph, lastVerses: lastVerses)
            if !verses.isEmpty {
                Menu("Split Here") {
                    ForEach(verses, id: \.self) { v in
                        Button("At \(v.label)") { change { try model.actions.splitParagraph(book: book, at: v) } }
                    }
                }
            }
            if index > 0 {
                Button("Join with the One Before") { change { try model.actions.joinParagraph(book: book, at: paragraph.start) } }
            }
            Button("Start a Division Here") { startDivision() }
            let earlier = BookOutline.earlierTitles(paragraph.entryID, in: versions)
            if !earlier.isEmpty {
                Menu("Earlier Titles") {
                    ForEach(earlier, id: \.self) { t in
                        Button(t) { change { try model.actions.titleParagraph(book: book, at: paragraph.start, title: t, basedOn: paragraph.version) } }
                    }
                }
            }
            if paragraph.isHis, paragraph.heading != nil {
                Button("Use NASB95's Heading") { change { try model.actions.titleParagraph(book: book, at: paragraph.start, title: "", basedOn: paragraph.version) } }
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.button).buttonStyle(.borderless).fixedSize()
        .accessibilityLabel("Paragraph menu")
        .accessibilityIdentifier("bookoverview.menu.\(paragraph.start.label)")
    }

    /// Verses a paragraph can be split at: each after its first.
    static func verses(in p: BookOutline.Paragraph, lastVerses: [Int: Int]) -> [BookPlace] {
        var out: [BookPlace] = []
        var c = p.start.chapter, v = p.start.verse + 1
        while BookPlace(chapter: c, verse: v) <= p.end, out.count < 200 {
            if let last = lastVerses[c], v > last { c += 1; v = 1; continue }
            out.append(BookPlace(chapter: c, verse: v))
            v += 1
        }
        return out
    }

    /// From this paragraph to the end of its division (or, outside one, to the paragraph before the
    /// next division).
    private func startDivision() {
        let end: Int
        if let d = outline.division(of: index) {
            end = d.paragraphs.upperBound - 1
        } else {
            end = (outline.divisions.first { $0.paragraphs.lowerBound > index }?.paragraphs.lowerBound ?? outline.paragraphs.count) - 1
        }
        change { try model.actions.groupDivision(book: book, outline: outline, from: index, through: max(index, end)) }
    }

    /// Saves what's typed. Return on the Mac keeps the field focused, so the session goes on (based on
    /// the version just saved) until the field is left or the row goes.
    private func save(ending: Bool) {
        BookOutlineTitleField.save(&editing, typed: title, ending: ending, model: model) { s, text in
            try model.actions.titleParagraph(book: book, at: s.start, title: text, basedOn: s.basedOn).uid
        }
    }

    /// Every menu action saves a title still being typed first: picking from a menu doesn't take the
    /// field's focus, and a save after a Join would come too late.
    private func change(_ work: () throws -> Void) {
        save(ending: false)
        do { try work(); model.changed() } catch { model.report(error) }
    }
}
