import Foundation
import SwiftUI

#if DEBUG
/// Debug steps for the study column (docs/redesign.md › The study column; Model/StudyColumn.swift),
/// kept apart from DebugScene.swift:
///   column=TAB      choose the research tab: commentary, words, context (crossrefs: the iPhone's)
///   crossrefs       the selection's Cross refs: the commentary tab's band, open (Notes › Cross refs
///                   on the iPhone); crossrefs-fold  the band folded (lane Cross refs in the column)
///   commentary=ID   the work the Commentary tab reads ("barnes")
///   infull          read it in full (Your writing folded away)
///   lock            lock the column on the selected verses
///   step=N          the commentary stepped N verses on (negative: back)
///   everywork       the Commentary tab's Every work (decision 90); everylines / everycards: one
///                   line for each work, or cards (`beside=every-work` puts it beside the text)
///   scope=S         the Everything group's scope: verses, chapter or book (CitationSpread)
///   opengroup=ID    a Context group open (library-everything)
///   columnshots     with WOL_SNAPSHOT on the Mac: the column drawn alone, light and dark, with Your
///                   writing and each tab, then Barnes in full: column-commentary.png, column-words.png,
///                   column-context.png, column-infull.png (and -dark beside
///                   each), and what the tabs hold into column.txt
/// For instance `WOL_DEMO=select=28,reveal,commentary=barnes,columnshots`, or the whole window with
/// `WOL_MAC_WINDOW=1440x900` (window.png).
extension DebugScene {
    static var drawsColumn = false

    static func studyColumnStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case let t where t.hasPrefix("column="):
            if let tab = ResearchTab(rawValue: String(t.dropFirst(7))) { model.studyColumn.tab = tab }
        case let c where c.hasPrefix("commentary="):
            AppModel.viewDefaults.set(String(c.dropFirst(11)), forKey: "nativeCommentary")
        case "infull": model.studyColumn.readingInFull = true
        case "crossrefs":
            try? await Task.sleep(for: .seconds(1))  // the tiles drawn, so their room is known
            // Drawn off-screen only (WOL_SNAPSHOT): the room the snapshot's window gives, past the sidebar.
            if model.tilesRoom == .zero, let size = ProcessInfo.processInfo.environment["WOL_MAC_WINDOW"]?
                .split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                model.tilesRoom = CGSize(width: size[0] - 260, height: size[1] - 40)
            }
            model.showCrossReferences()
        case "crossrefs-fold": AppModel.viewDefaults.set(false, forKey: AppModel.crossRefsOpenKey)
        // Every work on the verse in the Commentary tab (decision 90); everylines: one line each.
        case "everywork": AppModel.viewDefaults.set(true, forKey: "commentaryEveryWork")
        case "everylines":
            AppModel.viewDefaults.set(true, forKey: "everyWorkLines")
            AppModel.viewDefaults.set(true, forKey: "everyWorkLinesNarrow")
        case "everycards":
            AppModel.viewDefaults.set(false, forKey: "everyWorkLines")
            AppModel.viewDefaults.set(false, forKey: "everyWorkLinesNarrow")
        case "lock": model.studyColumn.pinned = model.columnPlace
        case let s where s.hasPrefix("step="):
            if let n = Int(s.dropFirst(5)), let place = model.columnPlace {
                let verse = max(1, place.start + n)
                model.studyColumn.step(from: place, to: VersePlace(book: place.book, chapter: place.chapter, start: verse, end: verse))
            }
        case "columnshots": drawsColumn = true
        // The Everything group's scope (Verses · Chapter · Book, CitationSpread) for this run: "scope=chapter".
        case let c where c.hasPrefix("scope="): AppModel.viewDefaults.set(String(c.dropFirst(6)), forKey: "everythingScope")
        // Only this Context group open, for this run: "onlygroup=library-everything".
        case let g where g.hasPrefix("onlygroup="): AppModel.viewDefaults.set(String(g.dropFirst(10)), forKey: ContextGroups.openKey)
        // A Context group open for this run: "opengroup=library-everything".
        case let g where g.hasPrefix("opengroup="):
            let line = AppModel.viewDefaults.string(forKey: ContextGroups.openKey) ?? ContextGroups.openAtFirst
            AppModel.viewDefaults.set(ContextGroups.opening(String(g.dropFirst(10)), in: line), forKey: ContextGroups.openKey)
        default: return false
        }
        return true
    }

    /// The column drawn alone with each tab (a window of its own, off-screen, as the word study's
    /// sheet is drawn), before the app quits.
    static func studyColumnHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        guard drawsColumn else { return }
        let before = (tab: model.studyColumn.tab, full: model.studyColumn.readingInFull)
        let shots: [(String, ResearchTab, Bool)] = [("commentary", .commentary, false), ("words", .words, false),
                                                     ("context", .context, false), ("infull", .commentary, true)]
        var lines: [String] = []
        let s = model.researchSummary(model.columnPlace, commentary: AppModel.viewDefaults.string(forKey: "nativeCommentary") ?? "tyndale")
        lines.append("column on \(model.columnPlace?.label ?? "\(model.location.book) \(model.location.chapter)"), locked \(model.studyColumn.pinned != nil): "
                     + "commentary \(s.commentaries.map(String.init) ?? "-") “\(s.commentary)”, words \(s.words.map(String.init) ?? "-") “\(s.word)”, "
                     + "cross refs \(s.crossrefs.map(String.init) ?? "-") “\(s.crossref)”, people \(s.people) places \(s.places) hymns \(s.hymns) pictures \(s.pictures)")
        try? lines.joined(separator: "\n").write(to: dir.appending(path: "column.txt"), atomically: true, encoding: .utf8)
        for (name, tab, full) in shots {
            model.studyColumn.tab = tab
            model.studyColumn.readingInFull = full
            await renderHosted("column-\(name)", NotesPane().defaultAppStorage(AppModel.viewDefaults), model: model,
                               size: CGSize(width: 480, height: 1180), into: dir)
        }
        model.studyColumn.tab = before.tab
        model.studyColumn.readingInFull = before.full
        #endif
    }
}
#endif
