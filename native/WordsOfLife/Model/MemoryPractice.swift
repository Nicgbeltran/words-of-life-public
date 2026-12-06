import Foundation
import SwiftData

/// Ephemeral practice state shared by Today and Memory. Only scheduled reviews write SM-2.
enum MemoryPractice {
    enum Mode: String { case due, free }

    struct Recall {
        let words: [Daily.RecallWord]
        var typed = ""
        var revealed = false

        init(text: String) { words = Daily.recallWords(text) }
        var progress: (shown: Int, missed: Set<Int>, done: Bool) { Daily.recallProgress(words, typed: typed) }
        var finished: Bool { !words.isEmpty && (progress.done || revealed) }
        var suggestedGrade: String {
            guard finished else { return "" }
            return revealed && !progress.done ? "again" : Daily.suggestGrade(missed: progress.missed.count, words: words.count)
        }
        var result: String {
            if revealed && !progress.done { return "Shown before you finished." }
            let missed = progress.missed.count
            return missed == 0 ? "Every word." : "\(missed) word\(missed == 1 ? "" : "s") missed."
        }
        mutating func reset() { typed = ""; revealed = false }
    }

    /// Freeze the order for this practice session; a save or sync cannot reorder the current cue.
    struct Session {
        let id = UUID()
        let mode: Mode
        private(set) var uids: [String]
        private(set) var skippedUIDs: Set<String> = []
        var currentUID: String? { uids.first }
        var currentID: String? { currentUID.map { "\(id)/\($0)" } }
        var remaining: Int { uids.count }
        mutating func advance() { if !uids.isEmpty { uids.removeFirst() } }
        /// Skip is session state only: no grade, save, or schedule change.
        mutating func skip() {
            if let uid = currentUID { skippedUIDs.insert(uid) }
            let skipped = skippedUIDs
            uids.removeAll { skipped.contains($0) }
        }
    }

    static func session(_ verses: [MemoryVerse], mode: Mode, today: String) -> Session {
        let queue = ordered(verses, today: today).filter { mode == .free || isDue($0, today: today) }
        return Session(mode: mode, uids: queue.map(\.uid))
    }

    /// One practice of due verses, then My words' due words by due date (lane my-words): one count.
    /// Words are only in a due practice: First letters, handwriting and Practise all are for verses.
    static func session(_ verses: [MemoryVerse], words: [MyWords.Word], today: String) -> Session {
        let wordUIDs = words.filter { MyWords.isDue($0, today: today) }.sorted { ($0.dueOn, $0.uid) < ($1.dueOn, $1.uid) }.map(\.uid)
        return Session(mode: .due, uids: session(verses, mode: .due, today: today).uids + wordUIDs)
    }

    static func isDue(_ verse: MemoryVerse, today: String) -> Bool {
        verse.resource == StudyBible.id && verse.retiredAt == nil && verse.dueOn <= today
    }

    static func canGrade(_ verse: MemoryVerse, mode: Mode, today: String) -> Bool {
        mode == .due && isDue(verse, today: today)
    }

    static func ordered(_ verses: [MemoryVerse], today: String) -> [MemoryVerse] {
        verses.filter { $0.resource == StudyBible.id }.sorted { (a: MemoryVerse, b: MemoryVerse) in
            func group(_ v: MemoryVerse) -> Int { v.retiredAt != nil ? 2 : isDue(v, today: today) ? 0 : 1 }
            if group(a) != group(b) { return group(a) < group(b) }
            if a.dueOn != b.dueOn { return a.dueOn < b.dueOn }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.uid < b.uid
        }
    }

    /// "Next review in 5 days" (or "tomorrow"), in words as Today has them (lane daily-plain, W1-40), never a raw date.
    static func status(_ verse: MemoryVerse, today: String) -> String {
        verse.retiredAt != nil ? "Retired" : isDue(verse, today: today) ? "Due now" : "Next review " + Day.describe(verse.dueOn, from: today)
    }

    /// Why Practise due can't start: nothing due today, and when the next one comes up.
    static func nothingDue(_ verses: [MemoryVerse], today: String) -> String? {
        let live = verses.filter { $0.retiredAt == nil && $0.resource == StudyBible.id }
        guard !live.isEmpty, !live.contains(where: { isDue($0, today: today) }) else { return nil }
        guard let next = live.map(\.dueOn).min() else { return nil }
        return "Nothing is due today; the next review is " + Day.describe(next, from: today) + "."
    }

