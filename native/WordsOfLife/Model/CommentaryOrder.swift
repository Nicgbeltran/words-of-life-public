import Foundation
import SwiftData

// Your works, in your order, for Every work (lane Commentary order, docs/lanes/commentary-order.md).
// The author, 2026-10-24: a template "I can change for all time … what first to put on top for
// commentary", and "choose multiple from options not just one". One ordered list does both: the
// works he picked, top first; the rest follow. It syncs, so the Mac and the iPad order the works
// alike, and it leads wherever his recent picks led (Every work By group, At a glance's first works,
// the commentary chips), recent picks standing in while it's empty. Which of All works / Your works
// shows stays a choice of each device (EveryWorkStack's @AppStorage).
//
// Lane Commentary templates (docs/lanes/commentary-templates.md), the author, 2026-12-07: "make
// templates that USE ALL my commentaries in order I like and then when I read a verse, it will
// merely show those that actually have notes on the verse". So every work has a place (the works
// he didn't tick follow in his order, `others`, not the library's), he can drag the works in Every
// source itself (`dropping`), and he can keep several templates, each a record of its own (the
// first, uid `mine`, is "Your order"). Which template shows is a choice of each device
// (AppModel.commentaryTemplate), as the Order is.

/// One template: his works in his order. Per uid, the newest record by `updatedAt` is the one used
/// (two devices can make one before they sync); a template is removed only by setting `deletedAt` on
/// that newest record, so a removal on one device beats an older live copy from another. Taking
/// every work out writes an empty list.
@Model
final class CommentaryOrder {
    var uid: String = ""
    var name: String = ""
    /// CommentaryOrder.Template as JSON.
    var templateJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    /// The uid of the first template, Your order (the one order there was before lane Commentary
    /// templates); others get a UUID.
    static let mine = "mine"
    static let firstName = "Your order"
    static let newName = "New template"

    init(uid: String = CommentaryOrder.mine, name: String = CommentaryOrder.firstName, template: Template, at: Date = .now) {
        self.uid = uid
        self.name = name
        self.templateJSON = Self.json(template)
        self.createdAt = at
        self.updatedAt = at
    }

    /// The works he picked, top first, then the other works in his order. Ids the library no longer
    /// has are kept, so a work that comes back keeps its place; works in neither list (new to the
    /// library) follow in the library's order.
    struct Template: Codable, Equatable, Sendable {
        var works: [String] = []
        /// The works he didn't pick, in his order (lane Commentary templates). Empty: the library's.
        var others: [String] = []

        init(works: [String] = [], others: [String] = []) {
            self.works = works
            self.others = others.filter { !works.contains($0) }
        }

        // Records written before lane Commentary templates have no `others`; it's written only when
        // there is one, so an untouched template's JSON stays as it was.
        private enum CodingKeys: String, CodingKey { case works, others }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(works: try c.decodeIfPresent([String].self, forKey: .works) ?? [],
                      others: try c.decodeIfPresent([String].self, forKey: .others) ?? [])
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(works, forKey: .works)
            if !others.isEmpty { try c.encode(others, forKey: .others) }
        }

        var isEmpty: Bool { works.isEmpty }

        /// `id` at the top of his works (added if it wasn't one).
        func movingToTop(_ id: String) -> Template {
            Template(works: [id] + works.filter { $0 != id }, others: others)
        }

        /// `id` added at the end of his works, or taken out to the top of the others (just below them,
        /// where it was).
        func choosing(_ id: String, _ on: Bool) -> Template {
            let rest = works.filter { $0 != id }
            if on { return Template(works: rest + [id], others: others) }
            return Template(works: rest, others: (works.contains(id) ? [id] : []) + others.filter { $0 != id })
        }

        /// What leads where his recent picks led: his works, then the recent picks that aren't his
        /// works; the recent picks alone while he has none.
        func leading(_ recent: [String]) -> [String] {
            works + recent.filter { !works.contains($0) }
        }

        /// Every work's place: his works, the others in his order, then `library`'s works in neither.
        func full(_ library: [String]) -> [String] {
            var seen = Set<String>()
            return (works + others + library).filter { seen.insert($0).inserted }
        }

