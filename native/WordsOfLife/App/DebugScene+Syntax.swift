import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// Debug steps for the clause outline and a word's syntax (Syntax.swift, SyntaxViews.swift):
///   verses=A-B       select verses A to B
///   outline          open the selected verses' clause outline (the selection bar's popover); with
///                    WOL_SNAPSHOT, drawn into clause-outline.png (and, for Hebrew, ETCBC's clause
///                    atoms into clause-atoms.png), its lines and referents into syntax.txt
///   study-word=V.P   open the word study of the word at verse V, position P (STEPBible's), as a
///                    tap on it does; `wordstudy` then draws it with its clause
extension DebugScene {
    static var drawsOutline = false

    static func syntaxStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case let v where v.hasPrefix("verses="):
            let range = v.dropFirst(7).split(separator: "-").compactMap { Int($0) }
            guard let start = range.first else { return true }
            model.selection = .init(start: start, end: range.last ?? start)
            model.revealToken += 1
        case "outline":
            drawsOutline = true
            model.outliningClauses = true
        case let w where w.hasPrefix("study-word="):
            let parts = w.dropFirst(11).split(separator: ".").compactMap { Int($0) }
            guard parts.count == 2 else { return true }
            let words = model.reference.verseWords(book: model.location.book, chapter: model.location.chapter, start: max(1, parts[0]),
                                                   end: max(1, parts[0])).flatMap(\.words)
            if let word = words.first(where: { $0.verse == parts[0] && $0.position == parts[1] }) { model.study(word) }
        default: return false
        }
        return true
    }

    /// The outline's lines and referents as text, and its render (macOS), before the app quits.
    static func syntaxHosted(_ model: AppModel, into dir: URL) async {
        guard drawsOutline, let s = model.selection else { return }
        let place = OutlinePlace(book: model.location.book, chapter: model.location.chapter, start: s.start, end: min(s.end, s.start + 29))
        let outline = model.syntax.outline(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
        let lines = SyntaxData.english(outline.lines, bsb: model.openLibrary.bsbInterlinear(book: place.book, chapter: place.chapter,
                                                                                                start: place.start, end: place.end))
        var text = ["\(place.label): \(lines.count) lines, \(outline.referents.count) referents, \(outline.atoms.count) BHSA clause atoms"]
        for line in lines {
            text.append(String(repeating: "  ", count: line.depth) + "\(line.verse) [\(line.place)\(line.resumes ? ", continued" : "")] \(line.text)")
            if !line.english.isEmpty { text.append(String(repeating: "  ", count: line.depth) + "    \(line.english)") }
        }
        for r in outline.referents {
            text.append("\(r.unit.verse) \(r.unit.text)\(r.implied ? " (implied subject)" : "") → " + r.targets.map { "\($0.word) \($0.label)" }.joined(separator: "; "))
        }
        for a in outline.atoms {
            text.append(String(repeating: "  ", count: a.tab) + "\(a.verse) [\(a.type), \(a.kind)\(a.relation.isEmpty ? "" : ", " + a.relation)] \(a.text)")
        }
        try? text.joined(separator: "\n").write(to: dir.appending(path: "syntax.txt"), atomically: true, encoding: .utf8)
        #if os(macOS)
        await renderHosted("clause-outline", VStack(alignment: .leading, spacing: 10) {
            Text("Clauses of \(place.label)").font(.headline)
            ClauseOutlineView(place: place)
            Spacer(minLength: 0)
        }.padding(16), model: model, size: CGSize(width: 640, height: 1500), into: dir)
        if outline.hebrew {
            await renderHosted("clause-atoms", VStack(alignment: .leading, spacing: 10) {
                Text("Clauses of \(place.label)").font(.headline)
                ClauseOutlineView(place: place, showsETCBC: true)
                Spacer(minLength: 0)
            }.padding(16), model: model, size: CGSize(width: 640, height: 900), into: dir)
        }
        #endif
    }
}
#endif
