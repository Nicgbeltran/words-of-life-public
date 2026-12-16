import Foundation
import SwiftData

/// A mark as it was (the web app's marks row), kept in a HighlightAction so the change can be undone.
struct MarkSnapshot: Codable, Equatable, Sendable {
    var uid: String
    var anchor: Anchor
    var color: String
    var style: String
    var presetUID: String?
    var presetName: String
    var presetPalette: String
    var notebookUID: String?
    var createdAt: Date
    var updatedAt: Date
    /// The note the mark went into, and its role there (Mark.noteUID, Mark.role). Optional so a
    /// change recorded before they existed still reads back.
    var noteUID: String?
    var role: String?

    var meaningUID: String?
    /// A missing legacy field is unknown; explicit null is Just colour. Never encode this flag.
    var meaningKnown = true

    init(_ m: Mark) {
        meaningUID = m.meaningUID
        uid = m.uid
        anchor = m.anchor
        color = m.color
        style = m.style
        presetUID = m.presetUID
        presetName = m.presetName
        presetPalette = m.presetPalette
        notebookUID = m.notebookUID
        createdAt = m.createdAt
        updatedAt = m.updatedAt
        noteUID = m.noteUID
        role = m.role.isEmpty ? nil : m.role
    }

    enum CodingKeys: String, CodingKey { case uid, anchor, color, style, presetUID, presetName, presetPalette, notebookUID, createdAt, updatedAt, noteUID, role, meaningUID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(String.self, forKey: .uid)
        anchor = try c.decode(Anchor.self, forKey: .anchor)
        color = try c.decode(String.self, forKey: .color)
        style = try c.decode(String.self, forKey: .style)
        presetUID = try c.decodeIfPresent(String.self, forKey: .presetUID)
        presetName = try c.decode(String.self, forKey: .presetName)
        presetPalette = try c.decode(String.self, forKey: .presetPalette)
        notebookUID = try c.decodeIfPresent(String.self, forKey: .notebookUID)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        noteUID = try c.decodeIfPresent(String.self, forKey: .noteUID)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        meaningUID = try c.decodeIfPresent(String.self, forKey: .meaningUID)
        meaningKnown = c.contains(.meaningUID)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uid, forKey: .uid)
        try c.encode(anchor, forKey: .anchor)
        try c.encode(color, forKey: .color)
        try c.encode(style, forKey: .style)
        try c.encodeIfPresent(presetUID, forKey: .presetUID)
        try c.encode(presetName, forKey: .presetName)
        try c.encode(presetPalette, forKey: .presetPalette)
        try c.encodeIfPresent(notebookUID, forKey: .notebookUID)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(noteUID, forKey: .noteUID)
        try c.encodeIfPresent(role, forKey: .role)
        if meaningKnown {
            if let meaningUID { try c.encode(meaningUID, forKey: .meaningUID) }
            else { try c.encodeNil(forKey: .meaningUID) }
        }
    }

    /// The same mark, ignoring which note it went into: a mark joined to a note after it was made
    /// (Start a note from these marks) can still have its highlight change undone.
    func sameMark(_ other: MarkSnapshot?) -> Bool {
        guard var other else { return false }
        other.noteUID = noteUID
        return self == other
    }

    func make() -> Mark {
        let m = Mark(uid: uid, anchor: anchor, color: color, style: style)
        apply(to: m)
        return m
    }

    /// Puts a mark back as it was, keeping the same object (and so anything showing it).
    func apply(to m: Mark) {
        if meaningKnown { m.meaningUID = meaningUID }
        m.anchor = anchor
        m.color = color
        m.style = style
        m.presetUID = presetUID
        m.presetName = presetName
        m.presetPalette = presetPalette
        m.notebookUID = notebookUID
        m.createdAt = createdAt
        m.updatedAt = updatedAt
        m.noteUID = noteUID
        m.role = role ?? ""
    }
}

/// Highlighting as the web app does it (server/store.py `highlight`, `erase_highlights`,
/// `undo_highlight`, `save_style`): every change to marks is recorded with what they were before,
/// so **Undo highlight change** reverses creating, restyling, removing or partly erasing them,
/// even after a restart; your own styles keep a colour and style under your name.
extension StudyActions {
    // MARK: Your own styles

