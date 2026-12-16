import Foundation
import SwiftUI

/// Where a word study's word stands: the verse it was opened from and, when known, its place in
/// the verse (STEPBible's order), so the study can say how it's rendered and used there.
struct WordAt: Hashable {
    var book: String
    var chapter: Int
    var verse: Int
    var position: Int?
    /// The Bible the page showed where it was chosen (a library source's id, "ESV"); nil for NASB95.
    /// The study counts that Bible's renderings (Renderings.Bible.counted).
    var bible: String? = nil
}

/// A word study to open at a word's place in a verse, from within the study sheet.
struct WordPlace: Hashable {
    var strong: String
    var original: String
    var at: WordAt
}

/// Kept on the window's model so changing size class does not lose the study or its Back stack.
@Observable final class WordStudyPopupState: Identifiable {
    let id = UUID()
    let item: ReferenceData.Item
    let at: WordAt?
    var path = NavigationPath()
    var shown: ReferenceData.Item?
    var shownAt: WordAt?
    var sheetToken: UUID?
    var usesSheet: Bool { sheetToken != nil }
    var ownsEscape = true

    init(item: ReferenceData.Item, at: WordAt?) {
        self.item = item
        self.at = at
        shown = item
        shownAt = at
    }
}

/// A compact presentation gets a fresh identity every time it opens, even for the same study.
struct WordStudySheetPresentation: Identifiable {
    let id: UUID
    let popup: WordStudyPopupState
}

/// A word study offered on selected words, in the iPad's edit menu and the Mac's right-click menu.
struct WordMenuItem {
    var title: String
    /// A submenu (Make Room's amounts); its own action is then unused.
    var children: [WordMenuItem] = []
    var action: () -> Void = {}
}

