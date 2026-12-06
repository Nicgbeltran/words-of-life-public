import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Whole Book (lane w1-bookpage): the NASB95 book read at a sitting, without chapter breaks. One row
/// per outline paragraph, its paragraph title in a column beside the text (level with its first line,
/// since they share the row) or, with too little room for that column, small above it. Read-only:
/// Open in the Bible goes back to the reader for notes, marks and the Pen. Rows are lazy, and each
/// chapter's text is built once while the page is open (WholeBookText).
struct WholeBookPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let book: String
    @State private var outline: BookOutline.Built?
    @State private var facts: BookOverview.TextFacts?
    @State private var text: WholeBookText?
    @State private var textKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(book).font(.reading(26))
                    Text(subtitle).font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                // A push in the page's sheet on the iPhone, the part's tab elsewhere (as every part's links).
                BookPartLink(book: book, part: .overview).font(.callout)
                BookPartLink(book: book, part: .chart).font(.callout)
            }
            if let outline, let text {
                WholeBookRows(book: book, outline: outline, text: text)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .frontTask(id: "\(book)|\(model.revision)|\(model.scriptureFontSize)|\(scheme == .dark)") { load() }
    }

    private var subtitle: String {
        let time = facts.map { BookOverview.readingTime(words: $0.words) } ?? ""
        return [StudyBible.id, time, outline.map { "\($0.paragraphs.count) paragraphs" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func load() {
        facts = model.bookFacts(book)
        outline = model.bookOutline(book)
        let dark = scheme == .dark
        let key = "\(model.scriptureFontSize)|\(dark)|\(model.revision)"
        if text == nil || key != textKey {
            let model = self.model, book = self.book, bible = StudyBible.id
            text = WholeBookText(book: book, fontSize: CGFloat(model.scriptureFontSize), dark: dark, look: ReadingLook.shared.style) { n in
                guard let chapter = model.library.chapter(book, n) else { return nil }
                let marks = model.actions.liveMarks(#Predicate<Mark> { $0.resource == bible && $0.book == book && $0.chapter == n })
                return .init(chapter: chapter, marks: marks, nasb: model.reference.nasb(book: book, chapter: n, hash: chapter.sha256),
                             lens: model.lensOverlay(for: chapter))
            }
            textKey = key
        }
        TimingLog.action("wholeBook")
    }
}

/// The rows: titles beside the text or above it, chosen from the width the page offers.
private struct WholeBookRows: View {
    @Environment(AppModel.self) private var model
    let book: String
    let outline: BookOutline.Built
    let text: WholeBookText

    var body: some View {
        BesideOrAbove { beside in
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(outline.paragraphs.enumerated()), id: \.element.id) { i, p in
                    if let d = outline.divisions.first(where: { $0.paragraphs.lowerBound == i }) {
                        Text(d.title.isEmpty ? "Division" : d.title).font(.headline).foregroundStyle(Theme.accent)
                            .padding(.top, i == 0 ? 0 : 10)
                    }
                    WholeBookRow(book: book, paragraph: p, text: text, beside: beside)
                }
            }
        }
    }
}

/// Chooses beside or above from the width offered: a flexible frame takes exactly the offered width
/// before it's read, so what the rows show never feeds back into the choice (native/AGENTS.md › Layout).
private struct BesideOrAbove<Content: View>: View {
    @ViewBuilder let content: (CGFloat?) -> Content
    @State private var width: CGFloat = 0

    var body: some View {
        content(WholeBookText.titleColumn(offered: width))
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

private struct WholeBookRow: View {
    @Environment(AppModel.self) private var model
    let book: String
    let paragraph: BookOutline.Paragraph
    let text: WholeBookText
    let beside: CGFloat?

    var body: some View {
        let words = text.paragraph(from: paragraph.start, through: paragraph.end)
        let reading = Text(words.text)
            .lineSpacing(CGFloat(model.scriptureFontSize) * 0.32)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        Group {
            if let beside {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    title.frame(width: beside, alignment: .trailing).multilineTextAlignment(.trailing)
                    reading
                }
            } else {
                VStack(alignment: .leading, spacing: 4) { title; reading }
            }
        }
        .contextMenu {
            // On the iPhone the page's sheet closes first, so the Bible isn't moved behind it.
            Button("Open in the Bible") { model.leaveBookPage { model.goTo("\(book) \(paragraph.start.label)") } }
            Button("Copy") { BookPageCopy.copy(words.plain) }
        }
        .accessibilityIdentifier("wholebook.paragraph.\(paragraph.start.label)")
    }

    private var title: some View {
        VStack(alignment: beside == nil ? .leading : .trailing, spacing: 1) {
            if !paragraph.shown.isEmpty {
                Text(paragraph.shown).font(.caption.weight(paragraph.isHis ? .semibold : .regular))
                    .foregroundStyle(paragraph.isHis ? Theme.ink : Theme.muted)
                    .italic(!paragraph.isHis)
            }
            Text(paragraph.range).font(.caption2).foregroundStyle(Theme.faint)
        }
    }
}

enum BookPageCopy {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
