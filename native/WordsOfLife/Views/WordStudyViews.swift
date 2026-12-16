import SwiftUI

// MARK: - Getting to a word's study from selected words

/// In the selection bar: the selected words' Greek or Hebrew, a tap away on every device. The word
/// study itself when one original word may render them, else the verse's words to choose from
/// (OriginalWordsPicker). On the iPad it used to take the notes column (which the drawing box
/// takes during a sermon) and a scroll past the chapter's notes to reach it.
struct OriginalWordButton: View {
    @Environment(AppModel.self) private var model
    let choices: AppModel.OriginalChoices

    var body: some View {
        if choices.matches.count == 1, let w = choices.matches.first {
            Button { model.study(w) } label: {
                Label { Text("\(choices.language): \(w.original)") } icon: { Image(systemName: "character.book.closed") }
            }
            .help("Word study of \(w.original) (\(w.translit), “\(w.gloss)”), which may render “\(choices.selected ?? "")”")
            .accessibilityLabel("Word study of \(w.original), \(w.translit)")
            .accessibilityIdentifier("selection-original")
        } else {
            Button { model.pickingOriginal = true } label: { Label(choices.language, systemImage: "character.book.closed") }
                .help("The \(choices.language) words of \(choices.label), each opening its word study")
                .accessibilityLabel("The \(choices.language) words of \(choices.label)")
                .accessibilityIdentifier("selection-original")
        }
    }
}

/// The selected verses' Greek or Hebrew to choose a word from: the ones that may render the
/// selected words first (WordMatchBox), then every word, each opening its study.
struct OriginalWordsPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // As tall as the words need (a popover's ideal size), scrolling only past the screen.
        ViewThatFits(in: .vertical) {
            words
            ScrollView { words }
        }
        .frame(minWidth: 340, idealWidth: 480, maxWidth: 600)
    }

    private var words: some View {
        Group {
            if let choices = model.originalChoices() {
                let matched = Set(choices.found?.matches.map(\.id) ?? [])
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        KindIcon(kind: .original)
                        Text("The \(choices.language) of \(choices.label)").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                    }
                    if let selected = choices.selected, let found = choices.found {
                        WordMatchBox(selected: selected, found: found, verses: choices.verses)
                    }
                    ForEach(choices.verses, id: \.verse) { v in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(v.verse == 0 ? "Title" : "Verse \(v.verse)").font(Theme.small).foregroundStyle(Theme.muted)
                            FlowLayout {
                                ForEach(v.words) { w in
                                    Button { model.study(w) } label: { WordChip(word: w, matched: matched.contains(w.id)) }
                                        .buttonStyle(.plain)
                                        .environment(\.layoutDirection, .leftToRight)
                                }
                            }
                            .environment(\.layoutDirection, choices.hebrew ? .rightToLeft : .leftToRight)
                        }
                    }
                    Text("Each word opens its study: what it means, how it’s translated and where else it’s used.")
                        .font(Theme.small).foregroundStyle(Theme.muted)
                    if model.syntax.isAvailable {
                        // The same verses as clauses, in this popover's place (it closes first).
                        Button {
                            model.pickingOriginal = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.outliningClauses = true }
                        } label: { Label("Clause outline of \(choices.label)", systemImage: "text.alignleft") }
                        .buttonStyle(.pill(.original, compact: true))
                        .accessibilityIdentifier("picker-clauses")
                    }
                    Text(ReferenceData.wordAttribution).font(.caption2).foregroundStyle(Theme.faint)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Select words of a verse to see its Greek or Hebrew.").foregroundStyle(Theme.muted).padding(16)
            }
        }
    }
}

// MARK: - The word study's data

/// Where a word study's word stands in what's being read, for saying how it's rendered and used there.
struct WordHere {
    /// "John 2:2", or the selected verses.
    var label: String
    var at: WordAt
    /// Its times in the verse it was chosen from (or the selected verses).
    var occurrences: [ReferenceData.Word]
    /// The time it was chosen at.
    var word: ReferenceData.Word
    /// The BSB's English for it there, if the BSB has it.
    var english: String?

    /// The verse, as the concordance's rows name it.
    var place: ReferenceData.Place { ReferenceData.Place(book: at.book, chapter: at.chapter, verse: word.verse) }
}

/// Vincent's or Robertson's note on the word where it was chosen, with its work.
struct WordCommentary: Identifiable {
    var note: WordConcordance.SourceNote
    var source: OpenLibrary.Source
    var id: String { note.id }
}

/// A word study's data, worked out once per word and Bible: the study itself, its use by book and
/// form, every use's form, that Bible's renderings (thousands of rows for a common word) and how many
/// meanings the UBS dictionary gives it; and the word-study commentaries on it where it was chosen.
final class WordStudyMemo {
    struct Data {
        var usage: ReferenceData.Usage
        /// The Bible whose renderings these are; nil when none of them has the word.
        var bible: Renderings.Bible?
        var renderings: Renderings.Breakdown?
        var meanings: Int
        /// Each verse's forms of the word (place id → spellings), for the concordance.
        var forms: [String: [String]] = [:]
        /// Each verse's renderings in that Bible (place id → renderings), for the concordance.
        var rendered: [String: [String]] = [:]
        /// Its forms by grammar, the most used first.
        var formRows: [WordConcordance.Form] = []
        /// The Greek lexicons beside the brief entry (the Middle Liddell, Dodson).
        var lexicons: [(source: OpenLibrary.Source, headword: String, text: String)] = []
        /// Dictionary articles on the word (Vine's, the Translation Words, UBS handbooks).
        var articles: [OpenLibrary.ArticleRow] = []
    }
    private var cache: [String: Data] = [:]
    private var studies: [String: ReferenceData.WordStudy] = [:]
    private var commentaries: [String: [WordCommentary]] = [:]

    private var linked: [String: [Int]] = [:]

    /// The NASB95 words (by place in the verse) linked to the word where it stands, once per place.
    @MainActor func nasbLinked(_ here: WordHere, verse: String, model: AppModel) -> [Int] {
        let key = "\(here.at.book)|\(here.at.chapter)|\(here.word.verse)|\(here.word.position)|\(verse.count)"
        if let found = linked[key] { return found }
        // Not kept while the links file isn't here yet (it may reach the iPad later) or is for another text.
        guard let links = model.reference.nasbLinks(book: here.at.book, chapter: here.at.chapter, verse: max(1, here.word.verse), text: verse) else { return [] }
        let found = links.filter { $0.value.position == here.word.position }.keys.sorted()
        linked[key] = found
        return found
    }

    @MainActor func study(_ id: String, model: AppModel) -> ReferenceData.WordStudy? {
        if let found = studies[id] { return found }
        let found = model.reference.wordStudy(id, order: model.bookOrder)
        if let found { studies[id] = found }
        return found
    }

    private var breakdowns: [String: Renderings.Breakdown] = [:]
    private var counted: [String: [Renderings.Bible]] = [:]

    private var sideUses: [String: [Renderings.Use]] = [:]
    private var sidePlaces: [String: [String: [Int]]] = [:]

    /// The word's uses in each verse (place id → STEPBible places, in order), for Side by side.
    @MainActor func originalPlaces(_ strong: String, model: AppModel) -> [String: [Int]] {
        if let found = sidePlaces[strong] { return found }
        let found = model.reference.originalPlaces(strong)
        sidePlaces[strong] = found
        return found
    }

    /// One Bible's uses of the word with their English, for Side by side (the BSB's matched to the
    /// verses' places).
    @MainActor func sideBySideUses(_ strong: String, bible: Renderings.Bible, model: AppModel) -> [Renderings.Use] {
        let key = "\(strong)|\(bible.rawValue)"
        if let found = sideUses[key] { return found }
        let places = originalPlaces(strong, model: model)
        let found = bible == .bsb
            ? Renderings.bsbUses(model.openLibrary.bsbUseRows(strong), places: places)
            : Renderings.tokenUses(model.reference.renderingUses(strong, bible: bible), places: places)
        sideUses[key] = found
        return found
    }

