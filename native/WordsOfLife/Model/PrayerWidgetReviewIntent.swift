#if os(iOS)
import AppIntents
import Foundation

/// Interactive previews can ask for a reviewed action. They never write a prayed event in
/// the extension, and contain only an opaque request ID and day, never private parameters.
struct ReviewWidgetPrayerIntent: AppIntent {
    static var title: LocalizedStringResource = "Review prayer recording"
    static var openAppWhenRun = true
    @Parameter(title: "Request ID") var requestUID: String
    @Parameter(title: "Prayer day") var on: String
    init() {}
    init(requestUID: String, on: String) { self.requestUID = requestUID; self.on = on }
    func perform() async throws -> some IntentResult & OpensIntent {
        let route = PrayerRecordingRoute(requestUID: requestUID, on: on)
        guard PrayerRecordingRoute.parse(route.url) != nil else { throw NSError(domain: "PrayerWidget", code: 1) }
        return .result(opensIntent: OpenURLIntent(route.url))
    }
}
#endif
