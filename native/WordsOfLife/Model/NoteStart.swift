import Foundation

// One way to start a note, and write first (lane w1-navigation; the newcomer audit's S7 and S8,
// F5 and F12): the pure parts of Your writing's + Note menu (YourWriting.swift) and the note
// editor's File in… fold and footer (NotesPane.swift), so their words are tested without a view.

/// The + Note menu's title in Your writing (lane w1-navigation, S7): it names the place the note
/// will be on, the verses selected or the whole chapter ("On Romans 8:28", "On Romans 8").
enum YourWritingStart {
    static func title(place: String?, chapter: String) -> String {
        "On " + (place ?? chapter)
    }
}

/// The note editor's footer (lane w1-navigation, S8): Saved alone when there's nothing to save, Save
/// note (⌘↩) only while there are unsaved changes, Accept for a draft from Claude.
enum NoteEditorFooter {
    enum Shows: Equatable {
        /// "Saved" (or nothing for a new note with nothing in it yet), no button.
        case saved
        /// The status ("Unsaved changes", "Not saved: …") and Save note.
        case saveNote
        /// A draft from Claude: Accept.
        case accept
    }

    static func shows(isUnsaved: Bool, draft: Bool) -> Shows {
        if draft { return .accept }
        return isUnsaved ? .saveNote : .saved
    }
}

/// The note editor's File in… fold (lane w1-navigation, S8): the note's notebook and tags, below the
/// words, its label saying where the note is filed.
enum FileIn {
    /// "File in… · Romans · #grace, #hope", or "File in… · Not in a notebook".
    static func label(notebook: String?, tags: [String]) -> String {
        var parts = ["File in…", notebook ?? "Not in a notebook"]
        if !tags.isEmpty { parts.append(tags.map { "#" + $0 }.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    /// Open: as he left it, or held open while tags are typed but not added, so that warning is
    /// never folded away.
    static func isOpen(chosen: Bool, pendingTags: [String]) -> Bool {
        chosen || !pendingTags.isEmpty
    }
}