    /// The Bibles that render the word, in the menu's order (NASB95, the ESV, the NIV, the BSB).
    /// Probes existence via `LIMIT 1` instead of decoding all four full breakdowns on open.
    @MainActor func bibles(_ strong: String, model: AppModel) -> [Renderings.Bible] {
        if let found = counted[strong] { return found }
        let found = Renderings.Bible.allCases.filter { bible in
            if breakdowns["\(strong)|\(bible.rawValue)"] != nil { return true }
            return bible == .bsb ? model.openLibrary.hasBSBRenderings(strong)
                : model.reference.hasRenderings(strong, bible: bible)
        }
        counted[strong] = found
        return found
    }

    @MainActor private func breakdown(_ strong: String, bible: Renderings.Bible, model: AppModel) -> Renderings.Breakdown? {
        let key = "\(strong)|\(bible.rawValue)"
        if let found = breakdowns[key] { return found }
        let found = bible == .bsb ? model.openLibrary.bsbRenderingBreakdown(strong, order: model.bookOrder)
            : model.reference.renderingBreakdown(strong, bible: bible, order: model.bookOrder)
        if let found { breakdowns[key] = found }
        return found
    }

    /// The study's data with a Bible's renderings: `chosen` when it renders the word, else the one the
    /// study was opened on (`opened`, Renderings.Bible.counted).
    @MainActor func data(_ strong: String, bible chosen: Renderings.Bible?, opened: String?, model: AppModel) -> Data {
        let available = bibles(strong, model: model)
        let bible = chosen.flatMap { available.contains($0) ? $0 : nil } ?? Renderings.Bible.counted(opened, available: available)
        let key = "\(strong)|\(bible?.rawValue ?? "")"
        if let data = cache[key] { return data }
        let uses = model.reference.uses(strong)
        let renderings = bible.flatMap { breakdown(strong, bible: $0, model: model) }
        let meaningsCount = senseCache["\(strong)|"]?.map(\.senses.count)
            ?? senses(strong, at: nil, model: model)?.senses.count ?? 0
        let data = Data(usage: ReferenceData.usage(from: uses),
                        bible: bible,
                        renderings: renderings,
                        meanings: meaningsCount,
                        forms: WordConcordance.formsByPlace(uses),
                        rendered: WordConcordance.renderedByPlace(renderings),
                        formRows: WordConcordance.forms(uses),
                        lexicons: model.openLibrary.lexicons(strong: strong),
                        articles: model.openLibrary.articles(strong: strong))
        cache[key] = data
        return data
    }

    private var senseCache: [String: OpenLibrary.Senses?] = [:]
    private var partsCache: [String: WordParts?] = [:]

    /// What the word is built from (lane word-parts), read once per word.
    @MainActor func parts(_ strong: String, model: AppModel) -> WordParts? {
        if let found = partsCache[strong] { return found }
        let found = model.reference.parts(strong)
        partsCache[strong] = .some(found)
        return found
    }

    /// The UBS meanings, those listing the verse here marked (lane word-study-learner).
    @MainActor func senses(_ strong: String, at place: ReferenceData.Place?, model: AppModel) -> OpenLibrary.Senses? {
        let key = "\(strong)|\(place?.id ?? "")"
        if let found = senseCache[key] { return found }
        let found = model.openLibrary.senses(strong, at: place)
        senseCache[key] = .some(found)
        return found
    }

    private let gettingAtCache = GettingAtCache()

    /// What it's getting at where the word was chosen (WordMeaning.gettingAt, kept per word and place).
    /// What's been read for the word at this place, none until `readGettingAt` has been.
    @MainActor func gettingAtKnown(_ strong: String, at place: ReferenceData.Place?) -> GettingAtCache.Found? { gettingAtCache.known(strong, at: place) ?? nil }
    @MainActor func readGettingAt(_ strong: String, at place: ReferenceData.Place?, model: AppModel) async {
        await gettingAtCache.read(strong, at: place, library: model.openLibrary)
    }
    @MainActor func gettingAt(_ strong: String, at place: ReferenceData.Place?, model: AppModel) -> GettingAtCache.Found? {
        gettingAtCache.gettingAt(strong, at: place, library: model.openLibrary)
    }

    /// Vincent's and Robertson's paragraphs on the word in the verse it was chosen in (they write on
    /// the New Testament's Greek, a note to a word or phrase).
    @MainActor func commentaries(_ study: ReferenceData.WordStudy, here: WordHere?, model: AppModel) -> [WordCommentary] {
        guard let here, !here.word.hebrew else { return [] }
        let key = "\(study.strong)|\(here.place.id)"
        if let found = commentaries[key] { return found }
        let forms = here.occurrences.map(\.original) + [study.entry?.lemma ?? ""]
        let works = model.openLibrary.sources(kind: "commentary")
        let found = WordConcordance.wordStudyNotes(model.openLibrary, book: here.at.book, chapter: here.at.chapter,
                                                   verse: max(1, here.word.verse), forms: forms)
            .compactMap { note in works.first { $0.id == note.source }.map { WordCommentary(note: note, source: $0) } }
        commentaries[key] = found
        return found
    }
}

// MARK: - The page

/// A word study as a learning tool (lane word-study-learner; docs/lanes/word-study-learner.md), for
/// a reader who knows no Greek or Hebrew: one column to read down. The Bible's word here, large, and
/// the Greek or Hebrew under it; what it means here (the UBS meaning listing the verse) and what it's
/// getting at (Translation Words); the verse with the word's form in plain words; how the Bible
/// renders it (the ring, its menu the Bible counted; a slice tapped shows its verses under it); what
/// else it can mean; where else it's used (a few verses, Every use whole a tap away, his notes); words
/// like it; and, folded under Go deeper, the lexicons, forms, books, clause and codes. Nothing is
/// generated: every sentence is a named source's or PlainGrammar's fixed wording.
struct WordStudyPage: View {
    @Environment(AppModel.self) private var model
    let study: ReferenceData.WordStudy
    let memo: WordStudyMemo
    let here: WordHere?
    let commentaries: [WordCommentary]
    /// With no word here: the chapter's verses that have it ("In Romans 8: verses 28, 29").
    var inChapter = ""
    let close: () -> Void
    /// Opens a lexicon entry or grammar article within the study.
    let open: (OpenLibrary.Page) -> Void
    let languageMemo: LanguageMemo
    /// Go deeper open (this device's choice, ReferencePage's; it was "Grammar, codes and counts").
    @Binding var details: Bool
    /// Go deeper open on this page: as kept, or opened for a clipping without changing what's kept.
    @State private var deeper = false
    /// Moved when "what it's getting at" has been read (its cache isn't observed).
    @State private var gettingAtRead = 0
    @State private var width: CGFloat = 0
    /// The rendering whose verses Every use shows (RenderingsRing's ids); nil: every use.
    @State private var rendering: String?
    /// The Bible chosen in the ring's menu; nil: the one the study was opened on.
    @State private var chosenBible: Renderings.Bible?
    /// The Bible the study was opened on, kept as it first showed (`here` follows the place chosen
    /// last, which may be another study's); nil until then.
    @State private var openedOn: String??
    /// Side by side (lane renderings-side-by-side): open or not, and the Bibles chosen besides the
    /// study's own, this device's view settings; Only where the English differs, for this page.
    @AppStorage(SideBySide.openKey, store: AppModel.viewDefaults) private var sideOpen = false
    @AppStorage(SideBySide.biblesKey, store: AppModel.viewDefaults) private var sideBibles = ""
    @State private var onlyDiffering = false

    /// The Bible Side by side always shows: the one the study was opened from, whatever the ring's
    /// pill shows; NASB95 (or the first counted) without one.
    private var sideCounted: Renderings.Bible? {
        Renderings.Bible.counted(openedOn ?? here?.at.bible, available: memo.bibles(study.strong, model: model))
    }

