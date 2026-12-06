import Foundation
import SwiftData

struct PrayerImportSource: Equatable {
    struct Identity: Hashable {
        let path: String
        let fragment: String
    }

    var sourcePath: String
    var fragmentKey: String
    var contentHash: String

    init(sourcePath: String, fragmentKey: String, contentHash: String) {
        self.sourcePath = sourcePath.precomposedStringWithCanonicalMapping
        self.fragmentKey = fragmentKey.precomposedStringWithCanonicalMapping
        self.contentHash = contentHash.precomposedStringWithCanonicalMapping
    }

    var identity: Identity {
        Identity(path: sourcePath.precomposedStringWithCanonicalMapping, fragment: fragmentKey.precomposedStringWithCanonicalMapping)
    }

    func matches(_ path: String, _ fragment: String) -> Bool {
        identity == Identity(path: path.precomposedStringWithCanonicalMapping, fragment: fragment.precomposedStringWithCanonicalMapping)
    }

    func accepts(_ other: Self) -> Bool {
        fragmentKey.precomposedStringWithCanonicalMapping == other.fragmentKey.precomposedStringWithCanonicalMapping
            && contentHash.precomposedStringWithCanonicalMapping == other.contentHash.precomposedStringWithCanonicalMapping
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity && lhs.accepts(rhs)
    }

    @MainActor static func latestAccepted(_ rows: [PrayerImportItem]) -> PrayerImportItem? {
        // Renaming/repairing a path does not accept that source version again. Legacy
        // repair receipts used a fresh clock, so group by hash before comparing versions.
        Dictionary(grouping: rows, by: \.contentHash).values.compactMap { copies in
            copies.min { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
        }.max { ($0.createdAt, $0.contentHash) < ($1.createdAt, $1.contentHash) }
    }
}

extension StudyActions {
    /// Identity alone is not evidence of acceptance. Keep tombstoned receipts too, so a replay
    /// cannot revive a removed record or replace an accepted fragment after local receipts vanish.
    func acceptedPrayerImport(_ source: PrayerImportSource, recordUID: String) throws -> PrayerImportItem? {
        let copies = fetch(PrayerImportItem.self).filter {
            $0.recordUID.precomposedStringWithCanonicalMapping == recordUID.precomposedStringWithCanonicalMapping || source.matches($0.sourcePath, $0.fragmentKey)
        }
        guard copies.allSatisfy({ $0.recordUID.precomposedStringWithCanonicalMapping == recordUID.precomposedStringWithCanonicalMapping
            && $0.fragmentKey.precomposedStringWithCanonicalMapping == source.fragmentKey }) else {
            throw Problem.message("This source fragment belongs to another record")
        }
        let matching = copies.filter { $0.contentHash == source.contentHash }
        if matching.isEmpty && !copies.isEmpty {
            let base = PrayerImportSource.latestAccepted(copies)?.lastImportedRevisionUID ?? "none"
            throw Problem.message("This import changed. Review it against imported revision \(base); existing writing and provenance stay intact")
        }
        guard Set(matching.compactMap(\.lastImportedRevisionUID)).count <= 1 else {
            throw Problem.message("This import has conflicting accepted revision bases; review them first")
        }
        return matching.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.first
    }

