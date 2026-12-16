import Foundation
import Observation
import SwiftData

/// The journal days' behaviours, read for the FASTER Scale Statistics page (lane faster-stats, `FasterStats`).
///
/// Nothing is written to the study and nothing of this is in it: what a day's first page shows under its
/// stages is worked out from the day's own rows, by the rule its page is read with
/// (`journalLeafElements`: its own pieces and its own changes), and kept for the run and in a small file in
/// the device's caches. So the page opens on the last figures and reads only the days written since.
///
/// What a visit costs. The pieces have no index, so every read of them walks the whole table (a second or
/// more with five years of journal): none of those reads is made on the main actor, and there are few.
/// - two counts (the journal's pieces, the changes) say whether anything was saved since the last visit.
///   Unmoved, and every day of the period kept: no row is read.
/// - moved: the rows saved since the last visit name the days touched (pieces and changes are only ever
///   added, each with the time it was made), and only those are read again. When the counts don't add up
///   to those rows (writing that arrived from another device, made before the last visit; a study put
///   back from an archive), everything kept is dropped and the period is read again.
/// - days are read thirty at a time, one walk of the table for the thirty, on a worker with a context of
///   its own that only reads; the worker decodes them and runs the rule, and only values come back. The
///   main actor reads the journal days' records (a small table) and places the text boxes.
@MainActor @Observable final class FasterCheckIns {
    /// The days of a period, as last read: what the page draws from.
    struct Shown: Equatable {
        var first: String
        var last: String
        var days: [FasterStats.Day]
    }

    struct Progress: Equatable {
        var done: Int
        var of: Int
    }

    private struct File: Codable {
        /// The file's shape. What the entries were worked out with is in `stages`; a change to the rule that
        /// neither the lists, the printed stages nor a stage's room shows (`FasterScale.under`,
        /// `FasterStats.entries`) must raise this, or days kept by the old rule would stand.
        var version = 1
        /// What the entries were placed with (`signature`): the lists' stages, the stages the page prints and
        /// a stage's room. Another of any, and nothing kept stands.
        var stages = ""
        /// The journal's pieces and the study's changes when the days were last checked, and when that was.
        var pieces: Int?
        var changes: Int?
        var checked: Date?
        var days: [String: [FasterStats.Entry]] = [:]
    }

    /// The period last read whole. Nil until one has been.
    private(set) var shown: Shown?
    /// While days are being read: how many of the period's are done.
    private(set) var progress: Progress?

    @ObservationIgnored private weak var container: ModelContainer?
    private let fileURL: URL?
    @ObservationIgnored private var file = File()
    @ObservationIgnored private var loaded = false
    /// The newest `refresh`: an older one still reading stops at its next step.
    @ObservationIgnored private var generation = 0
    /// The worker's read now under way or waiting its turn, if any (`onWorker`).
    @ObservationIgnored private var walking: Task<Void, Never>?
    #if DEBUG
    /// Tests: how many days' rows have been read from the store.
    @ObservationIgnored private(set) var daysRead = 0
    /// Tests: how many reads the store refused as one list of days (each then read a day at a time).
    @ObservationIgnored private(set) var listsRefused = 0
    #endif

    /// How many days' rows one read on the worker brings (each read walks the pieces once).
    nonisolated static let daysARead = 30
    /// The most rows made since the last check that one step reads to name the days touched (a month away
    /// from the page is some thousands, sermons' writing among them): past it, every day is read again in
    /// steps of its own.
    nonisolated static let touchedLimit = 2_000

    private static var held: [ObjectIdentifier: FasterCheckIns] = [:]

    /// One per study, never shared between a scratch study and the real one.
    static func of(_ context: ModelContext) -> FasterCheckIns {
        held = held.filter { $0.value.container != nil }
        let key = ObjectIdentifier(context.container)
        if let found = held[key], found.container === context.container { return found }
        let made = FasterCheckIns(context.container, file: cacheFile(context.container))
        held[key] = made
        return made
    }

    init(_ container: ModelContainer, file: URL?) {
        self.container = container
        fileURL = file
    }

