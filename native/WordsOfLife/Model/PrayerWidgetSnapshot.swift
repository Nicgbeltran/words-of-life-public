import Foundation

/// A derivative snapshot for a deliberately enabled private widget preview. Generic widgets
/// need neither this file nor any study access. Never put bodies, answers or updates here.
struct PrayerWidgetSnapshot: Codable, Equatable {
    struct Row: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var prayed: Bool
    }
    var enabled: Bool
    var generatedAt: Date
    var day: String
    var zone: String
    var rows: [Row]
    static let fileName = "PrayerWidgetPreview.json"

    var expiresAt: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? TimeZone(secondsFromGMT: 0)!
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: generatedAt)) ?? generatedAt
        return min(generatedAt.addingTimeInterval(900), midnight)
    }
    func isFresh(at date: Date) -> Bool {
        guard enabled, date >= generatedAt, date < expiresAt,
              let timeZone = TimeZone(identifier: zone) else { return false }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date) == day
    }
    static func read(in root: URL?) -> Self? {
        guard let root, let data = try? Data(contentsOf: root.appending(path: fileName)), data.count <= 50_000 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

struct PrayerRecordingRoute: Identifiable, Equatable {
    var id: String { requestUID + "/" + on }
    var requestUID: String
    var on: String
    var url: URL {
        var parts = URLComponents(string: "wordsoflife://prayer/review-prayed")!
        parts.queryItems = [.init(name: "request", value: requestUID), .init(name: "on", value: on)]
        return parts.url!
    }
    static func parse(_ url: URL) -> Self? {
        guard let p = URLComponents(url: url, resolvingAgainstBaseURL: false), p.scheme == "wordsoflife", p.host == "prayer",
              p.path == "/review-prayed", p.user == nil, p.password == nil, p.port == nil, p.fragment == nil,
              let query = p.queryItems, query.count == 2,
              query.filter({ $0.name == "request" }).count == 1, query.filter({ $0.name == "on" }).count == 1,
              let uid = query.first(where: { $0.name == "request" })?.value, !uid.isEmpty, uid.count <= 300,
              !uid.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let day = query.first(where: { $0.name == "on" })?.value else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0)
        f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        guard day.count == 10, let date = f.date(from: day), f.string(from: date) == day else { return nil }
        return .init(requestUID: uid, on: day)
    }
}
