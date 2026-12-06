import Foundation
import Observation

/// Generic external destinations contain no prayer words or person identity. Opening only
/// changes presentation; capture/update require a separate reviewed, validated Save.
enum PrayerSystemRoute: String, CaseIterable {
    case open, add, update, session, privacy
    var url: URL { URL(string: "\(PassageURL.scheme)://prayer/" + rawValue)! }

    static func parse(_ url: URL) -> PrayerSystemRoute? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == PassageURL.scheme, parts.host?.lowercased() == "prayer",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.query == nil else { return nil }
        if parts.path.isEmpty { return .open }
        return Self(rawValue: String(parts.path.dropFirst()))
    }
}

struct PrayerCaptureDraft: Identifiable, Equatable, Codable {
    var id = UUID()
    var text = ""
    var sourceURL: URL?
    var updating = false

    static let textLimit = 100_000
    static func reviewedInput(text: String, source: URL?) throws -> Self {
        guard text.count <= textLimit else { throw StudyActions.Problem.message("Share at most 100,000 characters at a time") }
        if let source {
            guard ["https", "http"].contains(source.scheme?.lowercased() ?? ""), source.host != nil,
                  source.user == nil, source.password == nil, source.absoluteString.count <= 8_192 else {
                throw StudyActions.Problem.message("The source needs an http or https link without sign-in details")
            }
        }
        return Self(text: text, sourceURL: source)
    }
}

@MainActor @Observable
final class PrayerSystemState {
    let defaults: UserDefaults
    var spotlightGeneric: Bool { didSet { defaults.set(spotlightGeneric, forKey: "prayerSpotlightGeneric") } }
    var spotlightPeople: Set<String> { didSet { defaults.set(spotlightPeople.sorted(), forKey: "prayerSpotlightPeople") } }
    var widgetPreview: Bool { didSet { defaults.set(widgetPreview, forKey: "prayerWidgetPreview") } }
    var liveActivity: Bool { didSet { defaults.set(liveActivity, forKey: "prayerLiveActivity") } }
    var suppressPrompts = false
    var focusCategory: String?
    var focusActive = false

    /// What the Prayer presentation Focus filter asks of this device. A filter is read even when
    /// no Focus applies one, with its defaults (all prayers, prompts not quiet), so a Focus counts
    /// as on only when it changes something.
    func applyFocus(category: String?, quiet: Bool?) {
        focusCategory = category.flatMap { Prayers.categories.contains($0) ? $0 : nil }
        suppressPrompts = quiet ?? false
        focusActive = focusCategory != nil || suppressPrompts
    }
    init(defaults suppliedDefaults: UserDefaults? = nil) {
        let defaults = suppliedDefaults ?? AppModel.viewDefaults
        self.defaults = defaults
        spotlightGeneric = defaults.bool(forKey: "prayerSpotlightGeneric")
        spotlightPeople = Set(defaults.stringArray(forKey: "prayerSpotlightPeople") ?? [])
        widgetPreview = defaults.bool(forKey: "prayerWidgetPreview")
        liveActivity = defaults.bool(forKey: "prayerLiveActivity")
    }
}

extension AppModel {
    func beginPrayerCapture(_ draft: PrayerCaptureDraft = .init(), fromInbox: Bool = false) {
        if fromInbox && deferredPrayerCaptureIDs.contains(draft.id) { return }
        if !fromInbox { deferredPrayerCaptureIDs.remove(draft.id) }
        // Keep the current sheet identity and its edited state until Save or confirmed
        // Discard. Another Add/Update/share route must not replace an active draft.
        if let active = prayerCapture {
            if draft.id != active.id, !pendingPrayerCaptures.contains(where: { $0.id == draft.id }) {
                pendingPrayerCaptures.append(draft)
            }
            return
        }
        showPrayer(route: prayerRoute)
        prayerCapture = draft
    }

    @discardableResult func openSystemURL(_ url: URL) -> Bool {
        if let route = PrayerUniversalLink.parse(url, host: PrayerUniversalLink.configuredHost) {
            return openSystemURL(route.url)
        }
        if let recording = PrayerRecordingRoute.parse(url) {
            showPrayer(); prayerRecording = recording; return true
        }
        guard let route = PrayerSystemRoute.parse(url) else { return openPrayerURL(url) }
        switch route {
        case .open: showPrayer()
        case .session: reconcilePrayerSession(); showPrayer()
        case .add: beginPrayerCapture()
        case .update: beginPrayerCapture(.init(updating: true))
        case .privacy: showingPrivacyDestinations = true
        }
        return true
    }

    func startPrayerSession() {
        guard prayerSessionStarted == nil else { showPrayer(); return }
        prayerSessionStarted = .now
        showPrayer()
        prayerLiveActivityProblem = PrayerLiveActivity.start(enabled: pulse.surfaces.liveActivity)
    }

    func endPrayerSession() {
        prayerSessionStarted = nil
        prayerLiveActivityProblem = nil
        PrayerLiveActivity.end()
    }

    func refreshSystemSurfaces() {
        guard !launchHeld else { return }
        let phase = LaunchPhases.begin(.surfaces)
        defer { LaunchPhases.end(phase) }
        reconcilePrayerSession()
        // Text shared as a Note: the real container for the real app, a scratch store's own folder for
        // a debug run (NoteShareInbox, decision 176), so it sits before the real app's gate.
        takeSharedNotes()
        guard keepsArchive && Self.keepsViewSettings else { return }
        loadPrayerSurfacePresentation(at: prayerClockDate(.now))
        Task { await refreshPrayerFocus() }
        takeSharedPrayerCaptures()
        publishTodayWidget()
    }

    /// Independent of the visible Prayer/Today screens. This read never sets up or
    /// deals a day, and the revision/day key is checked before stamping widget data.
    func loadPrayerSurfacePresentation(at date: Date) {
        guard !launchHeld else { return }
        // the task tracker's roster in, this device's open-request counts out (PeopleLink).
        syncPeopleLink()
        do {
            try pulse.prayerSurfacePresentation.load(actions, revision: pulse.prayerRevision, at: date, preparesDay: false)
        } catch {
            pulse.prayerSurfacePresentation.clear()
            report(error)
        }
        guard keepsArchive && Self.keepsViewSettings else { return }
        let snapshot = pulse.prayerSurfacePresentation.snapshot
        PrayerWidgetPublishing.publish(enabled: pulse.surfaces.widgetPreview, presentation: snapshot, at: date)
        // With an unreadable source, remove stale private names. The user's selection
        // stays intact and will be reindexed after a successful read; opt-out always works.
        PrayerSpotlight.shared.reconcile(generic: pulse.surfaces.spotlightGeneric,
                                       selected: pulse.surfaces.spotlightPeople, people: snapshot?.people ?? [])
    }

    func reconcilePrayerSession() {
        // On a cold return, restore the generic session from an existing system
        // activity. No prayer record is made and no private payload is needed.
        prayerSessionStarted = PrayerSessionRecovery.started(current: prayerSessionStarted,
                                                            activities: PrayerLiveActivity.startedDates(),
                                                            enabled: pulse.surfaces.liveActivity)
        if !pulse.surfaces.liveActivity { PrayerLiveActivity.end() }
    }
}
