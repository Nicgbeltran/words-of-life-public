import SwiftUI

/// One tap on a NASB95 word (a click on the Mac) lights it and opens this card (decision 94): the
/// Greek or Hebrew word behind it, how sure that is, its study a tap away, and arrows to the word
/// before or after for a tap that landed on the neighbour. Selecting words for a mark or a note is
/// unchanged: a drag, a double-tap or a hold still selects (docs/native-plan.md decision 94).
///
/// Since decision 108 it also holds the whole Greek (or Hebrew) sentence the word is in, its words
/// with their English under them, the tapped word lit; a word of the sentence tapped goes to the
/// English word rendering it, or, with none, shows in the card. While the column beside the text
/// shows, the card goes to the column's top instead of over the text (`style` `.beside`,
/// WordBesidePanel), the sentence always open there.
///
/// The word behind comes from nasb_align.sqlite3 (NasbAlignment.swift) when it's here and made for
/// this verse's text; otherwise from WordMatch's guess, said to be only possible.
struct WordCard: View {
    enum Style { case card, beside }

    @Environment(AppModel.self) private var model
    let info: WordCardInfo
    let controls: WordCardControls
    var style: Style = .card
    /// The card's sentence open: once opened, it opens with every card. (The card is a popover of
    /// its own, outside the windows' `.defaultAppStorage`, so the store is named.)
    @AppStorage("wordCardSentence", store: AppModel.viewDefaults) private var sentenceOpen = false
    /// A word of the sentence that no English word renders, tapped: shown in place of the linked one.
    @State private var picked: ReferenceData.Word?

