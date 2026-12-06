import Foundation
import SwiftData

/// A preparation is an ordinary synced sermon-study page, not an availability checklist or
/// evidence of attendance. Its planned day stays in the page; heldOn remains unset until heard.
enum SundayPreparation {
    static let pageTitle = "Sunday preparation"
    struct Input: Equatable {
        var on: String
        var title: String = ""
        var speaker: String = ""
        var passage: PassageRef?
        var observations = ""
        var questions = ""
        var prayer = ""
        var practice = ""

        var body: String {
            var sections = ["# Sunday preparation", "Planned for: " + on]
            if let passage { sections.append("Coming passage: " + passage.formatted) }
            if !observations.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { sections.append("## What I notice\n" + observations) }
            let questions = questions.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !questions.isEmpty { sections.append("## Questions to bring\n" + questions.map { "? " + $0 }.joined(separator: "\n")) }
            if !prayer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { sections.append("## Respond in prayer\n" + StudyResponse.body(prayer, purpose: .prayer)) }
            if !practice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { sections.append("## Carry into practice\n" + StudyResponse.body(practice, purpose: .action)) }
            return sections.joined(separator: "\n\n")
        }
    }

    static func comingSunday(from date: Date, zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let start = calendar.startOfDay(for: date)
        let days = (8 - calendar.component(.weekday, from: start)) % 7
        let sunday = calendar.date(byAdding: .day, value: days, to: start)!
        let components = calendar.dateComponents([.year, .month, .day], from: sunday)
        return String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
    }

    // w1-studies: Planned Sunday as a date picker (S22). The page still keeps "yyyy-MM-dd".
    /// The day a date falls on in this zone, as the page keeps it ("2026-11-29").
    static func day(from date: Date, zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// That day at noon in this zone (noon: never on a daylight-saving edge), or nil for text that
    /// isn't a real "yyyy-MM-dd" day (a recovered draft typed on an older build).
    static func date(of day: String, zone: TimeZone) -> Date? {
        let parts = day.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        guard let date = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)),
              Self.day(from: date, zone: zone) == String(format: "%04d-%02d-%02d", y, m, d) else { return nil }
        return date
    }
    // end w1-studies

    struct Saved: Identifiable {
        let id: String
        let note: Note
        let sermon: SermonSession
        let plannedOn: String
        let passage: PassageRef?
    }

    struct ComingChapter: Identifiable, Equatable {
        let number: Int
        let verses: [Library.Verse]?
        var id: Int { number }
    }

    /// Capture chapter words outside rendering; a view retains this until the passage changes
    /// or the reader deliberately retries a chapter that is still arriving.
    static func comingPassage(_ passage: PassageRef, chapter: (String, Int) -> Library.Chapter?) -> [ComingChapter] {
        (passage.chapter...(passage.endChapter ?? passage.chapter)).map { number in
            let verses = chapter(passage.book, number)?.verses.filter { verse in
                (number != passage.chapter || verse.number >= (passage.verse ?? 1))
                    && (number != (passage.endChapter ?? passage.chapter)
                        || verse.number <= (passage.endVerse ?? (passage.endChapter == nil ? passage.verse : nil) ?? Int.max))
            }
            return ComingChapter(number: number, verses: verses)
        }
    }
}

enum StudyResponse {
    static func body(_ words: String, purpose: QuestionPurpose) -> String {
        let prefix = purpose == .prayer ? "Prayer: " : "Action: "
        return words.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.map { prefix + $0 }.joined(separator: "\n")
    }
}

