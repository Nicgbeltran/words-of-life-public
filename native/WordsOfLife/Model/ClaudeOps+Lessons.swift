import Foundation

// Claude's ops on group lessons (lane w1-lesson; docs/claude-ops.md › Group lessons). Every change
// goes through StudyActions (Lessons.swift), words are new versions (never overwritten), and nothing
// is deleted for good: a lesson goes to Trash, a question is removed, both restorable.
//
//   {"op": "lesson", "action": "make", "passage": "John 3:1-8", "title": "…", "point": "…", "as": "l"}
//   {"op": "lesson", "action": "seed", "sermon": "<sermon id or title>", "as": "l"}
//   {"op": "lesson", "action": "edit", "lesson": "<id>", "point": "…", "base": "<head id or null>"}
//   {"op": "lesson", "action": "edit", "lesson": "<id>", "passage": "John 3:1-15"}
//   {"op": "lesson", "action": "print", "lesson": "<id>", "printMainPoint": true, "printPassage": false}
//   {"op": "lesson", "action": "trash" | "restore", "lesson": "<id>"}
//   {"op": "lessonQuestion", "lesson": "@l", "kind": "observation", "text": "…", "verse": "3",
//    "tell": false, "leader": "…", "as": "q"}
//   {"op": "lessonQuestion", "action": "edit", "question": "<id>", "text": "…", "base": "<head id>"}
//   {"op": "lessonQuestion", "action": "move", "question": "<id>", "direction": "up" | "down"}
//   {"op": "lessonQuestion", "action": "kind" | "verse" | "tell", "question": "<id>", …}
//   {"op": "lessonQuestion", "action": "remove" | "restore", "question": "<id>"}
extension ClaudeOps {
    static let lessonOpNames: Set<String> = ["lesson", "lessonQuestion"]

    /// "as" names given to lessons and questions earlier in this file, kept in the plan's `studies`.
    private static func aliasKey(_ kind: String, _ name: String) -> String { "lesson-as/\(kind)/\(name)|" }

    private func aliased(_ kind: String, _ name: String, _ plan: Plan) -> String? {
        let prefix = Self.aliasKey(kind, name)
        return plan.studies.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    private func lessonText(_ op: [String: Any], _ key: String, field: LessonField) throws -> String? {
        guard let value = op[key], !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw Problem.message("“\(key)” must be text") }
        return try StudyActions.checkedLessonText(text, field: field)
    }