        /// Where a work not his comes among the others: his order, then the library's (`order`).
        func otherRank(_ id: String, library order: Int) -> (Int, Int) {
            (others.firstIndex(of: id) ?? Int.max, order)
        }

        /// The others back in the library's order (his works stay).
        var resettingOthers: Template { Template(works: works) }

        /// After a drag in Every source: `dragged` lands on `target`'s place, before it when dragged
        /// up the list he sees (`shown`), after it when dragged down. Only that one move changes his
        /// order; while the template has placed no work at all, the works on the verse first take
        /// the order showing (By group, Oldest, Shortest), so the drop keeps what he sees. Every work
        /// gets its place in the result (`library` fills in the ones the template hadn't placed).
        /// With `crossing` (the Your works / Others headings showing) the dragged work joins the
        /// target's list; otherwise it stays in its own.
        func dropping(_ dragged: String, onto target: String, shown: [String], library: [String], crossing: Bool) -> Template {
            guard dragged != target else { return self }
            var order = full(library + shown + [dragged, target])
            if works.isEmpty && others.isEmpty {
                // Nothing placed yet: what he sees, the shown works in the places they had.
                var seen = Set<String>()
                let showing = shown.filter { seen.insert($0).inserted }
                let slots = order.indices.filter { seen.contains(order[$0]) }
                for (slot, id) in zip(slots, showing) { order[slot] = id }
            }
            // Up or down as he dragged it on screen (his order's places when either isn't shown).
            let up: Bool
            if let from = shown.firstIndex(of: dragged), let to = shown.firstIndex(of: target) {
                up = from > to
            } else {
                up = (order.firstIndex(of: dragged) ?? 0) > (order.firstIndex(of: target) ?? 0)
            }
            order.removeAll { $0 == dragged }
            guard let at = order.firstIndex(of: target) else { return self }
            order.insert(dragged, at: up ? at : at + 1)
            var picked = Set(works)
            if crossing {
                if picked.contains(target) { picked.insert(dragged) } else { picked.remove(dragged) }
            }
            return Template(works: order.filter { picked.contains($0) }, others: order.filter { !picked.contains($0) })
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

/// His templates in the study's archive (`commentary_order`, a section of its own the web app's
/// restore leaves alone): one row per uid, the newest, removed ones too (with `deleted_at`); a restore
/// brings each in where the archive's is newer, and never brings a removed one back.
@MainActor
enum CommentaryOrders {
    /// Which of two records of one template is the one used: the later `updatedAt`; on a tie the
    /// removed one, then the larger JSON, so every device and the archive pick the same.
    static func newer(_ a: CommentaryOrder, than b: CommentaryOrder) -> Bool {
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        if (a.deletedAt != nil) != (b.deletedAt != nil) { return a.deletedAt != nil }
        return a.templateJSON > b.templateJSON
    }

    /// The newest record of each template (removed ones included), and the templates removed: any
    /// record of a uid with `deletedAt` (Your order never), so a removal crossing an edit, or an
    /// older copy from another device or an archive, never brings one back.
    static func newest(_ records: [CommentaryOrder]) -> (records: [String: CommentaryOrder], removed: Set<String>) {
        var newest: [String: CommentaryOrder] = [:]
        var removed = Set<String>()
        for r in records {
            if newest[r.uid].map({ newer(r, than: $0) }) ?? true { newest[r.uid] = r }
            if r.deletedAt != nil && r.uid != CommentaryOrder.mine { removed.insert(r.uid) }
        }
        return (newest, removed)
    }

    static func exportRows(_ records: [CommentaryOrder]) -> [String: Any] {
        let (latest, removed) = Self.newest(records)
        return [
            "version": 1,
            "orders": latest.values.sorted { $0.uid < $1.uid }.map { r -> [String: Any] in
                let template = r.template
                let deleted = removed.contains(r.uid) ? (r.deletedAt ?? records.compactMap { $0.uid == r.uid ? $0.deletedAt : nil }.max()) : nil
                return ["id": r.uid, "name": r.name, "works": template.works, "others": template.others,
                        "created_at": StudyExport.iso(r.createdAt), "updated_at": StudyExport.iso(r.updatedAt),
                        "deleted_at": StudyExport.iso(deleted)]
            },
        ]
    }

    /// Brings in each template that's missing here or newer than this study's; returns how many. A
    /// row without `others` (written before lane Commentary templates) keeps the others here; a
    /// removal comes in, and a removed one here stays removed.
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        var (latest, removed) = Self.newest(try context.fetch(FetchDescriptor<CommentaryOrder>()))
        func ids(_ value: Any?) -> [String] {
            var seen = Set<String>()
            return (value as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty && seen.insert($0).inserted }
        }
        var changed = 0
        for row in section["orders"] as? [[String: Any]] ?? [] {
            guard let uid = row["id"] as? String, !uid.isEmpty else { continue }
            let works = ids(row["works"])
            let at = WebImport.date(row["updated_at"]) ?? .distantPast
            let deleted = uid == CommentaryOrder.mine ? nil : WebImport.date(row["deleted_at"])
            if let here = latest[uid] {
                guard at > here.updatedAt else { continue }
                let others = row["others"] == nil ? here.template.others : ids(row["others"])
                here.template = CommentaryOrder.Template(works: works, others: others)
                here.name = row["name"] as? String ?? here.name
                here.updatedAt = at
                if removed.contains(uid) { here.deletedAt = here.deletedAt ?? deleted ?? at } else { here.deletedAt = deleted }
            } else {
                let template = CommentaryOrder.Template(works: works, others: ids(row["others"]))
                let record = CommentaryOrder(uid: uid, name: row["name"] as? String ?? CommentaryOrder.firstName, template: template, at: at)
                record.createdAt = WebImport.date(row["created_at"]) ?? at
                record.deletedAt = deleted
                context.insert(record)
                latest[uid] = record
            }
            if deleted != nil { removed.insert(uid) }
            changed += 1
        }
        return changed
    }
}

extension StudyActions {
    private func commentaryOrderRecords() -> (records: [String: CommentaryOrder], removed: Set<String>) {
        CommentaryOrders.newest(fetch(CommentaryOrder.self))
    }

