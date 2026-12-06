import SwiftUI

// The word study as a learning tool (lane word-study-learner, docs/lanes/word-study-learner.md): for
// a reader who knows no Greek or Hebrew, the page answers "what does it mean here?" first, then
// what the word is getting at, the word in this verse with its form in plain words, how the Bible
// renders it, what else it can mean, where else it's used, words like it, and the lexicons last,
// folded under Go deeper. These are its sections; WordStudyPage (WordStudyViews.swift) lays them out.

/// A section's heading on the learner's page.
struct LearnerHeading: View {
    let title: String
    var detail: String?

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(Theme.zoneTitle).foregroundStyle(Theme.ink)
            if let detail { Text(detail).font(Theme.small).foregroundStyle(Theme.muted) }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - The header

/// English first: the Bible's word here, large; under it, smaller, the Greek or Hebrew form here,
/// its dictionary form, how it's said, what kind of word it is, and Say it.
struct WordLearnerHeader: View {
    let study: ReferenceData.WordStudy
    let here: WordHere?
    /// The Bible's English for the word here ("Repent"); nil with no verse.
    let english: String?
    var inChapter = ""

    private var hebrew: Bool { study.strong.hasPrefix("H") }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.display(34).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("wordStudy.title")
            FlowLayout(spacing: 8) {
                // The form as the text has it, without its punctuation ("μετανοεῖτε·", "חַסְדּוֹ׃").
                if let form = here?.word.original.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)),
                   !form.isEmpty, form != study.entry?.lemma {
                    Text(form).font(Theme.original(hebrew ? 24 : 21, hebrew: hebrew)).foregroundStyle(ContentKind.original.color)
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
                        .accessibilityLabel("from")
                }
                Text(study.entry?.lemma ?? study.strong).font(Theme.original(hebrew ? 24 : 21, hebrew: hebrew))
                    .foregroundStyle(ContentKind.original.color).textSelection(.enabled)
                Text(kind).font(Theme.small).foregroundStyle(Theme.muted)
                SayItButton(word: study.entry?.lemma ?? "", hebrew: hebrew)
                // My words (lane my-words): only this keeps a word; opening a study never does.
                // Only from a verse: a study opened without one (a Library link, Search) offers no Keep.
                KeepWordButton(strong: study.strong, lemma: study.entry?.lemma ?? "", at: here?.at)
            }
            if !inChapter.isEmpty {
                Text(inChapter).font(Theme.small.weight(.medium)).foregroundStyle(ContentKind.original.color)
            }
        }
    }

    private var title: String {
        if let english, !english.isEmpty { return english }
        return study.entry?.gloss ?? study.entry?.lemma ?? study.strong
    }

    /// "metanoéō · verb".
    private var kind: String {
        let translit = study.entry?.translit ?? ""
        // "noun", not "noun, masculine": a word's gender is grammar's, not its meaning's.
        let pos = WordConcordance.partOfSpeech(study.entry?.morph ?? "")?.lowercased().components(separatedBy: ",").first ?? ""
        return [translit, pos].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Means here

/// The dictionary's meaning for this verse in a box ("Means here"), then the first lines of the
/// Translation Words article on the word ("What it's getting at"), each with its source.
struct WordMeansHereSection: View {
    let study: ReferenceData.WordStudy
    let meaning: WordMeaning.Here
    /// How many meanings the dictionary gives the word.
    let meanings: Int
    let hereLabel: String?
    let article: (row: OpenLibrary.ArticleRow, lead: String, more: Bool)?
    /// What the word is built from (lane word-parts), under the meaning.
    var parts: WordParts? = nil
    let open: (OpenLibrary.Page) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            box
            if let parts {
                // A part opens its study as Words like it's do, so in the popup it goes on its Back stack.
                WordPartsRow(parts: parts, prefix: "wordStudy") { part in
                    guard let strong = part.strong else { return }
                    var link = URLComponents()
                    link.scheme = "wol-word"
                    link.path = strong
                    link.queryItems = [URLQueryItem(name: "w", value: part.text)]
                    if let url = link.url { openURL(url) }
                }
            }
            if let article {
                VStack(alignment: .leading, spacing: 4) {
                    (Text("What it’s getting at. ").fontWeight(.semibold) + Text(article.lead))
                        .font(.study(15.5))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("wordStudy.gettingAt")
                    HStack(spacing: 8) {
                        Text("Translation Words: “\(article.row.title)”").font(.caption).foregroundStyle(Theme.faint).lineLimit(1)
                        if article.more {
                            Button("Read more") { open(.article(article.row.id)) }
                                .font(.caption).buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }

    private var box: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(meaning == .none ? "In short" : meaning.label).font(.system(size: 11, weight: .bold)).tracking(1.3)
                .textCase(.uppercase).foregroundStyle(ContentKind.original.color)
            if meaning == .none {
                Text(study.entry?.gloss ?? study.strong).font(.study(19).weight(.semibold)).foregroundStyle(Theme.ink)
                Text("STEPBible’s gloss; the UBS dictionary has no entry for this word.").font(.caption).foregroundStyle(Theme.faint)
            } else {
                ForEach(meaning.senses) { s in
                    (Text(s.glosses.isEmpty ? s.lemma : s.glosses.joined(separator: ", ")).fontWeight(.semibold)
                     + Text(WordMeaning.definition(s).isEmpty ? "" : ": " + WordMeaning.definition(s)))
                        .font(.study(17.5))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Text(source).font(.caption).foregroundStyle(Theme.faint)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ContentKind.original.wash))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("wordStudy.meansHere")
    }

    private var source: String {
        let dictionary = study.strong.hasPrefix("H") ? "UBS Hebrew dictionary" : "UBS Greek New Testament dictionary"
        switch meaning {
        case .here(let s):
            let number = s.count == 1 && meanings > 1 ? " · one of its \(meanings) meanings" : ""
            return dictionary + number + (hereLabel.map { " · it lists \($0)" } ?? "")
        case .only: return dictionary + " · its one meaning"
        case .canMean: return dictionary + " · it doesn’t say which fits here"
        case .none: return ""
        }
    }
}

// MARK: - In this verse

/// The verse with the word lit, its form here in plain words (Grammar terms opening the parsing and
/// its articles), and Vincent's and Robertson's notes on the word here.
struct WordInThisVerseSection: View {
    let here: WordHere
    /// The verse in the Bible counted, and that Bible's English for the word.
    let verse: String?
    let english: String?
    /// NASB95's words linked to the word here (W1-88); empty in another Bible or without the links.
    var linked: [Int] = []
    let bibleName: String
    let commentaries: [WordCommentary]
    /// Who does it, the Septuagint's word, what kind of "if", who is speaking: the word card's lines
    /// (lane content-wordcard), in one wording on both.
    var facts = WordCardFacts()
    @Environment(\.openURL) private var openURL
    @State private var terms = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LearnerHeading("In this verse")
            if let verse {
                // The verse the study was opened from, not a link (a passage link's colour is for what opens one).
                (Text(here.label + "  ").font(Theme.label).foregroundColor(Theme.muted) + lit(verse))
                    .font(.study(16.5))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(ContentKind.original.color).frame(width: 3) }
                    .accessibilityIdentifier("wordStudy.verse")
            }
            if let speaker = facts.speaker {
                Text(speaker).font(Theme.small).foregroundStyle(Theme.muted)
                    .help(WordCardFacts.speakerSource)
                    .accessibilityIdentifier("wordStudy.speaker")
            }
            if let plain = PlainGrammar.explain(here.word.grammar, hebrew: here.word.hebrew, english: english) {
                let detail = plain.detail(namingDoer: facts.namesDoer)
                (Text(plain.headline).fontWeight(.semibold) + Text(detail.isEmpty ? "" : " " + detail))
                    .font(.callout)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("wordStudy.plainGrammar")
            }
            // The Septuagint's word opens its study as Built from's parts do (on the popup's Back stack).
            WordFactsLines(facts: facts, prefix: "wordStudy", font: .callout) { lxx in
                var link = URLComponents()
                link.scheme = "wol-word"
                link.path = lxx.strong
                link.queryItems = [URLQueryItem(name: "w", value: lxx.lemma)]
                if let url = link.url { openURL(url) }
            }
            Button { terms.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(terms ? 90 : 0))
                    Text("Grammar terms")
                }
                .font(Theme.small)
                .foregroundStyle(ContentKind.original.color)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(terms ? "Open" : "Closed")
            .accessibilityIdentifier("wordStudy.grammarTerms")
            if terms { GrammarTermsRow(code: here.word.grammar, hebrew: here.word.hebrew) }
            ForEach(commentaries) { c in note(c) }
        }
    }

    private func lit(_ verse: String) -> Text {
        if let parts = WordConcordance.lit(verse, nasbWords: linked) ?? english.flatMap({ WordConcordance.underline($0, in: verse) }) {
            return Text(parts.before) + Text(parts.words).fontWeight(.semibold).foregroundColor(ContentKind.original.color) + Text(parts.after)
        }
        return Text(verse)
    }

    private func note(_ c: WordCommentary) -> some View {
        WordCommentaryCard(commentary: c, here: here, lines: 4)
    }
}

