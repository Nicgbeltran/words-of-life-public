import Foundation
import SwiftData

// Sermon page templates (the newcomer walkthrough's idea 31; docs/native-plan.md, the sermon
// extras decision). A newcomer at church wanted the page to start as a printed sermon sheet does:
// "Points", "Questions", "Application", with room under each (frictions F22, F33, F45).
//
// - **A template sets up a sermon's first page**, nothing else: its paper, and headings printed on
//   it as locked text boxes, spaced down the page with room to write under each (Unlock Textbox,
//   the eraser or the lasso take one away, as on any page). Typed instead, the page starts with the
//   headings as lines. Not pre-made main points (SermonEntry kind "point"): a main point is the
//   preacher's words, known only as he preaches, and empty point records would be placeholder
//   notes in the study, its search, counts and archive. An untouched template page isn't saved:
//   the drawing box compares the page with what it opened with (DrawingController.modified).
// - **Built-in templates are configuration** (shared/sermon-templates.json, read here and by
//   server/sermon_record.py): Blank, Outline, Points / Questions / Application. **Templates he
//   makes or edits are synced** (`SermonTemplate`): editing a built-in saves a record standing in
//   for it (`builtIn`), and removing that record brings the original back. Names are unique
//   ignoring case; removing only tombstones (restorable), as pen sets are.
// - **Which template the Sermon button uses** is this device's choice (`defaultSermonTemplateID`,
//   a preference), as the pen in hand is: the iPad that writes at church picks its own page.
//   `startSermonCapture()` uses it; `startSermonCapture(template:)` takes another for once.

/// A sermon page template the author made, or a built-in he edited (`builtIn` names it). Synced.
@Model
final class SermonTemplate {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var name: String = ""
    /// The built-in this stands in for ("outline"), or "" for one of his own.
    var builtIn: String = ""
    /// The handwritten page's paper: plain, lined or grid; "" for the device's own.
    var paper: String = ""
    /// The headings, in order, as a JSON list.
    @Attribute(.allowsCloudEncryption) var headingsJSON: String = "[]"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), name: String, builtIn: String = "", paper: String, headings: [String]) {
        self.uid = uid
        self.name = name
        self.builtIn = builtIn
        self.paper = paper
        self.headingsJSON = SermonTemplates.json(headings)
    }

    var headings: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(headingsJSON.utf8))) ?? []
    }
}

/// A template as the screens and the Sermon button use it: a built-in, or one of his (or a
/// built-in he edited).
struct SermonPageTemplate: Identifiable, Equatable {
    /// "builtin:<key>" for a built-in (edited or not), else the record's uid.
    var id: String
    var name: String
    var paper: String
    var headings: [String]
    var about: String
    /// The built-in's key ("outline"), or "" for one of his own.
    var builtIn: String = ""
    /// The synced record behind it (his own, or a built-in he edited); nil for an unedited built-in.
    var record: String?

    var isBuiltIn: Bool { !builtIn.isEmpty }
    var edited: Bool { isBuiltIn && record != nil }

    /// The handwritten page it opens on, or nil for a page as the device makes it (no headings, no paper).
    var page: DrawingData? { SermonTemplates.page(paper: paper, headings: headings) }
    /// The words a typed page starts with.
    var typed: String { SermonTemplates.typed(headings) }

    /// "Points · Questions · Application", or the template's about for one with no headings.
    var summary: String {
        headings.isEmpty ? (about.isEmpty ? "Nothing printed on the page" : about) : headings.joined(separator: " · ")
    }
}

private final class TemplatesBundleToken {}

enum SermonTemplates {
    static let builtInPrefix = "builtin:"
    static let blankID = "builtin:blank"
    static let mostHeadings = 12, headingLimit = 80
    static let papers = ["", "plain", "lined", "grid"]
    static let paperNames = ["": "This device's paper", "plain": "Plain", "lined": "Lined", "grid": "Grid"]