    /// No original word linked to the tapped one: the sentence opens, its words the way on (W1-13).
    private var unlinked: Bool { picked == nil && info.linked.isEmpty && !info.spot.supplied }
    /// The sentence held open for an unlinked word, until its toggle folds it (the saved choice untouched)
    /// or another word is tapped; a word of it tapped doesn't fold it.
    @State private var heldOpen = false
    @Environment(\.wordCardWidth) private var cardWidth
    /// An iPhone (a popover's size class is compact on the iPad too, so not by that).
    #if os(iOS)
    private var compact: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    #else
    private let compact = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WordCardHeader(info: info, controls: controls, beside: style == .beside, cardInstead: cardInstead, close: { [model, controls] in
                model.wordBeside = nil
                controls.close()
            })
            if info.spot.supplied, picked == nil { suppliedNote }
            if let picked {
                WordCardOriginal(word: picked, method: nil, inCard: style == .card, facts: facts(picked), study: { open(picked) },
                                 search: { searchEveryUse(picked) }, part: openPart, greek: openGreek)
            } else {
                ForEach(info.linked, id: \.word.id) { item in
                    WordCardOriginal(word: item.word, method: item.method, inCard: style == .card, facts: facts(item.word), study: { open(item.word) },
                                     search: { searchEveryUse(item.word) }, part: openPart, greek: openGreek)
                }
            }
            if unlinked {
                Text(WordCardInfo.unlinkedLine(info.spot.text, language: info.language, aligned: info.aligned, sentence: info.sentence != nil))
                    .font(.callout).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("wordCard.unlinked")
            }
            if let sentence = info.sentence { sentenceSection(sentence) }
            // Show in a Tab on the Mac and the iPad; none on the iPhone, where it opened the column
            // beside the text, a desktop-sized workspace (W1-13).
            if style == .card, AppModel.columnsAreTabs { besideButton }
        }
        .padding(style == .card ? 16 : 14)
        .frame(width: style == .card ? cardWidth : nil, alignment: .leading)
        .frame(maxWidth: style == .beside ? .infinity : nil, alignment: .leading)
        .onChange(of: info.spot) { picked = nil; heldOpen = unlinked }
        .onAppear { heldOpen = unlinked }
        // Contain, so the card's own identifier doesn't replace its controls' (a container's does).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(style == .card ? "wordCard" : "wordBeside")
    }

    private var suppliedNote: some View {
        Label("In italics: the translators supplied this word. It isn’t in the \(info.language).", systemImage: "text.badge.plus")
            .font(.callout).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("wordCard.supplied")
    }

    // MARK: The sentence

    /// The sentence: in the card, folded under its name (a long one scrolls in a box of its own);
    /// beside the text, open, the column's panel scrolling it.
    @ViewBuilder
    private func sentenceSection(_ sentence: OriginalSentence) -> some View {
        let words = SentenceWords(sentence: sentence, focus: picked?.id ?? info.linked.first?.word.id, tap: tap)
        if style == .beside {
            VStack(alignment: .leading, spacing: 6) {
                sentenceName(sentence)
                words
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if heldOpen { heldOpen = false } else { sentenceOpen.toggle() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(sentenceOpen || heldOpen ? 90 : 0))
                        sentenceName(sentence)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)
                .accessibilityIdentifier("wordCard.sentenceToggle")
                .accessibilityValue(sentenceOpen || heldOpen ? "open" : "folded")
                if sentenceOpen || heldOpen {
                    // A fixed most, never the sentence's measured height (decision 11); less on the
                    // iPhone, where a taller card ran past the screen's foot (W1-13).
                    ScrollView { words.padding(.bottom, 2) }
                        .frame(maxHeight: compact ? 150 : 250)
                }
            }
        }
    }

    private func sentenceName(_ sentence: OriginalSentence) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(sentence.language) sentence").font(.callout.weight(.semibold))
            Text(info.sentenceLabel).font(Theme.small).foregroundStyle(Theme.muted)
                .accessibilityIdentifier("wordCard.sentenceLabel")
        }
    }

    /// A word of the sentence: to the English word rendering it (the card follows, the word lit in
    /// the text), else shown here; the word the card is about, back to it.
    private func tap(_ piece: OriginalSentence.Piece) {
        if info.linked.contains(where: { $0.word.id == piece.id }) {
            picked = nil
        } else if let english = piece.english.first {
            controls.jump(piece.verse, english)
        } else {
            picked = piece.word
        }
    }

    // MARK: Beside the text

    /// The word's tab, which follows each tap (lane Every tab, choice 5), on the Mac and the iPad.
    /// Off, saying why, where the tab would have no place to show (`AppModel.wordTabRefusal`, lane
    /// old-findings: in a narrow window it opened folded behind the Bible's tab, and words went there
    /// unseen).
    private var besideButton: some View {
        let refused = model.wordTabRefusal
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                // Asked again as it's pressed: the window may have changed under the card.
                guard model.openWordTab() else { model.problem = model.wordTabRefusal; return }
                model.wordsBeside = true
                // After the tab opens, so the word is asked where it goes now.
                DispatchQueue.main.async { controls.again() }
            } label: {
                Label("Show in a Tab", systemImage: "sidebar.right")
            }
            .buttonStyle(.pill)
            .disabled(refused != nil)
            .help(refused ?? "Show tapped words and their \(info.language) in a tab of their own, following each tap, instead of in a card")
            .accessibilityIdentifier("wordCard.beside")
            if let refused {
                Text(refused).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("wordCard.besideRefused")
            }
        }
    }

    /// Beside the text: words in a card again, the column's panel put away.
    private var cardInstead: (() -> Void)? {
        guard style == .beside else { return nil }
        return { [model, controls] in
            model.wordsBeside = false
            model.wordBeside = nil
            controls.close()
            // The word's tab goes with it (Mac and iPad).
            if AppModel.columnsAreTabs { model.closeWordTab() }
        }
    }

    private func open(_ word: ReferenceData.Word) {
        if style == .card {
            controls.close()
            #if os(macOS)
            DispatchQueue.main.async { [model] in model.study(word) }
            #else
            // After the card's popover has gone, so the study's sheet isn't asked for over it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [model] in model.study(word) }
            #endif
        } else {
            model.study(word)
        }
    }

    /// A part of the word (Built from, lane word-parts) opens its own study: in the card, once the
    /// card's popover has gone, as the word's own study does.
    private func openPart(_ part: WordParts.Part) {
        guard let strong = part.strong else { return }
        if style == .card {
            controls.close()
            #if os(macOS)
            DispatchQueue.main.async { [model] in model.study(strong, original: part.text) }
            #else
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [model] in model.study(strong, original: part.text) }
            #endif
        } else {
            model.study(strong, original: part.text)
        }
    }

    /// Who does it, the Septuagint's word, what kind of "if" (lane content-wordcard).
    private func facts(_ word: ReferenceData.Word) -> WordCardFacts {
        model.wordFacts(book: model.location.book, chapter: model.location.chapter, word: word, nasbPage: info.nasbPage)
    }

    /// The Septuagint's Greek word opens its study, as a part of Built from does.
    private func openGreek(_ lxx: SyntaxData.Septuagint) {
        if style == .card {
            controls.close()
            #if os(macOS)
            DispatchQueue.main.async { [model] in model.study(lxx.strong, original: lxx.lemma) }
            #else
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [model] in model.study(lxx.strong, original: lxx.lemma) }
            #endif
        } else {
            model.study(lxx.strong, original: lxx.lemma)
        }
    }

    /// Every use of the word in Search the Greek and Hebrew (OriginalSearchViews.swift), where a
    /// parsing or a book can be added to it.
    private func searchEveryUse(_ word: ReferenceData.Word) {
        if style == .card { controls.close() }
        #if os(macOS)
        DispatchQueue.main.async { [model] in model.originalSearch = .init(query: word.strong) }
        #else
        DispatchQueue.main.asyncAfter(deadline: .now() + (style == .card ? 0.35 : 0)) { [model] in model.originalSearch = .init(query: word.strong) }
        #endif
    }
}

