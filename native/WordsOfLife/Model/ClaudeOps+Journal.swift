import Foundation

// Claude's ops on the journal (lane journal, JournalDays.swift; docs/claude-ops.md › Journal).
//
// A journal day is a sermon record whose uid is `journal-<day>`, and it is never a sermon to the ops:
// `sermon(_:plan:)` refuses one, so no sermon op can retitle or date a day, give it a main passage,
// put a note in it or start a lesson from it. These ops name a day instead: "today" (the journal's
// day now, `JournalDays.today()`, which turns at 3 a.m.) or a day such as "2026-12-02".
//
// - `open` with `journal`: the day's page in the drawing box, as tapping the day opens it.
// - `journalCite` / `journalUncite`: the day's cited passages, through the citing a sermon's uses
//   (`StudyActions.cite`, `remove`); citing makes the day's record when it isn't here
//   (`ensureJournalDay`), taking one off is a tombstone.
// - `trashJournalDay` / `restoreJournalDay`: the day to Trash and back, its page and passages kept.
// - `exportHandwriting` with `journal`: the day's pages as a file named "Journal <day>".
//
// Claude never writes on a day's page. A leaf's pieces carry no author, so words Claude put there
// would read as the author's own in his journal, and a page's first save is the box's (it prints the SWORD
// section and marks the day written). `addToPage`, `verseCards`, `convertHandwriting` and `leaf` refuse
// a journal day's page (ClaudeOps+Leaves.swift).
extension ClaudeOps {
    static let journalOpNames: Set<String> = ["journalCite", "journalUncite", "trashJournalDay", "restoreJournalDay"]

    /// What every sermon op answers when it is handed a journal day.
    static let journalNotSermon = "That is a journal day; use the journal ops (open with “journal”, journalCite, journalUncite, trashJournalDay, restoreJournalDay, exportHandwriting with “journal”)"

    /// Refuses a sermon reference that names a journal day by its ID ("journal-2026-12-02") or a start
    /// of one ("journal-2026"). A sermon whose title begins "Journal-…" can still be named: the
    /// resolver leaves journal days out of what it searches, so nothing else reaches one.
    func refuseJournalDay(_ ref: String) throws {
        let folded = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard JournalDays.isJournal(folded) else { return }
        let rest = folded.dropFirst(JournalDays.prefix.count)
        if rest.allSatisfy({ $0.isNumber || $0 == "-" }) { throw Problem.message(Self.journalNotSermon) }
    }

