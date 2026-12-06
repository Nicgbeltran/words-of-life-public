import AppIntents
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Siri, Shortcuts and the Action button's doorways into the study (lane System doorways; W1-70,
/// W1-55, W1-56). Each opens the app and follows its link (StudyRoutes.swift), so a task tracker
/// block, a shortcut and Siri reach the same reader, editor and player. None saves anything: a
/// note is written and saved in the editor as always.
struct OpenTodayIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Today"
    static var description = IntentDescription("Open Today in Words of Life.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        StudyIntentNavigation.open(StudyRoute.today.url)
        return .result()
    }
}

struct AddNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Note"
    static var description = IntentDescription("Open a passage in Words of Life with a new note on its verses, to write and save there.")
    static var openAppWhenRun = true
    @Parameter(title: "Passage", description: "John 3:16, Rom 8:28–30, Psalm 23…", requestValueDialog: "Which passage?") var passage: String
    @MainActor func perform() async throws -> some IntentResult {
        StudyIntentNavigation.open(StudyIntentNavigation.url("note", passage))
        return .result()
    }
}

struct ListenToChapterIntent: AppIntent {
    static var title: LocalizedStringResource = "Listen to a Chapter"
    // App Intents' metadata takes only literal text.
    #if PUBLIC_EDITION
    static var description = IntentDescription("Play a chapter of the World English Bible read aloud in Words of Life.")
    #else
    static var description = IntentDescription("Play a chapter read aloud in Words of Life, in the Bible on your page.")
    #endif
    static var openAppWhenRun = true
    @Parameter(title: "Passage", description: "Psalm 23, John 3…", requestValueDialog: "Which chapter?") var passage: String
    @MainActor func perform() async throws -> some IntentResult {
        StudyIntentNavigation.open(StudyIntentNavigation.url("listen", passage))
        return .result()
    }
}

@MainActor enum StudyIntentNavigation {
    /// wordsoflife://<host>/<the passage as typed or spoken>; the app reads it with its own books.
    static func url(_ host: String, _ passage: String?) -> URL {
        var parts = URLComponents()
        parts.scheme = PassageURL.scheme
        parts.host = host
        if var passage = passage?.trimmingCharacters(in: .whitespacesAndNewlines), !passage.isEmpty {
            // Dictation writes "John 3 16" for John 3:16.
            passage = passage.replacingOccurrences(of: #"(\d+)\s+(\d+)$"#, with: "$1:$2", options: .regularExpression)
            parts.path = "/" + passage
        }
        return parts.url ?? URL(string: "\(PassageURL.scheme)://\(host)")!
    }

    static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}
