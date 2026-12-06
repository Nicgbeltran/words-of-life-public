import SwiftUI

/// A read-only list until an explicit Place or Remove. The Bible stays selectable beside it.
struct UnanchoredMarksView: View {
    @Environment(AppModel.self) private var model
    let reference: History.Reference

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Unanchored marks").font(Theme.zoneTitle)
            Text("\(reference.book) \(reference.chapter)").foregroundStyle(Theme.muted)
            if let chapter = model.library.chapter(reference.book, reference.chapter) {
                let rows = model.unanchoredMarks(in: chapter)
                if rows.isEmpty { Text("No unanchored marks here.").foregroundStyle(Theme.muted) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(row.quote)
                                HStack {
                                    Text(row.mark.map { model.highlightDescription($0) } ?? "Ink")
                                    Text(row.date, style: .date)
                                }.font(Theme.small).foregroundStyle(Theme.muted)
                                if let mark = row.mark {
                                    if let note = model.actions.linkedNoteUID(for: mark) {
                                        Text("Linked to a note").font(Theme.small).foregroundStyle(Theme.muted)
                                        Button("Open Note") { if let note = model.actions.note(note) { model.open(note) } }
                                    } else {
                                        Button("Place on Selected Words") { model.placeUnanchoredMark(mark, in: chapter) }
                                            .disabled(!canPlace(chapter))
                                            .accessibilityIdentifier("unanchored.place." + row.id)
                                    }
                                    Button("Remove highlight", role: .destructive) { model.removeHighlight(mark) }
                                } else if let ink = row.ink {
                                    Button("Remove", role: .destructive) { _ = model.savePage(ink: true) { try model.actions.erase(ink) } }
                                }
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("unanchored.row." + row.id)
                            Divider()
                        }
                    }
                }
            }
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func canPlace(_ chapter: Library.Chapter) -> Bool {
        guard model.surface == nil, let own = model.unanchoredChapter, let selected = model.selectedAnchor() else { return false }
        return own.book == chapter.book && own.chapter == chapter.chapter && selected.resource == StudyBible.id
    }
}
