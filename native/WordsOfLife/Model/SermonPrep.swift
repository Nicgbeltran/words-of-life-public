import Foundation
import SwiftData

// Sermon preparation (lane w1-writing, docs/lanes/w1-writing.md; newcomer audit § 5.8): a preacher's
// page for one text, its steps in order from the text to the cut. Each typed field is its own chain
// of immutable revisions written from the revision it was typed on (as a note's, decision 6), so two
// devices make two heads to choose between, never an overwrite. The Manuscript step is an ordinary
// manuscript linked to the preparation (Manuscripts.swift). Records refer by uid; every attribute
// has a default; typed text is encrypted (CloudKit, decision 5). Trash sets `deletedAt`; nothing here
// deletes a record.

@Model final class SermonPrep {
    var uid: String = ""
    /// His own title; "" shows "Preparing: <passage>".
    @Attribute(.allowsCloudEncryption) var title: String = ""
    /// The text, as PassageRef's fields; `passageBook` "" for none yet.
    var passageBook: String = ""
    var passageChapter: Int = 0
    var passageVerse: Int?
    var passageEndChapter: Int?
    var passageEndVerse: Int?
    /// The length he means to preach, in minutes (0: none), for Preach's timer.
    var targetMinutes: Int = 0
    /// Handwritten notes made from a step (Write by hand): [SermonPrepLink].
    var linkedNotesJSON: String = "[]"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// In Trash; restorable.
    var deletedAt: Date?
    var stateVersion: Int = 0
    var stateChangedAt: Date?
    var stateChangeUID: String = ""

    init(uid: String = UUID().uuidString.lowercased(), passage: PassageRef?, title: String = "", createdAt: Date = .now) {
        self.uid = uid
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = createdAt
        if let passage { self.passage = passage }
    }

    var passage: PassageRef? {
        get { passageBook.isEmpty ? nil : PassageRef(book: passageBook, chapter: passageChapter, verse: passageVerse, endChapter: passageEndChapter, endVerse: passageEndVerse) }
        set {
            passageBook = newValue?.book ?? ""; passageChapter = newValue?.chapter ?? 0; passageVerse = newValue?.verse
            passageEndChapter = newValue?.endChapter; passageEndVerse = newValue?.endVerse
        }
    }
    var displayTitle: String {
        let own = title.trimmingCharacters(in: .whitespaces)
        if !own.isEmpty { return own }
        return passage.map { "Preparing: " + $0.formatted } ?? "Sermon preparation"
    }
    var effectiveStateVersion: Int { max(stateVersion, deletedAt == nil ? 0 : 1) }
    var links: [SermonPrepLink] { (try? JSONDecoder().decode([SermonPrepLink].self, from: Data(linkedNotesJSON.utf8))) ?? [] }
}

/// One field's words at one moment; never changed once written.
@Model final class SermonPrepRevision {
    var uid: String = ""
    var prepUID: String = ""
    /// The field (SermonPrepField's raw value).
    var step: String = ""
    var parentUID: String?
    var merges: String = ""
    @Attribute(.allowsCloudEncryption) var text: String = ""
    var createdAt: Date = Date.now
    var device: String = ""
    var author: String = ""
    var modelName: String = ""
    @Attribute(.allowsCloudEncryption) var request: String = ""

    init(uid: String = UUID().uuidString.lowercased(), prepUID: String, step: String, parentUID: String?, text: String,
         createdAt: Date = .now, merges: [String] = [], device: String = "") {
        self.uid = uid; self.prepUID = prepUID; self.step = step; self.parentUID = parentUID; self.text = text
        self.createdAt = createdAt; self.merges = merges.joined(separator: ","); self.device = device
    }
    var mergedUIDs: [String] { merges.split(separator: ",").map(String.init) }
}

/// A handwritten note made from a step: the note stays an ordinary note on the passage.
struct SermonPrepLink: Codable, Equatable, Hashable {
    var note: String
    var step: String
}

/// The typed fields, each its own revision chain.
enum SermonPrepField: String, CaseIterable, Codable {
    case text, exegesis, subject, complement, focus, exegetical, homiletical, illustrations, cut

    var label: String {
        switch self {
        case .text: "First reading"
        case .exegesis: "Exegesis notes"
        case .subject: "Subject"
        case .complement: "Complement"
        case .focus: "Fallen-condition focus"
        case .exegetical: "Exegetical outline"
        case .homiletical: "Homiletical outline"
        case .illustrations: "Illustrations"
        case .cut: "Cut"
        }
    }
}

