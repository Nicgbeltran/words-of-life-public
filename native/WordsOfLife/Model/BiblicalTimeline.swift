import Foundation

/// Interactive offline Biblical Timeline built from Theographic Bible Metadata (`people.sqlite3`,
/// CC BY-SA 4.0) via 4 batch indexed queries run off the main actor (Wave 3, Decision 211).
enum BiblicalTimeline {
    enum Era: String, CaseIterable, Identifiable, Hashable, Sendable {
        case creationPatriarchs
        case exodusConquest
        case judges
        case unitedKingdom
        case dividedKingdom
        case exileReturn
        case gospels
        case earlyChurch

        var id: String { rawValue }

        var title: String {
            switch self {
            case .creationPatriarchs: "Creation & Patriarchs"
            case .exodusConquest: "Exodus & Conquest"
            case .judges: "Judges"
            case .unitedKingdom: "United Kingdom"
            case .dividedKingdom: "Divided Kingdom"
            case .exileReturn: "Exile & Return"
            case .gospels: "Gospels & Jesus"
            case .earlyChurch: "Early Church"
            }
        }

        var shortTitle: String {
            switch self {
            case .creationPatriarchs: "Patriarchs"
            case .exodusConquest: "Exodus"
            case .judges: "Judges"
            case .unitedKingdom: "United"
            case .dividedKingdom: "Divided"
            case .exileReturn: "Exile"
            case .gospels: "Gospels"
            case .earlyChurch: "Early Church"
            }
        }

        var spanLabel: String {
            switch self {
            case .creationPatriarchs: "Before 1800 BC"
            case .exodusConquest: "1800–1350 BC"
            case .judges: "1350–1050 BC"
            case .unitedKingdom: "1050–930 BC"
            case .dividedKingdom: "930–586 BC"
            case .exileReturn: "586–400 BC"
            case .gospels: "400 BC–AD 33"
            case .earlyChurch: "AD 33–100"
            }
        }

        var colorName: String {
            switch self {
            case .creationPatriarchs: "gold"
            case .exodusConquest: "orange"
            case .judges: "brown"
            case .unitedKingdom: "purple"
            case .dividedKingdom: "rose"
            case .exileReturn: "gray"
            case .gospels: "blue"
            case .earlyChurch: "green"
            }
        }

        /// Classifies an event's era using canonical book context first (so Pentecost in Acts 2 and
        /// Stephen in Acts 7 stay in Early Church even when dated AD 30–31, and Jeroboam I in 1 Kings 12
        /// stays in Divided Kingdom), falling back to Theographic astronomical year when no book hint applies.
        nonisolated static func classify(year: Int?, bookHint: String? = nil) -> Era {
            if let b = bookHint {
                switch b {
                case "Genesis", "Job": return .creationPatriarchs
                case "Exodus", "Leviticus", "Numbers", "Deuteronomy", "Joshua": return .exodusConquest
                case "Judges", "Ruth": return .judges
                case "1 Samuel", "2 Samuel", "1 Chronicles": return .unitedKingdom
                case "1 Kings":
                    // 1 Kings 1–11 (Solomon) is United Kingdom; 1 Kings 12+ (Jeroboam/Rehoboam) is Divided Kingdom.
                    if let y = year, y < -975 { return .unitedKingdom }
                    return .dividedKingdom
                case "2 Kings", "2 Chronicles", "Isaiah", "Jeremiah", "Lamentations", "Hosea", "Joel", "Amos", "Obadiah", "Jonah", "Micah", "Nahum", "Habakkuk", "Zephaniah":
                    return .dividedKingdom
                case "Ezekiel", "Daniel", "Ezra", "Nehemiah", "Esther", "Haggai", "Zechariah", "Malachi":
                    return .exileReturn
                case "Matthew", "Mark", "Luke", "John":
                    return .gospels
                case "Acts", "Romans", "1 Corinthians", "2 Corinthians", "Galatians", "Ephesians", "Philippians",
                     "Colossians", "1 Thessalonians", "2 Thessalonians", "1 Timothy", "2 Timothy", "Titus", "Philemon",
                     "Hebrews", "James", "1 Peter", "2 Peter", "1 John", "2 John", "3 John", "Jude", "Revelation":
                    return .earlyChurch
                default:
                    break
                }
            }
            if let y = year {
                switch y {
                case ..<(-1799): return .creationPatriarchs
                case -1799 ..< -1349: return .exodusConquest
                case -1349 ..< -1049: return .judges
                case -1049 ..< -975: return .unitedKingdom
                case -975 ..< -585: return .dividedKingdom
                case -585 ..< -399: return .exileReturn
                case -399 ... 30: return .gospels
                default: return .earlyChurch
                }
            }
            return .creationPatriarchs
        }
    }

    struct VerseRef: Identifiable, Hashable, Sendable {
        var book: String
        var chapter: Int
        var verse: Int
        var id: String { "\(book):\(chapter):\(verse)" }
        var label: String { "\(book) \(chapter):\(verse)" }
    }

    struct NamedEntity: Identifiable, Hashable, Sendable {
        var id: String
        var name: String
        var kind: ReferenceData.Item.Kind
    }