    /// The study's own file in the device's caches (never in the study, an archive or iCloud); none for a
    /// study kept in memory.
    static func cacheFile(_ container: ModelContainer) -> URL? {
        guard let config = container.configurations.first, !config.isStoredInMemoryOnly else { return nil }
        let folder = URL.cachesDirectory.appending(path: AppIdentity.cachesFolder).appending(path: "FasterStats")
        // The study's own file has one name: on the iPad and the iPhone the study's folder moves with an install,
        // and a name made from its path would read every period again after each one and leave the old file,
        // with his words in it, behind. A scratch study's is named from its path, so it never meets the study's.
        let here = config.url.deletingLastPathComponent().standardizedFileURL.path
        if Store.startup.keepsViewSettings, here == Store.folder.standardizedFileURL.path { return folder.appending(path: "study.json") }
        let name = WritingRule.contentUID(["faster-stats", config.url.standardizedFileURL.path]).prefix(24)
        return folder.appending(path: "\(name).json")
    }

    /// What kept entries were placed with: the lists' stages, the stages the page prints, a stage's room.
    static func signature(_ stages: [FasterScale.Stage]) -> String {
        [stages.map(\.name).joined(separator: "\u{1}"), JournalDays.fasterStages.joined(separator: "\u{1}"), "\(JournalDays.stageRoom)"]
            .joined(separator: "\u{2}")
    }

    /// The figures of a period that ends today, or nil while its days haven't all been read.
    func summary(period: Int, today: String) -> FasterStats.Summary? {
        let first = FasterStats.firstDay(of: period, through: today)
        guard let shown, shown.last == today, shown.first <= first else { return nil }
        return FasterStats.summary(shown.days, from: first, through: today)
    }

    // MARK: Reading

    /// Brings the period's days up to date. The page calls it while it is in front, after the launch hold;
    /// a call made while another is reading takes over from it.
    ///
    /// The main actor reads only the journal days' records (a small table) and places the text boxes. Every
    /// read of the pieces and the changes is made on a worker, through a context of its own that only reads
    /// (`offMain`): the pieces have no index, so each such read walks the whole table, and with five years of
    /// journal that held the main thread for over a second a read (timed 2026-12-05).
    func refresh(_ actions: StudyActions, period: Int, today: String, stages: [FasterScale.Stage] = FasterScale.stages) async {
        guard JournalDays.printsFaster, !stages.isEmpty, let container, actions.context.container === container else { return }
        generation += 1
        let mine = generation
        await MainSteps.begin()
        guard !Task.isCancelled, mine == generation else { return }
        let first = FasterStats.firstDay(of: period, through: today)
        let live = actions.journalDays().compactMap(\.journalDay).filter { $0 >= first && $0 <= today }
        // Every journal day's record, in Trash or not: a change names its place, a day's leaf, which the
        // worker works out from these only when a change was made.
        var dayOfUID: [String: String] = [:]
        for record in actions.journalDays(inTrash: false, written: false) + actions.journalDays(inTrash: true, written: false) {
            if let day = record.journalDay { dayOfUID[record.uid] = day }
        }
        load()
        let names = Self.signature(stages)
        if file.stages != names { file = File(stages: names) }
        let kept = Kept(pieces: file.pieces, changes: file.changes, checked: file.checked)
        MainSteps.ended()

        guard let check = await onWorker(mine, container, { Self.check($0, kept: kept, dayOfUID: dayOfUID) }),
              !Task.isCancelled, mine == generation else { return stopped(mine) }
        // A day to be read again is dropped from what is kept here, before any is read: a read given up half
        // way leaves it missing, never stale.
        switch check.again {
        case .none: break
        case .days(let days): for day in days { file.days[day] = nil }
        case .all: file.days = [:]
        }
        file.pieces = check.pieces
        file.changes = check.changes
        file.checked = check.checked
        let order = live.filter { file.days[$0] == nil }

        var at = 0
        progress = order.isEmpty ? nil : Progress(done: live.count - order.count, of: live.count)
        while at < order.count {
            let chunk = Array(order[at..<min(at + Self.daysARead, order.count)])
            let read = await onWorker(mine, container) { context -> Read? in
                guard let rows = Self.rows(chunk, context) else { return nil }
                return Read(texts: rows.days.mapValues { Self.texts($0) }, refused: rows.refused)
            }
            // A read the store refused outright is not kept as "nothing there": the days stay unread, the
            // figures stay as they were, and the next visit reads them.
            guard let read = read ?? nil, !Task.isCancelled, mine == generation else { return stopped(mine) }
            await MainSteps.begin()
            guard mine == generation else { return }
            #if DEBUG
            daysRead += chunk.count
            if read.refused { listsRefused += 1 }
            #endif
            // The text boxes are placed here: `FasterScale.placed` measures words with a table of its own.
            for day in chunk { file.days[day] = FasterStats.entries(read.texts[day] ?? [], stages: stages) }
            at += chunk.count
            progress = Progress(done: live.count - (order.count - at), of: live.count)
            MainSteps.ended()
        }
        progress = nil
        let next = Shown(first: first, last: today, days: live.map { FasterStats.Day(day: $0, entries: file.days[$0] ?? []) })
        if next != shown { shown = next }
        // Days older than the longest period are let go: no period reads them, and the file holds his words.
        if let longest = FasterStats.periods.max() {
            let oldest = FasterStats.firstDay(of: max(longest, period), through: today)
            file.days = file.days.filter { $0.key >= oldest }
        }
        save()
    }

