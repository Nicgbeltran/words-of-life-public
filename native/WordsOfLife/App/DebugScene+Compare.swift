import Foundation
import SwiftUI

#if DEBUG
/// Debug steps for the Translations tab's comparison, stepping through Bibles on the page and
/// passage links (TextComparisonView.swift, BibleSwitcher.swift, PassageURL.swift), kept apart
/// from DebugScene.swift. Nothing they do is saved as a setting:
///   compare=BSB+KJV+ESV  the Translations group opened in Compare on the selection, with these
///                        versions (this run only)
///   compare-base         the base's words struck through before each difference (this run only)
///   compare-alone        with WOL_SNAPSHOT on the Mac: the comparison on the selection drawn alone,
///                        400 and 330 points wide (the study column, an iPhone), into compare-*.png
///   bible-step=N         ⌥⌘→ N times (negative: ⌥⌘←); each Bible on the page into compare.txt
///   link=URL             a passage link opened as from another app (wordsoflife://ref/…), into compare.txt
///   where                the first window's passage, Back and how many other windows are open, into compare.txt
extension DebugScene {
    static var drawsComparison = false
    /// The selection the comparison is drawn for (the off-screen window's text view clears the model's).
    static var comparisonSelection: AppModel.Selection?
    static var compareLines: [String] = []

    static func compareStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case let c where c.hasPrefix("compare="):
            TextComparisonView.debugVersions = c.dropFirst(8).split(separator: "+").joined(separator: ",")
            AppModel.viewDefaults.set("compare", forKey: "nativeStudyTab")
        case "compare-base":
            TextComparisonView.debugShowBase = true
        case "compare-alone":
            drawsComparison = true
            comparisonSelection = model.selection
        case let b where b.hasPrefix("bible-step="):
            let n = Int(b.dropFirst(11)) ?? 1
            for _ in 0..<abs(n) {
                model.stepBible(n < 0 ? -1 : 1)
                compareLines.append("bible-step: \(model.readerOptions.bible.isEmpty ? AppModel.studyBible : model.readerOptions.bible)"
                                    + " · selection \(model.selection.map { "\($0.start)-\($0.end)" } ?? "none") · \(model.message ?? "")")
            }
            writeLines()
        case let l where l.hasPrefix("link="):
            let text = String(l.dropFirst(5))
            if let url = URL(string: text) {
                let before = model.location
                let handled = model.openPassageURL(url)
                compareLines.append("link \(text): handled \(handled) · from \(before.book) \(before.chapter) to \(model.location.book) \(model.location.chapter)"
                                    + " · selection \(model.selection.map { "\($0.start)-\($0.end)" } ?? "none") · bible \(model.readerOptions.bible)"
                                    + " · back \(model.backStack.last?.label ?? "none") · problem \(model.problem ?? "none")")
                model.problem = nil
            } else {
                compareLines.append("link \(text): not a URL")
            }
            writeLines()
        // Where the first window is and how many others are open: a link sent from outside (`open -a`)
        // should land in the window open, or in a new one only with `window=new`.
        case "where":
            compareLines.append("where: \(model.location.book) \(model.location.chapter) · selection \(model.selection.map { "\($0.start)-\($0.end)" } ?? "none")"
                                + " · bible \(model.readerOptions.bible) · back \(model.backStack.last?.label ?? "none")"
                                + " · other windows \(StudyWindows.slots.count) · problem \(model.problem ?? "none")")
            writeLines()
        default: return false
        }
        return true
    }

    private static func writeLines() {
        guard let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] else { return }
        try? FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
        try? compareLines.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appending(path: "compare.txt"), atomically: true, encoding: .utf8)
    }

    /// Renders that need a window (macOS), before the app quits.
    static func compareHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        guard drawsComparison, let s = comparisonSelection ?? model.selection else { return }
        model.selection = s
        let place = VersePlace(book: model.location.book, chapter: model.location.chapter, start: s.start, end: s.end)
        for width in [400.0, 330.0] {
            await renderHosted("compare-\(Int(width))", ScrollView {
                VStack(alignment: .leading, spacing: 8) { TranslationsTab(place: place) }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }, model: model, size: CGSize(width: width, height: 1500), into: dir)
        }
        #endif
    }
}
#endif
