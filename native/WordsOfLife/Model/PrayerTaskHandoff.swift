import Foundation

/// Only deliberately selected action, opaque identity and a navigation link leave WoL.
/// The task tracker's existing add route opens its normal capture draft; opening never creates a task.
struct PrayerTaskHandoff: Equatable {
    enum Action: String, CaseIterable {
        case askForUpdate = "Ask for an update"
        case call = "Call"
        case checkIn = "Check in"
        /// For an answered request: the task tracker reads it as a check-in (docs/prayer/people-link.md).
        case tellAnswer = "Tell them about the answer"

        /// The answer is theirs to hear once it's answered; before that, it isn't offered.
        static func choices(answered: Bool) -> [Action] {
            answered ? [.tellAnswer, .askForUpdate, .call, .checkIn] : [.askForUpdate, .call, .checkIn]
        }
    }
    var action: Action = .askForUpdate
    let personUID: String
    let prayerUID: String

    var sourceURL: URL? {
        guard let uid = PrayerRoute.personUID(personUID), Self.validPrayerUID(prayerUID) else { return nil }
        var parts = URLComponents()
        parts.scheme = PassageURL.scheme; parts.host = "prayer"
        parts.queryItems = [.init(name: "person", value: uid), .init(name: "request", value: prayerUID)]
        return parts.url
    }

    var captureText: String { action.rawValue + " about:" + (PrayerRoute.personUID(personUID) ?? "") }
    var copyText: String { captureText + "\nSource: " + (sourceURL?.absoluteString ?? "") }
    var url: URL? {
        guard let source = sourceURL else { return nil }
        var parts = URLComponents()
        parts.scheme = "slots"; parts.host = "add"
        parts.queryItems = [.init(name: "text", value: captureText), .init(name: "notes", value: "Source: " + source.absoluteString)]
        return parts.url
    }

    static func validPrayerUID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 500 && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            && !value.split(separator: "/").contains("..")
    }
}