    struct Event: Identifiable, Hashable, Sendable {
        var id: String
        var title: String
        var startYear: Int?
        var approximate: Bool
        var duration: String
        var sortKey: Double
        var era: Era
        var participants: [NamedEntity]
        var locations: [NamedEntity]
        var verses: [VerseRef]
        var chapters: Set<String>

        var dateLabel: String {
            guard let y = startYear else { return "Date uncertain" }
            return (approximate ? "c. " : "") + BiblicalTimeline.formatAstronomicalYear(y)
        }
    }

    /// Formats Theographic astronomical years consistently with `ReferenceData.year`:
    /// `0` -> `1 BC`, `-1000` -> `1001 BC`, `30` -> `AD 30`.
    nonisolated static func formatAstronomicalYear(_ year: Int) -> String {
        if year <= 0 {
            return "\(1 - year) BC"
        }
        return "AD \(year)"
    }

    /// Loads all Theographic events, participants, locations, and Scripture mentions from `people.sqlite3`
    /// in 4 indexed SQLite queries with zero N+1 round-trips. Safe to run off the main actor.
    nonisolated static func loadAll(reference: ReferenceData) -> (events: [Event], attribution: String) {
        guard reference.hasPeople else { return ([], "") }

        var peopleNames: [String: String] = [:]
        reference.queryPeople("SELECT id, display FROM people") { r in
            peopleNames[r.text(0)] = r.text(1)
        }

        var placeNames: [String: String] = [:]
        reference.queryPeople("SELECT id, display FROM places") { r in
            placeNames[r.text(0)] = r.text(1)
        }

        var mentionsByEvent: [String: [VerseRef]] = [:]
        var chaptersByEvent: [String: Set<String>] = [:]
        reference.queryPeople("SELECT ident, book, chapter, verse FROM mentions WHERE kind='event' ORDER BY rowid") { r in
            let id = r.text(0)
            let b = r.text(1), c = r.int(2), v = r.int(3)
            chaptersByEvent[id, default: []].insert("\(b)|\(c)")
            if (mentionsByEvent[id]?.count ?? 0) < 12 {
                mentionsByEvent[id, default: []].append(VerseRef(book: b, chapter: c, verse: v))
            }
        }

        var attribution = ""
        reference.queryPeople("SELECT attribution FROM source LIMIT 1") { r in
            attribution = r.text(0)
        }

        let decoder = JSONDecoder()
        func decodeIDs(_ json: String) -> [String] {
            guard !json.isEmpty, json != "[]" else { return [] }
            return (try? decoder.decode([String].self, from: Data(json.utf8))) ?? []
        }

        var events: [Event] = []
        reference.queryPeople("SELECT id, title, start, approximate, duration, sort_key, participants, locations FROM events ORDER BY sort_key, start, title") { r in
            let id = r.text(0)
            let title = r.text(1).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            let startYear = r.optionalInt(2)
            let approx = r.int(3) != 0
            let duration = r.text(4).trimmingCharacters(in: .whitespacesAndNewlines)
            let sortKey = r.double(5)
            let pIDs = decodeIDs(r.text(6))
            let lIDs = decodeIDs(r.text(7))

            let participants = pIDs.compactMap { pid -> NamedEntity? in
                guard let name = peopleNames[pid], !name.isEmpty else { return nil }
                return NamedEntity(id: pid, name: name, kind: .person)
            }
            let locations = lIDs.compactMap { lid -> NamedEntity? in
                guard let name = placeNames[lid], !name.isEmpty else { return nil }
                return NamedEntity(id: lid, name: name, kind: .place)
            }
            let verses = mentionsByEvent[id] ?? []
            let chapters = chaptersByEvent[id] ?? []
            let era = Era.classify(year: startYear, bookHint: verses.first?.book)

            events.append(Event(
                id: id,
                title: title,
                startYear: startYear,
                approximate: approx,
                duration: duration,
                sortKey: sortKey,
                era: era,
                participants: participants,
                locations: locations,
                verses: verses,
                chapters: chapters
            ))
        }

        return (events, attribution)
    }

    /// Returns events linked to the specified Bible chapter, preserving chronological order.
    nonisolated static func events(inBook book: String, chapter: Int, among all: [Event]) -> [Event] {
        let key = "\(book)|\(chapter)"
        return all.filter { $0.chapters.contains(key) }
    }

    /// Filters events by optional era and search text (matching title, date, participant, location, or book).
    nonisolated static func filter(_ all: [Event], era: Era?, query: String) -> [Event] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if era == nil && q.isEmpty { return all }
        if q.isEmpty, let era { return all.filter { $0.era == era } }
        return all.filter { event in
            if let era, event.era != era { return false }
            if event.title.localizedStandardContains(q) { return true }
            if event.dateLabel.localizedStandardContains(q) { return true }
            if event.participants.contains(where: { $0.name.localizedStandardContains(q) }) { return true }
            if event.locations.contains(where: { $0.name.localizedStandardContains(q) }) { return true }
            if event.verses.contains(where: { $0.label.localizedStandardContains(q) }) { return true }
            return false
        }
    }
}
