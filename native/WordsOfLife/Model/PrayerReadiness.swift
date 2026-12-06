import Foundation
import Observation
import SwiftData

struct PrayerAvailability: Equatable, Sendable {
    var requests = 0
    var hasHand = false
    var unresolvedEntries = 0
    var incompleteRequests = 0
    var missingSources = 0
    var missingDrawings = 0
    var missingSourceRevisions = 0
    var checking = false
    var failure: String?

    var item: Readiness.Item {
        if checking { return .init(id: "prayer", title: "Checking prayer availability", detail: "Wait for the local check before relying on offline access.", state: .waiting) }
        if let failure { return .init(id: "prayer", title: "Prayer availability could not be checked", detail: failure, state: .problem) }
        var details = ["\(requests) requests are readable on this device."]
        details.append(hasHand ? "The saved prayer hand is here and opens offline." : "No saved hand for the prayer day is here. Open Prayer before going offline.")
        if incompleteRequests > 0 { details.append("\(incompleteRequests) requests are missing their local writing or metadata.") }
        if unresolvedEntries > 0 { details.append("\(unresolvedEntries) saved hand entries have no local request.") }
        if missingSources > 0 { details.append("\(missingSources) linked source notes are not here; saved request writing is kept.") }
        if missingDrawings > 0 { details.append("\(missingDrawings) source drawings are missing or unreadable on this device.") }
        if missingSourceRevisions > 0 { details.append("\(missingSourceRevisions) linked source notes have no readable local revision.") }
        details.append("Local availability does not establish upload, download, or delivery to another device.")
        let ready = hasHand && unresolvedEntries == 0 && incompleteRequests == 0 && missingDrawings == 0 && missingSources == 0 && missingSourceRevisions == 0
        return .init(id: "prayer", title: ready
                     ? "Prayer is available offline" : "Some prayer context is not here", detail: details.joined(separator: " "),
                     state: ready ? .ready : .waiting)
    }

    struct Captured: Sendable {
        var availability: PrayerAvailability
        var zone: String
        var day: String
        var sourceNotes: Set<String>
        var wantedDrawings: Set<String>
        var drawings: [String: Data]
        func validated() -> PrayerAvailability {
            var value = availability
            let readable = Set(drawings.compactMap { uid, bytes in
                (try? DrawingFormat.checked(DrawingFormat.decode(bytes))) != nil ? uid : nil
            })
            value.missingDrawings = wantedDrawings.subtracting(readable).count
            return value
        }
    }

