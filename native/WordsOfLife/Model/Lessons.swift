import Foundation
import SwiftData

// Group lessons (lane w1-lesson, docs/lanes/w1-lesson.md; the newcomer audit's § 5.9): a lesson he
// writes for a group on one passage. One main point; questions in three kinds (observation,
// interpretation, application), each tied to a verse, with Let them find / Tell them and a leader's
// note; maybe seeded from a sermon he heard. Its handout is LessonHandout.swift.
//
// CloudKit's rules (decision 5): records refer to each other by uid, never relationships; every
// attribute has a default; typed words are encrypted. Words are immutable heads, as clipping
// comments are: each edit is a new LessonWriting whose parent is the head it was made from, so two
// devices' edits both stay readable after sync, and nothing is ever overwritten or deleted for good.
// A group lesson is never a Note: its questions are not Questions (QuestionFlag), never in
// Questions or Pray for, and never answered.

@Model final class Lesson {
    var uid: String = ""
    /// The passage: book, first chapter and verse, last chapter and verse (`endVerse` 0: to the end
    /// of `endChapter`).
    var book: String = ""
    var chapter: Int = 0
    var startVerse: Int = 1
    var endChapter: Int = 0
    var endVerse: Int = 0
    /// The sermon heard it was started from (read only; never changed by the lesson).
    var sermonUID: String?
    /// The handout's options, kept with the lesson so every device prints it the same.
    var printMainPoint: Bool = false
    var printPassage: Bool = false
    /// "" for the author, "claude:<model>" for one Claude made.
    var madeBy: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// In Trash; restorable.
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), passage: LessonPassage) {
        self.uid = uid
        self.passage = passage
    }

    var passage: LessonPassage {
        get { LessonPassage(book: book, chapter: chapter, start: startVerse, endChapter: max(endChapter, chapter), end: endVerse) }
        set { book = newValue.book; chapter = newValue.chapter; startVerse = newValue.start; endChapter = newValue.endChapter; endVerse = newValue.end }
    }
}

@Model final class LessonQuestion {
    var uid: String = ""
    var lessonUID: String = ""
    /// "observation", "interpretation" or "application" (LessonKind).
    var kind: String = LessonKind.observation.rawValue
    /// Its order within its kind: a move goes between its new neighbours, so it changes one record.
    var position: Double = 0
    /// The verse it is tied to (nil: none yet).
    var verseChapter: Int?
    var verse: Int?
    /// Tell them (true) or Let them find (false, the default).
    var tell: Bool = false
    /// The sermon note it came from, when seeded.
    var sourceNoteUID: String?
    var madeBy: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// Removed; Restore shows under its section.
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), lessonUID: String, kind: LessonKind, position: Double) {
        self.uid = uid
        self.lessonUID = lessonUID
        self.kind = kind.rawValue
        self.position = position
    }

    var lessonKind: LessonKind { LessonKind(rawValue: kind) ?? .observation }
}

/// One version of a lesson's or question's words. Never changed once made.
@Model final class LessonWriting {
    var uid: String = ""
    /// The lesson (fields "title", "point") or the question ("question", "leader") it belongs to.
    var ownerUID: String = ""
    var field: String = ""
    /// The head it was written from (nil: the first).
    var parentUID: String?
    /// Other heads it settles ("Two versions: keep this one"), space-separated uids: they stay in
    /// history and stop being heads.
    var alsoFromUIDs: String = ""
    @Attribute(.allowsCloudEncryption) var text: String = ""
    var madeBy: String = ""
    var device: String = ""
    var createdAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), ownerUID: String, field: LessonField, parentUID: String?, text: String,
         madeBy: String, device: String) {
        self.uid = uid; self.ownerUID = ownerUID; self.field = field.rawValue; self.parentUID = parentUID
        self.text = text; self.madeBy = madeBy; self.device = device
    }
}

enum LessonKind: String, CaseIterable, Codable, Sendable {
    case observation, interpretation, application
    var title: String {
        switch self {
        case .observation: "Observation"
        case .interpretation: "Interpretation"
        case .application: "Application"
        }
    }
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

enum LessonField: String, CaseIterable, Codable, Sendable {
    case title, point, question, leader
    var onLesson: Bool { self == .title || self == .point }
}

/// A lesson's passage. `end` 0 means through the end of `endChapter` (a whole chapter: start 1, end 0).
struct LessonPassage: Hashable, Codable, Sendable {
    var book: String
    var chapter: Int
    var start: Int = 1
    var endChapter: Int
    var end: Int = 0

    init(book: String, chapter: Int, start: Int = 1, endChapter: Int? = nil, end: Int = 0) {
        self.book = book; self.chapter = chapter; self.start = max(1, start)
        self.endChapter = max(endChapter ?? chapter, chapter); self.end = max(0, end)
    }

    init(_ ref: PassageRef) {
        let endChapter = ref.endChapter ?? ref.chapter
        let end: Int
        if ref.endChapter != nil { end = ref.endVerse ?? 0 }
        else if let v = ref.verse { end = ref.endVerse ?? v }
        else { end = 0 }
        self.init(book: ref.book, chapter: ref.chapter, start: ref.verse ?? 1, endChapter: endChapter, end: end)
    }

    var spansChapters: Bool { endChapter > chapter }
    var isWholeChapter: Bool { !spansChapters && start == 1 && end == 0 }

    /// "John 3:1–8", "John 3", "John 3:16–4:2".
    var label: String {
        if isWholeChapter { return "\(book) \(chapter)" }
        if spansChapters {
            return "\(book) \(chapter):\(start)–\(endChapter)" + (end > 0 ? ":\(end)" : "")
        }
        return "\(book) \(chapter):\(start)" + (end > start ? "–\(end)" : end == 0 ? "–end" : "")
    }