    /// A read given up half way (the page left, or a newer one took over): the days it did read are kept.
    private func stopped(_ mine: Int) {
        if mine == generation { progress = nil }
        save()
    }

    /// One walk of the pieces at a time for this reader, and none for a refresh a newer one has replaced: a
    /// walk can't be stopped once begun, and each save beside the page asks for a refresh. Nil when replaced.
    private func onWorker<T: Sendable>(_ mine: Int, _ container: ModelContainer, _ work: @escaping @Sendable (ModelContext) -> T) async -> T? {
        let before = walking
        let task = Task { @MainActor () -> T? in
            await before?.value
            guard mine == self.generation else { return nil }
            return await Self.offMain(container, work)
        }
        walking = Task { @MainActor in _ = await task.value }
        return await task.value
    }

    /// Runs `work` on a worker, with a context of its own on the study that only reads: nothing is inserted,
    /// saved or deleted through it, it sees what is saved, and no row leaves the worker (values only).
    nonisolated private static func offMain<T: Sendable>(_ container: ModelContainer, _ work: @escaping @Sendable (ModelContext) -> T) async -> T {
        await WritingRule.onDeepStack {
            let context = ModelContext(container)
            context.autosaveEnabled = false
            return work(context)
        }
    }

    /// What the last check kept, for the worker.
    struct Kept: Sendable {
        var pieces: Int?
        var changes: Int?
        var checked: Date?
    }

    /// What a check found: the counts now, the moment the next check asks from, and the days to read again.
    struct Check: Sendable {
        enum Again: Sendable, Equatable {
            case none, days(Set<String>), all
        }
        var pieces: Int?
        var changes: Int?
        var checked: Date
        var again: Again
    }

    private struct Read: Sendable {
        var texts: [String: [DrawingData.Text]]
        var refused: Bool
    }

    /// Whether anything was saved since the last check, and the days it touched. On the worker.
    nonisolated static func check(_ context: ModelContext, kept: Kept, dayOfUID: [String: String]) -> Check {
        // The next check asks for the rows made after this moment, taken before the counts: a row saved while
        // they run is then found a second time, the counts no longer add up, and every day is read again.
        // Never earlier than the last check's moment either: a visit on which nothing moved would otherwise
        // set it back to the clock, behind a row from a device whose clock runs ahead (its second review).
        var checked = max(Date.now, kept.checked ?? .distantPast)
        let pieces = try? context.fetchCount(FetchDescriptor<WritingPiece>(predicate: JournalWriting.inside()))
        let changes = try? context.fetchCount(FetchDescriptor<WritingChange>())
        var again = Check.Again.none
        if pieces == nil || changes == nil || pieces != kept.pieces || changes != kept.changes {
            // Never earlier than the newest row seen, so a row from a device whose clock runs ahead isn't taken
            // a second time for one that arrived later (a day written before it would then keep its old
            // figures: the branch review, 2026-12-05).
            if let touched = touched(context, kept: kept, pieces: pieces, changes: changes, dayOfUID: dayOfUID) {
                again = .days(touched.days)
                checked = max(checked, touched.newest)
            } else {
                again = .all
                checked = max(checked, newestRow(context, after: checked))
            }
        }
        return Check(pieces: pieces, changes: changes, checked: checked, again: again)
    }

