import Foundation
import Observation

/// Local crash recovery for writing that has not reached the synced study yet, like an unsaved
/// note. Each window has its own slot; saved writing lives only in immutable synced revisions.
@MainActor @Observable final class ClippingCommentEditing {
    struct Draft: Codable { var text: String; var base: String? }
    let uid: String
    let recovery: URL
    var text = ""
    var base: String?
    var heads: [ClippingCommentRevision] = []
    var loaded = false
    var unsaved = false
    var durable = false
    var error: String?
    private var recovered: (url: URL, data: Data, text: String)?
    init(uid: String, folder: URL, slot: Int = 0) {
        self.uid = uid
        recovery = folder.appending(path: "ClippingDrafts", directoryHint: .isDirectory)
            .appending(path: Clippings.conflictID("window-\(slot)", uid) + ".json")
    }
    func load(_ actions: StudyActions) {
        do {
            heads = try actions.clippingCommentHeads(uid)
            let draftFolder = recovery.deletingLastPathComponent()
            let hasDraftFiles = FileManager.default.fileExists(atPath: draftFolder.path)
                && ((try? FileManager.default.contentsOfDirectory(atPath: draftFolder.path).isEmpty) == false)
            if !unsaved, hasDraftFiles, let retained = try retainedDraft(identities: Clippings.resolve(actions.context).equivalentCardIDs(uid)) {
                let draft = try JSONDecoder().decode(Draft.self, from: retained.data)
                recovered = (retained.url, retained.data, draft.text)
                text = draft.text; base = draft.base; unsaved = true; durable = true
                error = "Your unfinished comment is kept here. Review the latest versions, then keep yours as another version."
            } else if !unsaved {
                if !heads.contains(where: { $0.uid == base }) { base = heads.first?.uid }
                text = heads.first(where: { $0.uid == base })?.comment ?? ""
            }
            loaded = true
        } catch { self.error = error.localizedDescription }
    }
    func edit(_ value: String, actions: StudyActions) {
        text = value; unsaved = true
        do { try checkpoint() } catch { self.error = "The recovery copy couldn't be saved: " + error.localizedDescription; return }
        // Keep accepting and checkpointing words after an autosave failure. Never silently
        // rebase them onto writing the user has not reviewed.
        if error != nil { load(actions); return }
        save(actions, preserveBranch: false)
    }
    func retry(_ actions: StudyActions) { save(actions, preserveBranch: true) }
    func choose(_ head: ClippingCommentRevision) {
        guard !unsaved else { return }
        base = head.uid; text = head.comment
    }
    private func retainedDraft(identities: Set<String>) throws -> (url: URL, data: Data)? {
        let folder = recovery.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        let suffixes = identities.map { Clippings.conflictID("", $0) + ".json" }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { (file: URL) -> Bool in
                file.lastPathComponent.hasPrefix("window-") && suffixes.contains { file.lastPathComponent.hasSuffix($0) }
            }
            .sorted { (a: URL, b: URL) -> Bool in
                if a == recovery { return b != recovery }
                if b == recovery { return false }
                return a.lastPathComponent < b.lastPathComponent
            }
        guard let file = files.first else { return nil }
        return (file, try Data(contentsOf: file))
    }
    private func checkpoint() throws {
        durable = false
        try FileManager.default.createDirectory(at: recovery.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Draft(text: text, base: base)).write(to: recovery, options: .atomic)
        durable = true
    }
    private func save(_ actions: StudyActions, preserveBranch: Bool) {
        guard loaded, unsaved else { return }
        do {
            guard let card = try actions.clipping(uid) else { throw StudyActions.Problem.message("Restore this clipping before saving your comment") }
            if let head = try actions.clippingCommentHeads(uid).first(where: { $0.uid == base }), head.comment == text {
                // A crash after the study save but before recovery removal is harmless.
            } else {
                base = try actions.changeClipping(card, comment: text, base: base, preserveCommentBranch: preserveBranch)
            }
            unsaved = false; error = nil
            heads = try actions.clippingCommentHeads(uid)
            if FileManager.default.fileExists(atPath: recovery.path) { try FileManager.default.removeItem(at: recovery) }
            if let recovered, recovered.url != recovery, recovered.text == text,
               (try? Data(contentsOf: recovered.url)) == recovered.data {
                // Unchanged bytes alone do not prove we saved its writing: this window may
                // have edited out words. Keep the original unless its complete text was
                // actually saved, and preserve any newer writing in the other window too.
                try FileManager.default.removeItem(at: recovered.url)
            }
            recovered = nil
            durable = false
            load(actions) // Offer the next retained window's draft, if there is one.
        } catch {
            self.error = error.localizedDescription
            // Refresh remote heads even on failure; leave text and its original base alone.
            heads = (try? actions.clippingCommentHeads(uid)) ?? heads
        }
    }
}