    /// Side by side as it's shown, while it's open.
    private var sideShown: SideBySideShown? {
        guard sideOpen, let counted = sideCounted else { return nil }
        let bibles = Renderings.compared(counted, chosen: Renderings.comparedFromSetting(sideBibles),
                                         available: memo.bibles(study.strong, model: model))
        var uses: [Renderings.Bible: [Renderings.Use]] = [:]
        for b in bibles { uses[b] = memo.sideBySideUses(study.strong, bible: b, model: model) }
        let first = here.flatMap { h in
            Renderings.token(h.place, position: h.word.position, places: memo.originalPlaces(study.strong, model: model)).map { (place: h.place, token: $0) }
        }
        return SideBySideShown(Renderings.sideBySide(bibles, uses: uses, order: model.bookOrder, first: first),
                               onlyDiffering: onlyDiffering)
    }

    private var data: WordStudyMemo.Data {
        memo.data(study.strong, bible: chosenBible, opened: openedOn ?? here?.at.bible, model: model)
    }

    /// From this width the page has its wider margins and the ring its smaller size beside its list.
    static let twoColumns: CGFloat = 600

    private var hebrew: Bool { study.strong.hasPrefix("H") }
    private var wide: Bool { width >= Self.twoColumns }
    /// The counted Bible's English for the word where it was chosen: the BSB's from the study's
    /// WordHere, another's by the original word's place in the verse.
    private var hereEnglish: String? {
        guard let here, let bible = data.bible else { return nil }
        if bible == .bsb { return here.english }
        return model.reference.renderingEnglish(study.strong, bible: bible, book: here.at.book, chapter: here.at.chapter,
                                                verse: max(1, here.word.verse), position: here.word.position)
    }

    private var hereRendering: Renderings.Rendering? {
        hereEnglish.flatMap { data.renderings?.rendering(of: $0) }
    }

    var body: some View {
        let senses = memo.senses(study.strong, at: here?.place, model: model)
        let meaning = WordMeaning.here(senses)
        let _ = gettingAtRead
        let article = memo.gettingAtKnown(study.strong, at: here?.place)
        let sense = meaning.senses.first ?? senses?.senses.max { $0.count < $1.count }
        let parts = memo.parts(study.strong, model: model)
        let side = sideShown
        VStack(alignment: .leading, spacing: 26) {
            WordLearnerHeader(study: study, here: here, english: hereEnglish, inChapter: inChapter)
                .task(id: study.strong + "|" + (here?.place.id ?? "")) {
                    await memo.readGettingAt(study.strong, at: here?.place, model: model)
                    gettingAtRead += 1
                }
            WordMeansHereSection(study: study, meaning: meaning, meanings: data.meanings, hereLabel: here?.label, article: article,
                                 parts: parts, open: open)
            if let here {
                let verse = hereVerse
                // NASB95's words linked to this word's place (W1-88), so a verse with the English twice lights the right one.
                let linked = data.bible == nil || data.bible == .nasb95 ? verse.map { memo.nasbLinked(here, verse: $0, model: model) } ?? [] : []
                WordInThisVerseSection(here: here, verse: verse, english: hereEnglish, linked: linked, bibleName: data.bible?.rawValue ?? StudyBible.id,
                                       commentaries: commentaries,
                                       facts: model.wordFacts(book: here.at.book, chapter: here.at.chapter, word: here.word,
                                                              nasbPage: data.bible == nil || data.bible == .nasb95))
            }
            careful(parts)
            translation
            AnyView(meaningsSection(meaning))
            WordWhereElseSection(study: study, data: data, here: here,
                                 preferring: Set(meaning.senses.flatMap(\.refs).map(\.id)),
                                 everyUse: rendering == nil ? AnyView(uses) : AnyView(Text("The verses rendered so are under the renderings above.")
                                    .font(Theme.small).foregroundStyle(Theme.muted)),
                                 verse: { verse($0) }, close: close)
            WordsLikeItSection(strong: study.strong, sense: sense, open: open)
            WordGoDeeperSection(open: Binding(get: { deeper }, set: { deeper = $0; details = $0 })) {
                AnyView(VStack(alignment: .leading, spacing: 24) {
                    sources(hiding: article?.row.id)
                    WordFormsSection(forms: data.formRows, hebrew: hebrew, here: here)
                    WordBooksSection(usage: data.usage, hereBook: here?.at.book)
                    clause
                    WordCodesSection(study: study, here: here, sense: sense)
                })
            }
            Text(credits(article != nil))
                .font(.caption2).foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, wide ? 26 : 16)
        .padding(.vertical, 20)
        .frame(maxWidth: Self.readingWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.sideBySide, side)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // A host that keeps this page while its word changes (the study column's Words tab) starts
        // the new word on every use.
        .onAppear {
            if openedOn == nil { openedOn = .some(here?.at.bible) }
            // A clipping from a lexicon (and the debug scroll) opens Go deeper, where the lexicons are,
            // without changing the open state kept for this device.
            var opensDeeper = model.studying?.clippingSource != nil
            #if DEBUG
            opensDeeper = opensDeeper || DebugScene.scrollWordStudy != nil
            #endif
            deeper = opensDeeper || details
        }
        .onChange(of: study.strong) {
            rendering = nil
            chosenBible = nil
            openedOn = .some(here?.at.bible)
        }
        .onChange(of: chosenBible) { rendering = nil }
    }

    /// The page's width at most: one column to read down.
    static let readingWidth: CGFloat = 800

    /// The verse here in the Bible counted.
    private var hereVerse: String? {
        here.flatMap { verse(ReferenceData.Place(book: $0.at.book, chapter: $0.at.chapter, verse: max(1, $0.word.verse))) }
    }

    /// A verse in the Bible counted (NASB95's from the reader's text; another's from the library), so
    /// its words match the renderings lit in it.
    private func verse(_ p: ReferenceData.Place) -> String? {
        let number = max(1, p.verse)
        switch data.bible {
        case .esv?, .niv?, .bsb?: return model.openLibrary.bibleVerse(data.bible!.rawValue, book: p.book, chapter: p.chapter, verse: number)
        default: return model.library.verseText(p.book, p.chapter, number)
        }
    }

    /// The Careful lines that apply above the renderings: the aorist; the word's parts, when a note
    /// argues from them or Built from shows parts not checked as fitting (lane word-parts).
    @ViewBuilder private func careful(_ parts: WordParts?) -> some View {
        if let here, PlainGrammar.explain(here.word.grammar, hebrew: here.word.hebrew)?.careful == .aorist {
            WordCarefulLine(.aorist)
        }
        let arguing = commentaries.first(where: { WordMeaning.arguesFromParts($0.note.text) })
        if arguing != nil || parts?.cautions == true {
            WordCarefulLine(.parts, who: arguing?.source.short ?? "")
        }
    }

    /// The renderings: one line to take away, the ring under its Bible menu, the word here in the
    /// other Bibles counted, and the verses of a slice tapped, under the ring.
    @ViewBuilder private var translation: some View {
        if let breakdown = data.renderings, let bible = data.bible {
            VStack(alignment: .leading, spacing: 10) {
                if let line = takeaway(breakdown, bible: bible) {
                    Text(line).font(.callout).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("wordStudy.takeaway")
                }
                ring
                let others = otherBibles(bible)
                // The other Bibles here, the way into Side by side (lane renderings-side-by-side).
                Button { sideOpen.toggle() } label: {
                    FlowLayout(spacing: 8) {
                        ForEach(others, id: \.bible) { o in
                            (Text("\(o.bible) here: ") + Text(o.english).fontWeight(.semibold))
                                .font(Theme.small).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.rule, lineWidth: 0.75))
                        }
                        Label(sideOpen ? "Hide side by side" : "Side by side", systemImage: sideOpen ? "chevron.up" : "rectangle.split.3x1")
                            .font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.original.color)
                            .padding(.vertical, 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wordStudy.otherBibles")
                .accessibilityLabel(sideOpen ? "Hide side by side" : "Side by side")
                .accessibilityValue(others.map { "\($0.bible) here: \($0.english)" }.joined(separator: ", "))
                if sideOpen, let counted = sideCounted {
                    sideBySide(counted)
                }
                if breakdown.renderings.filter({ !$0.unrendered }).count > 1 || !others.isEmpty {
                    Text("Different English words show the range of one word.").font(Theme.small).foregroundStyle(Theme.muted)
                }
                if rendering != nil { uses }
            }
        }
    }

