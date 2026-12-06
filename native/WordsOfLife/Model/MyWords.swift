import Foundation
import SwiftData

/// My words (lane my-words, W2-07; decision 124's "later lane"): the Greek and Hebrew words he chose
/// to keep from a word study, synced, each with where he kept it and, if he turns it on, review cards
/// in Memory on the same SM-2 rule as verses. Only his Keep in My words keeps a word; opening a study
/// never does. Only ids, the public lemma and his choices are stored: meanings stay in the reference
/// files.
@Model
final class StudiedWord {
    /// `word/<strong>` ("word/G0026"): one identity per word on every device.
    var uid: String = ""
    /// The word study's key, normalised (ReferenceData.normalized): G or H, four digits, any suffix.
    var strong: String = ""
    /// The Greek or Hebrew word as STEPBible's open data spells it.
    var lemma: String = ""
    /// Where he kept it (WordAt).
    var book: String = ""
    var chapter: Int = 0
    var verse: Int = 0
    var position: Int?
    /// The Bible the page showed (nil: NASB95).
    var bible: String?
    var createdAt: Date = Date.now
    /// Set only by keep, remove, restore and the review switch.
    var updatedAt: Date = Date.now
    /// Removed from My words: kept, and Restore clears it.
    var removedAt: Date?
    var reviewing: Bool = false
    /// The last grade, to the second (`lastReviewedOn` is only a day).
    var reviewedAt: Date?
    var dueOn: String = ""
    var intervalDays: Int = 0
    var ease: Double = 2.5
    var reps: Int = 0
    var lapses: Int = 0
    var lastReviewedOn: String?

    init(strong: String, lemma: String, at: WordAt, now: Date = .now) {
        self.uid = MyWords.uid(strong)
        self.strong = strong
        self.lemma = lemma
        self.book = at.book
        self.chapter = at.chapter
        self.verse = at.verse
        self.position = at.position
        self.bible = at.bible
        self.createdAt = now
        self.updatedAt = now
    }
}

/// The copies of one word read as one (two devices can each keep a word before they sync; CloudKit
/// allows no `.unique`), each group of fields from its own clock, the same on every device.
@MainActor
enum MyWords {
    nonisolated static func uid(_ strong: String) -> String { "word/" + strong }

    struct Word: Equatable, Identifiable {
        var uid: String
        var strong: String
        var lemma: String
        var at: WordAt
        var createdAt: Date
        var updatedAt: Date
        var removedAt: Date?
        var reviewing: Bool
        var reviewedAt: Date?
        var dueOn: String
        var intervalDays: Int
        var ease: Double
        var reps: Int
        var lapses: Int
        var lastReviewedOn: String?
        var id: String { uid }
        var removed: Bool { removedAt != nil }
    }

    /// Ties: the greater createdAt, then the lemma, then strong (all equal, the copies are the same).
    private static func before(_ a: StudiedWord, _ b: StudiedWord) -> Bool {
        if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
        if a.lemma != b.lemma { return a.lemma < b.lemma }
        return a.strong < b.strong
    }

    /// One word from its copies: review state from the newest `reviewedAt`, removal and the switch from
    /// the newest `updatedAt`, the place from the earliest `createdAt`.
    static func merge(_ copies: [StudiedWord]) -> Word? {
        guard let first = copies.first else { return nil }
        func newest(_ key: (StudiedWord) -> Date?) -> StudiedWord {
            copies.max { a, b in
                let (x, y) = (key(a) ?? .distantPast, key(b) ?? .distantPast)
                return x != y ? x < y : before(a, b)
            } ?? first
        }
        let review = newest(\.reviewedAt), switched = newest(\.updatedAt)
        let place = copies.min { a, b in a.createdAt != b.createdAt ? a.createdAt < b.createdAt : before(b, a) } ?? first
        return Word(uid: first.uid, strong: switched.strong, lemma: switched.lemma,
                    at: WordAt(book: place.book, chapter: place.chapter, verse: place.verse, position: place.position, bible: place.bible),
                    createdAt: place.createdAt, updatedAt: switched.updatedAt, removedAt: switched.removedAt, reviewing: switched.reviewing,
                    reviewedAt: review.reviewedAt, dueOn: review.dueOn, intervalDays: review.intervalDays, ease: review.ease,
                    reps: review.reps, lapses: review.lapses, lastReviewedOn: review.lastReviewedOn)
    }

