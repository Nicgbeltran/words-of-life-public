import Foundation
import SwiftData

/// Each stretch of a sermon's writing plays from the moment it was written (decision 175, W2-10
/// part 2). Worked out from part 1's rows and N4's start; nothing is stored and reading never writes.
struct ListeningStretchMoments: Equatable, Sendable {
    /// A stretch's moment, by its uid ("start" or its drop piece's uid).
    var byStretch: [String: Double] = [:]
    /// Every page of a stretch (its own uid, a continuation, a kept-aside page) to the stretch.
    var stretchOfPage: [String: String] = [:]
    func moment(page: String) -> Double? { byStretch[stretchOfPage[page] ?? page] }
}

extension ListeningMoments {
    static func listenTitle(_ seconds: Double) -> String { "Listen from " + time(seconds) }
}

extension StudyActions {
    /// How long before `startedAt` writing may be and the start still be the sermon's: two devices
    /// opening the scroll at once (CloudKit keeps the later `startedAt`; N4's start is the earlier).
    static let listeningStartSlack: TimeInterval = 300

    /// No current recording, a removed one, or no writing: nothing. A stretch's writing time is the
    /// first writing in it (leaf pages and ink on its printed words, never its drop, never a moved
    /// page's empty marker). N4's start counts only when `startedAt` is set and no writing is older
    /// than it (by more than the slack): a sermon from before N4, whose scroll was opened later
    /// (setting `startedAt` then) or whose pages moved in with their old dates, takes moments only
    /// from what the app played while he wrote.
    func listeningStretches(_ sermon: SermonSession, length: Double? = nil, stretches given: [SermonScroll.Stretch]? = nil) -> ListeningStretchMoments {
        guard let recording = SermonRecordings.momentRecording(recording(of: sermon), length: length) else { return .init() }
        let pieces = sermonPieces(sermon.uid).filter { $0.placeKind != "scroll" && !$0.elementList.isEmpty }
        guard let last = pieces.map(\.createdAt).max(), let earliest = pieces.map(\.createdAt).min() else { return .init() }
        var result = ListeningStretchMoments()
        // Ink on the main passage's printed words, before any drop, is the opening stretch too.
        result.stretchOfPage["start"] = "start"
        for stretch in given ?? sermonStretches(sermon) {
            result.stretchOfPage[stretch.uid] = stretch.uid
            // Pages written in the box have no passage dropped between them, and are written minutes
            // apart: each plays from its own first writing.
            for page in stretch.pages { result.stretchOfPage[page.uid] = stretch.uid == "start" ? page.uid : stretch.uid }
        }
        var first: [String: Date] = [:]
        for piece in pieces {
            guard let stretch = result.stretchOfPage[piece.pageUID ?? "start"] else { continue }
            first[stretch] = min(first[stretch] ?? piece.createdAt, piece.createdAt)
        }
        let start = sermon.startedAt.flatMap { started in
            earliest >= started.addingTimeInterval(-Self.listeningStartSlack) ? min(started, earliest) : nil
        }
        let edges = listeningMomentEdges()
        for (stretch, at) in first {
            result.byStretch[stretch] = ListeningMoments.moment(at: at, recording: recording, spans: edges, sermonStart: start, lastWritten: last)
        }
        return result
    }
}
