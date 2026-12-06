import SwiftUI

/// The first level of Earlier Versions… when it's opened for a page (Reader options, the View menu,
/// the iPhone's chapter menu, a book's options): the page's margins, rooms and leaves that have an
/// earlier version, in page order. A row steps into that place's versions (`VersionsView`), which
/// steps back here. Worked out when it opens (`AppModel.openPageVersions`), never while he writes.
struct PagePlacesList: View {
    @Environment(AppModel.self) private var model
    let choose: (HistoryPagePlaces.Row) -> Void

    var body: some View {
        let places = model.historyPlaces
        let data = model.historyData
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Earlier Versions…").font(.headline)
                Spacer()
                Button("Done") { model.historyTarget = nil }
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("history.versionsDone")
            }
            Text((places?.heading ?? "") + " · margins, rooms and leaves").font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("history.places.heading")
            if places?.rows.isEmpty ?? true {
                Text("Nothing written on this page has an earlier version yet.").foregroundStyle(.secondary)
                    .accessibilityIdentifier("history.places.none")
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(places?.rows ?? []) { row in
                            Button { choose(row) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.title).font(.body.bold()).multilineTextAlignment(.leading)
                                        Text(Self.detail(History.placeMoments(data, place: row.id))).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("history.place")
                        }
                    }
                }
            }
        }
        .padding().sheetSize(minWidth: 440, minHeight: 420)
        .accessibilityElement(children: .contain).accessibilityIdentifier("history.places")
    }

    /// "12 versions · last changed 5 Dec 2026 at 10:39".
    static func detail(_ moments: [History.Moment]) -> String {
        guard let last = moments.map(\.at).max() else { return "Earlier writing kept" }
        return (moments.count == 1 ? "1 version" : "\(moments.count) versions") + " · last changed "
            + last.formatted(date: .abbreviated, time: .shortened)
    }
}
