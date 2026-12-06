import Foundation
import SwiftData

// Manuscripts (lane w1-writing, docs/lanes/w1-writing.md): his long typed writing, in a tab of its own,
// with headings, an outline, block quotes and footnotes that carry their sources. Named
// "manuscript" because a Draft is a Draft from Claude (glossary). Every save is an immutable
// revision written from the revision it was typed on (as a note's are, decision 6): two devices
// make two heads to choose between, never an overwrite. Records refer to each other by uid, every
// attribute has a default, typed text is encrypted (CloudKit, decision 5). Nothing here deletes a
// record: Trash sets `deletedAt` and Restore clears it.

@Model final class Manuscript {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var title: String = ""
    /// The sermon preparation whose Manuscript step this is ("" for one of his own).
    var prepUID: String = ""
    var createdAt: Date = Date.now
    /// The title or the research tray last changed.
    var updatedAt: Date = Date.now
    /// In Trash; restorable.
    var deletedAt: Date?
    /// Ordered Trash/Restore state across duplicate CloudKit records of this uid (as Note's).
    var stateVersion: Int = 0
    var stateChangedAt: Date?
    var stateChangeUID: String = ""
    /// The research tray's choices: the notebooks, tags and clipping collections gathered beside it.
    @Attribute(.allowsCloudEncryption) var trayJSON: String = "[]"

    init(uid: String = UUID().uuidString.lowercased(), title: String, createdAt: Date = .now) {
        self.uid = uid
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    var effectiveStateVersion: Int { max(stateVersion, deletedAt == nil ? 0 : 1) }
    var tray: [ManuscriptTraySource] {
        (try? JSONDecoder().decode([ManuscriptTraySource].self, from: Data(trayJSON.utf8))) ?? []
    }
}

/// Never changed once written. `parentUID` is the revision it was typed on; `merges` the other
/// heads it replaces when a version was chosen after two devices wrote.
@Model final class ManuscriptRevision {
    var uid: String = ""
    var manuscriptUID: String = ""
    var parentUID: String?
    var merges: String = ""
    @Attribute(.allowsCloudEncryption) var body: String = ""
    /// The footnotes whose markers are in `body`, in reading order ([ManuscriptFootnote]).
    @Attribute(.allowsCloudEncryption) var footnotesJSON: String = "[]"
    var createdAt: Date = Date.now
    var device: String = ""
    /// "" for the author; "claude" for a revision Claude's op wrote, with its model and his request.
    var author: String = ""
    var modelName: String = ""
    @Attribute(.allowsCloudEncryption) var request: String = ""

    init(uid: String = UUID().uuidString.lowercased(), manuscriptUID: String, parentUID: String?, body: String,
         footnotesJSON: String = "[]", createdAt: Date = .now, merges: [String] = [], device: String = "") {
        self.uid = uid
        self.manuscriptUID = manuscriptUID
        self.parentUID = parentUID
        self.body = body
        self.footnotesJSON = footnotesJSON
        self.createdAt = createdAt
        self.merges = merges.joined(separator: ",")
        self.device = device
    }

    var mergedUIDs: [String] { merges.split(separator: ",").map(String.init) }
    var footnotes: [ManuscriptFootnote] {
        (try? JSONDecoder().decode([ManuscriptFootnote].self, from: Data(footnotesJSON.utf8))) ?? []
    }
}

/// A source gathered into a manuscript's research tray.
struct ManuscriptTraySource: Codable, Equatable, Hashable, Identifiable {
    /// "notebook", "tag" or "collection" (a clipping collection: clippings have no tags).
    var kind: String
    var uid: String
    var id: String { kind + "/" + uid }
    static let kinds: Set<String> = ["notebook", "tag", "collection"]
}

/// The source of words put into a manuscript, kept with them in the same revision. `words` is a
/// copy of what was put in (the selection's, the clipping's or the note's), never generated.
struct ManuscriptFootnote: Codable, Equatable, Hashable {
    var key: String
    var words: String
    var source: ClippingSource?
    var clippingUID: String?
    var noteUID: String?
    var noteTitle: String?
    var notePlace: String?

    init(key: String = "", words: String, source: ClippingSource? = nil, clippingUID: String? = nil,
         noteUID: String? = nil, noteTitle: String? = nil, notePlace: String? = nil) {
        self.key = key; self.words = words; self.source = source; self.clippingUID = clippingUID
        self.noteUID = noteUID; self.noteTitle = noteTitle; self.notePlace = notePlace
    }