    /// Side by side, open: the Bibles chosen, how each renders the word, and the switch narrowing the
    /// verses below to where their English differs (the rows show the words, WordWhereElseSection
    /// and Every use).
    @ViewBuilder private func sideBySide(_ counted: Renderings.Bible) -> some View {
        let available = memo.bibles(study.strong, model: model)
        let bibles = Renderings.compared(counted, chosen: Renderings.comparedFromSetting(sideBibles), available: available)
        VStack(alignment: .leading, spacing: 12) {
            SideBySideChooser(available: available, counted: counted, setting: $sideBibles)
            let columns = sideColumns(bibles)
            SideBySideColumns(bibles: bibles, breakdowns: columns.breakdowns, here: columns.here)
            Toggle("Only where the English differs", isOn: $onlyDiffering)
                .font(Theme.small)
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityIdentifier("sideBySide.onlyDiffering")
            Text("The verses below show each Bible’s words for it.").font(Theme.small).foregroundStyle(Theme.muted)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.5))
        // A container's identifier would replace its chips' and columns' own: contain them first.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sideBySide")
    }

    /// Each chosen Bible's renderings, and its rendering in the verse the study was opened from.
    private func sideColumns(_ bibles: [Renderings.Bible]) -> (breakdowns: [Renderings.Bible: Renderings.Breakdown], here: [Renderings.Bible: String]) {
        var breakdowns: [Renderings.Bible: Renderings.Breakdown] = [:], hereWords: [Renderings.Bible: String] = [:]
        for b in bibles {
            guard let r = memo.data(study.strong, bible: b, opened: nil, model: model).renderings else { continue }
            breakdowns[b] = r
            guard let here else { continue }
            let english = b == .bsb ? here.english
                : model.reference.renderingEnglish(study.strong, bible: b, book: here.at.book, chapter: here.at.chapter,
                                                   verse: max(1, here.word.verse), position: here.word.position)
            if let label = english.flatMap({ r.rendering(of: $0)?.label }) { hereWords[b] = label }
        }
        return (breakdowns, hereWords)
    }

    /// "NASB95 says “lovingkindness” 169 of 246 times; also “kindness”, “kindly”, “loyalty”."
    private func takeaway(_ breakdown: Renderings.Breakdown, bible: Renderings.Bible) -> String? {
        let words = breakdown.renderings.filter { !$0.unrendered }
        guard let top = words.first else { return nil }
        let linked = words.reduce(0) { $0 + $1.count }
        if words.count == 1 { return "\(bible.rawValue) says “\(top.label)” every time: all \(top.count.formatted())." }
        let also = words.dropFirst().prefix(3).map { "“\($0.label)”" }.joined(separator: ", ")
        return "\(bible.rawValue) says “\(top.label)” \(top.count.formatted()) of \(linked.formatted()) times; also \(also)."
    }

    /// The word here in the other Bibles whose renderings are counted (not the one shown, not the BSB).
    private func otherBibles(_ shown: Renderings.Bible) -> [(bible: String, english: String)] {
        guard let here else { return [] }
        return memo.bibles(study.strong, model: model).filter { $0 != shown && $0 != .bsb }.compactMap { b in
            model.reference.renderingEnglish(study.strong, bible: b, book: here.at.book, chapter: here.at.chapter,
                                             verse: max(1, here.word.verse), position: here.word.position)
                .map { (bible: b.rawValue, english: $0) }
        }
    }

    /// What else it can mean: the UBS meanings in the word study's compact style, and the warning
    /// that one verse uses one of them; with one meaning, a line saying so.
    @ViewBuilder private func meaningsSection(_ meaning: WordMeaning.Here) -> some View {
        if data.meanings > 1 {
            VStack(alignment: .leading, spacing: 8) {
                LearnerHeading("What else it can mean", detail: "\(data.meanings) meanings")
                WordMeaningsSection(strong: study.strong, close: close, codes: false, here: here?.place, hereLabel: here?.label, compact: true)
                WordCarefulLine(.oneMeaning)
            }
        } else if data.meanings == 1 {
            VStack(alignment: .leading, spacing: 6) {
                LearnerHeading("What else it can mean")
                Text("Just one meaning in the dictionary: the one above.").font(.callout).foregroundStyle(Theme.muted)
            }
        }
    }

    private func credits(_ article: Bool) -> String {
        var parts = [ReferenceData.wordAttribution, "Meanings: the UBS dictionaries", "plain grammar after STEPBible’s wording (CC BY)"]
        if article { parts.append("What it’s getting at: Translation Words © unfoldingWord, CC BY-SA 4.0") }
        if let bible = data.bible { parts.append("Renderings: " + bible.basis) }
        return parts.joined(separator: ". ") + "."
    }

    private var uses: some View {
        WordUsesSection(study: study, data: data, here: here, hereEnglish: hereEnglish, rendering: $rendering, close: close)
    }

    @ViewBuilder private var ring: some View {
        if let breakdown = data.renderings, let bible = data.bible {
            RenderingsRing(breakdown: breakdown, here: hereRendering, chosen: $rendering, size: wide ? 66 : 96,
                           bible: bible, bibles: memo.bibles(study.strong, model: model), uses: model.reference.originalUses(study.strong),
                           choose: { chosenBible = $0 })
                .id("\(study.strong)|\(bible.rawValue)")
        }
    }

    /// What the sources say, in Go deeper: without the Translation Words article and the notes the
    /// page shows above.
    private func sources(hiding article: Int?) -> some View {
        var shown = data
        shown.articles.removeAll { $0.id == article }
        return WordSourcesSection(study: study, data: shown, here: here, commentaries: here == nil ? commentaries : [], close: close,
                                  open: open, languageMemo: languageMemo)
    }

    @ViewBuilder private var clause: some View {
        if let here { WordSyntaxCard(here: here) }
    }

}

// MARK: - The header

/// "Here" beside what applies to the word where it was chosen: a small plum label.
struct HereBadge: View {
    var text = "Here"
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(Theme.page)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(ContentKind.original.color))
            .fixedSize()
            .accessibilityLabel(text)
    }
}

// MARK: - Every use

/// Index's concordance: each verse with the word, its reference in blue, the form there in plum,
/// the BSB's English for it, and your NASB95 verse with that English underlined where the verse has
/// those words; the verse it was chosen in marked Here (and kept at the top when it's further down
/// than the rows shown). In the Bible's order, by rendering, or the chosen verse's book first; a
/// rendering chosen in the ring shows only the verses rendered so, with its spellings.
struct WordUsesSection: View {
    @Environment(AppModel.self) private var model
    let study: ReferenceData.WordStudy
    let data: WordStudyMemo.Data
    let here: WordHere?
    /// The counted Bible's English for the word where it was chosen (WordStudyPage.hereEnglish).
    var hereEnglish: String?
    @Binding var rendering: String?
    let close: () -> Void
    /// Every use's order (this device's view setting).
    @AppStorage("wordUseOrder") private var orderName = WordConcordance.Order.book.rawValue
    @State private var shown = 25
    /// Search every use… open on this word (OriginalSearchViews.swift), and a passage chosen there.
    @State private var searching: OriginalSearch.Opening?
    @State private var openAfterSearch: PassageRef?

    private var hebrew: Bool { study.strong.hasPrefix("H") }

    /// The orders this word has: by rendering with a Bible's renderings, its book first with a verse here.
    private var orders: [WordConcordance.Order] {
        var found: [WordConcordance.Order] = [.book]
        if data.renderings != nil { found.append(.rendering) }
        if here != nil { found.append(.here) }
        return found
    }