    /// Capture only SwiftData metadata and required immutable bytes on the context's
    /// actor. Validation/JSON decoding runs on a worker in the normal cache path.
    @MainActor static func capture(_ actions: StudyActions, at date: Date) throws -> Captured {
        // Readiness must never deal or set up a prayer day; use checked, read-only fetches.
        let settingsRows = try actions.context.fetch(FetchDescriptor<PrayerSettings>())
        var settings = Prayers.settings(settingsRows)
        if settingsRows.isEmpty { settings.timeZoneID = TimeZone.current.identifier }
        guard let day = PrayerDealer.day(for: date, timeZoneID: settings.timeZoneID) else {
            throw StudyActions.Problem.message("Choose a valid shared prayer time zone on Prayer.")
        }
        let projection = try PrayerMergeProjection(actions)
        let flags = try Questions.resolvedFlags(actions.context.fetch(FetchDescriptor<QuestionFlag>()))
            .filter { flag in
                guard flag.purposeKind == .prayer, flag.removedAt == nil else { return false }
                return try projection.canonical(flag.uid) == flag.uid
            }
        let details = Prayers.details(try actions.context.fetch(FetchDescriptor<PrayerDetails>())).values.filter { $0.removedAt == nil }
        let liveUIDs = Set(flags.map(\.uid))
        let personCards = try actions.readablePersonPrayerCards()
        let detailsByUID = Dictionary(uniqueKeysWithValues: details.map { ($0.uid, $0) })
        let incomplete = flags.filter { $0.kind == "request" && (detailsByUID[$0.uid]?.body.isEmpty != false) }.count
        let sourceNotes = Set(flags.filter { !$0.noteUID.isEmpty }.map(\.noteUID))
        let noteIDs = Array(sourceNotes)
        let notes = Set(NoteRows.resolved(try actions.context.fetch(FetchDescriptor<Note>(predicate: #Predicate { noteIDs.contains($0.uid) }))).filter { $0.deletedAt == nil }.map(\.uid))
        let revisions = try actions.context.fetch(FetchDescriptor<NoteRevision>(predicate: #Predicate { noteIDs.contains($0.noteUID) }))
        let bodies = Dictionary(grouping: revisions, by: \.noteUID)
            .compactMapValues { StudyActions.heads(among: $0).first?.body }
        var wanted = Set(flags.filter { $0.kind == "ink" && !$0.drawingUID.isEmpty }.map(\.drawingUID))
        for body in bodies.values { wanted.formUnion(DrawingFormat.references(in: body)) }
        let drawingIDs = Array(wanted)
        let required = try actions.context.fetch(FetchDescriptor<Drawing>(predicate: #Predicate { drawingIDs.contains($0.uid) }))
        var drawings: [String: Data] = [:]
        for drawing in required {
            if let bytes = actions.drawingBytes(drawing) { drawings[drawing.uid] = bytes }
        }
        let key = day.key
        let hands = try actions.context.fetch(FetchDescriptor<PrayerHand>(predicate: #Predicate { $0.on == key }))
            .filter { $0.removedAt == nil }
        let winner = PrayerDealer.winningHand(hands, candidateUID: \.candidateUID)
        let entries = try winner.map { try actions.resolvedPrayerHandEntries($0) } ?? []
        let availableTargets = liveUIDs.union(personCards.keys)
        let unresolved = try entries.filter { entry in
            guard let uid = entry.prayerUID else { return true }
            return !availableTargets.contains(try projection.canonical(uid))
        }.count
        let availability = PrayerAvailability(requests: max(0, liveUIDs.count - incomplete), hasHand: winner != nil,
                     unresolvedEntries: unresolved,
                     incompleteRequests: incomplete, missingSources: Set(flags.filter { !$0.noteUID.isEmpty && !notes.contains($0.noteUID) }.map(\.noteUID)).count,
                     missingSourceRevisions: notes.subtracting(Set(bodies.keys)).count)
        return Captured(availability: availability, zone: settings.timeZoneID, day: day.key,
                        sourceNotes: sourceNotes, wantedDrawings: wanted, drawings: drawings)
    }

    /// Synchronous logic-test probe; views never invoke this scan.
    @MainActor static func scan(_ actions: StudyActions, at date: Date) -> PrayerAvailability {
        do { return try capture(actions, at: date).validated() }
        catch { return .init(failure: "The local prayer records or saved hand could not be read. Retry before relying on offline access.") }
    }
}

enum PrayerDayWords {
    static func label(day: String, zone: String, localDay: String) -> String {
        let label = "Prayer day: \(day) · \(zone)"
        return day == localDay ? label : label + ". Today is \(localDay) on this device; Prayer keeps its chosen time zone when you travel."
    }
}


@MainActor @Observable
final class PrayerAvailabilityCache {
    private(set) var snapshot = PrayerAvailability(checking: true)
    private(set) var loads = 0
    @ObservationIgnored private var revision: Int?
    @ObservationIgnored private var zone: String?
    @ObservationIgnored private var day: String?
    @ObservationIgnored private var sourceNotes: Set<String>?
    @ObservationIgnored private var wantedDrawings: Set<String>?
    @ObservationIgnored private var generation = 0

    func affects(_ models: [any PersistentModel]) -> Bool {
        models.contains { model in
            if let drawing = model as? Drawing { return wantedDrawings?.contains(drawing.uid) ?? true }
            if let note = model as? Note { return sourceNotes?.contains(note.uid) ?? true }
            if let words = model as? NoteRevision { return sourceNotes?.contains(words.noteUID) ?? true }
            return PrayerInvalidation.affectsPrayer([model.persistentModelID.entityName])
        }
    }

    func load(_ actions: StudyActions, revision: Int, at date: Date) async {
        if self.revision == revision, let zone,
           PrayerDealer.day(for: date, timeZoneID: zone)?.key == day { return }
        generation += 1
        let expected = generation
        loads += 1
        do {
            let captured = try PrayerAvailability.capture(actions, at: date)
            self.revision = revision; zone = captured.zone; day = captured.day
            sourceNotes = captured.sourceNotes; wantedDrawings = captured.wantedDrawings
            snapshot = PrayerAvailability(checking: true)
            let value = await Task.detached(priority: .utility) { captured.validated() }.value
            guard generation == expected else { return }
            snapshot = value
        } catch {
            self.revision = nil
            snapshot = .init(failure: "The local prayer records or saved hand could not be read. Retry before relying on offline access.")
        }
    }
}

extension AppModel {
    /// A render-time read is a plain observable value: no store fetch, byte access or
    /// cache mutation. Lifecycle/task/save hooks perform the check outside rendering.
    func prayerOfflineAvailability() -> PrayerAvailability { pulse.prayerAvailability.snapshot }
    func loadPrayerAvailability(at date: Date = .now) async {
        await pulse.prayerAvailability.load(actions, revision: pulse.prayerAvailabilityRevision, at: prayerClockDate(date))
    }
}
