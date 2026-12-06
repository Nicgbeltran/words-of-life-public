import Foundation
#if os(iOS)
import ActivityKit

/// Deliberately contains no request IDs, names, words, counts or elapsed-time score.
struct PrayerSessionAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { var active = true }
    var startedAt: Date?
}
#endif

@MainActor enum PrayerLiveActivity {
    @discardableResult static func start(enabled: Bool) -> String? {
        #if os(iOS)
        guard enabled else { return nil }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return "Live Activities are unavailable or disabled on this device. Return to the session inside the app." }
        guard Activity<PrayerSessionAttributes>.activities.isEmpty else { return nil }
        do {
            _ = try Activity.request(attributes: PrayerSessionAttributes(startedAt: .now),
                                     content: ActivityContent(state: .init(), staleDate: .now.addingTimeInterval(3600)), pushType: nil)
        } catch { return "The system could not start a Live Activity. The session is still available inside the app." }
        return nil
        #else
        return nil
        #endif
    }
    static func end() {
        #if os(iOS)
        let activities = Activity<PrayerSessionAttributes>.activities
        Task {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        #endif
    }
    static func startedDates() -> [Date] {
        #if os(iOS)
        return Activity<PrayerSessionAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
            .map { $0.attributes.startedAt ?? .now }
        #else
        return []
        #endif
    }
}

enum PrayerSessionRecovery {
    static func started(current: Date?, activities: [Date], enabled: Bool) -> Date? {
        current ?? (enabled ? activities.min() : nil)
    }
}