    private var order: WordConcordance.Order {
        let chosen = WordConcordance.Order(rawValue: orderName) ?? .book
        return orders.contains(chosen) ? chosen : .book
    }

    private func name(_ order: WordConcordance.Order) -> String {
        switch order {
        case .book: "Book order"
        case .rendering: "By rendering"
        case .here: "\(here?.at.book ?? "This book") first"
        }
    }

    /// The renderings `rendering` stands for: one, the ones folded into "other", or the times it's
    /// no word of its own.
    private func chosenRenderings(_ breakdown: Renderings.Breakdown) -> [Renderings.Rendering] {
        guard let rendering else { return [] }
        switch rendering {
        case RenderingsRing.otherID: return Renderings.slices(breakdown, here: hereEnglish.flatMap { breakdown.rendering(of: $0)?.label }).other
        case RenderingsRing.untranslatedID: return breakdown.renderings.filter(\.unrendered)
        default: return breakdown.renderings.filter { $0.label == rendering }
        }
    }

    /// The verses to list: every one, or the chosen renderings', in the Bible's order.
    /// Side by side, while it's open: its words under each row, and Only where the English differs.
    @Environment(\.sideBySide) private var sideBySide

    private var places: [ReferenceData.Place] {
        let all = unfilteredPlaces
        guard let sideBySide, sideBySide.onlyDiffering else { return all }
        return all.filter { sideBySide.keeps($0) }
    }

    private var unfilteredPlaces: [ReferenceData.Place] {
        guard rendering != nil, let breakdown = data.renderings else { return study.places }
        let order = model.bookOrder
        var seen = Set<String>()
        return chosenRenderings(breakdown).flatMap(\.places).filter { seen.insert($0.id).inserted }
            .sorted { (order[$0.book] ?? 99, $0.chapter, $0.verse) < (order[$1.book] ?? 99, $1.chapter, $1.verse) }
    }

    var body: some View {
        let all = WordConcordance.ordered(places, by: order, rendered: data.rendered,
                                          renderings: data.renderings?.renderings.map(\.label) ?? [], here: here?.place)
        let rows = pinned(all)
        VStack(alignment: .leading, spacing: 10) {
            ZoneHeading("Every use", detail: detail(all.count)) {
                // The Search tab's Greek and Hebrew scope on the Mac and the iPad (lane Every tab); its
                // sheet over the study on the iPhone.
                Button { if Device.isPhone { searching = .init(query: study.strong) } else { model.originalSearch = .init(query: study.strong) } } label: {
                    // The words where the heading has room; in a narrow column (the iPhone, the Mac's
                    // two columns) the magnifying glass alone, so "Every use" keeps its line.
                    ViewThatFits(in: .horizontal) {
                        Text("Search every use…").lineLimit(1).fixedSize()
                        Image(systemName: "magnifyingglass")
                    }
                }
                .buttonStyle(.pill(.original, compact: true))
                .help("Search the Greek and Hebrew for \(study.strong): by parsing, by book")
                .accessibilityLabel("Search every use")
                .accessibilityIdentifier("wordStudy.searchEveryUse")
                if orders.count > 1 { orderMenu }
            }
            if let breakdown = data.renderings, rendering != nil { filterBar(breakdown) }
            if rows.isEmpty {
                Text("No verses.").font(Theme.small).foregroundStyle(Theme.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(rows) { p in
                        row(p)
                        if p.id != rows.last?.id { Rectangle().fill(Theme.rule).frame(height: 0.5) }
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.rule.opacity(0.8), lineWidth: 0.5))
            }
            if all.count > shown {
                Button("Show \(min(25, all.count - shown)) more of \(all.count.formatted())") { shown += 25 }
                    .buttonStyle(.pill)
            }
        }
        .onChange(of: rendering) { shown = 25 }
        // Over the study (a sheet of its own); a passage chosen there closes the study too, once the search has gone.
        .sheet(item: $searching, onDismiss: {
            guard let ref = openAfterSearch else { return }
            openAfterSearch = nil
            close()
            model.show(ref, from: .search)
        }) { OriginalSearchSheet(opening: $0, opened: { openAfterSearch = $0 }) }
    }

    private func detail(_ verses: Int) -> String {
        if rendering != nil { return "\(verses.formatted()) verse\(verses == 1 ? "" : "s")" }
        return "\(study.occurrences.formatted()) in \(study.places.count.formatted()) verse\(study.places.count == 1 ? "" : "s")"
            + (data.renderings == nil ? "" : data.bible.map { " · \($0.rawValue)" } ?? "")
    }

    /// The rows shown: the first `shown`, with the verse it was chosen in on top when it's further down.
    private func pinned(_ all: [ReferenceData.Place]) -> [ReferenceData.Place] {
        var rows = Array(all.prefix(shown))
        if let id = here?.place.id, !rows.contains(where: { $0.id == id }), let found = all.first(where: { $0.id == id }) {
            rows.insert(found, at: 0)
        }
        return rows
    }

    private var orderMenu: some View {
        Menu {
            Picker("Order", selection: $orderName) {
                ForEach(orders) { o in Text(name(o)).tag(o.rawValue) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Text(name(order))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(Theme.small)
            .foregroundStyle(Theme.muted)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize()
        .accessibilityLabel("Order of every use: \(name(order))")
    }

    /// The rendering chosen in the ring: its name and count, its spellings, the others folded into
    /// "other" to choose from, and the way back to every use.
    private func filterBar(_ breakdown: Renderings.Breakdown) -> some View {
        let chosen = chosenRenderings(breakdown)
        let one = chosen.count == 1 ? chosen.first : nil
        let hereLabel = hereEnglish.flatMap { breakdown.rendering(of: $0)?.label }
        let others = Renderings.slices(breakdown, here: hereLabel).other
        let showsOthers = rendering == RenderingsRing.otherID || others.contains { $0.label == rendering }
        let times = chosen.reduce(0) { $0 + $1.count }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title(rendering, one: one)).font(Theme.label).foregroundStyle(ContentKind.original.color)
                Text("\(times.formatted()) of \(breakdown.total.formatted()) times").font(Theme.small).foregroundStyle(Theme.muted)
                Spacer(minLength: 6)
                Button("Every use") { rendering = nil }
                    .buttonStyle(.pill(.original, compact: true))
            }
            if let one, one.spellings.count > 1 {
                FlowLayout(spacing: 5) {
                    ForEach(one.spellings.prefix(10), id: \.english) { s in
                        Text("\(s.english) \(s.count)").font(Theme.small).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().strokeBorder(Theme.rule))
                    }
                    if one.spellings.count > 10 {
                        Text("and \(one.spellings.count - 10) more").font(Theme.small).foregroundStyle(Theme.muted)
                    }
                }
            }
            if showsOthers, !others.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(others.prefix(24)) { o in
                        Button { rendering = o.label } label: { Text("\(o.label) \(o.count)") }
                            .buttonStyle(PillButtonStyle(look: o.label == rendering ? .tinted(.original) : .quiet, compact: true))
                    }
                    if others.count > 24 {
                        Text("and \(others.count - 24) more").font(Theme.small).foregroundStyle(Theme.muted)
                    }
                }
            }
            if one?.unrendered == true {
                Text("The BSB leaves it untranslated here, or renders it within the words beside it.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
            }
        }
        .padding(10)
        .background(ContentKind.original.wash, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
    }

    private func title(_ id: String?, one: Renderings.Rendering?) -> String {
        if let one { return one.unrendered ? "Not a word of its own" : "Rendered “\(one.label)”" }
        return id == RenderingsRing.untranslatedID ? "Not a word of its own" : "Other renderings"
    }

    private func row(_ p: ReferenceData.Place) -> some View {
        let isHere = p.id == here?.place.id
        let forms = data.forms[p.id] ?? []
        // The BSB's English for it there; without the BSB's tables, STEPBible's glosses of the verse's times.
        let english = data.rendered[p.id] ?? WordConcordance.glosses(p.detail)
        let verse = model.library.verseText(p.book, p.chapter, max(1, p.verse))
        return Button {
            close()
            model.show(PassageRef(book: p.book, chapter: p.chapter, verse: max(1, p.verse)))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(WordConcordance.shortReference(book: p.book, chapter: p.chapter, verse: p.verse))
                        .font(Theme.label)
                        .foregroundStyle(ContentKind.crossReference.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: 80, alignment: .leading)
                    Text(forms.joined(separator: " · "))
                        .font(Theme.original(hebrew ? 19 : 16.5, hebrew: hebrew))
                        .foregroundStyle(ContentKind.original.color)
                        .lineLimit(1)
                        .frame(minWidth: 60, maxWidth: 160, alignment: .leading)
                    Text(english.joined(separator: ", "))
                        .font(Theme.label)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isHere { HereBadge() }
                }
                if let verse {
                    verseText(verse, english: english.first)
                        .font(Theme.display(14.5))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                SideBySideRowWords(place: p)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHere ? ContentKind.original.wash : Color.clear)
            .overlay(alignment: .leading) {
                if isHere { Rectangle().fill(ContentKind.original.color).frame(width: 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(p.book) \(p.chapter):\(max(1, p.verse))")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(p.book) \(p.chapter):\(p.verse), \(forms.joined(separator: ", "))"
                            + (english.isEmpty ? "" : ", “\(english.joined(separator: ", "))”") + (isHere ? ", here" : ""))
    }

    /// The verse, the BSB's English for the word underlined where the verse has those words.
    private func verseText(_ text: String, english: String?) -> Text {
        if let english, let parts = WordConcordance.underline(english, in: text) {
            return Text(parts.before) + Text(parts.words).underline().fontWeight(.semibold) + Text(parts.after)
        }
        return Text(text)
    }
}

// MARK: - What the sources say

/// A source on the word as a card: its kind's colour down its edge (lexicons plum, commentaries and
/// dictionaries copper), a tag with its short name ("DODSON"), what it is, and where.
struct WordSourceCard<Content: View>: View {
    var kind: ContentKind
    var tag: String
    var title: String
    var detail = ""
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                KindIcon(kind: kind, size: 11)
                if !tag.isEmpty {
                    Text(tag.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1)
                        .foregroundStyle(kind.color)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(kind.wash))
                        .lineLimit(1)
                        .fixedSize()
                }
                Text(title).font(Theme.label).foregroundStyle(kind.color).lineLimit(2)
                if !detail.isEmpty { Text(detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1) }
                Spacer(minLength: 0)
            }
            content
        }
        .studyCard(kind, padding: 12, fill: Theme.card)
    }
}

