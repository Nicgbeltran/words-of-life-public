import Foundation

/// A topic study's summary, headings and grouping for Claude (lane w1-doctrine, docs/claude-ops.md ›
/// Topic studies: summary and headings). Each goes through StudyActions as the page's buttons do;
/// none deletes anything for good: removing a heading keeps it and its grouping to restore.
///
/// - `studySummary {study, summary, expected?}`: writes the summary; over a summary already written,
///   `expected` must be what's saved, so his words are never written over unseen.
/// - `studyHeading {study, heading, rename?, expected?, move?: "up"|"down", remove?: true, restore?: true}`:
///   adds the heading when the study has none of that name; otherwise renames, moves, removes or
///   restores it.
/// - `studyGroup {study, heading: name | null, passages?: [...], notes?: [...]}`: puts items already in
///   the study under the heading (out of any other), or out of every heading with null.
/// A study made earlier in the same file (`study` op) is found by its title when its op runs.
extension ClaudeOps {
    static let topicStudyOpNames: Set<String> = ["studySummary", "studyHeading", "studyGroup"]

    func checkTopicStudyOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: [String: Set<String>] = [
            "studySummary": ["op", "study", "summary", "expected"],
            "studyHeading": ["op", "study", "heading", "rename", "expected", "move", "remove", "restore"],
            "studyGroup": ["op", "study", "heading", "passages", "notes"],
        ]
        if let extra = Set(op.keys).subtracting(allowed[name] ?? []).sorted().first {
            throw Problem.message("\(name) has no field “\(extra)”")
        }
        func text(_ key: String) -> String? {
            guard let value = op[key], !(value is NSNull) else { return nil }
            let t = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        func flag(_ key: String) throws -> Bool {
            guard let value = op[key] else { return false }
            guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw Problem.message("“\(key)” is true or false") }
            return n.boolValue
        }
        func fold(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        guard let studyRef = text("study") else { throw Problem.message("Give the study (“study”): its ID or title") }
        func findStudy() -> TopicStudy? {
            actions.topicStudies().first { $0.deletedAt == nil && ($0.uid == studyRef || fold($0.title) == fold(studyRef)) }
        }
        let existing = findStudy()
        let planned = existing == nil && plan.studies.contains(fold(studyRef))
        guard existing != nil || planned else { throw Problem.message("No topic study “\(studyRef)”") }
        func study() throws -> TopicStudy {
            guard let s = findStudy() else { throw Problem.message("No topic study “\(studyRef)”") }
            return s
        }
        let studyKey = "topicStudy:" + (existing?.uid ?? fold(studyRef))
        func did(_ detail: String, _ made: [String: String] = [:]) -> Outcome { Outcome(index: index, op: name, status: "did", detail: detail, made: made) }
        func step(_ detail: String, _ run: @escaping () throws -> Outcome) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: run)
        }
        func skip(_ detail: String) -> Step { Step(outcome: Outcome(index: index, op: name, status: "skip", detail: detail), run: nil) }
        func headings(_ s: TopicStudy) -> [TopicStudyHeading] { actions.studyHeadings(s.uid) }
        func heading(_ s: TopicStudy, _ title: String, removed: Bool = false) -> TopicStudyHeading? {
            headings(s).first { ($0.removedAt != nil) == removed && fold($0.title) == fold(title) }
        }
        /// Headings an earlier op in this file adds or renames to (by study and name).
        func plannedHeading(_ title: String) -> Bool { plan.made[studyKey + "|heading|" + fold(title)] != nil }

        switch name {
        case "studySummary":
            guard let raw = op["summary"] as? String else { throw Problem.message("Give the summary (“summary”), \"\" to clear it") }
            let summary = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard summary.count <= 20000 else { throw Problem.message("The summary is too long") }
            let expected = op["expected"].flatMap { $0 is NSNull ? nil : $0 as? String }
            if let s = existing {
                if s.summary == summary { return skip("“\(s.title)” has that summary already") }
                if !s.summary.isEmpty, expected?.trimmingCharacters(in: .whitespacesAndNewlines) != s.summary {
                    throw Problem.message("“\(s.title)” has a summary already: give its words as “expected” to write over them")
                }
            }
            return step("Write the summary of “\(existing?.title ?? studyRef)”") {
                let s = try study()
                try actions.updateStudy(s, expectedSummary: expected?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", summary: summary,
                                        library: model.library)
                return did("Wrote the summary of “\(s.title)”", ["study": s.uid])
            }

        case "studyHeading":
            guard let title = text("heading") else { throw Problem.message("Give the heading (“heading”): its name") }
            let rename = text("rename"), expected = text("expected"), move = text("move")
            let remove = try flag("remove"), restore = try flag("restore")
            if let move, move != "up", move != "down" { throw Problem.message("“move” is up or down") }
            guard [rename != nil, move != nil, remove, restore].filter({ $0 }).count <= 1 else {
                throw Problem.message("One change to a heading at a time: rename, move, remove or restore")
            }
            if let rename { guard (1...120).contains(rename.count) else { throw Problem.message("Give the heading a name of up to 120 characters") } }
            let live = existing.flatMap { heading($0, title) }
            if restore {
                if let s = existing, heading(s, title) != nil, heading(s, title, removed: true) == nil {
                    return skip("“\(title)” is not removed")
                }
                guard let s = existing, heading(s, title, removed: true) != nil else { throw Problem.message("No removed heading “\(title)” in “\(studyRef)”") }
                plan.made[studyKey + "|heading|" + fold(title)] = "1"
                return step("Restore the heading “\(title)” in “\(s.title)”") {
                    let s = try study()
                    guard let h = heading(s, title, removed: true) else { throw Problem.message("No removed heading “\(title)”") }
                    try actions.removeHeading(h, restore: true)
                    return did("Restored the heading “\(h.title)” in “\(s.title)”, with its items", ["heading": h.uid, "study": s.uid])
                }
            }
            guard live != nil || plannedHeading(title) || (rename == nil && move == nil && !remove) else {
                throw Problem.message("No heading “\(title)” in “\(existing?.title ?? studyRef)”")
            }
            func liveHeading() throws -> (TopicStudy, TopicStudyHeading) {
                let s = try study()
                guard let h = heading(s, title) else { throw Problem.message("No heading “\(title)” in “\(s.title)”") }
                return (s, h)
            }
            if remove {
                plan.made.removeValue(forKey: studyKey + "|heading|" + fold(title))
                return step("Remove the heading “\(title)” (kept, with its items, to restore)") {
                    let (s, h) = try liveHeading()
                    try actions.removeHeading(h)
                    return did("Removed the heading “\(h.title)” from “\(s.title)”; its items stay in the study, and Removed headings keeps it to restore",
                               ["heading": h.uid, "study": s.uid])
                }
            }
            if let rename {
                if let expected, let live, live.title != expected { throw Problem.message("The heading is “\(live.title)” now, not “\(expected)”") }
                plan.made.removeValue(forKey: studyKey + "|heading|" + fold(title))
                plan.made[studyKey + "|heading|" + fold(rename)] = "1"
                return step("Rename the heading “\(title)” to “\(rename)”") {
                    let (s, h) = try liveHeading()
                    try actions.renameHeading(h, title: rename, expectedTitle: expected)
                    return did("Renamed the heading “\(title)” to “\(h.title)” in “\(s.title)”", ["heading": h.uid, "study": s.uid])
                }
            }
            if let move {
                return step("Move the heading “\(title)” \(move)") {
                    let (s, h) = try liveHeading()
                    try actions.moveHeading(h, by: move == "up" ? -1 : 1)
                    return did("Moved the heading “\(h.title)” \(move) in “\(s.title)”", ["heading": h.uid, "study": s.uid])
                }
            }
            if live != nil || plannedHeading(title) { return skip("“\(existing?.title ?? studyRef)” has a heading “\(title)” already") }
            guard (1...120).contains(title.count) else { throw Problem.message("Give the heading a name of up to 120 characters") }
            plan.made[studyKey + "|heading|" + fold(title)] = "1"
            return step("Add the heading “\(title)” to “\(existing?.title ?? studyRef)”") {
                let s = try study()
                let h = try actions.addHeading(to: s, title: title)
                return did("Added the heading “\(h.title)” to “\(s.title)”", ["heading": h.uid, "study": s.uid])
            }

        case "studyGroup":
            guard op.keys.contains("heading") else { throw Problem.message("Give the heading (“heading”): its name, or null for no heading") }
            let target = text("heading")
            if let target, existing.flatMap({ heading($0, target) }) == nil, !plannedHeading(target) {
                throw Problem.message("No heading “\(target)” in “\(existing?.title ?? studyRef)”: add it with studyHeading first")
            }
            func list(_ key: String) throws -> [String] {
                guard let value = op[key] else { return [] }
                guard let items = value as? [Any] else { throw Problem.message("“\(key)” is a list") }
                return items.map { "\($0)".trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
            let passageKeys = try list("passages").map { raw -> String in
                let p = try verses(raw)
                return StudyItem(kind: "passage", locator: ["book": p.chapter.book, "chapter": p.chapter.chapter, "start": p.start, "end": p.end],
                                 snapshot: [:], addedAt: "").key
            }
            let noteRefs = try list("notes")
            guard !passageKeys.isEmpty || !noteRefs.isEmpty else { throw Problem.message("Name the items to group (“passages” and/or “notes”)") }
            for ref in noteRefs where !ref.hasPrefix("@") { _ = try note(ref, plan: plan) }
            func keys() throws -> [String] { try passageKeys + noteRefs.map { "note:" + (try note($0, plan: plan)).uid } }
            // The items must be in the study when this op runs (an earlier `study` op in the file may add
            // them), so membership is checked then: `group` refuses an item the study doesn't hold.
            let what = target.map { "under “\($0)”" } ?? "out of its headings"
            let count = passageKeys.count + noteRefs.count
            return step("Put \(count) \(count == 1 ? "item" : "items") of “\(existing?.title ?? studyRef)” \(what)") {
                let s = try study()
                let h = try target.map { t -> TopicStudyHeading in
                    guard let h = heading(s, t) else { throw Problem.message("No heading “\(t)” in “\(s.title)”") }
                    return h
                }
                let moved = try actions.group(s, keys: try keys(), under: h)
                return did("Put \(count) \(count == 1 ? "item" : "items") of “\(s.title)” \(what)" + (moved < count ? " (\(count - moved) already there)" : ""),
                           ["study": s.uid] + (h.map { ["heading": $0.uid] } ?? [:]))
            }

        default:
            throw Problem.message("Unknown op \(name)")
        }
    }
}

private func + (a: [String: String], b: [String: String]) -> [String: String] { a.merging(b) { _, new in new } }
