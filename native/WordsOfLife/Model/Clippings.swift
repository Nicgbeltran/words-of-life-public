import Foundation
import SwiftData

/// Freeze the excerpt and attribution together when tapped. A new identity gives each
/// presentation fresh editor state, including after Cancel or changing reference pages.
struct ClippingCapture: Identifiable {
    let id = UUID()
    let words: String
    let source: ClippingSource

    static func paragraph(words: String, source: ClippingSource, selectedWords: String?) -> Self {
        let selected = selectedWords.flatMap { Quotation.find($0, in: words) }
        return Self(words: selected ?? words, source: source)
    }
}

/// Private excerpts, with durable source positions rather than paths into a cache.
@Model final class ClippingCollection {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var title: String = ""
    @Attribute(.allowsCloudEncryption) var introduction: String = ""
    var rank: Double = 0
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?
    init(uid: String = UUID().uuidString.lowercased(), title: String, rank: Double = 0) {
        self.uid = uid; self.title = title; self.rank = rank
    }
}

@Model final class Clipping {
    var uid: String = ""
    var collectionUID: String = ""
    var rank: Double = 0
    @Attribute(.allowsCloudEncryption) var excerpt: String = ""
    @Attribute(.allowsCloudEncryption) var sourceJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?
    init(uid: String = UUID().uuidString.lowercased(), collectionUID: String, rank: Double, excerpt: String, source: ClippingSource, preserveUID: Bool = false) throws {
        self.collectionUID = collectionUID; self.rank = rank; self.excerpt = excerpt
        sourceJSON = String(decoding: try JSONEncoder().encode(source), as: UTF8.self)
        // The immutable writing qualifies the identity before comments or draft files can
        // reference it. Imports retain archive IDs, including older unqualified IDs.
        self.uid = preserveUID ? uid : Clippings.cardUID(uid, excerpt: excerpt, sourceJSON: sourceJSON)
    }
    private static let sourceCacheLock = NSLock()
    nonisolated(unsafe) private static var sourceCache: [String: ClippingSource] = [:]

    var source: ClippingSource? {
        Self.sourceCacheLock.lock()
        if let hit = Self.sourceCache[sourceJSON] {
            Self.sourceCacheLock.unlock()
            return hit
        }
        Self.sourceCacheLock.unlock()
        guard let decoded = try? JSONDecoder().decode(ClippingSource.self, from: Data(sourceJSON.utf8)) else { return nil }
        Self.sourceCacheLock.lock()
        if Self.sourceCache.count > 2000 { Self.sourceCache.removeAll() }
        Self.sourceCache[sourceJSON] = decoded
        Self.sourceCacheLock.unlock()
        return decoded
    }
    var quotation: Quotation {
        let s = source
        return Quotation(words: excerpt, work: s?.attribution ?? "Source unavailable", place: s?.place ?? "")
    }
}

/// Comments have immutable heads like note writing: competing edits remain readable after sync.
@Model final class ClippingCommentRevision {
    var uid: String = ""
    var clippingUID: String = ""
    var parentUID: String?
    @Attribute(.allowsCloudEncryption) var comment: String = ""
    var createdAt: Date = Date.now
    init(uid: String = UUID().uuidString.lowercased(), clippingUID: String, parentUID: String?, comment: String) {
        self.uid = uid; self.clippingUID = clippingUID; self.parentUID = parentUID; self.comment = comment
    }
}

struct ClippingPassage: Codable, Equatable {
    var book: String
    var chapter: Int
    var start: Int
    var end: Int
    var label: String { "\(book) \(chapter):\(start)" + (end == start ? "" : "–\(end)") }
    var reference: PassageRef { PassageRef(book: book, chapter: chapter, verse: start, endVerse: end == start ? nil : end) }
}

