import CryptoKit
import Foundation
import SwiftData

// Daily study, as the web app's server/daily.py and src/daily.ts (archive 8): Daily Review and
// On this day, the reading log and plans, Scripture memory on SM-2, links between passages, open
// questions and prayers. The rules are the same; the numbers in tests match the web app's.

// MARK: Models (CloudKit's rules: uid strings, defaults everywhere, no unique constraints)

/// When a note or highlight comes back in Daily Review. `uid` is "note/<id>" or "highlight/<id>".
@Model
final class ReviewState {
    #Index<ReviewState>([\.uid], [\.lastReviewedOn])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var itemType: String = "note"
    var itemUID: String = ""
    var dueOn: String = ""
    var intervalDays: Int = 0
    var reviews: Int = 0
    var lastReviewedOn: String?
    var lastReviewedAt: Date?
    var retiredAt: Date?

    init(itemType: String, itemUID: String) {
        self.uid = "\(itemType)/\(itemUID)"
        self.itemType = itemType
        self.itemUID = itemUID
    }
}

/// A chapter read on a day (once a day per chapter).
@Model
final class ReadingEntry {
    #Index<ReadingEntry>([\.book, \.chapter, \.readOn])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var readOn: String = ""
    var createdAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), book: String, chapter: Int, readOn: String, createdAt: Date = .now) {
        self.uid = uid
        self.book = book
        self.chapter = chapter
        self.readOn = readOn
        self.createdAt = createdAt
    }
}

@Model
final class ReadingPlan {
    var uid: String = ""
    var kind: String = "custom"
    @Attribute(.allowsCloudEncryption) var name: String = ""
    /// The books, frozen when the plan starts: JSON, a list of tracks, each a list of books.
    var tracks: String = "[]"
    var startOn: String = ""
    var endOn: String = ""
    var createdAt: Date = Date.now
    var finishedAt: Date?
    var removedAt: Date?
    /// The weekdays it's read on, as ISO names ("mon,tue,wed,thu,fri"); "" every day, so a plan made
    /// before lane Plan reading days reads as it did (ReadingSchedule, PlanSkips.swift).
    var readingDays: String = ""
    /// The day (yyyy-MM-dd) those weekdays took effect; "" the plan's start. Days before it are every day.
    var readingDaysFrom: String = ""

    init(uid: String = UUID().uuidString.lowercased(), kind: String, name: String, tracks: [[String]], startOn: String, endOn: String) {
        self.uid = uid
        self.kind = kind
        self.name = name
        self.tracks = (try? String(data: JSONEncoder().encode(tracks), encoding: .utf8)) ?? "[]"
        self.startOn = startOn
        self.endOn = endOn
    }

    private static let tracksCacheLock = NSLock()
    nonisolated(unsafe) private static var tracksCache: [String: [[String]]] = [:]

    var trackBooks: [[String]] {
        Self.tracksCacheLock.lock()
        if let hit = Self.tracksCache[tracks] {
            Self.tracksCacheLock.unlock()
            return hit
        }
        Self.tracksCacheLock.unlock()
        let decoded = (try? JSONDecoder().decode([[String]].self, from: Data(tracks.utf8))) ?? []
        Self.tracksCacheLock.lock()
        if Self.tracksCache.count > 64 { Self.tracksCache.removeAll() }
        Self.tracksCache[tracks] = decoded
        Self.tracksCacheLock.unlock()
        return decoded
    }
}

@Model
final class MemoryVerse {
    var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int = 0
    var end: Int = 0
    var sourceHash: String = ""
    var createdAt: Date = Date.now
    var dueOn: String = ""
    var intervalDays: Int = 0
    var ease: Double = 2.5
    var reps: Int = 0
    var lapses: Int = 0
    var lastReviewedOn: String?
    var retiredAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), book: String, chapter: Int, start: Int, end: Int, sourceHash: String, dueOn: String) {
        self.uid = uid
        self.book = book
        self.chapter = chapter
        self.start = start
        self.end = end
        self.sourceHash = sourceHash
        self.dueOn = dueOn
    }

    var reference: String { "\(book) \(chapter):\(start)" + (end != start ? "–\(end)" : "") }
}

/// A link you made between two passages (whole verses within a chapter each), with why.
@Model
final class PassageLink {
    var uid: String = ""
    var resource: String = StudyBible.id
    var fromBook: String = ""
    var fromChapter: Int = 0
    var fromStart: Int = 0
    var fromEnd: Int = 0
    var toBook: String = ""
    var toChapter: Int = 0
    var toStart: Int = 0
    var toEnd: Int = 0
    @Attribute(.allowsCloudEncryption) var note: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), from: Daily.Passage, to: Daily.Passage, note: String) {
        self.uid = uid
        self.fromBook = from.book
        self.fromChapter = from.chapter
        self.fromStart = from.start
        self.fromEnd = from.end
        self.toBook = to.book
        self.toChapter = to.chapter
        self.toStart = to.start
        self.toEnd = to.end
        self.note = note
    }

    var from: Daily.Passage { .init(book: fromBook, chapter: fromChapter, start: fromStart, end: fromEnd) }
    var to: Daily.Passage { .init(book: toBook, chapter: toChapter, start: toStart, end: toEnd) }
}

// MARK: Days

/// Local calendar days, "yyyy-MM-dd", as the web app stores them.
enum Day {
    static func string(_ date: Date = .now) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func adding(_ days: Int, to day: String) -> String {
        guard let date = date(day), let later = Calendar.current.date(byAdding: .day, value: days, to: date) else { return day }
        return string(later)
    }

    /// Whole calendar days from one day to another (across clock changes too).
    static func between(_ from: String, _ to: String) -> Int {
        guard let a = date(from), let b = date(to) else { return 0 }
        return Calendar.current.dateComponents([.day], from: a, to: b).day ?? 0
    }