    var reference: PassageRef {
        if spansChapters { return PassageRef(book: book, chapter: chapter, verse: start, endChapter: endChapter, endVerse: end > 0 ? end : nil) }
        if isWholeChapter { return PassageRef(book: book, chapter: chapter) }
        return PassageRef(book: book, chapter: chapter, verse: start, endVerse: end > start ? end : nil)
    }

    func contains(chapter c: Int, verse v: Int) -> Bool {
        guard c >= chapter, c <= endChapter else { return false }
        if c == chapter, v < start { return false }
        if c == endChapter, end > 0, v > end { return false }
        return v >= 1
    }

    /// "v. 3", or "3:16" when the passage spans chapters.
    func verseLabel(chapter c: Int, verse v: Int) -> String { spansChapters ? "\(c):\(v)" : "v. \(v)" }

    /// The passage's verses in the library (missing ones left out), chapter by chapter.
    func verses(in library: Library) -> [LessonVerse] {
        var found: [LessonVerse] = []
        for c in chapter...endChapter {
            guard let ch = library.chapter(book, c) else { continue }
            for v in ch.verses where !v.missing && contains(chapter: c, verse: v.number) {
                found.append(LessonVerse(chapter: c, verse: v.number, text: v.text))
            }
        }
        return found
    }

    func checked(_ library: Library?) throws -> LessonPassage {
        guard !book.isEmpty, chapter >= 1, endChapter >= chapter, start >= 1, spansChapters || end == 0 || end >= start else {
            throw StudyActions.Problem.message("Choose a passage for the group lesson")
        }
        if let library, library.chapter(book, chapter) != nil {
            guard !verses(in: library).isEmpty else { throw StudyActions.Problem.message("That passage has no verses here") }
        }
        return self
    }
}

struct LessonVerse: Hashable, Sendable, Identifiable {
    var chapter: Int
    var verse: Int
    var text: String
    var id: String { "\(chapter):\(verse)" }
}

/// The question counts by kind, and whether to suggest more observation (about two for each
/// application question). A hint, never a block.
struct LessonBalance: Equatable, Sendable {
    var observation = 0
    var interpretation = 0
    var application = 0

    var line: String { "Observation \(observation) · Interpretation \(interpretation) · Application \(application)" }
    var wantsMoreObservation: Bool { observation < 2 * application }
    static let hint = "About two observation questions for each application one"
    var total: Int { observation + interpretation + application }
}

/// A question as the page and the handout read it: its record and its words' newest heads.
struct LessonQuestionState: Identifiable {
    var record: LessonQuestion
    var text: String
    var textHeads: [LessonWriting]
    var leader: String
    var leaderHeads: [LessonWriting]
    var id: String { record.uid }
    var kind: LessonKind { record.lessonKind }
    var byClaude: Bool { (textHeads.first?.madeBy ?? record.madeBy).hasPrefix("claude") }
}

enum Lessons {
    /// Every writing's newest copy per uid (two devices may hold one row twice after sync).
    static func unique(_ rows: [LessonWriting]) -> [LessonWriting] {
        Array(Dictionary(rows.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a }).values)
    }

    /// The heads: versions nothing was written from (or settled), newest first.
    static func heads(_ rows: [LessonWriting]) -> [LessonWriting] {
        let rows = unique(rows)
        let parents = Set(rows.compactMap(\.parentUID) + rows.flatMap { $0.alsoFromUIDs.split(separator: " ").map(String.init) })
        return rows.filter { !parents.contains($0.uid) }.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }

    /// The first words of a sermon point or note's body: its first line with words, without picture
    /// references or a list or heading mark.
    static func firstLine(_ body: String) -> String {
        for raw in body.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("![") { continue }
            while let first = line.first, "#-*>".contains(first) { line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
            if !line.isEmpty { return String(line.prefix(StudyActions.lessonTextLimit)) }
        }
        return ""
    }

    /// A gentle count of sentences for the main point's "one sentence" line.
    static func sentences(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        var count = 0
        trimmed.enumerateSubstrings(in: trimmed.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
        }
        return max(count, 1)
    }

    static func madeBy(model: String) -> String { "claude:" + model }

    /// The most a field holds (a title 200 characters, the rest 4,000): typing stops there, so a
    /// limit never makes a save fail (review P2).
    static func limit(_ field: LessonField) -> Int { field == .title ? StudyActions.titleLimit : StudyActions.lessonTextLimit }
    static func capped(_ text: String, _ field: LessonField) -> String {
        let limit = limit(field)
        return text.count > limit ? String(text.prefix(limit)) : text
    }

    /// Each question's number within its kind, as the handout numbers them (review nit: screen and
    /// paper match).
    static func kindNumbers(_ states: [LessonQuestionState]) -> [String: Int] {
        var counts: [LessonKind: Int] = [:], numbers: [String: Int] = [:]
        for s in states { counts[s.kind, default: 0] += 1; numbers[s.id] = counts[s.kind] }
        return numbers
    }

    /// The line over the verses: where a tapped verse goes.
    static func targetLine(_ target: LessonQuestionState?, numbers: [String: Int]) -> String {
        if let target, let n = numbers[target.id] { return "Tap a verse for \(target.kind.title.lowercased()) question \(n)" }
        return "Tap a verse to start an observation question"
    }
}

