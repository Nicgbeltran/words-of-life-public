import SwiftUI

struct VerseStoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    let reference: History.Reference
    private var anchor: Anchor? {
        guard let chapter = model.library.chapter(reference.book, reference.chapter), let verse = reference.verse else { return nil }
        return try? StudyActions.anchor(in: chapter, start: verse, end: verse, resource: reference.resource)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading) {
                    Text("This verse's history").font(.headline)
                    Text("\(reference.book) \(reference.chapter):\(reference.verse ?? 1)").font(.caption)
                }
                Spacer()
                if !inTab { Button("Done") { dismiss() } }
            }
            if let anchor {
                Button("New Note on Verse \(reference.verse ?? 1)") {
                    guard model.historyReturnToNow() else { return }
                    _ = model.newNote(on: anchor)
                    if !inTab { dismiss() }
                }.accessibilityIdentifier("history.newNoteOnVerse")
                NoteAttachmentHereButton(target: anchor)
                    .disabled(!model.historyIsNow)
            }
            List(History.verseStory(model.historyData, reference: reference)) { row in
                Button { open(row) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title).font(.body.bold())
                        Text(row.at.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        if !row.detail.isEmpty { Text(DrawingFormat.typedWords(of: row.detail)).lineLimit(3) }
                    }
                }.buttonStyle(.plain).accessibilityIdentifier("history.story." + row.kind)
            }
        }.padding().sheetSize(minWidth: 420, minHeight: 360)
        .accessibilityElement(children: .contain).accessibilityIdentifier("history.story")
    }
    private func open(_ row: History.StoryRow) {
        switch row.kind {
        case "note": model.openEarlierVersions(.init(kind: "note", item: row.item))
        case "highlight":
            model.jump(to: .init(book: row.reference.book, chapter: row.reference.chapter))
            model.openEarlierVersions(.init(kind: "highlight", item: row.item))
        case "sermon": model.openSermon(row.item)
        case "ink", "writing":
            model.jump(to: .init(book: row.reference.book, chapter: row.reference.chapter))
            model.selection = .init(start: row.reference.verse ?? 1, end: row.reference.verse ?? 1)
            model.revealToken += 1
            model.openEarlierVersions(.init(kind: row.kind == "ink" ? "ink" : "place", item: row.item))
        default:
            model.jump(to: .init(book: row.reference.book, chapter: row.reference.chapter))
            model.goToVerse(row.reference.verse ?? 1)
        }
        if !inTab { dismiss() }
    }
}

struct BibleHistoryBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if !model.historyIsNow {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    if model.historyIsFresh {
                        Text("Reading fresh")
                        Text("·").accessibilityHidden(true)
                        Button("Show My Marks") { model.showHistoryMode(.now) }.accessibilityIdentifier("history.backToNow")
                    } else if case .asOf(let date) = model.historyMode {
                        Text("Your Bible as in " + date.formatted(.dateTime.day().month(.abbreviated).year()))
                        Text("·").accessibilityHidden(true)
                        Button("Back to Now") { model.showHistoryMode(.now) }.accessibilityIdentifier("history.backToNow")
                    }
                    Spacer(minLength: 0)
                }.font(.caption.bold())
                if let page = model.historyPage, !page.unavailable.isEmpty {
                    Text(page.unavailable.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(10).background(Theme.card).accessibilityElement(children: .contain).accessibilityIdentifier("history.bar")
        }
    }
}

struct BibleDatePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    private var years: [Int] {
        let data = model.historyData
        let first = (data.marks.map(\.at) + data.notes.map(\.at) + data.pieces.map { $0.row.createdAt }).min() ?? .now
        let calendar = Calendar.current
        let start = calendar.component(.year, from: first), end = calendar.component(.year, from: .now)
        return start <= end ? Array(start...end).reversed() : [end]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Show My Bible as in…").font(.headline)
            DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date).accessibilityIdentifier("history.date")
            ScrollView(.horizontal) {
                HStack {
                    ForEach(years, id: \.self) { year in
                        Button(String(year)) {
                            date = min(.now, Calendar.current.date(from: DateComponents(year: year, month: 12, day: 31)) ?? .now)
                        }.accessibilityIdentifier("history.year.\(year)")
                    }
                }
            }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Show My Bible as in…") {
                    let start = Calendar.current.startOfDay(for: date)
                    let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? date
                    model.showHistoryMode(.asOf(end.addingTimeInterval(-0.001))); dismiss()
                }.accessibilityIdentifier("history.showDate")
            }
        }.padding().sheetSize(minWidth: 360)
    }
}