extension EnvironmentValues {
    /// The word card's width: 330 on the Mac and the iPad; on a narrow iPhone its window's width less a
    /// margin, given by the text view that shows the card (the space offered, never the card's measure).
    @Entry var wordCardWidth: CGFloat = 330
}

/// The sentence's words in their order, each with its English under it and the verse number where
/// a verse starts (when the sentence runs over more than one); the word the card is about lit.
private struct SentenceWords: View {
    let sentence: OriginalSentence
    let focus: String?
    let tap: (OriginalSentence.Piece) -> Void

    var body: some View {
        let spans = sentence.first != sentence.last
        FlowLayout(spacing: 4) {
            ForEach(Array(sentence.pieces.enumerated()), id: \.element.id) { i, piece in
                let starts = spans && (i == 0 || sentence.pieces[i - 1].verse != piece.verse)
                Button { tap(piece) } label: {
                    SentenceWord(piece: piece, verse: starts ? piece.verse : nil, focused: piece.id == focus, hebrew: sentence.hebrew)
                }
                .buttonStyle(.plain)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityIdentifier("wordCard.sentence.\(piece.id)")
            }
        }
        .environment(\.layoutDirection, sentence.hebrew ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wordCard.sentence")
    }
}

private struct SentenceWord: View {
    let piece: OriginalSentence.Piece
    let verse: Int?
    let focused: Bool
    let hebrew: Bool

