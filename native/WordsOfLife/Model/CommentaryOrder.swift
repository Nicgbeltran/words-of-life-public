import Foundation
import SwiftData

// Your works, in your order, for Every work (lane Commentary order, docs/lanes/commentary-order.md).
// The author, 2026-10-24: a template "I can change for all time … what first to put on top for
// commentary", and "choose multiple from options not just one". One ordered list does both: the
// works he picked, top first; the rest follow in the library's order. It syncs, so the Mac and the
// iPad order the works alike, and it leads wherever his recent picks led (Every work By group, At a
// glance's first works, the commentary chips), recent picks standing in while it's empty. Which of
// All works / Your works shows stays a choice of each device (EveryWorkStack's @AppStorage).

/// His works in his order. One live record is used (the newest by `updatedAt`, when two devices made
/// one before they synced); it is changed, never deleted, and taking every work out writes an empty
/// list.
@Model
final class CommentaryOrder {
    var uid: String = ""
    var name: String = ""
    /// CommentaryOrder.Template as JSON.
    var templateJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    /// The uid of the one order the app uses.
    static let mine = "mine"

    init(uid: String = CommentaryOrder.mine, name: String = "Your order", template: Template, at: Date = .now) {
        self.uid = uid
        self.name = name
        self.templateJSON = Self.json(template)
        self.createdAt = at
        self.updatedAt = at
    }

    /// The works he picked, top first. Ids the library no longer has are kept, so a work that comes
    /// back keeps its place.
    struct Template: Codable, Equatable, Sendable {
        var works: [String] = []

        var isEmpty: Bool { works.isEmpty }

        /// `id` at the top of his works (added if it wasn't one).
        func movingToTop(_ id: String) -> Template {
            Template(works: [id] + works.filter { $0 != id })
        }

        /// `id` added at the end of his works, or taken out.
        func choosing(_ id: String, _ on: Bool) -> Template {
            Template(works: works.filter { $0 != id } + (on ? [id] : []))
        }

        /// What leads where his recent picks led: his works, then the recent picks that aren't his
        /// works; the recent picks alone while he has none.
        func leading(_ recent: [String]) -> [String] {
            works + recent.filter { !works.contains($0) }
        }
    }

    var template: Template {
        get { (try? JSONDecoder().decode(Template.self, from: Data(templateJSON.utf8))) ?? Template() }
        set { templateJSON = Self.json(newValue) }
    }

    static func json(_ template: Template) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(template)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// Your order in the study's archive (`commentary_order`, a section of its own the web app's restore
/// leaves alone): one row per uid, the newest; a restore brings it back where the archive's is newer.
@MainActor
enum CommentaryOrders {
    static func exportRows(_ records: [CommentaryOrder]) -> [String: Any] {
        var newest: [String: CommentaryOrder] = [:]
        for r in records where (newest[r.uid]?.updatedAt ?? .distantPast) <= r.updatedAt { newest[r.uid] = r }
        return [
            "version": 1,
            "orders": newest.values.sorted { $0.uid < $1.uid }.map { r -> [String: Any] in
                return ["id": r.uid, "name": r.name, "works": r.template.works,
                        "created_at": StudyExport.iso(r.createdAt), "updated_at": StudyExport.iso(r.updatedAt),
                        "deleted_at": StudyExport.iso(r.deletedAt)]
            },
        ]
    }

    /// Brings in each order that's missing here or newer than this study's; returns how many.
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        var newest: [String: CommentaryOrder] = [:]
        for r in try context.fetch(FetchDescriptor<CommentaryOrder>()) where (newest[r.uid]?.updatedAt ?? .distantPast) <= r.updatedAt {
            newest[r.uid] = r
        }
        var changed = 0
        for row in section["orders"] as? [[String: Any]] ?? [] {
            guard let uid = row["id"] as? String, !uid.isEmpty else { continue }
            var seen = Set<String>()
            let works = (row["works"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty && seen.insert($0).inserted }
            let template = CommentaryOrder.Template(works: works)
            let at = WebImport.date(row["updated_at"]) ?? .distantPast
            if let here = newest[uid] {
                guard at > here.updatedAt else { continue }
                here.template = template
                here.name = row["name"] as? String ?? here.name
                here.updatedAt = at
                here.deletedAt = WebImport.date(row["deleted_at"])
            } else {
                let record = CommentaryOrder(uid: uid, name: row["name"] as? String ?? "Your order", template: template, at: at)
                record.createdAt = WebImport.date(row["created_at"]) ?? at
                record.deletedAt = WebImport.date(row["deleted_at"])
                context.insert(record)
                newest[uid] = record
            }
            changed += 1
        }
        return changed
    }
}

extension StudyActions {
    /// His works in his order (empty when he has picked none).
    func commentaryOrder() -> CommentaryOrder.Template {
        newestCommentaryOrder()?.template ?? CommentaryOrder.Template()
    }

    private func newestCommentaryOrder() -> CommentaryOrder? {
        let uid = CommentaryOrder.mine
        return fetch(CommentaryOrder.self, #Predicate { $0.uid == uid && $0.deletedAt == nil }).max { $0.updatedAt < $1.updatedAt }
    }

    /// Keeps his works and their order: the newest record is changed, never removed.
    @discardableResult
    func setCommentaryOrder(_ template: CommentaryOrder.Template, at: Date = .now) throws -> CommentaryOrder {
        try requireHistoryNow()

        let record: CommentaryOrder
        if let existing = newestCommentaryOrder() {
            record = existing
            record.template = template
            record.updatedAt = max(at, existing.updatedAt.addingTimeInterval(0.001))
        } else {
            record = CommentaryOrder(template: template, at: at)
            context.insert(record)
        }
        log("commentary-order", record.uid, "\(template.works.count) works")
        try context.save()
        return record
    }
}

extension AppModel {
    /// Every work Every work can show: the library's commentaries and Spurgeon's expositions, in
    /// the library's order.
    var commentaryWorks: [OpenLibrary.Source] {
        openLibrary.sources(kind: "commentary") + [Sermons.expositions]
    }

    /// His works in his order (redrawn after every change to the study).
    var commentaryOrder: CommentaryOrder.Template {
        _ = revision
        return actions.commentaryOrder()
    }

    func setCommentaryOrder(_ template: CommentaryOrder.Template) {
        do {
            try actions.setCommentaryOrder(template)
            changed()
        } catch {
            problem = "Couldn't keep your works: \(error.localizedDescription)"
        }
    }

    func moveCommentaryToTop(_ id: String) {
        setCommentaryOrder(commentaryOrder.movingToTop(id))
    }

    func chooseCommentary(_ id: String, _ on: Bool) {
        setCommentaryOrder(commentaryOrder.choosing(id, on))
    }
}
