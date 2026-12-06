import Foundation
import SwiftData

/// Visual Phrasing, Arcing & Discourse Flow (Wave 6 Design 2, Decision 214).
/// Strictly CloudKit-safe `@Model`: every attribute defaulted or optional, private phrasing/arcs JSON
/// annotated with `.allowsCloudEncryption`, no `.unique` constraints, and append-only immutable version
/// rows (`versionUID`) so concurrent offline edits on Mac and iPad NEVER overwrite each other in CloudKit —
/// both rows sync cleanly and union-merge deterministically per relation with tombstone-only soft deletion.
@Model
final class DiscourseArc {
    var uid: String = ""
    /// Unique identifier for this immutable CloudKit-synced version row of `uid`.
    var versionUID: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var startVerse: Int = 1
    var endVerse: Int = 1
    @Attribute(.allowsCloudEncryption) var title: String = ""
    @Attribute(.allowsCloudEncryption) var propositionsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var arcsJSON: String = "[]"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    init(
        uid: String = UUID().uuidString.lowercased(),
        versionUID: String = UUID().uuidString.lowercased(),
        resource: String = StudyBible.id,
        book: String,
        chapter: Int,
        startVerse: Int,
        endVerse: Int,
        title: String,
        propositionsJSON: String = "[]",
        arcsJSON: String = "[]",
        createdAt: Date = .now,
        updatedAt: Date = .now,
        deletedAt: Date? = nil
    ) {
        self.uid = uid
        self.versionUID = versionUID
        self.resource = resource
        self.book = book
        self.chapter = chapter
        self.startVerse = startVerse
        self.endVerse = endVerse
        self.title = title
        self.propositionsJSON = propositionsJSON
        self.arcsJSON = arcsJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    var reference: String {
        startVerse == endVerse ? "\(book) \(chapter):\(startVerse)" : "\(book) \(chapter):\(startVerse)–\(endVerse)"
    }
}

/// One clause/proposition line inside a Discourse Arcing diagram.
struct ArcProposition: Identifiable, Codable, Hashable, Sendable {
    var id: String = UUID().uuidString.lowercased()
    var label: String
    var verse: Int
    var text: String
    /// Indentation depth (0...6) expressing grammatical/logical subordination.
    var indent: Int = 0
}

/// Standard Bible-arcing logical relationships (Fuller / Schreiner / Piper arcing conventions).
enum ArcRelationKind: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    // Coordinate relationships
    case series
    case progression
    case alternative
    // Subordinate: Support
    case ground
    case inference
    case causeEffect
    case actionManner
    case comparison
    case negativePositive
    case ideaExplanation
    case questionAnswer
    case generalSpecific
    // Subordinate: Contrast & Condition
    case contrast
    case concession
    case situationResponse
    case conditional
    case temporal
    case locative
    case purpose
    case result

    var id: String { rawValue }

    var code: String {
        switch self {
        case .series: "S"
        case .progression: "Prog"
        case .alternative: "Alt"
        case .ground: "G"
        case .inference: "Inf"
        case .causeEffect: "C/E"
        case .actionManner: "Ac/M"
        case .comparison: "Comp"
        case .negativePositive: "-/+"
        case .ideaExplanation: "Id/Ex"
        case .questionAnswer: "Q/A"
        case .generalSpecific: "G/Sp"
        case .contrast: "Con"
        case .concession: "Conc"
        case .situationResponse: "Sit/R"
        case .conditional: "If-Th"
        case .temporal: "Temp"
        case .locative: "Loc"
        case .purpose: "Pur"
        case .result: "Res"
        }
    }

    var title: String {
        switch self {
        case .series: "Series"
        case .progression: "Progression"
        case .alternative: "Alternative"
        case .ground: "Ground (because / for)"
        case .inference: "Inference (therefore)"
        case .causeEffect: "Cause–Effect"
        case .actionManner: "Action–Manner"
        case .comparison: "Comparison"
        case .negativePositive: "Negative–Positive"
        case .ideaExplanation: "Idea–Explanation"
        case .questionAnswer: "Question–Answer"
        case .generalSpecific: "General–Specific"
        case .contrast: "Contrast (but)"
        case .concession: "Concession (although)"
        case .situationResponse: "Situation–Response"
        case .conditional: "Conditional (if… then)"
        case .temporal: "Temporal (when / until)"
        case .locative: "Locative (where)"
        case .purpose: "Purpose (so that)"
        case .result: "Result (with the result that)"
        }
    }

    var isCoordinate: Bool {
        self == .series || self == .progression || self == .alternative
    }

