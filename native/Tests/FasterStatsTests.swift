import SwiftData
import XCTest

/// FASTER Scale Statistics (lane faster-stats; docs/lanes/faster-stats.md): what counts as a day's
/// behaviours, a check-in and its stage (`FasterStats`), and the reading of the days from a study, which
/// re-reads only the days written since (`FasterCheckIns`). The behaviours here are made up: the real lists
/// are a published work's and stay out of Git.
@MainActor
final class FasterStatsTests: XCTestCase {
    private let stages = [FasterScale.Stage(name: "Restoration", behaviours: ["made-up calm", "made-up rest"]),
                          FasterScale.Stage(name: "Anxiety (A)", behaviours: ["made-up worry", "made-up both"]),
                          FasterScale.Stage(name: "Ticked Off (T)", behaviours: ["made-up both", "made-up cross"])]
    private let pageWidth = Double(JournalDays.width)

    /// A behaviour put under a stage as a tap on its list puts it.
    private func put(_ words: String, under name: String, on texts: inout [DrawingData.Text], file: StaticString = #filePath, line: UInt = #line) throws {
        let stage = try XCTUnwrap(FasterScale.placed(texts, stages: stages).first { $0.name == name }, "no stage \(name)", file: file, line: line)
        texts.append(try XCTUnwrap(FasterScale.added(words, under: stage, texts: texts, ink: [], pageWidth: pageWidth), "no room", file: file, line: line))
    }

    private func entry(_ name: String, _ words: String) throws -> FasterStats.Entry {
        FasterStats.Entry(stage: try XCTUnwrap(JournalDays.fasterStages.firstIndex(of: name)), words: words)
    }

    // MARK: A day's behaviours

    func testADaysBehavioursAreThePlainBoxesUnderEachStage() throws {
        var texts = JournalDays.fasterBoxes()
        XCTAssertEqual(FasterStats.entries(texts, stages: stages), [], "the printed lines are no behaviour")
        try put("made-up worry", under: "Anxiety (A)", on: &texts)
        try put("made-up calm", under: "Restoration", on: &texts)
        try put("made-up rest", under: "Restoration", on: &texts)
        XCTAssertEqual(FasterStats.entries(texts, stages: stages),
                       [try entry("Restoration", "made-up calm"), try entry("Restoration", "made-up rest"), try entry("Anxiety (A)", "made-up worry")],
                       "by stage down the page, then as they stand under it")
    }

    func testWhatHeTypedUnderAStageCountsAndTheSameWordsUnderTwoStagesAreOneOfEach() throws {
        var texts = JournalDays.fasterBoxes()
        try put("made-up both", under: "Anxiety (A)", on: &texts)
        try put("made-up both", under: "Ticked Off (T)", on: &texts)
        // His own words, typed over two lines in a stage's room: one behaviour, on one line.
        try put("something of\nhis own", under: "Ticked Off (T)", on: &texts)
        XCTAssertEqual(FasterStats.entries(texts, stages: stages),
                       [try entry("Anxiety (A)", "made-up both"), try entry("Ticked Off (T)", "made-up both"), try entry("Ticked Off (T)", "something of his own")])
        // The same words twice under one stage count once.
        try put("Made-up Both ", under: "Anxiety (A)", on: &texts)
        XCTAssertEqual(FasterStats.entries(texts, stages: stages).filter { $0.stage == 2 }.count, 1)
    }

    func testABoldBoxAPhotoABoxOutsideEveryRoomAndAStageWithNoListAreNotCounted() throws {
        var texts = JournalDays.fasterBoxes()
        try put("made-up calm", under: "Restoration", on: &texts)
        var bold = try XCTUnwrap(texts.last)
        bold.text = "a bold line"; bold.bold = true; bold.x += 400
        var carried = try XCTUnwrap(texts.last)
        carried.text = "carried off"; carried.y = 300
        // Under a stage the file names no behaviours for (no dropdown, so no room that counts).
        let unlisted = try XCTUnwrap(JournalDays.fasterBoxes().first { $0.text == "Exhausted (E)" })
        var stray = try XCTUnwrap(texts.last)
        stray.text = "under no list"; stray.y = unlisted.y + 40
        XCTAssertEqual(FasterStats.entries(texts + [bold, carried, stray], stages: stages), [try entry("Restoration", "made-up calm")])
        XCTAssertEqual(FasterStats.entries(texts, stages: []), [], "no file: nothing is counted")
    }