// MARK: - Careful

/// One plain warning where it applies, kept until he taps Got it (this device's choice).
struct WordCarefulLine: View {
    let careful: WordMeaning.Careful
    var who = ""
    @AppStorage private var gotIt: Bool

    init(_ careful: WordMeaning.Careful, who: String = "") {
        self.careful = careful
        self.who = who
        _gotIt = AppStorage(wrappedValue: false, careful.storageKey, store: AppModel.viewDefaults)
    }

    var body: some View {
        if !gotIt {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                (Text("Careful: ").fontWeight(.semibold) + Text(careful.text(who: who)))
                    .font(.callout).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Got it") { gotIt = true }.font(.caption).buttonStyle(.borderless)
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ContentKind.today.wash))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("wordStudy.careful.\(careful.rawValue)")
        }
    }
}

// MARK: - Where else

/// "34 times in 6 books…", a few verses (this book first, one from each other book), and Every use
/// whole a tap away; then a line to his notes on verses with the word, never folded.
struct WordWhereElseSection: View {
    @Environment(AppModel.self) private var model
    let study: ReferenceData.WordStudy
    let data: WordStudyMemo.Data
    let here: WordHere?
    /// The verses of the meaning here (the dictionary's), shown first.
    var preferring: Set<String> = []
    /// Today's Every use, shown whole when asked.
    let everyUse: AnyView
    /// A verse in the Bible counted, whose renderings are lit.
    let verse: (ReferenceData.Place) -> String?
    let close: () -> Void
    @State private var all = false
    @State private var notesOpen = false
    @Environment(\.sideBySide) private var sideBySide

