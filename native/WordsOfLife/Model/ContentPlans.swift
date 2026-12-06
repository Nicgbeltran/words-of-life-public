import Foundation

// Two calendar plans and a people group a day (lane content-plans, docs/lanes/content-plans.md).
// Both plans are calendar plans (Daily.calendars): starting one copies each day's readings into the
// ReadingPlan, so the Mac and the iPad read the same days, and its progress is the reading log as for
// any plan. A day with no readings isn't a reading day (Daily.calendarStatus).
extension Daily {
    // The Five Day Bible Reading Schedule (server/fiveday.py): 52 weeks of five readings, kept as printed.
    static let fiveDay = "fiveday"
    static let fiveDayName = "Five Day Bible Reading Schedule"
    static let fiveDayWeeks = 52, fiveDayPerWeek = 5
    static let fiveDayAttribution = "The Five Day Bible Reading Schedule (2026 edition, Lower Light Publications; fivedaybiblereading.com), "
        + "free to copy unaltered: its readings as printed, Monday to Friday, with the weekend to catch up."
    /// The weekdays its readings fall on.
    static let fiveDayWeekdays: Set<String> = ["mon", "tue", "wed", "thu", "fri"]

    /// The schedule's 260 readings laid on the days from `start`: the next reading on each Monday to
    /// Friday, none on Saturday and Sunday, ending on the day of its last reading. Empty when the
    /// library hasn't every reading (library.sqlite3's reading_calendar, plan "fiveday", "W01-1"…"W52-5").
    static func fiveDayDays(_ calendar: [String: [String]], start: String) -> [[String]] {
        let keys = (1...fiveDayWeeks).flatMap { w in (1...fiveDayPerWeek).map { String(format: "W%02d-%d", w, $0) } }
        let readings = keys.compactMap { calendar[$0] }
        guard readings.count == keys.count, Day.date(start) != nil else { return [] }
        var days: [[String]] = [], next = 0
        while next < readings.count {
            let day = Day.adding(days.count, to: start)
            if ReadingSchedule.weekday(day).map(fiveDayWeekdays.contains) ?? false {
                days.append(readings[next]); next += 1
            } else {
                days.append([])
            }
        }
        return days
    }

    // Professor Grant Horner's Bible-reading system: a chapter a day from each of ten lists, each list
    // starting again when it ends, so the ten never fall together the same way twice. A method, not a
    // text: the lists are ranges of the library's books.
    static let horner = "horner"
    static let hornerName = "Horner’s ten lists"
    static let hornerLength = 365
    static let hornerAttribution = "Professor Grant Horner’s Bible-reading system: ten chapters a day, one from each list, each list starting again "
        + "when it ends. A new plan starts every list again at its first chapter."
    static let hornerLists: [[String]] = [
        ["Matthew", "Mark", "Luke", "John"],
        ["Genesis", "Exodus", "Leviticus", "Numbers", "Deuteronomy"],
        ["Romans", "1 Corinthians", "2 Corinthians", "Galatians", "Ephesians", "Philippians", "Colossians", "Hebrews"],
        ["1 Thessalonians", "2 Thessalonians", "1 Timothy", "2 Timothy", "Titus", "Philemon", "James", "1 Peter", "2 Peter",
         "1 John", "2 John", "3 John", "Jude", "Revelation"],
        ["Job", "Ecclesiastes", "Song of Solomon"],
        ["Psalms"],
        ["Proverbs"],
        ["Joshua", "Judges", "Ruth", "1 Samuel", "2 Samuel", "1 Kings", "2 Kings", "1 Chronicles", "2 Chronicles", "Ezra",
         "Nehemiah", "Esther"],
        ["Isaiah", "Jeremiah", "Lamentations", "Ezekiel", "Daniel", "Hosea", "Joel", "Amos", "Obadiah", "Jonah", "Micah",
         "Nahum", "Habakkuk", "Zephaniah", "Haggai", "Zechariah", "Malachi"],
        ["Acts"],
    ]

    /// `length` days of ten readings ("Matthew 1", "Genesis 1", …), each list round and round; empty
    /// when the library lacks one of its books.
    static func hornerDays(books: [Library.Book], length: Int = hornerLength) -> [[String]] {
        let chapters = Dictionary(books.map { ($0.name, $0.chapters) }, uniquingKeysWith: { a, _ in a })
        let lists = hornerLists.map { list in list.flatMap { book in (1...max(1, chapters[book] ?? 0)).map { "\(book) \($0)" } } }
        guard hornerLists.joined().allSatisfy({ (chapters[$0] ?? 0) > 0 }) else { return [] }
        return (0..<length).map { day in lists.map { $0[day % $0.count] } }
    }
}

/// An unreached people group (Joshua Project's data; server/joshua.py's `people_groups`), shown at the
/// foot of Pray for: one a prayer day. Reference data only, never kept in the study.
struct PeopleGroup: Hashable {
    var peopleID: Int, countryCode: String, country: String, name: String
    var population: Int?, religion: String, evangelical: Double?, language: String, bible: String
    /// Its page on joshuaproject.net.
    var url: URL? { URL(string: "https://joshuaproject.net/people_groups/\(peopleID)/\(countryCode)") }
    static let credit = "Data provided by Joshua Project"
    static let creditURL = URL(string: "https://joshuaproject.net")!

    /// The day's place among `count` groups: days since 2001-01-01, round them (server/joshua.py index).
    static func index(day: String, count: Int) -> Int? {
        guard count > 0, Day.date(day) != nil else { return nil }
        let n = Day.between("2001-01-01", day)
        return ((n % count) + count) % count
    }

    /// "61,000 people · Sikhism · 0% evangelical · Punjabi, Western · Bible: New Testament"
    var facts: String {
        var out: [String] = []
        if let population { out.append("\(population.formatted()) people") }
        if !religion.isEmpty { out.append(religion) }
        if let evangelical { out.append("\(evangelical.formatted(.number.precision(.fractionLength(0...2))))% evangelical") }
        if !language.isEmpty { out.append(language) }
        if !bible.isEmpty { out.append("Bible: " + bible) }
        return out.joined(separator: " · ")
    }
}

extension OpenLibrary {
    /// The unreached people group for a day (yyyy-MM-dd; Pray for passes its prayer day); nil before the
    /// library holds Joshua Project's table.
    func peopleGroup(on day: String) -> PeopleGroup? {
        guard let db, hasTable("people_groups") else { return nil }
        var count = 0
        db.query("SELECT COUNT(*) FROM people_groups", []) { count = $0.int(0) }
        guard let index = PeopleGroup.index(day: day, count: count) else { return nil }
        var found: PeopleGroup?
        db.query("SELECT people_id,country_code,country,name,population,religion,evangelical,language,bible FROM people_groups WHERE ord=?", [index]) { r in
            found = PeopleGroup(peopleID: r.int(0), countryCode: r.text(1), country: r.text(2), name: r.text(3),
                                population: r.optionalInt(4), religion: r.text(5),
                                evangelical: r.optionalInt(6) == nil ? nil : r.double(6), language: r.text(7), bible: r.text(8))
        }
        return found
    }
}
