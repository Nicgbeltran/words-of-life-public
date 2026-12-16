import Foundation
import SwiftData

// The sermons the author hears and writes about (docs/native-plan.md, decision 51; ideas 9, 27–29,
// 33, 35 of docs/newcomer-walkthrough.md). Not the reference library's sermons: Sermons.swift and
// SermonViews.swift are Spurgeon's, read only. These are his own records, in the synced study.
//
// - A `SermonSession` is the sermon: title, speaker, the day, its main passage and the translation
//   the speaker reads from (a label only; NASB95 stays the study text).
// - Its pages are ordinary `Note`s whose anchor is the sermon itself (resource `session:<uid>`, no
//   Scripture words), so revisions, drawings, Trash, Drafts, tags, notebooks and search come with
//   them, and every Bible query (which filters `resource == "NASB95"`) leaves them out. A sermon can
//   start before any verse is chosen.
// - A `SermonEntry` puts a note in a sermon (a page of it, or a note on Scripture or a book that
//   belongs to it too): its part (Sermon capture, My study, Discussion), its kind (a note, or a
//   numbered main point of the outline) and its order. A page belongs to its sermon by its anchor
//   even before its entry arrives by sync.
// - A `SermonPassage` is a passage the sermon cited, in order: a reference, never a quotation.
//
// CloudKit's rules (decision 5): records refer to each other by uid, every attribute has a default,
// typed words are encrypted. Removing only tombstones; nothing here is ever deleted for good.

/// A sermon heard (or a talk or lesson): its own record. Moving it to Trash only tombstones it;
/// its pages and everything in it stay.
@Model
final class SermonSession {
    #Index<SermonSession>([\.uid], [\.deletedAt])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    @Attribute(.allowsCloudEncryption) var title: String = ""
    @Attribute(.allowsCloudEncryption) var speaker: String = ""
    /// The day it was preached, a local calendar day "yyyy-MM-dd" (as Daily's days); nil when not given.
    var heldOn: String?
    /// The first scroll opening fills this once; the displayed start also considers the first piece.
    var startedAt: Date? = nil
    /// The main passage, as PassageRef's fields; `passageBook` "" for none yet.
    var passageBook: String = ""
    var passageChapter: Int = 0
    var passageVerse: Int?
    var passageEndChapter: Int?
    var passageEndVerse: Int?
    /// The translation the speaker reads from ("ESV"): a label only. Scripture is never filled from it.
    @Attribute(.allowsCloudEncryption) var speakerReads: String = ""
    var createdAt: Date = Date.now
    /// Changed with any change to the sermon, its passages or what's in it (for the lists).
    var updatedAt: Date = Date.now
    /// In Trash; restorable.
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), title: String = "") {
        self.uid = uid
        self.title = title
    }

    var mainPassage: PassageRef? {
        get {
            passageBook.isEmpty ? nil : PassageRef(book: passageBook, chapter: passageChapter, verse: passageVerse,
                                                   endChapter: passageEndChapter, endVerse: passageEndVerse)
        }
        set {
            passageBook = newValue?.book ?? ""
            passageChapter = newValue?.chapter ?? 0
            passageVerse = newValue?.verse
            passageEndChapter = newValue?.endChapter
            passageEndVerse = newValue?.endVerse
        }
    }

    /// The resource of its pages' anchors.
    var resource: String { SermonRecord.resource(uid) }

    /// Its title, or "Sermon, 5 October 2026" (or "Sermon") while it has none. A journal day
    /// (JournalDays.swift) has no title: it is named for its day, "Journal, 2 December 2026".
    var displayTitle: String {
        if isJournalDay { return JournalDays.title(journalDay) }
        return title.isEmpty ? SermonRecord.untitled(heldOn) : title
    }
}

/// A passage a sermon cited (idea 29), in the sermon's order. Removing one tombstones it.
@Model
final class SermonPassage {
    #Index<SermonPassage>([\.sermonUID], [\.uid])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var sermonUID: String = ""
    /// PassageRef's fields.
    var book: String = ""
    var chapter: Int = 0
    var verse: Int?
    var endChapter: Int?
    var endVerse: Int?
    /// Its place in the list: a move goes between its new neighbours, so it changes one record.
    var position: Double = 0
    /// The note it was cited from, if any.
    var noteUID: String?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var citedAt: Date?
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), sermonUID: String, passage: PassageRef, position: Double) {
        self.uid = uid
        self.sermonUID = sermonUID
        self.position = position
        self.passage = passage
    }

    var passage: PassageRef {
        get { PassageRef(book: book, chapter: chapter, verse: verse, endChapter: endChapter, endVerse: endVerse) }
        set { book = newValue.book; chapter = newValue.chapter; verse = newValue.verse; endChapter = newValue.endChapter; endVerse = newValue.endVerse }
    }

    var label: String { passage.formatted }
}