    /// His templates, Your order first, then by when each was made. Your order stands in (not yet
    /// kept) while he has none, and is always there.
    func commentaryTemplates() -> [(uid: String, name: String)] {
        let (records, removed) = commentaryOrderRecords()
        let live = records.values.filter { !removed.contains($0.uid) }
            .sorted { (a: CommentaryOrder, b: CommentaryOrder) -> Bool in
                let first = (a.uid == CommentaryOrder.mine ? 0 : 1, b.uid == CommentaryOrder.mine ? 0 : 1)
                if first.0 != first.1 { return first.0 < first.1 }
                if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
                return a.uid < b.uid
            }
        let named = live.map { ($0.uid, $0.name.isEmpty ? ($0.uid == CommentaryOrder.mine ? CommentaryOrder.firstName : CommentaryOrder.newName) : $0.name) }
        return named.contains { $0.0 == CommentaryOrder.mine } ? named : [(CommentaryOrder.mine, CommentaryOrder.firstName)] + named
    }

    /// The template to show for a device's choice: that one while it's kept, else Your order (one
    /// removed on another device, or never known here, falls back).
    func liveCommentaryTemplate(_ uid: String) -> String {
        commentaryTemplates().contains { $0.uid == uid } ? uid : CommentaryOrder.mine
    }

    /// A template's works in its order (empty when it has none, or was removed).
    func commentaryOrder(_ uid: String = CommentaryOrder.mine) -> CommentaryOrder.Template {
        let (records, removed) = commentaryOrderRecords()
        guard !removed.contains(uid), let record = records[uid] else { return CommentaryOrder.Template() }
        return record.template
    }

