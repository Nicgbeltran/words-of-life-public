import Foundation
import SwiftData

// The journal: a page for every day (lane journal, docs/lanes/journal.md; the author, 2026-12-02: "a new
// journal entry comes every single day … an empty whiteboard (like a sermon page) but starts a bit
// bigger and I can use it like I would a sermon, same tools").
//
// - **A journal day is a `SermonSession` whose uid is `journal-<yyyy-MM-dd>`.** No model or attribute of
//   its own: the sermon's box, leaf, pieces, cited passages, marks, recovery and archive all hold it
//   unchanged. The uid is the day, so two devices that each start a day before they sync make the same
//   record, the same leaf (`SermonScroll.leafUID`) and the same first page (`firstPage`).
// - **It is never a sermon to the rest of the app.** `JournalDays.isJournal(_:)` is the one test, asked at
//   every door: `sermons()` leaves journal days out, `journalDays()` returns them, `everySession()` is for
//   the few readers that need every row. A journal day is never "the sermon you're in", has no main
//   passage (that is what puts a sermon's page on a chapter of the Bible), no speaker and no title.
// - **The day turns at 3 a.m.** (`today(now:)`), in the device's calendar: writing after midnight stays on
//   tonight's page. `heldOn` stays nil; the day is read from the uid.

enum JournalDays {
    static let prefix = "journal-"

    /// Whether a sermon record's uid names a journal day. The one test; ask it, never the prefix.
    static func isJournal(_ uid: String) -> Bool { uid.hasPrefix(prefix) }
    static func isJournal(_ uid: String?) -> Bool { uid.map(isJournal) ?? false }

    /// "journal-2026-12-02" for a checked day ("2026-12-02"); nil for anything else.
    static func uid(_ day: String) -> String? { SermonRecord.day(day).map { prefix + $0 } }

    /// The day a journal uid names, checked; nil for a sermon's uid or a day that isn't one.
    static func day(of uid: String) -> String? {
        guard isJournal(uid) else { return nil }
        return SermonRecord.day(String(uid.dropFirst(prefix.count)))
    }

    /// The hour the journal's day turns over (the author, 2026-12-02): 00:30 is still last night.
    static let turnHour = 3

    /// The journal's day now: the device's calendar day of three hours ago. The one place that says so.
    static func today(now: Date = .now) -> String {
        Day.string(now.addingTimeInterval(-Double(turnHour) * 3600))
    }

    /// The moment the journal's day next turns after `now`.
    static func nextTurn(after now: Date = .now, calendar: Calendar = .current) -> Date {
        let shifted = now.addingTimeInterval(-Double(turnHour) * 3600)
        let start = calendar.startOfDay(for: shifted)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return next.addingTimeInterval(Double(turnHour) * 3600)
    }

    private static func words(_ day: String, _ format: String) -> String? {
        guard let date = Day.date(day) else { return nil }
        return formatter(format).string(from: date)
    }

