import SwiftUI

/// The iPhone's Compare: the two works on the verses one under the other, each under its name, open
/// at once in one column. On the Mac and iPad, Compare shows them beside the text as before; the
/// iPhone has no room for two, and its column's tabs aren't changed by comparing.
struct CommentaryCompareSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pair: CommentaryPair

    var body: some View {
        let place = pair.place
        let found = model.openLibrary.commentaries(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                   only: [pair.first, pair.second])
        let ordered = [pair.first, pair.second].compactMap { id in found.first { $0.source.id == id } }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(ordered) { shown in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("◆").foregroundStyle(ContentKind.commentary.color).accessibilityHidden(true)
                                Text(shown.source.short).font(Theme.cardTitle).foregroundStyle(Theme.ink)
                                Text(shown.source.name).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            ForEach(shown.comments) { c in
                                // A work's reprinted verse is folded behind As printed, as beside the text.
                                let parts = PrintedVerseMemo.shared.parts(source: shown.source.id, book: place.book, chapter: place.chapter,
                                                                          verse: c.verse, last: c.last, text: c.text, library: model.openLibrary)
                                VStack(alignment: .leading, spacing: 3) {
                                    AsPrintedRow(printed: parts?.printed, work: shown.source.short) {
                                        Text(c.label).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                                    }
                                    LongText(text: parts?.note ?? c.text, lines: 10, size: 15,
                                             ready: parts.flatMap { $0.keyed.isEmpty ? nil : CommentTextMemo.shared.text(
                                                source: shown.source.id, book: place.book, chapter: place.chapter, verse: c.verse,
                                                last: c.last, text: c.text, greek: [], model: model) },
                                             context: PassageRef(book: place.book, chapter: place.chapter, verse: c.verse))
                                }
                            }
                            Attribution(OpenLibrary.credit(shown.source))
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("compare.\(shown.source.id)")
                        if shown.id != ordered.last?.id { Divider() }
                    }
                    if ordered.count < 2 {
                        Text(ordered.isEmpty ? "Neither has anything on \(place.name)." : "Only \(ordered[0].source.short) has something on \(place.name).")
                            .font(.callout).foregroundStyle(Theme.muted)
                    }
                }
                .padding(16)
            }
            .navigationTitle(place.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}
