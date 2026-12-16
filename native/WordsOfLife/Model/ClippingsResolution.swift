import CryptoKit
import Foundation
import SwiftData

/// CloudKit permits two physical rows with one imported UID. Resolve without deleting either
/// device's row: identical writing is one logical record, competing immutable writing gets a
/// stable additional ID. Reads, actions and archives all use this same projection.
extension Clippings {
    @MainActor struct Resolved {
        var collections: [ClippingCollection]
        var cards: [Clipping]
        var comments: [ClippingCommentRevision]
        var collectionRows: [String: [ClippingCollection]]
        var cardRows: [String: [Clipping]]
        var cardAliases: [String: Set<String>]
        func cardID(_ requested: String) throws -> String? {
            if cards.contains(where: { $0.uid == requested }) { return requested }
            let matches = cardAliases[requested] ?? []
            guard matches.count <= 1 else {
                throw StudyActions.Problem.message("That clipping ID names different excerpts. Use the complete card ID from the clippings shelf.")
            }
            return matches.first
        }
        func equivalentCardIDs(_ requested: String) throws -> Set<String> {
            guard let id = try cardID(requested) else { return [requested] }
            // Never search a recovery file belonging to an ambiguous short alias.
            let equivalent = cardAliases.compactMap { alias, matches -> String? in
                matches.count == 1 && matches.contains(id) ? alias : nil
            }
            return Set(equivalent).union([id, requested])
        }
    }
    static func conflictID(_ uid: String, _ signature: String) -> String {
        uid + "~" + SHA256.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func signature(_ parts: [String]) -> String {
        parts.map { "\($0.utf8.count):" + $0 }.joined()
    }
    static func cardSignature(_ excerpt: String, _ sourceJSON: String) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let decoded = try? JSONDecoder().decode(ClippingSource.self, from: Data(sourceJSON.utf8))
        let source = decoded.flatMap { try? encoder.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? sourceJSON
        return signature([excerpt, source])
    }
    static func cardUID(_ uid: String, excerpt: String, sourceJSON: String) -> String {
        let suffix = conflictID("", cardSignature(excerpt, sourceJSON))
        return uid.hasSuffix(suffix) ? uid : uid + suffix
    }
    private static func origin(_ card: Clipping) -> String {
        let suffix = conflictID("", cardSignature(card.excerpt, card.sourceJSON))
        return card.uid.hasSuffix(suffix) ? String(card.uid.dropLast(suffix.count)) : card.uid
    }
    /// Lightweight collection-only resolution: never fetches Clipping or ClippingCommentRevision rows.
    @MainActor static func resolveCollections(_ context: ModelContext) throws -> (collections: [ClippingCollection], collectionRows: [String: [ClippingCollection]]) {
        let collectionRows = Dictionary(grouping: try context.fetch(FetchDescriptor<ClippingCollection>()), by: \.uid)
        let collections = collectionRows.values.compactMap { rows -> ClippingCollection? in
            if rows.count == 1 { return rows[0] }
            return rows.sorted { (a: ClippingCollection, b: ClippingCollection) -> Bool in
                let left = max(a.updatedAt, a.deletedAt ?? .distantPast), right = max(b.updatedAt, b.deletedAt ?? .distantPast)
                if left != right { return left > right }
                if (a.deletedAt != nil) != (b.deletedAt != nil) { return a.deletedAt != nil }
                if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
                if a.deletedAt != b.deletedAt { return (a.deletedAt ?? .distantPast) > (b.deletedAt ?? .distantPast) }
                return signature([a.title, a.introduction, String(a.rank), String(a.createdAt.timeIntervalSince1970)])
                    > signature([b.title, b.introduction, String(b.rank), String(b.createdAt.timeIntervalSince1970)])
            }.first
        }.sorted { (a: ClippingCollection, b: ClippingCollection) -> Bool in
            if a.rank != b.rank { return a.rank < b.rank }; return a.uid < b.uid
        }
        return (collections, collectionRows)
    }

    @MainActor static func resolve(_ context: ModelContext) throws -> Resolved {
        let (collections, collectionRows) = try resolveCollections(context)
        var cardRows: [String: [Clipping]] = [:]
        var aliases: [String: Set<String>] = [:], storedAliases: [String: Set<String>] = [:]
        // Compute each card's signature and origin ONCE instead of 3-4x per card.
        let fetchedCards = try context.fetch(FetchDescriptor<Clipping>())
        var rawCards: [String: [(card: Clipping, sig: String)]] = [:]
        for card in fetchedCards {
            let sig = cardSignature(card.excerpt, card.sourceJSON)
            let suffix = conflictID("", sig)
            let orig = card.uid.hasSuffix(suffix) ? String(card.uid.dropLast(suffix.count)) : card.uid
            rawCards[orig, default: []].append((card, sig))
        }
        for (uid, items) in rawCards {
            var legacySignatures = Set<String>()
            var variants: [String: [Clipping]] = [:]
            for item in items {
                if item.card.uid == uid { legacySignatures.insert(item.sig) }
                variants[item.sig, default: []].append(item.card)
            }
            guard legacySignatures.count <= 1 else {
                throw StudyActions.Problem.message("An older clipping ID has conflicting excerpts with unknown comment ownership. Its records are kept; recover their identities before exporting or editing.")
            }
            for (key, copies) in variants {
                let qualified = conflictID(uid, key)
                let logical = legacySignatures.contains(key) ? uid : qualified
                cardRows[logical, default: []] += copies
                aliases[uid, default: []].insert(logical)
                aliases[qualified, default: []].insert(logical)
                for copy in copies { storedAliases[copy.uid, default: []].insert(logical) }
            }
        }
        for (uid, matches) in storedAliases { aliases[uid] = matches }
        let cards = try cardRows.map { uid, rows -> Clipping in
            let winner = rows.sorted { (a: Clipping, b: Clipping) -> Bool in
                let left = max(a.updatedAt, a.deletedAt ?? .distantPast), right = max(b.updatedAt, b.deletedAt ?? .distantPast)
                if left != right { return left > right }
                if (a.deletedAt != nil) != (b.deletedAt != nil) { return a.deletedAt != nil }
                if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
                if a.deletedAt != b.deletedAt { return (a.deletedAt ?? .distantPast) > (b.deletedAt ?? .distantPast) }
                return signature([a.collectionUID, String(a.rank), String(a.createdAt.timeIntervalSince1970)])
                    > signature([b.collectionUID, String(b.rank), String(b.createdAt.timeIntervalSince1970)])
            }[0]
            if winner.uid == uid { return winner }
            guard let source = winner.source else { throw StudyActions.Problem.message("A clipping has an unreadable source") }
            let copy = try Clipping(uid: uid, collectionUID: winner.collectionUID, rank: winner.rank, excerpt: winner.excerpt, source: source, preserveUID: true)
            copy.createdAt = winner.createdAt; copy.updatedAt = winner.updatedAt; copy.deletedAt = winner.deletedAt
            return copy
        }.sorted { (a: Clipping, b: Clipping) -> Bool in
            if a.rank != b.rank { return a.rank < b.rank }; return a.uid < b.uid
        }
        var commentRows: [String: [ClippingCommentRevision]] = [:]
        let rawComments = Dictionary(grouping: try context.fetch(FetchDescriptor<ClippingCommentRevision>()), by: \.uid)
        for (uid, rows) in rawComments {
            let variants = Dictionary(grouping: rows) { row -> String in
                let owners = aliases[row.clippingUID] ?? []
                let owner = owners.count == 1 ? owners.first! : row.clippingUID
                return signature([owner, row.parentUID ?? "", row.comment])
            }
            for (index, key) in variants.keys.sorted().enumerated() {
                let logical = index == 0 ? uid : conflictID(uid, key)
                commentRows[logical, default: []] += variants[key] ?? []
            }
        }
        let comments = try commentRows.map { uid, rows -> ClippingCommentRevision in
            let winner = rows.min { (a: ClippingCommentRevision, b: ClippingCommentRevision) -> Bool in a.createdAt < b.createdAt }!
            let owners = aliases[winner.clippingUID] ?? []
            guard owners.count == 1, let owner = owners.first else {
                throw StudyActions.Problem.message("A clipping comment's owner is missing or ambiguous. Its writing is kept; nothing was reassigned.")
            }
            if winner.uid == uid && winner.clippingUID == owner { return winner }
            let copy = ClippingCommentRevision(uid: uid, clippingUID: owner, parentUID: winner.parentUID, comment: winner.comment)
            copy.createdAt = winner.createdAt; return copy
        }
        return Resolved(collections: collections, cards: cards, comments: comments, collectionRows: collectionRows, cardRows: cardRows, cardAliases: aliases)
    }
}
