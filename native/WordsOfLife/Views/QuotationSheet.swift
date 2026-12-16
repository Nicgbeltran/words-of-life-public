import SwiftUI

/// "Quote in note" beside a commentary's words, a lexicon's entry: the excerpt with its work and
/// place (newcomer walkthrough, idea 42). It opens QuotationSheet to trim the words first; with no
/// note open (and verses to put one on) it starts a note.
struct QuoteButton: View {
    @Environment(AppModel.self) private var model
    let quotation: Quotation
    /// Where a new note goes when none is open; nil: only into an open note.
    var passage: Daily.Passage?
    var clippingSource: ClippingSource?
    /// Lazy source builder (avoids reading full vault docs / sermons on MainActor while scrolling Beside).
    var resolveClippingSource: (() -> ClippingSource?)? = nil
    @State private var open = false

    var body: some View {
        HStack(spacing: 10) {
        if model.editing != nil || passage != nil {
            Button { open = true } label: {
                Label(model.editing != nil ? "Quote in note" : "Quote in a new note", systemImage: "text.quote")
            }
            .font(.caption).buttonStyle(.borderless)
            .help(model.editing != nil ? "Put these words in your note with where they come from (you choose the words first)"
                  : "Start a note with these words and where they come from")
            .sheet(isPresented: $open) { QuotationSheet(quotation: quotation, passage: passage) }
        }
        if let resolveClippingSource {
            KeepClippingButton(words: quotation.words, resolveSource: resolveClippingSource)
        } else if let clippingSource {
            KeepClippingButton(words: quotation.words, source: clippingSource)
        }
        }
    }
}

/// The excerpt to keep, with the line naming its work and place below it: the words selected in it
/// (the author, 2026-10-12: "whatever I highlight is copied over"), or, with none selected, all of it
/// as trimmed by hand. Into a handwritten note it goes on the page (AppModel.addToHandwrittenPage).
struct QuotationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let quotation: Quotation
    let passage: Daily.Passage?
    @State private var words: String
    /// The words selected in the box (nil: none), which are all that's quoted then.
    @State private var chosen: String?

    init(quotation: Quotation, passage: Daily.Passage?) {
        self.quotation = quotation
        self.passage = passage
        _words = State(initialValue: quotation.words.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        let into = model.editing
        VStack(alignment: .leading, spacing: 10) {
            Text(into.map { "Quote in your note on \(model.heading($0.anchor))" } ?? "A new note on \(passage?.label ?? "these verses")")
                .font(.headline)
            Text("Select the words you want, and only they go over (or delete the rest). They go "
                 + (into != nil && model.addsToHandwriting ? "on your handwritten page" : "into the note")
                 + " in quotation marks, with where they come from on the line below.")
                .font(.caption).foregroundStyle(.secondary)
            Group {
                if #available(macOS 15, iOS 18, *) {
                    QuoteWordsEditor(text: $words, chosen: $chosen)
                } else {
                    TextEditor(text: $words)
                }
            }
            .font(.reading(15))
            .frame(minHeight: 220)
            .scrollContentBackground(.hidden)
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
            if let chosen {
                let count = chosen.split(whereSeparator: \.isWhitespace).count
                Label("Just the \(count == 1 ? "word" : "\(count) words") selected", systemImage: "text.cursor")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tint)
            }
            Text("— " + quotation.work + (quotation.place.isEmpty ? "" : ", " + quotation.place))
                .font(.callout.italic()).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(into == nil ? "Start the note" : model.addsToHandwriting ? "Add to the page"
                       : into?.draftUID != nil || !(into?.otherHeads.isEmpty ?? true) ? "Add to note" : "Add to note and save") {
                    var q = quotation
                    q.words = chosen ?? words
                    model.addQuotation(q, newNoteOn: passage)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled((chosen ?? words).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .sheetSize(minWidth: 520, minHeight: 440)
    }
}

/// The quotation's words, editable, telling the sheet which of them are selected.
@available(macOS 15, iOS 18, *)
struct QuoteWordsEditor: View {
    @Binding var text: String
    @Binding var chosen: String?
    @State private var selection: TextSelection?

    var body: some View {
        TextEditor(text: $text, selection: $selection)
            .onChange(of: selection) { chosen = Self.selected(in: text, selection) }
            .onChange(of: text) { chosen = Self.selected(in: text, selection) }
    }

    static func selected(in text: String, _ selection: TextSelection?) -> String? {
        guard case .selection(let range)? = selection?.indices else { return nil }
        return Quotation.selectedWords(in: text, range)
    }
}
