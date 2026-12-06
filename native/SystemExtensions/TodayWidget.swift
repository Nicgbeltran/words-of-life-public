import SwiftUI
import WidgetKit

/// The Today widget (lane system-extensions, decision 176): today's reading, by passage and plan name
/// only, never words he wrote. It reads the app's snapshot (TodayWidgetSnapshot) and writes nothing;
/// one not dated today is no snapshot. The whole widget opens Today; the medium one adds Listen.
struct TodayWidgetEntry: TimelineEntry {
    let date: Date
    var snapshot: TodayWidgetSnapshot?
}

struct TodayWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayWidgetEntry { .init(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (TodayWidgetEntry) -> Void) { completion(entry(at: .now)) }
    private func entry(at date: Date) -> TodayWidgetEntry {
        let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TodayWidgetSnapshot.group)
        return .init(date: date, snapshot: TodayWidgetSnapshot.read(in: root))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayWidgetEntry>) -> Void) {
        let now = entry(at: .now)
        // At midnight yesterday's reading stops showing (the entry's date is past its day).
        let midnight = now.snapshot?.nextMidnight(after: now.date) ?? now.date.addingTimeInterval(3_600)
        completion(Timeline(entries: [now, TodayWidgetEntry(date: midnight, snapshot: now.snapshot)], policy: .after(midnight)))
    }
}

struct TodayWidget: Widget {
    let kind = "WordsOfLifeToday"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TodayWidgetProvider()) { entry in
            TodayWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("Today's reading, and Listen to it.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayWidgetEntry
    var body: some View {
        let shown = entry.snapshot.flatMap { $0.isFor(entry.date) ? $0 : nil }
        VStack(alignment: .leading, spacing: 4) {
            Label("Today", systemImage: "sun.max").font(.caption.bold()).foregroundStyle(.secondary)
            if let shown {
                Text(shown.passage).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                Text(shown.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if family == .systemMedium {
                    Spacer(minLength: 0)
                    HStack(spacing: 12) {
                        if let listen = shown.listen {
                            Link(destination: listen) { Label("Listen", systemImage: "headphones").font(.caption.weight(.medium)) }
                        }
                        if let memory = URL(string: "wordsoflife://memory") {
                            Link(destination: memory) { Label("Memory", systemImage: "brain.head.profile").font(.caption.weight(.medium)) }
                        }
                        if let voice = URL(string: "wordsoflife://voice-capture") {
                            Link(destination: voice) { Label("Voice", systemImage: "mic.fill").font(.caption.weight(.medium)) }
                        }
                    }
                }
            } else {
                Text("Open Words of Life").font(.headline)
                Text("for today's reading").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(shown?.today ?? URL(string: "wordsoflife://today"))
    }
}