    /// One save per imported fragment, including its accepted hash and exact revision base.
    /// Every mutation happens inside the closure, after validation. No action that saves on its
    /// own may be called here. A failed save rolls back both the record and its provenance.
    func savePrayerImport(_ source: PrayerImportSource, recordUID: String,
                          mutation: () throws -> String?) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            if try acceptedPrayerImport(source, recordUID: recordUID) != nil { return }
            do {
                let revisionUID = try mutation()
                context.insert(
                    PrayerImportItem(
                        sourcePath: source.sourcePath, fragmentKey: source.fragmentKey,
                        contentHash: source.contentHash, recordUID: recordUID.precomposedStringWithCanonicalMapping,
                        lastImportedRevisionUID: revisionUID))
                log("prayer-imported", recordUID, source.fragmentKey)
                try savePrayerChanges()
            } catch { throw error }

        }
    }

    /// Repair a renamed source's lookup from durable accepted provenance, never from mutable
    /// writing or a later revision head. Keep the original receipt and its imported base.
    func recordPrayerImportItem(_ source: PrayerImportSource, recordUID: String) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            guard let accepted = try acceptedPrayerImport(source, recordUID: recordUID) else {
                throw Problem.message("No accepted import proves this hash")
            }
            if fetch(PrayerImportItem.self).contains(where: {
                $0.recordUID.precomposedStringWithCanonicalMapping == recordUID.precomposedStringWithCanonicalMapping
                    && source == PrayerImportSource(sourcePath: $0.sourcePath, fragmentKey: $0.fragmentKey, contentHash: $0.contentHash)
            }) {
                return
            }
            let repaired = PrayerImportItem(
                sourcePath: source.sourcePath, fragmentKey: source.fragmentKey,
                contentHash: source.contentHash, recordUID: recordUID.precomposedStringWithCanonicalMapping,
                lastImportedRevisionUID: accepted.lastImportedRevisionUID)
            repaired.removedAt = accepted.removedAt
            repaired.createdAt = accepted.createdAt
            context.insert(repaired)
            log("prayer-import-repaired", recordUID, source.fragmentKey)
            do { try savePrayerChanges() } catch { throw error }

        }
    }

    func importPrayer(_ input: Prayers.Request, uid: String, status: String, answeredOn: String?,
                      answer: String, source: PrayerImportSource, author: String) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            let uid = uid.precomposedStringWithCanonicalMapping
            var normalized = input
            normalized.title = input.title.precomposedStringWithCanonicalMapping
            normalized.personUID = input.personUID?.precomposedStringWithCanonicalMapping
            normalized.personName = input.personName.precomposedStringWithCanonicalMapping
            normalized.dealKey = input.dealKey.precomposedStringWithCanonicalMapping
            let request = try checkedPrayer(normalized)
            try checkAnswer(text: answer, noteUID: nil)
            if let answeredOn { try Self.checkPrayerDay(answeredOn) }
            guard ["active", "resting", "answered"].contains(status) else { throw Problem.message("Choose a prayer status") }
            try savePrayerImport(source, recordUID: uid) {
                guard questionFlag(uid) == nil, prayerDetails(uid) == nil, prayerRevisions(uid).isEmpty else {
                    throw Problem.message("That prayer ID already exists without matching accepted import provenance")
                }
                let flag = QuestionFlag(uid: uid, kind: "request", purpose: .prayer)
                flag.label = request.title
                flag.prayerState = request.isMonument ? "answered" : status
                flag.prayerAnsweredOn = answeredOn
                flag.answer = answer
                // Imported days have no known instant. Never invent answeredAt from an edit time.
                let details = PrayerDetails(uid: uid)
                applyPrayer(request, to: details, at: .now)
                let revision = PrayerRevision(prayerUID: uid, body: request.body, author: author)
                context.insert(flag); context.insert(details); context.insert(revision)
                return revision.uid
            }

        }
    }

    func importPrayerUpdate(uid: String, prayerUID: String, on: String, text: String, source: PrayerImportSource) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            let uid = uid.precomposedStringWithCanonicalMapping, prayerUID = prayerUID.precomposedStringWithCanonicalMapping
            try Self.checkPrayerDay(on)
            _ = try checkedPrayerBody(text)
            try savePrayerImport(source, recordUID: uid) {
                guard let parent = prayer(prayerUID), !parent.isRemoved else { throw Problem.message("No live parent prayer for this update") }
                guard fetch(PrayerUpdate.self).allSatisfy({ $0.uid.precomposedStringWithCanonicalMapping != uid }) else {
                    throw Problem.message("That update ID already exists without accepted import provenance")
                }
                context.insert(PrayerUpdate(uid: uid, prayerUID: prayerUID, on: on, text: text))
                return nil
            }

        }
    }

    func importPrayerEvent(uid: String, prayerUID: String, on: String, source: PrayerImportSource) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            let uid = uid.precomposedStringWithCanonicalMapping, prayerUID = prayerUID.precomposedStringWithCanonicalMapping
            try Self.checkPrayerDay(on)
            guard uid == "prayed/\(prayerUID)/\(on)" else { throw Problem.message("Use the canonical prayed target/day ID") }
            try savePrayerImport(source, recordUID: uid) {
                guard let parent = prayer(prayerUID), !parent.isRemoved else { throw Problem.message("No live parent prayer for this event") }
                let copies = fetch(PrayerEvent.self).filter { $0.uid.precomposedStringWithCanonicalMapping == uid }
                guard copies.allSatisfy({ $0.prayerUID?.precomposedStringWithCanonicalMapping == prayerUID && $0.personUID == nil && $0.on == on }) else {
                    throw Problem.message("That event ID belongs to another target or day")
                }
                // A tapped event is stronger evidence. A removed event remains removed on replay.
                if copies.isEmpty { context.insert(PrayerEvent(prayerUID: prayerUID, on: on, evidence: "imported")) }
                return nil
            }

        }
    }

    func importPrayerHand(uid: String, on: String, candidateUID: String, entriesJSON: String,
                          provenanceJSON: String, source: PrayerImportSource) throws {
        try requireHistoryNow()

        return try prayerTransaction {
            let uid = uid.precomposedStringWithCanonicalMapping, candidateUID = candidateUID.precomposedStringWithCanonicalMapping
            try Self.checkPrayerDay(on)
            let entries = try JSONDecoder().decode([Prayers.HandEntry].self, from: Data(entriesJSON.utf8))
            guard let provenance = try JSONSerialization.jsonObject(with: Data(provenanceJSON.utf8)) as? [String: Any] else {
                throw Problem.message("Hand provenance is not an object")
            }
            try Prayers.validateHandProvenance(provenance, entries: entries, prayerUIDs: Set(try prayerRead(QuestionFlag.self).map(\.uid)))
            try savePrayerImport(source, recordUID: uid) {
                guard
                    fetch(PrayerHand.self).allSatisfy({
                        $0.uid.precomposedStringWithCanonicalMapping != uid && $0.candidateUID.precomposedStringWithCanonicalMapping != candidateUID
                    })
                else {
                    throw Problem.message("That hand already exists without accepted import provenance")
                }
                let hand = PrayerHand(uid: uid, on: on, candidateUID: candidateUID, entriesJSON: entriesJSON, source: "imported")
                hand.provenanceJSON = provenanceJSON
                context.insert(hand)
                return nil
            }

        }
    }
}