    static func describe(_ day: String, from today: String) -> String {
        let n = between(today, day)
        if n == 0 { return "today" }
        if n == 1 { return "tomorrow" }
        if n < 0 { return n == -1 ? "yesterday" : "\(-n) days ago" }
        if n < 60 { return "in \(n) days" }
        return n < 730 ? "in \(Int((Double(n) / 30).rounded())) months" : "in \(Int((Double(n) / 365).rounded())) years"
    }
}

// MARK: Rules

enum Daily {
    struct Passage: Hashable, Sendable {
        var book: String, chapter: Int, start: Int, end: Int
        var label: String { "\(book) \(chapter):\(start)" + (end != start ? "–\(end)" : "") }
    }

    // Daily Review
    static let dailyCards = 5
    static let maxInterval = 730

    /// Keep, Sooner and Much later start at 14, 3 and 60 days, then multiply by 2.5, 0.5 and 5.
    static func nextInterval(_ action: String, from interval: Int) -> Int {
        let first = ["keep": 14, "sooner": 3, "later": 60], factor = ["keep": 2.5, "sooner": 0.5, "later": 5.0]
        let next = interval == 0 ? first[action] ?? 14 : Int((Double(interval) * (factor[action] ?? 2.5)).rounded())
        return max(1, min(maxInterval, next))
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    /// A stable order for one day, different the next.
    static func order(_ day: String, _ type: String, _ id: String) -> String {
        let digest = SHA256.hash(data: Data("\(day)|\(type)|\(id)".utf8))
        var bytes = [UInt8]()
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0f)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // Plans
    static let planKinds: [(kind: String, label: String, days: Int)] = [
        ("bible-year", "The whole Bible in a year", 365), ("two-track-year", "Old and New Testament side by side, in a year", 365),
        ("nt-90", "The New Testament in 90 days", 90), ("gospels-30", "The four Gospels in 30 days", 30),
        ("psalms-proverbs-60", "Psalms and Proverbs in 60 days", 60),
    ]

    static func tracks(_ kind: String, books: [Library.Book]) -> [[String]] {
        let names = books.map(\.name), ot = books.filter { $0.testament == "OT" }.map(\.name), nt = books.filter { $0.testament == "NT" }.map(\.name)
        let found: [[String]]
        switch kind {
        case "bible-year": found = [names]
        case "two-track-year": found = [ot, nt]
        case "nt-90": found = [nt]
        case "gospels-30": found = [["Matthew", "Mark", "Luke", "John"].filter(names.contains)]
        case "psalms-proverbs-60": found = ["Psalms", "Proverbs"].filter(names.contains).map { [$0] }
        default: found = []
        }
        return found.filter { !$0.isEmpty }
    }

    struct Portion: Hashable {
        var book: String, chapter: Int, read: Bool
        /// A calendar's part of a chapter ("1–21").
        var verses: String? = nil
        /// The plan's day it falls on (calendar plans).
        var day: Int = 0
        var label: String { "\(book) \(chapter)" + (verses.map { ":\($0)" } ?? "") }
    }
    struct PlanStatus {
        var plan: ReadingPlan
        var portion: [Portion]
        var done: Int, total: Int, daysLeft: Int, ahead: Int
        /// A calendar plan's readings from earlier days still to read (others spread them instead).
        var catchUp: [Portion] = []
        /// Readings on days skipped on purpose, not read (lane Plan reading days): they count toward
        /// finishing and never as behind.
        var skipped: Int = 0
        /// Today is one of the plan's reading days; else the next one.
        var readingToday = true
        var nextReadingDay: String? = nil
        /// A calendar plan with days of no readings (the Five Day schedule's weekends): its days left
        /// are reading days (lane content-plans).
        var daysOff = false
        /// Every reading of a calendar plan, with its day and whether it's read, for All days (lane
        /// plan-all-days); empty for other plans.
        var readings: [Portion] = []
        var finished: Bool { done + skipped >= total }
    }

    /// A calendar plan's day for All days (lane plan-all-days): its date and its readings.
    struct PlanDay: Hashable {
        var index: Int, date: String, readings: [Portion]
    }

    /// All days (lane plan-all-days): a calendar plan's days in order from its first, each with its
    /// readings as `calendarStatus` counted them (a day with none, M'Cheyne's 29 February, kept).
    static func planDays(_ status: PlanStatus) -> [PlanDay] {
        let count = max(status.plan.trackBooks.count, (status.readings.map(\.day).max() ?? -1) + 1)
        let byDay = Dictionary(grouping: status.readings, by: \.day)
        return (0..<count).map { PlanDay(index: $0, date: Day.adding($0, to: status.plan.startOn), readings: byDay[$0] ?? []) }
    }

    // Calendar plans: their tracks are each day's readings, copied in from a calendar
    // (OpenLibrary.calendar) when the plan starts. server/daily.py calendar_status does the same.
    /// M'Cheyne's (a year), Koechlin's Day by Day (five years; DayByDay.swift), the Five Day schedule and
    /// Horner's ten lists (ContentPlans.swift).
    static let calendars: Set<String> = ["mcheyne", "koechlin", "fiveday", "horner", "topical"]
    static let calendarAttribution = "M‘Cheyne’s Bible reading calendar (1842, public domain; Xiphos module): the family readings, then the secret."
    /// A part of a chapter read within this many days of another part is the same pass through it (a
    /// long chapter split over days in a row); further apart, it's read again. Whole chapters never join
    /// a pass: Horner's Acts comes round every 28 days (lane content-plans).
    static let passGap = 30

    /// The plan's days from a calendar ("MM-DD" to readings): from `start` for a year, each day the
    /// calendar's readings for its date (M'Cheyne has none on 29 February), or, `fromJanuary`,
    /// the calendar from 1 January on, one day a day, without 29 February.
    static func calendarDays(_ calendar: [String: [String]], start: String, fromJanuary: Bool) -> [[String]] {
        if fromJanuary {
            return (0..<365).map { i in calendar[String(Day.adding(i, to: "2025-01-01").dropFirst(5))] ?? [] }
        }
        let parts = start.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return [] }
        let nextYear = String(format: "%04d-%02d-%02d", parts[0] + 1, parts[1], parts[1] == 2 && parts[2] == 29 ? 28 : parts[2])
        return (0..<Day.between(start, nextYear)).map { i in calendar[String(Day.adding(i, to: start).dropFirst(5))] ?? [] }
    }