    /// shared/sermon-templates.json: Blank, Outline, Points / Questions / Application.
    static let builtIns: [SermonPageTemplate] = {
        guard let url = Bundle(for: TemplatesBundleToken.self).url(forResource: "sermon-templates", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = object["templates"] as? [[String: Any]] else {
            return [SermonPageTemplate(id: blankID, name: "Blank", paper: "", headings: [], about: "", builtIn: "blank")]
        }
        return rows.compactMap { r in
            guard let key = r["id"] as? String, let name = r["name"] as? String else { return nil }
            return SermonPageTemplate(id: builtInPrefix + key, name: name, paper: r["paper"] as? String ?? "",
                                      headings: r["headings"] as? [String] ?? [], about: r["about"] as? String ?? "", builtIn: key)
        }
    }()

    static func json(_ headings: [String]) -> String {
        String(data: (try? JSONEncoder().encode(headings)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
    }

    /// How much taller a sermon's new page starts than the usual page (the author, 2026-10-28: "Make the
    /// default size 3x bigger for the sermon notes since I always need to add more space").
    static let roomScale = 3
    /// How many presses of Add room, to the right and at the foot, a sermon's new page starts with
    /// (the author, 2026-11-09: "make the sermon default size 3 button clicks to right + bottom").
    static let roomPresses = 3
    /// A new sermon page's width and height: the box's usual width and three times its usual height
    /// (DrawingTools), each with `roomPresses` of Add room. The zoom fits the usual width, so what shows is
    /// what those presses leave showing.
    static let blankWidth = min(DrawingFormat.maxWidth, DrawingTools().width + roomPresses * DrawingFormat.roomStep)
    /// A page starts within the old limit (`DrawingFormat.oldMaxHeight`): it passes that only when he grows it.
    static let blankHeight = min(DrawingFormat.oldMaxHeight, roomScale * DrawingTools().height + roomPresses * DrawingFormat.roomStep)

    /// The page: the headings printed down it as locked bold text boxes, each with room under it
    /// (eight ruled lines for three headings or fewer, six for five, four for more, each times
    /// `roomScale`). Nil for a template with neither headings nor a paper of its own (Blank: the
    /// page `blankHeight` tall).
    static func page(paper: String, headings: [String]) -> DrawingData? {
        guard !headings.isEmpty || !paper.isEmpty else { return nil }
        let line = Double(DrawingFormat.lineGap)
        let lines = Double(headings.count <= 3 ? 8 : headings.count <= 5 ? 6 : 4)
        // Less room under each of many headings than `roomScale` gives, so the last stays on the tallest
        // page a template starts as (the old limit: a page passes it only when he grows it).
        let gap = max(line * lines, min(line * lines * Double(roomScale), (Double(DrawingFormat.oldMaxHeight) - line) / Double(max(1, headings.count))))
        let texts = headings.enumerated().map { i, heading -> DrawingData.Text in
            var t = DrawingData.Text(x: 60, y: line + Double(i) * gap, width: 880, size: 30, color: "ink", text: heading)
            t.bold = true
            t.locked = true
            t.padding = 4
            return t
        }
        // Add room's presses below the last heading's room, as on a Blank page.
        let height = min(DrawingFormat.oldMaxHeight, max(roomScale * DrawingTools().height, Int(line + Double(headings.count) * gap)) + roomPresses * DrawingFormat.roomStep)
        return DrawingData(width: blankWidth, height: height, paper: paper.isEmpty ? "lined" : paper, strokes: [], texts: texts)
    }

    /// A typed page's start: each heading in bold, with a blank line or two under it to write in.
    static func typed(_ headings: [String]) -> String {
        headings.isEmpty ? "" : headings.map { "**\($0)**" }.joined(separator: "\n\n\n") + "\n\n"
    }

    /// Headings as kept: spaces run together, empty ones dropped, each at most 80 characters, at most 12.
    static func cleaned(_ headings: [String]) throws -> [String] {
        let clean = headings.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
        guard clean.count <= mostHeadings else { throw StudyActions.Problem.message("A template holds up to \(mostHeadings) headings") }
        if let long = clean.first(where: { $0.count > headingLimit }) {
            throw StudyActions.Problem.message("Keep each heading to \(headingLimit) characters (“\(long.prefix(24))…”)")
        }
        return clean
    }

    static func checkedPaper(_ paper: String) throws -> String {
        guard papers.contains(paper) else { throw StudyActions.Problem.message("A template's paper is plain, lined, grid or \"\" (the device's own)") }
        return paper
    }

    // MARK: The archive (`sermon_study`'s `templates`)

    @MainActor
    static func exportRows(_ templates: [SermonTemplate]) -> [[String: Any]] {
        templates.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
            ["id": $0.uid, "name": $0.name, "built_in": $0.builtIn, "paper": $0.paper, "headings": $0.headings,
             "created_at": StudyExport.iso($0.createdAt), "updated_at": StudyExport.iso($0.updatedAt),
             "deleted_at": StudyExport.iso($0.deletedAt)] as [String: Any]
        }
    }

    /// Templates by ID that aren't here; one whose headings or paper can't be read is left out.
    @MainActor
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        var have = Set(try context.fetch(FetchDescriptor<SermonTemplate>()).map(\.uid))
        var added = 0
        for r in section["templates"] as? [[String: Any]] ?? [] {
            guard let uid = r["id"] as? String, !uid.isEmpty, !have.contains(uid), let name = r["name"] as? String, !name.isEmpty,
                  let paper = try? checkedPaper(r["paper"] as? String ?? ""),
                  let headings = try? cleaned(r["headings"] as? [String] ?? []) else { continue }
            let t = SermonTemplate(uid: uid, name: name, builtIn: r["built_in"] as? String ?? "", paper: paper, headings: headings)
            t.createdAt = WebImport.date(r["created_at"]) ?? .now
            t.updatedAt = WebImport.date(r["updated_at"]) ?? t.createdAt
            t.deletedAt = WebImport.date(r["deleted_at"])
            context.insert(t)
            have.insert(uid)
            added += 1
        }
        return added
    }
}

extension StudyActions {
    // MARK: Sermon page templates (idea 31)