extension AppModel {
    /// Opens a word's study, from a verse when it's known. From the popover of the verse's words,
    /// the popover closes first, so the sheet isn't asked for while a popover is still up.
    func study(_ strong: String, original: String, at chosen: WordAt? = nil) {
        guard !strong.isEmpty else { return }
        // Chosen in the chapter showing: the study keeps the Bible its page shows (it may open in a
        // tab of its own, where there's no page to ask).
        var opened = chosen
        if opened?.bible == nil, opened?.book == location.book, opened?.chapter == location.chapter { opened?.bible = shownBible?.source.id }
        let place = opened
        let item = ReferenceData.Item(kind: .word, id: strong, name: original)
        if let popup = wordStudyPopup {
            if let place { popup.path.append(WordPlace(strong: strong, original: original, at: place)) }
            else { popup.path.append(item) }
            return
        }
        studyingAt = place
        if pickingOriginal || outliningClauses {
            pickingOriginal = false
            outliningClauses = false
            #if os(iOS)
            let delay = 0.45
            #else
            let delay = 0.15
            #endif
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.studyingAt = place
                self?.studying = item
            }
        } else {
            studying = item
        }
    }

    /// A word link in a word-study reference tab follows that tab's Back stack (decision 119, choice 3).
    /// Other tab roots, including a word page followed from a Library page, use the popup.
    func openWordLink(_ item: ReferenceData.Item, at: WordAt? = nil, from tabID: String? = nil) {
        TimingLog.action("word study.open")
        if let tabID, case .reference(let root)? = TabPage(id: tabID), root.kind == .word {
            if let at {
                let place = WordPlace(strong: item.id, original: item.name, at: at)
                pagePaths[tabID, default: NavigationPath()].append(place)
                pageStacks[tabID, default: []].append(AnyHashable(place))
            } else {
                pagePaths[tabID, default: NavigationPath()].append(item)
                pageStacks[tabID, default: []].append(AnyHashable(item))
            }
        } else if let at {
            study(item.id, original: item.name, at: at)
        } else {
            studyingAt = nil
            studying = item
        }
    }

    var wordStudySheetPresentation: WordStudySheetPresentation? {
        guard let popup = wordStudyPopup, let token = popup.sheetToken else { return nil }
        return WordStudySheetPresentation(id: token, popup: popup)
    }

    func setWordStudyCompact(_ compact: Bool) {
        guard let popup = wordStudyPopup else { return }
        if compact {
            if popup.sheetToken == nil { popup.sheetToken = UUID() }
        } else {
            popup.sheetToken = nil
        }
    }

    /// Only the sheet that actually disappeared can dismiss its study. An old compact sheet may
    /// finish closing after another opens, including another sheet of this same study on resize.
    func dismissWordStudySheet(_ token: UUID) {
        guard wordStudyPopup?.sheetToken == token else { return }
        closeWordStudyPopup()
    }

    /// The popup is temporary: neither opening it nor closing it changes saved tabs.
    func closeWordStudyPopup() {
        // Navigation calls this even from a retained study tab. With no popup, its verse context
        // belongs to that tab and must stay as it was.
        guard wordStudyPopup != nil else { return }
        wordStudyPopup = nil
        studyingAt = nil
    }

    /// The one explicit way a popup becomes a reference tab; promote the page being read, including
    /// a linked word's own verse and Bible. The compact sheet has no onDismiss that clears this.
    func openWordStudyInNewTab() {
        guard let popup = wordStudyPopup, let item = popup.shown else { return }
        studyingAt = popup.shownAt
        studiedLast = item
        wordStudyPopup = nil
        let page = TabPage.reference(item)
        // Reusing its tab must display this page, not a word followed there on an earlier visit.
        pagePaths[page.id] = NavigationPath()
        pageStacks[page.id] = []
        openPage(page)
    }

    /// Opens the study of a word of the chapter showing.
    func study(_ word: ReferenceData.Word) {
        study(word.strong, original: word.original,
              at: WordAt(book: location.book, chapter: location.chapter, verse: word.verse, position: word.position))
    }

    /// The Greek or Hebrew behind selected words: their verses' words, and the ones whose English
    /// renderings share a word with the exact words selected (WordMatch), which are possibilities,
    /// never certain. Nil away from the Bible or without the word data.
    struct OriginalChoices {
        var label: String
        var hebrew: Bool
        var verses: [(verse: Int, words: [ReferenceData.Word])]
        /// The exact words selected (not whole verses).
        var selected: String?
        var found: WordMatch.Found?
        /// The words that may render them, one for each Strong's number.
        var matches: [ReferenceData.Word]
        var language: String { hebrew ? "Hebrew" : "Greek" }
    }

    func originalChoices(for chosen: Selection? = nil) -> OriginalChoices? {
        guard surface == nil, reference.hasWords, let chapter, let s = chosen ?? selection else { return nil }
        let book = location.book, number = location.chapter
        let verses = reference.verseWords(book: book, chapter: number, start: s.start, end: s.end)
        guard !verses.isEmpty else { return nil }
        var selected: String?
        if s.startOffset != nil || s.endOffset != nil,
           let anchor = try? StudyActions.anchor(in: chapter, start: s.start, end: s.end, startOffset: s.startOffset, endOffset: s.endOffset),
           !anchor.quote.isEmpty {
            selected = anchor.quote
        }
        var found: WordMatch.Found?
        var matches: [ReferenceData.Word] = []
        if let selected {
            let bsb = WordMatch.bsbIndex(openLibrary.bsbInterlinear(book: book, chapter: number, start: s.start, end: min(s.end, s.start + 2)))
            let result = WordMatch.match(selected: selected, words: verses.flatMap(\.words), bsb: bsb)
            let byID = Dictionary(verses.flatMap(\.words).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var seen = Set<Substring>()
            matches = result.matches.compactMap { byID[$0.id] }.filter { seen.insert($0.strong.prefix(5)).inserted }
            found = result
        }
        let label = (book == "Psalms" ? "Psalm" : book) + " \(number):\(s.start)" + (s.end != s.start ? "–\(s.end)" : "")
        return OriginalChoices(label: label, hebrew: verses.first?.words.first?.hebrew ?? false, verses: verses,
                               selected: selected, found: found, matches: matches)
    }

    /// What the edit menu (iPad) and the right-click menu (Mac) offer on selected words: the word
    /// study of each original word that may render them, else the verse's words to choose from.
    func wordMenu(for chosen: Selection) -> [WordMenuItem] {
        guard let choices = originalChoices(for: chosen) else { return [] }
        if !choices.matches.isEmpty {
            return choices.matches.prefix(3).map { w in
                WordMenuItem(title: "\(choices.language): \(w.original)") { [weak self] in self?.study(w) }
            }
        }
        return [WordMenuItem(title: "\(choices.language) Words…") { [weak self] in self?.pickingOriginal = true }]
    }

    /// Cross references of the selected verses, in the commentary tab's band (Notes › Cross refs on
    /// the iPhone; ColumnCrossRefs.swift), before the Greek and Hebrew in the words' menus (decision 105).
    func crossReferenceMenu(for chosen: Selection) -> [WordMenuItem] {
        guard surface == nil, chapter != nil, !showsOtherBible, chosen.start >= 1, reference.hasCrossrefs else { return [] }
        return [WordMenuItem(title: "Cross References") { [weak self] in
            guard let self else { return }
            self.selection = chosen
            self.showCrossReferences()
        }]
    }

    /// The clause outline of the selected verses, after the word study items in the same menus.
    func clauseMenu(for chosen: Selection) -> [WordMenuItem] {
        guard surface == nil, syntax.isAvailable, originalChoices(for: chosen) != nil else { return [] }
        return [WordMenuItem(title: "Clause Outline") { [weak self] in
            self?.selection = chosen
            self?.outliningClauses = true
        }]
    }
}

