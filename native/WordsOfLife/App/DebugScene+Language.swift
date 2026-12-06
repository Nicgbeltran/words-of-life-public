import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// Debug steps for the language tools (BDB, LSJ and the grammars; docs/native-plan.md decision 70),
/// kept apart from DebugScene.swift:
///   lexicon            draw the open word study's (word=…) BDB or LSJ sections into lexicon.png (Mac)
///   scroll-lexicon     the word study opens scrolled to them (for a simulator screenshot)
///   grammar=KEY        the word study's grammar chip KEY (stem_qal, tense_aorist…) opens its article as it
///                      appears; on the Mac the article is also drawn into grammar.png
///   language=SRC:KEY   draw an entry or article (bdb:BDB1300, uhg:verb_perfect) whole into language.png (Mac)
///   grammar-contents=SRC  draw a grammar's contents into grammar-contents.png (Mac)
///   language-summary   write what the word study's lexicon and grammar find into language.txt
extension DebugScene {
    /// The grammar chip to open when it appears (`grammar=`).
    static var openGrammar: String?
    /// Where the word study opens scrolled to (`scroll-lexicon`).
    static var scrollWordStudy: String?
    static var drawsLexicon = false
    static var drawsGrammar: String?
    static var drawsLanguage: (source: String, key: String)?
    static var drawsGrammarContents: String?

    static func languageStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case "lexicon": drawsLexicon = true
        case "scroll-lexicon": scrollWordStudy = "lexicon"
        case let g where g.hasPrefix("grammar="):
            // The Mac draws the article off-screen; a popover there would show on screen.
            #if os(macOS)
            drawsGrammar = String(g.dropFirst(8))
            #else
            openGrammar = String(g.dropFirst(8))
            #endif
        case let l where l.hasPrefix("language="):
            let parts = l.dropFirst(9).split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 { drawsLanguage = (parts[0], parts[1]) }
        case let c where c.hasPrefix("grammar-contents="): drawsGrammarContents = String(c.dropFirst(17))
        case "language-summary":
            var lines: [String] = []
            if let item = model.studying, item.kind == .word {
                let study = model.reference.wordStudy(item.id, order: model.bookOrder)
                let entries = model.openLibrary.lexiconEntries(strong: item.id, lemma: study?.entry?.lemma)
                lines.append("lexicon \(item.id): " + entries.map { "\($0.source) \($0.key) \($0.title)" }.joined(separator: " | "))
                for e in entries.prefix(1) {
                    lines.append(LanguageTools.plainText(model.openLibrary.languageBlocks(e.id)).prefix(600).description)
                }
            }
            if let at = model.studyingAt {
                let words = model.reference.verseWords(book: at.book, chapter: at.chapter, start: max(1, at.verse), end: max(1, at.verse))
                    .flatMap(\.words).filter { $0.verse == at.verse }
                for w in words where w.position == at.position {
                    lines.append("grammar \(w.grammar): " + model.openLibrary.grammarArticles(w.grammar)
                        .map { "\($0.term.label)=\($0.entry?.title ?? "—")" }.joined(separator: ", "))
                }
            }
            if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
                try? lines.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appending(path: "language.txt"), atomically: true, encoding: .utf8)
            }
        default: return false
        }
        return true
    }

    static func languageHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        if drawsLexicon, let item = model.studying, item.kind == .word {
            let study = model.reference.wordStudy(item.id, order: model.bookOrder)
            let hebrew = item.id.uppercased().hasPrefix("H")
            // As cards among the word study's What the sources say (since the redesign; a list's sections before).
            await renderHosted("lexicon", NavigationStack {
                ScrollView {
                    LexiconSections(strong: study?.strong ?? item.id, lemma: study?.entry?.lemma, hebrew: hebrew, close: {}, open: { _ in },
                                    memo: LanguageMemo())
                        .padding(16)
                }
                .background(Theme.desk)
            }, model: model, size: CGSize(width: 620, height: 1400), into: dir)
        }
        if let key = drawsGrammar {
            let source = model.studying?.id.uppercased().hasPrefix("G") == true ? "ugg" : "uhg"
            if let entry = model.openLibrary.languageEntry(source: source, key: key) {
                await renderHosted("grammar", GrammarStack(entry: entry, close: {}), model: model, size: CGSize(width: 520, height: 900), into: dir)
            }
        }
        if let (source, key) = drawsLanguage, let entry = model.openLibrary.languageEntry(source: source, key: key) {
            await renderHosted("language", NavigationStack {
                ScrollView { LanguageEntryPage(id: entry.id, anchor: nil, close: {}).padding(18) }
            }, model: model, size: CGSize(width: 680, height: 2200), into: dir)
        }
        if let source = drawsGrammarContents {
            await renderHosted("grammar-contents", NavigationStack { ScrollView { GrammarContentsPage(source: source).padding(18) } },
                               model: model, size: CGSize(width: 520, height: 1600), into: dir)
        }
        #endif
    }
}
#endif
