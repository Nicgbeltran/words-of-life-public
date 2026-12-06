import Foundation

/// Extra scheduled days add to the original weekday/date pin, including an empty schedule.
enum PrayerScheduleResolution {
    static func pin(_ original: PrayerDealer.Pin, schedule: PrayerSchema.Schedule?, on day: String, weekday: Int) -> PrayerDealer.Pin {
        schedule?.pinned(on: day, weekday: weekday) == true ? .date(day) : original
    }

    static func importantDays(_ original: PrayerDealer.Pin, schedule: PrayerSchema.Schedule?) -> [String] {
        var days: [String] = []
        if case .date(let day) = original { days.append(day) }
        days += [schedule?.startsOn, schedule?.dailyFrom].compactMap { $0 }
        var seen = Set<String>()
        return days.filter { seen.insert($0).inserted }
    }
}
