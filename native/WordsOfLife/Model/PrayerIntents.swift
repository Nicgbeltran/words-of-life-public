import AppIntents
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Only generic navigation is donated to Siri; no entities/words are enumerated by an intent. The
/// study's doorways (StudyIntents.swift) take a passage as plain text: no note entities, no note text.
struct OpenPrayerIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Prayer"
    static var description = IntentDescription("Open private prayer selection inside Words of Life. Opening records nothing.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        PrayerIntentNavigation.open(.open)
        return .result()
    }
}
struct AddPrayerRequestIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Prayer Request"
    static var description = IntentDescription("Review the subject and words inside the app before saving a request.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        PrayerIntentNavigation.open(.add)
        return .result()
    }
}
struct UpdatePrayerRequestIntent: AppIntent {
    static var title: LocalizedStringResource = "Update Prayer Request"
    static var description = IntentDescription("Choose a request privately inside the app, then review and save an update.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        PrayerIntentNavigation.open(.update)
        return .result()
    }
}
/// The app's one AppShortcutsProvider (an app may have only one): Prayer's, and the study's
/// doorways (StudyIntents.swift).
struct WordsOfLifeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenTodayIntent(), phrases: ["Open Today in \(.applicationName)"], shortTitle: "Today", systemImageName: "sun.max")
        AppShortcut(intent: AddNoteIntent(), phrases: ["Add a note in \(.applicationName)", "Add note in \(.applicationName)"], shortTitle: "Add Note", systemImageName: "square.and.pencil")
        AppShortcut(intent: ListenToChapterIntent(), phrases: ["Listen to a chapter in \(.applicationName)", "Read the Bible aloud in \(.applicationName)"],
                    shortTitle: "Listen", systemImageName: "headphones")
        AppShortcut(intent: OpenPrayerIntent(), phrases: ["Open prayer in \(.applicationName)"], shortTitle: "Prayer", systemImageName: "hands.sparkles")
        AppShortcut(intent: AddPrayerRequestIntent(), phrases: ["Add a prayer request in \(.applicationName)"], shortTitle: "Add request", systemImageName: "plus")
        AppShortcut(intent: UpdatePrayerRequestIntent(), phrases: ["Update a prayer request in \(.applicationName)"], shortTitle: "Update request", systemImageName: "square.and.pencil")
    }
}
@MainActor enum PrayerIntentNavigation {
    static func open(_ route: PrayerSystemRoute) {
        #if os(macOS)
        NSWorkspace.shared.open(route.url)
        #else
        UIApplication.shared.open(route.url)
        #endif
    }
}

struct PrayerFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource = "Prayer presentation"
    static var description = IntentDescription("Show a prayer category and suppress optional prompts on this device. Does not change any request or prayer record.")
    @Parameter(title: "Prayer category", default: "all") var category: String
    // Off by default: the system hands back the filter's defaults when no Focus applies one (a
    // fresh iPad simulator with no Focus read `quiet` true while it defaulted to true), and as true
    // it hid the offers to continue another device's work, place or sermon, and every tip, on
    // every device (2026-10-14). The defaults are the app as usual.
    @Parameter(title: "Quiet optional prompts", default: false) var quiet: Bool
    var displayRepresentation: DisplayRepresentation { .init(title: "Prayer presentation", subtitle: "Visibility on this device") }
    func perform() async throws -> some IntentResult {
        guard category == "all" || Prayers.categories.contains(category) else { throw SetFocusFilterIntentError.notFound }
        // The OS owns the current Focus configuration. Reading current on activation handles
        // both applying and removing a filter, without a sticky synced/defaults status.
        NotificationCenter.default.post(name: Self.changed, object: nil)
        return .result()
    }
    static let changed = Notification.Name("WordsOfLifePrayerFocusChanged")
}

extension AppModel {
    func refreshPrayerFocus() async {
        let filter = try? await PrayerFocusFilter.current
        pulse.surfaces.applyFocus(category: filter?.category, quiet: filter?.quiet)
        Hints.shared.suppressed = pulse.surfaces.suppressPrompts
    }
}