    // MARK: The period

    func testThePeriodIsTodayAndTheDaysBeforeItByTheCalendar() {
        XCTAssertEqual(FasterStats.firstDay(of: 30, through: "2026-12-05"), "2026-11-06")
        XCTAssertEqual(FasterStats.firstDay(of: 1, through: "2026-12-05"), "2026-12-05")
        // Across the autumn clock change and a leap day: a journal day has no hour in it.
        XCTAssertEqual(FasterStats.firstDay(of: 90, through: "2026-12-05"), "2026-09-07")
        XCTAssertEqual(FasterStats.firstDay(of: 180, through: "2028-03-31"), "2027-10-04")
        XCTAssertEqual(FasterStats.day("2028-02-28", adding: 2), "2028-03-01")
        XCTAssertEqual(FasterStats.days(from: "2026-11-06", to: "2026-12-05"), 29)
        XCTAssertEqual(FasterStats.days(from: "2026-10-30", to: "2026-11-02"), 3, "over the night the clocks go back")
        XCTAssertNil(FasterStats.day("not a day", adding: 1))
        XCTAssertEqual(FasterStats.shortDay("2026-11-06"), "6 Nov")
    }

    // MARK: The figures

    private func day(_ day: String, _ entries: [(Int, String)]) -> FasterStats.Day {
        FasterStats.Day(day: day, entries: entries.map { FasterStats.Entry(stage: $0.0, words: $0.1) })
    }

    func testTheFiguresOfAPeriod() {
        let days = [
            day("2026-12-05", [(0, "calm"), (0, "rest")]),                    // Restoration only
            day("2026-12-04", [(0, "calm"), (2, "worry"), (4, "cross")]),     // stage 5
            day("2026-12-03", []),                                            // written, nothing under a stage
            day("2026-12-01", [(2, "Worry"), (2, "both")]),                   // stage 3
            day("2026-11-05", [(6, "outside the period")]),
        ]
        let s = FasterStats.summary(days, from: "2026-11-06", through: "2026-12-05")
        XCTAssertEqual(s.checkIns, 3, "a day with nothing under a stage is no check-in, never a Restoration day")
        XCTAssertEqual(s.restorationDays, 1, "a day whose only behaviours are under Restoration")
        XCTAssertEqual(try XCTUnwrap(s.averageStage), (1 + 5 + 3) / 3.0, accuracy: 0.0001)
        XCTAssertEqual(FasterStats.average(s.averageStage), "3.0")
        XCTAssertEqual(s.furthestStage, 4)
        XCTAssertEqual(s.byStage, [3, 0, 3, 0, 1, 0, 0])
        XCTAssertEqual(s.behaviours, 7)
        XCTAssertEqual(s.bars, [.init(day: "2026-12-01", stage: 2), .init(day: "2026-12-04", stage: 4), .init(day: "2026-12-05", stage: 0)], "the oldest first")
        XCTAssertEqual(s.recent.map(\.day), ["2026-12-05", "2026-12-04", "2026-12-01"], "the newest first")
        XCTAssertEqual(s.recent.map(\.behaviours), [2, 3, 2])
        // The most frequent: by days, then the earlier stage, then the words; one row whatever the capitals.
        XCTAssertEqual(s.top.map(\.count), [2, 2, 1, 1, 1])
        XCTAssertEqual(s.top.map(\.words), ["calm", "Worry", "rest", "both", "cross"])
        XCTAssertEqual(s.top.map(\.stage), [0, 2, 0, 2, 4])
    }

