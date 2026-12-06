import SwiftUI

/// A passage seen where you are, without leaving the chapter (Codex's iPad review, 2026-10-06:
/// "peek, pin and return"): its verses with one on either side, then Open (Back returns),
/// Copy with reference, Add to note while a note is open, and Keep as your link where offered.
/// A cross-reference or a linked passage opens this rather than taking the reader away.
struct PassagePeek: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var multipleWindows
    let passage: Daily.Passage
    /// Keep this passage as your own link from the selected verses (cross-references).
    var keep: (() -> Void)? = nil

    var body: some View {
        let p = passage
        let quote = model.passageQuote(p)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(p.label).font(.headline)
                Spacer()
                Text(StudyBible.id).font(.caption2).foregroundStyle(.secondary)
            }
            ScrollView {
                verses.font(.reading(17)).lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 320)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions(quote: quote) }
                VStack(alignment: .leading, spacing: 8) { actions(quote: quote) }
            }
            .controlSize(.regular)
        }
        .padding(16)
        .frame(minWidth: 300, idealWidth: 420, maxWidth: 480)
        .presentationCompactAdaptation(.popover)
        // Try one verse's "read a related passage" is done (Walkthrough.swift).
        .onAppear { model.walkthroughSawPeek() }
    }

    @ViewBuilder private func actions(quote: String?) -> some View {
        Button {
            dismiss()
            model.show(PassageRef(book: passage.book, chapter: passage.chapter, verse: passage.start,
                                  endVerse: passage.end == passage.start ? nil : passage.end))
        } label: { Label("Open", systemImage: "arrow.right.circle") }
        .buttonStyle(.borderedProminent)
        if multipleWindows {
            // Beside this one (Stage Manager on iPad, another window on the Mac), with its own panels.
            Button {
                dismiss()
                openWindow(value: WindowPlace(book: passage.book, chapter: passage.chapter, verse: passage.start,
                                              endVerse: passage.end == passage.start ? nil : passage.end))
            } label: { Label("New window", systemImage: "macwindow.badge.plus") }
            .help("Open this passage in a window of its own")
        }
        Button { model.copyPassage(passage) } label: { Label("Copy", systemImage: "doc.on.doc") }
            .disabled(quote == nil)
            .help("The verses with their reference")
        if model.editing != nil {
            Button { model.addPassageToNote(passage); dismiss() } label: { Label("Add to note", systemImage: "text.badge.plus") }
                .disabled(quote == nil)
                .help(model.addsToHandwriting ? "Put these verses, with their reference, on the handwritten page, in a box to drag into place"
                      : "Put these verses, with their reference, in the open note")
        }
        // Its reference alone: cited in the sermon you're in, else in the open note (SermonPage.swift).
        AddReferenceOnlyButton(passage: passage) { dismiss() }
        if let keep {
            Button { keep(); dismiss() } label: { Label("Keep as link", systemImage: "link") }
                .help("Keep this as your own link from the selected verses")
        }
    }

    /// The passage's verses, numbered, with the verse before and after in grey.
    private var verses: Text {
        let p = passage
        var text = Text("")
        for n in max(1, p.start - 1)...(p.end + 1) {
            guard let words = model.library.verseText(p.book, p.chapter, n) else {
                // A verse missing in the source is said to be missing, never filled in.
                if n >= p.start && n <= p.end { text = text + Text(" \(n) ").font(.caption) + Text("[missing in the source] ").foregroundStyle(.secondary) }
                continue
            }
            let inside = n >= p.start && n <= p.end
            let number = Text("\(n) ").font(.caption).baselineOffset(5).foregroundStyle(Theme.accent)
            text = text + number + Text(words + " ").foregroundStyle(inside ? .primary : .secondary)
        }
        return text
    }
}