/// A note in a sermon: one of its pages, or a note on Scripture or a book that belongs to it as
/// well. `uid` is "<sermon>/<note>", so putting it in again brings back the same record (as
/// Filing's). Taking it out tombstones the entry; the note is untouched.
@Model
final class SermonEntry {
    #Index<SermonEntry>([\.sermonUID], [\.noteUID], [\.uid])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var sermonUID: String = ""
    var noteUID: String = ""
    /// "capture" (Sermon capture), "study" (My study) or "discussion" (Discussion): idea 35.
    var part: String = "capture"
    /// "note", or "point": a numbered main point of the sermon's outline (idea 28).
    var kind: String = "note"
    /// Its order within its part.
    var position: Double = 0
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(sermonUID: String, noteUID: String, part: String = "capture", kind: String = "note", position: Double = 0) {
        self.uid = "\(sermonUID)/\(noteUID)"
        self.sermonUID = sermonUID
        self.noteUID = noteUID
        self.part = part
        self.kind = kind
        self.position = position
    }
}

enum SermonRecord {
    /// The start of a sermon page's anchor resource. Not "sermon:", which is one letter from
    /// Spurgeon's "sermons:spurgeon" (Reading.Kind.sermons).
    static let prefix = "session:"
    static func resource(_ uid: String) -> String { prefix + uid }
    static func isPage(_ resource: String) -> Bool { resource.hasPrefix(prefix) }
    static func sermonUID(of resource: String) -> String? { isPage(resource) ? String(resource.dropFirst(prefix.count)) : nil }

    /// A page's anchor: the sermon itself, page 1, no words. Shaped as a book's first page so every
    /// check of an anchor's numbers holds; there is no Scripture in it to check.
    static func anchor(_ sermonUID: String) -> Anchor {
        Anchor(resource: resource(sermonUID), book: "", chapter: 1, start: 1, end: 1, sourceHash: "", quote: "",
               startOffset: 0, endOffset: 0)
    }

    /// The parts of a sermon page (idea 35), in the order they show.
    static let parts = ["capture", "study", "discussion"]
    static let partNames = ["capture": "Sermon capture", "study": "My study", "discussion": "Discussion"]
    /// What an entry is: a note, or a main point of the outline (idea 28).
    static let kinds = ["note", "point"]

    static let titleLimit = 200, speakerLimit = 120, translationLimit = 60
    static let mostPassages = 300

