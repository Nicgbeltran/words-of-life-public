import Foundation
import SwiftData

#if DEBUG
/// The two full days of the speed test's journal (`DebugScene.seedJournal`, SpeedUITests' journal tests): how many
/// strokes each holds, and how a day's own page comes out of the test's copy to make room for one. Here, not beside
/// the seed, so the Mac's tests hold it: it is the one thing in the app that deletes a day for good.
@MainActor
enum JournalSeed {
    static let todayStrokes = 2_000, fullStrokes = 5_000

    /// Whether the seed may take a day's own page out: only in the folder SpeedUITests makes beside the gate's private
    /// copy ("…-journal"), on a scratch run, and never through a link to some other folder. Any other study keeps
    /// every day it has.
    static func replaces(folder: URL, isScratch: Bool) -> Bool {
        isScratch && folder.lastPathComponent.hasSuffix("-journal")
            && folder.resolvingSymlinksInPath().lastPathComponent.hasSuffix("-journal")
    }

    /// Takes out of `context`, not saved, a day that doesn't hold just the strokes it should: a page he wrote himself,
    /// or the seed's own after the writing test added to it. Says whether it did.
    static func clears(_ uid: String, unless strokes: Int, in context: ModelContext) throws -> Bool {
        guard try self.strokes(uid, in: context) != strokes else { return false }
        let leafUID = SermonScroll.leafUID(uid)
        for row in try context.fetch(FetchDescriptor<WritingPiece>(predicate: #Predicate { $0.sessionUID == uid || $0.placeUID == leafUID })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<WritingLeaf>(predicate: #Predicate { $0.sessionUID == uid || $0.uid == leafUID })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<SermonPassage>(predicate: #Predicate { $0.sermonUID == uid })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<SermonSession>(predicate: #Predicate { $0.uid == uid })) { context.delete(row) }
        return true
    }

    /// The strokes on a day's page, as the store holds them.
    static func strokes(_ uid: String, in context: ModelContext) throws -> Int {
        try context.fetch(FetchDescriptor<WritingPiece>(predicate: #Predicate { $0.sessionUID == uid }))
            .reduce(0) { $0 + $1.elementList.filter { $0.kind == "stroke" }.count }
    }
}
#endif