    var body: some View {
        let kind = ContentKind.original
        // One line each, the gloss cut short past a fixed most: FlowLayout sizes a word unproposed,
        // so a word that wrapped when placed would draw taller than it measured and run into the
        // next row (a two-line συσχηματιζόμενοι did, 2026-10-17).
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if let verse {
                    Text("\(verse)").font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                Text(piece.text + piece.after).font(Theme.original(hebrew ? 21 : 17, hebrew: hebrew))
                    .foregroundStyle(focused ? kind.color : Theme.ink)
                    .lineLimit(1).fixedSize()
            }
            Text(piece.word.gloss).font(.caption2).foregroundStyle(Theme.muted)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: 120)
        }
        .padding(.horizontal, 4).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(focused ? kind.wash : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(focused ? kind.color.opacity(0.8) : Color.clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((verse.map { "Verse \($0), " } ?? "") + "\(piece.text), \(piece.word.gloss)")
        .accessibilityValue(focused ? "this word" : "")
    }
}

/// The tapped word, its verse, and the arrows to the word before and after; beside the text, a
/// way back to a card and a close.
private struct WordCardHeader: View {
    @Environment(AppModel.self) private var model
    let info: WordCardInfo
    let controls: WordCardControls
    var beside = false
    var cardInstead: (() -> Void)?
    /// Beside the text: the panel put away (the word no longer lit).
    var close: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Button { controls.move(-1) } label: { Image(systemName: "chevron.left").frame(width: 32, height: 32) }
                .buttonStyle(.borderless)
                .keyboardShortcut(beside ? nil : KeyboardShortcut(.leftArrow, modifiers: []))
                .accessibilityLabel("Word before")
                .accessibilityIdentifier("wordCard.previous")
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(info.spot.text).font(.reading(19)).foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("wordCard.word")
                    // In My words (lane my-words): kept, never "seen" or "known"; Keep is in the word study.
                    if info.linked.contains(where: { model.keeps($0.word.strong) }) {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(ContentKind.memory.color)
                            .accessibilityLabel("In My words").accessibilityIdentifier("wordCard.inMyWords")
                    }
                }
                // Who is speaking, after the verse, adding no row (lane content-wordcard): "John 3:16 · Jesus speaking".
                Text(info.speaker.map { info.label + " · " + $0 } ?? info.label).font(Theme.small).foregroundStyle(Theme.muted)
                    .help(info.speaker == nil ? "" : WordCardFacts.speakerSource)
                    .accessibilityIdentifier("wordCard.place")
            }
            Spacer(minLength: 0)
            Button { controls.move(1) } label: { Image(systemName: "chevron.right").frame(width: 32, height: 32) }
                .buttonStyle(.borderless)
                .keyboardShortcut(beside ? nil : KeyboardShortcut(.rightArrow, modifiers: []))
                .accessibilityLabel("Word after")
                .accessibilityIdentifier("wordCard.next")
            if beside, let cardInstead {
                Menu {
                    Button("Show Words in a Card Instead", systemImage: "rectangle.on.rectangle", action: cardInstead)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 32, height: 32)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More for the word")
                .accessibilityIdentifier("wordBeside.more")
                Button(action: close) { Image(systemName: "xmark").frame(width: 32, height: 32) }
                    .buttonStyle(.borderless)
                    .help("Put the word away")
                    .accessibilityLabel("Close the word")
                    .accessibilityIdentifier("wordBeside.close")
            }
        }
    }
}

