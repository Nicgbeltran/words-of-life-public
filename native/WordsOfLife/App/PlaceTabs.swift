import Foundation
#if os(macOS)
import AppKit
#endif

// One tab per place (lane w1-navigation; the newcomer audit's S3, F7). A place the sidebar opens
// (Model/SidebarPlan.swift's `SidebarPlace`: Today, Prayer, Memory, the Library, Clippings, My words,
// Search, the Topic Guide, Drafts from Claude, Sermons I heard, Ready for Sunday, Trash) comes to the
// front where it's open, as always. Otherwise it takes the spot of the place tab the sidebar opened
// last in the tile it opens in, unless that tab was kept: the look-up rule (lane TABS, `lookUpTab`,
// `reuseLookUp`) applied to places. The replaced tab closes as its × closes it (`close(_:)`), so Undo
// Close Tab brings it back. Menu commands, keys, Claude's ops and links inside pages still open a kept
// tab (they are explicit asks, not browsing): only the sidebar's rows come here.

extension AppModel {
    /// How long a passing tab is new: a change to the study in this time (a page writing as it opens,
    /// today's rotation) doesn't keep it.
    static let passingGrace: TimeInterval = 2

    /// Opens a place from a sidebar row. `newTab` (Open in New Tab, a ⌘-click on the Mac) keeps it:
    /// it opens beside and is never replaced. The iPhone shows one page at a time: there it opens as
    /// it always did.
    func openPlace(_ place: SidebarPlace, newTab: Bool = false) {
        #if os(macOS)
        let newTab = newTab || NSEvent.modifierFlags.contains(.command)
        #endif
        if Device.isPhone { openPlaceAsBefore(place); return }
        forgetGonePassingPlaces()
        // Open anywhere already: that tab, to the front (kept, if he asked for it in a tab of its own).
        if let open = tiles.allTabs.first(where: place.holds) {
            openPlaceAsBefore(place)
            if newTab { keepPlace(open) }
            return
        }
        let id = place.tabID
        let page = TabPage(id: id)
        // A sermon's tab that won't let go (its last lift unsaved) keeps everything as it was.
        guard canLeaveSermonScroll(to: page) else { return }
        if !newTab, let old = passingPlaceTab(for: place) {
            // In before the old one, so its tile never empties and closes; then the old one closes as
            // its × closes it (Undo Close Tab has it).
            tiles.open(id, in: tiles.tile(holding: old)?.id, front: false, before: old)
            openPlaceAsBefore(place)
            guard tiles.contains(id) else { tiles.close(id); return }
            if let tab = ReaderTab(id: old) { close(tab) }
            if tiles.contains(old) { tiles.close(old) }
            if tiles.contains(id) { tiles.select(id) }
        } else {
            openPlaceAsBefore(place)
        }
        guard tiles.contains(id) else { return }
        if newTab {
            passingPlaces.remove(id)
        } else {
            markPassing(id, place)
        }
        saveTabs()
    }

    /// The place opened as it was before this lane: its page's own flag or call (each brings its tab
    /// forward where it is, else adds it in the tile read in).
    func openPlaceAsBefore(_ place: SidebarPlace) {
        switch place {
        case .today: showToday()
        case .prayer: showPrayer()
        case .memory: showMemory()
        case .library: openLibrary()
        case .clippings: showClippings()
        case .myWords: showingMyWords = true
        case .search: searching = true
        case .topicGuide: libraryOpening = .guide("")
        case .drafts: reviewingDrafts = true
        case .sermons: browsingSermons = true
        case .journal: showJournal()  // lane journal: its page in a tab, or pushed on the iPhone's Browse
        case .readiness: showingReadiness = true
        case .trash: showTrash()
        // w1-wave: the list pages of lanes w1-writing and w1-lesson (each its tab, or the iPhone's sheet).
        case .manuscripts: showManuscripts()
        case .lessons: openLessons()
        case .sermonPreps: showSermonPreparations()
        }
    }

    /// The passing place tab a new place takes the spot of: in the tile the place opens in (the tile
    /// read in), its front when that passes, else the one shown there last; never one he kept or did
    /// something in. Nil: a new tab.
    func passingPlaceTab(for place: SidebarPlace) -> String? {
        guard let tile = tiles.tiles.first(where: { $0.id == tiles.readingTile }) else { return nil }
        let candidates = [tile.front].compactMap { $0 } + tile.recent + tile.tabs
        return candidates.first { id in
            guard passingPlaces.contains(id), tile.tabs.contains(id) else { return false }
            if actedIn(id) { passingPlaces.remove(id); return false }
            return true
        }
    }

    /// He did something in this passing tab that the study doesn't hear of: ran a search in Search
    /// (its kept search moved since the tab opened), or opened a page inside the Library.
    func actedIn(_ id: String) -> Bool {
        switch SidebarPlace(tab: id) {
        case .search?: return keptSearch != (passingSearch ?? keptSearch)
        case .library?: return libraryDepth > 0
        default: return false
        }
    }

    /// The study changed (`changed()`): a passing tab in front of the active tile is kept from now on,
    /// as he did something in it (checked a prayer, wrote a clipping's comment, practised a verse). Not
    /// in its first moments, when the page itself may write as it opens.
    func keepPassingPlaceActedIn(now: Date = .now) {
        guard changesNotHis == 0, let front = tiles.activeFront, passingPlaces.contains(front) else { return }
        if let since = passingSince[front], now.timeIntervalSince(since) < Self.passingGrace { return }
        passingPlaces.remove(front)
        passingSince[front] = nil
        saveTabs()
    }

    /// Changes made for him, not by him in the tab in front: Claude's ops (`ClaudeOps.take`), notes
    /// shared in from the share sheet (`takeSharedNotes`), a sermon's live listening. They keep no
    /// passing tab (review, w1-navigation).
    @discardableResult
    func notByHim<T>(_ change: () throws -> T) rethrows -> T {
        changesNotHis += 1
        defer { changesNotHis -= 1 }
        return try change()
    }

    /// The passing tabs read back at launch: each new again (the grace, so the launch's own writes
    /// don't keep it), and a passing Search tab's search as it is now.
    func passingRestored() {
        for id in passingPlaces { passingSince[id] = .now }
        if passingPlaces.contains(TabPage.search.id) { passingSearch = keptSearch }
    }

    /// Keep This Tab on a place's tab (its tab menu), or Let the Next Place Use This Tab.
    func keepPlace(_ id: String, _ keep: Bool = true) {
        if keep {
            passingPlaces.remove(id)
            passingSince[id] = nil
        } else if let place = SidebarPlace(tab: id), tiles.contains(id) {
            markPassing(id, place)
        }
        saveTabs()
    }

    /// A place's tab the next sidebar place may take (shown as Keep This Tab in its menu).
    func isPassingPlace(_ id: String) -> Bool { passingPlaces.contains(id) }

    private func markPassing(_ id: String, _ place: SidebarPlace) {
        passingPlaces.insert(id)
        passingSince[id] = .now
        if place == .search { passingSearch = keptSearch }
    }

    /// Marks of tabs no longer open go (a tab turned into another, closed by any path), so a tab of
    /// that place opened later some other way (⇧⌘L) isn't taken for a passing one.
    func forgetGonePassingPlaces() {
        let open = Set(tiles.allTabs)
        guard !passingPlaces.isSubset(of: open) else { return }
        passingPlaces.formIntersection(open)
        passingSince = passingSince.filter { open.contains($0.key) }
    }
}
