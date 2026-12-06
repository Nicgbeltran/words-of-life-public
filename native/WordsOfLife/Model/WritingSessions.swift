import Foundation
import Observation

// What an open manuscript or sermon preparation holds while he types (lane w1-writing): the words
// on screen, the revision they were typed on, and what was saved. A save writes from that revision,
// never from whatever is current, so a late save lands where it was taken. With two versions to
// choose between, a save still goes in (as a new revision of the one typed on, so both versions stay
// and nothing typed is lost), and "Use this version" saves what's typed before it chooses. A save
// writes its record without `model.changed()` (a study-wide bump rebuilds the reader); explicit
// actions use `model.save`.
//
// What's typed and not saved yet is kept in a recovery file as it's typed (WritingRecovery, as
// StudyDrafts keep a topic study's words), so a quit, a crash or a refused save loses nothing: the
// words come back the next time the manuscript or preparation opens. One session per record per
// window (WritingState), so two editors of one manuscript never make two versions of it.

/// Words typed in a manuscript or a sermon preparation and not saved yet, one file per record.
enum WritingRecovery {
    struct Manuscript: Codable, Equatable {
        var text: String
        var footnotes: [ManuscriptFootnote]
        /// The revision the words were typed on.
        var base: String?
    }

    struct Prep: Codable, Equatable {
        /// Field (its raw value) → the words typed in it.
        var texts: [String: String]
        /// Field → the revision they were typed on.
        var bases: [String: String]
    }

    static func folder(_ store: URL) -> URL { store.appending(path: "WritingRecovery", directoryHint: .isDirectory) }
    static func manuscript(_ store: URL, _ uid: String) -> URL { folder(store).appending(path: "manuscript-\(StudyDrafts.safe(uid)).json") }
    static func prep(_ store: URL, _ uid: String) -> URL { folder(store).appending(path: "prep-\(StudyDrafts.safe(uid)).json") }

    /// Kept at most this often while typing (the first change at once, then the latest after it).
    static let every: TimeInterval = 2
}

@MainActor @Observable final class ManuscriptSession {
    let uid: String
    var text = ""
    var footnotes: [ManuscriptFootnote] = []
    private(set) var base: String?
    private(set) var savedText = ""
    private(set) var savedFootnotes: [ManuscriptFootnote] = []
    private(set) var heads: [ManuscriptRevision] = []
    private(set) var loaded = false
    /// "Saved", "Not saved: …", or "" before any save.
    var status = ""
    /// When the words first differed from what's saved (the 5-minute rule).
    private(set) var firstUnsaved: Date?
    /// Where unsaved words are kept as they're typed (nil: not kept; a test's own session).
    @ObservationIgnored var recoveryURL: URL?
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    @ObservationIgnored private var lastKept: Date?

    static let pause: TimeInterval = 30
    static let longest: TimeInterval = 300

    init(uid: String) { self.uid = uid }

    var isDirty: Bool { text != savedText || footnotes != savedFootnotes }
    var hasTwoVersions: Bool { heads.count > 1 }

    func load(_ actions: StudyActions) {
        heads = actions.manuscriptHeads(uid)
        let head = heads.first
        base = head?.uid
        text = head?.body ?? ""; footnotes = head?.footnotes ?? []
        savedText = text; savedFootnotes = footnotes
        firstUnsaved = nil; loaded = true
        recover(actions)
    }

    /// Words kept from last time (a quit, a crash, a refused save) go back in the editor, unsaved,
    /// on the revision they were typed on.
    private func recover(_ actions: StudyActions) {
        guard let url = recoveryURL, let kept = StudyDrafts.read(WritingRecovery.Manuscript.self, url) else { return }
        let from = kept.base.flatMap { b in actions.manuscriptRevisions(uid).first { $0.uid == b } } ?? heads.first
        guard kept.text != (from?.body ?? "") || kept.footnotes != (from?.footnotes ?? []) else { StudyDrafts.remove(url); return }
        base = from?.uid
        savedText = from?.body ?? ""; savedFootnotes = from?.footnotes ?? []
        text = kept.text; footnotes = kept.footnotes
        firstUnsaved = .now
        status = "Brought back words that weren't saved"
    }

    /// A version arrived by sync: taken in when nothing is unsaved; otherwise kept as a head.
    func refresh(_ actions: StudyActions) {
        let now = actions.manuscriptHeads(uid)
        guard now.map(\.uid) != heads.map(\.uid) else { return }
        if !isDirty, now.count == 1 { load(actions) } else { heads = now }
    }