extension StudyActions {
    /// Commit session, preparation page, immutable words, entry and history in the prayer transaction.
    /// The sheet supplies a stable UID, so retrying after an uncertain result doesn't duplicate it.
    @discardableResult
    func prepareSunday(_ input: SundayPreparation.Input, uid: String = UUID().uuidString.lowercased()) throws -> Note {
        try requireHistoryNow()

        return try prayerTransaction {
        // A preparation makes a sermon record with its coming passage as the main passage. A journal
        // day's uid is never one: its page would stand on that chapter of the Bible (JournalDays.swift).
        guard !JournalDays.isJournal(uid) else { throw Problem.message("A journal day can't hold a Sunday preparation") }
        try Self.checkPrayerDay(input.on)
        guard PrayerTaskHandoff.validPrayerUID("sunday-preparation/" + uid), !uid.isEmpty,
              input.title.count <= SermonRecord.titleLimit, input.speaker.count <= SermonRecord.speakerLimit,
              !input.title.contains("\n"), !input.speaker.contains("\n"), input.body.count <= 100_000 else {
            throw Problem.message("Keep the title, speaker and preparation within their writing limits")
        }
        if let passage = input.passage {
            guard !passage.book.isEmpty, passage.chapter > 0, (passage.verse ?? 1) > 0,
                  (passage.endChapter ?? passage.chapter) >= passage.chapter, (passage.endVerse ?? 1) > 0,
                  (passage.endChapter ?? passage.chapter) > passage.chapter || (passage.endVerse ?? passage.verse ?? 1) >= (passage.verse ?? 1) else {
                throw Problem.message("Choose a valid coming passage")
            }
        }
        let isolated = context
        let actions = self
        let pageUID = "sunday-preparation/" + uid
        if let existing = NoteRows.resolved(try isolated.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.uid == pageUID }))).first {
            guard existing.deletedAt == nil else { throw Problem.message("This preparation is in Trash. Restore it instead of adding it again.") }
            let body = try actions.checkBody(input.body, note: existing)
            let revisions = try isolated.fetch(FetchDescriptor<NoteRevision>(predicate: #Predicate { $0.noteUID == pageUID }))
            let session = JournalDays.resolved(try isolated.fetch(FetchDescriptor<SermonSession>(predicate: #Predicate { $0.uid == uid })))
            let expectedTitle = input.title.isEmpty ? "Preparing for Sunday · " + input.on : input.title
            guard Self.heads(among: revisions).first?.body.trimmingCharacters(in: .whitespacesAndNewlines) == body, session?.title == expectedTitle,
                  session?.speaker == input.speaker, session?.mainPassage == input.passage else {
                throw Problem.message("This preparation was already saved with different words. Open the saved page to edit it; this draft is kept here.")
            }
            return try savedStudyNote(pageUID)
        }
        guard try isolated.fetch(FetchDescriptor<SermonSession>(predicate: #Predicate { $0.uid == uid })).isEmpty else {
            throw Problem.message("That preparation ID is already used by a sermon")
        }
        // Use the normal note validator before inserting any part of this atomic preparation.
        let body = try actions.checkBody(input.body)
        let session = SermonSession(uid: uid, title: input.title.isEmpty ? "Preparing for Sunday · " + input.on : input.title)
        session.speaker = input.speaker; session.mainPassage = input.passage
        // A planned Sunday is not a sermon heard: never stamp heldOn from the planned day.
        let note = Note(uid: pageUID, anchor: SermonRecord.anchor(uid))
        note.title = SundayPreparation.pageTitle
        isolated.insert(session); isolated.insert(note)
        isolated.insert(NoteRevision(noteUID: note.uid, parentUID: nil, body: body, device: device))
        isolated.insert(SermonEntry(sermonUID: uid, noteUID: note.uid, part: "study"))
        actions.log("sunday-prepared", note.uid, input.on)
        try savePrayerChanges()
        return try savedStudyNote(pageUID)
        }
    }

    /// Public action results belong to the caller's context, so later edits save on that context.
    private func savedStudyNote(_ uid: String) throws -> Note {
        guard let note = NoteRows.resolved(try context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.uid == uid }))).first else {
            throw Problem.message("The note was saved, but couldn't be opened here yet. Check your saved notes before retrying.")
        }
        return note
    }

    func sundayPreparations() -> [SundayPreparation.Saved] {
        // Live sermons, one per uid and never a journal day (`sermons()`).
        let sessions = Dictionary(sermons().map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let dates = Dictionary(fetch(HistoryEvent.self).filter { $0.kind == "sunday-prepared" }
            .map { ($0.itemUID, $0.detail) }, uniquingKeysWith: { first, _ in first })
        return fetch(Note.self).filter { $0.deletedAt == nil && ($0.title == SundayPreparation.pageTitle || dates[$0.uid] != nil) }.compactMap { note in
            guard let uid = SermonRecord.sermonUID(of: note.resource), let sermon = sessions[uid] else { return nil }
            let writtenDate = body(note).split(separator: "\n").first { $0.hasPrefix("Planned for: ") }.map { String($0.dropFirst(13)) } ?? ""
            let date = (try? Self.checkPrayerDay(writtenDate)) != nil ? writtenDate : dates[note.uid] ?? ""
            return SundayPreparation.Saved(id: note.uid, note: note, sermon: sermon, plannedOn: date, passage: sermon.mainPassage)
        }.sorted { ($0.plannedOn, $0.id) > ($1.plannedOn, $1.id) }
    }

    @discardableResult
    func respondToStudy(_ anchor: Anchor, words: String, purpose: QuestionPurpose) throws -> Note {
        try requireHistoryNow()

        guard purpose == .prayer || purpose == .action, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem.message("Write a prayer response or a practical action")
        }
        let isolated = ModelContext(context.container)
        let note = try StudyActions(context: isolated, device: device).newNote(anchor, body: StudyResponse.body(words, purpose: purpose),
                           title: purpose == .prayer ? "Respond in prayer" : "Carry into practice")
        return try savedStudyNote(note.uid)
    }
}