/// The word card's contents (WordCard.swift): one word of the Bible on the page (NASB95, or another
/// Bible read at NASB95's verse numbers) and the Greek or Hebrew behind it.
struct WordCardInfo {
    var spot: ChapterLayout.WordSpot
    var label: String
    var hebrew: Bool
    /// The original word behind the tapped one, with how it was linked; several only from a guess.
    var linked: [(word: ReferenceData.Word, method: NasbWords.Method)]
    /// The verse's original words, in their order.
    var verseWords: [ReferenceData.Word]
    /// The links file holds this verse (so "nothing linked" means the word has no original here).
    var aligned: Bool
    /// The Greek or Hebrew sentence the word is in (OriginalSentence.swift; decision 108), and its
    /// place ("1 Peter 1:14–16"); nil without the word data's chapter.
    var sentence: OriginalSentence? = nil
    var sentenceLabel = ""
    /// NASB95's page (not another Bible's): the card names words by NASB95's links and says who is speaking.
    var nasbPage = true
    /// "Jesus speaking", by NASB95's quotation marks (WordCardFacts), shown after the verse; nil off NASB95's page.
    var speaker: String? = nil
    var language: String { hebrew ? "Hebrew" : "Greek" }

    /// What the card says when no original word is linked to the tapped one, and where to go (W1-13):
    /// the sentence's own words, or, without the sentence, the verse's words from More.
    static func unlinkedLine(_ word: String, language: String, aligned: Bool, sentence: Bool) -> String {
        let why = aligned ? "No \(language) word is linked to “\(word)” here: it may be one the English needs that the \(language) doesn’t spell out."
                          : "No \(language) word is linked to “\(word)” here."
        return why + (sentence ? " Tap its \(language) word in the sentence below."
                               : " Select the verse for More › \(language) words….")
    }
}

/// What the card can ask of the text view that opened it.
struct WordCardControls {
    /// The word before (-1) or after (+1).
    var move: (Int) -> Void
    var close: () -> Void
    /// A verse's English word (its place among NasbWords.words): the card goes to it, lighting it
    /// (a word of the Greek sentence tapped).
    var jump: (_ verse: Int, _ word: Int) -> Void = { _, _ in }
    /// The same word shown again where it goes now: the column beside the text, once it's open.
    var again: () -> Void = {}
}

/// Where a tapped word shows (ChapterText's `wordCard`): its card over the text, or, with the
/// column beside the text showing, at the column's top (`AppModel.wordBeside`, decision 108).
enum WordCardShow {
    case card(AnyView)
    case beside
}

/// The word at the top of the column beside the text, and what its arrows and close ask of the text view.
struct WordBeside {
    var info: WordCardInfo
    var controls: WordCardControls
}