    static func == (a: Self, b: Self) -> Bool {
        a.key == b.key && a.words == b.words && a.clippingUID == b.clippingUID && a.noteUID == b.noteUID
            && a.noteTitle == b.noteTitle && a.notePlace == b.notePlace && a.source == b.source
    }
    func hash(into hasher: inout Hasher) { hasher.combine(key); hasher.combine(words) }

    /// A Bible's words (any Bible's, its own name in the footnote).
    var isScripture: Bool { noteUID == nil && source?.kind == "anchor" && source?.anchor?.isScripture == true }
    var isNASB95: Bool { isScripture && source?.resource == StudyBible.id }
}

/// Who wrote a revision: the author in the app, or Claude through an op (its model and his request).
struct ManuscriptWriter: Equatable {
    var author = ""
    var modelName = ""
    var request = ""
}

enum Manuscripts {
    /// One revision's words: about 40,000 words, so a record stays well under CloudKit's 1 MB.
    static let maxCharacters = 250_000
    static let maxRecordBytes = 900_000
    static let maxFootnoteWords = 100_000
    static let tooLong = "This manuscript is longer than 250,000 characters. Split it into a second manuscript."

    /// A new manuscript's stored title until he names it (w1-wave review, the walk's finding 2): its
    /// page shows the field empty with this as the prompt, so typing a name never appends to it.
    static let untitled = "Untitled manuscript"
    static func shownTitle(_ stored: String) -> String { stored == untitled ? "" : stored }

    static func title(_ value: String) throws -> String {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(name.count) else { throw StudyActions.Problem.message("Give the manuscript a title of up to 200 characters") }
        return name
    }

    static func encode(_ footnotes: [ManuscriptFootnote]) -> String {
        String(decoding: (try? JSONEncoder().encode(footnotes)) ?? Data("[]".utf8), as: UTF8.self)
    }
    static func encode(_ tray: [ManuscriptTraySource]) -> String {
        String(decoding: (try? JSONEncoder().encode(tray)) ?? Data("[]".utf8), as: UTF8.self)
    }

    /// The footnotes a body keeps (those whose markers it holds, in reading order), each checked.
    static func checked(body: String, footnotes: [ManuscriptFootnote]) throws -> (footnotes: [ManuscriptFootnote], json: String) {
        guard body.count <= maxCharacters else { throw StudyActions.Problem.message(tooLong) }
        var seen = Set<String>()
        for f in footnotes {
            guard ManuscriptFootnotes.validKey(f.key) else { throw StudyActions.Problem.message("A footnote's key must be 1–40 letters, digits, - or _") }
            guard seen.insert(f.key).inserted else { throw StudyActions.Problem.message("Two footnotes have the key “\(f.key)”") }
            guard !f.words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, f.words.count <= maxFootnoteWords else {
                throw StudyActions.Problem.message("A footnote's words must be 1 to 100,000 characters")
            }
            if let s = f.source { _ = try s.checked() }
            guard f.source != nil || f.noteUID != nil else { throw StudyActions.Problem.message("A footnote needs its source or the note it came from") }
        }
        let live = ManuscriptFootnotes.live(footnotes, in: body)
        let json = encode(live)
        guard body.utf8.count + json.utf8.count <= maxRecordBytes else { throw StudyActions.Problem.message(tooLong) }
        return (live, json)
    }

    /// One manuscript per uid, the winning Trash/Restore state among copies two devices made.
    static func resolved(_ rows: [Manuscript]) -> [Manuscript] {
        var best: [String: Manuscript] = [:]
        for row in rows {
            guard let other = best[row.uid] else { best[row.uid] = row; continue }
            func rank(_ m: Manuscript) -> (Int, Date, String, Date) {
                (m.effectiveStateVersion, m.stateChangedAt ?? m.createdAt, m.stateChangeUID, m.updatedAt)
            }
            if rank(row) > rank(other) { best[row.uid] = row }
        }
        return best.values.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
    }