    /// "Exodus 12:1-21" is Exodus 12, verses 1–21; "Genesis 1" the whole chapter.
    static func calendarReading(_ code: String) -> (book: String, chapter: Int, verses: String?)? {
        guard let space = code.lastIndex(of: " ") else { return nil }
        let place = code[code.index(after: space)...].split(separator: ":", maxSplits: 1)
        guard let chapter = Int(place.first ?? "") else { return nil }
        return (String(code[..<space]), chapter, place.count > 1 ? place[1].replacingOccurrences(of: "-", with: "–") : nil)
    }

    /// A calendar plan: today's readings and those from earlier days still to read. The reading log
    /// is by chapter, so a reading is read once its chapter is logged in its pass through it (a log
    /// counts for the nearer pass); a chapter split over days in a row counts from each part's own
    /// day, except the first, which may be read ahead.
    static func calendarStatus(_ plan: ReadingPlan, today: String, reads: [String: Set<String>],
                               schedule: ReadingSchedule = ReadingSchedule()) -> PlanStatus {
        let days = plan.trackBooks
        var readings: [Portion] = []
        for (i, day) in days.enumerated() {
            for code in day {
                if let r = calendarReading(code) { readings.append(Portion(book: r.book, chapter: r.chapter, read: false, verses: r.verses, day: i)) }
            }
        }
        var on: [String: Set<Int>] = [:], whole: Set<String> = []
        for r in readings {
            on["\(r.book)|\(r.chapter)", default: []].insert(r.day)
            if r.verses == nil { whole.insert("\(r.book)|\(r.chapter)|\(r.day)") }
        }
        var windows: [String: (low: Int, high: Int)] = [:]
        for (key, found) in on {
            var passes: [[Int]] = []
            for d in found.sorted() {
                if let last = passes.last?.last, d - last <= passGap,
                   !(whole.contains("\(key)|\(d)") && whole.contains("\(key)|\(last)")) {
                    passes[passes.count - 1].append(d)
                } else { passes.append([d]) }
            }
            var bounds = [0]
            for (a, b) in zip(passes, passes.dropFirst()) { bounds.append((a.last! + b[0] + 1) / 2) }
            bounds.append(Int.max)
            for (k, p) in passes.enumerated() {
                for d in p { windows["\(key)|\(d)"] = (d == p[0] ? bounds[k] : d, bounds[k + 1]) }
            }
        }
        var dayOffsetCache: [String: Int] = [:]
        func offset(of dateString: String) -> Int {
            if let hit = dayOffsetCache[dateString] { return hit }
            let d = Day.between(plan.startOn, dateString)
            dayOffsetCache[dateString] = d
            return d
        }
        let t = offset(of: today)
        for i in readings.indices {
            let key = "\(readings[i].book)|\(readings[i].chapter)"
            if let dates = reads[key], !dates.isEmpty, let w = windows["\(key)|\(readings[i].day)"] {
                readings[i].read = dates.contains { let d = offset(of: $0); return d >= w.low && d < w.high }
            }
        }
        let done = readings.filter(\.read).count
        // A day skipped on purpose: its readings not read leave From earlier days and aren't behind;
        // one read anyway counts read (a skip never hides reading). Calendar plans have no weekdays.
        let skippedDays = Set(schedule.skipped.map { offset(of: $0) })
        let skipped = readings.filter { !$0.read && skippedDays.contains($0.day) }.count
        let behind = readings.filter { $0.day < t && !$0.read && !skippedDays.contains($0.day) }
        let ahead = readings.filter { $0.day > t && $0.read }.count - behind.count
        // A day with no readings (the Five Day schedule's weekends, M'Cheyne's 29 February) isn't a
        // reading day either: Not a reading day, and the next named (lane content-plans).
        let has = Set(readings.map(\.day))
        let empty = Set(days.indices).subtracting(has)
        let readingToday = !skippedDays.contains(t) && !empty.contains(t)
        let readsOn = has.subtracting(skippedDays).sorted()
        let daysLeft = today <= plan.endOn ? readsOn.filter { $0 >= t }.count : 0
        let later = readsOn.first { $0 > t }
        // Skipped today: only what was read anyway (a skip never hides reading; the integrator).
        return PlanStatus(plan: plan, portion: readings.filter { $0.day == t && (readingToday || $0.read) }, done: done, total: readings.count,
                          daysLeft: daysLeft, ahead: ahead, catchUp: behind, skipped: skipped, readingToday: readingToday,
                          nextReadingDay: readingToday ? nil : later.map { Day.adding($0, to: plan.startOn) }, daysOff: !empty.isEmpty,
                          readings: readings)
    }

