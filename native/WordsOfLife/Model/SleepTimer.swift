import Foundation

/// The World English Bible player's sleep timer (lane System doorways, W1-21): stop after so many
/// minutes, or when the chapter being read ends. Playback state only: not saved, not synced.
struct SleepTimer: Equatable {
    enum Choice: Hashable, Identifiable {
        case minutes(Int)
        case endOfChapter

        var id: String { title }
        var title: String {
            switch self {
            case .minutes(let n): "\(n) Minutes"
            case .endOfChapter: "End of Chapter"
            }
        }
    }

    static let choices: [Choice] = [.minutes(5), .minutes(15), .minutes(30), .minutes(45), .minutes(60), .endOfChapter]

    let choice: Choice
    /// When it stops; nil when it stops at the chapter's end instead.
    let deadline: Date?

    init(_ choice: Choice, from now: Date = .now) {
        self.choice = choice
        if case .minutes(let n) = choice { deadline = now.addingTimeInterval(Double(n) * 60) } else { deadline = nil }
    }

    var endsWithChapter: Bool { choice == .endOfChapter }

    func isDue(at date: Date) -> Bool { deadline.map { date >= $0 } ?? false }
}

/// Both sources share the player's More menu. Downloads belong to chapter audio only.
enum AudioMenu {
    enum Item: String, Identifiable {
        case sleepTimer, chapterDownloads, downloadedAudio
        var id: String { rawValue }
    }
    static func items(sermon: Bool) -> [Item] {
        sermon ? [.sleepTimer] : [.sleepTimer, .chapterDownloads, .downloadedAudio]
    }
    static func endMessage(title: String?) -> String { "Stops when \(title ?? "this chapter") ends" }
}