    /// One formatter for each format and time zone, made once (lane journal-speed: making one for every heading
    /// was 21 ms of the Journal page's 1,825 on five years). By time zone: a day's date is its local midnight
    /// (`Day.date`), so a formatter kept from another zone would name the day before. Formatting with a made
    /// formatter is safe on any thread; the lock keeps the dictionary.
    private static func formatter(_ format: String) -> DateFormatter {
        // The calendar's zone, as `Day.date` uses it (`TimeZone.current` doesn't follow the default zone when it's set).
        let zone = Calendar.current.timeZone, key = format + "|" + zone.identifier
        formattersLock.lock()
        defer { formattersLock.unlock() }
        if let made = formatters[key] { return made }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = zone
        f.dateFormat = format
        formatters[key] = f
        return f
    }
    private static let formattersLock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]

    /// "Journal, 2 December 2026": the record's name in lists, Trash, search and the archive's readers.
    static func title(_ day: String?) -> String {
        guard let day, let text = words(day, "d MMMM yyyy") else { return "Journal" }
        return "Journal, " + text
    }

    /// "Journal, Wed 2 Dec": the tab's name.
    static func tabTitle(_ day: String?) -> String {
        guard let day, let text = words(day, "EEE d MMM") else { return "Journal" }
        return "Journal, " + text
    }

    /// "Wednesday, 2 December": the box's head and the list's rows; the year only when it isn't this one.
    static func heading(_ day: String, today: String = JournalDays.today()) -> String {
        let sameYear = day.prefix(4) == today.prefix(4)
        return words(day, sameYear ? "EEEE, d MMMM" : "EEEE, d MMMM yyyy") ?? day
    }

    /// "Journal 2026-12-02": a handwriting export's file name.
    static func exportName(_ day: String?) -> String { day.map { "Journal " + $0 } ?? "Journal" }

    // MARK: The page

    /// A journal day's page starts twice a new sermon page: its width, and the tallest a page may start.
    static let width = SermonTemplates.blankWidth
    static let height = DrawingFormat.oldMaxHeight
    /// The SWORD drill (the author, 2026-12-02): "Scripture, wait, observe, request, Dedicate".
    static let headings = ["Scripture", "Wait", "Observe", "Request", "Dedicate"]
    /// Room under each heading: about a landscape screen. Five of them end half way down the page.
    static let band = 600.0
    /// Where the first heading stands: at a sermon template's left edge, and 160 units down, clear of the box's
    /// tools. Where the tools float over the top of the page (the iPad beside another tile, Page only, the
    /// iPhone) they cover about 57 points of it: 62 units in a wide tile, about 150 on the iPhone. At a sermon
    /// template's 40 the Scripture heading opened hidden under them (the lane's first run on an iPad, 2026-12-02).
    static let headingLeft = 60.0, headingTop = 160.0, headingSize = 30.0

    /// The top of heading `index`'s band, and of the open whiteboard under the last.
    static func bandTop(_ index: Int) -> Double { headingTop + Double(index) * band }

    /// The day's first page: the same uid on every device, shaped as a UUID (never `kept/…` or
    /// `sermon-page/…`, which name other things on a sermon's leaf).
    static func firstPage(_ day: String) -> String {
        let hex = Array(WritingRule.contentUID(["journal-first-page", day]).prefix(32))
        let cuts = [8, 12, 16, 20]
        var out = ""
        for (i, c) in hex.enumerated() {
            if cuts.contains(i) { out.append("-") }
            out.append(c)
        }
        return out
    }

    /// The id of heading `index`'s text box on a day's first page: the same on every device, so two
    /// devices that each print the section before they sync leave five headings, not ten.
    static func headingID(_ day: String, _ index: Int) -> String {
        "journal-heading/" + WritingRule.contentUID([day, String(index)])
    }

    /// The uid of the piece that holds the printed section on a day's first page.
    static func sectionPiece(_ day: String) -> String { "journal-section/" + WritingRule.contentUID([day]) }

    // MARK: The FASTER Scale check-in

    /// The FASTER Scale check-in, under the SWORD section (the author, 2026-12-02: "add one faster scale to
    /// journal, template is in my obsidian"): his daily note template's FASTER Scale Check-In as a
    /// whiteboard has it. The seven stages in its order, each a line to mark and write beside, then Today's
    /// Summary's three lines. His template's wording, kept. The template's lists of behaviours to pick from
    /// are not printed (a published work's, and a page of pickers is not a whiteboard): a dropdown beside each
    /// stage opens them to read, and to tap onto the page under the stage, from a file outside the code
    /// (`FasterScale`, `FasterStageLayer`).
    static let fasterTitle = "FASTER Scale"
    static let fasterStages = ["Restoration", "Forgetting Priorities (F)", "Anxiety (A)", "Speeding Up (S)", "Ticked Off (T)",
                               "Exhausted (E)", "Relapsed / Moral Failure (R)"]
    static let fasterSummaryTitle = "Today’s Summary"
    static let fasterSummary = ["Double Bind I’m facing", "Commitment to Change for tomorrow", "Who I’ll reach out to"]
    /// His own check-in, on his own edition's pages only: the public edition prints the SWORD section alone.
    static var printsFaster: Bool { !StudyBible.isPublicEdition }
    /// Where the check-in stands: under Dedicate's room. A stage's line, and a summary line's room.
    static let fasterTop = headingTop + Double(headings.count) * band + 40
    static let stageRoom = 150.0, summaryRoom = 220.0, stageSize = 22.0, summaryTitleSize = 26.0
    static var fasterStagesTop: Double { fasterTop + 90 }
    static var fasterSummaryTop: Double { fasterStagesTop + Double(fasterStages.count) * stageRoom + 40 }
    /// Where everything printed ends and the open whiteboard begins.
    static var printedEnd: Double {
        printsFaster ? fasterSummaryTop + 80 + Double(fasterSummary.count) * summaryRoom : headingTop + Double(headings.count) * band
    }

    /// One printed line: a small bold text box, as wide as its words, not locked (the lasso carries it down
    /// with the writing under it when a part needs room; a locked box stays behind). No panel and nothing
    /// behind it: a text box takes every tap on it.
    static func printedBox(_ text: String, top: Double, size: Double) -> DrawingData.Text {
        var t = DrawingData.Text(x: headingLeft, y: top, width: max(160, (Double(text.count) * size * 0.8 + 16).rounded()),
                                 size: size, color: "ink", text: text)
        t.bold = true
        t.padding = 4
        return t
    }

    /// The SWORD headings as they are printed.
    static func swordBoxes() -> [DrawingData.Text] {
        headings.enumerated().map { i, heading in printedBox(heading, top: bandTop(i), size: headingSize) }
    }

    /// The FASTER Scale check-in as it is printed: its title, the seven stages, Today's Summary and its three lines.
    static func fasterBoxes() -> [DrawingData.Text] {
        var boxes = [printedBox(fasterTitle, top: fasterTop, size: headingSize)]
        boxes += fasterStages.enumerated().map { i, stage in printedBox(stage, top: fasterStagesTop + Double(i) * stageRoom, size: stageSize) }
        boxes.append(printedBox(fasterSummaryTitle, top: fasterSummaryTop, size: summaryTitleSize))
        boxes += fasterSummary.enumerated().map { i, line in printedBox(line, top: fasterSummaryTop + 80 + Double(i) * summaryRoom, size: stageSize) }
        return boxes
    }

    /// Everything printed on a day's first page, in the order it is kept (the SWORD headings first: each
    /// box's id is its place in this list, so the SWORD headings' ids are what they always were).
    static func headingBoxes() -> [DrawingData.Text] {
        swordBoxes() + (printsFaster ? fasterBoxes() : [])
    }

    /// A printed line, wherever the lasso has carried it since: not writing of his.
    static func isPrinted(_ t: DrawingData.Text) -> Bool {
        t.bold && headingBoxes().contains { $0.text == t.text && $0.size == t.size }
    }

    /// The printed headings as the study keeps them: each text box with its own id, the same on every
    /// device. A new day's box opens with these as what its page already holds (`openSermonBox`), so its
    /// first save writes none of them again as new, and `beginJournalDay` puts them in the study once.
    static func headingElements(_ day: String) -> [WritingElement] {
        headingBoxes().enumerated().map { i, box in WritingElement.make(box, kind: "text", id: headingID(day, i)) }
    }

    /// A journal day's first page: the SWORD section on its top half, the FASTER Scale check-in under it (his
    /// own edition), and open whiteboard below.
    static func startPage(paper: String = "plain") -> DrawingData {
        DrawingData(width: width, height: height, paper: paper, strokes: [], texts: headingBoxes())
    }

    /// Any later page of the day (Pages › New Page): the same size with nothing printed.
    static func blankPage(paper: String = "plain") -> DrawingData {
        DrawingData(width: width, height: height, paper: paper, strokes: [])
    }

    /// Whether the Scripture spot is still empty on a page: nothing written, typed or placed between the
    /// Scripture heading and the next one. A passage added from the Bible lands there when it is.
    static func scriptureSpotIsEmpty(_ page: DrawingData) -> Bool {
        let top = bandTop(0) + headingSize * 1.6, bottom = bandTop(1) - 8
        guard page.texts.contains(where: { $0.text == headings[0] && abs($0.y - bandTop(0)) < 1 && abs($0.x - headingLeft) < 1 }) else { return false }
        let inSpot: (Double) -> Bool = { $0 >= top && $0 <= bottom }
        if page.texts.contains(where: { $0.text != headings[0] && inSpot($0.y) }) { return false }
        return !page.strokes.contains { stroke in stroke.points.contains { $0.count >= 2 && inSpot($0[1]) } }
    }

    /// Where a passage lands in the Scripture spot: under the heading, at its left edge.
    static var scriptureSpotTop: Double { bandTop(0) + headingSize * 1.6 + 8 }

    /// One copy of each record among rows that share a uid (two devices may each have made a day before
    /// they synced): the newest change wins, then the earliest made, then a stable order. Every reader of
    /// sermon records takes its winner from here.
    static func resolved(_ copies: [SermonSession]) -> SermonSession? {
        copies.max { a, b in
            if a.updatedAt != b.updatedAt { return a.updatedAt < b.updatedAt }
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return (a.deletedAt ?? .distantPast) < (b.deletedAt ?? .distantPast)
        }
    }

    /// One record per uid, the winner of each.
    static func onePerUID(_ rows: [SermonSession]) -> [SermonSession] {
        var order: [String] = [], groups: [String: [SermonSession]] = [:]
        for row in rows {
            if groups[row.uid] == nil { order.append(row.uid) }
            groups[row.uid, default: []].append(row)
        }
        return order.compactMap { groups[$0].flatMap(resolved) }
    }
}

