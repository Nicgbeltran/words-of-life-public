import Foundation

/// Pure ordering, custom drag-and-drop reordering, optional kind-sorting, and swipe-window rules
/// for the iPhone's reading tabs (lane iphone-tabs-dock + iphone-tabs-reorder).
///
/// Kept platform-independent under `Model/` so the Mac logic suite tests every rule directly.
enum PhoneTabsLayout {
    /// Device-local `defaults` key storing the iPhone's custom tab order (`[ReaderTab.id]`).
    static let orderKey = "phoneTabOrder"

    /// Category buckets used for subtle card badges and the optional one-tap "Sort by kind" action.
    enum Group: Int, CaseIterable, Hashable, Sendable {
        case bibles = 0
        case commentaries = 1
        case books = 2
        case sermons = 3

        /// Glossary-aligned section title (never bare "Vault").
        var title: String {
            switch self {
            case .bibles: "Bibles"
            case .commentaries: "Commentaries"
            case .books: "Books"
            case .sermons: "Sermons"
            }
        }

        /// Singular badge shown on each tab card in the unified drag-and-drop grid.
        var singular: String {
            switch self {
            case .bibles: "Bible"
            case .commentaries: "Commentary"
            case .books: "Book"
            case .sermons: "Sermon"
            }
        }
    }

    /// Tabs that belong in the iPhone's Reader pager and holistic Tabs screen: Bibles, commentaries,
    /// books (including vault works and books outside the 66), and sermons. Today, Notes, Library,
    /// Prayer, Memory, and Browse are top-level iPhone bottom-bar places instead.
    static func isReadingTab(_ tab: ReaderTab) -> Bool {
        switch tab {
        case .bible, .bibleTab, .book, .sermon: true
        default: false
        }
    }

    /// Group assignment for any reading tab (used for card kind badges and optional "Sort by kind").
    static func group(of tab: ReaderTab) -> Group {
        switch tab {
        case .bible, .bibleTab:
            return .bibles
        case .book(let id):
            switch id.kind {
            case .commentary: return .commentaries
            case .sermons: return .sermons
            case .classic, .vault, .otherBook: return .books
            }
        case .sermon:
            return .sermons
        default:
            return .books
        }
    }

    /// Short singular kind label for a tab card ("Bible", "Commentary", "Book", "Sermon").
    static func kindLabel(of tab: ReaderTab) -> String {
        group(of: tab).singular
    }

    /// Free, unsiloed left-to-right order used by the iPhone Reader swipe pager, the top pill strip,
    /// and the holistic `Tabs` drag-and-drop grid: respects `customOrder` first, then appends any
    /// newly opened reading tabs in their strip order.
    static func ordered(_ tabs: [ReaderTab], customOrder: [String] = []) -> [ReaderTab] {
        var byID: [String: ReaderTab] = [:]
        var unique: [ReaderTab] = []
        for tab in tabs where isReadingTab(tab) {
            if byID[tab.id] == nil {
                byID[tab.id] = tab
                unique.append(tab)
            }
        }
        guard !customOrder.isEmpty else { return unique }
        var result: [ReaderTab] = []
        result.reserveCapacity(unique.count)
        var placed: Set<String> = []
        for id in customOrder {
            if let tab = byID[id], placed.insert(id).inserted {
                result.append(tab)
            }
        }
        for tab in unique where placed.insert(tab.id).inserted {
            result.append(tab)
        }
        return result
    }

    /// Optional one-tap sort by kind: Bibles (`.bible` first, then secondary Bibles) → Commentaries
    /// → Books → Sermons, preserving relative order inside each kind.
    static func grouped(_ tabs: [ReaderTab]) -> [ReaderTab] {
        let unique = ordered(tabs)
        var result: [ReaderTab] = []
        result.reserveCapacity(unique.count)
        for grp in Group.allCases {
            var members = unique.filter { group(of: $0) == grp }
            if grp == .bibles, let primaryIdx = members.firstIndex(of: .bible), primaryIdx != 0 {
                let primary = members.remove(at: primaryIdx)
                members.insert(primary, at: 0)
            }
            result.append(contentsOf: members)
        }
        return result
    }

    /// Computes the updated custom order after dragging `movingID` onto `targetID`.
    static func reordered(tabs: [ReaderTab], customOrder: [String], moving movingID: String, to targetID: String) -> [String] {
        var ids = ordered(tabs, customOrder: customOrder).map(\.id)
        guard movingID != targetID,
              let from = ids.firstIndex(of: movingID),
              let to = ids.firstIndex(of: targetID) else {
            return ids
        }
        let item = ids.remove(at: from)
        ids.insert(item, at: to)
        return ids
    }

    /// Neighbor to the left (`step == -1`) or right (`step == +1`) of `current` in the active order,
    /// or `nil` when already at the edge or not found.
    static func adjacent(to current: ReaderTab, in tabs: [ReaderTab], customOrder: [String] = [], step: Int) -> ReaderTab? {
        let sorted = ordered(tabs, customOrder: customOrder)
        guard let idx = sorted.firstIndex(of: current) else { return nil }
        let target = idx + step
        guard sorted.indices.contains(target) else { return nil }
        return sorted[target]
    }

    /// Keeps only the active tab and its immediate left/right neighbors materialized in the iPhone
    /// horizontal pager so dozens of open tabs stay light on memory.
    static func shouldRenderPage(at index: Int, active: Int) -> Bool {
        abs(index - active) <= 1
    }
}