    /// Today's portion is the next chapters in the plan's order (counting those read today), sized
    /// so what's left is spread over the days left; ahead only beyond today, behind only for days
    /// already over (server/daily.py plan_status).
    /// On the plan's reading days only (lane Plan reading days): its chosen weekdays, less the days
    /// skipped; a day off has no portion but what was read on it. Every day, nothing skipped: as before.
    static func status(_ plan: ReadingPlan, today: String, reads: [String: Set<String>], chapters: [String: Int],
                       schedule given: ReadingSchedule? = nil) -> PlanStatus {
        let schedule = given ?? ReadingSchedule(plan: plan)
        if calendars.contains(plan.kind) { return calendarStatus(plan, today: today, reads: reads, schedule: schedule) }
        let totalDays = schedule.count(from: plan.startOn, to: plan.endOn)
        let daysLeft = today <= plan.endOn ? schedule.count(from: today, to: plan.endOn) : 0
        let readingToday = schedule.reads(today)
        var portion: [Portion] = [], done = 0, total = 0
        for books in plan.trackBooks {
            let sequence = books.flatMap { book in (1...max(1, chapters[book] ?? 0)).map { (book, $0) } }.filter { chapters[$0.0] != nil }
            let readSince = { (b: String, c: Int) in (reads["\(b)|\(c)"] ?? []).contains { $0 >= plan.startOn } }
            let readToday = { (b: String, c: Int) in (reads["\(b)|\(c)"] ?? []).contains(today) }
            let finished = sequence.filter { readSince($0.0, $0.1) }
            let remaining = sequence.filter { !readSince($0.0, $0.1) }
            let todays = finished.filter { readToday($0.0, $0.1) }
            let pace = totalDays > 0 ? Int((Double(sequence.count) / Double(totalDays)).rounded(.up)) : sequence.count
            let size = daysLeft > 0 ? Int((Double(remaining.count + todays.count) / Double(daysLeft)).rounded(.up)) : pace
            let candidates = sequence.filter { item in !readSince(item.0, item.1) || readToday(item.0, item.1) }
            // A day off: only what was read on it.
            portion += (readingToday ? Array(candidates.prefix(size)) : todays).map { Portion(book: $0.0, chapter: $0.1, read: readSince($0.0, $0.1)) }
            done += finished.count
            total += sequence.count
        }
        // The reading days so far (today's included), and before today's.
        let elapsed = min(totalDays, schedule.count(from: plan.startOn, to: min(today, plan.endOn)))
        var throughToday = totalDays > 0 ? Int((Double(total * elapsed) / Double(totalDays)).rounded(.up)) : total
        let beforeToday = max(0, elapsed - (today >= plan.startOn && schedule.reads(today) ? 1 : 0))
        var throughYesterday = totalDays > 0 ? Int((Double(total * beforeToday) / Double(totalDays)).rounded(.up)) : total
        // Weekdays changed mid-plan: the expected line restarts where they took effect, at its every-
        // day share then, and goes from there to the whole over the reading days left (the data-safety
        // review: counted over the whole plan, an on-pace reader showed far behind). Only the current
        // weekdays are kept (question 4), so an earlier change's off days count as reading days.
        if !schedule.everyDay, schedule.from > plan.startOn, schedule.from <= plan.endOn {
            let calendarDays = Double(Day.between(plan.startOn, plan.endOn) + 1)
            let atFrom = Double(Day.between(plan.startOn, schedule.from)) / calendarDays
            let after = max(1, schedule.count(from: schedule.from, to: plan.endOn))
            func expected(_ day: String) -> Int {
                guard day >= plan.startOn else { return 0 }
                let through = min(day, plan.endOn)
                let share = through < schedule.from ? Double(Day.between(plan.startOn, through) + 1) / calendarDays
                    : atFrom + (1 - atFrom) * Double(schedule.count(from: schedule.from, to: through)) / Double(after)
                return Int((Double(total) * share).rounded(.up))
            }
            throughToday = expected(today)
            throughYesterday = schedule.reads(today) ? expected(Day.adding(-1, to: today)) : throughToday
        }
        let ahead = done > throughToday ? done - throughToday : done < throughYesterday ? -(throughYesterday - done) : 0
        return PlanStatus(plan: plan, portion: portion, done: done, total: total, daysLeft: daysLeft, ahead: ahead,
                          readingToday: readingToday, nextReadingDay: readingToday ? nil : schedule.next(after: today))
    }

    /// How dark a chapter's square on the Bible map is (server/daily.py's map levels): none, once,
    /// 2–3, 4–6, more.
    static func mapLevel(_ n: Int) -> Int { n == 0 ? 0 : n == 1 ? 1 : n <= 3 ? 2 : n <= 6 ? 3 : 4 }