/// Words typed and not saved yet, each with what it belongs to (owner, field) and the head it was
/// typed from, so a delayed save lands where it was taken even after the page moved to another
/// lesson. Saved on a 1.5 s pause, on leaving the field, and whenever the page goes or changes
/// lesson (`flushAll`). Nothing is fetched per keystroke.
@MainActor @Observable final class LessonPendingSaves {
    struct Pending: Equatable, Codable {
        var ownerUID: String
        var field: LessonField
        var baseUID: String?
        var text: String
    }
    private(set) var pending: [String: Pending] = [:]
    private var timers: [String: Task<Void, Never>] = [:]
    /// What the last save of each field was written from, and the head it made: typing that goes on
    /// before the page shows the new head writes from that head, never beside it.
    private var savedFrom: [String: (from: String?, to: String)] = [:]
    var pause: Duration = .milliseconds(1500)
    /// Saves one value: false when it wasn't kept (the page reports a problem itself), else the head
    /// it made (nil when nothing changed).
    var save: (Pending) -> (ok: Bool, head: String?)
    /// Where words whose save was refused are kept (StudyDrafts' folder), so closing the page or
    /// quitting never drops them; read back when the field shows again (review P2). Nil: memory only.
    var recovery: URL?

    init(save: @escaping (Pending) -> (ok: Bool, head: String?) = { _ in (false, nil) }) {
        self.save = save
        Self.live.add(self)
    }

    /// Every page's pending words, so quitting or going to the background saves them
    /// (AppModel.flushAllUnsaved; review P1: the pause's Task never runs after a quit).
    private static let live = NSHashTable<LessonPendingSaves>.weakObjects()
    static func flushAllLive() { for saves in live.allObjects { saves.flushAll() } }

    func recoveryFile(_ key: String) -> URL? {
        recovery.map { $0.appending(path: "lesson-\(StudyDrafts.safe(key)).json") }
    }

    /// Words kept from a save that was refused earlier (this run or the last), now pending again.
    func recovered(_ owner: String, _ field: LessonField) -> String? {
        let key = Self.key(owner, field)
        if let p = pending[key] { return p.text }
        guard let url = recoveryFile(key), let p = StudyDrafts.read(Pending.self, url), p.ownerUID == owner, p.field == field else { return nil }
        pending[key] = p
        return p.text
    }

    static func key(_ owner: String, _ field: LessonField) -> String { owner + "|" + field.rawValue }

    func text(_ owner: String, _ field: LessonField) -> String? { pending[Self.key(owner, field)]?.text }

    func type(_ text: String, owner: String, field: LessonField, base: String?) {
        let key = Self.key(owner, field)
        // The base stays the head typing began from, however many keystrokes follow; after a save
        // the page hasn't shown yet, the head that save made.
        let after = savedFrom[key].flatMap { $0.from == base ? $0.to : nil }
        let base = pending[key]?.baseUID ?? after ?? base
        pending[key] = Pending(ownerUID: owner, field: field, baseUID: base, text: text)
        timers[key]?.cancel()
        let pause = self.pause
        timers[key] = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.flush(key)
        }
    }

    func flush(_ owner: String, _ field: LessonField) { flush(Self.key(owner, field)) }

    private func flush(_ key: String) {
        timers[key]?.cancel(); timers[key] = nil
        guard let value = pending.removeValue(forKey: key) else { return }
        let result = save(value)
        if !result.ok {
            let kept = pending[key] ?? value
            pending[key] = kept
            if let url = recoveryFile(key) { StudyDrafts.write(kept, url) }
            return
        }
        if let url = recoveryFile(key) { StudyDrafts.remove(url) }
        if let head = result.head { savedFrom[key] = (value.baseUID, head) }
    }

    func flushAll() { for key in Array(pending.keys) { flush(key) } }
}

extension StudyActions {
    nonisolated static let lessonTextLimit = 4000

    // MARK: Reading