    var colorName: String {
        switch self {
        case .series, .progression, .alternative: "gold"
        case .ground, .causeEffect, .ideaExplanation, .generalSpecific: "green"
        case .inference, .purpose, .result: "blue"
        case .contrast, .concession, .negativePositive: "rose"
        case .conditional, .temporal, .locative, .situationResponse: "orange"
        case .actionManner, .comparison, .questionAnswer: "purple"
        }
    }
}

/// A curved logical arc linking proposition range `fromIndex...toIndex`, carrying stable
/// proposition IDs (`fromPropID`, `toPropID`) so split/merge edits preserve exact endpoints,
/// plus `updatedAt` and `deletedAt` tombstones for non-destructive removal and multi-device union merge.
struct ArcRelation: Identifiable, Codable, Hashable, Sendable {
    enum MainSide: String, Codable, Hashable, Sendable, CaseIterable {
        case first
        case second
        case equal

        var label: String {
            switch self {
            case .first: "First is main"
            case .second: "Second is main"
            case .equal: "Coordinate (equal)"
            }
        }

        var badgeSymbol: String {
            switch self {
            case .first: "▲"
            case .second: "▼"
            case .equal: "="
            }
        }
    }

    var id: String = UUID().uuidString.lowercased()
    var fromIndex: Int
    var toIndex: Int
    var fromPropID: String? = nil
    var toPropID: String? = nil
    var kind: ArcRelationKind
    var mainSide: MainSide = .first
    var note: String = ""
    var updatedAt: Date = Date.now
    var deletedAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id, fromIndex, toIndex, fromPropID, toPropID, kind, mainSide, note, updatedAt, deletedAt
    }

    init(
        id: String = UUID().uuidString.lowercased(),
        fromIndex: Int,
        toIndex: Int,
        fromPropID: String? = nil,
        toPropID: String? = nil,
        kind: ArcRelationKind,
        mainSide: MainSide = .first,
        note: String = "",
        updatedAt: Date = .now,
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.fromIndex = fromIndex
        self.toIndex = toIndex
        self.fromPropID = fromPropID
        self.toPropID = toPropID
        self.kind = kind
        self.mainSide = mainSide
        self.note = note
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased()
        fromIndex = try c.decode(Int.self, forKey: .fromIndex)
        toIndex = try c.decode(Int.self, forKey: .toIndex)
        fromPropID = try c.decodeIfPresent(String.self, forKey: .fromPropID)
        toPropID = try c.decodeIfPresent(String.self, forKey: .toPropID)
        kind = try c.decode(ArcRelationKind.self, forKey: .kind)
        mainSide = try c.decodeIfPresent(MainSide.self, forKey: .mainSide) ?? (kind.isCoordinate ? .equal : .first)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
    }

    /// Resolves current live endpoints against `propositions`, preferring stable proposition IDs when present.
    nonisolated func resolvedEndpoints(in propositions: [ArcProposition]) -> (from: Int, to: Int)? {
        let f: Int
        if let pid = fromPropID, let idx = propositions.firstIndex(where: { $0.id == pid }) {
            f = idx
        } else if propositions.indices.contains(fromIndex) {
            f = fromIndex
        } else {
            return nil
        }
        let t: Int
        if let pid = toPropID, let idx = propositions.firstIndex(where: { $0.id == pid }) {
            t = idx
        } else if propositions.indices.contains(toIndex) {
            t = toIndex
        } else {
            return nil
        }
        guard f != t else { return nil }
        return (min(f, t), max(f, t))
    }
}

enum DiscourseArcs {
    static let maxVerseSpan = 40
    static let maxPropositions = 250
    static let maxRelations = 300