/// The page's steps in order. Lane studies' `builtin:sermon-prep` uses these titles exactly, and its
/// steps open this page (CROSS-LANE), so there is one place a sermon is written.
enum SermonPrepStep: String, CaseIterable, Identifiable {
    case text, exegesis, bigIdea, focus, exegetical, homiletical, illustrations, manuscript, cut
    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: "Text"
        case .exegesis: "Exegesis notes"
        case .bigIdea: "Main point"  // w1-wave review: "Main point" everywhere (CROSS-LANE › Names)
        case .focus: "Fallen-condition focus"
        case .exegetical: "Exegetical outline"
        case .homiletical: "Homiletical outline"
        case .illustrations: "Illustrations"
        case .manuscript: "Manuscript"
        case .cut: "Cut"
        }
    }

    /// One line in plain words (our own; nobody's book quoted).
    var guide: String {
        switch self {
        case .text: "Read the passage slowly, then write what strikes you on a first reading."
        case .exegesis: "What the words, grammar and setting show the passage meant to its first readers."
        case .bigIdea: "The main point in one sentence: what the passage is talking about, and what it says about that."
        case .focus: "The need in us that the passage speaks to, and how God meets it."
        case .exegetical: "The passage's own outline, in its words and order."
        case .homiletical: "The outline you'll preach: one point per line, in today's words."
        case .illustrations: "Stories, pictures and examples that make the points plain."
        case .manuscript: "The sermon written out. Add what you gathered with its source as a footnote."
        case .cut: "What to cut and where, so the sermon fits its time."
        }
    }

    var fields: [SermonPrepField] {
        switch self {
        case .text: [.text]
        case .exegesis: [.exegesis]
        case .bigIdea: [.subject, .complement]
        case .focus: [.focus]
        case .exegetical: [.exegetical]
        case .homiletical: [.homiletical]
        case .illustrations: [.illustrations]
        case .manuscript: []
        case .cut: [.cut]
        }
    }

    /// Write by hand makes a note on the passage from these steps.
    var takesHandwriting: Bool { self == .exegesis || self == .illustrations }
}

/// The head's title field on a preparation's page: what is typed, and the stored title the field last
/// took in. Only words he typed are written back, so a rename made elsewhere while the page is open
/// (Claude's op, iCloud from another device, a second tab) is taken in, never undone by the page
/// closing with the old title still in its field (w1-wave review, finding 9).
struct SermonPrepTitleDraft: Equatable {
    var text: String
    private(set) var loaded: String

    init(stored: String) { text = stored; loaded = stored }

    /// True when the field holds words other than the title it last took in.
    var edited: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines) != loaded.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The stored title changed (a save here, a rename elsewhere). The field shows it unless he is in
    /// the middle of typing his own; either way it is the title his typing is measured against now.
    mutating func storedChanged(_ stored: String, focused: Bool) {
        if !focused || !edited { text = stored }
        loaded = stored
    }
    /// The title to write: nil unless he typed one that differs from the stored title.
    func toSave(stored: String) -> String? {
        edited ? SermonPreps.titleToSave(typed: text, stored: stored) : nil
    }
    /// Written: the field's words are the stored title now.
    mutating func saved(_ name: String) { loaded = name }
}

enum SermonPreps {
    static let maxCharacters = 100_000
    static let maxLinks = 200

