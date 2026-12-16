import Foundation
import SwiftData

#if DEBUG
/// Debug step for lane journal (docs/lanes/journal.md › Proof), on a scratch study only (`WOL_STORE_DIR`):
///   journal-seed                   five years of journal, for the speed limits (SpeedUITests' journal tests):
///                                  1,825 journal days ending today, each written in about 150 saves (pieces),
///                                  today's page 2,000 strokes and yesterday's 5,000, on pages 1900 × 6000
///   journal-seed=<days>x<pieces>   the same, smaller (a quick try by hand)
///   journal                        the Journal page, in its tab
///   journal-day[=<yyyy-MM-dd>]     a day's page in the drawing box (today's without a day)
///
/// The rows are inserted as the box's saves leave them (the day's record begun, its leaf, the printed SWORD
/// section as its one piece, then a piece a save), never drawn: a stroke is 22 points, his own average
/// (1,114,455 points in 50,465 strokes, 2026-12-02), made from fixed numbers so two runs seed the same pages.
/// A day that already has its record is left as it is, so a second run adds only what is missing (a new
/// today), and the full page's day stays the one first made. Except, in the speed test's own copy of his study
/// (`JournalSeed.replaces`), the two full days: a page that doesn't hold just their strokes, such as one he wrote
/// himself that day, is taken out of the copy first. Left there, his own page was what the test opened and timed as
/// the 5,000 strokes (2026-12-13).
///
/// When it ends it writes `journal-seed.json` in the store's folder: `done`, the journal's days in the store
/// (`days`), `today` (the 2,000-stroke day) and `full` (the 5,000-stroke day) as "yyyy-MM-dd", `pieces` (a
/// day), `todayStrokes` and `fullStrokes` as counted in the store, `seconds`, and `problem` when it stopped. The
/// test waits for that file; nothing else says it ended.
@MainActor
extension DebugScene {
    static let journalSeedFile = "journal-seed.json"