    func typed(at now: Date = .now) {
        if isDirty { if firstUnsaved == nil { firstUnsaved = now } } else { firstUnsaved = nil }
        keepRecovery()
    }
    /// Typing has gone on 5 minutes without a pause long enough to save.
    func overdue(at now: Date = .now) -> Bool { firstUnsaved.map { now.timeIntervalSince($0) >= Self.longest } ?? false }

    /// Keeps the unsaved words in the recovery file (at once with `now`), or takes the file away
    /// once nothing is unsaved.
    func keepRecovery(now: Bool = false) {
        guard let url = recoveryURL else { return }
        recoveryTask?.cancel(); recoveryTask = nil
        guard isDirty else { StudyDrafts.remove(url); lastKept = nil; return }
        let at = Date.now
        if now || lastKept.map({ at.timeIntervalSince($0) >= WritingRecovery.every }) ?? true {
            StudyDrafts.write(WritingRecovery.Manuscript(text: text, footnotes: footnotes, base: base), url)
            lastKept = at
        } else {
            recoveryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(WritingRecovery.every))
                guard !Task.isCancelled else { return }
                self?.keepRecovery(now: true)
            }
        }
    }

    /// Puts words in at the cursor (characters; nil: the end) with their footnote; returns the cursor.
    @discardableResult
    func insert(_ insert: ManuscriptInsert, at range: Range<Int>?) -> Int {
        let put = ManuscriptFootnotes.insert(insert, into: text, footnotes: footnotes, at: range)
        text = put.body; footnotes = put.footnotes
        typed()
        return put.cursor
    }

    /// Saves the words as a revision of the one they were typed on (with two versions, that makes or
    /// keeps a second head; both stay). True when nothing is left unsaved.
    @discardableResult
    func save(_ actions: StudyActions) -> Bool {
        guard loaded, isDirty else { return true }
        do {
            let live = ManuscriptFootnotes.live(footnotes, in: text)
            let written = try actions.writeManuscript(uid, body: text, footnotes: live, base: base)
            base = written?.uid ?? base
            footnotes = live
            savedText = text; savedFootnotes = live
            heads = actions.manuscriptHeads(uid)
            firstUnsaved = nil
            status = "Saved"
            keepRecovery(now: true)
            return true
        } catch {
            status = "Not saved: " + error.localizedDescription
            keepRecovery(now: true)
            return false
        }
    }

    /// Edited on two devices: go on from this version (the others recorded as merged). What's typed
    /// is saved first, so it stays in Earlier Versions… whichever is chosen; choosing the version he
    /// was typing on goes on from his words.
    func keep(_ revision: String, _ actions: StudyActions) throws {
        let own = revision == base
        guard save(actions) else { throw StudyActions.Problem.message(status) }
        try actions.keepManuscriptVersion(uid, keep: own ? (base ?? revision) : revision)
        load(actions); status = "Saved"
    }

    /// Bring Back an earlier version, after saving what's typed.
    func bringBack(_ revision: String, _ actions: StudyActions) throws {
        guard save(actions) else { throw StudyActions.Problem.message(status) }
        try actions.bringBackManuscript(uid, revision: revision)
        load(actions); status = "Saved"
    }
}

@MainActor @Observable final class SermonPrepSession {
    let uid: String
    var texts: [SermonPrepField: String] = [:]
    private(set) var saved: [SermonPrepField: String] = [:]
    private(set) var bases: [SermonPrepField: String] = [:]
    private(set) var headCounts: [SermonPrepField: Int] = [:]
    private(set) var loaded = false
    var status = ""
    private(set) var firstUnsaved: Date?
    @ObservationIgnored var recoveryURL: URL?
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    @ObservationIgnored private var lastKept: Date?

    init(uid: String) { self.uid = uid }

    func text(_ f: SermonPrepField) -> String { texts[f] ?? "" }
    var dirtyFields: [SermonPrepField] { SermonPrepField.allCases.filter { (texts[$0] ?? "") != (saved[$0] ?? "") } }
    var isDirty: Bool { !dirtyFields.isEmpty }
    func hasTwoVersions(_ f: SermonPrepField) -> Bool { (headCounts[f] ?? 0) > 1 }

    func load(_ actions: StudyActions) {
        for (f, v) in actions.sermonPrepTexts(uid) {
            texts[f] = v.text; saved[f] = v.text; bases[f] = v.head; headCounts[f] = v.heads
        }
        firstUnsaved = nil; loaded = true
        recover(actions)
    }