extension SermonSession {
    var isJournalDay: Bool { JournalDays.isJournal(uid) }
    /// The day a journal day's record is for; nil for a sermon.
    var journalDay: String? { JournalDays.day(of: uid) }
}

extension StudyActions {
    /// Every sermon record, journal days and Trash included, one per uid. For the few readers that need
    /// all of them (the archive, the handwriting inventory, Claude's resolver); lists use `sermons()` or
    /// `journalDays()`.
    func everySession() -> [SermonSession] { JournalDays.onePerUID(fetch(SermonSession.self)) }

    /// When each record began, by uid: the earliest start among its copies. The archive carries one row
    /// per uid, its newest copy, and that copy has no start when its device only opened a day another
    /// had written on: the row then takes this one, so the day still reads as begun once restored.
    func sessionStarts() -> [String: Date] {
        var starts: [String: Date] = [:]
        for row in fetch(SermonSession.self) {
            guard let at = row.startedAt else { continue }
            if let have = starts[row.uid], have <= at { continue }
            starts[row.uid] = at
        }
        return starts
    }

    /// The journal's days, the newest first, one per uid. `written` (the Journal page's list): only days
    /// with something on them, which the first save marks by setting `startedAt`; a day he only opened
    /// has a record and nothing else.
    func journalDays(inTrash: Bool = false, written: Bool = true) -> [SermonSession] {
        Self.journalDays(journalRecords(), inTrash: inTrash, written: written)
    }

