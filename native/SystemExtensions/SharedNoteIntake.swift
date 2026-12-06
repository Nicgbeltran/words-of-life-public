import Foundation

/// Text shared as a Note (lane system-extensions, decision 176): handed to the app, which saves it as a
/// note with No Passage Yet through its own study actions (NoteShareInbox). Wire-compatible with
/// NoteShareInbox.Handoff; the extension links no study models. What the app would refuse for good is
/// refused here first, with a message, so nothing waits in the folder that can never land.
struct SharedNoteIntake: Codable {
    var id = UUID()
    var text: String
    var sourceURL: URL?

    static let folderName = "NoteCapture"
    /// The app reads a hand-off up to this size (NoteShareInbox.maxFileBytes).
    static let maxFileBytes = 4_000_000

    /// From what the host shared: its words (and any extra links), with the page's link last.
    init(_ prayer: SharedPrayerIntake) throws {
        text = prayer.text
        sourceURL = prayer.sourceURL
        try check()
    }

    /// The note's words as the app will save them (NoteShareInbox.body).
    var body: String {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let link = sourceURL?.absoluteString, !words.contains(link) else { return words }
        return words.isEmpty ? link : words + "\n\n" + link
    }

    func check() throws {
        let body = body
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw NSError(domain: "NoteShare", code: 1, userInfo: [NSLocalizedDescriptionKey: "Select text or a link to share."])
        }
        if body.count > 100_000 {
            throw NSError(domain: "NoteShare", code: 3, userInfo: [NSLocalizedDescriptionKey: "Share at most 100,000 characters."])
        }
        if body.contains("](drawing:") {
            throw NSError(domain: "NoteShare", code: 5, userInfo: [NSLocalizedDescriptionKey: "That text names a handwritten page; copy it into a note in the app instead."])
        }
    }

    func write(in folder: URL) throws {
        try check()
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxFileBytes else {
            throw NSError(domain: "NoteShare", code: 6, userInfo: [NSLocalizedDescriptionKey: "That's too much to share as one note."])
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: id.uuidString + ".json"), options: .atomic)
    }
}