    func testNoCheckInHasNoAverageAndTheListsAreCut() {
        let none = FasterStats.summary([day("2026-12-05", [])], from: "2026-11-06", through: "2026-12-05")
        XCTAssertEqual(none.checkIns, 0)
        XCTAssertNil(none.averageStage)
        XCTAssertNil(none.furthestStage)
        XCTAssertEqual(FasterStats.average(nil), "–")
        // Forty days, each with its own behaviour: the top 15 and the newest 20.
        var many: [FasterStats.Day] = []
        for index in 0..<40 {
            let name = FasterStats.day("2026-12-05", adding: -index) ?? ""
            many.append(day(name, [(1, "behaviour \(String(format: "%02d", index))"), (1, "every day")]))
        }
        let s = FasterStats.summary(many + [many[0]], from: "2026-01-01", through: "2026-12-05")
        XCTAssertEqual(s.checkIns, 40, "one day once, even held twice")
        XCTAssertEqual(s.top.count, FasterStats.topCount)
        XCTAssertEqual(s.top.first?.words, "every day")
        XCTAssertEqual(s.top.first?.count, 40)
        XCTAssertEqual(s.recent.count, FasterStats.recentCount)
        XCTAssertEqual(s.recent.first?.day, "2026-12-05")
        XCTAssertEqual(s.bars.count, 40)
    }

    func testStageNamesAreThePagesAndTheShortFormIsTheLetter() {
        XCTAssertEqual(FasterStats.stageName(0), "Restoration")
        XCTAssertEqual(FasterStats.shortName(0), "Restoration", "it has no letter")
        XCTAssertEqual(FasterStats.shortName(1), "F")
        XCTAssertEqual(FasterStats.shortName(6), "R")
        XCTAssertEqual(FasterStats.stageName(6), JournalDays.fasterStages[6])
        XCTAssertEqual(FasterStats.periods, [30, 90, 180])
    }

    // MARK: The page's tab

    func testThePageIsATabOfItsOwnOnePerWindow() {
        XCTAssertEqual(TabPage.fasterStats.id, "page:faster")
        XCTAssertEqual(TabPage(id: "page:faster"), JournalDays.printsFaster ? .fasterStats : nil)
        XCTAssertNil(TabPage(id: "page:faster/30"), "it has no parts")
        XCTAssertTrue(TabPage.fasterStats.onePerWindow)
    }
}

/// The saves heard on a study, by whether its main context made them (heard on whichever thread saved).
private final class Saves: @unchecked Sendable {
    private let lock = NSLock()
    private var main = 0, other = 0
    func heard(main isMain: Bool) {
        lock.lock()
        if isMain { main += 1 } else { other += 1 }
        lock.unlock()
    }
    var counts: (main: Int, other: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (main, other)
    }
}