    /// The Journal page's two lists from one read of the journal's records (lane journal-speed: the page read
    /// them twice each time it came forward, 19 ms a read on five years): the days written, as
    /// `journalDays()`, and the days in the Trash, written or not, as `journalDays(inTrash: true, written: false)`.
    func journalDayLists() -> (written: [SermonSession], trash: [SermonSession]) {
        let rows = journalRecords()
        return (Self.journalDays(rows, inTrash: false, written: true), Self.journalDays(rows, inTrash: true, written: false))
    }

    private func journalRecords() -> [SermonSession] {
        ReaderWork.count("journalRecordReads")
        let prefix = JournalDays.prefix
        return fetch(SermonSession.self, #Predicate<SermonSession> { $0.uid.starts(with: prefix) })
    }

    private static func journalDays(_ rows: [SermonSession], inTrash: Bool, written: Bool) -> [SermonSession] {
        // Written on any copy: a device that only opened the day after another wrote on it makes the newer
        // row, with no start, and the day must still be listed.
        let begun = Set(rows.filter { $0.startedAt != nil }.map(\.uid))
        return JournalDays.onePerUID(rows)
            .filter { ($0.deletedAt != nil) == inTrash && (!written || begun.contains($0.uid)) && $0.journalDay != nil }
            .sorted { $0.uid > $1.uid }
    }

    /// The record of a journal day, if it has one here.
    func journalDay(_ day: String) -> SermonSession? { JournalDays.uid(day).flatMap { sermon($0) } }

    /// The day's record, made if it isn't here: one small row, the same uid on every device. Nothing
    /// else of the day (leaf, page, printed section) exists until the first save.
    @discardableResult
    func ensureJournalDay(_ day: String) throws -> SermonSession {
        guard let uid = JournalDays.uid(day) else { throw Problem.message("That isn't a day") }
        if let found = sermon(uid) { return found }
        try requireHistoryNow()
        let record = SermonSession(uid: uid)
        context.insert(record)
        log("journal-day-made", uid, JournalDays.title(day))
        // As a new sermon's is: the leaf cache keeps through the save (lane speed-audit-5).
        let cache = LeafMigrationCache.of(context)
        cache.announceNewSermon(record)
        do { try context.save() } catch { cache.announcedSermon = nil; throw error }
        return record
    }

    /// A journal day's page is about to be saved with writing on it, in the save that keeps the page
    /// (nothing is saved here; the caller's save carries it, and its rollback takes it back):
    /// - the day begins now. `startedAt` is not set when the day is opened, so a day he only looked at
    ///   is never listed; any page's first writing sets it. Returns whether it did.
    /// - on the day's first page, the printed section goes into the study once, as one piece whose uid
    ///   and element ids come from the day (as a kept-aside page's line does, SermonScrollPieces.swift).
    ///   Another device that prints it before the two sync writes the same rows, and one that finds the
    ///   piece here writes nothing: five headings, never ten. A heading he changed before this save is
    ///   still in the piece; the page's own save takes it off and keeps his, as for any text box.
    @discardableResult
    func beginJournalDay(_ record: SermonSession, leaf: WritingLeaf, page: String, at now: Date = .now) throws -> Bool {
        guard let day = record.journalDay else { return false }
        try requireHistoryNow()
        // Never refused for a day in the Trash: a box open on it when another device trashed the day still
        // keeps what he wrote, with the day, and Restore brings both back.
        var began = false
        if record.startedAt == nil {
            record.startedAt = now
            record.updatedAt = now
            began = true
        }
        guard page == JournalDays.firstPage(day) else { return began }
        let uid = JournalDays.sectionPiece(day)
        guard fetch(WritingPiece.self, #Predicate<WritingPiece> { $0.uid == uid }).isEmpty else { return began }
        let piece = WritingPiece(uid: uid, placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                                 elements: JournalDays.headingElements(day), sourceRecordUID: uid, device: device)
        piece.sessionUID = record.uid
        piece.pageUID = page
        // The page as it starts, so the page's own save finds its space kept and reads nothing else for it.
        piece.pageGeometryJSON = WritingLeaves.Geometry(JournalDays.startPage()).json
        context.insert(piece)
        return began
    }

    /// Whether a day has anything on it, and the passage it cited first: Today's line. Two small reads
    /// by the day's uid, never its pieces or ink.
    func journalDayState(_ day: String) -> (written: Bool, passage: String?) {
        guard let uid = JournalDays.uid(day) else { return (false, nil) }
        let copies = fetch(SermonSession.self, #Predicate<SermonSession> { $0.uid == uid })
        guard let record = JournalDays.resolved(copies), record.deletedAt == nil,
              copies.contains(where: { $0.startedAt != nil }) else { return (false, nil) }
        return (true, passages(of: record).first?.label)
    }

    /// The first passage each written journal day cited, by the day's uid: one read for the whole list.
    func journalFirstPassages() -> [String: String] {
        let prefix = JournalDays.prefix
        let rows = fetch(SermonPassage.self, #Predicate<SermonPassage> { $0.sermonUID.starts(with: prefix) && $0.removedAt == nil })
        var first: [String: SermonPassage] = [:]
        for row in rows {
            if let have = first[row.sermonUID], (have.position, have.createdAt, have.uid) <= (row.position, row.createdAt, row.uid) { continue }
            first[row.sermonUID] = row
        }
        return first.mapValues(\.label)
    }
}