    /// The latest stamp among the pieces and changes dated after `now` (a device whose clock runs ahead made
    /// them), or the distant past when there is none: at most one row of each, and only its date.
    nonisolated private static func newestRow(_ context: ModelContext, after now: Date) -> Date {
        var piece = FetchDescriptor<WritingPiece>(predicate: #Predicate<WritingPiece> { $0.createdAt > now },
                                                  sortBy: [SortDescriptor(\WritingPiece.createdAt, order: .reverse)])
        piece.fetchLimit = 1
        piece.propertiesToFetch = [\.createdAt]
        var change = FetchDescriptor<WritingChange>(predicate: #Predicate<WritingChange> { $0.createdAt > now },
                                                    sortBy: [SortDescriptor(\WritingChange.createdAt, order: .reverse)])
        change.fetchLimit = 1
        change.propertiesToFetch = [\.createdAt]
        let a = (try? context.fetch(piece))?.first?.createdAt ?? .distantPast
        let b = (try? context.fetch(change))?.first?.createdAt ?? .distantPast
        return max(a, b)
    }

    /// The journal days written or erased on since the last check, or nil when the rows saved since then
    /// don't account for the counts (then nothing kept can be trusted).
    nonisolated private static func touched(_ context: ModelContext, kept: Kept, pieces: Int?, changes: Int?,
                                            dayOfUID: [String: String]) -> (days: Set<String>, newest: Date)? {
        guard let since = kept.checked, let hadPieces = kept.pieces, let hadChanges = kept.changes, let pieces, let changes else { return nil }
        var days: Set<String> = [], newest = Date.distantPast
        if pieces != hadPieces {
            // One read, of only what names a piece's day, never its writing. A row past the limit says there
            // are too many for one read, and the read of every day takes over.
            var made = FetchDescriptor<WritingPiece>(predicate: #Predicate<WritingPiece> { $0.createdAt > since })
            made.fetchLimit = touchedLimit + 1
            made.propertiesToFetch = [\.sessionUID, \.noteUID, \.createdAt]
            guard let rows = try? context.fetch(made), rows.count <= touchedLimit else { return nil }
            let own = rows.filter(\.isJournalDays)
            guard hadPieces + own.count == pieces else { return nil }
            days.formUnion(own.compactMap { $0.sessionUID.flatMap(JournalDays.day(of:)) })
            newest = max(newest, rows.map(\.createdAt).max() ?? .distantPast)
        }
        if changes != hadChanges {
            var made = FetchDescriptor<WritingChange>(predicate: #Predicate<WritingChange> { $0.createdAt > since })
            made.fetchLimit = touchedLimit + 1
            made.propertiesToFetch = [\.placeUID, \.createdAt]
            guard let rows = try? context.fetch(made), rows.count <= touchedLimit, hadChanges + rows.count == changes else { return nil }
            newest = max(newest, rows.map(\.createdAt).max() ?? .distantPast)
            var leafDays: [String: String] = [:]
            for (uid, day) in dayOfUID { leafDays[SermonScroll.leafUID(uid)] = day }
            days.formUnion(rows.compactMap { leafDays[$0.placeUID] })
        }
        return (days, newest)
    }

    /// A day's own rows as plain values: what crosses to the worker.
    struct Rows: Sendable {
        struct Piece: Sendable {
            var uid: String
            var page: String?
            var place: String
            var bytes: Data
            var replaces: [String: [String]]
            var createdAt: Date
        }
        var firstPage: String
        var pieces: [Piece]
        var changes: [WritingRule.Change]
    }

    /// The days' rows in two reads: their own pieces on their leaves, and their leaves' changes. A piece
    /// whose file is missing is left out (reading it would trap), as the day's page leaves it. On the worker;
    /// `refused` when the store wouldn't take the days as one list, nil when a read threw.
    nonisolated private static func rows(_ days: [String], _ context: ModelContext) -> (days: [String: Rows], refused: Bool)? {
        var dayOf: [String: String] = [:], leafOf: [String: String] = [:]
        for day in days {
            guard let uid = JournalDays.uid(day) else { continue }
            dayOf[uid] = day
            leafOf[SermonScroll.leafUID(uid)] = day
        }
        let uids = Array(dayOf.keys), leaves = Array(leafOf.keys)
        let lost = DrawingFiles.missingPieces(in: context)
        // A read that throws answers nil, never "no rows": erased behaviours would come back, or a day read as empty.
        guard let read = pieceRows(uids, context),
              let changes = try? context.fetch(FetchDescriptor<WritingChange>(predicate: #Predicate<WritingChange> { leaves.contains($0.placeUID) }))
        else { return nil }
        let pieces = read.rows.filter { !lost.contains($0.uid) }
        var found: [String: Rows] = [:]
        for day in days { found[day] = Rows(firstPage: JournalDays.firstPage(day), pieces: [], changes: []) }
        // A page this build can't read shows nothing of itself (`unsupportedLeafPages`).
        var blocked: [String: Set<String>] = [:]
        for p in pieces {
            guard let day = p.sessionUID.flatMap({ dayOf[$0] }), leafOf[p.placeUID] == day, let page = p.pageUID else { continue }
            if p.pageGeometryJSON != nil, WritingLeaves.Geometry.read(p.pageGeometryJSON) == nil { blocked[day, default: []].insert(page) }
        }
        for p in pieces {
            guard let day = p.sessionUID.flatMap({ dayOf[$0] }), leafOf[p.placeUID] == day, WritingRule.drawable(p),
                  !(blocked[day]?.contains(p.pageUID ?? "") ?? false) else { continue }
            found[day]?.pieces.append(Rows.Piece(uid: p.uid, page: p.pageUID, place: p.placeUID, bytes: p.elements, replaces: p.replaces,
                                                 createdAt: p.createdAt))
        }
        for c in changes {
            guard let day = leafOf[c.placeUID] else { continue }
            found[day]?.changes.append(WritingRule.change(c))
        }
        return (found, read.refused)
    }

    /// The days' own pieces in one read (the table is walked once for them all); a day at a time should the
    /// store refuse the list, which the tests hold at never.
    nonisolated private static func pieceRows(_ uids: [String], _ context: ModelContext) -> (rows: [WritingPiece], refused: Bool)? {
        let together = #Predicate<WritingPiece> { $0.noteUID == nil && $0.sessionUID.flatMap { uids.contains($0) } == true }
        if let rows = try? context.fetch(FetchDescriptor<WritingPiece>(predicate: together)) { return (rows, false) }
        var rows: [WritingPiece] = []
        for uid in uids {
            guard let own = try? context.fetch(FetchDescriptor<WritingPiece>(predicate: #Predicate<WritingPiece> { $0.sessionUID == uid && $0.noteUID == nil }))
            else { return nil }
            rows += own
        }
        return (rows, true)
    }

    /// What the day's first page shows of text boxes: the rule over the day's own pieces and changes, then
    /// the first page's elements. On a worker: values only, and nothing kept (not `PieceElements`' table,
    /// which a period of days would fill).
    nonisolated static func texts(_ rows: Rows) -> [DrawingData.Text] {
        let pieces = rows.pieces.map { p in
            WritingRule.Piece(uid: p.uid, elements: WritingElement.decode(p.bytes), replaces: p.replaces, createdAt: p.createdAt,
                              noteUID: nil, placeUID: p.place)
        }
        let shown = WritingRule.shown(pieces: pieces, changes: rows.changes)
        var mine: Set<String> = []
        for (row, piece) in zip(rows.pieces, pieces) where row.page == rows.firstPage { mine.formUnion(piece.elements.map(\.id)) }
        return shown.filter { $0.kind == "text" && mine.contains($0.id) }.compactMap { $0.value(DrawingData.Text.self) }
    }

    // MARK: The file

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let fileURL, let data = try? Data(contentsOf: fileURL), let kept = try? JSONDecoder().decode(File.self, from: data),
              kept.version == 1 else { return }
        file = kept
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