    private static let formatterLock = NSLock()
    private static let untitledFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMMM yyyy"
        return f
    }()
    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEE d MMM yyyy"
        return f
    }()
    private static let longDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEEE d MMMM yyyy"
        return f
    }()

    static func untitled(_ day: String?) -> String {
        guard let day, let date = Day.date(day) else { return "Sermon" }
        formatterLock.lock(); defer { formatterLock.unlock() }
        return "Sermon, " + untitledFormatter.string(from: date)
    }

    /// A day as the app keeps days ("2026-10-05"), checked: nil for anything else.
    static func day(_ text: String) -> String? {
        guard let date = Day.date(text), Day.string(date) == text else { return nil }
        return text
    }

    /// The day as a sermon's card shows it, first (idea 59): "Sun 5 Oct 2026", or "Sunday 5
    /// October 2026" when `long`; nil without a day.
    static func dayLabel(_ day: String?, long: Bool = false) -> String? {
        guard let day, let date = Day.date(day) else { return nil }
        formatterLock.lock(); defer { formatterLock.unlock() }
        return (long ? longDayFormatter : shortDayFormatter).string(from: date)
    }

    /// Everything a day can be searched by (idea 53): "2026-10-05", "Sunday 5 October 2026", "Sun 5 Oct 2026".
    static func dayWords(_ day: String?) -> String {
        guard let day else { return "" }
        return [day, dayLabel(day, long: true), dayLabel(day)].compactMap { $0 }.joined(separator: " ")
    }

    /// The main points' numbers (idea 28), by note: 1, 2, 3… in each part, in its order.
    static func pointNumbers(_ items: [SermonItem]) -> [String: Int] {
        var numbers: [String: Int] = [:], counts: [String: Int] = [:]
        for item in items where item.kind == "point" {
            counts[item.part, default: 0] += 1
            numbers[item.note.uid] = counts[item.part]
        }
        return numbers
    }

    /// A part's outline (idea 28): each main point with the notes after it, up to the next point.
    /// Notes before the first point make a section of their own, first.
    static func sections(_ items: [SermonItem]) -> [[SermonItem]] {
        var out: [[SermonItem]] = []
        for item in items {
            if item.kind == "point" || out.isEmpty { out.append([item]) } else { out[out.count - 1].append(item) }
        }
        return out
    }

    /// A part's notes after a main point's section moves `offset` sections (−1 up, 1 down) among the
    /// other points' sections, the notes before the first point staying first; nil when it can't move.
    static func movingSection(of noteUID: String, by offset: Int, in items: [SermonItem]) -> [SermonItem]? {
        var parts = sections(items)
        guard let at = parts.firstIndex(where: { $0.first?.note.uid == noteUID }), parts[at].first?.kind == "point" else { return nil }
        let first = parts.first?.first?.kind == "point" ? 0 : 1
        let to = at + offset
        guard to >= first, to < parts.count, to != at else { return nil }
        parts.swapAt(at, to)
        return parts.flatMap { $0 }
    }

    /// The order value for something put at `index` (0 first; nil or past the end: last) among
    /// `others`, which are in order and don't include it: halfway between its new neighbours. When
    /// they are too close to split, everything is numbered again first.
    static func place<T: AnyObject>(at index: Int?, among others: [T], _ position: ReferenceWritableKeyPath<T, Double>) -> Double {
        let at = min(max(index ?? others.count, 0), others.count)
        let before = at > 0 ? others[at - 1][keyPath: position] : nil
        let after = at < others.count ? others[at][keyPath: position] : nil
        switch (before, after) {
        case (nil, nil): return 0
        case (let b?, nil): return b + 1
        case (nil, let a?): return a - 1
        case (let b?, let a?):
            let middle = (b + a) / 2
            if middle > b && middle < a { return middle }
            for (i, item) in others.enumerated() { item[keyPath: position] = Double(i) }
            return Double(at) - 0.5
        }
    }

    // MARK: The archive (`sermon_study`, StudyExport)

    /// `sermons`: one row per uid (`everySession`; the import keeps one per uid, so two copies written
    /// out made export, restore, export differ). `starts`: a start for a row that has none, from another
    /// copy of its record (`sessionStarts`).
    @MainActor
    static func exportRows(sermons: [SermonSession], passages: [SermonPassage], entries: [SermonEntry],
                           starts: [String: Date] = [:]) -> [String: Any] {
        let iso = StudyExport.iso
        return [
            "sermons": sermons.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
                ["id": $0.uid, "title": $0.title, "speaker": $0.speaker, "held_on": $0.heldOn ?? NSNull(), "started_at": iso($0.startedAt ?? starts[$0.uid]),
                 "passage_book": $0.passageBook, "passage_chapter": $0.passageChapter, "passage_verse": $0.passageVerse ?? NSNull(),
                 "passage_end_chapter": $0.passageEndChapter ?? NSNull(), "passage_end_verse": $0.passageEndVerse ?? NSNull(),
                 "passage": $0.mainPassage?.formatted ?? NSNull(), "speaker_reads": $0.speakerReads,
                 "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt), "deleted_at": iso($0.deletedAt)] as [String: Any]
            },
            "passages": passages.sorted { ($0.sermonUID, $0.position, $0.createdAt, $0.uid) < ($1.sermonUID, $1.position, $1.createdAt, $1.uid) }.map {
                ["id": $0.uid, "sermon_id": $0.sermonUID, "book": $0.book, "chapter": $0.chapter, "verse": $0.verse ?? NSNull(),
                 "end_chapter": $0.endChapter ?? NSNull(), "end_verse": $0.endVerse ?? NSNull(), "reference": $0.label,
                 "position": $0.position, "note_id": $0.noteUID ?? NSNull(), "created_at": iso($0.createdAt), "cited_at": iso($0.citedAt),
                 "updated_at": iso($0.updatedAt), "removed_at": iso($0.removedAt)] as [String: Any]
            },
            "entries": entries.sorted { ($0.sermonUID, $0.part, $0.position, $0.uid) < ($1.sermonUID, $1.part, $1.position, $1.uid) }.map {
                ["id": $0.uid, "sermon_id": $0.sermonUID, "note_id": $0.noteUID, "part": $0.part, "kind": $0.kind,
                 "position": $0.position, "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt),
                 "removed_at": iso($0.removedAt)] as [String: Any]
            },
        ]
    }

    /// Sermons, their passages and entries from an archive's `sermon_study`, by ID; those here
    /// already are left alone. Returns how many records came in.
    @MainActor
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        func rows(_ key: String) -> [[String: Any]] { section[key] as? [[String: Any]] ?? [] }
        func existing<T: PersistentModel>(_ type: T.Type, _ uid: KeyPath<T, String>) throws -> Set<String> {
            Set(try context.fetch(FetchDescriptor<T>()).map { $0[keyPath: uid] })
        }
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
        func passage(_ r: [String: Any], _ p: String) -> PassageRef? {
            guard let book = r[p + "book"] as? String, !book.isEmpty, let chapter = r[p + "chapter"] as? Int, chapter >= 1 else { return nil }
            return PassageRef(book: book, chapter: chapter, verse: r[p + "verse"] as? Int, endChapter: r[p + "end_chapter"] as? Int,
                              endVerse: r[p + "end_verse"] as? Int)
        }
        var added = 0
        var have = try existing(SermonSession.self, \.uid)
        for r in rows("sermons") {
            guard let uid = r["id"] as? String, !uid.isEmpty else { continue }
            if have.contains(uid) {
                // Additive import can fill an absent start, but never clears or changes a start
                // already here. This is metadata adoption, not an additional sermon record.
                if let start = WebImport.date(r["started_at"]) {
                    for copy in try context.fetch(FetchDescriptor<SermonSession>(predicate: #Predicate { $0.uid == uid })) where copy.startedAt == nil {
                        copy.startedAt = start
                    }
                }
                continue
            }
            let s = SermonSession(uid: uid, title: r["title"] as? String ?? "")
            s.speaker = r["speaker"] as? String ?? ""
            s.heldOn = (r["held_on"] as? String).flatMap(day)
            s.startedAt = WebImport.date(r["started_at"])
            s.mainPassage = passage(r, "passage_")
            s.speakerReads = r["speaker_reads"] as? String ?? ""
            s.createdAt = WebImport.date(r["created_at"]) ?? .now
            s.updatedAt = WebImport.date(r["updated_at"]) ?? s.createdAt
            s.deletedAt = WebImport.date(r["deleted_at"])
            context.insert(s)
            have.insert(uid)
            added += 1
        }
        have = try existing(SermonPassage.self, \.uid)
        for r in rows("passages") {
            guard let uid = r["id"] as? String, !have.contains(uid), let sermon = r["sermon_id"] as? String, let ref = passage(r, "") else { continue }
            let p = SermonPassage(uid: uid, sermonUID: sermon, passage: ref, position: number(r["position"]))
            p.noteUID = r["note_id"] as? String
            p.citedAt = WebImport.date(r["cited_at"])
            p.createdAt = WebImport.date(r["created_at"]) ?? .now
            p.updatedAt = WebImport.date(r["updated_at"]) ?? p.createdAt
            p.removedAt = WebImport.date(r["removed_at"])
            context.insert(p)
            have.insert(uid)
            added += 1
        }
        have = try existing(SermonEntry.self, \.uid)
        for r in rows("entries") {
            guard let sermon = r["sermon_id"] as? String, let note = r["note_id"] as? String, !have.contains("\(sermon)/\(note)") else { continue }
            let part = r["part"] as? String ?? "capture", kind = r["kind"] as? String ?? "note"
            let e = SermonEntry(sermonUID: sermon, noteUID: note, part: parts.contains(part) ? part : "capture",
                                kind: kinds.contains(kind) ? kind : "note", position: number(r["position"]))
            e.createdAt = WebImport.date(r["created_at"]) ?? .now
            e.updatedAt = WebImport.date(r["updated_at"]) ?? e.createdAt
            e.removedAt = WebImport.date(r["removed_at"])
            context.insert(e)
            have.insert(e.uid)
            added += 1
        }
        return added
    }
}