    var body: some View {
        let chosen = WordMeaning.chosenUses(study.places.filter { sideBySide?.keeps($0) ?? true }, here: here?.place, preferring: preferring)
        let notes = model.notes(on: study.places)
        VStack(alignment: .leading, spacing: 8) {
            LearnerHeading("Where else it’s used")
            Text(usedLine).font(.callout).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("wordStudy.usedLine")
            if !all {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(chosen) { p in row(p) }
                }
            }
            Button(all ? "Show fewer" : "Every use (\(study.occurrences.formatted()))") { all.toggle() }
                .buttonStyle(.pill)
                .accessibilityIdentifier("wordStudy.everyUse")
            if all { everyUse }
            if !notes.isEmpty {
                Button { notesOpen.toggle() } label: {
                    HStack(spacing: 6) {
                        KindIcon(kind: .note, size: 11)
                        Text("Your notes on this word: ").fontWeight(.semibold) + Text("\(notes.count) on verses with it")
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(notesOpen ? 90 : 0))
                    }
                    .font(Theme.small).foregroundStyle(Theme.ink)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                .accessibilityIdentifier("wordStudy.yourNotes")
                if notesOpen { WordNotesSection(places: study.places, close: close) }
            }
        }
    }

    private var usedLine: String {
        let testaments = Dictionary(model.books.map { ($0.name, $0.testament) }, uniquingKeysWith: { a, _ in a })
        let found = Set(data.usage.byBook.compactMap { testaments[$0.name] })
        let testament = found == ["NT"] ? "New Testament" : found == ["OT"] ? "Old Testament" : nil
        return WordMeaning.usedLine(uses: study.occurrences, books: data.usage.byBook.map { ($0.name, $0.count) }, testament: testament)
    }

    private func row(_ p: ReferenceData.Place) -> some View {
        let english = data.rendered[p.id]?.first
        let verse = self.verse(p) ?? ""
        return Button {
            close()
            model.show(PassageRef(book: p.book, chapter: p.chapter, verse: max(1, p.verse)))
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                (Text(WordConcordance.shortReference(book: p.book, chapter: p.chapter, verse: p.verse) + "  ").font(Theme.label)
                    .foregroundColor(ContentKind.crossReference.color) + lit(verse, english))
                    .font(.study(15))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                // Side by side's words in the chosen Bibles, while it's open.
                SideBySideRowWords(place: p)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 7)
                .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(p.book) \(p.chapter):\(max(1, p.verse))")
        .accessibilityIdentifier("wordStudy.use." + p.id)
    }

    private func lit(_ verse: String, _ english: String?) -> Text {
        if let english, let parts = WordConcordance.underline(english, in: verse) {
            return Text(parts.before) + Text(parts.words).fontWeight(.semibold).foregroundColor(ContentKind.original.color) + Text(parts.after)
        }
        return Text(verse)
    }
}

