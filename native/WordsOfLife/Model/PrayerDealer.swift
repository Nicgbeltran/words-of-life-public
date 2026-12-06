import Foundation

/// Ebenezer's daily hand (docs/prayer-plan.md): pure inputs, with no study or device settings.
enum PrayerDealer {
    enum Pin: Equatable {
        case none
        case weekday(Int) // Gregorian: Sunday = 1, Monday = 2, … Saturday = 7.
        case date(String)

        func matches(day: String, weekday: Int) -> Bool {
            switch self {
            case .none: return false
            case .weekday(let value): return value == weekday
            case .date(let value): return value == day
            }
        }
    }

    struct Candidate: Equatable {
        let uid: String
        /// Imported requests keep their original basename; new requests use their uid.
        let dealKey: String
        /// Pins follow the saved rank, then uid; rank does not order the rest.
        let rank: Double
        let category: String
        let priority: Int // High = 0, normal = 1, low = 2.
        let lastPrayedOn: String?
        let pin: Pin
        /// Who it's for (`personKey`): a hand holds one request per person (decision 187). Empty
        /// means no one in particular (a topic), and those are never held back.
        var person: String = ""
    }

    /// "person/<uid>" for a request for someone, "self" for one for himself, "" for a topic.
    static func personKey(subjectKind: String, personUID: String?) -> String {
        switch subjectKind {
        case "person": return personUID.map { "person/" + $0 } ?? ""
        case "self": return "self"
        default: return ""
        }
    }

    struct Day: Equatable {
        let key: String // yyyy-MM-dd
        let weekday: Int // Gregorian: Sunday = 1.
    }

    /// The supplied instant's day in the shared IANA time zone. An invalid zone returns nil,
    /// rather than silently using this device's zone. Neither calendar nor locale is implicit.
    static func day(for date: Date, timeZoneID: String) -> Day? {
        guard let zone = TimeZone(identifier: timeZoneID) else { return nil }
        let locale = Locale(identifier: "en_US_POSIX")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = locale
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day,
              let weekday = parts.weekday else { return nil }
        let key = String(format: "%04d-%02d-%02d", locale: locale, year, month, day)
        return Day(key: key, weekday: weekday)
    }

    /// Ebenezer's unsigned 32-bit hash, over UTF-16 code units (including surrogate pairs).
    static func hash(_ text: String) -> UInt32 {
        var h: UInt32 = 5381
        for unit in text.utf16 { h = h &* 33 &+ UInt32(unit) }
        h ^= h >> 16
        h = h &* 2246822507
        h ^= h >> 13
        h = h &* 3266489909
        h ^= h >> 16
        return h
    }

    /// Takes validated, active, daily-enabled, unique logical requests only. The caller excludes
    /// answered, resting, removed and monument requests, validates day keys and finite ranks,
    /// and derives lastPrayedOn from live prayer events strictly before this dealing day.
    /// Pins count toward quota, can exceed it, and deliberately skip the category counter.
    /// One request per person (decision 187): a person a pin or an earlier pick already has is
    /// skipped, so a short hand beats two requests for the same person.
    static func deal(active: [Candidate], day: String, weekday: Int,
                     quota: Int = 5, perCategory: Int = 1) -> [String] {
        let pins = active.filter { $0.pin.matches(day: day, weekday: weekday) }.sorted {
            ($0.rank, $0.uid) < ($1.rank, $1.uid)
        }
        let pool = active.filter { !$0.pin.matches(day: day, weekday: weekday) }.sorted {
            ($0.lastPrayedOn ?? "0000-00-00", $0.priority, hash(day + $0.dealKey), $0.uid)
                < ($1.lastPrayedOn ?? "0000-00-00", $1.priority, hash(day + $1.dealKey), $1.uid)
        }

        var hand = pins.map(\.uid)
        var selected = Set(hand)
        var people = Set(pins.map(\.person).filter { !$0.isEmpty })
        func freePerson(_ item: Candidate) -> Bool { item.person.isEmpty || !people.contains(item.person) }
        var categories: [String: Int] = [:] // Pins deliberately absent.
        for item in pool {
            guard hand.count < quota else { break }
            let count = categories[item.category, default: 0]
            guard count < perCategory, freePerson(item) else { continue }
            hand.append(item.uid)
            selected.insert(item.uid)
            if !item.person.isEmpty { people.insert(item.person) }
            categories[item.category] = count + 1
        }
        for item in pool {
            guard hand.count < quota else { break }
            guard freePerson(item), selected.insert(item.uid).inserted else { continue }
            hand.append(item.uid)
            if !item.person.isEmpty { people.insert(item.person) }
        }
        return hand
    }

    /// How many of his own requests (person "self") Pray for holds each day, after the others.
    static let forMe = 4

    /// Pray for (decision 187): `quota` requests for other people, one per person, then `forMe` of
    /// his own. Each part is dealt as `deal` deals, so both turn over day by day the same way.
    static func dealDaily(active: [Candidate], day: String, weekday: Int,
                          quota: Int = 5, perCategory: Int = 1, forMe: Int = forMe) -> [String] {
        let others = active.filter { $0.person != "self" }
        let mine = active.filter { $0.person == "self" }.map { c -> Candidate in var c = c; c.person = ""; return c }
        return deal(active: others, day: day, weekday: weekday, quota: quota, perCategory: perCategory)
            + deal(active: mine, day: day, weekday: weekday, quota: forMe, perCategory: perCategory)
    }

    /// Hands for one day, with unique candidateUIDs: the smallest uid wins without consulting
    /// clocks or combining entries. The caller resolves physical copies of the same candidate.
    static func winningHand<Hand>(_ hands: [Hand], candidateUID: KeyPath<Hand, String>) -> Hand? {
        hands.min { $0[keyPath: candidateUID] < $1[keyPath: candidateUID] }
    }
}

extension PrayerDealer {
    static func date(_ day: String) -> Date? {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        guard let date = f.date(from: day), f.string(from: date) == day else { return nil }
        return date
    }
    static func days(from start: String, to end: String) -> Int? {
        guard let a = date(start), let b = date(end) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.dateComponents([.day], from: a, to: b).day
    }
    static func boundaries(day: String, timeZoneID: String) -> (Date, Date)? {
        guard let zone = TimeZone(identifier: timeZoneID), let utc = date(day) else { return nil }
        var utcCalendar = Calendar(identifier: .gregorian); utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = utcCalendar.dateComponents([.year, .month, .day], from: utc)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        guard let start = calendar.date(from: parts), let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return (start, end)
    }
}
