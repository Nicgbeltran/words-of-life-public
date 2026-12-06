import Foundation

/// Text shared to Words of Life as a Note (lane system-extensions, decision 176). The share extension
/// writes a hand-off (SystemExtensions/SharedNoteIntake.swift) into `NoteCapture/`; the app saves each
/// as a note with No Passage Yet (decision 165) through `StudyActions.newNote`, its uid the hand-off's
/// id, and removes the file only after the save. A file is read on its own, so one bad file never holds
/// the others; one refused for good moves to `NoteCapture/Refused/`, never deleted.
enum NoteShareInbox {
    static let folderName = "NoteCapture"
    static let refusedName = "Refused"
    /// A hand-off's file can be this large (the extension refuses a larger one first): 100,000
    /// characters of pointed Hebrew or emoji run to several bytes each.
    static let maxFileBytes = 4_000_000

    /// Wire-compatible with SharedNoteIntake; the extension links no study models.
    struct Handoff: Codable, Equatable {
        var id: UUID
        var text: String
        var sourceURL: URL?
    }

    /// The real app's folder, in the system group's container. Debug and test runs never read it
    /// (AppModel.noteShareFolder): every build signed by the team shares that container on the Mac.
    static var groupFolder: URL? {
        PublicEdition.groupContainer(TodayWidgetSnapshot.group)?
            .appending(path: folderName, directoryHint: .isDirectory)
    }

    /// The note's words: what was shared, then its page's link on its own line when the words don't
    /// already hold it.
    static func body(_ handoff: Handoff) -> String {
        let words = handoff.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let link = handoff.sourceURL?.absoluteString, !words.contains(link) else { return words }
        return words.isEmpty ? link : words + "\n\n" + link
    }

    /// Why a hand-off can never become a note (it moves to Refused/), or nil.
    static func refusal(_ body: String) -> String? {
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "nothing to save" }
        if body.count > 100_000 { return "longer than 100,000 characters" }
        if body.contains("](drawing:") { return "it names a handwritten page" }
        return nil
    }

    struct Result {
        /// The notes made now, oldest first.
        var saved: [Note] = []
        /// One line for each file kept or refused: the file's name and why.
        var problems: [(file: String, why: String)] = []
    }

    static func isSafeSourceURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return true
    }

    @MainActor
    static func take(in folder: URL, actions: StudyActions) -> Result {
        var result = Result()
        // Oldest first (by when the extension wrote them), so the last saved is the newest share.
        let made = { (url: URL) in (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { (made($0), $0.lastPathComponent) < (made($1), $1.lastPathComponent) }
        for file in files {
            guard let data = ClaudeOps.checkedRegularFile(file, maxBytes: maxFileBytes),
                  let handoff = try? JSONDecoder().decode(Handoff.self, from: data),
                  file.lastPathComponent == handoff.id.uuidString + ".json",
                  handoff.sourceURL.map(isSafeSourceURL) ?? true else {
                refuse(file, in: folder, why: "it couldn't be read as a shared note", into: &result)
                continue
            }
            let uid = handoff.id.uuidString.lowercased()
            let body = body(handoff)
            if let note = actions.note(uid) {
                // Saved before and the file not yet gone (the app stopped in between): the same note is
                // done, even in Trash (never recreated or brought back). Another note under the uid: kept.
                let first = actions.revisions(of: uid).first { $0.parentUID == nil }?.body
                if note.resource == "thought:\(uid)", first == body {
                    try? FileManager.default.removeItem(at: file)
                } else {
                    result.problems.append((file.lastPathComponent, "another note already has its id; it's kept in \(folderName)"))
                }
                continue
            }
            if let why = refusal(body) {
                refuse(file, in: folder, why: why, into: &result)
                continue
            }
            do {
                let note = try actions.newNote(.noPassage(uid), body: body)
                result.saved.append(note)
                // The note is saved (newNote committed it): only now does the hand-off go.
                try? FileManager.default.removeItem(at: file)
            } catch {
                result.problems.append((file.lastPathComponent, "it couldn't be saved (\(error.localizedDescription)); it's kept to try again"))
            }
        }
        return result
    }

    private static func refuse(_ file: URL, in folder: URL, why: String, into result: inout Result) {
        let refused = folder.appending(path: refusedName, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: refused, withIntermediateDirectories: true)
        // Never over one already set aside: both are kept (decision 111).
        var target = refused.appending(path: file.lastPathComponent)
        while FileManager.default.fileExists(atPath: target.path) {
            target = refused.appending(path: file.deletingPathExtension().lastPathComponent + "-" + UUID().uuidString.prefix(8).lowercased() + ".json")
        }
        if (try? FileManager.default.moveItem(at: file, to: target)) == nil {
            result.problems.append((file.lastPathComponent, why + "; it's kept in \(folderName)"))
        } else {
            result.problems.append((file.lastPathComponent, why + "; it's kept in \(folderName)/\(refusedName)"))
        }
    }
}

extension AppModel {
    /// Where this run reads shared notes: the system group's container for the real app only; a
    /// scratch store's own `NoteCapture/` for debug and test runs; nowhere otherwise.
    var noteShareFolder: URL? {
        // A study that fell back to memory (it wouldn't open, nor a new one: Store.makeContainer) keeps
        // nothing: the hand-offs wait for a study that does.
        guard !actions.context.container.configurations.contains(where: \.isStoredInMemoryOnly) else { return nil }
        if keepsArchive && Self.keepsViewSettings { return NoteShareInbox.groupFolder }
        if Store.isScratch { return Store.folder.appending(path: NoteShareInbox.folderName, directoryHint: .isDirectory) }
        return nil
    }

    /// Text shared as a Note, saved now. The newest opens in the editor only when nothing is open (no
    /// editor, no drawing box); otherwise only a message. A problem is said once per launch.
    func takeSharedNotes() {
        guard let folder = noteShareFolder else { return }
        let result = NoteShareInbox.take(in: folder, actions: actions)
        let fresh = result.problems.filter { !reportedShareProblems.contains($0.file) }
        for problem in fresh { reportedShareProblems.insert(problem.file) }
        if let first = fresh.first {
            problem = "A note shared to Words of Life wasn't saved: \(first.why)" + (fresh.count > 1 ? " (and \(fresh.count - 1) more)" : "")
        }
        guard let newest = result.saved.last else { return }
        for _ in result.saved { FeatureUse.count(.noteWay70b) }
        notByHim { changed() }  // w1-navigation: a note shared in keeps no passing place tab
        let count = result.saved.count
        if editing == nil && drawing == nil {
            open(newest)
            message = count == 1 ? "Saved from Share · No passage yet" : "\(count) notes saved from Share · No passage yet"
        } else {
            message = (count == 1 ? "A note saved from Share" : "\(count) notes saved from Share") + " · No passage yet"
        }
    }
}