// MARK: - Words like it

/// The most used other words with the meaning here (its UBS group), each opening its own study, and
/// the group's page with them all.
struct WordsLikeItSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let strong: String
    let sense: OpenLibrary.Sense?
    let open: (OpenLibrary.Page) -> Void

    var body: some View {
        let language = String(strong.prefix(1))
        if let sense, let code = sense.domains.last?.code, !code.isEmpty {
            let words = model.openLibrary.similarWords(strong: strong, language: language, code: code)
            if !words.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    LearnerHeading("Words like it", detail: sense.domains.last?.label)
                    FlowLayout(spacing: 8) {
                        ForEach(words, id: \.strong) { w in
                            Button {
                                var parts = URLComponents()
                                parts.scheme = "wol-word"
                                parts.path = w.strong
                                parts.queryItems = [URLQueryItem(name: "w", value: w.lemma)]
                                if let url = parts.url { openURL(url) }
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(w.lemma).font(Theme.original(language == "H" ? 18 : 16, hebrew: language == "H"))
                                        .foregroundStyle(ContentKind.original.color)
                                    Text(w.gloss.components(separatedBy: ",").first ?? w.gloss).font(Theme.small).foregroundStyle(Theme.ink)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.card))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.rule, lineWidth: 0.75))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("wordStudy.related." + w.strong)
                            .help("Open the word study of \(w.lemma)")
                        }
                    }
                    Button("Every word with this meaning") { open(.domain(language: language, code: code)) }
                        .font(Theme.small).buttonStyle(.borderless)
                        .accessibilityIdentifier("wordStudy.everyWordWithMeaning")
                }
            }
        }
    }
}

// MARK: - Go deeper

/// The lexicons and everything else, folded: What the sources say (without what the page shows
/// above), the forms, the books, the clause, and the codes. Its open state is the one "Grammar,
/// codes and counts" had (this device's).
struct WordGoDeeperSection<Content: View>: View {
    @Binding var open: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { open.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text("Go deeper").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                    Text("the lexicons, forms, books and codes").font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Go deeper")
            .accessibilityValue(open ? "Open" : "Closed")
            .accessibilityIdentifier("wordStudy.goDeeper")
            if open { content }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.rule, lineWidth: 0.75))
    }
}

/// Go deeper's codes: the Strong's number, the form's code here, and STEPBible's glosses; the
/// meanings' domain codes beside them (they were "Grammar, codes and counts").
struct WordCodesSection: View {
    let study: ReferenceData.WordStudy
    let here: WordHere?
    let sense: OpenLibrary.Sense?

    var body: some View {
        let hebrew = study.strong.hasPrefix("H")
        VStack(alignment: .leading, spacing: 6) {
            LearnerHeading("Codes")
            Text("\(study.strong) · \(hebrew ? "Hebrew" : "Greek")" + ((study.entry?.morph ?? "").isEmpty ? "" : " · \(study.entry?.morph ?? "")"))
                .font(Theme.small).foregroundStyle(Theme.muted).textSelection(.enabled)
            if let here, !here.word.grammar.isEmpty {
                Text("Here: \(here.word.grammar) (\(Morphology.parsing(here.word.grammar, hebrew: hebrew).full))")
                    .font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let sense, !sense.domains.isEmpty {
                Text("Meaning group: " + sense.domains.map { "\($0.label) (\($0.code))" }.joined(separator: " › "))
                    .font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !study.glosses.isEmpty {
                Text("STEPBible glosses it " + study.glosses.map { "“\($0.gloss)” \($0.count)" }.joined(separator: ", "))
                    .font(Theme.small).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("wordStudy.codes")
    }
}

extension OpenLibrary {
    /// A verse of a translation in the library (the ESV, the NIV…), for the word study's verse.
    func bibleVerse(_ source: String, book: String, chapter: Int, verse: Int) -> String? {
        guard let db else { return nil }
        var found: String?
        db.query("SELECT text FROM bible WHERE source=? AND book=? AND chapter=? AND verse=?", [source, book, chapter, verse]) { found = $0.text(0) }
        return found
    }
}
