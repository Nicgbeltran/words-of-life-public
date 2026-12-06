import Foundation

/// What the Today widget shows (lane system-extensions, decision 176): today's reading, by passage and
/// plan name only, never words he wrote. The app writes it into the system group's container
/// (TodayWidgetPublishing); the widget only reads it. Shared by the app and the widget extensions, so
/// it links nothing but Foundation.
struct TodayWidgetSnapshot: Codable, Equatable {
    static let fileName = "TodayWidget.json"
    static let group = AppIdentity.appGroup

    /// The local day it is for ("2026-11-01") and that day's time zone.
    var day: String
    var zone: String
    /// "Romans 8", "Exodus 12:1-21".
    var passage: String
    /// The plan's name, or "Where you left off" for the chapter read last.
    var detail: String
    /// wordsoflife://today and wordsoflife://listen/<chapter> (StudyRoute), made by the app.
    var todayLink: String
    var listenLink: String

    static func dayString(_ date: Date, zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Only a snapshot for today counts: one from yesterday (the app not run since) is no snapshot.
    func isFor(_ date: Date) -> Bool {
        guard let timeZone = TimeZone(identifier: zone) else { return false }
        return Self.dayString(date, zone: timeZone) == day
    }

    /// The next midnight in the snapshot's zone, when the widget looks again.
    func nextMidnight(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .current
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date.addingTimeInterval(86_400)
    }

    var today: URL? { URL(string: todayLink) }
    var listen: URL? { URL(string: listenLink) }

    static func read(in root: URL?) -> Self? {
        guard let root, let data = try? Data(contentsOf: root.appending(path: fileName)), data.count <= 20_000 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}