    func presets() -> [StylePreset] {
        fetch(StylePreset.self).sorted { ($0.palette.lowercased(), $0.name.lowercased()) < ($1.palette.lowercased(), $1.name.lowercased()) }
    }

    /// A new style, or (with `editing`) a change to one; marks made with it keep their snapshot.
    @discardableResult
    func savePreset(name: String, palette: String, color: String, style: String, editing: StylePreset? = nil) throws -> StylePreset {
        try requireHistoryNow()

        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let palette = palette.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "My styles" : palette.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(name.count), (1...60).contains(palette.count) else {
            throw Problem.message("Name and palette must be between 1 and 60 characters")
        }
        guard DrawingFormat.highlightColors.contains(color), HighlightStyle.all.contains(where: { $0.id == style }) else {
            throw Problem.message("Unknown highlight color or style")
        }
        if let editing, presetWasReviewed(editing.uid) {
            throw Problem.message("This saved style is kept in Meanings…")
        }
        let preset = editing ?? StylePreset(name: name, palette: palette, color: color, style: style)
        preset.name = name
        preset.palette = palette
        preset.color = color
        preset.style = style
        preset.updatedAt = .now
        if editing == nil { context.insert(preset) }
        log("style-saved", preset.uid, name)
        try context.save()
        return preset
    }

    func remove(_ preset: StylePreset) throws {
        try requireHistoryNow()

        guard !presetWasReviewed(preset.uid) else {
            throw Problem.message("This saved style is kept in Meanings…")
        }
        log("style-removed", preset.uid, preset.name)
        context.delete(preset)
        try context.save()
    }

    // MARK: Marks

    /// Marks on exactly these words (stacked marks are several), newest first.
    func marks(on anchor: Anchor, in currentChapter: Library.Chapter? = nil) -> [Mark] {
        let book = anchor.book, chapter = anchor.chapter, resource = anchor.resource
        return liveMarks(#Predicate { $0.book == book && $0.chapter == chapter && $0.resource == resource })
            .filter { mark in
                guard let currentChapter, anchor.resource == StudyBible.id else { return mark.anchor.sameWords(anchor) }
                guard !UnanchoredMarks.isUnanchored(mark.anchor, in: currentChapter) else { return false }
                // A matching quote/context on a changed chapter is still on these words. Compare
                // a value with the selection's hash; never rewrite the saved anchor just to show it.
                var shown = mark.anchor
                shown.sourceHash = anchor.sourceHash
                return shown.sameWords(anchor)
            }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Highlights these words (server/store.py `highlight`): restyles the mark on exactly these
    /// words (or `target`, one of several stacked there), or with `additive` stacks a new one. A
    /// saved style supplies its colour and style and leaves its name on the mark; a new mark goes in
    /// `notebookUID` (the reader's filing notebook). The change can be undone.
    @discardableResult
    func highlight(_ anchor: Anchor, color: String, style: String = "fill", preset: StylePreset? = nil, additive: Bool = false,
                   target: Mark? = nil, notebookUID: String? = nil, noteUID: String? = nil, role: String = "", meaning: MeaningVersion? = nil, in chapter: Library.Chapter? = nil) throws -> Mark {
        try requireHistoryNow()

        return try highlighting(anchor, color: color, style: style, preset: preset, additive: additive, target: target, notebookUID: notebookUID,
                         noteUID: noteUID, role: role, meaning: meaning, in: chapter).mark
    }

    /// Fast O(1) existence check for live notes (avoids loading NoteRevisions just to test emptiness).
    func hasLiveNotes() -> Bool {
        var d = FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt == nil })
        d.fetchLimit = 1
        return ((try? context.fetchCount(d)) ?? 0) > 0
    }