    static func journalStep(_ step: String, _ model: AppModel) async -> Bool {
        // For a look by hand (a window's picture, the simulator): the Journal page, or a day's page in the box
        // ("journal-day" today's, "journal-day=2026-12-01" that day's).
        if step == "journal" { model.openPlace(.journal); return true }
        // SpeedUITests' tiles for the journal (lane journal): a debug copy keeps no tabs (`keepsViewSettings`), so a
        // launch argument can't hand it a layout (the tests failed on that the first time their seed ran on the
        // iPad, 2026-12-05). The Bible, Today in a tile of its own at its right, and the Journal page's tab behind
        // Notes, never in front: bringing it forward is what the test times, so nothing here asks for its days.
        if step == "journal-tiles" {
            if !model.tiles.contains(Tiles.Tab.study) { model.tiles.open(Tiles.Tab.study, front: false) }
            if !model.tiles.contains(Tiles.Tab.today), let bible = model.tiles.tile(holding: Tiles.Tab.bible)?.id {
                _ = model.tiles.openInNewTile(Tiles.Tab.today, beside: bible, edge: .right)
            }
            if !model.tiles.contains(TabPage.journal.id), let notes = model.tiles.tile(holding: Tiles.Tab.study)?.id {
                model.tiles.open(TabPage.journal.id, in: notes, front: false)
            }
            if let bible = model.tiles.tile(holding: Tiles.Tab.bible)?.id { model.tiles.activate(bible) }
            return true
        }
        if step == "journal-day" || step.hasPrefix("journal-day=") {
            guard Store.isScratch else { print("journal-day: only in a scratch study (WOL_STORE_DIR)"); return true }
            model.openJournalDay(step.hasPrefix("journal-day=") ? String(step.dropFirst("journal-day=".count)) : nil)
            return true
        }
        if step == "cloudkit-model" { cloudKitModelCheck(); return true }
        // Lane faster-stats: the statistics page, and check-ins to draw it with ("faster-seed=180": that many
        // days ending today, three in four with behaviours from the device's own list under one to three stages).
        if step == "faster-stats" { model.showFasterStats(); return true }
        if step.hasPrefix("faster-seed=") {
            guard Store.isScratch else { print("faster-seed: only in a scratch study (WOL_STORE_DIR)"); return true }
            seedCheckIns(model, days: Int(step.dropFirst("faster-seed=".count)) ?? 30)
            return true
        }
        // How long the statistics' read takes, as the page asks for it ("faster-time=180": that period): every day
        // the first time, again with nothing written, and again after one day's save. The longest gap between
        // main-thread turns is what he would feel. Written to faster-time.txt in the scratch study's folder.
        if step.hasPrefix("faster-time") {
            guard Store.isScratch else { print("faster-time: only in a scratch study (WOL_STORE_DIR)"); return true }
            await model.afterLaunchHold()
            let period = Int(step.dropFirst("faster-time=".count)) ?? 180, today = JournalDays.today()
            func ms(_ d: Duration) -> String { "\(Int(d / .milliseconds(1))) ms" }
            var lines = ""
            // The main actor's own part of a read: the journal days' records, three times.
            let listed = ContinuousClock.now
            let records = model.actions.journalDays().count + model.actions.journalDays(inTrash: false, written: false).count
                + model.actions.journalDays(inTrash: true, written: false).count
            lines += "faster-time the journal days' records, three reads on the main actor: \(records) rows, \(ms(ContinuousClock.now - listed))\n"
            // What the app does by itself after a save (the seed's, then the one day's) is not the read's: each
            // read is timed once the main thread has been quiet for two seconds.
            func quiet() async -> String {
                let began = ContinuousClock.now
                var last = began, calmSince = began, longest = Duration.zero
                while ContinuousClock.now - calmSince < .seconds(2), ContinuousClock.now - began < .seconds(120) {
                    try? await Task.sleep(for: .milliseconds(1))
                    let now = ContinuousClock.now
                    if now - last > .milliseconds(50) { calmSince = now; longest = max(longest, now - last) }
                    last = now
                }
                return "quiet after \(ms(ContinuousClock.now - began)), longest gap while settling \(ms(longest))"
            }
            for name in ["first read", "again, nothing written", "after one day's save"] {
                if name.hasPrefix("after") { seedCheckIns(model, days: 1) }
                lines += "faster-time before \(name): \(await quiet())\n"
                let flag = Flag(), began = ContinuousClock.now
                Task { @MainActor in
                    await model.refreshFasterStats(period: period, today: today)
                    flag.done = true
                }
                // The longest gap between main-thread turns, and the longest a small read of the study took on the
                // main actor meanwhile (whether the worker's walks of the pieces hold the main context's reads up).
                var longest = Duration.zero, last = began, slowest = Duration.zero, turns = 0
                while !flag.done {
                    try? await Task.sleep(for: .milliseconds(1))
                    var now = ContinuousClock.now
                    longest = max(longest, now - last)
                    turns += 1
                    if turns % 20 == 0 {
                        _ = model.actions.journalDay(today)
                        let after = ContinuousClock.now
                        slowest = max(slowest, after - now)
                        now = after
                    }
                    last = now
                }
                let found = model.fasterCheckIns.summary(period: period, today: today)?.checkIns ?? -1
                lines += "faster-time \(name): \(period) days, \(found) check-ins, \(ms(ContinuousClock.now - began)), longest main-thread gap \(ms(longest)), slowest small read on the main actor \(ms(slowest))\n"
            }
            print(lines)
            try? lines.write(to: Store.folder.appending(path: "faster-time.txt"), atomically: true, encoding: .utf8)
            return true
        }
        guard step == "journal-seed" || step.hasPrefix("journal-seed=") else { return false }
        guard Store.isScratch else {
            print("journal-seed: only in a scratch study (WOL_STORE_DIR)")
            return true
        }
        var days = 1_825, pieces = 150
        if step.hasPrefix("journal-seed=") {
            let size = step.dropFirst("journal-seed=".count).split(separator: "x").compactMap { Int($0) }
            if size.count == 2, size[0] >= 1, size[1] >= 1 { days = size[0]; pieces = size[1] }
        }
        await seedJournal(model, days: days, pieces: pieces)
        return true
    }

    /// Says a read begun in a task of its own has ended.
    private final class Flag { var done = false }

    /// Check-ins as a tap on a stage's list leaves them, saved through the box's own save, a day at a time.
    private static func seedCheckIns(_ model: AppModel, days: Int) {
        let stages = FasterScale.stages, today = JournalDays.today()
        guard !stages.isEmpty else { print("faster-seed: no \(FasterScale.fileName) among the reference files"); return }
        for back in 0..<max(1, days) where back % 4 != 3 {
            guard let day = FasterStats.day(today, adding: -back) else { continue }
            model.openJournalDay(day)
            guard var page = model.drawing?.initial else { continue }
            // One to three stages, drifting up and down the scale over the weeks; one or two behaviours each.
            let furthest = [0, 1, 2, 1, 3, 2, 4, 1, 0, 5, 2, 6, 3, 1][back % 14]
            for (turn, index) in Set([0, furthest / 2, furthest]).sorted().enumerated() {
                guard let stage = FasterScale.placed(page.texts, stages: stages).first(where: { $0.id == index }) else { continue }
                for pick in 0..<(1 + (back + turn) % 2) {
                    let words = stage.behaviours[(back * 3 + turn + pick * 5) % stage.behaviours.count]
                    guard !FasterScale.ticked(page.texts, under: stage).contains(FasterScale.key(words)),
                          let box = FasterScale.added(words, under: stage, texts: page.texts, ink: [], pageWidth: Double(page.width)) else { continue }
                    page.texts.append(box)
                }
            }
            if !model.keepLeafDrawing(page, close: true) { print("faster-seed: \(day) not saved: \(model.problem ?? "")") }
        }
    }