/// A note in a sermon as the sermon page shows it: the note, its part and kind, and its entry
/// (nil for a page whose entry hasn't arrived by sync yet).
struct SermonItem {
    var note: Note
    var part: String
    var kind: String
    var entry: SermonEntry?
    /// One of the sermon's own pages (its anchor is the sermon), not a note on Scripture or a book.
    var isPage: Bool { SermonRecord.isPage(note.resource) }
}

extension StudyActions {
    // MARK: Reading

    /// Live sermons (or those in Trash), the latest day first, then the latest made. Never a journal
    /// day (JournalDays.swift): those are left out in the fetch itself, so nothing under Sermons I heard,
    /// the Sermon button, sermon search or After the sermon reads one, however many days the journal
    /// holds. One row per uid, its newest copy (`JournalDays.resolved`).
    func sermons(inTrash: Bool = false) -> [SermonSession] {
        let prefix = JournalDays.prefix
        var rows: [SermonSession]
        do {
            rows = try context.fetch(FetchDescriptor<SermonSession>(predicate: #Predicate<SermonSession> { !$0.uid.starts(with: prefix) }))
        } catch {
            // A store that can't answer that: every row, the journal's left out below. Slower, never a sermon missing.
            rows = fetch(SermonSession.self)
        }
        rows.removeAll { $0.isJournalDay }
        return JournalDays.onePerUID(rows).filter { ($0.deletedAt != nil) == inTrash }
            .sorted { ($0.heldOn ?? "", $0.createdAt, $0.uid) > ($1.heldOn ?? "", $1.createdAt, $1.uid) }
    }

    /// The record with this uid, a sermon or a journal day. Two devices may each have made one before
    /// they synced: the newest copy is the record everywhere (`JournalDays.resolved`), never whichever
    /// the store hands back first.
    func sermon(_ uid: String) -> SermonSession? {
        JournalDays.resolved(fetch(SermonSession.self, #Predicate<SermonSession> { $0.uid == uid }))
    }

    /// The passages a sermon cited, in order; the same passage once (two devices may each have
    /// cited it before they synced: the first stays).
    func passages(of sermon: SermonSession, removed: Bool = false, among supplied: [SermonPassage]? = nil) -> [SermonPassage] {
        let uid = sermon.uid
        var seen = Set<String>()
        let rows = supplied ?? fetch(SermonPassage.self, #Predicate { $0.sermonUID == uid })
        return rows
            .filter { ($0.removedAt != nil) == removed }
            .sorted { ($0.position, $0.createdAt, $0.uid) < ($1.position, $1.createdAt, $1.uid) }
            .filter { seen.insert($0.label).inserted }
    }

    /// Every entry of a sermon, taken out ones too, one per uid (the newest of any copies).
    private func allEntries(of sermonUID: String, among supplied: [SermonEntry]? = nil) -> [SermonEntry] {
        let all = supplied ?? fetch(SermonEntry.self, #Predicate { $0.sermonUID == sermonUID })
        return Array(Dictionary(all.map { ($0.uid, $0) }, uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 }).values)
    }

    private func entryCopies(_ sermonUID: String, _ noteUID: String) -> [SermonEntry] {
        let uid = "\(sermonUID)/\(noteUID)"
        return fetch(SermonEntry.self, #Predicate { $0.uid == uid })
    }

    /// The part a note's live entry puts it in (the newest of any copies); nil while it has none here.
    func entryPart(sermonUID: String, noteUID: String) -> String? {
        entryCopies(sermonUID, noteUID).filter { $0.removedAt == nil }.max { $0.updatedAt < $1.updatedAt }?.part
    }

    /// What's in a sermon, part by part (capture, study, discussion), each in order: the notes put
    /// in it and its own pages (a page whose entry hasn't arrived yet goes at the end of the capture).
    /// Notes in Trash only with `trashed`.
    func items(in sermon: SermonSession, trashed: Bool = false, among every: [Note]? = nil,
               entries suppliedEntries: [SermonEntry]? = nil,
               notesByUID: [String: Note]? = nil, notesByResource: [String: [Note]]? = nil) -> [SermonItem] {
        let resource = sermon.resource
        let entries = allEntries(of: sermon.uid, among: suppliedEntries).filter { $0.removedAt == nil }
        // `among`: every note, read once by a caller going through many sermons (the sidebar's cards,
        // lane speed-audit): a note fetch resolves every note's copies, so one per sermon was 20 of them.
        let pages = notesByResource?[resource] ?? every.map { $0.filter { $0.resource == resource } } ?? fetch(Note.self, #Predicate { $0.resource == resource })
        var notes = Dictionary(pages.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let known = notesByUID ?? every.map { Dictionary($0.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a }) }
        for e in entries where notes[e.noteUID] == nil { if let n = known?[e.noteUID] ?? note(e.noteUID) { notes[n.uid] = n } }
        let byNote = Dictionary(entries.map { ($0.noteUID, $0) }, uniquingKeysWith: { a, _ in a })
        func rank(_ part: String) -> Int { SermonRecord.parts.firstIndex(of: part) ?? SermonRecord.parts.count }
        let placed = entries.compactMap { e -> SermonItem? in
            guard let n = notes[e.noteUID], trashed || n.deletedAt == nil else { return nil }
            return SermonItem(note: n, part: e.part, kind: e.kind, entry: e)
        }.sorted { (rank($0.part), $0.entry!.position, $0.note.createdAt, $0.note.uid) < (rank($1.part), $1.entry!.position, $1.note.createdAt, $1.note.uid) }
        let waiting = pages.filter { byNote[$0.uid] == nil && (trashed || $0.deletedAt == nil) }.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
            .map { SermonItem(note: $0, part: "capture", kind: "note", entry: nil) }
        let capture = placed.filter { $0.part == "capture" } + waiting
        return capture + placed.filter { $0.part != "capture" }
    }

    /// The live sermons a note is in (its own sermon, for a page, and any it was put in). Never a
    /// journal day, which is no sermon.
    func sermons(holding note: Note) -> [SermonSession] {
        let noteUID = note.uid
        var uids = Set(fetch(SermonEntry.self, #Predicate { $0.noteUID == noteUID }).filter { $0.removedAt == nil }.map(\.sermonUID))
        if let own = SermonRecord.sermonUID(of: note.resource) { uids.insert(own) }
        return uids.filter { !JournalDays.isJournal($0) }.compactMap { sermon($0) }.filter { $0.deletedAt == nil }
            .sorted { ($0.heldOn ?? "", $0.createdAt) > ($1.heldOn ?? "", $1.createdAt) }
    }

    /// Live sermons whose title, speaker, day (as "2026-10-05" or "Sunday 5 October"), translation,
    /// main or cited passages match every word of `query` (any case); all of them for an empty one (idea 53).
    func sermons(matching query: String) -> [SermonSession] {
        let words = NoteFilter.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return sermons() }
        return sermons().filter { s in
            let text = NoteFilter.fold(([s.displayTitle, s.speaker, SermonRecord.dayWords(s.heldOn), s.speakerReads, s.mainPassage?.formatted ?? ""]
                                        + passages(of: s).map(\.label)).joined(separator: "\n"))
            return words.allSatisfy { text.contains($0) }
        }
    }

    // MARK: Checks

    private func line(_ value: String, limit: Int, what: String) throws -> String {
        let text = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.count <= limit else { throw Problem.message("Keep \(what) to \(limit) characters") }
        return text
    }

    private func checkedDay(_ value: String?) throws -> String? {
        guard let value, !value.isEmpty else { return nil }
        guard let day = SermonRecord.day(value) else { throw Problem.message("Give the sermon's day as 2026-10-05") }
        return day
    }

    /// A passage's shape: a book, a chapter, verses from 1, an end after the start. Its book and
    /// chapters are the reader's (References.parse, which the windows and ops use).
    private func checked(_ ref: PassageRef) throws -> PassageRef {
        let problem = Problem.message("“\(ref.formatted)” isn't a passage")
        guard !ref.book.isEmpty, ref.chapter >= 1, (ref.verse ?? 1) >= 1, (ref.endVerse ?? 1) >= 1 else { throw problem }
        if let end = ref.endChapter {
            guard end > ref.chapter else { throw problem }
        } else if let verse = ref.verse, let end = ref.endVerse, end < verse {
            throw problem
        }
        if ref.verse == nil, ref.endVerse != nil, ref.endChapter == nil { throw problem }
        return ref
    }

    private func checkedPart(_ part: String) throws -> String {
        guard SermonRecord.parts.contains(part) else { throw Problem.message("A sermon's parts are capture, study and discussion") }
        return part
    }

    private func checkedKind(_ kind: String) throws -> String {
        guard SermonRecord.kinds.contains(kind) else { throw Problem.message("A note in a sermon is a note or a point") }
        return kind
    }

    private func live(_ sermon: SermonSession) throws {
        guard sermon.deletedAt == nil else {
            throw Problem.message(sermon.isJournalDay ? "That journal day is in Trash. Restore it first." : "That sermon is in Trash. Restore it first.")
        }
    }

    // MARK: The sermon

    /// A new sermon, before any verse is chosen if need be (idea 9): everything optional.
    @discardableResult
    /// `startedAt`: the sermon begun on the scroll in the same save (the Sermon button opens its box at
    /// once): one save, which the leaf cache keeps through, where `startSermonScroll`'s second save of
    /// the same row dropped it (lane speed-audit-5).
    func startSermon(title: String = "", speaker: String = "", heldOn: String? = nil, passage: PassageRef? = nil,
                     speakerReads: String = "", startedAt: Date? = nil) throws -> SermonSession {
        try requireHistoryNow()

        let sermon = SermonSession(title: try line(title, limit: SermonRecord.titleLimit, what: "a sermon's title"))
        sermon.speaker = try line(speaker, limit: SermonRecord.speakerLimit, what: "the speaker's name")
        sermon.heldOn = try checkedDay(heldOn)
        sermon.mainPassage = try passage.map(checked)
        sermon.speakerReads = try line(speakerReads, limit: SermonRecord.translationLimit, what: "the translation's name")
        sermon.startedAt = startedAt
        context.insert(sermon)
        log("sermon-started", sermon.uid, sermon.displayTitle)
        let cache = LeafMigrationCache.of(context)
        cache.announceNewSermon(sermon)
        do { try context.save() } catch { cache.announcedSermon = nil; throw error }
        return sermon
    }

    /// Changes the fields given (nil: leave it). `heldOn: .some(nil)` clears the day.
    func editSermon(_ sermon: SermonSession, title: String? = nil, speaker: String? = nil, heldOn: String?? = nil,
                    speakerReads: String? = nil) throws {
        try requireHistoryNow()

        try live(sermon)
        // A journal day is named for its day: nothing of a sermon's head is its to change.
        if sermon.isJournalDay, title != nil || speaker != nil || heldOn != nil || speakerReads != nil {
            throw Problem.message("A journal day has no title, speaker, date or translation to change")
        }
        if let title { sermon.title = try line(title, limit: SermonRecord.titleLimit, what: "a sermon's title") }
        if let speaker { sermon.speaker = try line(speaker, limit: SermonRecord.speakerLimit, what: "the speaker's name") }
        if let heldOn { sermon.heldOn = try checkedDay(heldOn) }
        if let speakerReads { sermon.speakerReads = try line(speakerReads, limit: SermonRecord.translationLimit, what: "the translation's name") }
        sermon.updatedAt = .now
        log("sermon-changed", sermon.uid, sermon.displayTitle)
        try context.save()
    }

    /// The main passage (idea 64's return chip), or none. The one it replaces or clears stays the
    /// sermon's, cited first (setPassages).
    func setMainPassage(_ sermon: SermonSession, _ passage: PassageRef?) throws {
        try requireHistoryNow()

        try setPassages(sermon, main: passage, cited: [])
    }

    /// The sermon's passages as typed in its passage editor (lane sermon-passages): `main` its main
    /// passage (nil: none), `cited` cited after those cited already. The main passage it replaces
    /// or clears stays cited, first, so changing it loses nothing; unless it's cited already, or he
    /// took it off the list (it stays off). All or nothing: the sermon, each passage and the limit
    /// are checked before anything changes, then it's saved once, and an error leaves it as it was.
    func setPassages(_ sermon: SermonSession, main passage: PassageRef?, cited: [PassageRef]) throws {
        try requireHistoryNow()

        let plan = try passagePlan(sermon, main: passage, cited: cited)
        guard plan.replacing || !plan.adding.isEmpty else { return }
        // Anything else waiting unsaved in the study (ink whose own save failed) is saved first, so
        // a failed save rolls back these passages alone (the branch review; as StrokeOps does).
        try saveWaiting()
        do {
            if let keep = plan.keep { insertCitation(keep, in: sermon, at: 0) }
            if plan.replacing {
                sermon.mainPassage = plan.main
                try placeUnplacedSermonLeaf(sermon)
                log("sermon-passage", sermon.uid, plan.main?.formatted ?? "none")
            }
            for p in plan.adding { insertCitation(p, in: sermon, at: nil) }
            sermon.updatedAt = .now
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// What `setPassages` would do, checked and changing nothing: the main passage, the one it
    /// replaces kept cited (nil when it's cited already, taken off, or not replaced), the passages
    /// to cite, whether the main passage changes. Throws for a sermon in Trash, a passage that
    /// isn't one, or more than a sermon holds.
    func passagePlan(_ sermon: SermonSession, main passage: PassageRef?, cited: [PassageRef]) throws
        -> (main: PassageRef?, keep: PassageRef?, adding: [PassageRef], replacing: Bool) {
        try live(sermon)
        // A main passage is what puts a sermon's page on a chapter of the Bible. A journal day's page
        // is never there: it cites passages and has no main one (JournalDays.swift).
        if sermon.isJournalDay, passage != nil { throw Problem.message("A journal day has no main passage") }
        let main = try passage.map(checked), extra = try cited.map(checked)
        let old = sermon.mainPassage
        let labels = Set(passages(of: sermon).map(\.label))
        let takenOff = Set(passages(of: sermon, removed: true).map(\.label))
        let replacing = old?.formatted != main?.formatted
        let keep = old.flatMap { o in replacing && !labels.contains(o.formatted) && !takenOff.contains(o.formatted) ? o : nil }
        var adding: [PassageRef] = []
        for p in extra where p.formatted != main?.formatted && p.formatted != keep?.formatted && !labels.contains(p.formatted)
            && !adding.contains(where: { $0.formatted == p.formatted }) {
            adding.append(p)
        }
        guard labels.count + adding.count + (keep == nil ? 0 : 1) <= SermonRecord.mostPassages else {
            throw Problem.message("A sermon holds up to \(SermonRecord.mostPassages) passages")
        }
        return (main, keep, adding, replacing)
    }

    /// Trash (a tombstone: its pages and passages stay, and come back with it) or restore.
    func trash(_ sermon: SermonSession, restore: Bool = false) throws {
        try requireHistoryNow()

        sermon.deletedAt = restore ? nil : .now
        sermon.updatedAt = .now
        log(restore ? "sermon-restored" : "sermon-trashed", sermon.uid, sermon.displayTitle)
        try context.save()
    }

    // MARK: Cited passages (idea 29)

    /// Cites a passage at `index` (nil: last), without quoting it. Citing one that's cited already
    /// leaves it where it is; one removed comes back, at `index`.
    @discardableResult
    func cite(_ ref: PassageRef, in sermon: SermonSession, at index: Int? = nil, from noteUID: String? = nil) throws -> SermonPassage {
        try requireHistoryNow()

        try live(sermon)
        let passage = try checked(ref)
        let current = passages(of: sermon)
        if let same = current.first(where: { $0.label == passage.formatted }) {
            same.citedAt = .now; same.updatedAt = .now; sermon.updatedAt = .now
            try context.save()
            return same
        }
        guard current.count < SermonRecord.mostPassages else { throw Problem.message("A sermon holds up to \(SermonRecord.mostPassages) passages") }
        let cited = insertCitation(passage, in: sermon, at: index, from: noteUID)
        sermon.updatedAt = .now
        try context.save()
        return cited
    }

    /// A checked passage cited at `index` (nil: last), unsaved: one removed comes back.
    @discardableResult
    private func insertCitation(_ passage: PassageRef, in sermon: SermonSession, at index: Int?, from noteUID: String? = nil) -> SermonPassage {
        let current = passages(of: sermon)
        if let same = current.first(where: { $0.label == passage.formatted }) {
            same.citedAt = .now; same.updatedAt = .now
            return same
        }
        let position = SermonRecord.place(at: index, among: current, \.position)
        let cited: SermonPassage
        if let removed = passages(of: sermon, removed: true).first(where: { $0.label == passage.formatted }) {
            removed.removedAt = nil
            removed.position = position
            removed.updatedAt = .now
            cited = removed
        } else {
            cited = SermonPassage(sermonUID: sermon.uid, passage: passage, position: position)
            cited.noteUID = noteUID
            context.insert(cited)
        }
        cited.citedAt = .now
        // A journal day is begun by what he does on it, not by opening it: a passage cited counts, as
        // writing does (`beginJournalDay`), so the day is listed with its passage.
        if sermon.isJournalDay, sermon.startedAt == nil { sermon.startedAt = .now }
        log("sermon-cited", sermon.uid, passage.formatted)
        return cited
    }

    /// Takes a cited passage off the list (restorable), or puts it back where it was.
    func remove(_ passage: SermonPassage, restore: Bool = false) throws {
        try requireHistoryNow()

        if restore, let sermon = sermon(passage.sermonUID),
           passages(of: sermon).contains(where: { $0.label == passage.label && $0.uid != passage.uid }) {
            return  // cited again since
        }
        // Taken off, every live copy with its label goes (two devices may each have cited it,
        // replacing the same main passage before they synced): else the other copy showed again.
        let label = passage.label, sermonUID = passage.sermonUID
        let copies = restore ? [] : fetch(SermonPassage.self, #Predicate { $0.sermonUID == sermonUID })
            .filter { $0.removedAt == nil && $0.label == label && $0.uid != passage.uid }
        for p in [passage] + copies {
            p.removedAt = restore ? nil : .now
            p.updatedAt = .now
        }
        sermon(passage.sermonUID)?.updatedAt = .now
        log(restore ? "sermon-citation-restored" : "sermon-citation-removed", passage.sermonUID, passage.label)
        try context.save()
    }

    /// Moves a cited passage to `index` in the list (0 first).
    func move(_ passage: SermonPassage, to index: Int) throws {
        try requireHistoryNow()

        guard let sermon = sermon(passage.sermonUID) else { throw Problem.message("That sermon isn't here") }
        try live(sermon)
        passage.position = SermonRecord.place(at: index, among: passages(of: sermon).filter { $0.uid != passage.uid }, \.position)
        passage.updatedAt = .now
        sermon.updatedAt = .now
        log("sermon-citation-moved", sermon.uid, passage.label)
        try context.save()
    }

    // MARK: Notes in a sermon (ideas 27, 28, 35)

    /// A page written in the sermon (typed words, or a drawing's reference, as any note's body):
    /// a note on the sermon itself, put in `part` at `index` (nil: last). Its revisions, Trash and
    /// drafts are any note's. A `title` is checked with the words, before the page is made.
    @discardableResult
    func addPage(to sermon: SermonSession, body: String, part: String = "capture", kind: String = "note", at index: Int? = nil,
                 notebookUID: String? = nil, tags: [String] = [], draftUID: String? = nil, title: String = "") throws -> Note {
        try requireHistoryNow()

        try live(sermon)
        let part = try checkedPart(part), kind = try checkedKind(kind)
        let note = try newNote(SermonRecord.anchor(sermon.uid), body: body, notebookUID: notebookUID, tags: tags, draftUID: draftUID,
                               title: title)
        try put(note, in: sermon, part: part, kind: kind, at: index)
        return note
    }

    /// Puts a note in a sermon (a note on Scripture or a book belongs to it as well; a page of it
    /// changes its part, kind or place), at `index` in `part` (nil: last; where it is, if in that part already).
    @discardableResult
    func put(_ note: Note, in sermon: SermonSession, part: String = "capture", kind: String = "note", at index: Int? = nil) throws -> SermonEntry {
        try requireHistoryNow()

        try live(sermon)
        let part = try checkedPart(part), kind = try checkedKind(kind)
        guard note.deletedAt == nil else { throw Problem.message("The note is in Trash. Restore it first.") }
        let copies = entryCopies(sermon.uid, note.uid)
        let inPlace = copies.first { $0.removedAt == nil && $0.part == part }
        let position = inPlace != nil && index == nil ? inPlace!.position
            : SermonRecord.place(at: index, among: items(in: sermon).filter { $0.part == part && $0.note.uid != note.uid }.compactMap(\.entry), \.position)
        let entry = copies.first ?? {
            let e = SermonEntry(sermonUID: sermon.uid, noteUID: note.uid)
            context.insert(e)
            return e
        }()
        for e in copies + (copies.isEmpty ? [entry] : []) {
            e.part = part
            e.kind = kind
            e.position = position
            e.removedAt = nil
            e.updatedAt = .now
        }
        sermon.updatedAt = .now
        // A journal day is begun by what he does on it: words typed or a main point count, as writing and a
        // cited passage do, so the day is listed (the branch's data-safety review: it had a note and wasn't).
        if sermon.isJournalDay, sermon.startedAt == nil { sermon.startedAt = .now }
        log("sermon-note-put", note.uid, "\(sermon.displayTitle) · \(SermonRecord.partNames[part] ?? part)")
        try context.save()
        return entry
    }

    /// Takes a note out of a sermon (the note stays as it is). A page of the sermon can't leave it:
    /// move the page to Trash instead.
    func takeOut(_ note: Note, of sermon: SermonSession) throws {
        try requireHistoryNow()

        guard SermonRecord.sermonUID(of: note.resource) != sermon.uid else {
            throw Problem.message("This page was written in the sermon; move it to Trash instead")
        }
        let copies = entryCopies(sermon.uid, note.uid).filter { $0.removedAt == nil }
        guard !copies.isEmpty else { return }
        for e in copies {
            e.removedAt = .now
            e.updatedAt = .now
        }
        sermon.updatedAt = .now
        log("sermon-note-taken-out", note.uid, sermon.displayTitle)
        try context.save()
    }
}


extension SermonRecord {
    static func citedLabel(_ date: Date?, heldOn: String?, timeZone: TimeZone = .current) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        if formatter.string(from: date) == heldOn { formatter.dateFormat = "HH:mm" }
        else { formatter.dateFormat = "MMM d, yyyy" }
        return "cited " + formatter.string(from: date)
    }
}
