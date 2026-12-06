import ActivityKit
import SwiftUI
import WidgetKit

struct PrayerWidgetEntry: TimelineEntry {
    let date: Date
    var snapshot: PrayerWidgetSnapshot?
}

struct PrayerWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> PrayerWidgetEntry { .init(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (PrayerWidgetEntry) -> Void) { completion(context.isPreview ? .init(date: .now) : entry()) }
    private func entry() -> PrayerWidgetEntry {
        let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppIdentity.appGroup)
        return .init(date: .now, snapshot: PrayerWidgetSnapshot.read(in: root))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PrayerWidgetEntry>) -> Void) {
        let value = entry()
        // Include an explicit stale entry: timeline refresh budgets must not leave old private
        // titles visible indefinitely. The generic entry has no copied request words.
        let expiry = min(value.snapshot?.expiresAt ?? .now.addingTimeInterval(900), .now.addingTimeInterval(900))
        let expired = PrayerWidgetEntry(date: max(expiry, .now.addingTimeInterval(1)), snapshot: nil)
        completion(Timeline(entries: [value, expired], policy: .after(.now.addingTimeInterval(900))))
    }
}
struct PrayerEntryWidget: Widget {
    let kind = "WordsOfLifePrayerEntry"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PrayerWidgetProvider()) { entry in
            PrayerWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Prayer")
        .description("Generic entry points. A private saved-hand preview is off until you choose it in Privacy Destinations.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
struct PrayerWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PrayerWidgetEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Words of Life", systemImage: "book.closed").font(.headline)
            HStack {
                Link("Prayer", destination: URL(string: "wordsoflife://prayer/open")!).frame(maxWidth: .infinity, minHeight: 44)
                Link("Add", destination: URL(string: "wordsoflife://prayer/add")!).frame(maxWidth: .infinity, minHeight: 44)
            }
            if let snapshot = entry.snapshot, snapshot.isFresh(at: entry.date) {
                let shown = Array(snapshot.rows.prefix(family == .systemLarge ? 5 : family == .systemMedium ? 2 : 1))
                ForEach(shown) { row in
                    HStack {
                        Text(row.title).font(.callout).lineLimit(1)
                        Spacer(minLength: 0)
                        if !row.prayed {
                            Button(intent: ReviewWidgetPrayerIntent(requestUID: row.id, on: snapshot.day)) {
                                Image(systemName: "circle").frame(minWidth: 44, minHeight: 44)
                            }.accessibilityLabel("Review prayer recording for " + row.title)
                        } else { Image(systemName: "checkmark.circle").frame(minWidth: 44, minHeight: 44).accessibilityLabel("Recorded prayer") }
                    }.privacySensitive()
                }
                Text("Preview · " + snapshot.generatedAt.formatted(date: .omitted, time: .shortened)).font(.caption2)
            }
        }
    }
}

struct PrayerSessionWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrayerSessionAttributes.self) { context in
            Link(destination: URL(string: "wordsoflife://prayer/session")!) {
                Label(context.state.active ? "Prayer session · Return" : "Prayer session ended", systemImage: "hands.sparkles")
                    .padding()
            }
            .activityBackgroundTint(.black.opacity(0.1))
        } dynamicIsland: { _ in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { Text("Prayer session") }
                DynamicIslandExpandedRegion(.bottom) { Text("Return to Words of Life") }
            } compactLeading: { Image(systemName: "hands.sparkles") }
              compactTrailing: { Image(systemName: "arrow.uturn.backward") }
              minimal: { Image(systemName: "hands.sparkles") }
            .widgetURL(URL(string: "wordsoflife://prayer/session")!)
        }
    }
}
@main struct PrayerWidgets: WidgetBundle {
    var body: some Widget { TodayWidget(); PrayerEntryWidget(); PrayerSessionWidget() }
}