    /// Keeps a template's works and their order: its newest record is changed, never removed. Your
    /// order's record is made the first time; any other template must be kept already (a removed one
    /// is refused, never brought back).
    @discardableResult
    func setCommentaryOrder(_ template: CommentaryOrder.Template, uid: String = CommentaryOrder.mine, at: Date = .now) throws -> CommentaryOrder {
        try requireHistoryNow()
        let (records, removed) = commentaryOrderRecords()
        guard !removed.contains(uid) else { throw Problem.message("That template was removed") }
        let record: CommentaryOrder
        if let existing = records[uid] {
            record = existing
            record.template = template
            record.updatedAt = max(at, existing.updatedAt.addingTimeInterval(0.001))
        } else if uid == CommentaryOrder.mine {
            record = CommentaryOrder(template: template, at: at)
            context.insert(record)
        } else {
            throw Problem.message("No such template")
        }
        log("commentary-order", record.uid, "\(template.works.count) works, \(template.others.count) others")
        try context.save()
        return record
    }

    /// A new template named `name`, starting as `template` (a new uid: the only way, beside Your
    /// order's first write, that a record is made).
    @discardableResult
    func newCommentaryTemplate(named name: String, _ template: CommentaryOrder.Template, at: Date = .now) throws -> CommentaryOrder {
        try requireHistoryNow()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = CommentaryOrder(uid: UUID().uuidString, name: trimmed.isEmpty ? CommentaryOrder.newName : trimmed, template: template, at: at)
        context.insert(record)
        log("commentary-template-new", record.uid, record.name)
        try context.save()
        return record
    }

    /// A template's name (Your order's too); its newest record is changed.
    @discardableResult
    func renameCommentaryTemplate(_ uid: String, to name: String, at: Date = .now) throws -> CommentaryOrder {
        try requireHistoryNow()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Problem.message("A template needs a name") }
        let (records, removed) = commentaryOrderRecords()
        guard !removed.contains(uid) else { throw Problem.message("That template was removed") }
        let record: CommentaryOrder
        if let existing = records[uid] {
            record = existing
            record.name = trimmed
            record.updatedAt = max(at, existing.updatedAt.addingTimeInterval(0.001))
        } else if uid == CommentaryOrder.mine {
            record = CommentaryOrder(name: trimmed, template: CommentaryOrder.Template(), at: at)
            context.insert(record)
        } else {
            throw Problem.message("No such template")
        }
        log("commentary-template-rename", record.uid, trimmed)
        try context.save()
        return record
    }

    /// Takes a template off the list: every record of it gets `deletedAt` and stays in the study
    /// (and the archive), the newest a step past every other. Your order can't be removed.
    @discardableResult
    func removeCommentaryTemplate(_ uid: String, at: Date = .now) throws -> CommentaryOrder {
        try requireHistoryNow()
        guard uid != CommentaryOrder.mine else { throw Problem.message("Your order stays (rename it if you like)") }
        let (records, removed) = commentaryOrderRecords()
        guard let record = records[uid], !removed.contains(uid) else { throw Problem.message("No such template") }
        let all = fetch(CommentaryOrder.self, #Predicate { $0.uid == uid })
        let latest = all.map(\.updatedAt).max() ?? record.updatedAt
        for each in all { each.deletedAt = each.deletedAt ?? at }
        record.updatedAt = max(at, latest.addingTimeInterval(0.001))
        log("commentary-template-remove", record.uid, record.name)
        try context.save()
        return record
    }
}

extension StudyActions {
    /// The templates he removed (newest first), for Restore.
    func removedCommentaryTemplates() -> [(uid: String, name: String)] {
        let (records, removed) = commentaryOrderRecords()
        return removed.compactMap { uid in records[uid].map { (uid, $0.name.isEmpty ? CommentaryOrder.newName : $0.name, $0.updatedAt) } }
            .sorted { $0.2 > $1.2 }.map { ($0.0, $0.1) }
    }