    static func decodePropositions(_ json: String) -> [ArcProposition] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([ArcProposition].self, from: data) else { return [] }
        return decoded
    }

    static func decodeRelations(_ json: String) -> [ArcRelation] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([ArcRelation].self, from: data) else { return [] }
        return decoded
    }

    static func propositions(of arc: DiscourseArc) -> [ArcProposition] {
        decodePropositions(arc.propositionsJSON)
    }

    static func relations(of arc: DiscourseArc, includeDeleted: Bool = false) -> [ArcRelation] {
        decodeRelations(arc.arcsJSON).filter { includeDeleted || $0.deletedAt == nil }
    }

    static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value),
              let str = String(data: data, encoding: .utf8) else { return "[]" }
        return str
    }

    /// Single deterministic comparator shared across reads, export, and import (independent of SwiftData fetch order).
    /// When `updatedAt` ties, tombstones (`deletedAt != nil`) take deterministic precedence, with `versionUID`
    /// and payload lengths as portable final tie-breaks.
    static func versionRank(_ row: DiscourseArc) -> (Date, Int, String, Int, Int) {
        (row.updatedAt, row.deletedAt != nil ? 1 : 0, row.versionUID.isEmpty ? row.uid : row.versionUID,
         row.propositionsJSON.utf8.count, row.arcsJSON.utf8.count)
    }

    /// Merges two relation lists by `rel.id` so concurrent offline additions on Mac and iPad are BOTH retained.
    /// In non-additive mode, when timestamps tie and tombstones don't conflict, the incoming (higher-`versionRank`)
    /// relation wins so same-tick remaps (split/merge) are never shadowed by an older version row.
    nonisolated static func mergeRelations(local: [ArcRelation], incoming: [ArcRelation], additiveOnly: Bool = false) -> [ArcRelation] {
        var order: [String] = []
        var byID: [String: ArcRelation] = [:]
        for r in local {
            if byID[r.id] == nil { order.append(r.id) }
            byID[r.id] = r
        }
        for r in incoming {
            if let existing = byID[r.id] {
                if !additiveOnly && (r.updatedAt > existing.updatedAt || (r.updatedAt == existing.updatedAt && (r.deletedAt != nil || existing.deletedAt == nil))) {
                    byID[r.id] = r
                }
            } else {
                order.append(r.id)
                byID[r.id] = r
            }
        }
        return order.compactMap { byID[$0] }
    }

    /// Reconciles all immutable CloudKit version rows of the same `uid` deterministically, preserving
    /// concurrent relation additions across devices.
    static func mergedRow(for copies: [DiscourseArc]) -> (winner: DiscourseArc, propositions: [ArcProposition], relations: [ArcRelation], propositionsJSON: String, arcsJSON: String)? {
        let ordered = copies.sorted { versionRank($0) < versionRank($1) }
        guard let newest = ordered.last else { return nil }
        guard ordered.count > 1 else {
            let props = decodePropositions(newest.propositionsJSON)
            let rels = decodeRelations(newest.arcsJSON)
            return (newest, props, rels, newest.propositionsJSON, newest.arcsJSON)
        }
        let props = decodePropositions(newest.propositionsJSON)
        var mergedRels: [ArcRelation] = []
        for copy in ordered {
            mergedRels = mergeRelations(local: mergedRels, incoming: decodeRelations(copy.arcsJSON))
        }
        // Re-sync relation indices from stable proposition IDs when available.
        let synced = mergedRels.map { rel -> ArcRelation in
            var copy = rel
            if let ep = rel.resolvedEndpoints(in: props) {
                copy.fromIndex = ep.from
                copy.toIndex = ep.to
            }
            return copy
        }
        return (newest, props, synced, newest.propositionsJSON, encode(synced))
    }

    /// Atomically splits `propositions[index]` and remaps every relation's indices & stable IDs so
    /// existing arcs stay attached to their exact clauses.
    nonisolated static func splitProposition(
        at index: Int,
        atWord: Int? = nil,
        propositions: [ArcProposition],
        relations: [ArcRelation]
    ) -> (propositions: [ArcProposition], relations: [ArcRelation])? {
        guard propositions.indices.contains(index) else { return nil }
        let words = propositions[index].text.split(separator: " ")
        guard words.count >= 2 else { return nil }
        let splitPoint = max(1, min(words.count - 1, atWord ?? (words.count / 2)))
        let left = words[..<splitPoint].joined(separator: " ")
        let right = words[splitPoint...].joined(separator: " ")

        var nextProps = propositions
        let orig = nextProps[index]
        nextProps[index].text = left
        let rightProp = ArcProposition(label: orig.label + "′", verse: orig.verse, text: right, indent: min(6, orig.indent + 1))
        nextProps.insert(rightProp, at: index + 1)

        let now = Date.now
        let nextRels = relations.map { rel -> ArcRelation in
            var copy = rel
            let origFrom = copy.fromPropID.flatMap { pid in propositions.firstIndex { $0.id == pid } } ?? copy.fromIndex
            let origTo = copy.toPropID.flatMap { pid in propositions.firstIndex { $0.id == pid } } ?? copy.toIndex
            let newFrom = origFrom > index ? origFrom + 1 : origFrom
            let newTo = origTo > index ? origTo + 1 : origTo
            let newFromID = copy.fromPropID ?? (nextProps.indices.contains(newFrom) ? nextProps[newFrom].id : nil)
            let newToID = copy.toPropID ?? (nextProps.indices.contains(newTo) ? nextProps[newTo].id : nil)
            if newFrom != copy.fromIndex || newTo != copy.toIndex || newFromID != copy.fromPropID || newToID != copy.toPropID {
                copy.fromIndex = newFrom
                copy.toIndex = newTo
                copy.fromPropID = newFromID
                copy.toPropID = newToID
                copy.updatedAt = max(now, copy.updatedAt.addingTimeInterval(0.001))
            }
            return copy
        }
        return (nextProps, nextRels)
    }

    /// Atomically merges `propositions[index]` with `propositions[index + 1]` and remaps every
    /// relation's indices & stable IDs (advancing `updatedAt` so remapped relations always beat pre-merge
    /// version rows, and soft-tombstoning only an arc that connected solely those two merged clauses).
    nonisolated static func mergeProposition(
        at index: Int,
        propositions: [ArcProposition],
        relations: [ArcRelation]
    ) -> (propositions: [ArcProposition], relations: [ArcRelation])? {
        guard index >= 0, index + 1 < propositions.count else { return nil }
        let keptID = propositions[index].id
        let mergedAwayID = propositions[index + 1].id

        var nextProps = propositions
        nextProps[index].text = nextProps[index].text + " " + nextProps[index + 1].text
        nextProps.remove(at: index + 1)

        let now = Date.now
        let nextRels = relations.map { rel -> ArcRelation in
            var copy = rel
            let origFrom = copy.fromPropID.flatMap { pid in propositions.firstIndex { $0.id == pid } } ?? copy.fromIndex
            let origTo = copy.toPropID.flatMap { pid in propositions.firstIndex { $0.id == pid } } ?? copy.toIndex
            let remap: (Int) -> Int = { i in
                if i == index + 1 { return index }
                if i > index + 1 { return i - 1 }
                return i
            }
            let nf = remap(origFrom)
            let nt = remap(origTo)
            let newFromID = (copy.fromPropID == mergedAwayID) ? keptID : (copy.fromPropID ?? (nextProps.indices.contains(nf) ? nextProps[nf].id : nil))
            let newToID = (copy.toPropID == mergedAwayID) ? keptID : (copy.toPropID ?? (nextProps.indices.contains(nt) ? nextProps[nt].id : nil))
            var changed = (nf != copy.fromIndex || nt != copy.toIndex || newFromID != copy.fromPropID || newToID != copy.toPropID)
            copy.fromIndex = nf
            copy.toIndex = nt
            copy.fromPropID = newFromID
            copy.toPropID = newToID
            if nf == nt && copy.deletedAt == nil {
                copy.deletedAt = now
                changed = true
            }
            if changed {
                copy.updatedAt = max(now, copy.updatedAt.addingTimeInterval(0.001))
            }
            return copy
        }
        return (nextProps, nextRels)
    }

    /// Splits NASB95 verses into natural discourse propositions (clause boundaries: `;`, `:`, `.`,
    /// or major conjunction commas), optionally seeding indentation depth from MACULA clause outlines.
    nonisolated static func seedPropositions(
        verses: [(verse: Int, text: String)],
        syntaxOutline: SyntaxData.Outline? = nil
    ) -> [ArcProposition] {
        var depthByVerse: [Int: Int] = [:]
        if let outline = syntaxOutline {
            for line in outline.lines {
                if let v = line.units.first?.verse {
                    let clamped = max(0, min(4, line.depth))
                    depthByVerse[v] = min(depthByVerse[v] ?? clamped, clamped)
                }
            }
        }

        let boundaryRegex = try? NSRegularExpression(
            pattern: "(?:(?<=[;:.?!])\\s+|(?<=,)\\s+(?=(?:for|because|therefore|but|yet|so that|in order that|although|though|if|unless|who|which|that)\\b))",
            options: [.caseInsensitive]
        )
        let letters = Array("abcdefghijklmnopqrstuvwxyz")

        var out: [ArcProposition] = []
        for v in verses {
            let trimmed = v.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            var chunks: [String] = []
            if let regex = boundaryRegex {
                let ns = trimmed as NSString
                let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
                var cursor = 0
                for m in matches {
                    if m.range.location > cursor {
                        let piece = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !piece.isEmpty { chunks.append(piece) }
                    }
                    cursor = NSMaxRange(m.range)
                }
                if cursor < ns.length {
                    let tail = ns.substring(from: cursor).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tail.isEmpty { chunks.append(tail) }
                }
            }
            if chunks.isEmpty { chunks = [trimmed] }

            let baseDepth = depthByVerse[v.verse] ?? 0
            for (idx, chunk) in chunks.enumerated() {
                let suffix = chunks.count > 1 ? String(letters[idx % letters.count]) : ""
                let subIndent = idx == 0 ? baseDepth : min(5, baseDepth + 1)
                out.append(ArcProposition(
                    label: "\(v.verse)\(suffix)",
                    verse: v.verse,
                    text: chunk,
                    indent: subIndent
                ))
            }
        }
        return out
    }

    /// Exports a Discourse Arc diagram to a clean Markdown outline (including explicit main-point direction)
    /// ready to save into a synced Note.
    nonisolated static func markdownOutline(title: String, reference: String, propositions: [ArcProposition], relations: [ArcRelation]) -> String {
        let liveRels = relations.filter { $0.deletedAt == nil }
        var lines: [String] = ["# \(title) (\(reference))", ""]
        for (idx, prop) in propositions.enumerated() {
            let pad = String(repeating: "  ", count: max(0, min(6, prop.indent)))
            let rels = liveRels.filter { rel in
                guard let ep = rel.resolvedEndpoints(in: propositions) else { return false }
                return ep.from == idx || ep.to == idx
            }
            let tag = rels.isEmpty ? "" : " *[" + rels.compactMap { rel -> String? in
                guard let ep = rel.resolvedEndpoints(in: propositions) else { return nil }
                return "\(rel.kind.code) \(rel.mainSide.badgeSymbol) \(propositions[safe: ep.from]?.label ?? "")–\(propositions[safe: ep.to]?.label ?? "")"
            }.joined(separator: "; ") + "]*"
            lines.append("\(pad)- **\(prop.label)** \(prop.text)\(tag)")
        }
        if !liveRels.isEmpty {
            lines.append("")
            lines.append("## Logical Arcs")
            for rel in liveRels {
                guard let ep = rel.resolvedEndpoints(in: propositions) else { continue }
                let a = propositions[safe: ep.from]?.label ?? "#\(ep.from + 1)"
                let b = propositions[safe: ep.to]?.label ?? "#\(ep.to + 1)"
                let mainTag: String
                switch rel.mainSide {
                case .first: mainTag = " [Main: \(a)]"
                case .second: mainTag = " [Main: \(b)]"
                case .equal: mainTag = " [Coordinate]"
                }
                let notePart = rel.note.isEmpty ? "" : " — \(rel.note)"
                lines.append("- **\(a) → \(b)**: \(rel.kind.title)\(mainTag)\(notePart)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Archive v8 Export & Import

    static func exportRows(_ arcs: [DiscourseArc], iso: (Date?) -> Any) -> [[String: Any]] {
        let grouped = Dictionary(grouping: arcs.filter { !$0.uid.isEmpty }, by: \.uid)
        var out: [(created: Date, uid: String, row: [String: Any])] = []
        for (uid, copies) in grouped {
            guard let merged = mergedRow(for: copies) else { continue }
            let a = merged.winner
            out.append((a.createdAt, uid, [
                "id": a.uid,
                "version_id": a.versionUID,
                "resource": a.resource,
                "book": a.book,
                "chapter": a.chapter,
                "start_verse": a.startVerse,
                "end_verse": a.endVerse,
                "title": a.title,
                "propositions_json": merged.propositionsJSON,
                "arcs_json": merged.arcsJSON,
                "created_at": iso(a.createdAt),
                "updated_at": iso(a.updatedAt),
                "deleted_at": iso(a.deletedAt),
            ]))
        }
        return out.sorted { ($0.created, $0.uid) < ($1.created, $1.uid) }.map(\.row)
    }

    /// Additive, non-destructive import: new arcs are inserted whole; existing arcs with the same UID
    /// keep local propositions and local relations intact while appending a new immutable version row
    /// merging any relations present in the archive that are absent locally.
    @MainActor @discardableResult
    static func importRows(_ rows: [[String: Any]], context: ModelContext) -> Int {
        guard !rows.isEmpty else { return 0 }
        let existing = (try? context.fetch(FetchDescriptor<DiscourseArc>())) ?? []
        let grouped = Dictionary(grouping: existing.filter { !$0.uid.isEmpty }, by: \.uid)
        var currentByUID: [String: (winner: DiscourseArc, propositions: [ArcProposition], relations: [ArcRelation])] = [:]
        for (uid, copies) in grouped {
            if let merged = mergedRow(for: copies) {
                currentByUID[uid] = (merged.winner, merged.propositions, merged.relations)
            }
        }

        let fmtFrac = ISO8601DateFormatter()
        fmtFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fmtPlain = ISO8601DateFormatter()
        fmtPlain.formatOptions = [.withInternetDateTime]
        func parseDate(_ raw: Any?) -> Date? {
            guard let s = raw as? String, !s.isEmpty else { return nil }
            return fmtFrac.date(from: s) ?? fmtPlain.date(from: s)
        }

        var imported = 0
        for row in rows {
            guard let uid = row["id"] as? String, !uid.isEmpty,
                  let book = row["book"] as? String, !book.isEmpty,
                  let chapter = (row["chapter"] as? NSNumber)?.intValue, chapter > 0 else { continue }
            let resource = row["resource"] as? String ?? StudyBible.id
            let startV = max(1, (row["start_verse"] as? NSNumber)?.intValue ?? 1)
            let endV = max(startV, (row["end_verse"] as? NSNumber)?.intValue ?? startV)
            let title = (row["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let propsJSON = row["propositions_json"] as? String ?? "[]"
            let arcsJSON = row["arcs_json"] as? String ?? "[]"
            let createdAt = parseDate(row["created_at"]) ?? .now
            let updatedAt = parseDate(row["updated_at"]) ?? createdAt
            let deletedAt = parseDate(row["deleted_at"])

            if let current = currentByUID[uid] {
                let incomingRels = decodeRelations(arcsJSON)
                let mergedRels = mergeRelations(local: current.relations, incoming: incomingRels, additiveOnly: true)
                let localProps = current.propositions
                let resolvedProps = localProps.isEmpty ? decodePropositions(propsJSON) : localProps
                if mergedRels.count > current.relations.count || (localProps.isEmpty && !resolvedProps.isEmpty) {
                    let appendedUpdatedAt = max(Date.now, max(current.winner.updatedAt, updatedAt).addingTimeInterval(0.001))
                    let appended = DiscourseArc(
                        uid: uid,
                        versionUID: UUID().uuidString.lowercased(),
                        resource: current.winner.resource,
                        book: current.winner.book,
                        chapter: current.winner.chapter,
                        startVerse: current.winner.startVerse,
                        endVerse: current.winner.endVerse,
                        title: current.winner.title,
                        propositionsJSON: encode(resolvedProps),
                        arcsJSON: encode(mergedRels),
                        createdAt: current.winner.createdAt,
                        updatedAt: appendedUpdatedAt,
                        deletedAt: current.winner.deletedAt
                    )
                    context.insert(appended)
                    currentByUID[uid] = (appended, resolvedProps, mergedRels)
                    imported += 1
                }
            } else {
                let versionUID = (row["version_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString.lowercased()
                let arc = DiscourseArc(
                    uid: uid,
                    versionUID: versionUID,
                    resource: resource,
                    book: book,
                    chapter: chapter,
                    startVerse: startV,
                    endVerse: endV,
                    title: title.isEmpty ? "\(book) \(chapter):\(startV)–\(endV)" : title,
                    propositionsJSON: propsJSON,
                    arcsJSON: arcsJSON,
                    createdAt: createdAt,
                    updatedAt: updatedAt,
                    deletedAt: deletedAt
                )
                context.insert(arc)
                currentByUID[uid] = (arc, decodePropositions(propsJSON), decodeRelations(arcsJSON))
                imported += 1
            }
        }
        return imported
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension StudyActions {
    private func arcCopies(_ uid: String) -> [DiscourseArc] {
        fetch(DiscourseArc.self).filter { $0.uid == uid }
    }

    func discourseArcs(includeDeleted: Bool = false) -> [DiscourseArc] {
        let grouped = Dictionary(grouping: fetch(DiscourseArc.self).filter { !$0.uid.isEmpty }, by: \.uid)
        var winners: [DiscourseArc] = []
        for (_, copies) in grouped {
            guard let merged = DiscourseArcs.mergedRow(for: copies) else { continue }
            if includeDeleted || merged.winner.deletedAt == nil {
                winners.append(merged.winner)
            }
        }
        return winners.sorted { ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid) }
    }

    func discourseArc(_ uid: String) -> DiscourseArc? {
        discourseArcs(includeDeleted: true).first { $0.uid == uid }
    }

    func arcPropositions(_ arc: DiscourseArc) -> [ArcProposition] {
        let copies = arcCopies(arc.uid)
        return DiscourseArcs.mergedRow(for: copies.isEmpty ? [arc] : copies)?.propositions ?? DiscourseArcs.propositions(of: arc)
    }

    func arcRelations(_ arc: DiscourseArc, includeDeleted: Bool = false) -> [ArcRelation] {
        let copies = arcCopies(arc.uid)
        let all = DiscourseArcs.mergedRow(for: copies.isEmpty ? [arc] : copies)?.relations ?? DiscourseArcs.decodeRelations(arc.arcsJSON)
        return all.filter { includeDeleted || $0.deletedAt == nil }
    }

    @discardableResult
    func createDiscourseArc(
        book: String,
        chapter: Int,
        startVerse: Int,
        endVerse: Int,
        title: String,
        propositions: [ArcProposition]
    ) throws -> DiscourseArc {
        try requireHistoryNow()
        let s = max(1, startVerse)
        let e = max(s, endVerse)
        guard e - s + 1 <= DiscourseArcs.maxVerseSpan else {
            throw Problem.message("Arc up to \(DiscourseArcs.maxVerseSpan) verses per diagram — narrow the passage range first.")
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { throw Problem.message("Give the discourse arc a title") }
        guard propositions.count <= DiscourseArcs.maxPropositions else {
            throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxPropositions) propositions")
        }
        let arc = DiscourseArc(
            book: book,
            chapter: chapter,
            startVerse: s,
            endVerse: e,
            title: cleanTitle,
            propositionsJSON: DiscourseArcs.encode(propositions),
            arcsJSON: "[]"
        )
        context.insert(arc)
        try context.save()
        return arc
    }

    /// Appends a NEW immutable `DiscourseArc` version row for `arc.uid` so CloudKit syncs concurrent
    /// offline edits from multiple devices cleanly without overwriting either device's relations.
    @discardableResult
    func updateDiscourseArc(
        _ arc: DiscourseArc,
        title: String? = nil,
        propositions: [ArcProposition]? = nil,
        relations: [ArcRelation]? = nil,
        deletedAt: Date?? = nil
    ) throws -> DiscourseArc {
        try requireHistoryNow()
        let copies = arcCopies(arc.uid)
        let current = DiscourseArcs.mergedRow(for: copies.isEmpty ? [arc] : copies)
        let base = current?.winner ?? arc

        let resolvedTitle: String
        if let title {
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedTitle = clean.isEmpty ? base.title : clean
        } else {
            resolvedTitle = base.title
        }
        let resolvedProps = propositions ?? current?.propositions ?? DiscourseArcs.propositions(of: base)
        let resolvedRels = relations ?? current?.relations ?? DiscourseArcs.decodeRelations(base.arcsJSON)

        guard resolvedProps.count <= DiscourseArcs.maxPropositions else {
            throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxPropositions) propositions")
        }
        let liveRelCount = resolvedRels.filter { $0.deletedAt == nil }.count
        guard liveRelCount <= DiscourseArcs.maxRelations else {
            throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxRelations) live logical arcs")
        }

        let resolvedDeleted: Date? = deletedAt ?? base.deletedAt
        let nextUpdated = max(Date.now, base.updatedAt.addingTimeInterval(0.001))
        let nextVersion = DiscourseArc(
            uid: base.uid,
            versionUID: UUID().uuidString.lowercased(),
            resource: base.resource,
            book: base.book,
            chapter: base.chapter,
            startVerse: base.startVerse,
            endVerse: base.endVerse,
            title: resolvedTitle,
            propositionsJSON: DiscourseArcs.encode(resolvedProps),
            arcsJSON: DiscourseArcs.encode(resolvedRels),
            createdAt: base.createdAt,
            updatedAt: nextUpdated,
            deletedAt: resolvedDeleted
        )
        context.insert(nextVersion)
        try context.save()
        return nextVersion
    }

    func indentDiscourseArcProposition(_ arc: DiscourseArc, index: Int, indent: Int) throws {
        var props = arcPropositions(arc)
        guard props.indices.contains(index) else { throw Problem.message("Proposition index out of bounds") }
        props[index].indent = max(0, min(6, indent))
        try updateDiscourseArc(arc, propositions: props)
    }

    func splitDiscourseArcProposition(_ arc: DiscourseArc, index: Int, atWord: Int? = nil) throws {
        let props = arcPropositions(arc)
        let rels = arcRelations(arc, includeDeleted: true)
        guard props.count < DiscourseArcs.maxPropositions else {
            throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxPropositions) propositions")
        }
        guard let result = DiscourseArcs.splitProposition(at: index, atWord: atWord, propositions: props, relations: rels) else {
            throw Problem.message("Choose a proposition with at least two words to split")
        }
        try updateDiscourseArc(arc, propositions: result.propositions, relations: result.relations)
    }

    func mergeDiscourseArcPropositions(_ arc: DiscourseArc, index: Int) throws {
        let props = arcPropositions(arc)
        let rels = arcRelations(arc, includeDeleted: true)
        guard let result = DiscourseArcs.mergeProposition(at: index, propositions: props, relations: rels) else {
            throw Problem.message("Choose a proposition with a following clause to merge")
        }
        try updateDiscourseArc(arc, propositions: result.propositions, relations: result.relations)
    }

    @discardableResult
    func addDiscourseArcRelation(
        _ arc: DiscourseArc,
        fromIndex: Int,
        toIndex: Int,
        kind: ArcRelationKind,
        mainSide: ArcRelation.MainSide? = nil,
        note: String = ""
    ) throws -> ArcRelation {
        let props = arcPropositions(arc)
        let lo = min(fromIndex, toIndex), hi = max(fromIndex, toIndex)
        guard lo != hi, props.indices.contains(lo), props.indices.contains(hi) else {
            throw Problem.message("Choose two distinct propositions on this diagram")
        }
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanNote.count <= 2000 else { throw Problem.message("Keep an arc note to 2,000 characters") }
        var rels = arcRelations(arc, includeDeleted: true)
        guard rels.filter({ $0.deletedAt == nil }).count < DiscourseArcs.maxRelations else {
            throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxRelations) live logical arcs")
        }
        let resolvedMain = kind.isCoordinate ? .equal : (mainSide ?? .first)
        let rel = ArcRelation(
            fromIndex: lo,
            toIndex: hi,
            fromPropID: props[lo].id,
            toPropID: props[hi].id,
            kind: kind,
            mainSide: resolvedMain,
            note: cleanNote,
            updatedAt: .now,
            deletedAt: nil
        )
        rels.append(rel)
        try updateDiscourseArc(arc, relations: rels)
        return rel
    }

    func updateDiscourseArcRelation(
        _ arc: DiscourseArc,
        relationID: String,
        kind: ArcRelationKind? = nil,
        mainSide: ArcRelation.MainSide? = nil,
        note: String? = nil
    ) throws {
        var rels = arcRelations(arc, includeDeleted: true)
        guard let idx = rels.firstIndex(where: { $0.id == relationID && $0.deletedAt == nil }) else {
            throw Problem.message("Logical arc not found")
        }
        if let kind { rels[idx].kind = kind }
        if let mainSide {
            rels[idx].mainSide = rels[idx].kind.isCoordinate ? .equal : mainSide
        } else if rels[idx].kind.isCoordinate {
            rels[idx].mainSide = .equal
        }
        if let note {
            let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count <= 2000 else { throw Problem.message("Keep an arc note to 2,000 characters") }
            rels[idx].note = clean
        }
        rels[idx].updatedAt = max(Date.now, rels[idx].updatedAt.addingTimeInterval(0.001))
        try updateDiscourseArc(arc, relations: rels)
    }

    /// Tombstone-only removal of a logical arc (recoverable via `restoreDiscourseArcRelation`).
    func removeDiscourseArcRelation(_ arc: DiscourseArc, relationID: String) throws {
        var rels = arcRelations(arc, includeDeleted: true)
        guard let idx = rels.firstIndex(where: { $0.id == relationID }) else {
            throw Problem.message("Logical arc not found")
        }
        let nextTime = max(Date.now, rels[idx].updatedAt.addingTimeInterval(0.001))
        rels[idx].deletedAt = nextTime
        rels[idx].updatedAt = nextTime
        try updateDiscourseArc(arc, relations: rels)
    }

    func restoreDiscourseArcRelation(_ arc: DiscourseArc, relationID: String) throws {
        let props = arcPropositions(arc)
        var rels = arcRelations(arc, includeDeleted: true)
        guard let idx = rels.firstIndex(where: { $0.id == relationID }) else {
            throw Problem.message("Removed logical arc not found")
        }
        guard rels[idx].resolvedEndpoints(in: props) != nil else {
            throw Problem.message("This arc’s clauses were merged together and cannot be restored")
        }
        if rels[idx].deletedAt != nil {
            guard rels.filter({ $0.deletedAt == nil }).count < DiscourseArcs.maxRelations else {
                throw Problem.message("A discourse arc holds at most \(DiscourseArcs.maxRelations) live logical arcs")
            }
        }
        rels[idx].deletedAt = nil
        rels[idx].updatedAt = max(Date.now, rels[idx].updatedAt.addingTimeInterval(0.001))
        try updateDiscourseArc(arc, relations: rels)
    }

    /// Soft-deletes a discourse arc via an immutable tombstone version row (never hard-deletes).
    func trashDiscourseArc(_ arc: DiscourseArc) throws {
        try updateDiscourseArc(arc, deletedAt: .some(.now))
    }
}