    /// His templates (and built-ins he edited), live or removed, by name.
    func sermonTemplateRecords(inTrash: Bool = false) -> [SermonTemplate] {
        fetch(SermonTemplate.self).filter { ($0.deletedAt != nil) == inTrash }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The live record standing in for a built-in (the newest of any two devices made).
    private func edited(_ key: String) -> SermonTemplate? {
        fetch(SermonTemplate.self).filter { $0.deletedAt == nil && $0.builtIn == key }.max { $0.updatedAt < $1.updatedAt }
    }

    /// Every template to choose from: the built-ins in their order (each as he edited it, if he
    /// did), then his own by name.
    func pageTemplates() -> [SermonPageTemplate] {
        let records = sermonTemplateRecords()
        let builtIns = SermonTemplates.builtIns.map { b -> SermonPageTemplate in
            guard let r = edited(b.builtIn) else { return b }
            return SermonPageTemplate(id: b.id, name: r.name, paper: r.paper, headings: r.headings, about: b.about, builtIn: b.builtIn, record: r.uid)
        }
        let taken = Set(builtIns.map { Self.nameKey($0.name) })
        var seen = Set<String>()
        let own = records.filter { $0.builtIn.isEmpty }.sorted { $0.updatedAt > $1.updatedAt }
            .filter { !taken.contains(Self.nameKey($0.name)) && seen.insert(Self.nameKey($0.name)).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { SermonPageTemplate(id: $0.uid, name: $0.name, paper: $0.paper, headings: $0.headings, about: "", record: $0.uid) }
        return builtIns + own
    }

    /// A template by its id ("builtin:outline", a record's uid), its name (any case), or a built-in's key ("outline").
    func pageTemplate(_ ref: String) -> SermonPageTemplate? {
        let all = pageTemplates()
        if let byID = all.first(where: { $0.id == ref }) { return byID }
        if !ref.hasPrefix(SermonTemplates.builtInPrefix), let record = fetch(SermonTemplate.self, #Predicate { $0.uid == ref }).first,
           record.deletedAt == nil, !record.builtIn.isEmpty {
            return all.first { $0.builtIn == record.builtIn }
        }
        return all.first { Self.nameKey($0.name) == Self.nameKey(ref) } ?? all.first { !$0.builtIn.isEmpty && $0.builtIn == ref }
    }

    /// Saves a template: `editing` an existing one (its id; a built-in's edit becomes a synced
    /// record standing in for it), or a new one. A new one named as an existing template (ignoring
    /// case) changes that one, as pen sets do. Names stay unique.
    @discardableResult
    func saveSermonTemplate(name value: String, paper: String, headings: [String], editing id: String? = nil) throws -> SermonPageTemplate {
        try requireHistoryNow()

        let name = try Self.setupName(value, label: "Template")
        let paper = try SermonTemplates.checkedPaper(paper)
        let headings = try SermonTemplates.cleaned(headings)
        let target = id.flatMap { pageTemplate($0) } ?? pageTemplates().first { Self.nameKey($0.name) == Self.nameKey(name) }
        if let other = pageTemplates().first(where: { Self.nameKey($0.name) == Self.nameKey(name) }), other.id != target?.id {
            throw Problem.message("There’s already a template called “\(other.name)”")
        }
        let record: SermonTemplate
        if let uid = target?.record, let existing = fetch(SermonTemplate.self, #Predicate { $0.uid == uid }).first {
            record = existing
            // Saved under its name again (any case), it keeps its own: only a change by id renames it.
            if id != nil { record.name = name }
            record.paper = paper
            record.headingsJSON = SermonTemplates.json(headings)
            record.updatedAt = .now
        } else {
            record = SermonTemplate(name: id == nil ? target?.name ?? name : name, builtIn: target?.builtIn ?? "", paper: paper, headings: headings)
            context.insert(record)
        }
        log("template-saved", record.uid, name)
        try context.save()
        return pageTemplate(record.builtIn.isEmpty ? record.uid : SermonTemplates.builtInPrefix + record.builtIn)
            ?? SermonPageTemplate(id: record.uid, name: name, paper: paper, headings: headings, about: "", record: record.uid)
    }

    /// Removes a template of his (restorable), or an edit of a built-in (the original comes back).
    /// An unedited built-in stays: it's the app's own.
    func removeSermonTemplate(_ id: String) throws {
        try requireHistoryNow()

        guard let t = pageTemplate(id) else { throw Problem.message("No template “\(id)”") }
        guard let uid = t.record, let record = fetch(SermonTemplate.self, #Predicate { $0.uid == uid }).first else {
            throw Problem.message("“\(t.name)” is built in; it can be changed, not removed")
        }
        // Every live record standing in for the same built-in goes (two devices may each have made one).
        let all = record.builtIn.isEmpty ? [record] : fetch(SermonTemplate.self).filter { $0.deletedAt == nil && $0.builtIn == record.builtIn }
        for r in all {
            r.deletedAt = .now
            r.updatedAt = .now
        }
        log("template-removed", record.uid, record.name)
        try context.save()
    }

    /// Brings back a removed template of his (an edit of a built-in comes back in its place).
    func restoreSermonTemplate(_ record: SermonTemplate) throws {
        try requireHistoryNow()

        if record.builtIn.isEmpty, let other = pageTemplates().first(where: { Self.nameKey($0.name) == Self.nameKey(record.name) }) {
            throw Problem.message("There’s already a template called “\(other.name)”")
        }
        if !record.builtIn.isEmpty {
            for r in fetch(SermonTemplate.self) where r.deletedAt == nil && r.builtIn == record.builtIn {
                r.deletedAt = .now
                r.updatedAt = .now
            }
        }
        record.deletedAt = nil
        record.updatedAt = .now
        log("template-restored", record.uid, record.name)
        try context.save()
    }
}

extension AppModel {
    static let sermonTemplateKey = "sermonTemplate"
    /// A debug copy on a scratch store keeps its choice here, never in the shared preferences.
    @MainActor static var scratchSermonTemplate: String?

    /// The template the Sermon button starts with on this device (its preference, as the pen in
    /// hand is); Blank until one is chosen, or when the chosen one is gone.
    var defaultSermonTemplateID: String {
        get {
            _ = revision
            let chosen = Self.keepsViewSettings ? defaults.string(forKey: Self.sermonTemplateKey) : Self.scratchSermonTemplate
            guard let chosen, let t = actions.pageTemplate(chosen) else { return SermonTemplates.blankID }
            return t.id
        }
        set {
            if Self.keepsViewSettings { defaults.set(newValue, forKey: Self.sermonTemplateKey) } else { Self.scratchSermonTemplate = newValue }
            revision += 1
        }
    }

    var defaultSermonTemplate: SermonPageTemplate {
        actions.pageTemplate(defaultSermonTemplateID) ?? SermonTemplates.builtIns[0]
    }

    func pageTemplates() -> [SermonPageTemplate] {
        _ = revision
        return actions.pageTemplates()
    }
}

/// Claude's op for templates (docs/claude-ops.md): `sermonTemplate` makes one by name, or changes
/// it (a built-in's name changes the built-in, kept as his edit), `rename`s it, `remove`s it
/// (his own: restorable; a built-in's edit: the original comes back) or `restore`s it.
extension ClaudeOps {
    private func templateText(_ op: [String: Any], _ key: String) -> String? {
        guard let value = op[key], !(value is NSNull) else { return nil }
        let t = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    func sermonTemplateStep(_ op: [String: Any], step: StepMaker, skip: (String) -> Step,
                            did: @escaping (String, [String: String]) -> Outcome) throws -> Step {
        guard let name = templateText(op, "name") else { throw Problem.message("Give the template’s name (“name”)") }
        let existing = actions.pageTemplate(name)
        if op["remove"] as? Bool == true {
            guard let t = existing else { return skip("No template “\(name)”") }
            guard t.record != nil else {
                if t.isBuiltIn { throw Problem.message("“\(t.name)” is built in; change it rather than remove it") }
                return skip("No template “\(name)”")
            }
            return step(t.isBuiltIn ? "Put “\(t.name)” back as it was built" : "Remove the template “\(t.name)”") {
                try actions.removeSermonTemplate(t.id)
                return did(t.isBuiltIn ? "Put the template “\(t.name)” back as built" : "Removed the template “\(t.name)” (restorable)", [:])
            }
        }
        if op["restore"] as? Bool == true {
            if existing?.record != nil, existing?.isBuiltIn == false { return skip("The template “\(name)” isn’t removed") }
            guard let record = actions.sermonTemplateRecords(inTrash: true).filter({ StudyActions.nameKey($0.name) == StudyActions.nameKey(name) })
                .max(by: { $0.updatedAt < $1.updatedAt }) else { throw Problem.message("No removed template “\(name)”") }
            return step("Restore the template “\(record.name)”") {
                try actions.restoreSermonTemplate(record)
                return did("Restored the template “\(record.name)”", ["template": record.uid])
            }
        }
        var paper = existing?.paper ?? "lined"
        if let value = op["paper"], !(value is NSNull) { paper = try SermonTemplates.checkedPaper("\(value)") }
        var headings = existing?.headings ?? []
        if let value = op["headings"], !(value is NSNull) {
            guard let list = value as? [Any] else { throw Problem.message("“headings”: a list of headings, in order") }
            headings = try SermonTemplates.cleaned(list.map { "\($0)" })
        }
        var newName = existing?.name ?? name
        if let rename = templateText(op, "rename") {
            guard existing != nil else { throw Problem.message("No template “\(name)” to rename") }
            newName = rename
        }
        _ = try StudyActions.setupName(newName, label: "Template")
        if let other = actions.pageTemplates().first(where: { StudyActions.nameKey($0.name) == StudyActions.nameKey(newName) }), other.id != existing?.id {
            throw Problem.message("There’s already a template called “\(other.name)”")
        }
        if let existing, existing.name == newName, existing.paper == paper, existing.headings == headings {
            return skip("The template “\(existing.name)” is so already")
        }
        let (finalName, finalPaper, finalHeadings, id) = (newName, paper, headings, existing?.id)
        return step((existing == nil ? "Make" : "Change") + " the template “\(name)”") {
            let saved = try actions.saveSermonTemplate(name: finalName, paper: finalPaper, headings: finalHeadings, editing: id)
            return did((id == nil ? "Made" : "Changed") + " the template “\(saved.name)”", ["template": saved.record ?? saved.id])
        }
    }
}