    private static func seedJournal(_ model: AppModel, days: Int, pieces: Int) async {
        let began = Date()
        let marker = Store.folder.appending(path: journalSeedFile)
        let today = JournalDays.today()
        let kept = (try? Data(contentsOf: marker)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        // The full page's day: the one an earlier seed made, else yesterday.
        let full = (kept["full"] as? String).flatMap { SermonRecord.day($0) } ?? Day.adding(-1, to: today)
        // The days here already, in Trash or not, written or only opened: none is made twice.
        var have = Set((model.actions.journalDays(inTrash: false, written: false) + model.actions.journalDays(inTrash: true, written: false)).map(\.uid))
        var made = 0, strokes: [String: Int] = [:]
        func note(done: Bool, problem: String? = nil) {
            var row: [String: Any] = ["done": done, "days": have.count, "made": made, "pieces": pieces, "today": today, "full": full,
                                      "seconds": (Date().timeIntervalSince(began) * 10).rounded() / 10]
            if let problem { row["problem"] = problem }
            row.merge(strokes) { $1 }
            if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) { try? data.write(to: marker, options: .atomic) }
        }
        note(done: false)
        // An ordinary day's strokes, made once: every such day holds the same writing under ids of its own.
        let ordinary = journalSeedStrokes(pieces * 2).map { WritingElement.make($0, kind: "stroke", id: "") }
        // A context of its own for each batch, let go once saved: the window's context would keep every row.
        let container = model.actions.context.container
        var batch = ModelContext(container), waiting = 0
        do {
            if JournalSeed.replaces(folder: Store.folder, isScratch: Store.isScratch) {
                for (day, strokes) in [(today, JournalSeed.todayStrokes), (full, JournalSeed.fullStrokes)] {
                    guard let uid = JournalDays.uid(day), have.contains(uid), try JournalSeed.clears(uid, unless: strokes, in: batch) else { continue }
                    try batch.save()
                    have.remove(uid)
                }
            }
        } catch { note(done: false, problem: "\(error)"); print("journal-seed: \(error)"); return }
        for back in 0..<days {
            let day = Day.adding(-back, to: today)
            guard let uid = JournalDays.uid(day), !have.contains(uid) else { continue }
            let heavy = day == today ? JournalSeed.todayStrokes : day == full ? JournalSeed.fullStrokes : 0
            let bodies = heavy > 0 ? journalSeedStrokes(heavy).map { WritingElement.make($0, kind: "stroke", id: "") } : ordinary
            seedJournalDay(day, uid: uid, bodies: bodies, pieces: pieces, cited: back % 3 == 0, device: model.actions.device, into: batch)
            have.insert(uid); made += 1; waiting += 1
            guard waiting >= 20 || heavy > 0 else { continue }
            do { try batch.save() } catch { note(done: false, problem: "\(error)"); print("journal-seed: \(error)"); return }
            batch = ModelContext(container); waiting = 0
            note(done: false)
            // The window gets a turn between batches.
            try? await Task.sleep(for: .milliseconds(5))
        }
        do { try batch.save() } catch { note(done: false, problem: "\(error)"); print("journal-seed: \(error)"); return }
        do {
            for (name, day) in [("todayStrokes", today), ("fullStrokes", full)] {
                strokes[name] = try JournalDays.uid(day).map { try JournalSeed.strokes($0, in: ModelContext(container)) } ?? 0
            }
        } catch { note(done: false, problem: "\(error)"); print("journal-seed: \(error)"); return }
        model.changed()
        model.journalChanged()
        note(done: true)
        print("journal-seed: \(made) days made, \(have.count) in the study, \(pieces) pieces a day, in \(Int(Date().timeIntervalSince(began))) s")
    }

    /// `count` strokes laid out as lines of writing on a page 1900 wide: 25 to a line, a line every 28 units
    /// from 100 down (5,000 end at 5,686, on a page 6,000 tall). Each is 22 points, a short zigzag about 57
    /// units across, its numbers to a tenth of a unit and a hundredth of pressure, as the format keeps them.
    private static func journalSeedStrokes(_ count: Int) -> [DrawingData.Stroke] {
        (0..<count).map { n in
            let x = 60 + (n % 25) * 70, y = 100 + (n / 25) * 28
            let points: [[Double]] = (0..<22).map { i in
                [Double(x * 10 + i * 27) / 10, Double(y * 10 + ((i + n) % 5) * 35) / 10, Double(40 + ((i + n) % 6) * 5) / 100]
            }
            return DrawingData.Stroke(tool: "pen", color: "ink", size: 2.2, points: points)
        }
    }