    func lessons(includeRemoved: Bool = false) -> [Lesson] {
        StudyWorkflows.latest(fetch(Lesson.self), id: \.uid, updated: \.updatedAt)
            .filter { includeRemoved || $0.deletedAt == nil }
            .sorted { ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid) }
    }

    func lesson(_ uid: String) -> Lesson? {
        fetch(Lesson.self, #Predicate { $0.uid == uid }).max { $0.updatedAt < $1.updatedAt }
    }

    /// A lesson's questions in order (by kind, then place); removed ones with `removed`.
    func lessonQuestions(_ lessonUID: String, removed: Bool = false) -> [LessonQuestion] {
        StudyWorkflows.latest(fetch(LessonQuestion.self, #Predicate { $0.lessonUID == lessonUID }), id: \.uid, updated: \.updatedAt)
            .filter { ($0.removedAt != nil) == removed }
            .sorted { ($0.lessonKind.order, $0.position, $0.createdAt, $0.uid) < ($1.lessonKind.order, $1.position, $1.createdAt, $1.uid) }
    }

    func lessonQuestion(_ uid: String) -> LessonQuestion? {
        fetch(LessonQuestion.self, #Predicate { $0.uid == uid }).max { $0.updatedAt < $1.updatedAt }
    }

    func lessonWritings(_ ownerUID: String, _ field: LessonField) -> [LessonWriting] {
        let name = field.rawValue
        return Lessons.unique(fetch(LessonWriting.self, #Predicate { $0.ownerUID == ownerUID && $0.field == name }))
            .sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
    }

    func lessonHeads(_ ownerUID: String, _ field: LessonField) -> [LessonWriting] {
        let name = field.rawValue
        return Lessons.heads(fetch(LessonWriting.self, #Predicate { $0.ownerUID == ownerUID && $0.field == name }))
    }

    /// The newest head's words ("" with none).
    func lessonText(_ ownerUID: String, _ field: LessonField) -> String { lessonHeads(ownerUID, field).first?.text ?? "" }

    /// Every question with its words, read in one fetch of the lesson's writing.
    func lessonQuestionStates(_ lessonUID: String, removed: Bool = false) -> [LessonQuestionState] {
        let both = lessonQuestionStateLists(lessonUID)
        return removed ? both.removed : both.live
    }

    /// The live and the removed questions with their words: one fetch of the questions and one of
    /// only their writing (the page reads this in its body, redrawn after every save while he types;
    /// review: never the whole LessonWriting table).
    func lessonQuestionStateLists(_ lessonUID: String) -> (live: [LessonQuestionState], removed: [LessonQuestionState]) {
        let questions = StudyWorkflows.latest(fetch(LessonQuestion.self, #Predicate { $0.lessonUID == lessonUID }), id: \.uid, updated: \.updatedAt)
            .sorted { ($0.lessonKind.order, $0.position, $0.createdAt, $0.uid) < ($1.lessonKind.order, $1.position, $1.createdAt, $1.uid) }
        guard !questions.isEmpty else { return ([], []) }
        let owners = Array(Set(questions.map(\.uid)))
        let writing = Dictionary(grouping: fetch(LessonWriting.self, #Predicate { owners.contains($0.ownerUID) }), by: { $0.ownerUID + "|" + $0.field })
        let states = questions.map { q in
            let text = Lessons.heads(writing[q.uid + "|question"] ?? []), leader = Lessons.heads(writing[q.uid + "|leader"] ?? [])
            return LessonQuestionState(record: q, text: text.first?.text ?? "", textHeads: text, leader: leader.first?.text ?? "", leaderHeads: leader)
        }
        return (states.filter { $0.record.removedAt == nil }, states.filter { $0.record.removedAt != nil })
    }

    func lessonBalance(_ lessonUID: String) -> LessonBalance {
        var b = LessonBalance()
        for q in lessonQuestions(lessonUID) {
            switch q.lessonKind {
            case .observation: b.observation += 1
            case .interpretation: b.interpretation += 1
            case .application: b.application += 1
            }
        }
        return b
    }

    // MARK: Writing

    private func lessonCommit<T>(_ work: () throws -> T) throws -> T {
        try requireHistoryNow()

        if context.hasChanges { throw Problem.message("Save the pending study change first") }
        do { let value = try work(); try context.save(); return value }
        catch { context.rollback(); throw error }
    }

    private func liveLesson(_ uid: String) throws -> Lesson {
        guard let lesson = self.lesson(uid) else { throw Problem.message("That group lesson isn't here") }
        guard lesson.deletedAt == nil else { throw Problem.message("Restore the group lesson first") }
        return lesson
    }

    private func liveQuestion(_ uid: String) throws -> LessonQuestion {
        guard let q = lessonQuestion(uid) else { throw Problem.message("That question isn't here") }
        guard q.removedAt == nil else { throw Problem.message("Restore the question first") }
        _ = try liveLesson(q.lessonUID)
        return q
    }

    static func checkedLessonText(_ text: String, field: LessonField) throws -> String {
        let limit = Lessons.limit(field)
        guard text.count <= limit else { throw Problem.message("Keep it to \(limit) characters") }
        return field == .title ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }

    /// One new version of words, written from `base`. With `strictBase` (Claude's ops) a base that
    /// isn't a head, or none when heads exist, is refused; the page writes from the head it showed,
    /// so a device that missed another's edit keeps both (two heads). Nil when nothing changed.
    private func insertLessonWriting(_ owner: String, _ field: LessonField, _ text: String, base: String?, madeBy: String,
                                     strictBase: Bool, settling: [String] = [], uid: String = UUID().uuidString.lowercased()) throws -> LessonWriting? {
        let words = try Self.checkedLessonText(text, field: field)
        let all = lessonWritings(owner, field)
        let heads = Lessons.heads(all)
        if let base, !all.contains(where: { $0.uid == base }) { throw Problem.message("That version of the words isn't here") }
        if strictBase, !heads.isEmpty, base.map({ b in heads.contains { $0.uid == b } }) != true {
            throw Problem.message(field.onLesson ? "The lesson changed; read its latest version before saving"
                                                 : "The question changed; read its latest version before saving")
        }
        let parent = base ?? heads.first?.uid
        if settling.isEmpty, heads.count <= 1, let current = heads.first, current.uid == parent, current.text == words { return nil }
        if heads.isEmpty, words.isEmpty { return nil }
        let row = LessonWriting(uid: uid, ownerUID: owner, field: field, parentUID: parent, text: words, madeBy: madeBy, device: device)
        row.alsoFromUIDs = settling.filter { $0 != parent }.joined(separator: " ")
        context.insert(row)
        return row
    }

    @discardableResult
    func makeLesson(passage: LessonPassage, title: String = "", point: String = "", sermonUID: String? = nil, madeBy: String = "",
                    library: Library? = nil, uid: String = UUID().uuidString.lowercased()) throws -> Lesson {
        try requireHistoryNow()

        let passage = try passage.checked(library)
        if let existing = lesson(uid) { return existing }
        return try lessonCommit {
            let lesson = Lesson(uid: uid, passage: passage)
            lesson.sermonUID = sermonUID; lesson.madeBy = madeBy
            context.insert(lesson)
            _ = try insertLessonWriting(uid, .title, title, base: nil, madeBy: madeBy, strictBase: false)
            _ = try insertLessonWriting(uid, .point, point, base: nil, madeBy: madeBy, strictBase: false)
            log("lesson-made", uid, passage.label)
            return lesson
        }
    }

    /// New words for a lesson's title or main point, or a question's words or leader's note.
    @discardableResult
    func writeLesson(_ owner: String, _ field: LessonField, text: String, base: String?, madeBy: String = "",
                     strictBase: Bool = false) throws -> LessonWriting? {
        try requireHistoryNow()

        if field.onLesson { _ = try liveLesson(owner) } else { _ = try liveQuestion(owner) }
        return try lessonCommit {
            guard let row = try insertLessonWriting(owner, field, text, base: base, madeBy: madeBy, strictBase: strictBase) else { return nil }
            if field.onLesson { lesson(owner)?.updatedAt = .now }
            else if let q = lessonQuestion(owner) { q.updatedAt = .now; lesson(q.lessonUID)?.updatedAt = .now }
            log("lesson-written", owner, field.rawValue)
            return row
        }
    }

    /// "Two versions: keep this one": a new version with the kept head's words, written from it and
    /// settling the other heads, which stay in history.
    @discardableResult
    func keepLessonVersion(_ owner: String, _ field: LessonField, keep: String, madeBy: String = "") throws -> LessonWriting? {
        try requireHistoryNow()

        if field.onLesson { _ = try liveLesson(owner) } else { _ = try liveQuestion(owner) }
        let heads = lessonHeads(owner, field)
        guard heads.count > 1 else { return nil }
        guard let kept = heads.first(where: { $0.uid == keep }) else { throw Problem.message("That version isn't one of the two any more") }
        return try lessonCommit {
            let row = try insertLessonWriting(owner, field, kept.text, base: kept.uid, madeBy: madeBy, strictBase: false,
                                              settling: heads.map(\.uid))
            if field.onLesson { lesson(owner)?.updatedAt = .now }
            else if let q = lessonQuestion(owner) { q.updatedAt = .now; lesson(q.lessonUID)?.updatedAt = .now }
            log("lesson-version-kept", owner, field.rawValue)
            return row
        }
    }

    func setLessonPassage(_ lesson: Lesson, _ passage: LessonPassage, library: Library? = nil) throws {
        try requireHistoryNow()

        let target = try liveLesson(lesson.uid)
        let passage = try passage.checked(library)
        guard target.passage != passage else { return }
        try lessonCommit { target.passage = passage; target.updatedAt = .now; log("lesson-passage", target.uid, passage.label) }
    }

    func setLessonPrinting(_ lesson: Lesson, mainPoint: Bool? = nil, passage: Bool? = nil) throws {
        try requireHistoryNow()

        let target = try liveLesson(lesson.uid)
        guard mainPoint.map({ $0 != target.printMainPoint }) == true || passage.map({ $0 != target.printPassage }) == true else { return }
        try lessonCommit {
            if let mainPoint { target.printMainPoint = mainPoint }
            if let passage { target.printPassage = passage }
            target.updatedAt = .now
        }
    }

    func trashLesson(_ lesson: Lesson, restore: Bool = false) throws {
        try requireHistoryNow()

        guard let target = self.lesson(lesson.uid) else { throw Problem.message("That group lesson isn't here") }
        guard (target.deletedAt == nil) == !restore else { return }
        try lessonCommit {
            target.deletedAt = restore ? nil : .now; target.updatedAt = .now
            log(restore ? "lesson-restored" : "lesson-trashed", target.uid, target.passage.label)
        }
    }

    private func insertLessonQuestion(_ lesson: Lesson, kind: LessonKind, text: String, verse: (chapter: Int, verse: Int)?, tell: Bool,
                                      leader: String, sourceNoteUID: String?, madeBy: String, uid: String) throws -> LessonQuestion {
        if let verse, !lesson.passage.contains(chapter: verse.chapter, verse: verse.verse) {
            throw Problem.message("Choose a verse in \(lesson.passage.label)")
        }
        let last = lessonQuestions(lesson.uid).filter { $0.lessonKind == kind }.map(\.position).max() ?? 0
        let q = LessonQuestion(uid: uid, lessonUID: lesson.uid, kind: kind, position: last + 1)
        q.verseChapter = verse?.chapter; q.verse = verse?.verse; q.tell = tell; q.sourceNoteUID = sourceNoteUID; q.madeBy = madeBy
        context.insert(q)
        _ = try insertLessonWriting(uid, .question, text, base: nil, madeBy: madeBy, strictBase: false)
        _ = try insertLessonWriting(uid, .leader, leader, base: nil, madeBy: madeBy, strictBase: false)
        lesson.updatedAt = .now
        return q
    }

    @discardableResult
    func addLessonQuestion(to lesson: Lesson, kind: LessonKind, text: String = "", verse: (chapter: Int, verse: Int)? = nil,
                           tell: Bool = false, leader: String = "", sourceNoteUID: String? = nil, madeBy: String = "",
                           uid: String = UUID().uuidString.lowercased()) throws -> LessonQuestion {
        try requireHistoryNow()

        let target = try liveLesson(lesson.uid)
        if let existing = lessonQuestion(uid) { return existing }
        return try lessonCommit {
            let q = try insertLessonQuestion(target, kind: kind, text: text, verse: verse, tell: tell, leader: leader,
                                             sourceNoteUID: sourceNoteUID, madeBy: madeBy, uid: uid)
            log("lesson-question-added", q.uid, kind.rawValue)
            return q
        }
    }

    /// Up (-1) or down (+1) one place within its kind: between its new neighbours, one record changed.
    func moveLessonQuestion(_ question: LessonQuestion, by step: Int) throws {
        try requireHistoryNow()

        let q = try liveQuestion(question.uid)
        let same = lessonQuestions(q.lessonUID).filter { $0.lessonKind == q.lessonKind }
        guard let i = same.firstIndex(where: { $0.uid == q.uid }) else { return }
        let to = i + (step < 0 ? -1 : 1)
        guard same.indices.contains(to) else { return }
        let others = same.filter { $0.uid != q.uid }
        // Its new place among the others: before others[to] when going up, after others[to - 1] going down.
        let before = to - 1 >= 0 ? others[safe: to - 1]?.position : nil
        let after = others[safe: to]?.position
        let position: Double
        switch (before, after) {
        case let (b?, a?): position = (b + a) / 2
        case let (b?, nil): position = b + 1
        case let (nil, a?): position = a - 1
        default: return
        }
        try lessonCommit { q.position = position; q.updatedAt = .now; lesson(q.lessonUID)?.updatedAt = .now; log("lesson-question-moved", q.uid) }
    }

    func setLessonQuestionKind(_ question: LessonQuestion, _ kind: LessonKind) throws {
        try requireHistoryNow()

        let q = try liveQuestion(question.uid)
        guard q.lessonKind != kind else { return }
        let last = lessonQuestions(q.lessonUID).filter { $0.lessonKind == kind }.map(\.position).max() ?? 0
        try lessonCommit { q.kind = kind.rawValue; q.position = last + 1; q.updatedAt = .now; lesson(q.lessonUID)?.updatedAt = .now; log("lesson-question-kind", q.uid, kind.rawValue) }
    }

    func setLessonQuestionVerse(_ question: LessonQuestion, chapter: Int?, verse: Int?) throws {
        try requireHistoryNow()

        let q = try liveQuestion(question.uid)
        guard let lesson = self.lesson(q.lessonUID) else { throw Problem.message("That group lesson isn't here") }
        if let chapter, let verse { guard lesson.passage.contains(chapter: chapter, verse: verse) else { throw Problem.message("Choose a verse in \(lesson.passage.label)") } }
        let c = verse == nil ? nil : chapter
        guard q.verseChapter != c || q.verse != verse else { return }
        try lessonCommit { q.verseChapter = c; q.verse = verse; q.updatedAt = .now; lesson.updatedAt = .now; log("lesson-question-verse", q.uid) }
    }

    func setLessonQuestionTell(_ question: LessonQuestion, _ tell: Bool) throws {
        try requireHistoryNow()

        let q = try liveQuestion(question.uid)
        guard q.tell != tell else { return }
        try lessonCommit { q.tell = tell; q.updatedAt = .now; lesson(q.lessonUID)?.updatedAt = .now }
    }

    func removeLessonQuestion(_ question: LessonQuestion, restore: Bool = false) throws {
        try requireHistoryNow()

        guard let q = lessonQuestion(question.uid) else { throw Problem.message("That question isn't here") }
        _ = try liveLesson(q.lessonUID)
        guard (q.removedAt == nil) == !restore else { return }
        try lessonCommit {
            q.removedAt = restore ? nil : .now; q.updatedAt = .now; lesson(q.lessonUID)?.updatedAt = .now
            log(restore ? "lesson-question-restored" : "lesson-question-removed", q.uid)
        }
    }

    // MARK: From a sermon he heard

    /// What seeding found in a sermon: the passage, main point and questions it would bring in, and
    /// how many handwritten questions without words it left out.
    struct LessonSeed {
        var passage: LessonPassage
        var point: String
        var questions: [(text: String, verse: (chapter: Int, verse: Int)?, sourceNoteUID: String)]
        var skippedHandwritten: Int
    }

    /// His sermons for "Start from a sermon I heard…": the last eight, those held on or before today
    /// first (newest first), then any dated later.
    func lessonSermons(today: String = Day.string(), most: Int = 8) -> [SermonSession] {
        let all = sermons()
        let past = all.filter { ($0.heldOn ?? "") <= today }, later = all.filter { ($0.heldOn ?? "") > today }
        return Array((past + later).prefix(most))
    }

    /// The sermon's points and open questions, read only.
    func lessonSermonParts(_ sermon: SermonSession) -> (points: [(text: String, noteUID: String)], questions: [QuestionItem]) {
        let items = self.items(in: sermon)
        let points = items.filter { $0.kind == "point" }.map { (Lessons.firstLine(body($0.note)), $0.note.uid) }.filter { !$0.0.isEmpty }
        let questions = self.questions(in: items.map(\.note), answered: false, purpose: .question)
        return (points, questions)
    }

    func lessonSeed(fromSermon sermon: SermonSession, library: Library? = nil) throws -> LessonSeed {
        guard sermon.deletedAt == nil else { throw Problem.message("Restore the sermon first") }
        guard let ref = sermon.mainPassage ?? passages(of: sermon).first?.passage else {
            throw Problem.message("“\(sermon.displayTitle)” has no passage yet; give it one first, or start a lesson on a passage")
        }
        var passage = LessonPassage(ref)
        // A whole chapter read from the library keeps its verse count, for the verse menu.
        if passage.isWholeChapter, let library, let ch = library.chapter(passage.book, passage.chapter) {
            passage.end = ch.verses.map(\.number).max() ?? 0
        }
        let parts = lessonSermonParts(sermon)
        let found = Self.lessonSeedQuestions(parts.questions, passage: passage)
        return LessonSeed(passage: passage, point: parts.points.first?.text ?? "", questions: found.questions, skippedHandwritten: found.skipped)
    }

    /// A sermon's open questions as a lesson's: those with words come in (with their verse when their
    /// note is on the Bible's NASB95 inside the passage); handwritten ones without words are counted.
    static func lessonSeedQuestions(_ items: [QuestionItem], passage: LessonPassage)
        -> (questions: [(text: String, verse: (chapter: Int, verse: Int)?, sourceNoteUID: String)], skipped: Int) {
        var skipped = 0
        var questions: [(text: String, verse: (chapter: Int, verse: Int)?, sourceNoteUID: String)] = []
        for q in items {
            let text = q.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { skipped += 1; continue }
            // Only a note on the Bible's NASB95 gives a verse: a commentary's John 3 isn't the Bible's.
            let a = q.note.anchor
            let verse: (chapter: Int, verse: Int)? = q.note.resource == StudyBible.id && a.resource == StudyBible.id && a.book == passage.book
                && passage.contains(chapter: a.chapter, verse: a.start) ? (a.chapter, a.start) : nil
            questions.append((String(text.prefix(lessonTextLimit)), verse, q.note.uid))
        }
        return (questions, skipped)
    }

    /// A new group lesson from a sermon he heard, in one save. The sermon is never changed, and its
    /// questions stay open there. Lane w1-sermon's "make a group lesson from this sermon" calls this.
    @discardableResult
    func seedLesson(fromSermon sermon: SermonSession, library: Library? = nil, madeBy: String = "",
                    uid: String = UUID().uuidString.lowercased()) throws -> (lesson: Lesson, skippedHandwritten: Int) {
        try requireHistoryNow()

        let seed = try lessonSeed(fromSermon: sermon, library: library)
        let passage = try seed.passage.checked(library)
        if let existing = lesson(uid) { return (existing, seed.skippedHandwritten) }
        let made = try lessonCommit {
            let fresh = Lesson(uid: uid, passage: passage)
            fresh.sermonUID = sermon.uid; fresh.madeBy = madeBy
            context.insert(fresh)
            _ = try insertLessonWriting(uid, .point, seed.point, base: nil, madeBy: madeBy, strictBase: false)
            for (i, q) in seed.questions.enumerated() {
                _ = try insertLessonQuestion(fresh, kind: .interpretation, text: q.text, verse: q.verse, tell: false, leader: "",
                                             sourceNoteUID: q.sourceNoteUID, madeBy: madeBy, uid: uid + "/q\(i + 1)")
            }
            log("lesson-made", uid, passage.label)
            return fresh
        }
        return (made, seed.skippedHandwritten)
    }

    /// "2 handwritten questions without words weren't brought in".
    static func lessonSkippedLine(_ n: Int) -> String? {
        n == 0 ? nil : n == 1 ? "1 handwritten question without words wasn't brought in" : "\(n) handwritten questions without words weren't brought in"
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: The archive's `lessons` section (StudyExport, Importers; `wol lessons` reads it)

extension Lessons {
    @MainActor static func exportRows(_ context: ModelContext) throws -> [String: Any] {
        let lessons = StudyWorkflows.latest(try context.fetch(FetchDescriptor<Lesson>()), id: \.uid, updated: \.updatedAt).sorted { $0.uid < $1.uid }
        let questions = StudyWorkflows.latest(try context.fetch(FetchDescriptor<LessonQuestion>()), id: \.uid, updated: \.updatedAt).sorted { $0.uid < $1.uid }
        // Ordered as the archive keeps the time (to the millisecond), so a restored copy exports the
        // same order: two rows made in one millisecond are told apart by uid, before and after.
        func when(_ w: LessonWriting) -> String { StudyExport.iso(w.createdAt) as? String ?? "" }
        let writing = unique(try context.fetch(FetchDescriptor<LessonWriting>())).sorted { (when($0), $0.uid) < (when($1), $1.uid) }
        func value(_ v: Int?) -> Any { v.map { $0 as Any } ?? NSNull() }
        return ["version": 1, "lessons": lessons.map { l -> [String: Any] in
            ["id": l.uid, "book": l.book, "chapter": l.chapter, "start": l.startVerse, "end_chapter": max(l.endChapter, l.chapter), "end": l.endVerse,
             "sermon_id": l.sermonUID ?? NSNull(), "print_main_point": l.printMainPoint, "print_passage": l.printPassage, "made_by": l.madeBy,
             "created_at": StudyExport.iso(l.createdAt), "updated_at": StudyExport.iso(l.updatedAt), "deleted_at": StudyExport.iso(l.deletedAt)]
        }, "questions": questions.map { q -> [String: Any] in
            ["id": q.uid, "lesson_id": q.lessonUID, "kind": q.kind, "position": q.position, "chapter": value(q.verseChapter), "verse": value(q.verse),
             "tell": q.tell, "source_note_id": q.sourceNoteUID ?? NSNull(), "made_by": q.madeBy,
             "created_at": StudyExport.iso(q.createdAt), "updated_at": StudyExport.iso(q.updatedAt), "removed_at": StudyExport.iso(q.removedAt)]
        }, "writing": writing.map { w -> [String: Any] in
            ["id": w.uid, "owner_id": w.ownerUID, "field": w.field, "parent_id": w.parentUID ?? NSNull(),
             "also_from": w.alsoFromUIDs.split(separator: " ").map(String.init), "text": w.text, "made_by": w.madeBy,
             "device": w.device, "created_at": StudyExport.iso(w.createdAt)]
        }]
    }

    /// Adds what the store doesn't hold yet (by uid); never replaces a row. The count added.
    @MainActor static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        if section.isEmpty { return 0 }
        guard section["version"] as? Int == 1, let lessons = section["lessons"] as? [[String: Any]],
              let questions = section["questions"] as? [[String: Any]], let writing = section["writing"] as? [[String: Any]] else {
            throw StudyActions.Problem.message("The group lessons section cannot be read")
        }
        func text(_ r: [String: Any], _ key: String) throws -> String {
            guard let v = r[key] as? String, !v.isEmpty else { throw StudyActions.Problem.message("A group lesson needs its \(key)") }; return v
        }
        func int(_ r: [String: Any], _ key: String) -> Int? { (r[key] as? Int) ?? (r[key] as? NSNumber)?.intValue }
        var haveL = Set(try context.fetch(FetchDescriptor<Lesson>()).map(\.uid))
        var haveQ = Set(try context.fetch(FetchDescriptor<LessonQuestion>()).map(\.uid))
        var haveW = Set(try context.fetch(FetchDescriptor<LessonWriting>()).map(\.uid))
        var count = 0
        for r in lessons {
            let uid = try text(r, "id")
            guard let chapter = int(r, "chapter"), chapter >= 1 else { throw StudyActions.Problem.message("A group lesson's passage cannot be read") }
            if haveL.contains(uid) { continue }
            let passage = LessonPassage(book: try text(r, "book"), chapter: chapter, start: int(r, "start") ?? 1,
                                        endChapter: int(r, "end_chapter"), end: int(r, "end") ?? 0)
            let l = Lesson(uid: uid, passage: passage)
            l.sermonUID = r["sermon_id"] as? String; l.printMainPoint = r["print_main_point"] as? Bool ?? false
            l.printPassage = r["print_passage"] as? Bool ?? false; l.madeBy = r["made_by"] as? String ?? ""
            l.createdAt = WebImport.date(r["created_at"]) ?? .now; l.updatedAt = WebImport.date(r["updated_at"]) ?? l.createdAt
            l.deletedAt = WebImport.date(r["deleted_at"]); context.insert(l); haveL.insert(uid); count += 1
        }
        for r in questions {
            let uid = try text(r, "id"), lessonUID = try text(r, "lesson_id")
            guard let kind = LessonKind(rawValue: try text(r, "kind")) else { throw StudyActions.Problem.message("A group lesson question's kind cannot be read") }
            if haveQ.contains(uid) { continue }
            let q = LessonQuestion(uid: uid, lessonUID: lessonUID, kind: kind, position: (r["position"] as? Double) ?? (r["position"] as? NSNumber)?.doubleValue ?? 0)
            q.verseChapter = int(r, "chapter"); q.verse = int(r, "verse"); q.tell = r["tell"] as? Bool ?? false
            q.sourceNoteUID = r["source_note_id"] as? String; q.madeBy = r["made_by"] as? String ?? ""
            q.createdAt = WebImport.date(r["created_at"]) ?? .now; q.updatedAt = WebImport.date(r["updated_at"]) ?? q.createdAt
            q.removedAt = WebImport.date(r["removed_at"]); context.insert(q); haveQ.insert(uid); count += 1
        }
        for r in writing {
            let uid = try text(r, "id"), owner = try text(r, "owner_id")
            guard let field = LessonField(rawValue: try text(r, "field")), let words = r["text"] as? String else {
                throw StudyActions.Problem.message("A group lesson's words cannot be read")
            }
            if haveW.contains(uid) { continue }
            let w = LessonWriting(uid: uid, ownerUID: owner, field: field, parentUID: r["parent_id"] as? String, text: words,
                                  madeBy: r["made_by"] as? String ?? "", device: r["device"] as? String ?? "")
            w.alsoFromUIDs = ((r["also_from"] as? [String]) ?? []).joined(separator: " ")
            w.createdAt = WebImport.date(r["created_at"]) ?? .now
            context.insert(w); haveW.insert(uid); count += 1
        }
        return count
    }
}

// MARK: Opening (a tab on the Mac and the iPad, a sheet on the iPhone)

/// The iPhone's lesson pages, shown as sheets (AcrossDevicesViews.swift).
@MainActor @Observable final class LessonRoutes {
    static let shared = LessonRoutes()
    enum Sheet: Identifiable, Equatable {
        case list
        case lesson(String)
        var id: String { switch self { case .list: "list"; case .lesson(let uid): uid } }
    }
    var sheet: Sheet?
    /// The lesson whose Handout sheet is open (the lesson's page presents it; DebugScene opens it).
    var handout: String?
}

extension AppModel {
    func openLessons() {
        if Device.isPhone { LessonRoutes.shared.sheet = .list } else { openPage(.lessons) }
    }

    func openLesson(_ uid: String) {
        if Device.isPhone { LessonRoutes.shared.sheet = .lesson(uid) } else { openPage(.lesson(uid)) }
    }

    /// The passage a new lesson takes: the verses selected in the Bible, else the chapter shown.
    var lessonPassageHere: LessonPassage? {
        guard let chapter, chapter.book == location.book else { return nil }
        if let s = selection { return LessonPassage(book: chapter.book, chapter: chapter.chapter, start: s.start, end: s.end) }
        return LessonPassage(book: chapter.book, chapter: chapter.chapter, start: 1, end: chapter.verses.map(\.number).max() ?? 0)
    }

    /// The New lesson button's passage: the selection's label, else the chapter shown ("John 3"),
    /// though the lesson keeps the chapter's verse count for its verse menu (review nit).
    var lessonPassageHereLabel: String? {
        guard let passage = lessonPassageHere else { return nil }
        return selection == nil ? "\(passage.book) \(passage.chapter)" : passage.label
    }

    /// The Group lessons page's New lesson on… (the verses selected, else the chapter shown).
    func makeLessonHere() {
        guard let passage = lessonPassageHere else { problem = "Open a chapter of the Bible to make a group lesson on"; return }
        var made: Lesson?
        if save({ made = try actions.makeLesson(passage: passage, library: library) }), let made { openLesson(made.uid) }
    }

    func seedLessonFromSermon(_ sermon: SermonSession) {
        var made: (lesson: Lesson, skippedHandwritten: Int)?
        if save({ made = try actions.seedLesson(fromSermon: sermon, library: library) }), let made {
            if let line = StudyActions.lessonSkippedLine(made.skippedHandwritten) { message = line }
            openLesson(made.lesson.uid)
        }
    }
}