    /// The journal day an op names in `field`: "today" (the journal's day now, which turns at 3 a.m.),
    /// a day such as "2026-12-02", or the day's ID ("journal-2026-12-02"). `making`: the op would make
    /// the day's record, so a day after today's is refused, unless its record is here already (another
    /// device's clock may be ahead of this one).
    func journalDayNamed(_ op: [String: Any], _ field: String, making: Bool = false) throws -> (day: String, uid: String) {
        guard let raw = op[field] as? String, case let text = raw.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw Problem.message("Give the journal day (“\(field)”): today, or a day such as 2026-12-02")
        }
        let today = JournalDays.today()
        let day = text.lowercased() == "today" ? today : (JournalDays.day(of: text.lowercased()) ?? text)
        guard let uid = JournalDays.uid(day) else {
            throw Problem.message("“\(text)” isn't a day: give today, or a day such as 2026-12-02")
        }
        if making, day > today, actions.journalDay(day) == nil {
            throw Problem.message("\(JournalDays.title(day)) hasn't come yet (the journal's day is \(today))")
        }
        return (day, uid)
    }

    // MARK: The day as earlier ops in the file will leave it

    // Kept in the plan's string storage under "journal." keys, as the study workflows keep theirs.
    private func journalPlanned(_ plan: Plan, _ key: String) -> Bool? { plan.made["journal." + key].map { $0 == "true" } }
    private func journalPlan(_ plan: Plan, _ key: String, _ value: Bool) { plan.made["journal." + key] = value ? "true" : "false" }

    private func journalExists(_ record: SermonSession?, _ uid: String, _ plan: Plan) -> Bool {
        journalPlanned(plan, "made." + uid) ?? (record != nil)
    }

    private func journalTrashed(_ record: SermonSession?, _ uid: String, _ plan: Plan) -> Bool {
        journalPlanned(plan, "trashed." + uid) ?? (record?.deletedAt != nil)
    }

    /// The passages cited on the day, with what earlier ops in the file cite or take off.
    private func journalCited(_ record: SermonSession?, _ uid: String, _ plan: Plan) -> Set<String> {
        var labels = Set(record.map { actions.passages(of: $0).map(\.label) } ?? [])
        let prefix = "journal.cited." + uid + "|"
        for (key, value) in plan.made where key.hasPrefix(prefix) {
            let label = String(key.dropFirst(prefix.count))
            if value == "true" { labels.insert(label) } else { labels.remove(label) }
        }
        return labels
    }

    /// A day's page open in the drawing box is being written on: it isn't moved to Trash under the pen.
    private func journalNotOpen(_ uid: String, _ title: String) throws {
        guard model.drawing?.sermonUID != uid else {
            throw Problem.message("\(title) is open in the drawing box; finish there (Done) before moving it to Trash")
        }
    }

    private func journalTexts(_ op: [String: Any], _ key: String) -> [String] {
        if let list = op[key] as? [Any] {
            return list.map { "\($0)".trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        guard let text = (op[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return [] }
        return [text]
    }

    // MARK: journalCite, journalUncite, trashJournalDay, restoreJournalDay

    func checkJournalOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        func did(_ detail: String, _ made: [String: String]) -> Outcome { Outcome(index: index, op: name, status: "did", detail: detail, made: made) }
        func skipped(_ detail: String, _ made: [String: String]) -> Outcome { Outcome(index: index, op: name, status: "skip", detail: detail, made: made) }
        func step(_ detail: String, _ made: [String: String], _ run: @escaping () throws -> Outcome) -> Step {
            Step(outcome: did(detail, made), run: run)
        }
        func skip(_ detail: String, _ made: [String: String]) -> Step { Step(outcome: skipped(detail, made), run: nil) }

        if name == "trashJournalDay" || name == "restoreJournalDay" {
            guard Set(op.keys).isSubset(of: ["op", "day"]) else { throw Problem.message("\(name) takes only the day (“day”)") }
            let (day, uid) = try journalDayNamed(op, "day")
            let title = JournalDays.title(day), restore = name == "restoreJournalDay"
            let made = ["journal": uid, "day": day]
            let record = actions.journalDay(day)
            guard journalExists(record, uid, plan) else {
                throw Problem.message("\(title) has nothing kept here: there is no journal day to \(restore ? "restore" : "move to Trash")")
            }
            // Already so: a skip, as trashSermon and restoreSermon answer.
            if journalTrashed(record, uid, plan) != restore {
                return skip(restore ? "\(title) isn't in Trash" : "\(title) is in Trash already", made)
            }
            if !restore { try journalNotOpen(uid, title) }
            journalPlan(plan, "trashed." + uid, !restore)
            return step(restore ? "Take \(title) out of Trash" : "Move \(title) to Trash", made) {
                try actions.requireHistoryNow()
                guard let found = actions.journalDay(day) else { throw Problem.message("\(title) isn't here") }
                guard (found.deletedAt != nil) == restore else {
                    return skipped(restore ? "\(title) isn't in Trash" : "\(title) is in Trash already", made)
                }
                if !restore { try journalNotOpen(uid, title) }
                // A tombstone, as a sermon's: the day's page, its writing and its passages stay with it.
                try actions.trash(found, restore: restore)
                model.journalChanged()  // the Journal page's lists read again, as after his own Move to Trash
                return did(restore ? "Restored \(title)" : "Moved \(title) to Trash (its page and passages stay with it; restoreJournalDay brings it back)", made)
            }
        }

        guard Set(op.keys).isSubset(of: ["op", "day", "passage", "passages"]) else {
            throw Problem.message("\(name) takes the day (“day”) and the passage (“passage”, or “passages”: a list)")
        }
        let citing = name == "journalCite"
        let (day, uid) = try journalDayNamed(op, "day", making: citing)
        let title = JournalDays.title(day)
        let made = ["journal": uid, "day": day]
        var refs: [PassageRef] = []
        for text in journalTexts(op, "passages") + journalTexts(op, "passage") {
            let ref = try passage(text)
            _ = try chapter(ref.book, ref.chapter)
            if !refs.contains(where: { $0.formatted == ref.formatted }) { refs.append(ref) }
        }
        guard !refs.isEmpty else { throw Problem.message("Give the passage (“passage”, or “passages”: a list)") }
        let labels = refs.map(\.formatted).joined(separator: ", ")
        let record = actions.journalDay(day)
        guard !journalTrashed(record, uid, plan) else {
            throw Problem.message("\(title) is in Trash; restore it first (restoreJournalDay)")
        }
        let cited = journalCited(record, uid, plan)

        if citing {
            let new = refs.filter { !cited.contains($0.formatted) }
            // Cited already: nothing changes, not even the time it was cited.
            guard !new.isEmpty else { return skip("\(labels): cited on \(title) already", made) }
            guard cited.count + new.count <= SermonRecord.mostPassages else {
                throw Problem.message("A journal day holds up to \(SermonRecord.mostPassages) passages")
            }
            journalPlan(plan, "made." + uid, true)
            for ref in new { journalPlan(plan, "cited." + uid + "|" + ref.formatted, true) }
            return step("Cite \(labels) on \(title)", made) {
                try actions.requireHistoryNow()
                // The day's record, made if this is the first thing on the day: one small row, as opening it makes.
                let found = try actions.ensureJournalDay(day)
                guard found.deletedAt == nil else { throw Problem.message("\(title) is in Trash; restore it first (restoreJournalDay)") }
                let before = Set(actions.passages(of: found).map(\.label))
                var result = made, added: [String] = []
                for ref in refs where !before.contains(ref.formatted) {
                    result[ref.formatted] = try actions.cite(ref, in: found).uid
                    added.append(ref.formatted)
                }
                guard !added.isEmpty else { return skipped("\(labels): cited on \(title) already", made) }
                model.journalChanged()  // a first passage begins the day: it is listed now
                return did("Cited \(added.joined(separator: ", ")) on \(title)", result)
            }
        }

        guard journalExists(record, uid, plan), refs.contains(where: { cited.contains($0.formatted) }) else {
            return skip("\(labels): not cited on \(title)", made)
        }
        for ref in refs { journalPlan(plan, "cited." + uid + "|" + ref.formatted, false) }
        return step("Take \(labels) off \(title)'s passages", made) {
            try actions.requireHistoryNow()
            guard let found = actions.journalDay(day) else { return skipped("\(labels): not cited on \(title)", made) }
            let wanted = Set(refs.map(\.formatted))
            let live = actions.passages(of: found).filter { wanted.contains($0.label) }
            guard !live.isEmpty else { return skipped("\(labels): not cited on \(title)", made) }
            // Taken off the list, never deleted: citing it again brings the same row back.
            for row in live { try actions.remove(row) }
            model.journalChanged()
            return did("Took \(labels) off \(title)'s passages (citing it again brings it back)", made)
        }
    }

    // MARK: open with journal

    /// `open` with `journal`: the day's page in the drawing box. Nil when the op names no journal day.
    func openJournalStep(_ index: Int, _ op: [String: Any], _ plan: Plan) throws -> Step? {
        guard op.keys.contains("journal") else { return nil }
        guard Set(op.keys).isSubset(of: ["op", "journal"]) else { throw Problem.message("“open” with “journal” takes only the day") }
        let (day, uid) = try journalDayNamed(op, "journal", making: true)
        let title = JournalDays.title(day)
        guard !journalTrashed(actions.journalDay(day), uid, plan) else {
            throw Problem.message("\(title) is in Trash; restore it first (restoreJournalDay)")
        }
        // Opening a day makes its record (one small row); later ops in the file may cite on it.
        journalPlan(plan, "made." + uid, true)
        let made = ["journal": uid, "day": day]
        return Step(outcome: Outcome(index: index, op: "open", status: "did", detail: "Open \(title)", made: made), run: {
            try actions.requireHistoryNow()
            model.openJournalDay(day)
            // Opening makes the day's record; without one the box didn't open (a page recovered at
            // launch comes first, or the record couldn't be saved), and the op says so.
            guard actions.journalDay(day) != nil else { throw Problem.message(model.problem ?? "\(title) couldn't be opened just now") }
            return Outcome(index: index, op: "open", status: "did", detail: "Opened \(title)", made: made)
        })
    }

    // MARK: exportHandwriting with journal

    /// Checked before anything runs: the day is here (or an earlier op in the file makes it) and not in Trash.
    func checkJournalDayToExport(_ day: String, _ uid: String, _ plan: Plan) throws {
        let record = actions.journalDay(day), title = JournalDays.title(day)
        guard journalExists(record, uid, plan) else { throw Problem.message("\(title) has no handwriting on this Mac") }
        guard !journalTrashed(record, uid, plan) else { throw Problem.message("\(title) is in Trash; restore it first (restoreJournalDay)") }
    }

    /// A journal day's pages to export, under the day's name.
    func journalHandwriting(_ day: String) throws -> HandwritingExport.Source {
        let title = JournalDays.title(day)
        guard let record = actions.journalDay(day), record.deletedAt == nil, var source = model.handwritingSource(record) else {
            throw Problem.message("\(title) has no handwriting on this Mac")
        }
        source.title = title
        return source
    }
}