    /// One journal day as the box's saves leave it, inserted and not saved: its record, begun that morning;
    /// its leaf, on no chapter; the printed section as the one piece `beginJournalDay` keeps (written out
    /// here: that asks the store for the piece by its uid, a walk of every row for each day); then the
    /// strokes in `pieces` saves four minutes apart, each stroke under an id of its own; and on a day that
    /// cites, one passage.
    private static func seedJournalDay(_ day: String, uid: String, bodies: [WritingElement], pieces: Int, cited: Bool, device: String,
                                       into context: ModelContext) {
        let morning = (Day.date(day) ?? .now).addingTimeInterval(8 * 3600)
        let record = SermonSession(uid: uid)
        record.createdAt = morning; record.updatedAt = morning; record.startedAt = morning
        context.insert(record)
        let anchor = Anchor(book: "", chapter: 0, start: 0, end: 0, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        let leaf = WritingLeaf(uid: SermonScroll.leafUID(uid), anchor: anchor, title: JournalDays.title(day), at: morning, device: device)
        leaf.kind = "sermon"; leaf.sessionUID = uid
        context.insert(leaf)
        let page = JournalDays.firstPage(day), sectionUID = JournalDays.sectionPiece(day)
        let section = WritingPiece(uid: sectionUID, placeKind: "leaf", placeUID: leaf.uid, anchor: anchor, space: "drawing-1000",
                                   elements: JournalDays.headingElements(day), sourceRecordUID: sectionUID, createdAt: morning, device: device)
        section.sessionUID = uid; section.pageUID = page
        section.pageGeometryJSON = WritingLeaves.Geometry(JournalDays.startPage()).json
        context.insert(section)
        let saves = max(1, min(pieces, bodies.count))
        for save in 0..<saves {
            let from = save * bodies.count / saves, to = (save + 1) * bodies.count / saves
            let elements = bodies[from..<to].map { WritingElement(id: UUID().uuidString.lowercased(), kind: $0.kind, body: $0.body) }
            let piece = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: anchor, space: "drawing-1000", elements: elements,
                                     createdAt: morning.addingTimeInterval(60 + Double(save) * 240), device: device)
            piece.sessionUID = uid; piece.pageUID = page
            context.insert(piece)
        }
        guard cited else { return }
        let passage = SermonPassage(sermonUID: uid, passage: PassageRef(book: "Psalms", chapter: 27, verse: 13, endChapter: nil, endVerse: 14), position: 1)
        passage.createdAt = morning; passage.updatedAt = morning; passage.citedAt = morning
        context.insert(passage)
    }
}

@MainActor
extension DebugScene {
    static let cloudKitModelFile = "cloudkit-model.json"

    /// Whether CloudKit's container takes the study's model (lane journal-speed: the pieces' indexes), for a scratch
    /// simulator with no iCloud account: an EMPTY store in a temporary folder, opened with the study's CloudKit
    /// container and deleted after. The model is checked as the store loads, before any account is used; with no
    /// account and no rows, nothing is sent or fetched. It refuses outside a simulator (this Mac is in his iCloud, the
    /// same Development container), with an iCloud account signed in, and outside a scratch study. Writes `cloudkit-model.json` beside the
    /// scratch study: `ran`, `opened`, `cloudKit` (the container it opened with), `error`.
    static func cloudKitModelCheck() {
        guard Store.isScratch else { print("cloudkit-model: only in a scratch study (WOL_STORE_DIR)"); return }
        var row: [String: Any] = ["ran": false]
        #if targetEnvironment(simulator)
        let simulator = true
        #else
        let simulator = false
        #endif
        // Never on a Mac or a device: both may be signed in to his iCloud. A simulator made for the run has no Apple
        // ID; `ubiquityIdentityToken` is a second check, though it sees iCloud Drive, not CloudKit's account (and
        // `CKContainer.accountStatus` would trap in a build signed without the iCloud entitlement).
        if !simulator {
            row["why"] = "only in a simulator"
        } else if FileManager.default.ubiquityIdentityToken != nil {
            row["why"] = "an iCloud account is signed in"
        } else {
            let folder = FileManager.default.temporaryDirectory.appending(path: "cloudkit-model-\(UUID().uuidString)", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            row["ran"] = true
            do {
                let config = ModelConfiguration(url: folder.appending(path: "Empty.store"), cloudKitDatabase: .private(Store.containerID))
                let container = try ModelContainer(for: Schema(StudySchema.models), configurations: config)
                row["opened"] = true
                row["cloudKit"] = container.configurations.first?.cloudKitContainerIdentifier ?? NSNull()
            } catch {
                row["opened"] = false
                row["error"] = String(describing: error)
            }
        }
        let file = Store.folder.appending(path: cloudKitModelFile)
        if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) { try? data.write(to: file, options: .atomic) }
        print("cloudkit-model:", row)
    }
}
#endif