/// What the lexicons and word-study commentaries say on the word: STEPBible's brief entry (Abbott-
/// Smith, or the abridged BDB), the Middle Liddell and Dodson, Vincent and Robertson where it was
/// chosen, the full LSJ or the unabridged BDB, Vine's and the other dictionaries' articles, and the
/// scanned lexicons' pages. Greek words in them open their own studies here; references open the reader.
struct WordSourcesSection: View {
    @Environment(AppModel.self) private var model
    let study: ReferenceData.WordStudy
    let data: WordStudyMemo.Data
    let here: WordHere?
    let commentaries: [WordCommentary]
    let close: () -> Void
    let open: (OpenLibrary.Page) -> Void
    let languageMemo: LanguageMemo
    /// STEPBible's brief entry whole, rather than its first lines.
    @State private var wholeEntry = false

    private var hebrew: Bool { study.strong.hasPrefix("H") }
    private var books: [(name: String, chapters: Int)] { model.books.map { (name: $0.name, chapters: $0.chapters) } }

    var body: some View {
        let definition = study.entry?.definition ?? ""
        let count = cardCount(definition)
        VStack(alignment: .leading, spacing: 12) {
            ZoneHeading("What the sources say", detail: count > 0 ? "\(count)" : nil)
            if !definition.isEmpty { brief(definition).id("clipping-lexicon-step") }
            ForEach(data.lexicons, id: \.source.id) { entry in lexicon(entry).id("clipping-lexicon-" + entry.source.id) }
            ForEach(commentaries) { c in commentary(c) }
            // The unabridged BDB (Hebrew and Aramaic) or the full LSJ (Greek).
            LexiconSections(strong: study.strong, lemma: study.entry?.lemma, hebrew: hebrew, close: close, open: open, memo: languageMemo)
            if !data.articles.isEmpty { articles }
            // Moulton–Milligan's and Trench's pages on the word, Gesenius's §§ on a Hebrew verb's form (FacsimileViews.swift).
            FacsimileWordSection(strong: study.strong, code: here?.word.grammar, close: close)
                .font(Theme.zoneTitle)
            if count == 0 {
                Text("No lexicon on this device has an entry for \(study.strong).").font(Theme.small).foregroundStyle(Theme.muted)
            }
        }
        .onAppear { if model.studying?.clippingSource == "step" { wholeEntry = true } }
    }

    /// How many cards there are, for the heading.
    private func cardCount(_ definition: String) -> Int {
        var count = data.lexicons.count + commentaries.count
        if !definition.isEmpty { count += 1 }
        if !languageMemo.entries(study.strong, lemma: study.entry?.lemma, library: model.openLibrary).isEmpty { count += 1 }
        if !data.articles.isEmpty { count += 1 }
        return count
    }

    /// STEPBible's brief entry: Abbott-Smith's Manual Greek Lexicon, or the abridged BDB.
    private func brief(_ definition: String) -> some View {
        WordSourceCard(kind: .original, tag: hebrew ? "BDB" : "Abbott-Smith",
                       title: hebrew ? "Hebrew lexicon, abridged" : "Greek lexicon") {
            NoteBody(text: definition, compact: !wholeEntry, options: .prose)
                .font(.study(14))
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
            HStack(spacing: 12) {
                if definition.count > 300 {
                    Button(wholeEntry ? "Show less" : "Read the whole entry") { wholeEntry.toggle() }
                        .font(Theme.small).buttonStyle(.borderless)
                }
                Spacer(minLength: 0)
                QuoteButton(quotation: Quotation(words: definition,
                                                 work: hebrew ? "Brown–Driver–Briggs Hebrew lexicon (abridged)" : "Abbott-Smith, A Manual Greek Lexicon of the New Testament",
                                                 place: "on \(study.entry?.lemma ?? study.strong) (\(study.strong))"),
                            clippingSource: ClippingSource(kind: "lexicon", resource: "library:step", title: hebrew ? "Brown–Driver–Briggs Hebrew lexicon (abridged)" : "Abbott-Smith, A Manual Greek Lexicon of the New Testament", place: study.strong, key: study.strong))
            }
        }
    }

