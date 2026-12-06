import SwiftUI

/// Which window has the first model (the app's own, which does the app-wide work) and which
/// unsaved-note slots the others hold.
@MainActor
enum StudyWindows {
    static var firstTaken = false
    static var slots: Set<Int> = []
    /// The Bible a passage link asked for (`?bible=ESV&window=new`), for the new window it opens.
    static var bibles: [WindowPlace: String] = [:]

    static func freeSlot() -> Int {
        var n = 1
        while slots.contains(n) { n += 1 }
        slots.insert(n)
        return n
    }
}

/// One window: the app's model in the first, a model of its own in each other (its passage,
/// selection, note, drawing box and panels), sharing the study (AppModel.anotherWindow).
struct StudyWindow: View {
    let first: AppModel
    let place: WindowPlace?
    @State private var own: AppModel?
    @State private var isFirst = false
    @State private var pendingURL: URL?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var multipleWindows
    #if os(macOS)
    @Environment(\.controlActiveState) private var controlActiveState
    #endif

    var body: some View {
        // The first of these is a mark of the launch (TimingLog.windowBody); a flag's read from then on.
        let _ = TimingLog.windowBody()
        Group {
            if let model = isFirst ? first : own {
                RootView()
                    // Its first frame, then what the launch held back (LaunchHold.swift).
                    .task { await model.finishLaunchHold() }
                    .modifier(TimingWindow(model: model))
                    // Every reference: where it goes, a new window, its preview (PassagePreview.swift).
                    .modifier(PassageLinkRoot())
                    .modifier(PrayerReminderWindow())
                    .environment(model)
                    .focusedSceneValue(\.studyModel, model)
                    .navigationTitle("\(model.location.book) \(model.location.chapter) — Words of Life")
                    #if os(macOS)
                    .onChange(of: controlActiveState, initial: true) { _, state in
                        if state == .key { BibleServices.activeModel = model }
                    }
                    #endif
            } else {
                Color.clear
            }
        }
        // White or dark as chosen in Reader options, whatever the device is set to (decision 62).
        .readingAppearance()
        // The study's green for every control (decision 80): buttons, toggles, chosen rows.
        .tint(Theme.accent)
        .onOpenURL { url in
            if let model = isFirst ? first : own { open(url, in: model) }
            else { pendingURL = url }
        }
        // A link opened from another app goes to a window already open (the one in front), not a
        // new one each time, so a passage link's Back returns to where you were there.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onContinueUserActivity("com.apple.corespotlightitem") { activity in
            guard let identifier = activity.userInfo?["kCSSearchableItemActivityIdentifier"] as? String,
                  let url = PrayerSpotlightEntry.route(identifier: identifier) else { return }
            if let model = isFirst ? first : own { _ = model.openSystemURL(url) }
            else { pendingURL = url }
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            guard let url = activity.webpageURL,
                  PrayerUniversalLink.parse(url, host: PrayerUniversalLink.configuredHost) != nil else { return }
            if let model = isFirst ? first : own { _ = model.openSystemURL(url) }
            else { pendingURL = url }
        }
        .onAppear {
            guard !isFirst, own == nil else { return }
            if !StudyWindows.firstTaken {
                // The app's own model always has a window while any is open: it holds the note
                // recovered at launch, and what DebugScene sets up.
                StudyWindows.firstTaken = true
                isFirst = true
                if let place, place.book != first.location.book || place.chapter != first.location.chapter || place.verse != nil {
                    first.show(PassageRef(book: place.book, chapter: place.chapter, verse: place.verse, endVerse: place.endVerse))
                }
            } else {
                let model = first.anotherWindow(at: place.map { .init(book: $0.book, chapter: $0.chapter) },
                                                slot: StudyWindows.freeSlot())
                if let place, let verse = place.verse {
                    model.show(PassageRef(book: place.book, chapter: place.chapter, verse: verse, endVerse: place.endVerse))
                    model.backStack = []
                }
                own = model
            }
            if let model = isFirst ? first : own { model.windowShownForBoxes(); model.refreshSystemSurfaces() }
            // A passage link that asked for a new window in a Bible (PassageURL.swift).
            if let place, let bible = StudyWindows.bibles.removeValue(forKey: place), let model = isFirst ? first : own,
               let id = PassageURL.bible(bible, offered: model.openLibrary.readingChoices()) {
                model.readBible(id)
            }
            // Opened from a tab beside the text: that tab showing beside this window's text.
            if let model = isFirst ? first : own, let tab = place?.beside {
                model.besideColumns = [tab]
                model.besideOpen = true
            }
            // A tab that left another window for this one, where it was read there.
            if let model = isFirst ? first : own, let place, let tab = place.tab {
                if let token = place.token, WindowPlace.arrivals.remove(token) != nil {
                    model.openArrived(place)
                } else if isFirst, !model.tiles.contains(tab) {
                    // Restored at launch as the first window, which reads the first window's tabs:
                    // the work it was made for, at its saved place (Codex, branch round 1). A window
                    // of its own keeps its own tabs, so a work closed there stays closed.
                    var saved = place
                    saved.page = nil
                    saved.paragraph = nil
                    model.openArrived(saved)
                }
            }
            if let pendingURL, let model = isFirst ? first : own {
                open(pendingURL, in: model)
                self.pendingURL = nil
            }
        }
        .onDisappear {
            // A leaf's page live in the window is saved and its leaf freed for another window (lane leaf-tabs).
            if isFirst { first.flushUnsaved(); first.windowClosedWithBox(); StudyWindows.firstTaken = false; isFirst = false }
            if let own { own.flushUnsaved(); own.windowClosedWithBox(); StudyWindows.slots.remove(own.slot) }
        }
    }
}