    /// `highlight`, with the change it recorded (its HighlightAction's uid), so the ink bar's Undo
    /// takes back exactly that one (lane Pen on books; Codex's branch review).
    func highlighting(_ anchor: Anchor, color: String, style: String = "fill", preset: StylePreset? = nil, additive: Bool = false,
                      target: Mark? = nil, notebookUID: String? = nil, noteUID: String? = nil, role: String = "", meaning: MeaningVersion? = nil, in chapter: Library.Chapter? = nil) throws -> (mark: Mark, action: String) {
        try requireHistoryNow()

        let meaning = meaning ?? preset.flatMap { foldedMeaning(for: $0.uid) }
        let color = meaning?.color ?? preset?.color ?? color, style = meaning?.style ?? preset?.style ?? style
        guard DrawingFormat.highlightColors.contains(color) else { throw Problem.message("Unknown highlight color") }
        if style == HighlightStyle.keyWord, !Self.isOneWord(anchor) {
            throw Problem.message("A key word is one word of one verse in the Bible: select just that word.")
        }
        if let target, let chapter, UnanchoredMarks.isUnanchored(target.anchor, in: chapter) {
            throw Problem.message("This highlight is unanchored. Place on Selected Words first.")
        }
        let existing = target ?? (additive ? nil : marks(on: anchor, in: chapter).first)
        let before = existing.map { [MarkSnapshot($0)] } ?? []
        let mark = existing ?? Mark(anchor: anchor, color: color, style: style)
        mark.meaningUID = meaning?.meaningUID
        mark.color = color
        mark.style = style
        mark.presetUID = preset?.uid
        mark.presetName = preset?.name ?? ""
        mark.presetPalette = preset?.palette ?? ""
        mark.updatedAt = .now
        if existing == nil {
            mark.notebookUID = notebookUID
            // A new mark made while a note is being written into goes into it (WritingInto.swift).
            mark.noteUID = noteUID
            mark.role = role
            context.insert(mark)
        }
        let action = record(before: before, after: [MarkSnapshot(mark)])
        recordVersion(mark, before: before.first)
        log(existing == nil ? "highlight-added" : "highlight-changed", mark.uid, anchor.reference)
        try context.save()
        FeatureUse.count(.highlightSave)
        return (mark, action)
    }

    /// One word of one Bible verse, as the Key word style takes (W2-09).
    static func isOneWord(_ anchor: Anchor) -> Bool {
        let word = anchor.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        return anchor.resource == StudyBible.id && anchor.start == anchor.end && !word.isEmpty && !word.contains { $0.isWhitespace }
    }

    /// Removing a highlight keeps the notes on its words; they just stop pointing at it.
    func remove(_ mark: Mark) throws {
        try requireHistoryNow()

        let joined = mark.noteUID.map { (note: $0, anchor: mark.anchor, uid: mark.uid) }
        let before = MarkSnapshot(mark)
        record(before: [before], after: [])
        try unlink(mark.uid)
        log("highlight-removed", mark.uid, mark.anchor.reference)
        // Kept, removed (lane N2): never deleted for good (decision 111).
        tombstone(mark, before: before)
        try context.save()
        // The verse it took into its note leaves the note too, unless another of the note's marks
        // still covers those words (NoteLayer.swift).
        if let joined { try detachJoined(note: joined.note, anchor: joined.anchor, except: joined.uid) }
    }

    /// Brings a removed highlight back as itself (lane N2): `removedAt` cleared, a new version. The
    /// note links its removal undid aren't remade (notes on its words keep their own place).
    func restoreRemoved(_ mark: Mark) throws {
        try requireHistoryNow()

        guard mark.removedAt != nil else { return }
        let before = MarkSnapshot(mark)
        // Restoring an unknown legacy meaning is not a new Just colour answer. Keep that
        // intent unknown so a meaning-bearing sibling arriving later can still supply it.
        let head = MarkVersions.heads(markVersions(of: mark.uid)).first
        let meaningKnown = mark.meaningUID != nil || head.flatMap { MarkVersions.snapshot($0.snapshot) }?.meaningKnown != false
        mark.removedAt = nil
        mark.updatedAt = .now
        record(before: [], after: [MarkSnapshot(mark)])
        recordVersion(mark, before: before, removed: nil, restoring: true, meaningKnown: meaningKnown)
        log("highlight-restored", mark.uid, mark.anchor.reference)
        try context.save()
    }

    /// Removes a highlight by tombstone: `removedAt`, and a `removed` version.
    private func tombstone(_ mark: Mark, before: MarkSnapshot) {
        mark.removedAt = .now
        recordVersion(mark, before: before, removed: true)
    }

