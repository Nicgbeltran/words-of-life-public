import Foundation
import SwiftUI

/// Lane prayer-plain (W1-07, W1-08, W1-19): Prayer from these verses' passage, the Prayer list's key
/// gate and the day Add to today’s session writes.

/// The passage Prayer from these verses… was asked for, frozen before the selection bar goes.
struct PrayerPassageTarget: Identifiable {
    let id = UUID()
    let passage: PassageRef
}

extension AppModel {
    func prayFromPassage(_ anchor: Anchor) {
        prayerFromPassage = PrayerPassageTarget(passage: PassageRef(book: anchor.book, chapter: anchor.chapter, verse: anchor.start,
                                                                     endVerse: anchor.end == anchor.start ? nil : anchor.end))
    }
}

extension PrayerUI {
    enum ListKey: Equatable { case next, previous, detail, edit, prayed, search }

    /// The Prayer list's keys (CORE:41) act only while the list itself has focus, and E, P and Return
    /// only on a selected request: otherwise the key is left to whatever has it, such as an editor
    /// opened from a row (W1-08, GAP-PAGES-2: "e" and "p" lost in Prayer sheets).
    static func listKey(_ key: Character, listFocused: Bool, hasSelection: Bool, canEdit: Bool) -> ListKey? {
        guard listFocused else { return nil }
        switch key {
        case KeyEquivalent.downArrow.character: return .next
        case KeyEquivalent.upArrow.character: return .previous
        case KeyEquivalent.return.character: return hasSelection ? .detail : nil
        case "e", "E": return hasSelection && canEdit ? .edit : nil
        case "p", "P": return hasSelection ? .prayed : nil
        case "/": return .search
        default: return nil
        }
    }
}

extension PrayerUI {
    /// The day Add to today’s session writes to: the prayer day now, only when it is the day shown.
    static func addToTodayDay(current: String, shown: String) -> String? {
        current.isEmpty || current != shown ? nil : current
    }
}