    static func cue(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: " ") + "…"
    }

    /// Same parser as the reader, but a memory passage must name one to five actual verses.
    static func passage(_ reference: String, library: Library) throws -> (passage: Daily.Passage, chapter: Library.Chapter) {
        let parsed = References.parse(reference, books: library.books().map { (name: $0.name, chapters: $0.chapters) })
        let ref: PassageRef
        switch parsed {
        case .passage(let found)?: ref = found
        case .problem(let message)?: throw StudyActions.Problem.message(message)
        case nil: throw StudyActions.Problem.message("Give a \(StudyBible.id) reference, such as Rom 8:28–30.")
        }
        guard let first = ref.verse, ref.endChapter == nil else {
            throw StudyActions.Problem.message("Give up to 5 verses in one chapter, such as Rom 8:28–30.")
        }
        let passage = Daily.Passage(book: ref.book, chapter: ref.chapter, start: first, end: ref.endVerse ?? first)
        let chapter = try checkedChapter(passage, library: library)
        return (passage, chapter)
    }

    static func checkedChapter(_ passage: Daily.Passage, library: Library) throws -> Library.Chapter {
        guard passage.start >= 1, passage.end >= passage.start, passage.end - passage.start < 5 else {
            throw StudyActions.Problem.message("Memorise up to 5 verses at a time.")
        }
        guard let chapter = library.chapter(passage.book, passage.chapter, resource: StudyBible.id) else {
            throw StudyActions.Problem.message("This \(StudyBible.id) chapter isn't on this device yet.")
        }
        for number in passage.start...passage.end {
            guard let verse = chapter.verses.first(where: { $0.number == number }), !verse.missing,
                  !verse.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw StudyActions.Problem.message("\(passage.book) \(passage.chapter):\(number) isn't available in the \(StudyBible.id) source on this device.")
            }
        }
        return chapter
    }

    static func text(_ verse: MemoryVerse, library: Library) throws -> String {
        guard verse.resource == StudyBible.id else { throw StudyActions.Problem.message("Memory practice uses \(StudyBible.id) only.") }
        let chapter = try checkedChapter(.init(book: verse.book, chapter: verse.chapter, start: verse.start, end: verse.end), library: library)
        guard verse.sourceHash.isEmpty || verse.sourceHash == chapter.sha256 else {
            throw StudyActions.Problem.message("This \(StudyBible.id) chapter has changed since the verse was added. Open it in the reader to check its source.")
        }
        return chapter.verses.filter { $0.number >= verse.start && $0.number <= verse.end }.map(\.text).joined(separator: " ")
    }
}

extension StudyActions {
    @discardableResult
    func memorize(reference: String, library: Library, today: String) throws -> MemoryVerse {
        try requireHistoryNow()

        let found = try MemoryPractice.passage(reference, library: library)
        let p = found.passage
        if let same = fetch(MemoryVerse.self).first(where: {
            $0.resource == StudyBible.id && $0.book == p.book && $0.chapter == p.chapter && $0.start == p.start && $0.end == p.end
        }) {
            throw Problem.message(same.retiredAt == nil ? "\(p.label) is already memorized." : "\(p.label) is already memorized and retired. Choose Restore in the list.")
        }
        return try memorize(p, sourceHash: found.chapter.sha256, today: today)
    }

    /// Check again at completion: a sync or another window may have already reviewed/retired it.
    @discardableResult
    func finishMemoryPractice(_ verse: MemoryVerse, mode: MemoryPractice.Mode, grade: String?, today: String) throws -> Bool {
        try requireHistoryNow()

        guard MemoryPractice.canGrade(verse, mode: mode, today: today) else { return false }
        guard let grade else { throw Problem.message("Choose Again, Hard, Good or Easy for this due review.") }
        try self.grade(verse, grade, today: today)
        return true
    }

    func retireMemory(_ verse: MemoryVerse, restore: Bool) throws {
        try requireHistoryNow()

        let before = verse.retiredAt
        verse.retiredAt = restore ? nil : .now
        do { try context.save() }
        catch { verse.retiredAt = before; throw error }
    }
}

extension AppModel {
    func showMemory() {
        showingToday = false
        showingMemory = true
        memoryOpenRequest += 1
        column = .content
    }

    @discardableResult
    func addMemory(reference: String) throws -> MemoryVerse {
        let verse = try actions.memorize(reference: reference, library: library, today: today)
        changed()
        return verse
    }

    func finishMemoryPractice(_ verse: MemoryVerse, mode: MemoryPractice.Mode, grade: String?) -> Bool {
        do {
            if try actions.finishMemoryPractice(verse, mode: mode, grade: grade, today: today) { changed() }
            return true
        } catch { report(error); return false }
    }
}