    static func merged(_ rows: [StudiedWord]) -> [Word] {
        Dictionary(grouping: rows, by: \.uid).values.compactMap(merge).sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }

    /// Review on with no due day yet (the switch merged in from a copy that was never graded) is due now.
    nonisolated static func isDue(_ word: Word, today: String) -> Bool { word.reviewing && !word.removed && (word.dueOn.isEmpty || word.dueOn <= today) }

    // MARK: The archive (`studied_words`): one merged row per word

    static func exportRows(_ rows: [StudiedWord]) -> [[String: Any]] {
        merged(rows).sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map { w in
            ["id": w.uid, "strong": w.strong, "lemma": w.lemma, "book": w.at.book, "chapter": w.at.chapter, "verse": w.at.verse,
             "position": w.at.position.map { $0 as Any } ?? NSNull(), "bible": w.at.bible.map { $0 as Any } ?? NSNull(),
             "created_at": StudyExport.iso(w.createdAt), "updated_at": StudyExport.iso(w.updatedAt), "removed_at": StudyExport.iso(w.removedAt),
             "reviewing": w.reviewing, "reviewed_at": StudyExport.iso(w.reviewedAt), "due_on": w.dueOn, "interval_days": w.intervalDays,
             "ease": w.ease, "reps": w.reps, "lapses": w.lapses,
             "last_reviewed_on": w.lastReviewedOn.map { $0 as Any } ?? NSNull()] as [String: Any]
        }
    }

    /// Brings in each word missing here, or the groups of its fields that are newer in the archive, by
    /// the same clocks as `merge`; never "already here, skip" (the uid is the same in every study).
    /// Returns how many words were added or changed.
    static func importRows(_ rows: [[String: Any]], context: ModelContext) throws -> Int {
        var byUID = Dictionary(grouping: try context.fetch(FetchDescriptor<StudiedWord>()), by: \.uid)
        var changed = 0
        for row in rows {
            // Verse 0 is a psalm's title, where a word can be kept too.
            guard let raw = row["strong"] as? String, let strong = ReferenceData.normalized(raw), let lemma = row["lemma"] as? String,
                  let book = row["book"] as? String, !book.isEmpty, let chapter = row["chapter"] as? Int, chapter >= 1,
                  let verse = row["verse"] as? Int, verse >= 0, (row["id"] as? String) == uid(strong) else { continue }
            let created = WebImport.date(row["created_at"]) ?? .distantPast
            let updated = WebImport.date(row["updated_at"]) ?? created
            let reviewed = WebImport.date(row["reviewed_at"])
            let at = WordAt(book: book, chapter: chapter, verse: verse, position: row["position"] as? Int, bible: row["bible"] as? String)
            let copies = byUID[uid(strong)] ?? []
            guard let here = merge(copies) else {
                let word = StudiedWord(strong: strong, lemma: lemma, at: at, now: created)
                word.updatedAt = updated
                word.removedAt = WebImport.date(row["removed_at"])
                word.reviewing = row["reviewing"] as? Bool ?? false
                applyReview(row, reviewed: reviewed, to: word)
                context.insert(word)
                byUID[word.uid] = [word]
                changed += 1
                continue
            }
            var touched = false
            if updated > here.updatedAt {
                for c in copies {
                    c.updatedAt = updated
                    c.removedAt = WebImport.date(row["removed_at"])
                    c.reviewing = row["reviewing"] as? Bool ?? false
                }
                touched = true
            }
            if let reviewed, reviewed > (here.reviewedAt ?? .distantPast) {
                for c in copies { applyReview(row, reviewed: reviewed, to: c) }
                touched = true
            }
            if touched { changed += 1 }
        }
        return changed
    }