    /// Revisions no later revision builds on or merges, newest first.
    static func heads(among revisions: [ManuscriptRevision]) -> [ManuscriptRevision] {
        WritingHeads.heads(revisions, uid: \.uid, parent: \.parentUID, merges: \.mergedUIDs, at: \.createdAt)
    }
}

// MARK: The actions (the one place that changes manuscripts)

extension StudyActions {
    func manuscriptRows(_ uid: String) -> [Manuscript] {
        fetch(Manuscript.self, #Predicate { $0.uid == uid })
    }
    func manuscript(_ uid: String) -> Manuscript? { Manuscripts.resolved(manuscriptRows(uid)).first }
    /// Every manuscript, newest written first; in Trash too with `trash`.
    func manuscripts(trash: Bool = false) -> [Manuscript] {
        Manuscripts.resolved(fetch(Manuscript.self)).filter { trash || $0.deletedAt == nil }
    }
    func manuscriptRevisions(_ uid: String) -> [ManuscriptRevision] {
        fetch(ManuscriptRevision.self, #Predicate { $0.manuscriptUID == uid }).sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }
    func manuscriptHeads(_ uid: String) -> [ManuscriptRevision] { Manuscripts.heads(among: manuscriptRevisions(uid)) }
    func currentManuscript(_ uid: String) -> ManuscriptRevision? { manuscriptHeads(uid).first }
    private func manuscriptSave(_ body: () throws -> Void) throws {
        do { try body(); try context.save() } catch { context.rollback(); throw error }
    }

    @discardableResult
    func makeManuscript(uid: String = UUID().uuidString.lowercased(), title: String, body: String = "",
                        footnotes: [ManuscriptFootnote] = [], prepUID: String = "", by writer: ManuscriptWriter = .init()) throws -> Manuscript {
        try requireHistoryNow()
        let name = try Manuscripts.title(title)
        guard !uid.isEmpty, manuscriptRows(uid).isEmpty else { throw Problem.message("That manuscript ID is already used") }
        let checked = try Manuscripts.checked(body: body, footnotes: footnotes)
        let m = Manuscript(uid: uid, title: name)
        m.prepUID = prepUID
        try manuscriptSave {
            context.insert(m)
            if !body.isEmpty {
                let r = ManuscriptRevision(manuscriptUID: uid, parentUID: nil, body: body, footnotesJSON: checked.json, device: device)
                r.author = writer.author; r.modelName = writer.modelName; r.request = writer.request
                context.insert(r)
            }
            log("manuscript-created", uid, name)
        }
        return m
    }

    /// Saves the words typed on `base` as a new revision of it, never of whatever is current: a save
    /// from an older revision makes a second head to choose between. `strict` (Claude's ops) refuses
    /// anything but the one current head. Nothing changed: no revision, the base returned.
    @discardableResult
    func writeManuscript(_ uid: String, body: String, footnotes: [ManuscriptFootnote], base: String?, merges: [String] = [],
                         strict: Bool = false, by writer: ManuscriptWriter = .init()) throws -> ManuscriptRevision? {
        try requireHistoryNow()
        guard let m = manuscript(uid) else { throw Problem.message("This manuscript isn't here") }
        guard m.deletedAt == nil else { throw Problem.message("Restore this manuscript before writing in it") }
        let all = manuscriptRevisions(uid)
        let heads = Manuscripts.heads(among: all)
        if let base { guard all.contains(where: { $0.uid == base }) else { throw Problem.message("That version isn't one of this manuscript's") } }
        if strict {
            guard heads.count <= 1, heads.first?.uid == base else { throw Problem.message("Read the manuscript and supply its current head ID as “base”") }
        }
        let headIDs = Set(heads.map(\.uid))
        guard merges.allSatisfy({ headIDs.contains($0) && $0 != base }) else { throw Problem.message("Only other current versions can be merged") }
        let checked = try Manuscripts.checked(body: body, footnotes: footnotes)
        if merges.isEmpty, let b = base.flatMap({ id in all.first { $0.uid == id } }), b.body == body, b.footnotes == checked.footnotes { return b }
        if merges.isEmpty, base == nil, all.isEmpty, body.isEmpty { return nil }
        let r = ManuscriptRevision(manuscriptUID: uid, parentUID: base, body: body, footnotesJSON: checked.json,
                                   createdAt: max(Date.now, (all.first?.createdAt ?? .distantPast).addingTimeInterval(0.001)),
                                   merges: merges, device: device)
        r.author = writer.author; r.modelName = writer.modelName; r.request = writer.request
        try manuscriptSave {
            context.insert(r)
            // The list's "Written" date and order, without reading any revision there.
            for row in manuscriptRows(uid) { row.updatedAt = r.createdAt }
            log("manuscript-written", uid, m.title)
        }
        return r
    }

    /// Edited on two devices: the chosen version goes on, the other heads recorded as merged into it
    /// (nothing removed). A chosen revision that isn't a head goes on from the newest head.
    @discardableResult
    func keepManuscriptVersion(_ uid: String, keep revision: String) throws -> ManuscriptRevision? {
        let heads = manuscriptHeads(uid)
        guard let chosen = manuscriptRevisions(uid).first(where: { $0.uid == revision }) else { throw Problem.message("That version isn't one of this manuscript's") }
        if heads.count <= 1, heads.first?.uid == revision { return chosen }
        let base = heads.contains(where: { $0.uid == revision }) ? revision : heads.first?.uid
        return try writeManuscript(uid, body: chosen.body, footnotes: chosen.footnotes, base: base,
                                   merges: heads.map(\.uid).filter { $0 != base })
    }

    /// Bring Back: an earlier revision's words as a new revision on the current one (the other heads
    /// merged), the history between kept.
    @discardableResult
    func bringBackManuscript(_ uid: String, revision: String) throws -> ManuscriptRevision? {
        let heads = manuscriptHeads(uid)
        guard let chosen = manuscriptRevisions(uid).first(where: { $0.uid == revision }) else { throw Problem.message("That version isn't one of this manuscript's") }
        guard let head = heads.first else { throw Problem.message("This manuscript has nothing written yet") }
        return try writeManuscript(uid, body: chosen.body, footnotes: chosen.footnotes, base: head.uid, merges: heads.dropFirst().map(\.uid))
    }

    func retitleManuscript(_ uid: String, to value: String) throws {
        try requireHistoryNow()
        let name = try Manuscripts.title(value)
        let rows = manuscriptRows(uid)
        guard let current = Manuscripts.resolved(rows).first else { throw Problem.message("This manuscript isn't here") }
        guard name != current.title else { return }
        let old = current.title
        try manuscriptSave {
            let now = Date.now
            for row in rows { row.title = name; row.updatedAt = now }
            log("manuscript-retitled", uid, old + " → " + name)
        }
    }

    func setManuscriptTray(_ uid: String, _ tray: [ManuscriptTraySource]) throws {
        try requireHistoryNow()
        guard tray.allSatisfy({ ManuscriptTraySource.kinds.contains($0.kind) && !$0.uid.isEmpty }), Set(tray).count == tray.count, tray.count <= 50 else {
            throw Problem.message("The research tray takes up to 50 notebooks, tags or clipping collections, each once")
        }
        let rows = manuscriptRows(uid)
        guard let current = Manuscripts.resolved(rows).first else { throw Problem.message("This manuscript isn't here") }
        guard current.deletedAt == nil else { throw Problem.message("Restore this manuscript first") }
        let json = Manuscripts.encode(tray)
        guard json != current.trayJSON else { return }
        try manuscriptSave {
            let now = Date.now
            for row in rows { row.trayJSON = json; row.updatedAt = now }
            log("manuscript-tray", uid, current.title)
        }
    }

    /// Move to Trash, or Restore: every copy, at one new state version. Revisions stay.
    func trashManuscript(_ uid: String, restore: Bool = false) throws {
        try requireHistoryNow()
        let rows = manuscriptRows(uid)
        guard let current = Manuscripts.resolved(rows).first else { throw Problem.message("This manuscript isn't here") }
        guard (current.deletedAt != nil) == restore else { return }
        let version = (rows.map(\.effectiveStateVersion).max() ?? 0) + 1
        let stamp = UUID().uuidString.lowercased()
        try manuscriptSave {
            let now = Date.now
            for row in rows {
                row.deletedAt = restore ? nil : now
                row.stateVersion = version; row.stateChangedAt = now; row.stateChangeUID = stamp
            }
            log(restore ? "manuscript-restored" : "manuscript-trashed", uid, current.title)
        }
    }
}

// MARK: The research tray

/// A note or clipping in a manuscript's research tray, ready to Add.
struct ManuscriptTrayItem: Identifiable, Equatable {
    var id: String
    /// "note" or "clipping".
    var kind: String
    var title: String
    var words: String
    var insert: ManuscriptInsert
}

extension StudyActions {
    /// The name a tray source shows: the notebook's, tag's or collection's (nil: removed or gone).
    func manuscriptTrayName(_ source: ManuscriptTraySource) -> String? {
        let uid = source.uid
        switch source.kind {
        case "notebook": return fetch(Notebook.self, #Predicate { $0.uid == uid }).first { $0.deletedAt == nil }?.name
        case "tag": return fetch(Tag.self, #Predicate { $0.uid == uid }).first { $0.deletedAt == nil }.map { "#" + $0.name }
        case "collection": return (try? clippingCollection(uid)).flatMap { $0?.deletedAt == nil ? $0?.title : nil }
        default: return nil
        }
    }

    /// What the tray gathers: each source's live notes or clippings (nothing in Trash), each once.
    func manuscriptTrayItems(_ sources: [ManuscriptTraySource]) -> [ManuscriptTrayItem] {
        var items: [ManuscriptTrayItem] = [], seen = Set<String>()
        var noteUIDs: [String] = []
        var words: [String: (body: String, written: Date, heads: Int)]?
        for source in sources where manuscriptTrayName(source) != nil {
            let uid = source.uid
            switch source.kind {
            case "notebook":
                noteUIDs += fetch(Note.self).filter { $0.deletedAt == nil && $0.notebookUID == uid }
                    .sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map(\.uid)
            case "tag":
                let filed = fetch(Filing.self, #Predicate { $0.tagUID == uid }).filter { $0.removedAt == nil && $0.itemType == "note" }.map(\.itemUID)
                noteUIDs += filed
            case "collection":
                for card in ((try? clippings(uid)) ?? []) where card.deletedAt == nil {
                    guard let source = card.source, seen.insert("clipping/" + card.uid).inserted else { continue }
                    let insert = ManuscriptInsert(words: card.excerpt, footnote: ManuscriptFootnote(words: card.excerpt, source: source, clippingUID: card.uid))
                    items.append(ManuscriptTrayItem(id: "clipping/" + card.uid, kind: "clipping",
                                                    title: Clippings.sourceLine(source.attribution, place: source.place), words: card.excerpt, insert: insert))
                }
            default: break
            }
            for noteUID in noteUIDs where seen.insert("note/" + noteUID).inserted {
                guard let note = self.note(noteUID), note.deletedAt == nil else { continue }
                if words == nil { words = currentWords() }
                let body = ManuscriptFootnotes.noteWords(words?[noteUID]?.body ?? "")
                guard !body.isEmpty else { continue }
                items.append(ManuscriptTrayItem(id: "note/" + noteUID, kind: "note", title: Self.manuscriptNoteTitle(note),
                                                words: body, insert: manuscriptInsert(note: note, words: body)))
            }
            noteUIDs = []
        }
        return items
    }

    static func manuscriptNoteTitle(_ note: Note) -> String {
        if !note.title.isEmpty { return note.title }
        return note.anchor.isNoPassage ? "Your note" : "Your note on " + note.anchor.reference
    }

    /// A note's words with their footnote: his own words, named by their passage when they have one.
    func manuscriptInsert(note: Note, words: String) -> ManuscriptInsert {
        let anchor = note.anchor
        var source: ClippingSource?
        if anchor.isScripture, !anchor.isNoPassage {
            source = ClippingSource(resource: anchor.resource, title: anchor.resource, place: anchor.reference, anchor: anchor)
            source?.related = ClippingPassage(book: anchor.book, chapter: anchor.chapter, start: anchor.start, end: anchor.end)
            if (try? source?.checked()) == nil { source = nil }
        }
        return ManuscriptInsert(words: words, footnote: ManuscriptFootnote(words: words, source: source, noteUID: note.uid,
            noteTitle: note.title, notePlace: anchor.isNoPassage ? "" : anchor.reference))
    }
}


/// The heads among one record's immutable revisions (a manuscript's, a preparation step's): those no
/// later revision builds on or merges, newest first. Plain key paths, no predicate (Release-safe).
enum WritingHeads {
    static func heads<T>(_ revisions: [T], uid: KeyPath<T, String>, parent: KeyPath<T, String?>,
                         merges: KeyPath<T, [String]>, at: KeyPath<T, Date>) -> [T] {
        let all = History.unique(revisions, id: { $0[keyPath: uid] })
            .sorted { ($0[keyPath: at], $0[keyPath: uid]) > ($1[keyPath: at], $1[keyPath: uid]) }
        var replaced = Set(all.compactMap { $0[keyPath: parent] })
        for r in all { replaced.formUnion(r[keyPath: merges]) }
        return all.filter { !replaced.contains($0[keyPath: uid]) }
    }
}