/// The original word behind the tapped one: the word, how it's said, what it means, its form, how
/// sure the link is (none for a word of the sentence no English renders), and its study.
private struct WordCardOriginal: View {
    @Environment(AppModel.self) private var model
    let word: ReferenceData.Word
    let method: NasbWords.Method?
    /// In the card, Return opens the study; beside the text it's the window's (a note's line).
    var inCard = true
    /// Who does it, the Septuagint's word, what kind of "if" (lane content-wordcard).
    var facts = WordCardFacts()
    let study: () -> Void
    let search: () -> Void
    /// A part of Built from tapped.
    let part: (WordParts.Part) -> Void
    /// The Septuagint's Greek word tapped.
    var greek: (SyntaxData.Septuagint) -> Void = { _ in }
    /// The link's reason shown under it (W1-13: the iPhone has no hover).
    @State private var why = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The transliteration beside the word, or under it where a long word leaves no room
            // (chosen from the width offered).
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { originalWord; translit }
                VStack(alignment: .leading, spacing: 2) { originalWord; translit }
            }
            // The dictionary form beside the form in this verse (W1-13), where they differ.
            if !word.lemma.isEmpty, CommentGreek.fold(word.lemma) != CommentGreek.fold(word.original) {
                (Text("Dictionary form  ").font(.caption).foregroundColor(Theme.muted)
                 + Text(word.lemma).font(Theme.original(word.hebrew ? 18 : 15, hebrew: word.hebrew)).foregroundColor(ContentKind.original.color))
                    .accessibilityIdentifier("wordCard.lemma")
            }
            // What it means here first (lane word-study-learner): the dictionary's meaning for this
            // verse, "Possibly" when the word behind the English is only a guess; the gloss without one.
            let meaning = WordMeaning.here(model.openLibrary.senses(word.strong, at: ReferenceData.Place(
                book: model.location.book, chapter: model.location.chapter, verse: word.verse)))
            if meaning != .none {
                VStack(alignment: .leading, spacing: 2) {
                    Text((method == .between ? "Possibly " + meaning.label.lowercased() : meaning.label).uppercased())
                        .font(.system(size: 10.5, weight: .bold)).tracking(1).foregroundStyle(ContentKind.original.color)
                    Text(meaning.glosses).font(.study(15).weight(.semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("wordCard.means")
            } else {
                Text(word.lexicalGloss.isEmpty ? word.gloss : word.lexicalGloss).font(.callout).foregroundStyle(Theme.ink)
            }
            // What it's built from (lane word-parts): Greek only, from the word-study file.
            if let parts = model.reference.parts(word.strong) {
                WordPartsRow(parts: parts, prefix: "wordCard", open: part)
            }
            // Its form in plain words; the grammar terms are the study's.
            // Without its "He, she or it did it." where the roles below name who does it.
            if let plain = PlainGrammar.explain(word.grammar, hebrew: word.hebrew) {
                Text(plain.line(namingDoer: facts.namesDoer)).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("wordCard.form")
            }
            WordFactsLines(facts: facts, prefix: "wordCard", open: greek)
            HStack(spacing: 8) {
                if let method {
                    Button { why.toggle() } label: {
                        Text(method.label).font(.caption.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(method == .here ? Theme.accentWash : Theme.card))
                            .overlay(Capsule().stroke(Theme.rule))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.ink)
                    .help(Self.why(method))
                    .accessibilityHint("Says how the link was made")
                    .accessibilityIdentifier("wordCard.how")
                } else {
                    Text("No English word of its own").font(.caption).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("wordCard.unrendered")
                }
                Spacer(minLength: 0)
                Button(action: search) { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.pill)
                    .help("Search every use of \(word.original)")
                    .accessibilityLabel("Search every use of \(word.original)")
                    .accessibilityIdentifier("wordCard.search")
                Button("Word study", action: study)
                    .buttonStyle(.prominentPill)
                    .keyboardShortcut(inCard ? .defaultAction : nil)
                    .accessibilityIdentifier("wordCard.study")
            }
            if why, let method {
                Text(Self.why(method)).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("wordCard.howWhy")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.rule))
        .accessibilityElement(children: .contain)
    }

    private var originalWord: some View {
        Text(word.original).font(Theme.original(word.hebrew ? 30 : 24, hebrew: word.hebrew)).foregroundStyle(ContentKind.original.color)
            .lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityIdentifier("wordCard.original")
    }

    private var translit: some View {
        Text(word.translit).font(.callout).italic().foregroundStyle(Theme.muted).lineLimit(1)
    }

    static func why(_ method: NasbWords.Method) -> String {
        switch method {
        case .here: "Matched by its English: the word here agrees with this Greek or Hebrew word’s English. \(StudyBible.id) isn’t tagged word by word, so it’s a match from open data, not Lockman’s tagging."
        case .elsewhere: "This word is translated so elsewhere; \(StudyBible.id) isn’t tagged word by word, so it’s probable, not certain."
        case .between: "Only a possibility, worked out from the words around it."
        }
    }
}