    private static func applyReview(_ row: [String: Any], reviewed: Date?, to word: StudiedWord) {
        word.reviewedAt = reviewed
        word.dueOn = row["due_on"] as? String ?? ""
        word.intervalDays = row["interval_days"] as? Int ?? 0
        word.ease = (row["ease"] as? NSNumber)?.doubleValue ?? 2.5
        word.reps = row["reps"] as? Int ?? 0
        word.lapses = row["lapses"] as? Int ?? 0
        word.lastReviewedOn = row["last_reviewed_on"] as? String
    }
}

extension StudyActions {
    private func copies(_ uid: String) -> [StudiedWord] { fetch(StudiedWord.self, #Predicate { $0.uid == uid }) }

    /// My words, newest first; removed ones too (the list folds them under Removed).
    func studiedWords() -> [MyWords.Word] { MyWords.merged(fetch(StudiedWord.self)) }

    func studiedWord(_ strong: String) -> MyWords.Word? {
        guard let strong = ReferenceData.normalized(strong) else { return nil }
        return MyWords.merge(copies(MyWords.uid(strong)))
    }

    /// Keep in My words: a new word with the verse he kept it from, or a removed one back (every copy).
    /// `strong` must be normalised and checked against the reference data by the caller (`lemma` is
    /// the data's own spelling).
    @discardableResult
    func keepWord(strong raw: String, lemma: String, at: WordAt, now: Date = .now) throws -> MyWords.Word {
        try requireHistoryNow()

        guard let strong = ReferenceData.normalized(raw) else { throw Problem.message("“\(raw)” isn’t a Strong’s number") }
        guard !lemma.isEmpty else { throw Problem.message("The word study has no word for \(strong)") }
        let uid = MyWords.uid(strong)
        let existing = copies(uid)
        if existing.isEmpty {
            context.insert(StudiedWord(strong: strong, lemma: lemma, at: at, now: now))
            log("word-kept", uid, lemma)
        } else if existing.contains(where: { $0.removedAt != nil }) || MyWords.merge(existing)?.removed == true {
            for c in existing { c.removedAt = nil; c.updatedAt = now }
            log("word-restored", uid, lemma)
        }
        try context.save()
        return MyWords.merge(copies(uid))!
    }

    func removeWord(_ strong: String, now: Date = .now) throws {
        try requireHistoryNow()
         try setWord(strong, now: now) { $0.removedAt = now } }

    func restoreWord(_ strong: String, now: Date = .now) throws {
        try requireHistoryNow()
         try setWord(strong, now: now) { $0.removedAt = nil } }

    /// Review in Memory on or off; off keeps the schedule. On for the first time, the first review is today.
    func reviewWord(_ strong: String, on: Bool, today: String, now: Date = .now) throws {
        try requireHistoryNow()

        try setWord(strong, now: now) { word in
            word.reviewing = on
            if on && word.dueOn.isEmpty { word.dueOn = today }
        }
    }

    /// A grade in Memory's practice, on the same SM-2 rule as verses, written to every copy.
    func gradeWord(_ strong: String, _ grade: String, today: String, now: Date = .now) throws {
        try requireHistoryNow()

        guard let q = Daily.grades[grade] else { throw Problem.message("Grade again, hard, good or easy") }
        guard let normal = ReferenceData.normalized(strong) else { throw Problem.message("“\(strong)” isn’t a Strong’s number") }
        let all = copies(MyWords.uid(normal))
        guard let word = MyWords.merge(all) else { throw Problem.message("\(normal) isn’t in My words") }
        let next = Daily.sm2(grade: q, reps: word.reps, interval: word.intervalDays, ease: word.ease, lapses: word.lapses)
        for c in all {
            c.reps = next.reps; c.intervalDays = next.interval; c.ease = next.ease; c.lapses = next.lapses
            c.dueOn = Day.adding(next.interval, to: today); c.lastReviewedOn = today; c.reviewedAt = now
        }
        try context.save()
    }

    private func setWord(_ strong: String, now: Date, _ change: (StudiedWord) -> Void) throws {
        try requireHistoryNow()

        guard let normal = ReferenceData.normalized(strong) else { throw Problem.message("“\(strong)” isn’t a Strong’s number") }
        let all = copies(MyWords.uid(normal))
        guard !all.isEmpty else { throw Problem.message("\(normal) isn’t in My words") }
        for c in all { change(c); c.updatedAt = now }
        try context.save()
    }
}