/// The reading of the days from a study (`FasterCheckIns`), on a scratch study in memory.
@MainActor
final class FasterCheckInsTests: XCTestCase {
    var container: ModelContainer!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    private let stages = [FasterScale.Stage(name: "Restoration", behaviours: ["made-up calm", "made-up rest"]),
                          FasterScale.Stage(name: "Anxiety (A)", behaviours: ["made-up worry"])]
    private let today = "2026-12-05"

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-faster-stats-" + UUID().uuidString)!, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
    }

    /// The day's first page saved with these behaviours under their stages (and a stroke, as a written day has).
    private func write(_ day: String, _ behaviours: [(String, String)], file: StaticString = #filePath, line: UInt = #line) throws {
        model.openJournalDay(day)
        var page = model.drawing?.initial ?? JournalDays.startPage()
        if page.texts.isEmpty { page = JournalDays.startPage() }
        page.texts.removeAll { !JournalDays.isPrinted($0) }
        for (name, words) in behaviours {
            let stage = try XCTUnwrap(FasterScale.placed(page.texts, stages: stages).first { $0.name == name }, file: file, line: line)
            page.texts.append(try XCTUnwrap(FasterScale.added(words, under: stage, texts: page.texts, ink: [], pageWidth: Double(page.width)), file: file, line: line))
        }
        if page.strokes.isEmpty {
            page.strokes = [DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100, 700, 0.5], [140, 710, 0.7]])]
        }
        XCTAssertTrue(model.keepLeafDrawing(page, close: true), model.problem ?? "", file: file, line: line)
    }

    private func reader(file: URL? = nil) -> FasterCheckIns { FasterCheckIns(container, file: file) }

    private func read(_ reader: FasterCheckIns, period: Int = 30) async -> FasterStats.Summary? {
        await reader.refresh(actions, period: period, today: today, stages: stages)
        return reader.summary(period: period, today: today)
    }

    private func figures(_ reader: FasterCheckIns, period: Int = 30, file: StaticString = #filePath, line: UInt = #line) async throws -> FasterStats.Summary {
        let read = await read(reader, period: period)
        return try XCTUnwrap(read, "the period was not read", file: file, line: line)
    }

    func testTheDaysAreReadAsTheirPagesShowThem() async throws {
        guard JournalDays.printsFaster else { throw XCTSkip("his edition only") }
        try write("2026-12-04", [("Restoration", "made-up calm")])
        try write("2026-12-02", [("Restoration", "made-up rest"), ("Anxiety (A)", "made-up worry")])
        try write("2026-12-01", [])
        let reader = reader()
        XCTAssertNil(reader.summary(period: 30, today: today), "nothing read yet: no figure")
        let s = try await figures(reader)
        XCTAssertEqual(s.checkIns, 2, "the day with nothing under a stage is no check-in")
        XCTAssertEqual(s.restorationDays, 1)
        XCTAssertEqual(s.furthestStage, 2)
        XCTAssertEqual(s.recent.map(\.day), ["2026-12-04", "2026-12-02"])
        XCTAssertEqual(Set(s.top.map(\.words)), ["made-up calm", "made-up rest", "made-up worry"])
        XCTAssertNil(reader.progress)

        // The same answer as the page's own reading of the day.
        for day in ["2026-12-04", "2026-12-02", "2026-12-01"] {
            let uid = try XCTUnwrap(JournalDays.uid(day))
            let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(uid)))
            let page = actions.leafElements(leaf, page: JournalDays.firstPage(day)).filter { $0.kind == "text" }
                .compactMap { $0.value(DrawingData.Text.self) }
            let mine = try XCTUnwrap(reader.shown?.days.first { $0.day == day })
            XCTAssertEqual(mine.entries, FasterStats.entries(page, stages: stages), day)
        }
    }

    /// A device whose clock runs ahead: its row is newer than the moment the days were last checked. A day it
    /// wrote before that, arriving after, must still be read again: the rows made "since the last check" would
    /// otherwise be that one future row a second time, and account for the count (the branch review, 2026-12-05).
    func testARowFromAClockAheadDoesNotHideADayThatArrivesLater() async throws {
        guard JournalDays.printsFaster else { throw XCTSkip("his edition only") }
        try write("2026-12-04", [("Restoration", "made-up calm")])
        try write("2026-12-03", [("Restoration", "made-up rest")])
        let reader = reader()
        _ = await read(reader)
        // The other device, an hour ahead, writes on the 3rd, and the row is here.
        var mark = Date.now
        try write("2026-12-03", [("Restoration", "made-up rest"), ("Anxiety (A)", "made-up worry")])
        try stamp("2026-12-03", madeAfter: mark, as: Date.now.addingTimeInterval(3_600))
        let before = Date.now
        var s = try await figures(reader)
        XCTAssertEqual(s.byStage[2], 1)
        // A visit on which nothing moved: the moment the next check asks from must not fall back to this
        // device's clock, behind the row from the clock ahead (the second review, 2026-12-05).
        _ = await read(reader)
        // What it wrote on the 4th before that arrives now, under its earlier time.
        mark = Date.now
        try write("2026-12-04", [("Restoration", "made-up calm"), ("Anxiety (A)", "made-up worry")])
        try stamp("2026-12-04", madeAfter: mark, as: before)
        s = try await figures(reader)
        XCTAssertEqual(s.byStage[2], 2, "the day that arrived late is read again")
    }

    /// The pieces a save just made on a day, given the time another device made them.
    private func stamp(_ day: String, madeAfter mark: Date, as date: Date, file: StaticString = #filePath, line: UInt = #line) throws {
        let uid = try XCTUnwrap(JournalDays.uid(day), file: file, line: line)
        let rows = try actions.context.fetch(FetchDescriptor<WritingPiece>()).filter { $0.sessionUID == uid && $0.createdAt > mark }
        XCTAssertFalse(rows.isEmpty, "the save made no piece", file: file, line: line)
        for row in rows { row.createdAt = date }
        try actions.context.save()
    }

    func testOnlyTheDaysWrittenSinceAreReadAgain() async throws {
        guard JournalDays.printsFaster else { throw XCTSkip("his edition only") }
        try write("2026-12-04", [("Restoration", "made-up calm")])
        try write("2026-12-03", [("Anxiety (A)", "made-up worry")])
        let reader = reader()
        _ = await read(reader)
        XCTAssertEqual(reader.daysRead, 2)
        _ = await read(reader)
        XCTAssertEqual(reader.daysRead, 2, "nothing saved since: no row is read")

        // One day gains a behaviour: that day alone is read again.
        try write("2026-12-03", [("Anxiety (A)", "made-up worry"), ("Restoration", "made-up rest")])
        var s = try await figures(reader)
        XCTAssertEqual(reader.daysRead, 3)
        XCTAssertEqual(s.byStage[0], 2)
        XCTAssertEqual(s.byStage[2], 1)

        // A behaviour taken off (a save that only removes): its day is read again and it is gone.
        try write("2026-12-03", [("Restoration", "made-up rest")])
        s = try await figures(reader)
        XCTAssertEqual(reader.daysRead, 4)
        XCTAssertEqual(s.byStage[2], 0, "taken off the page, off the figures")
        XCTAssertEqual(s.recent.first { $0.day == "2026-12-03" }?.stage, 0)

        // A longer period reads only the days it adds.
        try write("2026-10-01", [("Anxiety (A)", "made-up worry")])
        _ = await read(reader)
        XCTAssertEqual(reader.daysRead, 4, "the new day is outside 30 days")
        s = try await figures(reader, period: 90)
        XCTAssertEqual(reader.daysRead, 5)
        XCTAssertEqual(s.checkIns, 3)
        XCTAssertEqual(try XCTUnwrap(reader.summary(period: 30, today: today)).checkIns, 2, "the shorter period from the same reading")
        XCTAssertEqual(reader.listsRefused, 0, "the store takes a list of days in one read: a day at a time walks the pieces once a day")
    }

    /// More days than one read takes: each read's days go to the store as one list, never a day at a time
    /// (a day at a time walks the pieces once a day).
    func testAPeriodLongerThanOneReadIsReadAListAtATime() async throws {
        guard JournalDays.printsFaster else { throw XCTSkip("his edition only") }
        let days = (1...30).map { String(format: "2026-11-%02d", $0) } + ["2026-12-01", "2026-12-02"]
        XCTAssertGreaterThan(days.count, FasterCheckIns.daysARead, "more than one read's worth")
        for day in days { try write(day, [("Anxiety (A)", "made-up worry")]) }
        let reader = reader()
        let s = try await figures(reader, period: 90)
        XCTAssertEqual(reader.daysRead, days.count)
        XCTAssertEqual(reader.listsRefused, 0, "a full read's list of days is taken in one read")
        XCTAssertEqual(s.checkIns, days.count)
        XCTAssertEqual(s.byStage[2], days.count)
    }

    /// The worker's context only reads: across a first read, a visit with nothing new and a read of one
    /// day written since, no context on the study but the main one saves.
    func testAReadSavesNothingThroughTheWorkersContext() async throws {
        guard JournalDays.printsFaster else { throw XCTSkip("his edition only") }
        let study: ModelContainer = container
        let main = ObjectIdentifier(study.mainContext)
        let saves = Saves()
        let watch = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            guard let context = note.object as? ModelContext, context.container === study else { return }
            saves.heard(main: ObjectIdentifier(context) == main)
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        try write("2026-12-04", [("Restoration", "made-up calm")])
        try write("2026-12-03", [("Anxiety (A)", "made-up worry")])
        XCTAssertGreaterThan(saves.counts.main, 0, "the watch hears a save: the page's own")
        let reader = reader()
        var before = saves.counts.other
        var s = try await figures(reader)
        XCTAssertEqual(s.checkIns, 2)
        _ = await read(reader)
        XCTAssertEqual(saves.counts.other, before, "the first read and the visit after it saved nothing")
        try write("2026-12-03", [("Anxiety (A)", "made-up worry"), ("Restoration", "made-up rest")])
        before = saves.counts.other
        s = try await figures(reader)
        XCTAssertEqual(s.byStage[0], 2)
        XCTAssertEqual(saves.counts.other, before, "the read of the day written since saved nothing")
    }

    func testADayInTrashIsNotCountedAndComesBack() async throws {
        guard JournalDays.printsFaster else { throw XCTSkip("his edition only") }
        try write("2026-12-04", [("Restoration", "made-up calm")])
        try write("2026-12-03", [("Anxiety (A)", "made-up worry")])
        let reader = reader()
        do { let got = try await figures(reader).checkIns; XCTAssertEqual(got, 2) }
        XCTAssertTrue(model.trashJournalDay("2026-12-03"), model.problem ?? "")
        do { let got = try await figures(reader).checkIns; XCTAssertEqual(got, 1) }
        XCTAssertTrue(model.restoreJournalDay("2026-12-03"), model.problem ?? "")
        do { let got = try await figures(reader).checkIns; XCTAssertEqual(got, 2) }
    }

    func testTheFileKeepsTheDaysBetweenLaunchesAndADamagedOneIsIgnored() async throws {
        guard JournalDays.printsFaster else { throw XCTSkip("his edition only") }
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-faster-stats-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "kept.json")
        try write("2026-12-04", [("Restoration", "made-up calm")])
        let first = reader(file: file)
        do { let got = try await figures(first).checkIns; XCTAssertEqual(got, 1) }
        XCTAssertEqual(first.daysRead, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        // The next launch: the figures from the file, no row read.
        let second = reader(file: file)
        do { let got = try await figures(second).checkIns; XCTAssertEqual(got, 1) }
        XCTAssertEqual(second.daysRead, 0)

        // Written since, by another launch: that day is read.
        try write("2026-12-04", [("Restoration", "made-up calm"), ("Anxiety (A)", "made-up worry")])
        let third = reader(file: file)
        do { let got = try await figures(third).furthestStage; XCTAssertEqual(got, 2) }
        XCTAssertEqual(third.daysRead, 1)

        // Another list of stages: nothing kept stands.
        let other = reader(file: file)
        await other.refresh(actions, period: 30, today: today, stages: [stages[0]])
        XCTAssertEqual(other.daysRead, 1)
        XCTAssertEqual(try XCTUnwrap(other.summary(period: 30, today: today)).furthestStage, 0)

        // A file that can't be read is as none.
        try Data("not json".utf8).write(to: file)
        let fourth = reader(file: file)
        do { let got = try await figures(fourth).checkIns; XCTAssertEqual(got, 1) }
        XCTAssertEqual(fourth.daysRead, 1)
    }

    func testNoStagesReadsNothing() async throws {
        try write("2026-12-04", [])
        let reader = reader()
        await reader.refresh(actions, period: 30, today: today, stages: [])
        XCTAssertEqual(reader.daysRead, 0)
        XCTAssertNil(reader.summary(period: 30, today: today))
    }
}