    /// What a square of the Bible map says, as on the web (notes and highlights when it shows them).
    static func mapTitle(_ book: String, _ chapter: Int, days: Set<String>, notes: Int, highlights: Int, all: Bool) -> String {
        var parts = ["\(book) \(chapter)"]
        if let last = days.max() {
            parts.append("read \(days.count == 1 ? "once" : "on \(days.count) days"), last \(last)")
        } else {
            parts.append("not read yet")
        }
        if all, notes > 0 { parts.append("\(notes) note\(notes == 1 ? "" : "s")") }
        if all, highlights > 0 { parts.append("\(highlights) highlight\(highlights == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    // MARK: lane w1-frontdoor: days read, never a streak (§ 5.1 of docs/newcomer-audit-2026-11.md)
    /// The days a chapter was read in a month ("2026-11"), or in all with `month` nil. A missed day
    /// takes nothing away (the broken-chain streak, `streak`, was retired with it).
    static func daysRead(_ days: Set<String>, month: String?) -> Int {
        guard let month else { return days.count }
        return days.filter { $0.hasPrefix(month + "-") }.count
    }
    // MARK: end lane w1-frontdoor

    // Memory (SM-2, as Anki's original scheduler)
    static let grades = ["again": 1, "hard": 3, "good": 4, "easy": 5]

    static func sm2(grade: Int, reps: Int, interval: Int, ease: Double, lapses: Int) -> (reps: Int, interval: Int, ease: Double, lapses: Int) {
        var (reps, interval, lapses) = (reps, interval, lapses)
        if grade < 3 {
            (reps, interval, lapses) = (0, 1, lapses + 1)
        } else {
            reps += 1
            interval = reps == 1 ? 1 : reps == 2 ? 3 : Int((Double(interval) * (grade == 3 ? 1.2 : ease)).rounded())
            if grade == 5 { interval = Int((Double(interval) * 1.3).rounded()) }
        }
        let q = Double(5 - grade)
        let newEase = max(1.3, ease + 0.1 - q * (0.08 + q * 0.02))
        return (reps, max(1, min(maxInterval, interval)), (newEase * 100).rounded() / 100, lapses)
    }

    struct RecallWord: Hashable { var word: String, letter: Character? }

    static func recallWords(_ text: String) -> [RecallWord] {
        text.split(whereSeparator: \.isWhitespace).map { word in
            RecallWord(word: String(word), letter: word.first { $0.isLetter || $0.isNumber }.map { Character($0.lowercased()) })
        }
    }

    static func recallProgress(_ words: [RecallWord], typed: String) -> (shown: Int, missed: Set<Int>, done: Bool) {
        var next = 0, missed = Set<Int>()
        func skip() { while next < words.count && words[next].letter == nil { next += 1 } }
        skip()
        for c in typed where next < words.count && (c.isLetter || c.isNumber) {
            if Character(c.lowercased()) != words[next].letter { missed.insert(next) }
            next += 1
            skip()
        }
        return (next, missed, next >= words.count)
    }

    static func suggestGrade(missed: Int, words: Int) -> String {
        missed == 0 ? "good" : missed <= max(1, Int((Double(words) * 0.1).rounded())) ? "hard" : "again"
    }

    // Lines in notes (src/daily.ts's rules; Questions.swift lists them with the ones marked by hand)
    static func questions(in body: String) -> [String] {
        body.split(separator: "\n").compactMap(question(inLine:))
    }

    /// A line starting "?" (after a list bullet, if any): its words.
    /// Each pattern built once: a regex literal is parsed again every time its line runs, and these
    /// run on every line of every note at each save (0.88.0's profile: about 100 ms of a save).
    private static let questionLine = #/\s*(?:[-*]\s+)?\?\s*(.+)/#
    private static let prayerLine = #/\s*(?:[-*]\s+)?\**(?i:(prayer|answered))\s*:\**\s*(.+)/#

    static func question(inLine line: Substring) -> String? {
        guard let m = line.wholeMatch(of: questionLine) else { return nil }
        let text = String(m.1).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    static func prayers(in body: String) -> (open: [String], answered: [String]) {
        var open: [String] = [], answered: [String] = []
        for line in body.split(separator: "\n") {
            guard let p = prayer(inLine: line) else { continue }
            if p.answered { answered.append(p.text) } else { open.append(p.text) }
        }
        return (open, answered)
    }

    /// A line starting "Prayer:" (open) or "Answered:" (answered), bold or not, after a list
    /// bullet if any: its words.
    static func prayer(inLine line: Substring) -> (text: String, answered: Bool)? {
        guard let m = line.wholeMatch(of: prayerLine) else { return nil }
        let text = String(m.2).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (text, m.1.lowercased() != "prayer")
    }

    static let prompts: [(label: String, text: String)] = [
        ("Observe: what does it say?", "**Observe:** "), ("Interpret: what does it mean?", "**Meaning:** "),
        ("Apply: what will I do?", "**Apply:** "), ("Question to come back to", "? "), ("Prayer", "**Prayer:** "),
        ("Answered prayer", "**Answered:** "), ("Cross-reference", "**See also:** "),
    ]
}

// MARK: Changes, through the one write layer

extension StudyActions {
    struct ReviewCard: Identifiable {
        var type: String
        var note: Note?
        var mark: Mark?
        var state: ReviewState?
        var id: String { "\(type)/\(uid)" }
        var uid: String { note?.uid ?? mark?.uid ?? "" }
        var anchor: Anchor { note?.anchor ?? mark!.anchor }
        var created: Date { note?.createdAt ?? mark?.createdAt ?? .now }
    }

    /// Live notes, and highlights no live note is attached to.
    func reviewItems() -> [ReviewCard] {
        let notes = fetch(Note.self, #Predicate { $0.deletedAt == nil })
        let linked = Set(notes.compactMap(\.highlightUID))
        let states = Dictionary(fetch(ReviewState.self).map { ($0.uid, $0) }, uniquingKeysWith: { a, b in (a.lastReviewedAt ?? .distantPast) > (b.lastReviewedAt ?? .distantPast) ? a : b })
        return notes.map { ReviewCard(type: "note", note: $0, state: states["note/\($0.uid)"]) }
            + liveMarks().filter { !linked.contains($0.uid) }.map { ReviewCard(type: "highlight", mark: $0, state: states["highlight/\($0.uid)"]) }
    }

    func reviewQueue(today: String, more: Int = 0, items given: [ReviewCard]? = nil) -> (cards: [ReviewCard], waiting: Int, reviewedToday: Int) {
        // `items`: the cards already read for this moment (Today's summary reads them once for the queue
        // and the anniversaries; each read is every note, mark and review state).
        let items = given ?? reviewItems()
        let reviewed = (try? context.fetchCount(FetchDescriptor<ReviewState>(predicate: #Predicate { $0.lastReviewedOn == today }))) ?? 0
        // The day's order is a hash per card, worked out once each: in the comparison it was hashed
        // twice per comparison, 0.3 s of the Today summary on his study (lane speed-audit).
        let order = Dictionary(items.map { ("\($0.type)/\($0.uid)", Daily.order(today, $0.type, $0.uid)) }, uniquingKeysWith: { a, _ in a })
        func key(_ card: ReviewCard) -> String { order["\(card.type)/\(card.uid)"] ?? "" }
        let due = items.filter { $0.state.map { $0.retiredAt == nil && $0.dueOn <= today } ?? false }
            .sorted { ($0.state!.dueOn, key($0)) < ($1.state!.dueOn, key($1)) }
        let fresh = items.filter { $0.state == nil }.sorted { key($0) < key($1) }
        let queue = due + fresh
        let room = max(0, Daily.dailyCards - reviewed) + Daily.dailyCards * more
        return (Array(queue.prefix(room)), queue.count, reviewed)
    }

    /// What a review changed, so Undo can put it back.
    struct ReviewSnapshot {
        var existed: Bool
        var dueOn = "", intervalDays = 0, reviews = 0
        var lastReviewedOn: String?, lastReviewedAt: Date?, retiredAt: Date?
    }

    @discardableResult
    func review(_ card: ReviewCard, action: String, today: String) throws -> (snapshot: ReviewSnapshot, dueOn: String) {
        try requireHistoryNow()

        let state = card.state ?? fetch(ReviewState.self).first { $0.uid == "\(card.type)/\(card.uid)" }
        let snapshot = state.map { ReviewSnapshot(existed: true, dueOn: $0.dueOn, intervalDays: $0.intervalDays, reviews: $0.reviews,
                                                  lastReviewedOn: $0.lastReviewedOn, lastReviewedAt: $0.lastReviewedAt, retiredAt: $0.retiredAt) }
            ?? ReviewSnapshot(existed: false)
        let row = state ?? { let s = ReviewState(itemType: card.type, itemUID: card.uid); context.insert(s); return s }()
        if action == "retire" {
            if row.dueOn.isEmpty { row.dueOn = today }
            row.retiredAt = .now
        } else {
            row.intervalDays = Daily.nextInterval(action, from: row.intervalDays)
            row.dueOn = Day.adding(row.intervalDays, to: today)
            row.retiredAt = nil
        }
        row.reviews += 1
        row.lastReviewedOn = today
        row.lastReviewedAt = .now
        log("reviewed", card.uid, action)
        try context.save()
        return (snapshot, row.dueOn)
    }

    func undoReview(_ card: ReviewCard, to snapshot: ReviewSnapshot) throws {
        try requireHistoryNow()

        guard let row = fetch(ReviewState.self).first(where: { $0.uid == "\(card.type)/\(card.uid)" }) else { return }
        if snapshot.existed {
            row.dueOn = snapshot.dueOn; row.intervalDays = snapshot.intervalDays; row.reviews = snapshot.reviews
            row.lastReviewedOn = snapshot.lastReviewedOn; row.lastReviewedAt = snapshot.lastReviewedAt; row.retiredAt = snapshot.retiredAt
        } else {
            context.delete(row)
        }
        try context.save()
    }

    /// What was written in earlier years within three days of today's date.
    func onThisDay(today: String, items given: [ReviewCard]? = nil) -> [(card: ReviewCard, yearsAgo: Int)] {
        guard let now = Day.date(today) else { return [] }
        let calendar = Calendar.current, year = calendar.component(.year, from: now)
        let yearStart = calendar.date(from: DateComponents(year: year, month: 1, day: 1))
        return (given ?? reviewItems()).compactMap { card -> (ReviewCard, Int, Int)? in
            if let yearStart, card.created >= yearStart { return nil }
            let made = calendar.dateComponents([.year, .month, .day], from: card.created)
            guard let madeYear = made.year, madeYear < year,
                  let anniversary = calendar.date(from: DateComponents(year: year, month: made.month, day: made.day)) else { return nil }
            let off = calendar.dateComponents([.day], from: now, to: anniversary).day ?? 99
            return abs(off) <= 3 ? (card, year - madeYear, abs(off)) : nil
        }
        .sorted { ($0.2, -$0.1) < ($1.2, -$1.1) }
        .prefix(12).map { ($0.0, $0.1) }
    }

    // Reading

    /// Each chapter's notes (not in Trash) and highlights, by "Book|chapter", for the Bible map.
    func chapterCounts() -> [String: (notes: Int, highlights: Int)] {
        var found: [String: (notes: Int, highlights: Int)] = [:]
        let notes = fetch(Note.self, #Predicate { $0.deletedAt == nil })
        let live = Set(notes.map(\.uid))
        var places: [String: Set<String>] = [:]
        for n in notes where n.resource == StudyBible.id {
            for chapter in n.chapter...max(n.chapter, n.endChapter ?? n.chapter) { places["\(n.book)|\(chapter)", default: []].insert(n.uid) }
        }
        for row in NoteAttachments.resolved(fetch(NoteAttachment.self)) where row.deletedAt == nil && row.resource == StudyBible.id && live.contains(row.noteUID) {
            for chapter in row.chapter...max(row.chapter, row.endChapter ?? row.chapter) { places["\(row.book)|\(chapter)", default: []].insert(row.noteUID) }
        }
        for (key, uids) in places { found[key, default: (0, 0)].notes = uids.count }
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        for m in liveMarks(#Predicate { $0.resource == studyBibleID }) { found["\(m.book)|\(m.chapter)", default: (0, 0)].highlights += 1 }
        return found
    }

    func readDays() -> [String: Set<String>] {
        LeafMigrationCache.of(context).readDays(in: context) {
            var found: [String: Set<String>] = [:]
            for r in fetch(ReadingEntry.self) { found["\(r.book)|\(r.chapter)", default: []].insert(r.readOn) }
            return found
        }
    }

    func markRead(book: String, chapter: Int, today: String, read: Bool = true) throws {
        try requireHistoryNow()

        let same = fetch(ReadingEntry.self, #Predicate { $0.book == book && $0.chapter == chapter && $0.readOn == today })
        if read, same.isEmpty {
            context.insert(ReadingEntry(book: book, chapter: chapter, readOn: today))
            log("read", "\(book) \(chapter)", today)
        } else if !read {
            same.forEach(context.delete)
        }
        try context.save()
    }

    /// `calendar` is a calendar plan's days (Daily.calendarDays), named `named`.
    @discardableResult
    func startPlan(kind: String, books: [Library.Book], custom: [String] = [], days: Int = 30, calendar: [[String]] = [],
                   named: String = "", today: String) throws -> ReadingPlan {
        try requireHistoryNow()

        let tracks: [[String]], name: String, length: Int
        if Daily.calendars.contains(kind) {
            let names = Set(books.map(\.name))
            guard calendar.contains(where: { !$0.isEmpty }),
                  calendar.allSatisfy({ $0.allSatisfy { Daily.calendarReading($0).map { names.contains($0.book) } ?? false } })
            else { throw Problem.message("This calendar isn't on this device") }
            (tracks, name, length) = (calendar, named, calendar.count)
        } else if kind == "custom" {
            guard !custom.isEmpty, (1...1000).contains(days) else { throw Problem.message("Choose books and 1 to 1,000 days") }
            tracks = [custom]
            name = (custom.count <= 3 ? custom.joined(separator: ", ") : "\(custom[0]) to \(custom.last!)") + " in \(days) day" + (days == 1 ? "" : "s")
            length = days
        } else {
            guard let plan = Daily.planKinds.first(where: { $0.kind == kind }) else { throw Problem.message("Unknown reading plan") }
            tracks = Daily.tracks(kind, books: books)
            (name, length) = (plan.label, plan.days)
        }
        guard !tracks.isEmpty else { throw Problem.message("This plan's books aren't in the library") }
        let plan = ReadingPlan(kind: kind, name: name, tracks: tracks, startOn: today, endOn: Day.adding(length - 1, to: today))
        context.insert(plan)
        log("plan-started", plan.uid, name)
        try context.save()
        return plan
    }

    func changePlan(_ plan: ReadingPlan, extend days: Int? = nil, remove: Bool? = nil, today: String) throws {
        try requireHistoryNow()

        if let days { plan.endOn = Daily.extendedEnd(plan.endOn, by: days, today: today) }
        if let remove { plan.removedAt = remove ? .now : nil }
        try context.save()
    }

    // MARK: Reading days and skipped days (lane Plan reading days, PlanSkips.swift)

    /// How keeping a plan's end or its pace comes out on these weekdays: chapters a reading day and
    /// the end date (the Reading days… sheet's two lines, and `setReadingDays`).
    enum Keep: String { case end, pace }

    /// A plan's skipped days, one row per day (the newest copy), undone ones out.
    func skips(of plan: ReadingPlan) -> Set<String> {
        let uid = plan.uid
        return PlanSkips.skipped(fetch(ReadingPlanSkip.self, #Predicate { $0.planUID == uid }))[uid] ?? []
    }

    func schedule(of plan: ReadingPlan) -> ReadingSchedule { ReadingSchedule(plan: plan, skipped: skips(of: plan)) }

    /// What a weekday change would give, from the one pace rule (Daily.pace): the plan's end kept (more
    /// a reading day), or its pace kept: as many reading days as are left now, on the new weekdays, so
    /// the end moves only as the weekdays do (the integrator: rounding the pace first moved it earlier).
    /// `left` is what's left to read; `daysLeft` the reading days left now (the status's).
    static func preview(_ plan: ReadingPlan, weekdays: Set<String>, keep: Keep, left: Int, daysLeft: Int, skipped: Set<String>,
                        today: String) -> (perDay: Int, endOn: String) {
        let from = max(today, plan.startOn)
        let next = ReadingSchedule(weekdays: weekdays, from: from, skipped: skipped)
        switch keep {
        case .end:
            return (Daily.pace(left: left, endOn: plan.endOn, today: from, schedule: next).perDay, plan.endOn)
        case .pace:
            // A plan past its end: a chapter a reading day.
            let days = max(1, daysLeft > 0 ? daysLeft : left)
            let end = next.day(days, from: from)
            return (Daily.pace(left: left, endOn: end, today: from, schedule: next).perDay, end)
        }
    }

    /// The weekdays he reads a sequence plan on, from today; with `keep: .pace` its end moves so a
    /// reading day's portion stays as it is (`newEnd`, worked out by `preview`). Calendar plans read
    /// by date: weekdays aren't theirs (Skip only).
    func setReadingDays(_ plan: ReadingPlan, weekdays: Set<String>, newEnd: String? = nil, today: String) throws {
        try requireHistoryNow()

        guard !Daily.calendars.contains(plan.kind) else { throw Problem.message("A calendar plan reads by date: skip a day instead") }
        let chosen = ReadingSchedule(weekdays: weekdays).weekdays
        guard !chosen.isEmpty else { throw Problem.message("Choose at least one weekday") }
        let days = ReadingSchedule.text(chosen)
        // Both fields in one write, so every reader sees one schedule.
        plan.readingDays = days
        plan.readingDaysFrom = days.isEmpty ? "" : max(today, plan.startOn)
        if let newEnd, newEnd >= today { plan.endOn = newEnd }
        log("plan-reading-days", plan.uid, days.isEmpty ? "every day" : days)
        try context.save()
    }

    /// A day of a plan skipped on purpose (any day of the plan). Never touches the reading log: a
    /// reading logged that day still counts read. Skipping again writes to every copy of the day.
    @discardableResult
    func skipPlanDay(_ plan: ReadingPlan, day: String) throws -> ReadingPlanSkip {
        try requireHistoryNow()

        guard day >= plan.startOn, day <= plan.endOn else { throw Problem.message("That day isn't in the plan (\(plan.startOn) to \(plan.endOn))") }
        let uid = PlanSkips.uid(plan: plan.uid, day: day)
        let copies = fetch(ReadingPlanSkip.self, #Predicate { $0.uid == uid })
        let now = Date.now
        if copies.isEmpty {
            let made = ReadingPlanSkip(planUID: plan.uid, day: day, device: device)
            made.createdAt = now
            made.updatedAt = now
            context.insert(made)
        } else {
            for copy in copies { copy.removedAt = nil; copy.updatedAt = now }
        }
        log("plan-day-skipped", plan.uid, day)
        try context.save()
        return PlanSkips.current(fetch(ReadingPlanSkip.self, #Predicate { $0.uid == uid }))[0]
    }

    /// Undo a skip: every copy of the day tombstoned, never deleted.
    func undoSkip(_ plan: ReadingPlan, day: String) throws {
        try requireHistoryNow()

        let uid = PlanSkips.uid(plan: plan.uid, day: day)
        let copies = fetch(ReadingPlanSkip.self, #Predicate { $0.uid == uid }).filter { $0.removedAt == nil }
        guard !copies.isEmpty else { throw Problem.message("\(day) isn't skipped") }
        let now = Date.now
        for copy in copies { copy.removedAt = now; copy.updatedAt = now }
        log("plan-skip-undone", plan.uid, day)
        try context.save()
    }

    // Memory

    @discardableResult
    func memorize(_ passage: Daily.Passage, sourceHash: String, today: String) throws -> MemoryVerse {
        try requireHistoryNow()

        guard passage.start >= 1, passage.end >= passage.start, passage.end - passage.start < 5 else {
            throw Problem.message("Memorise up to 5 verses at a time")
        }
        let (book, chapter, start, end) = (passage.book, passage.chapter, passage.start, passage.end)
        if let same = fetch(MemoryVerse.self, #Predicate { $0.book == book && $0.chapter == chapter && $0.start == start && $0.end == end })
            .first(where: { $0.retiredAt == nil }) { return same }
        let verse = MemoryVerse(book: book, chapter: chapter, start: start, end: end, sourceHash: sourceHash, dueOn: today)
        context.insert(verse)
        log("memorizing", verse.uid, verse.reference)
        try context.save()
        return verse
    }

    func grade(_ verse: MemoryVerse, _ grade: String, today: String) throws {
        try requireHistoryNow()

        guard let q = Daily.grades[grade] else { throw Problem.message("Grade again, hard, good or easy") }
        let next = Daily.sm2(grade: q, reps: verse.reps, interval: verse.intervalDays, ease: verse.ease, lapses: verse.lapses)
        verse.reps = next.reps
        verse.intervalDays = next.interval
        verse.ease = next.ease
        verse.lapses = next.lapses
        verse.dueOn = Day.adding(next.interval, to: today)
        verse.lastReviewedOn = today
        try context.save()
    }

    // Links

    @discardableResult
    func link(_ from: Daily.Passage, to: Daily.Passage, note: String = "", keepNote: Bool = false) throws -> PassageLink {
        try requireHistoryNow()

        guard from != to else { throw Problem.message("Link two different passages") }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 2000 else { throw Problem.message("Keep a link note to 2,000 characters") }
        // `keepNote` (the handwriting path, lane N6): an existing link, live or removed, is used as it
        // is, its note left as he wrote it; a removed one comes back, kept in its history as a restore is.
        if let same = fetch(PassageLink.self).filter({ ($0.deletedAt == nil || keepNote) && Set([$0.from, $0.to]) == Set([from, to]) }).sorted(by: {
            if ($0.deletedAt == nil) != ($1.deletedAt == nil) { return $0.deletedAt == nil }
            return ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid)
        }).first {
            if keepNote, same.deletedAt != nil {
                keepHistoryField(same.uid, historyField(same), baseline: true)
                same.deletedAt = nil; same.updatedAt = .now
                keepHistoryField(same.uid, historyField(same))
            }
            if !keepNote && !text.isEmpty {
                keepHistoryField(same.uid, historyField(same), baseline: true)
                same.note = text; same.updatedAt = .now
                keepHistoryField(same.uid, historyField(same))
            }
            try context.save()
            return same
        }
        let link = PassageLink(from: from, to: to, note: text)
        context.insert(link)
        keepHistoryField(link.uid, historyField(link))
        log("linked", link.uid, "\(from.label) ↔ \(to.label)")
        try context.save()
        return link
    }

    func remove(_ link: PassageLink, restore: Bool = false) throws {
        try requireHistoryNow()

        keepHistoryField(link.uid, historyField(link), baseline: true)
        link.deletedAt = restore ? nil : .now
        keepHistoryField(link.uid, historyField(link))
        link.updatedAt = .now
        try context.save()
    }

    /// Links touching a chapter, each seen from this chapter (here → there). A link between two
    /// verses of the chapter is listed once, from the end it was made from.
    func links(book: String, chapter: Int) -> [(link: PassageLink, here: Daily.Passage, there: Daily.Passage)] {
        fetch(PassageLink.self).filter { $0.deletedAt == nil }.sorted { $0.createdAt < $1.createdAt }.flatMap { l in
            var found: [(PassageLink, Daily.Passage, Daily.Passage)] = []
            if l.fromBook == book && l.fromChapter == chapter { found.append((l, l.from, l.to)) }
            else if l.toBook == book && l.toChapter == chapter { found.append((l, l.to, l.from)) }
            return found
        }
    }
}