struct ClippingSource: Codable, Equatable {
    /// anchor: Bible or unified book reader; other kinds: stable library keys.
    var kind: String = "anchor"
    var resource: String
    var title: String
    var author: String = ""
    var place: String
    var anchor: Anchor?
    var key: String = ""
    var number: Int = 0
    var paragraph: Int = 0
    var related: ClippingPassage?
    var attribution: String { title + (author.isEmpty ? "" : " · " + author) }

    func checked() throws -> Self {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 1000,
              author.count <= 1000, place.count <= 2000, resource.count <= 2000, key.count <= 4000,
              paragraph >= 0 else { throw StudyActions.Problem.message("The clipping needs its source title and a valid place") }
        switch kind {
        case "anchor":
            guard let a = anchor, a.resource == resource, !a.book.isEmpty, a.chapter > 0, a.start > 0,
                  a.end >= a.start, a.startOffset >= 0, a.endOffset >= 0,
                  a.start != a.end || a.endOffset >= a.startOffset,
                  (!resource.contains(":")) || Reading.BookID(resource: resource) != nil else {
                throw StudyActions.Problem.message("The clipping needs a complete reader position")
            }
        case "commentary":
            guard resource.hasPrefix("commentary:"), !key.isEmpty, number > 0, paragraph > 0 else {
                throw StudyActions.Problem.message("The commentary needs a book, chapter and starting verse")
            }
        case "vault":
            guard resource.hasPrefix("vault:"), !key.isEmpty else { throw StudyActions.Problem.message("The vault source needs its document path") }
        case "sermon":
            guard resource.hasPrefix("sermons:"), !key.isEmpty else { throw StudyActions.Problem.message("The sermon needs its printed number") }
        case "article", "language", "lexicon":
            guard resource.hasPrefix("library:"), !key.isEmpty else { throw StudyActions.Problem.message("The library source needs its work and entry key") }
        default: throw StudyActions.Problem.message("Unknown clipping source kind")
        }
        if let r = related {
            guard !r.book.isEmpty, r.chapter > 0, r.start > 0, r.end >= r.start else { throw StudyActions.Problem.message("The related passage is reversed or incomplete") }
        }
        return self
    }
}