extension AppModel {
    /// The card for a word of the chapter showing; nil away from the Bible or without word data.
    /// Another Bible on the page (the NIV, the ESV…) has no word links, so its word gets WordMatch's
    /// guess, as NASB95 does without nasb_align (the author, 2026-10-19: "when I click a word, show the Greek").
    func wordCard(_ spot: ChapterLayout.WordSpot) -> WordCardInfo? {
        TimingLog.action("word card.open")
        guard reference.hasWords, let chapter, let verse = chapter.verses.first(where: { $0.number == spot.verse }) else { return nil }
        let book = location.book, number = location.chapter
        let words = reference.verseWords(book: book, chapter: number, start: spot.verse, end: spot.verse)
            .first { $0.verse == spot.verse }?.words ?? []
        guard !words.isEmpty else { return nil }
        let other = shownBible
        let label = (book == "Psalms" ? "Psalm" : book) + " \(number):\(spot.verse)" + (other.map { " · \($0.source.short)" } ?? "")
        var linked: [(ReferenceData.Word, NasbWords.Method)] = []
        // NASB95's links, or the ESV's or the NIV's (renderings.sqlite3) on that Bible's page: the
        // same links the word study's renderings count.
        let links = other.map { o in
            Renderings.Bible(rawValue: o.source.id).flatMap { bible in
                o.verses[spot.verse].flatMap { reference.bibleLinks(bible, book: book, chapter: number, verse: spot.verse, text: $0) }
            }
        } ?? reference.nasbLinks(book: book, chapter: number, verse: spot.verse, text: verse.text)
        if let links {
            if let link = links[spot.word], let word = link.word(in: words) {
                linked = [(word, link.method)]
            }
        } else {
            // No links for this text: WordMatch's guess, each only possible (WordMatch.swift).
            let bsb = WordMatch.bsbIndex(openLibrary.bsbInterlinear(book: book, chapter: number, start: spot.verse, end: spot.verse))
            let found = WordMatch.match(selected: spot.text, words: words, bsb: bsb)
            var seen = Set<Substring>()
            let byID = Dictionary(words.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            linked = found.matches.compactMap { byID[$0.id] }.filter { seen.insert($0.strong.prefix(5)).inserted }.prefix(3)
                .map { ($0, .between) }
        }
        let sentence = originalSentence(spot, chapter: chapter, around: linked.first?.0, links: links, verseWords: words,
                                        // Its English is NASB95's word by word: none under another Bible's page.
                                        english: other == nil)
        let speaker = other == nil ? linked.first.flatMap { wordFacts(book: book, chapter: number, word: $0.0, nasbPage: true).speaker } : nil
        return WordCardInfo(spot: spot, label: label, hebrew: words.first?.hebrew ?? false, linked: linked,
                            verseWords: words, aligned: links != nil, sentence: sentence,
                            sentenceLabel: sentence?.label(book: book, chapter: number) ?? "", nasbPage: other == nil, speaker: speaker)
    }

    /// What the card says of an original word beyond its entry (lane content-wordcard): who does it,
    /// the Septuagint's word, what kind of "if", who is speaking. Kept, as a card's body asks often.
    func wordFacts(book: String, chapter: Int, word: ReferenceData.Word, nasbPage: Bool) -> WordCardFacts {
        let key = "\(book)|\(chapter)|\(word.id)|\(word.original)|\(nasbPage)"
        if let kept = wordFactsKept[key] { return kept }
        let raw = syntax.cardFacts(book: book, chapter: chapter, verse: word.verse, position: word.position, original: word.original)
        let facts = raw.isEmpty ? WordCardFacts() : WordCardFacts.make(raw, verse: word.verse, position: word.position, nasbPage: nasbPage) {
            [self] in englishName($0, nasbPage: nasbPage)
        }
        if wordFactsKept.count > 300 { wordFactsKept.removeAll() }
        wordFactsKept[key] = facts
        return facts
    }

    /// A role's word in English: on NASB95's page the first run of NASB95's words linked to it, small
    /// words off; else (or with none) STEPBible's gloss for it.
    func englishName(_ t: SyntaxData.Target, nasbPage: Bool) -> String? {
        guard let position = t.position else { return nil }
        if nasbPage, let text = library.verseText(t.book, t.chapter, t.verse),
           let links = reference.nasbLinks(book: t.book, chapter: t.chapter, verse: t.verse, text: text) {
            let ranges = NasbWords.words(in: text), ns = text as NSString
            let run = WordCardFacts.firstRun(links.filter { $0.value.position == position }.map(\.key))
            if let name = WordCardFacts.trimmed(run.filter { $0 < ranges.count }.map { ns.substring(with: ranges[$0]) }) { return name }
        }
        let gloss = reference.verseWords(book: t.book, chapter: t.chapter, start: t.verse, end: t.verse)
            .first { $0.verse == t.verse }?.words.first { $0.position == position }?.gloss
        return gloss.flatMap { WordCardFacts.trimmed($0.split(whereSeparator: { $0 == " " || $0 == "/" }).map(String.init)) }
    }

    /// The sentence a tapped word is in: the sentence of the original word linked to it, else of
    /// the nearest word in its verse that has one (a word the translators supplied, an article),
    /// else of the verse's first word.
    func originalSentence(_ spot: ChapterLayout.WordSpot, chapter: Library.Chapter, around word: ReferenceData.Word?,
                          links: [Int: NasbWords.Link]?, verseWords: [ReferenceData.Word], english: Bool = true) -> OriginalSentence? {
        guard let originals = chapterOriginals(chapter) else { return nil }
        var anchor = word
        if anchor == nil, let links {
            let byPosition = Dictionary(verseWords.map { ($0.position, $0) }, uniquingKeysWith: { a, _ in a })
            anchor = (1...60).lazy.flatMap { [spot.word - $0, spot.word + $0] }
                .compactMap { links[$0].flatMap { byPosition[$0.position] } }.first
        }
        guard let id = (anchor ?? verseWords.first)?.id else { return nil }
        let punctuation = originals.hebrew ? nil : syntax.punctuation(book: chapter.book, chapter: chapter.chapter)
        return OriginalSentences.sentence(containing: id, words: originals.words, punctuation: punctuation, alignment: english ? originals.alignment : nil)
    }
}