    private func lessonRequired(_ op: [String: Any], _ key: String, _ what: String) throws -> String {
        guard let value = op[key], !(value is NSNull), case let text = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw Problem.message("Give \(what) (“\(key)”)")
        }
        return text
    }

    private func lessonFlag(_ op: [String: Any], _ key: String) throws -> Bool? {
        guard let value = op[key], !(value is NSNull) else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw Problem.message("“\(key)” is true or false") }
        return number.boolValue
    }

    /// The base a words edit was read from: a head's id, or null/absent when there were no words yet.
    private func lessonBase(_ op: [String: Any]) throws -> String? {
        guard let value = op["base"], !(value is NSNull) else { return nil }
        guard let text = value as? String, !text.isEmpty else { throw Problem.message("“base” is a version's id, or null") }
        return text
    }

    /// Refuses a words edit whose base isn't the current head (or that gives none when there are words).
    private func checkLessonBase(_ owner: String, _ field: LessonField, _ base: String?) throws {
        let heads = actions.lessonHeads(owner, field)
        guard heads.isEmpty ? base == nil || actions.lessonWritings(owner, field).contains(where: { $0.uid == base }) : heads.contains(where: { $0.uid == base }) else {
            throw Problem.message(field.onLesson ? "The lesson changed; read its latest version before saving (give its head as “base”)"
                                                 : "The question changed; read its latest version before saving (give its head as “base”)")
        }
    }

    func checkLessonOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let madeBy = Lessons.madeBy(model: modelName)
        func did(_ detail: String, _ made: [String: String] = [:]) -> Outcome { Outcome(index: index, op: name, status: "did", detail: detail, made: made) }
        func step(_ detail: String, _ run: @escaping () throws -> Outcome) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: run)
        }
        func skip(_ detail: String) -> Step { Step(outcome: Outcome(index: index, op: name, status: "skip", detail: detail), run: nil) }
        func alias() throws -> String? {
            guard let value = op["as"], !(value is NSNull) else { return nil }
            guard let text = value as? String, !text.isEmpty, !text.hasPrefix("@") else { throw Problem.message("“as” is a name without @") }
            return text
        }
        /// A lesson by id or "@name" given earlier in this file: (uid, made in this file).
        func lessonRef(_ key: String = "lesson") throws -> (uid: String, planned: Bool) {
            guard let ref = op[key] as? String, !ref.isEmpty else { throw Problem.message("Give the group lesson (“\(key)”)") }
            if ref.hasPrefix("@") {
                guard let uid = aliased("lesson", String(ref.dropFirst()), plan) else { throw Problem.message("“\(ref)” isn't a group lesson made earlier in this file") }
                return (uid, true)
            }
            guard let found = actions.lesson(ref) else { throw Problem.message("No group lesson “\(ref)”") }
            return (found.uid, false)
        }
        func lessonLive(_ uid: String, planned: Bool) -> Bool {
            if plan.studies.contains("lesson-trashed/" + uid) { return false }
            if planned || plan.studies.contains("lesson-live/" + uid) { return true }
            return actions.lesson(uid)?.deletedAt == nil
        }
        func passageOf(_ uid: String, planned: Bool) -> LessonPassage? {
            if planned, let p = plan.studies.first(where: { $0.hasPrefix("lesson-passage/\(uid)|") }) {
                return try? JSONDecoder().decode(LessonPassage.self, from: Data(p.dropFirst("lesson-passage/\(uid)|".count).utf8))
            }
            return actions.lesson(uid)?.passage
        }
        func remember(_ passage: LessonPassage, for uid: String) {
            plan.studies = plan.studies.filter { !$0.hasPrefix("lesson-passage/\(uid)|") }
            if let data = try? JSONEncoder().encode(passage), let text = String(data: data, encoding: .utf8) { plan.studies.insert("lesson-passage/\(uid)|" + text) }
        }
        func lessonPassage(_ text: String) throws -> LessonPassage {
            let ref = try passage(text)
            var p = LessonPassage(ref)
            if p.isWholeChapter, let ch = model.library.chapter(p.book, p.chapter) { p.end = ch.verses.map(\.number).max() ?? 0 }
            return try p.checked(model.library)
        }
        /// "3" (a verse of the passage's first chapter), or "3:16".
        func verse(_ text: String, in passage: LessonPassage) throws -> (chapter: Int, verse: Int) {
            let parts = text.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            let found: (Int, Int)?
            switch parts.count {
            case 1: found = parts[0].map { (passage.chapter, $0) }
            case 2: found = parts[0].flatMap { c in parts[1].map { (c, $0) } }
            default: found = nil
            }
            guard let found, passage.contains(chapter: found.0, verse: found.1) else { throw Problem.message("“verse”: a verse in \(passage.label), as \"3\" or \"3:16\"") }
            return found
        }

        if name == "lesson" {
            let allowed: Set<String> = ["op", "action", "lesson", "as", "passage", "title", "point", "base", "sermon", "printMainPoint", "printPassage"]
            guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in the lesson op (\(Set(op.keys).subtracting(allowed).sorted().joined(separator: ", ")))") }
            let action = (op["action"] as? String) ?? "make"
            switch action {
            case "make", "seed":
                let uid = UUID().uuidString.lowercased()
                let name = try alias()
                if let name {
                    guard aliased("lesson", name, plan) == nil else { throw Problem.message("“as”: “\(name)” names another group lesson in this file") }
                    plan.studies.insert(Self.aliasKey("lesson", name) + uid)
                }
                plan.studies.insert("lesson-live/" + uid)
                if action == "seed" {
                    guard Set(op.keys).isSubset(of: ["op", "action", "as", "sermon"]) else { throw Problem.message("A seed takes only “sermon” and “as”") }
                    let ref = try lessonRequired(op, "sermon", "the sermon he heard")
                    try checkSermon(ref, plan: plan)
                    if let s = try? sermon(ref, plan: plan) {
                        let seed = try actions.lessonSeed(fromSermon: s, library: model.library)
                        remember(try seed.passage.checked(model.library), for: uid)
                    }
                    return step("Start a group lesson from the sermon \(ref)") {
                        let s = try sermon(ref, plan: plan)
                        let made = try actions.seedLesson(fromSermon: s, library: model.library, madeBy: madeBy, uid: uid)
                        let skipped = StudyActions.lessonSkippedLine(made.skippedHandwritten).map { " (\($0))" } ?? ""
                        return did("Started a group lesson on \(made.lesson.passage.label) from “\(s.displayTitle)”" + skipped, ["lesson": uid])
                    }
                }
                let p = try lessonPassage(try lessonRequired(op, "passage", "the lesson's passage"))
                let title = try lessonText(op, "title", field: .title) ?? "", point = try lessonText(op, "point", field: .point) ?? ""
                guard op["base"] == nil, op["sermon"] == nil, op["lesson"] == nil else { throw Problem.message("A new group lesson takes passage, title, point and as") }
                remember(p, for: uid)
                return step("Make a group lesson on \(p.label)") {
                    try actions.makeLesson(passage: p, title: title, point: point, madeBy: madeBy, library: model.library, uid: uid)
                    return did("Made a group lesson on \(p.label)", ["lesson": uid])
                }
            case "edit":
                let (uid, planned) = try lessonRef()
                guard lessonLive(uid, planned: planned) else { throw Problem.message("Restore the group lesson first") }
                let title = try lessonText(op, "title", field: .title), point = try lessonText(op, "point", field: .point)
                let newPassage = try (op["passage"] as? String).map(lessonPassage)
                guard [title, point].compactMap({ $0 }).count + (newPassage == nil ? 0 : 1) == 1 else {
                    throw Problem.message("An edit changes one thing: “title”, “point” or “passage”")
                }
                if let newPassage {
                    guard op["base"] == nil else { throw Problem.message("A passage change takes no base") }
                    if !planned, actions.lesson(uid)?.passage == newPassage { return skip("The lesson is on \(newPassage.label) already") }
                    remember(newPassage, for: uid)
                    return step("Move the group lesson to \(newPassage.label)") {
                        guard let l = actions.lesson(uid) else { throw Problem.message("No group lesson “\(uid)”") }
                        try actions.setLessonPassage(l, newPassage, library: model.library)
                        return did("Moved the group lesson to \(newPassage.label)", ["lesson": uid])
                    }
                }
                guard !planned else { throw Problem.message("Give a new lesson's title and point when making it") }
                let field: LessonField = title != nil ? .title : .point
                let base = try lessonBase(op)
                guard plan.aliases.insert("lesson-words/\(uid)/\(field.rawValue)").inserted else { throw Problem.message("Change each lesson's words once per ops file") }
                try checkLessonBase(uid, field, base)
                let text = title ?? point ?? ""
                if actions.lessonHeads(uid, field).count <= 1, actions.lessonText(uid, field) == text { return skip("The \(field == .title ? "title" : "main point") says that already") }
                return step(field == .title ? "Change the group lesson's title" : "Change the group lesson's main point") {
                    let row = try actions.writeLesson(uid, field, text: text, base: base, madeBy: madeBy, strictBase: true)
                    return did(field == .title ? "Changed the group lesson's title" : "Changed the group lesson's main point", ["lesson": uid, "version": row?.uid ?? ""])
                }
            case "print":
                let (uid, planned) = try lessonRef()
                guard lessonLive(uid, planned: planned) else { throw Problem.message("Restore the group lesson first") }
                let mainPoint = try lessonFlag(op, "printMainPoint"), passage = try lessonFlag(op, "printPassage")
                guard mainPoint != nil || passage != nil else { throw Problem.message("Give “printMainPoint” or “printPassage”") }
                return step("Set what the group lesson's handout prints") {
                    guard let l = actions.lesson(uid) else { throw Problem.message("No group lesson “\(uid)”") }
                    try actions.setLessonPrinting(l, mainPoint: mainPoint, passage: passage)
                    return did("Set what the handout prints", ["lesson": uid])
                }
            case "trash", "restore":
                let (uid, planned) = try lessonRef()
                let live = lessonLive(uid, planned: planned)
                if live == (action == "restore") { return skip(action == "trash" ? "The group lesson is in Trash already" : "The group lesson isn't in Trash") }
                plan.studies.remove(action == "trash" ? "lesson-live/" + uid : "lesson-trashed/" + uid)
                plan.studies.insert(action == "trash" ? "lesson-trashed/" + uid : "lesson-live/" + uid)
                return step(action == "trash" ? "Put the group lesson in Trash" : "Restore the group lesson") {
                    guard let l = actions.lesson(uid) else { throw Problem.message("No group lesson “\(uid)”") }
                    try actions.trashLesson(l, restore: action == "restore")
                    return did(action == "trash" ? "Put the group lesson in Trash (restorable)" : "Restored the group lesson", ["lesson": uid])
                }
            default:
                throw Problem.message("A lesson's action is make, seed, edit, print, trash or restore (nothing is deleted for good)")
            }
        }

        // lessonQuestion
        let allowed: Set<String> = ["op", "action", "lesson", "question", "as", "kind", "text", "leader", "verse", "tell", "base", "direction"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in the lessonQuestion op (\(Set(op.keys).subtracting(allowed).sorted().joined(separator: ", ")))") }
        let action = (op["action"] as? String) ?? "add"
        func kind() throws -> LessonKind? {
            guard let raw = op["kind"], !(raw is NSNull) else { return nil }
            guard let value = raw as? String else { throw Problem.message("“kind” is text") }
            guard let k = LessonKind(rawValue: value.lowercased()) else { throw Problem.message("“kind”: observation, interpretation or application") }
            return k
        }
        if action == "add" {
            let (lessonUID, planned) = try lessonRef()
            guard lessonLive(lessonUID, planned: planned), let p = passageOf(lessonUID, planned: planned) else { throw Problem.message("Restore or name a live group lesson") }
            let k = try kind() ?? .observation
            let text = try lessonText(op, "text", field: .question) ?? "", leader = try lessonText(op, "leader", field: .leader) ?? ""
            let v = try (op["verse"].map { "\($0)" }).map { try verse($0, in: p) }
            let tell = try lessonFlag(op, "tell") ?? false
            guard op["base"] == nil, op["question"] == nil, op["direction"] == nil else { throw Problem.message("A new question takes lesson, kind, text, verse, tell, leader and as") }
            let uid = UUID().uuidString.lowercased()
            if let name = try alias() {
                guard aliased("question", name, plan) == nil else { throw Problem.message("“as”: “\(name)” names another question in this file") }
                plan.studies.insert(Self.aliasKey("question", name) + uid)
            }
            plan.studies.insert("question-of/\(uid)|\(lessonUID)")
            return step("Add an \(k.rawValue) question to the group lesson") {
                guard let l = actions.lesson(lessonUID) else { throw Problem.message("No group lesson “\(lessonUID)”") }
                try actions.addLessonQuestion(to: l, kind: k, text: text, verse: v, tell: tell, leader: leader, madeBy: madeBy, uid: uid)
                return did("Added an \(k.rawValue) question", ["question": uid, "lesson": lessonUID])
            }
        }
        guard let ref = op["question"] as? String, !ref.isEmpty else { throw Problem.message("Give the question (“question”)") }
        let questionUID: String, planned: Bool, lessonUID: String
        if ref.hasPrefix("@") {
            guard let uid = aliased("question", String(ref.dropFirst()), plan),
                  let owner = plan.studies.first(where: { $0.hasPrefix("question-of/\(uid)|") }) else { throw Problem.message("“\(ref)” isn't a question made earlier in this file") }
            questionUID = uid; planned = true; lessonUID = String(owner.dropFirst("question-of/\(uid)|".count))
        } else {
            guard let q = actions.lessonQuestion(ref) else { throw Problem.message("No group lesson question “\(ref)”") }
            questionUID = q.uid; planned = false; lessonUID = q.lessonUID
        }
        guard lessonLive(lessonUID, planned: plan.studies.contains("lesson-live/" + lessonUID)) else { throw Problem.message("Restore the group lesson first") }
        let removedNow = plan.studies.contains("question-removed/" + questionUID)
            || (!plan.studies.contains("question-live/" + questionUID) && !planned && actions.lessonQuestion(questionUID)?.removedAt != nil)
        if action != "restore", removedNow { throw Problem.message("Restore the question first") }
        func question() throws -> LessonQuestion {
            guard let q = actions.lessonQuestion(questionUID) else { throw Problem.message("No group lesson question “\(questionUID)”") }
            return q
        }
        switch action {
        case "edit":
            guard !planned else { throw Problem.message("Give a new question's words when adding it") }
            let text = try lessonText(op, "text", field: .question), leader = try lessonText(op, "leader", field: .leader)
            guard (text == nil) != (leader == nil) else { throw Problem.message("An edit changes one thing: “text” or “leader”") }
            let field: LessonField = text != nil ? .question : .leader
            let base = try lessonBase(op)
            guard plan.aliases.insert("lesson-words/\(questionUID)/\(field.rawValue)").inserted else { throw Problem.message("Change each question's words once per ops file") }
            try checkLessonBase(questionUID, field, base)
            let words = text ?? leader ?? ""
            if actions.lessonHeads(questionUID, field).count <= 1, actions.lessonText(questionUID, field) == words { return skip("It says that already") }
            return step(field == .question ? "Change the question's words" : "Change the question's leader's note") {
                let row = try actions.writeLesson(questionUID, field, text: words, base: base, madeBy: madeBy, strictBase: true)
                return did(field == .question ? "Changed the question's words" : "Changed the leader's note", ["question": questionUID, "version": row?.uid ?? ""])
            }
        case "move":
            guard let direction = op["direction"] as? String, ["up", "down"].contains(direction) else { throw Problem.message("“direction”: up or down") }
            return step("Move the question \(direction)") {
                try actions.moveLessonQuestion(try question(), by: direction == "up" ? -1 : 1)
                return did("Moved the question \(direction)", ["question": questionUID])
            }
        case "kind":
            guard let k = try kind() else { throw Problem.message("Give the new “kind”") }
            if !planned, actions.lessonQuestion(questionUID)?.lessonKind == k { return skip("It's an \(k.rawValue) question already") }
            return step("Make the question \(k.rawValue)") {
                try actions.setLessonQuestionKind(try question(), k)
                return did("Made it an \(k.rawValue) question", ["question": questionUID])
            }
        case "verse":
            guard let p = passageOf(lessonUID, planned: plan.studies.contains("lesson-live/" + lessonUID)) else { throw Problem.message("No group lesson “\(lessonUID)”") }
            let v: (chapter: Int, verse: Int)? = op["verse"] is NSNull || op["verse"] == nil ? nil : try verse("\(op["verse"]!)", in: p)
            return step(v.map { "Tie the question to \(p.verseLabel(chapter: $0.chapter, verse: $0.verse))" } ?? "Take the question's verse off") {
                try actions.setLessonQuestionVerse(try question(), chapter: v?.chapter, verse: v?.verse)
                return did(v.map { "Tied the question to \(p.verseLabel(chapter: $0.chapter, verse: $0.verse))" } ?? "Took the verse off", ["question": questionUID])
            }
        case "tell":
            guard let tell = try lessonFlag(op, "tell") else { throw Problem.message("Give “tell”: true (Tell them) or false (Let them find)") }
            return step(tell ? "Mark the question Tell them" : "Mark the question Let them find") {
                try actions.setLessonQuestionTell(try question(), tell)
                return did(tell ? "Marked it Tell them" : "Marked it Let them find", ["question": questionUID])
            }
        case "remove", "restore":
            if (action == "restore") != removedNow { return skip(action == "remove" ? "The question is removed already" : "The question isn't removed") }
            plan.studies.remove(action == "remove" ? "question-live/" + questionUID : "question-removed/" + questionUID)
            plan.studies.insert(action == "remove" ? "question-removed/" + questionUID : "question-live/" + questionUID)
            return step(action == "remove" ? "Remove the question (restorable)" : "Restore the question") {
                try actions.removeLessonQuestion(try question(), restore: action == "restore")
                return did(action == "remove" ? "Removed the question (Restore brings it back)" : "Restored the question", ["question": questionUID])
            }
        default:
            throw Problem.message("A lessonQuestion's action is add, edit, move, kind, verse, tell, remove or restore (nothing is deleted for good)")
        }
    }

    /// `open` with `"view": "lessons"` (Group lessons) or `"lesson": "<id>"` (one group lesson).
    /// Nil when the op opens something else.
    func openLessonStep(_ index: Int, _ op: [String: Any], _ plan: Plan) throws -> Step? {
        func did(_ detail: String, _ made: [String: String] = [:]) -> Outcome { Outcome(index: index, op: "open", status: "did", detail: detail, made: made) }
        if let ref = op["lesson"] as? String, !ref.isEmpty {
            let uid: String
            if ref.hasPrefix("@") {
                guard let found = aliased("lesson", String(ref.dropFirst()), plan) else { throw Problem.message("“\(ref)” isn't a group lesson made earlier in this file") }
                uid = found
            } else {
                guard let found = actions.lesson(ref) else { throw Problem.message("No group lesson “\(ref)”") }
                uid = found.uid
            }
            guard !plan.studies.contains("lesson-trashed/" + uid), plan.studies.contains("lesson-live/" + uid) || actions.lesson(uid)?.deletedAt == nil else {
                throw Problem.message("Restore the group lesson first")
            }
            return Step(outcome: Outcome(index: index, op: "open", status: "did", detail: "Open the group lesson")) {
                model.openLesson(uid)
                return did("Opened the group lesson", ["lesson": uid])
            }
        }
        if (op["view"] as? String) == "lessons" {
            return Step(outcome: Outcome(index: index, op: "open", status: "did", detail: "Open Group lessons")) {
                model.openLessons()
                return did("Opened Group lessons")
            }
        }
        return nil
    }
}