enum Clippings {
    /// A clipping's words with their Markdown drawn (bold, italics, links), as a note draws its own
    /// (W1-43, lane library-fixes); plain where it doesn't read as Markdown. Line breaks are kept.
    static func excerptText(_ excerpt: String) -> AttributedString {
        (try? AttributedString(markdown: excerpt, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(excerpt)
    }

    /// Where a clipping came from, in words: "From Barnes' Notes, Romans 8:28" (W1-43).
    static func sourceLine(_ attribution: String?, place: String?) -> String {
        let work = (attribution ?? "").trimmingCharacters(in: .whitespaces)
        let at = (place ?? "").trimmingCharacters(in: .whitespaces)
        guard !work.isEmpty else { return at.isEmpty ? "Its source isn’t known" : "From \(at)" }
        return "From \(work)" + (at.isEmpty ? "" : ", \(at)")
    }

    static func title(_ value: String) throws -> String {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...120).contains(name.count) else { throw StudyActions.Problem.message("Give the collection a title of up to 120 characters") }
        return name
    }
    static func writing(_ value: String) throws {
        guard value.count <= 100000 else { throw StudyActions.Problem.message("A clipping or comment holds up to 100,000 characters") }
    }
    @MainActor static func markdown(_ collection: ClippingCollection, cards: [Clipping], actions: StudyActions) throws -> String {
        var lines = ["# " + collection.title, "", collection.introduction, ""]
        for card in cards where card.deletedAt == nil {
            lines += [card.excerpt.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n"),
                      "", "— " + (card.source?.attribution ?? "Source unavailable")
                        + (card.source?.place.isEmpty == false ? ", " + (card.source?.place ?? "") : ""), ""]
            if let r = card.source?.related { lines += ["Related passage: " + r.label, ""] }
            let heads = try actions.clippingCommentHeads(card.uid)
            for head in heads where !head.comment.isEmpty {
                if heads.count > 1 { lines += ["Comment version \(head.uid):", ""] }
                lines += [head.comment, ""]
            }
        }
        return lines.joined(separator: "\n")
    }
    @MainActor static func printable(_ collection: ClippingCollection, cards: [Clipping], actions: StudyActions) throws -> String {
        let h = StudyDocument.html
        func paragraph(_ value: String) -> String { h(value).replacingOccurrences(of: "\n", with: "<br>") }
        var parts = ["<html><head><meta charset=\"utf-8\"><style>body{font-family:Georgia,serif;font-size:12pt;color:#1f2a25}blockquote{margin:16pt 0 4pt;padding-left:12pt;border-left:2pt solid #9dc6b1}.source{font-size:10pt;color:#555}.comment{margin-top:8pt}h1{font-size:20pt}</style></head><body>",
                     "<h1>\(h(collection.title))</h1>", "<p>\(paragraph(collection.introduction))</p>"]
        for card in cards where card.deletedAt == nil {
            let attribution = (card.source?.attribution ?? "Source unavailable") + (card.source?.place.isEmpty == false ? ", " + (card.source?.place ?? "") : "")
            parts += ["<blockquote>\(paragraph(card.excerpt))</blockquote>", "<p class=\"source\">— \(h(attribution))</p>"]
            if let r = card.source?.related { parts.append("<p class=\"source\">Related passage: \(h(r.label))</p>") }
            let heads = try actions.clippingCommentHeads(card.uid)
            for head in heads where !head.comment.isEmpty {
                if heads.count > 1 { parts.append("<p class=\"source\">Comment version \(h(head.uid))</p>") }
                parts.append("<p class=\"comment\">\(paragraph(head.comment))</p>")
            }
        }
        return (parts + ["</body></html>"]).joined(separator: "\n")
    }
    @MainActor static func exportRows(_ context: ModelContext) throws -> [String: Any] {
        let logical = try resolve(context)
        let collections = logical.collections, cards = logical.cards, comments = logical.comments
        func collectionRow(_ c: ClippingCollection) -> [String: Any] {
            ["id": c.uid, "title": c.title, "introduction": c.introduction, "rank": c.rank,
             "created_at": StudyExport.iso(c.createdAt), "updated_at": StudyExport.iso(c.updatedAt), "deleted_at": StudyExport.iso(c.deletedAt)]
        }
        return ["version": 1, "collections": collections.sorted { ($0.rank, $0.uid) < ($1.rank, $1.uid) }.map {
            var row = collectionRow($0)
            // Preserve competing introductions and old tombstones as nested snapshots, while
            // exposing only one logical collection ID to importers and Claude reads.
            let variants = (logical.collectionRows[$0.uid] ?? []).map(collectionRow)
            let byText = Dictionary(variants.map { (TopicStudies.json($0), $0) }, uniquingKeysWith: { a, _ in a })
            if byText.count > 1 { row["versions"] = byText.keys.sorted().compactMap { byText[$0] } }
            return row
        }, "cards": try cards.sorted { ($0.rank, $0.uid) < ($1.rank, $1.uid) }.map {
            guard let source = $0.source else { throw StudyActions.Problem.message("A clipping has an unreadable source; nothing was exported") }
            return ["id": $0.uid, "collection_id": $0.collectionUID, "rank": $0.rank, "excerpt": $0.excerpt,
                    "source": try JSONSerialization.jsonObject(with: JSONEncoder().encode(source)),
                    "created_at": StudyExport.iso($0.createdAt), "updated_at": StudyExport.iso($0.updatedAt), "deleted_at": StudyExport.iso($0.deletedAt)] as [String: Any]
        }, "comments": comments.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
            ["id": $0.uid, "clipping_id": $0.clippingUID, "parent_id": $0.parentUID ?? NSNull(),
             "comment": $0.comment, "created_at": StudyExport.iso($0.createdAt)] as [String: Any]
        }]
    }
    /// Validate first, then insert missing IDs. Existing writing and tombstones never get replaced.
    @MainActor static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        guard section.isEmpty || section["version"] as? Int == 1 else { throw StudyActions.Problem.message("Unknown clippings archive version") }
        if section.isEmpty { return 0 }
        guard let collections = section["collections"] as? [[String: Any]], let cards = section["cards"] as? [[String: Any]],
              let comments = section["comments"] as? [[String: Any]] else { throw StudyActions.Problem.message("The clippings archive is incomplete") }
        let logical = try resolve(context)
        let haveC = Set(logical.collections.map(\.uid)), haveR = Set(logical.comments.map(\.uid))
        let physicalCardIDs = logical.cardRows.values.flatMap { rows in rows.map(\.uid) }
        let haveK = Set(physicalCardIDs).union(logical.cards.map(\.uid))
        func id(_ row: [String: Any], _ key: String = "id") throws -> String {
            guard let uid = row[key] as? String, !uid.isEmpty else { throw StudyActions.Problem.message("A clipping archive record is missing its ID") }; return uid
        }
        func rank(_ row: [String: Any]) throws -> Double {
            guard let number = row["rank"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { throw StudyActions.Problem.message("A clipping rank is invalid") }; return number.doubleValue
        }
        for row in collections + cards + comments {
            for field in ["created_at", "updated_at", "deleted_at"] {
                if let value = row[field], !(value is NSNull), WebImport.date(value) == nil {
                    throw StudyActions.Problem.message("A clipping timestamp cannot be read; nothing was imported")
                }
            }
        }
        var seenC = Set<String>(), seenK = Set<String>(), seenR = Set<String>()
        var collectionVersions: [String: [[String: Any]]] = [:]
        for r in collections {
            let uid = try id(r)
            guard seenC.insert(uid).inserted else { throw StudyActions.Problem.message("A clipping collection ID is repeated") }
            guard let intro = r["introduction"] as? String else { throw StudyActions.Problem.message("A clipping collection's introduction must be text") }
            _ = try title(r["title"] as? String ?? ""); _ = try rank(r); try writing(intro)
            if let raw = r["versions"] {
                guard let versions = raw as? [[String: Any]], !versions.isEmpty else { throw StudyActions.Problem.message("A collection's saved versions cannot be read") }
                for version in versions {
                    guard try id(version) == uid, let text = version["introduction"] as? String else { throw StudyActions.Problem.message("A collection version belongs to another collection") }
                    _ = try title(version["title"] as? String ?? ""); _ = try rank(version); try writing(text)
                    for field in ["created_at", "updated_at", "deleted_at"] {
                        if let value = version[field], !(value is NSNull), WebImport.date(value) == nil { throw StudyActions.Problem.message("A collection version's timestamp cannot be read") }
                    }
                }
                collectionVersions[uid] = versions
            }
        }
        let allC = haveC.union(seenC)
        var incomingCardIDs: [String: String] = [:]
        for r in cards {
            guard seenK.insert(try id(r)).inserted, allC.contains(try id(r, "collection_id")),
                  let excerpt = r["excerpt"] as? String, !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let source = r["source"] as? [String: Any] else { throw StudyActions.Problem.message("A clipping is incomplete or its collection is missing") }
            _ = try rank(r); try writing(excerpt)
            let decoded = try JSONDecoder().decode(ClippingSource.self, from: JSONSerialization.data(withJSONObject: source)).checked()
            let sourceJSON = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
            let uid = try id(r)
            if let existingID = try logical.cardID(uid),
               let existing = logical.cards.first(where: { $0.uid == existingID }) {
                guard cardSignature(existing.excerpt, existing.sourceJSON) == cardSignature(excerpt, sourceJSON) else {
                    throw StudyActions.Problem.message("The archive's clipping ID “\(uid)” already belongs to different words or a different source. Nothing was imported.")
                }
            }
            let qualified = cardUID(uid, excerpt: excerpt, sourceJSON: sourceJSON)
            // An older archive may carry the same immutable comment IDs under its literal
            // card ID. Compare owners through the incoming card's exact writing, not a short
            // alias that might now name a different excerpt.
            incomingCardIDs[uid] = try logical.cardID(qualified) ?? uid
        }
        let allK = haveK.union(seenK)
        let localComments = logical.comments
        var graph = Dictionary(localComments.map { ($0.uid, ($0.clippingUID, $0.parentUID)) }, uniquingKeysWith: { a, _ in a })
        for r in comments {
            let uid = try id(r), rawClipping = try id(r, "clipping_id")
            let clipping = try incomingCardIDs[rawClipping] ?? logical.cardID(rawClipping) ?? rawClipping
            guard seenR.insert(uid).inserted, allK.contains(clipping), let comment = r["comment"] as? String,
                  r["parent_id"] == nil || r["parent_id"] is NSNull || r["parent_id"] is String else {
                throw StudyActions.Problem.message("A clipping comment is incomplete")
            }
            try writing(comment)
            let parent = r["parent_id"] as? String
            if let existing = graph[uid] {
                guard existing.0 == clipping, existing.1 == parent,
                      localComments.first(where: { $0.uid == uid })?.comment == comment else {
                    throw StudyActions.Problem.message("A clipping comment ID has different immutable writing")
                }
            } else { graph[uid] = (clipping, parent) }
        }
        for (uid, item) in graph {
            var visited: Set<String> = [uid], parent = item.1
            while let next = parent {
                guard visited.insert(next).inserted, let previous = graph[next], previous.0 == item.0 else {
                    throw StudyActions.Problem.message("A clipping comment's history is cyclic, missing or belongs to another card")
                }
                parent = previous.1
            }
        }
        var added = 0
        for r in collections where !haveC.contains(try id(r)) {
            for version in collectionVersions[try id(r)] ?? [r] {
                let c = ClippingCollection(uid: try id(version), title: try title(version["title"] as? String ?? ""), rank: try rank(version))
                c.introduction = version["introduction"] as? String ?? ""; c.createdAt = WebImport.date(version["created_at"]) ?? .now
                c.updatedAt = WebImport.date(version["updated_at"]) ?? c.createdAt; c.deletedAt = WebImport.date(version["deleted_at"])
                context.insert(c); added += 1
            }
        }
        for r in cards where !haveK.contains(try id(r)) {
            let source = try JSONDecoder().decode(ClippingSource.self, from: JSONSerialization.data(withJSONObject: r["source"] as Any))
            let c = try Clipping(uid: id(r), collectionUID: id(r, "collection_id"), rank: rank(r), excerpt: r["excerpt"] as? String ?? "", source: source, preserveUID: true)
            c.createdAt = WebImport.date(r["created_at"]) ?? .now; c.updatedAt = WebImport.date(r["updated_at"]) ?? c.createdAt
            c.deletedAt = WebImport.date(r["deleted_at"]); context.insert(c); added += 1
        }
        for r in comments where !haveR.contains(try id(r)) {
            let c = try ClippingCommentRevision(uid: id(r), clippingUID: id(r, "clipping_id"), parentUID: r["parent_id"] as? String, comment: r["comment"] as? String ?? "")
            c.createdAt = WebImport.date(r["created_at"]) ?? .now; context.insert(c); added += 1
        }
        return added
    }
}

