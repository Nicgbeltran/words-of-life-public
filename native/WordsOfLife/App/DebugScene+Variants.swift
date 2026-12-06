import Foundation
import SwiftUI

#if DEBUG
/// Debug steps for the Textual variants panel (docs/native-plan.md decision 68), kept apart from
/// DebugScene.swift:
///   variants      with WOL_SNAPSHOT on the Mac: the panel on the selected verses drawn alone into
///                 variants.png (its AppKit text included), and what it holds into variants.txt
///   verses=A-B    select verses A to B of the chapter
///   jump=ID       scroll the notes pane to a section ("study-variants", "study-words"…), as the
///                 study strip's chips do, for a screenshot (the iPad simulator's)
extension DebugScene {
    static var drawsVariants = false
    /// The selection the panel is drawn for: the off-screen window's new text view reports its own
    /// empty selection when it's made, which clears the model's.
    static var variantsSelection: AppModel.Selection?

    static func variantsStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case "variants":
            drawsVariants = true
            variantsSelection = model.selection
            if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
                try? FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
                try? variantsSummary(model).write(to: URL(fileURLWithPath: dir).appending(path: "variants.txt"), atomically: true, encoding: .utf8)
            }
        case let v where v.hasPrefix("verses="):
            let bounds = v.dropFirst(7).split(separator: "-").compactMap { Int($0) }
            if let first = bounds.first { model.selection = .init(start: first, end: bounds.last ?? first) }
        case let j where j.hasPrefix("jump="):
            try? await Task.sleep(for: .seconds(1))
            model.notesJump = String(j.dropFirst(5))
        default: return false
        }
        return true
    }

    /// What the panel holds for the selection, line by line.
    static func variantsSummary(_ model: AppModel) -> String {
        guard let s = model.selection else { return "no selection" }
        let book = model.location.book, chapter = model.location.chapter
        let v = model.reference.variants
        let found = v.passage(book: book, chapter: chapter, start: s.start, end: s.end)
        let counts = v.counts(book: book, chapter: chapter, start: s.start, end: s.end)
        var lines = ["\(book) \(chapter):\(s.start)-\(s.end): available \(v.isAvailable), \(counts.places) places, \(counts.manuscripts) manuscripts"]
        lines += TextualVariantsPanel.nasbNotes(model, start: s.start, end: s.end).map { "NASB \($0.verse)\($0.note.letter): \($0.note.text)" }
        lines += found.rated.map { p in "rated \(p.id) \(p.chapter):\(p.verse): " + p.readings.map { "\($0.rating.isEmpty ? "-" : $0.rating) \($0.literal)" }.joined(separator: " | ") }
        lines += (found.editions + found.minor).map { p in
            "\(p.id)\(p.minor ? " (minor)" : ""): " + p.readings.map { "\($0.kind == .omits ? "omits" : String($0.text.prefix(50))) [\($0.editions.joined(separator: " "))]" }.joined(separator: " | ")
        }
        lines += found.manuscripts.map { "\($0.witness.short) \($0.verse) \($0.state.rawValue): \($0.reading.prefix(90))" }
        return lines.joined(separator: "\n")
    }

    /// Renders that need a window (macOS), before the app quits.
    static func variantsHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        guard drawsVariants, let s = variantsSelection ?? model.selection else { return }
        model.selection = s
        let book = model.location.book, chapter = model.location.chapter
        let found = model.reference.variants.passage(book: book, chapter: chapter, start: s.start, end: s.end)
        let notes = TextualVariantsPanel.nasbNotes(model, start: s.start, end: s.end)
        await renderHosted("variants", List {
            VerseStudyStrip(jump: { _ in })
            Section("Textual variants") {
                TextualVariantsPanel(book: book, chapter: chapter, start: s.start, end: s.end, found: found, nasbNotes: notes)
            }
        }, model: model, size: CGSize(width: 400, height: 2400), into: dir)
        #endif
    }
}
#endif
