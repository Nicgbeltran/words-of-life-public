import Foundation
import SwiftData

/// Source availability is separate from saved request words, answers and prayer evidence.
enum PrayerSourceState: Equatable {
    case standalone, attached, edited, trashed, arriving, detached, drawingArriving

    static func resolve(kind: PrayerItem.Kind, hasSourceID: Bool, noteHere: Bool, trashed: Bool,
                        matches: Bool, drawingHere: Bool = true, wordsHere: Bool = true) -> Self {
        if kind == .request { return .standalone }
        if !hasSourceID { return .detached }
        if !noteHere { return .arriving }
        if trashed { return .trashed }
        if !wordsHere { return .arriving }
        if !matches { return .edited }
        if kind == .ink && !drawingHere { return .drawingArriving }
        return .attached
    }

    var explanation: String? {
        switch self {
        case .standalone: return nil
        case .attached: return nil
        case .edited: return "The source line or handwriting mark changed. Your saved request words and history are kept."
        case .trashed: return "The source note is in Trash. Your saved request words and history are kept."
        case .arriving: return "The source note is not on this device. It may still be arriving from iCloud; its words cannot be compared yet."
        case .detached: return "This prayer has no source note attached. Its saved words and history are kept."
        case .drawingArriving: return "The marked drawing is not readable on this device yet. Its link and saved request are kept."
        }
    }
}

struct PrayerDetachedSource: Codable {
    let noteUID: String
    let sourceWords: String
}

struct PrayerSourceSnapshot {
    var state: PrayerSourceState
    var note: Note?
    var currentLines: [String]

    var offersRevision: Bool { state != .standalone }
    var comparisonExplanation: String? {
        state == .edited && currentLines.isEmpty ? "The source no longer contains a current prayer line or the marked drawing. Your saved request can still be revised." : nil
    }
}

extension StudyActions {
    func prayerSource(_ item: PrayerItem) throws -> PrayerSourceSnapshot {
        try requireHistoryNow()

        let prayerUID = item.id
        let detached = try context.fetch(FetchDescriptor<HistoryEvent>(predicate: #Predicate {
            $0.itemUID == prayerUID && $0.kind == "prayer-kept-separate"
        })).sorted { ($0.at, $0.uid) > ($1.at, $1.uid) }.first
        let old = detached.flatMap { try? JSONDecoder().decode(PrayerDetachedSource.self, from: Data($0.detail.utf8)) }
        let attachedUID = item.flag?.noteUID ?? item.note?.uid ?? ""
        let noteUID = attachedUID.isEmpty ? old?.noteUID ?? "" : attachedUID
        let note = NoteRows.resolved(try context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.uid == noteUID }))).first
        let revisions = try context.fetch(FetchDescriptor<NoteRevision>(predicate: #Predicate { $0.noteUID == noteUID }))
        let body = Self.heads(among: revisions).first?.body ?? ""
        let lines = body.split(separator: "\n").compactMap(Questions.typedLine).filter { $0.purpose == .prayer }.map(\.text)
        let matches = item.kind == .typed ? lines.contains { Questions.fold($0) == Questions.fold(item.text) }
            : DrawingFormat.references(in: body).contains(item.drawingUID ?? "")
        let state: PrayerSourceState = item.kind == .request && detached != nil ? .detached : PrayerSourceState.resolve(kind: item.kind, hasSourceID: !noteUID.isEmpty, noteHere: note != nil,
                                             trashed: note?.deletedAt != nil, matches: matches,
                                             drawingHere: item.drawingUID.flatMap(drawing) != nil, wordsHere: !revisions.isEmpty)
        return .init(state: state, note: note, currentLines: lines)
    }

    /// Unenrolled sources remain findable even after association created a companion record.
    static func notePrayersOutsideRotation(_ items: [PrayerItem], route: PrayerRoute? = nil) -> [PrayerItem] {
        items.filter { !$0.isRemoved && !$0.isAnswered && !$0.isResting && $0.kind != .request && $0.details?.dailyEnabled != true
            && (route == nil || route?.matches(prayerUID: $0.id, personUID: $0.details?.personUID) == true) }
            .sorted { ($0.since, $0.id) > ($1.since, $1.id) }
    }
}