    /// Puts a removed template back on the list: `deletedAt` cleared on every record of it, the
    /// newest a step past every other (the only way a removed template comes back).
    @discardableResult
    func restoreCommentaryTemplate(_ uid: String, at: Date = .now) throws -> CommentaryOrder {
        try requireHistoryNow()
        let (records, removed) = commentaryOrderRecords()
        guard let record = records[uid], removed.contains(uid) else { throw Problem.message("No removed template like that") }
        let all = fetch(CommentaryOrder.self, #Predicate { $0.uid == uid })
        let latest = all.map(\.updatedAt).max() ?? record.updatedAt
        for each in all { each.deletedAt = nil }
        record.updatedAt = max(at, latest.addingTimeInterval(0.001))
        log("commentary-template-restore", record.uid, record.name)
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

    /// The template showing on this device (its choice, or Your order when that one isn't kept).
    var commentaryTemplateShowing: String {
        _ = revision
        return actions.liveCommentaryTemplate(commentaryTemplate)
    }

    /// His templates, Your order first (redrawn after every change to the study).
    var commentaryTemplates: [(uid: String, name: String)] {
        _ = revision
        return actions.commentaryTemplates()
    }

    /// The template showing: his works in his order (redrawn after every change to the study).
    var commentaryOrder: CommentaryOrder.Template {
        _ = revision
        return actions.commentaryOrder(commentaryTemplateShowing)
    }

    func setCommentaryOrder(_ template: CommentaryOrder.Template) {
        do {
            // The template showing, read now: one removed elsewhere has fallen back to Your order,
            // and this device's choice follows it there.
            let uid = commentaryTemplateShowing
            if commentaryTemplate != uid { commentaryTemplate = uid }
            try actions.setCommentaryOrder(template, uid: uid)
            changed()
        } catch {
            problem = "Couldn't keep your order: \(error.localizedDescription)"
        }
    }

    func moveCommentaryToTop(_ id: String) {
        setCommentaryOrder(commentaryOrder.movingToTop(id))
    }

    func chooseCommentary(_ id: String, _ on: Bool) {
        setCommentaryOrder(commentaryOrder.choosing(id, on))
    }

    /// A drag in Every source: `dragged` onto `target`'s place, the works shown keeping the order he
    /// sees (EveryWork's sections), kept in the template showing.
    func dropCommentary(_ dragged: String, onto target: String, shown: [String], crossing: Bool) {
        let library = commentaryWorks.map(\.id)
        let next = commentaryOrder.dropping(dragged, onto: target, shown: shown, library: library, crossing: crossing)
        guard next != commentaryOrder else { return }
        FeatureUse.count(.everyWorkDrag)
        setCommentaryOrder(next)
    }

    /// A new template, starting as `template`, and shows it on this device.
    func newCommentaryTemplate(named name: String, _ template: CommentaryOrder.Template) {
        do {
            let record = try actions.newCommentaryTemplate(named: name, template)
            showCommentaryTemplate(record.uid)
            changed()
        } catch {
            problem = "Couldn't make the template: \(error.localizedDescription)"
        }
    }

    func renameCommentaryTemplate(_ uid: String, to name: String) {
        do {
            try actions.renameCommentaryTemplate(uid, to: name)
            changed()
        } catch {
            problem = "Couldn't rename the template: \(error.localizedDescription)"
        }
    }

    func removeCommentaryTemplate(_ uid: String) {
        do {
            try actions.removeCommentaryTemplate(uid)
            if commentaryTemplate == uid { commentaryTemplate = CommentaryOrder.mine }
            changed()
        } catch {
            problem = "Couldn't remove the template: \(error.localizedDescription)"
        }
    }

    var removedCommentaryTemplates: [(uid: String, name: String)] {
        _ = revision
        return actions.removedCommentaryTemplates()
    }

    func restoreCommentaryTemplate(_ uid: String) {
        do {
            try actions.restoreCommentaryTemplate(uid)
            commentaryTemplate = uid
            changed()
        } catch {
            problem = "Couldn't restore the template: \(error.localizedDescription)"
        }
    }

    /// The name of the template showing ("Your order" for the first).
    var commentaryTemplateName: String {
        let uid = commentaryTemplateShowing
        return commentaryTemplates.first { $0.uid == uid }?.name ?? CommentaryOrder.firstName
    }

    /// Shows another template on this device.
    func showCommentaryTemplate(_ uid: String) {
        guard commentaryTemplate != uid else { return }
        commentaryTemplate = uid
        FeatureUse.count(.everyWorkTemplate)
    }
}
