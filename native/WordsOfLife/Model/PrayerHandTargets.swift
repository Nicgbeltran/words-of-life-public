import Foundation

extension StudyActions {
    /// One reviewed alias head can resolve a frozen label without rewriting the hand.
    func resolvedPrayerHandEntries(_ hand: PrayerHand, aliases suppliedAliases: [String: [PrayerHandAlias]]? = nil) throws -> [Prayers.HandEntry] {
        let aliases = try suppliedAliases ?? Dictionary(grouping: prayerVersions(PrayerHandAlias.self), by: \.targetUID)
        var entries = try JSONDecoder().decode([Prayers.HandEntry].self, from: Data(hand.entriesJSON.utf8))
        for index in entries.indices {
            let heads = try Self.prayerVersionHeads(aliases[hand.uid + "/" + String(index)] ?? [])
            guard heads.count == 1, let row = heads.first, row.removedAt == nil else { continue }
            let alias = try PrayerSchema.decode(PrayerSchema.Alias.self, row.payloadJSON)
            if !alias.removed && alias.handUID == hand.uid && alias.index == index && alias.originalTitle == entries[index].title {
                entries[index].prayerUID = alias.prayerUID
            }
        }
        return entries
    }

    /// Only a single live, valid committed card supplies person-only context.
    /// Enrollment affects future dealing, not whether an existing saved card is readable.
    func readablePersonPrayerCards() throws -> [String: PrayerSchema.PersonCard] {
        var cards: [String: PrayerSchema.PersonCard] = [:]
        for (target, versions) in Dictionary(grouping: try prayerVersions(PrayerPersonCard.self), by: \.targetUID) {
            let heads = try Self.prayerVersionHeads(versions)
            guard heads.count == 1, let row = heads.first, row.removedAt == nil else { continue }
            try PrayerSchema.validate(PrayerPersonCard.self, row.payloadJSON)
            let card = try PrayerSchema.decode(PrayerSchema.PersonCard.self, row.payloadJSON)
            if !card.removed && card.personUID == target { cards["person-card/" + target] = card }
        }
        return cards
    }
}