    /// The Middle Liddell's or Dodson's entry; the Greek words it names open their own studies.
    private func lexicon(_ entry: (source: OpenLibrary.Source, headword: String, text: String)) -> some View {
        WordSourceCard(kind: .original, tag: entry.source.short, title: hebrew ? "Hebrew lexicon" : "Greek lexicon") {
            if !entry.headword.isEmpty {
                Text(entry.headword).font(Theme.original(19, hebrew: hebrew)).foregroundStyle(ContentKind.original.color)
            }
            LongText(text: entry.text, lines: 8, size: 14, initiallyOpen: model.studying?.clippingSource == entry.source.id,
                     linked: WordConcordance.linked(entry.text, source: entry.source.id,
                                                    lexicon: model.reference.greekLexicon(for: entry.text), books: books))
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Attribution(OpenLibrary.credit(entry.source))
                Spacer(minLength: 0)
                QuoteButton(quotation: Quotation(words: entry.text, work: entry.source.name,
                                                 place: "on \(entry.headword.isEmpty ? study.strong : entry.headword) (\(study.strong))"),
                            clippingSource: ClippingSource(kind: "lexicon", resource: "library:" + entry.source.id, title: entry.source.name, place: entry.headword, key: study.strong))
            }
        }
    }

    /// Vincent's or Robertson's paragraphs on the word where it was chosen.
    private func commentary(_ c: WordCommentary) -> some View {
        WordCommentaryCard(commentary: c, here: here)
    }

    /// Vine's and the other dictionaries' articles on the word, each opening whole.
    private var articles: some View {
        let vineOnly = Set(data.articles.map(\.source)) == ["vine"]
        return WordSourceCard(kind: .book, tag: vineOnly ? "Vine" : "", title: vineOnly ? "Vine’s Expository Dictionary" : "Dictionary articles on this word") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(data.articles) { a in
                    PushLink(value: OpenLibrary.Page.article(a.id)) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(a.title).font(Theme.cardTitle).foregroundStyle(Theme.ink)
                                    Text(model.openLibrary.dictionaryName(a.source)).font(Theme.small).foregroundStyle(Theme.muted)
                                }
                                Text(a.snippet).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Vincent's or Robertson's note on the word where it was chosen, as a card: its Greek and its
/// references linked, its credit and Quote (Keep as clipping). In the word study's In this verse
/// (lane word-study-learner) its first lines, the rest a tap away; in What the sources say whole.
struct WordCommentaryCard: View {
    @Environment(AppModel.self) private var model
    let commentary: WordCommentary
    let here: WordHere?
    var lines = 10

    var body: some View {
        let c = commentary
        let work = c.note.source == "vincent" ? "Word Studies" : "Word Pictures"
        let book = here?.at.book ?? model.location.book, chapter = here?.at.chapter ?? model.location.chapter
        let place = Quotation.place(book: book, chapter: chapter, verse: c.note.verse, last: c.note.last)
        let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
        WordSourceCard(kind: .commentary, tag: c.source.short, title: work, detail: place) {
            LongText(text: c.note.text, lines: lines, size: 14,
                     linked: WordConcordance.linked(c.note.text, source: c.note.source,
                                                    lexicon: model.reference.greekLexicon(for: c.note.text), books: books))
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Attribution(OpenLibrary.credit(c.source))
                Spacer(minLength: 0)
                QuoteButton(quotation: Quotation(words: c.note.text, work: c.source.name, place: place),
                            clippingSource: .commentary(source: c.note.source, title: c.source.name, book: book, chapter: chapter,
                                                        start: c.note.verse, end: c.note.last))
            }
        }
    }
}

// MARK: - The ring of renderings

/// How a Bible translates the word across the Bible, as a ring: each rendering an arc in plum, the
/// one that applies where the word was chosen the deepest and marked Here, the rest lighter by how
/// often; then each named with its count (colour never carries it alone). A row shows Every use
/// rendered so (its spellings with it), "other" the renderings folded into it to choose from.
struct RenderingsRing: View {
    let breakdown: Renderings.Breakdown
    /// The rendering where the word was chosen.
    let here: Renderings.Rendering?
    /// The rendering whose verses Every use shows: a rendering's label, `otherID` or `untranslatedID`.
    @Binding var chosen: String?
    var size: CGFloat = 70
    /// The Bible counted, the ones that render the word (the heading's menu) and the word's own
    /// number of uses, which a Bible linked by rules may not reach.
    var bible: Renderings.Bible = .bsb
    var bibles: [Renderings.Bible] = []
    var uses = 0
    var choose: (Renderings.Bible) -> Void = { _ in }

    static let otherID = "·other", untranslatedID = "·none"

    struct Slice: Identifiable {
        var id: String
        var label: String
        var count: Int
        var color: Color
        var renderings: [Renderings.Rendering]
        var isHere: Bool
        var arc = WordConcordance.Arc(start: 0, end: 0)
    }

    private var slices: [Slice] {
        let (shown, other) = Renderings.slices(breakdown, here: here?.label)
        // The rendering here deepest, the rest lighter by rank (the most used, deepest, when none is here).
        let shades: [Double] = [1, 0.62, 0.46, 0.34, 0.26, 0.2, 0.16]
        var result: [Slice] = []
        var rank = here == nil ? 0 : 1
        for r in shown where !r.unrendered {
            let isHere = here?.label == r.label
            let shade = isHere ? 1 : shades[min(rank, shades.count - 1)]
            if !isHere { rank += 1 }
            result.append(Slice(id: r.label, label: r.label, count: r.count, color: ContentKind.original.color.opacity(shade),
                                renderings: [r], isHere: isHere))
        }
        if !other.isEmpty {
            result.append(Slice(id: Self.otherID, label: "Other renderings (\(other.count))", count: other.reduce(0) { $0 + $1.count },
                                color: Theme.faint.opacity(0.7), renderings: other, isHere: false))
        }
        if let none = shown.first(where: \.unrendered) {
            result.append(Slice(id: Self.untranslatedID, label: "Not a word of its own", count: none.count,
                                color: Theme.rule, renderings: [none], isHere: here?.unrendered == true))
        }
        let arcs = WordConcordance.arcs(result.map(\.count))
        for i in result.indices where i < arcs.count { result[i].arc = arcs[i] }
        return result
    }

    var body: some View {
        let slices = slices
        let focused = slices.first { s in s.id == chosen || s.renderings.contains { $0.label == chosen } }?.id
        VStack(alignment: .leading, spacing: 10) {
            ZoneHeading("\(bible.rawValue) renderings", detail: "\(breakdown.renderings.filter { !$0.unrendered }.count)") {
                if bibles.count > 1 {
                    Menu {
                        ForEach(bibles) { b in
                            Button { choose(b) } label: {
                                if b == bible { Label(b.rawValue, systemImage: "checkmark") } else { Text(b.rawValue) }
                            }
                        }
                    } label: {
                        Text(bible.rawValue).font(Theme.small).foregroundStyle(ContentKind.original.color)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.pill(.original, compact: true))
                    .fixedSize()
                    .accessibilityLabel("Renderings in")
                    .accessibilityValue(bible.rawValue)
                    .accessibilityIdentifier("renderings-bible")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    ring(slices, focused: focused)
                    legend(slices, focused: focused)
                }
                VStack(alignment: .leading, spacing: 10) {
                    ring(slices, focused: focused).frame(maxWidth: .infinity)
                    legend(slices, focused: focused)
                }
            }
            Text(caption)
                .font(.caption2).foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Where the counts come from, and for a Bible linked word by word how many of the word's uses are.
    private var caption: String {
        guard bible != .bsb, uses > 0 else { return "Counted in \(bible.basis)." }
        return "Counted from \(bible.basis): \(breakdown.total.formatted()) of \(uses.formatted()) uses linked."
    }

    private func ring(_ slices: [Slice], focused: String?) -> some View {
        let line = max(9, size * 0.17)
        return ZStack {
            Circle().stroke(Theme.rule.opacity(0.5), lineWidth: line)
            ForEach(slices) { s in
                Circle()
                    .trim(from: s.arc.start, to: s.arc.end)
                    .stroke(s.color, style: StrokeStyle(lineWidth: s.id == focused || (focused == nil && s.isHere) ? line + 4 : line, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(breakdown.total.formatted())
                    .font(Theme.display(size * 0.3))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("USES").font(.system(size: max(7, size * 0.09), weight: .semibold)).tracking(0.8).foregroundStyle(Theme.muted)
            }
            .frame(width: size - line * 2)
        }
        .frame(width: size, height: size)
        .padding(line / 2 + 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rendered \(slices.count) ways in \(breakdown.total) times")
    }

    private func legend(_ slices: [Slice], focused: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(slices) { s in
                Button {
                    chosen = focused == s.id ? nil : s.id
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(s.color).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.label)
                                .font(s.id.hasPrefix("·") ? Theme.small.italic() : Theme.label)
                                .foregroundStyle(s.id.hasPrefix("·") ? Theme.muted : Theme.ink)
                                .lineLimit(2)
                            if s.isHere { HereBadge() }
                        }
                        Spacer(minLength: 6)
                        Text(s.count.formatted())
                            .font(Theme.label.monospacedDigit())
                            .foregroundStyle(s.id == focused ? ContentKind.original.color : Theme.muted)
                    }
                    .padding(.vertical, 3).padding(.horizontal, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(s.id == focused ? ContentKind.original.wash : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(s.id == Self.otherID ? "The renderings folded into “other”, to choose from" : "Every use rendered so")
                .accessibilityLabel("\(s.label), \(s.count) times, \(percent(s.count))" + (s.isHere ? ", the rendering here" : ""))
            }
        }
    }

    private func percent(_ count: Int) -> String {
        guard breakdown.total > 0 else { return "" }
        let share = Double(count) / Double(breakdown.total) * 100
        return share < 1 ? "<1%" : "\(Int(share.rounded()))%"
    }
}

// MARK: - Forms, books, your notes

/// The word's forms (its grammar, in words, with its spelling), the most used first; what every
/// form shares said once ("Always verb"), the form where it was chosen marked Here.
struct WordFormsSection: View {
    let forms: [WordConcordance.Form]
    let hebrew: Bool
    let here: WordHere?
    @State private var all = false

    var body: some View {
        if !forms.isEmpty {
            let fulls = forms.map { Morphology.parsing($0.grammar, hebrew: hebrew).full }
            let shared = WordConcordance.sharedParsing(fulls)
            VStack(alignment: .leading, spacing: 8) {
                ZoneHeading("Forms", detail: "\(forms.count)")
                if !shared.common.isEmpty {
                    Text("Always \(shared.common).").font(Theme.small).foregroundStyle(Theme.muted)
                }
                ForEach(all ? forms : Array(forms.prefix(6))) { f in
                    let isHere = f.grammar == here?.word.grammar
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(f.spelling).font(Theme.original(hebrew ? 19 : 16.5, hebrew: hebrew)).foregroundStyle(ContentKind.original.color)
                                if isHere { HereBadge() }
                            }
                            Text(WordConcordance.parsing(Morphology.parsing(f.grammar, hebrew: hebrew).full, without: shared.groups))
                                .font(Theme.small).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 6)
                        Text(f.count.formatted()).font(Theme.label.monospacedDigit()).foregroundStyle(Theme.ink)
                    }
                    .accessibilityElement(children: .combine)
                }
                if forms.count > 6 {
                    Button(all ? "Show fewer forms" : "Show all \(forms.count) forms") { all.toggle() }
                        .font(Theme.small).buttonStyle(.borderless)
                }
                Text("Grammar from STEPBible’s tagging of each time it’s used.").font(.caption2).foregroundStyle(Theme.faint)
            }
        }
    }
}

/// The books it's used in as bars (in the Bible's order when they're few, else the most first), the
/// book where it was chosen deepest.
struct WordBooksSection: View {
    @Environment(AppModel.self) private var model
    let usage: ReferenceData.Usage
    let hereBook: String?
    @State private var all = false