    private func recover(_ actions: StudyActions) {
        guard let url = recoveryURL, let kept = StudyDrafts.read(WritingRecovery.Prep.self, url) else { return }
        var any = false
        for (raw, words) in kept.texts {
            guard let f = SermonPrepField(rawValue: raw) else { continue }
            let all = actions.sermonPrepRevisions(uid, f)
            let from = kept.bases[raw].flatMap { b in all.first { $0.uid == b } } ?? actions.sermonPrepHeads(uid, f).first
            guard words != (from?.text ?? "") else { continue }
            texts[f] = words; saved[f] = from?.text ?? ""; bases[f] = from?.uid
            any = true
        }
        if any { firstUnsaved = .now; status = "Brought back words that weren't saved" } else { StudyDrafts.remove(url) }
    }

    /// Versions arrived by sync: a field with nothing unsaved takes the new words.
    func refresh(_ actions: StudyActions) {
        for (f, v) in actions.sermonPrepTexts(uid) where v.head != bases[f] || v.heads != headCounts[f] {
            headCounts[f] = v.heads
            if (texts[f] ?? "") == (saved[f] ?? ""), v.heads == 1 { texts[f] = v.text; saved[f] = v.text; bases[f] = v.head }
        }
    }

    func typed(at now: Date = .now) {
        if isDirty { if firstUnsaved == nil { firstUnsaved = now } } else { firstUnsaved = nil }
        keepRecovery()
    }
    func overdue(at now: Date = .now) -> Bool { firstUnsaved.map { now.timeIntervalSince($0) >= ManuscriptSession.longest } ?? false }

    func keepRecovery(now: Bool = false) {
        guard let url = recoveryURL else { return }
        recoveryTask?.cancel(); recoveryTask = nil
        let dirty = dirtyFields
        guard !dirty.isEmpty else { StudyDrafts.remove(url); lastKept = nil; return }
        let at = Date.now
        if now || lastKept.map({ at.timeIntervalSince($0) >= WritingRecovery.every }) ?? true {
            var words: [String: String] = [:], from: [String: String] = [:]
            for f in dirty { words[f.rawValue] = texts[f] ?? ""; if let b = bases[f] { from[f.rawValue] = b } }
            StudyDrafts.write(WritingRecovery.Prep(texts: words, bases: from), url)
            lastKept = at
        } else {
            recoveryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(WritingRecovery.every))
                guard !Task.isCancelled else { return }
                self?.keepRecovery(now: true)
            }
        }
    }

    /// Saves every changed field from the revision it was typed on (a field edited on two devices
    /// too: both versions stay).
    @discardableResult
    func save(_ actions: StudyActions) -> Bool {
        guard loaded else { return true }
        var ok = true
        for f in dirtyFields {
            do {
                let r = try actions.writeSermonPrep(uid, field: f, text: texts[f] ?? "", base: bases[f])
                bases[f] = r?.uid ?? bases[f]; saved[f] = texts[f] ?? ""
                headCounts[f] = actions.sermonPrepHeads(uid, f).count
            } catch {
                status = "Not saved: " + error.localizedDescription; ok = false
            }
        }
        if ok { status = "Saved"; firstUnsaved = nil }
        keepRecovery(now: true)
        return ok
    }

    /// Edited on two devices: what's typed is saved first, then the chosen version goes on.
    func keep(_ f: SermonPrepField, _ revision: String, _ actions: StudyActions) throws {
        let own = revision == bases[f]
        guard save(actions) else { throw StudyActions.Problem.message(status) }
        try actions.keepSermonPrepVersion(uid, field: f, keep: own ? (bases[f] ?? revision) : revision)
        let v = actions.sermonPrepTexts(uid)[f]
        texts[f] = v?.text ?? ""; saved[f] = texts[f]; bases[f] = v?.head; headCounts[f] = v?.heads ?? 0
    }

    func bringBack(_ f: SermonPrepField, _ revision: String, _ actions: StudyActions) throws {
        guard save(actions) else { throw StudyActions.Problem.message(status) }
        try actions.bringBackSermonPrep(uid, field: f, revision: revision)
        let v = actions.sermonPrepTexts(uid)[f]
        texts[f] = v?.text ?? ""; saved[f] = texts[f]; bases[f] = v?.head; headCounts[f] = v?.heads ?? 0
    }
}