    private func unlink(_ markUID: String) throws {
        let uid: String? = markUID
        let matching = try context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.highlightUID == uid }))
        for noteUID in Set(matching.map(\.uid)) {
            // Keep the original per-row selection: an obsolete sibling's association must
            // not clear the winning copy's link to another highlight.
            try changeNoteMetadata(noteUID) { if $0.highlightUID == uid { $0.highlightUID = nil } }
        }
    }

    /// Erases the selected words from every mark overlapping them (server/store.py
    /// `erase_highlights`): what's left of a mark either side stays, the first part keeping the
    /// mark's ID (and so its notes and filing) and a second part getting its tags. Returns how
    /// many marks changed. `shown`: where a mark is as the page shows it (a book's page whose text
    /// changed: Reading.locate, lane Pen on books; Codex's plan review: compared by its stale stored
    /// numbers, the eraser took the wrong mark); a mark it can't place is left alone, and what's left
    /// of one is anchored on the page as it reads now.
    @discardableResult
    func erase(_ anchor: Anchor, in chapter: Library.Chapter, shown: (Anchor) -> Anchor? = { $0 }, checkUnanchored: Bool = true) throws -> Int {
        try requireHistoryNow()

        return try erasing(anchor, in: chapter, shown: shown, checkUnanchored: checkUnanchored).changed
    }

    /// `erase`, with the highlight change it recorded (its HighlightAction's uid; nil when nothing
    /// changed), so the ink bar's Undo takes back exactly that one (Codex's plan review: the newest
    /// change by date could be another device's, dated ahead).
    func erasing(_ anchor: Anchor, in chapter: Library.Chapter, shown: (Anchor) -> Anchor? = { $0 }, checkUnanchored: Bool = true) throws -> (changed: Int, action: String?) {
        try requireHistoryNow()

        let book = anchor.book, number = anchor.chapter, resource = anchor.resource
        let start = (anchor.start, anchor.startOffset), end = (anchor.end, anchor.endOffset)
        let lengths = Dictionary(chapter.verses.map { ($0.number, $0.text.utf16Length) }, uniquingKeysWith: { a, _ in a })
        var before: [MarkSnapshot] = [], after: [(MarkSnapshot, source: String)] = []
        for mark in liveMarks(#Predicate { $0.book == book && $0.chapter == number && $0.resource == resource }) {
            guard !checkUnanchored || !UnanchoredMarks.isUnanchored(mark.anchor, in: chapter), let at = shown(mark.anchor) else { continue }
            let left = (at.start, at.startOffset), right = (at.end, at.endOffset)
            if left >= end || right <= start { continue }
            before.append(MarkSnapshot(mark))
            var fragments: [((Int, Int), (Int, Int))] = []
            if left < start { fragments.append((left, start)) }
            if right > end { fragments.append((end, right)) }
            for (i, (begin, finish)) in fragments.enumerated() {
                var (bv, bo) = begin, (ev, eo) = finish
                if bo == lengths[bv] { bv += 1; bo = 0 }
                if eo == 0 { ev -= 1; eo = lengths[ev] ?? 0 }
                if (bv, bo) >= (ev, eo) { continue }
                let piece: Anchor
                do {
                    piece = try StudyActions.anchor(in: chapter, start: bv, end: ev, startOffset: bo, endOffset: eo, resource: anchor.resource)
                } catch Problem.message("Select some words first") {
                    continue  // an invisible whitespace-only fragment
                }
                var fragment = MarkSnapshot(mark)
                fragment.uid = i == 0 ? mark.uid : UUID().uuidString.lowercased()
                fragment.anchor = piece
                fragment.updatedAt = .now
                after.append((fragment, mark.uid))
            }
        }
        guard !before.isEmpty else { return (0, nil) }
        let action = record(before: before, after: after.map(\.0))
        let gone = Set(before.map(\.uid))
        let kept = Dictionary(after.map { ($0.0.uid, $0.0) }, uniquingKeysWith: { a, _ in a })
        var leaving: [(note: String, anchor: Anchor, uid: String)] = []
        let befores = Dictionary(before.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        for mark in liveMarks(#Predicate { $0.book == book && $0.chapter == number && $0.resource == resource }) where gone.contains(mark.uid) {
            try unlink(mark.uid)
            // The first piece keeps the mark's ID: the same record, on fewer words.
            if let piece = kept[mark.uid] {
                piece.apply(to: mark)
                recordVersion(mark, before: befores[mark.uid])
            } else {
                if let note = mark.noteUID { leaving.append((note, mark.anchor, mark.uid)) }
                tombstone(mark, before: befores[mark.uid] ?? MarkSnapshot(mark))
            }
        }
        for (fragment, source) in after where fragment.uid != source {
            let made = fragment.make()
            context.insert(made)
            // Its first version names the highlight it was cut from (lane N2).
            recordVersion(made, cutFrom: source)
            copyTags(from: source, to: fragment.uid)
        }
        log("highlight-erased", "", anchor.reference)
        try context.save()
        for gone in leaving { try detachJoined(note: gone.note, anchor: gone.anchor, except: gone.uid) }
        return (before.count, action)
    }

    private func copyTags(from source: String, to target: String) {
        for link in fetch(Filing.self, #Predicate { $0.itemUID == source && $0.removedAt == nil }) where link.itemType == "highlight" {
            context.insert(Filing(itemType: "highlight", itemUID: target, tagUID: link.tagUID))
        }
    }

    /// The change kept for Undo; its uid.
    @discardableResult
    func record(before: [MarkSnapshot], after: [MarkSnapshot]) -> String {
        let ids = Set(before.map(\.uid))
        let links: [[String: String]] = ids.isEmpty ? [] : fetch(Note.self, #Predicate { $0.highlightUID != nil }).compactMap { n in
            n.highlightUID.flatMap { ids.contains($0) ? ["note": n.uid, "mark": $0] : nil }
        }
        let encoder = JSONEncoder()
        func text<T: Encodable>(_ value: T) -> String { (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]" }
        let action = HighlightAction(before: text(before), after: text(after), links: text(links))
        context.insert(action)
        return action.uid
    }

    // MARK: Undo

    /// The newest highlight change not yet undone.
    func latestHighlightAction() -> HighlightAction? {
        var descriptor = FetchDescriptor<HighlightAction>(
            predicate: #Predicate { $0.undoneAt == nil },
            sortBy: [SortDescriptor(\HighlightAction.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// Puts the marks back as they were before `action`, refused if they changed since (server/store.py
    /// `undo_highlight`). Marks it made can't return, so their tags go; restored marks keep theirs.
    func undo(_ action: HighlightAction, saving: Bool = true) throws {
        try requireHistoryNow()

        // CloudKit may deliver versions before their identity row, in any window mode.
        // Reconcile independently before testing whether the saved after-state is still current.
        try maintenance.reconcileMarks()
        guard action.undoneAt == nil else { throw Problem.message("This highlight change was already undone") }
        let decoder = JSONDecoder()
        let before = (try? decoder.decode([MarkSnapshot].self, from: Data(action.beforeJSON.utf8))) ?? []
        let after = (try? decoder.decode([MarkSnapshot].self, from: Data(action.afterJSON.utf8))) ?? []
        let links = (try? decoder.decode([[String: String]].self, from: Data(action.linksJSON.utf8))) ?? []
        let expected = Dictionary(after.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = Set(before.map(\.uid) + after.map(\.uid))
        // Every row of these marks, removed ones too: a removed row reads as absent for the check,
        // and undoing its removal clears `removedAt` on that same row (lane N2), never a second row.
        let idList = Array(ids)
        let rows = marksByUIDs(ids)
        let current = rows.filter { $0.removedAt == nil }
        let versions = idList.isEmpty ? [] : fetch(MarkVersion.self, #Predicate { idList.contains($0.markUID) })
        for id in ids {
            let now = current.first { $0.uid == id }.map(MarkSnapshot.init)
            var expectedNow = expected[id]
            if var old = expectedNow, !old.meaningKnown,
               now?.meaningUID == nil || rows.first(where: { $0.uid == id }).flatMap({ MarkVersions.meaningAssignedAt(mark: $0, versions: versions) }).map({ $0 <= action.createdAt }) == true {
                old.meaningKnown = true; old.meaningUID = now?.meaningUID; expectedNow = old
            }
            if now != expectedNow && !(now?.sameMark(expectedNow) ?? false) {
                throw Problem.message("These highlights changed since this change. Reopen the passage first.")
            }
            // A concurrent head may lose the identity projection by date yet still represent
            // remote writing. Validate every head, not only the reconciled winner.
            for head in MarkVersions.heads(versions.filter { $0.markUID == id }) {
                guard var snapshot = MarkVersions.resolved(head, in: versions) else {
                    throw Problem.message("This highlight's versions have not arrived completely. Undo waits for them.")
                }
                // An explicit meaning (including Just colour) already states the value to check.
                // N5 keeps its ancestry for later epoch resolution; do not require that ancestry
                // to arrive before Undo. An unresolved legacy field still needs complete history.
                if !snapshot.meaningKnown {
                    guard MarkVersions.hasMeaningHistory(head, in: versions) else {
                        throw Problem.message("This highlight's versions have not arrived completely. Undo waits for them.")
                    }
                    snapshot.meaningKnown = true; snapshot.meaningUID = nil
                }
                if head.removed {
                    guard expectedNow == nil else { throw Problem.message("These highlights changed since this change. Reopen the passage first.") }
                } else {
                    guard let expectedNow else { throw Problem.message("These highlights changed since this change. Reopen the passage first.") }
                    snapshot.noteUID = expectedNow.noteUID // joining a note keeps the existing Undo contract
                    guard MarkVersions.canonical(snapshot) == MarkVersions.canonical(expectedNow) else {
                        throw Problem.message("These highlights changed since this change. Reopen the passage first.")
                    }
                }
            }
        }
        let restoredSources = Dictionary(before.compactMap { snapshot -> (String, String)? in
            MarkVersions.restoredMeaningVersion(snapshot, after: expected[snapshot.uid], versions: versions).map { (snapshot.uid, $0.uid) }
        }, uniquingKeysWith: { first, _ in first })
        let restored = Dictionary(before.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        // Marks undone away that had gone into a note: their verses leave it after the save (below).
        var leaving: [(note: String, anchor: Anchor, uid: String)] = []
        for mark in current {
            try unlink(mark.uid)
            let was = MarkSnapshot(mark)
            if let snapshot = restored[mark.uid] {
                // Which note it went into stays as it is now (joined since, it stays joined).
                let joined = mark.noteUID
                snapshot.apply(to: mark)
                if let joined { mark.noteUID = joined }
                recordVersion(mark, before: was, removed: nil, meaningSourceUID: restoredSources[mark.uid])
            } else {
                if let note = mark.noteUID { leaving.append((note, mark.anchor, mark.uid)) }
                tombstone(mark, before: was)
            }
        }
        for snapshot in before where !current.contains(where: { $0.uid == snapshot.uid }) {
            // A removed row comes back as itself; one that isn't here (an old archive) is made.
            if let row = rows.first(where: { $0.uid == snapshot.uid }) {
                snapshot.apply(to: row)
                row.removedAt = nil
                recordVersion(row, removed: nil, restoring: true, meaningSourceUID: restoredSources[row.uid], meaningKnown: snapshot.meaningKnown)
            } else {
                let made = snapshot.make()
                context.insert(made)
                recordVersion(made, removed: nil, meaningSourceUID: restoredSources[made.uid], meaningKnown: snapshot.meaningKnown)
            }
        }
        for link in links {
            guard let noteUID = link["note"], let markUID = link["mark"], let n = note(noteUID),
                  let mark = before.first(where: { $0.uid == markUID }), n.anchor.firstChapter.sameWords(mark.anchor) else { continue }
            try changeNoteMetadata(noteUID) { $0.highlightUID = markUID }
        }
        let made = Set(after.map(\.uid)).subtracting(before.map(\.uid))
        for link in fetch(Filing.self, #Predicate { $0.removedAt == nil }) where link.itemType == "highlight" && made.contains(link.itemUID) {
            link.removedAt = .now
        }
        action.undoneAt = .now
        log("highlight-undone", action.uid)
        for gone in leaving { try detachJoined(note: gone.note, anchor: gone.anchor, except: gone.uid, saving: false) }
        // A mark brought back that had gone into a note shows in it again.
        for snapshot in before where !current.contains(where: { $0.uid == snapshot.uid }) {
            if let note = snapshot.noteUID { try joinNote(note, at: snapshot.anchor, saving: false) }
        }
        if saving { try context.save() }
    }
}