extension StudyWindow {
    /// A passage link (wordsoflife://ref/…, PassageURL.swift) in this window with Back to where it
    /// was, or in a new window when it says `window=new`; any other link as before.
    private func open(_ url: URL, in model: AppModel) {
        guard PassageURL.isLink(url) else {
            // Today, a note on a passage, a chapter read aloud (StudyRoutes.swift); else a prayer route.
            if !model.openStudyURL(url) { _ = model.openSystemURL(url) }
            return
        }
        if multipleWindows, case .open(let link)? = PassageURL.parse(url, books: model.books.map { (name: $0.name, chapters: $0.chapters) }),
           link.newWindow {
            let ref = link.ref
            let place = WindowPlace(book: ref.book, chapter: ref.chapter, verse: ref.verse,
                                    endVerse: ref.endChapter == nil ? ref.endVerse : nil)
            if let bible = link.bible { StudyWindows.bibles[place] = bible }
            openWindow(value: place)
            return
        }
        model.openPassageURL(url)
    }
}

extension FocusedValues {
    /// The model of the window in front, for the menu bar's commands.
    @Entry var studyModel: AppModel?
}

extension AppModel {
    /// The passage in this window, for Open in New Window.
    var windowPlace: WindowPlace {
        WindowPlace(book: location.book, chapter: location.chapter, verse: selection?.start,
                    endVerse: selection.map { $0.end == $0.start ? nil : $0.end } ?? nil)
    }
}

/// The window in front is the one the timing log asks what's showing (TimingLog.swift).
private struct TimingWindow: ViewModifier {
    let model: AppModel
    #if os(macOS)
    @Environment(\.controlActiveState) private var state
    private var inFront: Bool { state == .key }
    #else
    @Environment(\.scenePhase) private var state
    private var inFront: Bool { state == .active }
    #endif

    func body(content: Content) -> some View {
        content
            .onAppear { LaunchPhases.mark(.appeared); TimingLog.screen = { [weak model] in model?.timingScreen ?? .other } }
            .onChange(of: state) { if inFront { TimingLog.screen = { [weak model] in model?.timingScreen ?? .other } } }
    }
}