extension StudyActions {
    func clippingCollections() throws -> [ClippingCollection] {
        try Clippings.resolveCollections(context).collections
    }
    func clippings(_ collection: String) throws -> [Clipping] {
        try Clippings.resolve(context).cards.filter { $0.collectionUID == collection }
    }
    func clipping(_ uid: String) throws -> Clipping? {
        let logical = try Clippings.resolve(context)
        let id = try logical.cardID(uid)
        return logical.cards.first { $0.uid == id }
    }
    func clippingCollection(_ uid: String) throws -> ClippingCollection? {
        try Clippings.resolveCollections(context).collections.first { $0.uid == uid }
    }
    func clippingCommentHeads(_ uid: String) throws -> [ClippingCommentRevision] {
        let logical = try Clippings.resolve(context)
        let id = try logical.cardID(uid)
        let rows = logical.comments.filter { $0.clippingUID == id }
        let parents = Set(rows.compactMap(\.parentUID))
        return rows.filter { !parents.contains($0.uid) }.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }
    private func clippingSave(_ body: () throws -> Void) throws {
        try requireHistoryNow()

        do { try body(); try context.save() } catch { context.rollback(); throw error }
    }
    @discardableResult func makeClippingCollection(uid: String = UUID().uuidString.lowercased(), title: String, introduction: String = "", rank: Double = 0) throws -> ClippingCollection {
        try requireHistoryNow()

        let name = try Clippings.title(title); try Clippings.writing(introduction)
        guard !uid.isEmpty, rank.isFinite, try clippingCollection(uid) == nil else { throw Problem.message("That collection ID already exists or its rank is invalid") }
        let c = ClippingCollection(uid: uid, title: name, rank: rank); c.introduction = introduction
        try clippingSave { context.insert(c); log("clippings-created", uid, name) }; return c
    }
    func changeClippingCollection(_ c: ClippingCollection, title: String? = nil, introduction: String? = nil, rank: Double? = nil, removed: Bool? = nil) throws {
        try requireHistoryNow()

        let logical = try Clippings.resolve(context)
        guard let current = logical.collections.first(where: { $0.uid == c.uid }), let rows = logical.collectionRows[c.uid] else { throw Problem.message("This collection isn't here") }
        let name = try title.map(Clippings.title); if let introduction { try Clippings.writing(introduction) }
        guard rank?.isFinite != false, current.deletedAt == nil || removed == false else { throw Problem.message("Restore this collection before editing it") }
        try clippingSave {
            let now = max(Date.now, current.updatedAt.addingTimeInterval(0.001))
            let changed = name.map { $0 != current.title } == true
                || introduction.map { $0 != current.introduction } == true
                || rank.map { $0 != current.rank } == true
            if changed {
                // Retain the displayed snapshot too, so editing its writing never destroys
                // either device's introduction. Only the current snapshot receives edits.
                let snapshot = ClippingCollection(uid: current.uid, title: current.title, rank: current.rank)
                snapshot.introduction = current.introduction; snapshot.createdAt = current.createdAt
                snapshot.updatedAt = current.updatedAt; snapshot.deletedAt = current.deletedAt
                context.insert(snapshot)
                if let name { current.title = name }
                if let introduction { current.introduction = introduction }
                if let rank { current.rank = rank }
            }
            for row in rows {
                if let removed { row.deletedAt = removed ? now : nil }
                // Trashing/restoring cannot overwrite another duplicate's introduction. Keep
                // the chosen metadata winner newer than its retained historical snapshots.
                if row.persistentModelID == current.persistentModelID { row.updatedAt = now }
            }
            log(removed == true ? "clippings-removed" : removed == false ? "clippings-restored" : "clippings-changed", c.uid, c.title)
        }
    }
    @discardableResult func keepClipping(uid: String = UUID().uuidString.lowercased(), collection: String, excerpt: String, source: ClippingSource, comment: String = "", rank: Double? = nil) throws -> Clipping {
        try requireHistoryNow()

        let words = excerpt.trimmingCharacters(in: .whitespacesAndNewlines); try Clippings.writing(words); try Clippings.writing(comment)
        let checked = try source.checked()
        guard !uid.isEmpty, !words.isEmpty, try clipping(uid) == nil, let c = try clippingCollection(collection), c.deletedAt == nil else { throw Problem.message("Choose a live collection and some words to keep; the clipping ID must be new") }
        let order = try rank ?? ((clippings(collection).map(\.rank).max() ?? -1) + 1)
        guard order.isFinite else { throw Problem.message("The clipping rank must be finite") }
        let card = try Clipping(uid: uid, collectionUID: collection, rank: order, excerpt: words, source: checked)
        try clippingSave {
            context.insert(card)
            if !comment.isEmpty { context.insert(ClippingCommentRevision(clippingUID: card.uid, parentUID: nil, comment: comment)) }
            c.updatedAt = max(Date.now, c.updatedAt.addingTimeInterval(0.001)); log("clipping-kept", card.uid, checked.attribution + ", " + checked.place)
        }; return card
    }
    @discardableResult func changeClipping(_ card: Clipping, collection: String? = nil, rank: Double? = nil, removed: Bool? = nil,
                        comment: String? = nil, base: String? = nil, preserveCommentBranch: Bool = false) throws -> String? {
        try requireHistoryNow()

        let logical = try Clippings.resolve(context)
        let id = try logical.cardID(card.uid)
        guard let current = logical.cards.first(where: { $0.uid == id }),
              Clippings.cardSignature(current.excerpt, current.sourceJSON) == Clippings.cardSignature(card.excerpt, card.sourceJSON),
              let rows = logical.cardRows[current.uid] else { throw Problem.message("This clipping isn't here or its identity conflicts with different writing") }
        let card = current
        guard rank?.isFinite != false, card.deletedAt == nil || removed == false else { throw Problem.message("Restore this clipping before editing it") }
        let target = try clippingCollection(collection ?? card.collectionUID)
        guard let target, target.deletedAt == nil || (removed == true && collection == nil && comment == nil && rank == nil) else { throw Problem.message("Restore or choose a live collection first") }
        if let comment {
            try Clippings.writing(comment)
            let heads = try clippingCommentHeads(card.uid)
            let knownBase = base == nil || logical.comments.contains { $0.uid == base && $0.clippingUID == card.uid }
            guard (heads.isEmpty ? base == nil : heads.contains(where: { $0.uid == base })) || (preserveCommentBranch && knownBase) else { throw Problem.message("The comment changed; read its latest version before saving") }
        }
        let movedRank = try collection.map { _ in (try clippings(target.uid).map(\.rank).max() ?? -1) + 1 }
        let revision = comment.map { ClippingCommentRevision(clippingUID: card.uid, parentUID: base, comment: $0) }
        try clippingSave {
            let now = max(Date.now, card.updatedAt.addingTimeInterval(0.001))
            for row in rows {
                row.collectionUID = target.uid; row.rank = rank ?? movedRank ?? card.rank
                row.deletedAt = removed.map { $0 ? now : nil } ?? card.deletedAt; row.updatedAt = now
            }
            if let revision { context.insert(revision) }
            target.updatedAt = max(now, target.updatedAt.addingTimeInterval(0.001))
            log(removed == true ? "clipping-removed" : removed == false ? "clipping-restored" : "clipping-changed", card.uid, card.source?.attribution ?? "")
        }
        return revision?.uid
    }
    func reorderClippings(_ collection: String, ids: [String]) throws {
        try requireHistoryNow()

        let cards = try clippings(collection).filter { $0.deletedAt == nil }
        guard let c = try clippingCollection(collection), c.deletedAt == nil, ids.count == Set(ids).count,
              Set(ids) == Set(cards.map(\.uid)) else { throw Problem.message("The collection changed; reload it before reordering") }
        let rows = try Clippings.resolve(context).cardRows
        try clippingSave { for (i, id) in ids.enumerated() { for row in rows[id] ?? [] { row.rank = Double(i); row.updatedAt = .now } }
            c.updatedAt = max(Date.now, c.updatedAt.addingTimeInterval(0.001)); log("clippings-reordered", collection) }
    }
}
