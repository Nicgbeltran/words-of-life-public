import Foundation

/// Doorways into the study from outside the app (lane System doorways; W1-70, W1-55, W1-56), beside
/// passage links (PassageURL.swift) and the prayer routes (PrayerSystemRoutes.swift):
///
///     wordsoflife://today                 Today, in the window in front (a task tracker study block)
///     wordsoflife://note/John.3.16        the passage with a new note on its verses, as Add note does
///     wordsoflife://listen/Psalms.23      the chapter read aloud (the Bible on the page; lane read-aloud)
///
/// A passage is written in any form a passage link's passage takes (PassageURL.reference); a
/// passage link's `?bible=` and `?window=new` aren't read here. Each ends in the reader, editor or
/// player already there. A note with no passage at all is W2-08's, so `note` needs one.
enum StudyRoute: Equatable {
    case today
    case memory
    case voiceCapture
    case heatmap
    case note(PassageRef)
    case listen(PassageRef)
    case problem(String)

    static let hosts = ["today", "memory", "voice-capture", "heatmap", "note", "listen"]

    /// Nil when the URL isn't one of these (a passage link, a prayer route, another app's).
    static func parse(_ url: URL, books: [(name: String, chapters: Int)]) -> StudyRoute? {
        guard url.scheme?.lowercased() == PassageURL.scheme, let host = url.host?.lowercased(), hosts.contains(host),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var path = parts.path
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        switch host {
        case "today":
            return path.isEmpty ? .today : .problem("A Today link is just wordsoflife://today.")
        case "memory":
            return path.isEmpty ? .memory : .problem("A Memory link is just wordsoflife://memory.")
        case "voice-capture":
            return path.isEmpty ? .voiceCapture : .problem("A Voice Capture link is just wordsoflife://voice-capture.")
        case "heatmap":
            return path.isEmpty ? .heatmap : .problem("A Study Heatmap link is just wordsoflife://heatmap.")
        default:
            guard !path.isEmpty else {
                return .problem("This Words of Life link names no passage. A link looks like \(example(host)).")
            }
            switch PassageURL.reference(path, books: books) {
            // Its example as this link's kind, not a passage link's.
            case .problem(let message): return .problem(message.replacingOccurrences(of: "\(PassageURL.scheme)://ref/Rom.8.28", with: example(host))
                .replacingOccurrences(of: "\(PassageURL.scheme)://ref/", with: "\(PassageURL.scheme)://\(host)/"))
            case .open(let link):
                // The recording is by chapter: a verse narrows nothing.
                return host == "note" ? .note(link.ref) : .listen(PassageRef(book: link.ref.book, chapter: link.ref.chapter))
            }
        }
    }

    private static func example(_ host: String) -> String {
        host == "listen" ? "\(PassageURL.scheme)://listen/Psalms.23" : "\(PassageURL.scheme)://note/John.3.16"
    }

    /// The link, readable as written (wordsoflife://note/John.3.16).
    var url: URL {
        func link(_ host: String, _ ref: PassageRef?) -> URL {
            var parts = URLComponents()
            parts.scheme = PassageURL.scheme
            parts.host = host
            if let ref { parts.path = URLComponents(url: PassageURL.link(ref), resolvingAgainstBaseURL: false)?.path ?? "" }
            return parts.url!
        }
        switch self {
        case .today, .problem: return link("today", nil)
        case .memory: return link("memory", nil)
        case .voiceCapture: return link("voice-capture", nil)
        case .heatmap: return link("heatmap", nil)
        case .note(let ref): return link("note", ref)
        case .listen(let ref): return link("listen", ref)
        }
    }
}

/// The player is the app's (App/AudioPlayer.swift, not in the test target): the app sets these at
/// launch so the model can start a chapter and stop the audio when the player is closed.
@MainActor
enum ListeningHooks {
    /// Starts a chapter playing; returns what's wrong instead when the recording hasn't it.
    static var play: (_ book: String, _ chapter: Int) -> String? = { _, _ in nil }
    /// The player turned off in a window: Close pauses (the author's pick D7).
    static var closed: () -> Void = {}
}

extension AppModel {
    /// A doorway link for this window; false when the URL isn't one (a passage link or a prayer route).
    @discardableResult
    func openStudyURL(_ url: URL) -> Bool {
        guard let route = StudyRoute.parse(url, books: books.map { (name: $0.name, chapters: $0.chapters) }) else { return false }
        open(route)
        return true
    }

    func open(_ route: StudyRoute) {
        switch route {
        case .today:
            showToday()
        case .memory:
            showMemory()
        case .voiceCapture:
            openLibraryPage(.voiceCapture)
        case .heatmap:
            openLibraryPage(.heatmap)
        case .problem(let message):
            problem = message
        case .note(let ref):
            // Asked first, so a refusal (the drawing box open, a note that can't save) leaves the page.
            guard canReplaceEditor() else { return }
            show(ref)
            // The verses the link names, never words selected in a book or commentary beside them
            // (selectedAnchor answers from `surface` first; data-safety review, pitch round).
            surface = nil
            if ref.verse == nil { noteOnChapter() } else { noteOnSelection() }
        case .listen(let ref):
            // Read aloud by the voice on the device, from the verse the link names (lane read-aloud);
            // the WEB recording where the voice isn't in the build.
            if AudioPlayer.shared.canReadAloud {
                show(ref)
                if let wrong = listenToChapter(ref.book, ref.chapter, from: ref.verse) { problem = wrong }
                return
            }
            if let wrong = ListeningHooks.play(ref.book, ref.chapter) {
                problem = wrong
                return
            }
            show(ref)
            listening = true
        }
    }
}
