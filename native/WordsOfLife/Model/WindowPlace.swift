import Foundation

/// A window's passage, for Open in New Window (WordsOfLifeApp's `WindowGroup(for:)`). Kept in Model
/// so the logic tests read it (lane Tab drop zones).
struct WindowPlace: Codable, Hashable {
    var book: String
    var chapter: Int
    var verse: Int?
    var endVerse: Int?
    /// A tab beside the text to show in the new window (a tab's Open in New Window; BesideTabs.swift).
    /// Optional, so a window kept by an older version still reopens.
    var beside: String? = nil
    /// A tile's tab that left another window for this one (lane Tab drop zones: a drag out of the
    /// window, the tab menu's Open in New Window), and what makes each such window new.
    var tab: String? = nil
    var token: String? = nil
    /// A work's page and paragraph as it was read in the window it left, and whether it followed the
    /// Bible there (Codex, branch round 1: its saved place can be seconds old, its link a choice).
    var page: Reading.PageID? = nil
    var paragraph: Int? = nil
    var linked: Bool? = nil
    /// How it followed there (BookFollow's raw value, lane BOOK), read before `linked`, which older
    /// places carry alone (on is both ways).
    var follow: String? = nil

    /// The tokens of tabs sent to a new window in this run (AppModel.windowPlace(taking:)): a window
    /// the system restores at launch keeps its value, and must not open its work again.
    @MainActor static var arrivals: Set<String> = []
}
