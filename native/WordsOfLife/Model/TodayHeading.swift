import Foundation

// The words of the redesign's Today heading and sidebar (docs/redesign.md › "Today" and "The window
// and the sidebar"; decision 80), kept apart from the views so they can be tested: the day as a
// calendar page shows it, the line under it, and the short forms the sidebar's rows and chips use.

/// Today's heading as a calendar page: "7", "Wednesday", "OCTOBER · 2026", and the line under it
/// (the days read this month, the day of the plan, how many are waiting), each part only when there's something
/// to say.
struct TodayHeading: Equatable {
    var day: String
    var weekday: String
    var monthYear: String
    /// "Read on 12 days this month", nil before a chapter's been read this month. Never a run of
    /// days: a missed day takes nothing away (lane w1-frontdoor; the streak was retired).
    var daysRead: String?
    /// "Day 280 of M‘Cheyne’s calendar", nil without a plan under way.
    var plan: String?
    /// "3 waiting for you", nil when nothing is.
    var waiting: String?

    /// The line under the date, its parts in order.
    var line: [String] { [daysRead, plan, waiting].compactMap { $0 } }

    /// `today` is a day as the app keeps days ("2026-10-07"); `plan` the plan under way, by name,
    /// and the day it started. English names, as the rest of the app's words are.
    static func make(today: String, daysRead: Int, plan: (name: String, startOn: String)?, waiting: Int,
                     locale: Locale = Locale(identifier: "en_GB")) -> TodayHeading {
        let date = Day.date(today) ?? .now
        let f = DateFormatter()
        f.locale = locale
        f.dateFormat = "d"
        let day = f.string(from: date)
        f.dateFormat = "EEEE"
        let weekday = f.string(from: date)
        f.dateFormat = "MMMM"
        let month = f.string(from: date).uppercased(with: locale)
        f.dateFormat = "yyyy"
        let year = f.string(from: date)
        var planWords: String?
        if let plan, !plan.name.isEmpty, !plan.startOn.isEmpty, plan.startOn <= today {
            planWords = "Day \((Day.between(plan.startOn, today) + 1).formatted()) of \(plan.name)"
        }
        return TodayHeading(day: day, weekday: weekday, monthYear: "\(month) · \(year)",
                            daysRead: FrontDoor.daysReadLine(daysRead),
                            plan: planWords,
                            waiting: waiting > 0 ? "\(waiting) waiting for you" : nil)
    }
}

/// Short forms for the sidebar's rows and chips.
enum RailWords {
    /// A sermon's day beside its title: "5 Oct" this year, "28 Sep 2025" another, nil without one.
    static func shortDay(_ day: String?, today: String) -> String? {
        guard let day, let date = Day.date(day) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = day.prefix(4) == today.prefix(4) ? "d MMM" : "d MMM yyyy"
        return f.string(from: date)
    }

    /// A chapter as a chip names it: "Romans 8", "Psalm 121" (one psalm, as the Today page says it).
    static func chapter(_ book: String, _ chapter: Int) -> String {
        "\(book == "Psalms" ? "Psalm" : book) \(chapter)"
    }
}