    static func title(_ value: String) throws -> String {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count <= 200 else { throw StudyActions.Problem.message("A preparation's title holds up to 200 characters") }
        return name
    }
    /// The title to save from the head's field: the typed words trimmed, nil when they are the stored
    /// title already (nothing to write).
    static func titleToSave(typed: String, stored: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name == stored.trimmingCharacters(in: .whitespacesAndNewlines) ? nil : name
    }
    /// A preparation's manuscript: one uid from the preparation's, so two devices make one record.
    static func manuscriptUID(_ prepUID: String) -> String { "prep-" + prepUID }
    /// Its manuscript's title: "Manuscript: Romans 8:28–30" (not "Manuscript: Preparing: …"), or his own
    /// title for the preparation, cut to a manuscript title's 200 characters (a preparation's own title
    /// may be 200 itself, and the manuscript must still be made).
    static func manuscriptTitle(_ prep: SermonPrep) -> String {
        let named = prep.title.trimmingCharacters(in: .whitespaces).isEmpty ? prep.passage?.formatted : nil
        return String(("Manuscript: " + (named ?? prep.displayTitle)).prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func resolved(_ rows: [SermonPrep]) -> [SermonPrep] {
        var best: [String: SermonPrep] = [:]
        for row in rows {
            guard let other = best[row.uid] else { best[row.uid] = row; continue }
            func rank(_ p: SermonPrep) -> (Int, Date, String, Date) { (p.effectiveStateVersion, p.stateChangedAt ?? p.createdAt, p.stateChangeUID, p.updatedAt) }
            if rank(row) > rank(other) { best[row.uid] = row }
        }
        return best.values.sorted { ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid) }
    }

    static func heads(among revisions: [SermonPrepRevision]) -> [SermonPrepRevision] {
        WritingHeads.heads(revisions, uid: \.uid, parent: \.parentUID, merges: \.mergedUIDs, at: \.createdAt)
    }

    static func encode(_ links: [SermonPrepLink]) -> String {
        String(decoding: (try? JSONEncoder().encode(links)) ?? Data("[]".utf8), as: UTF8.self)
    }

    /// The whole preparation as Markdown: the steps, then the manuscript with its footnotes.
    static func markdown(title: String, passage: PassageRef?, fields: [SermonPrepField: String], manuscript: String, footnotes: [ManuscriptFootnote]) -> String {
        "# " + title + "\n" + body(passage: passage, fields: fields, manuscript: ManuscriptFootnotes.markdown(body: manuscript, footnotes: footnotes))
            + (footnotes.contains(where: \.isNASB95) ? "\n---\n\n" + StudyDocument.copyright + "\n" : "")
    }

    /// Print or Save Preparation as PDF: the steps and the manuscript as he typed it, with its
    /// footnotes given once to the one export writer, which numbers them (once) and lists them under
    /// "Footnotes" with the notice when a NASB95 verse is quoted.
    static func printHTML(title: String, passage: PassageRef?, fields: [SermonPrepField: String], manuscript: String, footnotes: [ManuscriptFootnote]) -> String {
        ManuscriptExport.html(title: title, body: body(passage: passage, fields: fields, manuscript: manuscript), footnotes: footnotes)
    }

    /// The steps under their headings (no title), the manuscript's text as given.
    private static func body(passage: PassageRef?, fields: [SermonPrepField: String], manuscript: String) -> String {
        var lines: [String] = []
        if let passage { lines += ["", "Text: " + passage.formatted] }
        for step in SermonPrepStep.allCases {
            if step == .manuscript {
                let text = manuscript.trimmingCharacters(in: .newlines)
                if !text.isEmpty { lines += ["", "## " + step.title, "", text] }
                continue
            }
            let parts = step.fields.compactMap { f -> String? in
                let v = (fields[f] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !v.isEmpty else { return nil }
                return step.fields.count > 1 ? "**\(f.label):** " + v : v
            }
            if !parts.isEmpty { lines += ["", "## " + step.title, ""] + [parts.joined(separator: "\n\n")] }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension StudyActions {
    func sermonPrepRows(_ uid: String) -> [SermonPrep] { fetch(SermonPrep.self, #Predicate { $0.uid == uid }) }
    func sermonPrep(_ uid: String) -> SermonPrep? { SermonPreps.resolved(sermonPrepRows(uid)).first }
    /// Every preparation, latest first; in Trash too with `trash`.
    func sermonPreps(trash: Bool = false) -> [SermonPrep] {
        SermonPreps.resolved(fetch(SermonPrep.self)).filter { trash || $0.deletedAt == nil }
    }
    /// The live preparation on exactly this passage, if any (the guided study opens it).
    func sermonPrep(on passage: PassageRef) -> SermonPrep? { sermonPreps().first { $0.passage == passage } }

    func sermonPrepRevisions(_ uid: String) -> [SermonPrepRevision] {
        fetch(SermonPrepRevision.self, #Predicate { $0.prepUID == uid }).sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }
    func sermonPrepRevisions(_ uid: String, _ field: SermonPrepField) -> [SermonPrepRevision] {
        sermonPrepRevisions(uid).filter { $0.step == field.rawValue }
    }
    func sermonPrepHeads(_ uid: String, _ field: SermonPrepField) -> [SermonPrepRevision] {
        SermonPreps.heads(among: sermonPrepRevisions(uid, field))
    }
    /// Every field's current words (the newest head's), from one fetch.
    func sermonPrepTexts(_ uid: String) -> [SermonPrepField: (text: String, head: String?, heads: Int)] {
        let all = sermonPrepRevisions(uid)
        var out: [SermonPrepField: (String, String?, Int)] = [:]
        for field in SermonPrepField.allCases {
            let heads = SermonPreps.heads(among: all.filter { $0.step == field.rawValue })
            out[field] = (heads.first?.text ?? "", heads.first?.uid, heads.count)
        }
        return out
    }

    private func prepSave(_ body: () throws -> Void) throws {
        do { try body(); try context.save() } catch { context.rollback(); throw error }
    }

    @discardableResult
    func makeSermonPrep(uid: String = UUID().uuidString.lowercased(), passage: PassageRef?, title: String = "") throws -> SermonPrep {
        try requireHistoryNow()
        let name = try SermonPreps.title(title)
        guard !uid.isEmpty, sermonPrepRows(uid).isEmpty else { throw Problem.message("That preparation ID is already used") }
        if let p = passage { try checkPrepPassage(p) }
        let prep = SermonPrep(uid: uid, passage: passage, title: name)
        try prepSave {
            context.insert(prep)
            log("sermon-prep-created", uid, prep.displayTitle)
        }
        return prep
    }

    func checkPrepPassage(_ p: PassageRef) throws {
        guard !p.book.isEmpty, p.chapter > 0, (p.verse ?? 1) > 0, p.endChapter.map({ $0 >= p.chapter }) ?? true,
              p.endChapter != nil || (p.endVerse ?? p.verse ?? 1) >= (p.verse ?? 1) else {
            throw Problem.message("Choose a forward passage of the Bible")
        }
    }

    /// Saves a field's words typed on `base` as a new revision of it (a save from an older revision
    /// makes a second head). `strict` (Claude's ops) refuses anything but the one current head.
    @discardableResult
    func writeSermonPrep(_ uid: String, field: SermonPrepField, text: String, base: String?, merges: [String] = [],
                         strict: Bool = false, by writer: ManuscriptWriter = .init()) throws -> SermonPrepRevision? {
        try requireHistoryNow()
        guard let prep = sermonPrep(uid) else { throw Problem.message("This preparation isn't here") }
        guard prep.deletedAt == nil else { throw Problem.message("Restore this preparation before writing in it") }
        guard text.count <= SermonPreps.maxCharacters else { throw Problem.message("A step holds up to 100,000 characters; the manuscript holds the long writing") }
        let all = sermonPrepRevisions(uid, field)
        let heads = SermonPreps.heads(among: all)
        if let base { guard all.contains(where: { $0.uid == base }) else { throw Problem.message("That version isn't one of this step's") } }
        if strict {
            guard heads.count <= 1, heads.first?.uid == base else { throw Problem.message("Read the preparation and supply the step's current head ID as “base”") }
        }
        let headIDs = Set(heads.map(\.uid))
        guard merges.allSatisfy({ headIDs.contains($0) && $0 != base }) else { throw Problem.message("Only other current versions can be merged") }
        if merges.isEmpty, let b = base.flatMap({ id in all.first { $0.uid == id } }), b.text == text { return b }
        if merges.isEmpty, base == nil, all.isEmpty, text.isEmpty { return nil }
        let r = SermonPrepRevision(prepUID: uid, step: field.rawValue, parentUID: base, text: text,
                                   createdAt: max(Date.now, (all.first?.createdAt ?? .distantPast).addingTimeInterval(0.001)),
                                   merges: merges, device: device)
        r.author = writer.author; r.modelName = writer.modelName; r.request = writer.request
        try prepSave {
            context.insert(r)
            for row in sermonPrepRows(uid) { row.updatedAt = .now }
            log("sermon-prep-written", uid, field.label)
        }
        return r
    }

    /// Edited on two devices: the chosen version goes on, the others merged into it.
    @discardableResult
    func keepSermonPrepVersion(_ uid: String, field: SermonPrepField, keep revision: String) throws -> SermonPrepRevision? {
        let heads = sermonPrepHeads(uid, field)
        guard let chosen = sermonPrepRevisions(uid, field).first(where: { $0.uid == revision }) else { throw Problem.message("That version isn't one of this step's") }
        if heads.count <= 1, heads.first?.uid == revision { return chosen }
        let base = heads.contains(where: { $0.uid == revision }) ? revision : heads.first?.uid
        return try writeSermonPrep(uid, field: field, text: chosen.text, base: base, merges: heads.map(\.uid).filter { $0 != base })
    }

    /// Bring Back: an earlier revision's words as a new revision on the current one.
    @discardableResult
    func bringBackSermonPrep(_ uid: String, field: SermonPrepField, revision: String) throws -> SermonPrepRevision? {
        let heads = sermonPrepHeads(uid, field)
        guard let chosen = sermonPrepRevisions(uid, field).first(where: { $0.uid == revision }), let head = heads.first else {
            throw Problem.message("That version isn't one of this step's")
        }
        return try writeSermonPrep(uid, field: field, text: chosen.text, base: head.uid, merges: heads.dropFirst().map(\.uid))
    }

    /// Changes the title, passage or target length on every copy.
    func changeSermonPrep(_ uid: String, title: String? = nil, passage: PassageRef?? = nil, targetMinutes: Int? = nil) throws {
        try requireHistoryNow()
        let rows = sermonPrepRows(uid)
        guard let current = SermonPreps.resolved(rows).first else { throw Problem.message("This preparation isn't here") }
        guard current.deletedAt == nil else { throw Problem.message("Restore this preparation first") }
        let name = try title.map(SermonPreps.title)
        if case .some(.some(let p)) = passage { try checkPrepPassage(p) }
        if let targetMinutes { guard (0...600).contains(targetMinutes) else { throw Problem.message("A target length is 0 to 600 minutes") } }
        try prepSave {
            for row in rows {
                if let name { row.title = name }
                if let passage { row.passage = passage }
                if let targetMinutes { row.targetMinutes = targetMinutes }
                row.updatedAt = .now
            }
            log("sermon-prep-changed", uid, current.displayTitle)
        }
    }

    /// Links a handwritten note made from a step, or takes the link off (the note stays).
    func linkSermonPrepNote(_ uid: String, note: String, step: SermonPrepStep, linked: Bool = true) throws {
        try requireHistoryNow()
        let rows = sermonPrepRows(uid)
        guard let current = SermonPreps.resolved(rows).first else { throw Problem.message("This preparation isn't here") }
        var links = current.links
        let link = SermonPrepLink(note: note, step: step.rawValue)
        if linked {
            guard !links.contains(link) else { return }
            guard links.count < SermonPreps.maxLinks else { throw Problem.message("A preparation links up to 200 notes") }
            links.append(link)
        } else {
            guard links.contains(link) else { return }
            links.removeAll { $0 == link }
        }
        let json = SermonPreps.encode(links)
        try prepSave {
            for row in rows { row.linkedNotesJSON = json; row.updatedAt = .now }
            log(linked ? "sermon-prep-linked" : "sermon-prep-unlinked", uid, note)
        }
    }

    /// Move to Trash, or Restore: every copy at one new state version. Revisions stay, and so does
    /// its manuscript (which follows it to Trash and back).
    func trashSermonPrep(_ uid: String, restore: Bool = false) throws {
        try requireHistoryNow()
        let rows = sermonPrepRows(uid)
        guard let current = SermonPreps.resolved(rows).first else { throw Problem.message("This preparation isn't here") }
        guard (current.deletedAt != nil) == restore else { return }
        let version = (rows.map(\.effectiveStateVersion).max() ?? 0) + 1
        let stamp = UUID().uuidString.lowercased()
        try prepSave {
            let now = Date.now
            for row in rows {
                row.deletedAt = restore ? nil : now
                row.stateVersion = version; row.stateChangedAt = now; row.stateChangeUID = stamp
            }
            log(restore ? "sermon-prep-restored" : "sermon-prep-trashed", uid, current.displayTitle)
        }
        let script = SermonPreps.manuscriptUID(uid)
        if let m = manuscript(script), (m.deletedAt != nil) == restore { try trashManuscript(script, restore: restore) }
    }

    /// The preparation's manuscript, made the first time its step is shown (one uid, so two devices
    /// make one record).
    @discardableResult
    func prepManuscript(_ prep: SermonPrep) throws -> Manuscript {
        let uid = SermonPreps.manuscriptUID(prep.uid)
        if let m = manuscript(uid) { return m }
        return try makeManuscript(uid: uid, title: SermonPreps.manuscriptTitle(prep), prepUID: prep.uid)
    }
}
