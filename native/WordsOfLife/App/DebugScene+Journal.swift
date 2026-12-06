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
/// today), and the full page's day stays the one first made.
///
/// When it ends it writes `journal-seed.json` in the store's folder: `done`, the journal's days in the store
/// (`days`), `today` (the 2,000-stroke day) and `full` (the 5,000-stroke day) as "yyyy-MM-dd", `pieces` (a
/// day), `seconds`, and `problem` when it stopped. The test waits for that file; nothing else says it ended.
@MainActor
extension DebugScene {
    static let journalSeedFile = "journal-seed.json"
    static let journalSeedToday = 2_000, journalSeedFull = 5_000

    static func journalStep(_ step: String, _ model: AppModel) async -> Bool {
        // For a look by hand (a window's picture, the simulator): the Journal page, or a day's page in the box
        // ("journal-day" today's, "journal-day=2026-12-01" that day's).
        if step == "journal" { model.openPlace(.journal); return true }
        if step == "journal-day" || step.hasPrefix("journal-day=") {
            guard Store.isScratch else { print("journal-day: only in a scratch study (WOL_STORE_DIR)"); return true }
            model.openJournalDay(step.hasPrefix("journal-day=") ? String(step.dropFirst("journal-day=".count)) : nil)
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

    private static func seedJournal(_ model: AppModel, days: Int, pieces: Int) async {
        let began = Date()
        let marker = Store.folder.appending(path: journalSeedFile)
        let today = JournalDays.today()
        let kept = (try? Data(contentsOf: marker)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        // The full page's day: the one an earlier seed made, else yesterday.
        let full = (kept["full"] as? String).flatMap { SermonRecord.day($0) } ?? Day.adding(-1, to: today)
        // The days here already, in Trash or not, written or only opened: none is made twice.
        var have = Set((model.actions.journalDays(inTrash: false, written: false) + model.actions.journalDays(inTrash: true, written: false)).map(\.uid))
        var made = 0
        func note(done: Bool, problem: String? = nil) {
            var row: [String: Any] = ["done": done, "days": have.count, "made": made, "pieces": pieces, "today": today, "full": full,
                                      "seconds": (Date().timeIntervalSince(began) * 10).rounded() / 10]
            if let problem { row["problem"] = problem }
            if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) { try? data.write(to: marker, options: .atomic) }
        }
        note(done: false)
        // An ordinary day's strokes, made once: every such day holds the same writing under ids of its own.
        let ordinary = journalSeedStrokes(pieces * 2).map { WritingElement.make($0, kind: "stroke", id: "") }
        // A context of its own for each batch, let go once saved: the window's context would keep every row.
        let container = model.actions.context.container
        var batch = ModelContext(container), waiting = 0
        for back in 0..<days {
            let day = Day.adding(-back, to: today)
            guard let uid = JournalDays.uid(day), !have.contains(uid) else { continue }
            let heavy = day == today ? journalSeedToday : day == full ? journalSeedFull : 0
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
#endif