    var body: some View {
        if !usage.byBook.isEmpty {
            let order = model.bookOrder
            let few = usage.byBook.count <= 12
            let books = few ? usage.byBook.sorted { (order[$0.name] ?? 99) < (order[$1.name] ?? 99) } : usage.byBook
            let most = usage.byBook.map(\.count).max() ?? 1
            VStack(alignment: .leading, spacing: 6) {
                ZoneHeading("In books", detail: "\(usage.byBook.count)")
                ForEach(all || few ? books : Array(books.prefix(8)), id: \.name) { b in
                    let isHere = b.name == hereBook
                    HStack(spacing: 8) {
                        Text(b.name)
                            .font(Theme.small.weight(isHere ? .semibold : .regular))
                            .foregroundStyle(isHere ? Theme.ink : Theme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 78, alignment: .leading)
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(isHere ? ContentKind.original.color : ContentKind.original.color.opacity(0.42))
                                .frame(width: max(4, geo.size.width * CGFloat(b.count) / CGFloat(max(most, 1))), height: 8)
                                .frame(maxHeight: .infinity, alignment: .center)
                        }
                        .frame(height: 12)
                        Text(b.count.formatted()).font(Theme.small.monospacedDigit()).foregroundStyle(Theme.ink)
                            .frame(minWidth: 18, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(b.name), \(b.count)" + (isHere ? ", here" : ""))
                }
                if !few {
                    Button(all ? "Show fewer books" : "Show all \(usage.byBook.count) books") { all.toggle() }
                        .font(Theme.small).buttonStyle(.borderless)
                }
            }
        }
    }
}

/// His notes on verses with the word, each a card with his writing's green edge; one opens the note.
struct WordNotesSection: View {
    @Environment(AppModel.self) private var model
    let places: [ReferenceData.Place]
    let close: () -> Void
    @State private var all = false

    var body: some View {
        let notes = model.notes(on: places)
        VStack(alignment: .leading, spacing: 8) {
            ZoneHeading("Your notes", detail: "\(notes.count)", kind: .note)
            if notes.isEmpty {
                Text("None of your notes are on verses with this word yet.").font(Theme.small).foregroundStyle(Theme.muted)
            }
            ForEach(all ? notes : Array(notes.prefix(12)), id: \.uid) { note in
                Button {
                    close()
                    model.reveal(note)
                } label: { WordNoteCard(note: note) }
                .buttonStyle(.plain)
            }
            if notes.count > 12 {
                Button(all ? "Show fewer" : "Show all \(notes.count)") { all.toggle() }
                    .font(Theme.small).buttonStyle(.borderless)
            }
        }
    }
}

/// A note as the word study shows it: its title, the words it's on, its first lines (a drawing as
/// its picture), its tags, and where it is, its notebook and its day (NoteCard's, as a card with
/// his writing's green edge).
struct WordNoteCard: View {
    @Environment(AppModel.self) private var model
    let note: Note

    var body: some View {
        // From the study's lookup (made once per change), not fetches for each card.
        let lookup = model.lookup()
        let words = lookup.words[note.uid]
        let notebook = note.notebookUID.flatMap { lookup.notebooks[$0] }
        let tags = lookup.tags[note.uid] ?? []
        let place = WordConcordance.shortReference(book: note.book, chapter: note.chapter, verse: note.start)
            + (note.end > note.start ? "–\(note.end)" : "")
        VStack(alignment: .leading, spacing: 6) {
            if !note.title.isEmpty {
                Text(note.title).font(Theme.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
            }
            if !note.quote.isEmpty {
                Text(Quotation.marked(note.quote)).font(Theme.display(13).italic()).foregroundStyle(Theme.muted).lineLimit(2)
            }
            NoteBody(text: words?.body ?? "", compact: true)
                .font(.study(13.5))
                .foregroundStyle(Theme.ink)
            if !tags.isEmpty {
                Text(tags.map { "#" + $0.name }.joined(separator: " "))
                    .font(Theme.small).foregroundStyle(ContentKind.note.color).lineLimit(1)
            }
            if (words?.heads ?? 0) > 1 {
                Text("Edited on two devices").font(.caption2).foregroundStyle(ContentKind.today.color)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(ContentKind.today.wash))
            }
            HStack(spacing: 5) {
                Text(place).fontWeight(.semibold).foregroundStyle(ContentKind.crossReference.color)
                if let notebook {
                    Text("·")
                    Text(notebook)
                }
                Text("·")
                Text((words?.written ?? note.createdAt).formatted(.dateTime.month(.abbreviated).day()))
            }
            .font(Theme.small)
            .foregroundStyle(Theme.muted)
            .lineLimit(1)
        }
        .studyCard(.note, padding: 11, fill: Theme.card)
        .contentShape(Rectangle())
    }
}

/// A meaning's share of the word's use, as a short bar beside its count (WordMeaningsSection).
struct MeaningShare: View {
    let count: Int
    let most: Int
    var here = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Theme.rule.opacity(0.6))
                RoundedRectangle(cornerRadius: 3)
                    .fill(here ? ContentKind.original.color : ContentKind.original.color.opacity(0.42))
                    .frame(width: max(4, geo.size.width * CGFloat(count) / CGFloat(max(most, 1))))
            }
        }
        .frame(maxWidth: 220)
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}
