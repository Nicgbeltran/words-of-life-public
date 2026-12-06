import SwiftUI

/// Chips that wrap onto new lines (word by word, person by person). Mirrors itself right to left
/// when the environment says so, for Hebrew.
struct FlowLayout: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rows(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, origin) in rows(bounds.width, subviews).origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                                  proposal: Self.offer(subviews[index], width: bounds.width))
        }
    }

    /// What one item is offered: its own size, or the row's width when it's wider than that (its
    /// words wrap or shorten). A pill wider than the row once made the layout wider than its room,
    /// and Today on the iPhone ran past both edges of the screen (docs/lanes/iphone-shell.md).
    private static func offer(_ view: LayoutSubview, width: CGFloat) -> ProposedViewSize {
        view.sizeThatFits(.unspecified).width > width ? ProposedViewSize(width: width, height: nil) : .unspecified
    }

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(Self.offer(view, width: width))
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        // Never wider than offered, even with an item that can't be made narrower.
        return (CGSize(width: min(widest, width), height: y + line), origins)
    }
}

/// The selected verses' cross-references (OpenBible.info), in the study column's Cross refs tab:
/// every one of them, strongest first (the first dozen, then Show all), each with its words in your
/// NASB95, seen in a peek without leaving the chapter, then opened, copied, added to the open note
/// or kept as your link. A verse can have a hundred and more, so all of them are a lazy stack: a
/// row's words are read only as it scrolls into view.
struct CrossReferencesSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.passageLinks) private var passageLinks
    let place: VersePlace
    /// Off in the commentary tab's band, whose own head names them (ColumnCrossRefs.swift).
    var showsHeading = true
    @State private var allRefs = false
    /// By the Treasury's phrases (decision 110) or OpenBible's strongest first, kept on this device.
    @AppStorage("crossrefsBy") private var by = "phrase"
    /// The cross-reference previewed (PassagePreview in section mode, decision 106: the verse in its
    /// section, to open, highlight, copy or add to a note), without leaving the chapter.
    @State private var peeking: Daily.Passage?
    /// Select (lane library-fixes, W1-73): ticks on the references, to add as a set to a topic study.
    @State private var selecting = false
    @State private var chosen: [String] = []
    /// The live topic studies, read when Select is chosen (never in the body).
    @State private var studies: [TopicStudy] = []
    /// The last add: its line, and the study it went into, to open.
    @State private var added: (line: String, uid: String)?

    /// The rows shown before Show all.
    static let first = 12

    var body: some View {
        if model.reference.hasCrossrefs {
            // Every one (a quick indexed read of a few rows a verse), so the count is all of them.
            let refs = model.reference.crossReferences(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                       limit: nil)
            // The Treasury of Scripture Knowledge, Enhanced on up to ten of the verses, as the book sets it.
            let tsk = tskEntries()
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    if showsHeading {
                        ZoneHeading("Cross references", detail: refs.isEmpty ? place.name : "\(refs.count) · \(place.name)", kind: .crossReference)
                    }
                    Spacer(minLength: 4)
                    if !refs.isEmpty {
                        Button(selecting ? "Done selecting" : "Select") {
                            selecting.toggle()
                            chosen = []
                            if selecting { studies = model.topicStudies().filter { $0.deletedAt == nil } }
                        }
                            .font(.caption).buttonStyle(.borderless)
                            .accessibilityIdentifier("crossrefs.select")
                            .help(selecting ? "Back to the references" : "Tick references to add them as a set to a topic study")
                    }
                }
                if let added {
                    HStack(spacing: 8) {
                        Label(added.line, systemImage: "checkmark.circle").font(.caption).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open study") { model.libraryOpening = .study(added.uid) }.font(.caption).buttonStyle(.borderless)
                    }
                    .accessibilityIdentifier("crossrefs.added")
                }
                // The tab bar's Cross refs, and DebugScene's `jump=study-crossrefs`, go to the first row.
                if refs.isEmpty {
                    Text("None for these verses.").font(.caption).foregroundStyle(Theme.muted).id(VerseStudyStrip.crossrefs)
                }
                if !tsk.isEmpty {
                    Picker("Cross references", selection: $by) {
                        Text("By phrase").tag("phrase")
                        Text("Strongest first").tag("strongest")
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("crossrefs.by")
                    .help("By phrase: the Treasury of Scripture Knowledge, under the words of the verse each explains. Strongest first: OpenBible’s readers’ votes.")
                }
                if selecting {
                    // One flat list of the references, strongest first (By phrase's paragraphs have no rows
                    // to tick; the Treasury's references aren't listed here).
                    selectBar(refs).id(VerseStudyStrip.crossrefs)
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(refs) { r in selectRow(r) }
                    }
                } else if !tsk.isEmpty && by == "phrase" {
                    AnyView(TSKEntriesView(place: place, entries: tsk).id(VerseStudyStrip.crossrefs).crossReferencePreviews(model))
                    if place.start == 1, let outline = model.reference.tskEntry(book: place.book, chapter: place.chapter, verse: 0) {
                        AnyView(TSKOutline(groups: outline).crossReferencePreviews(model))
                    }
                } else if allRefs {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(refs) { r in row(r, first: r.id == refs.first?.id) }
                    }
                } else {
                    ForEach(refs.prefix(Self.first)) { r in row(r, first: r.id == refs.first?.id) }
                    if refs.count > Self.first {
                        Button("Show all \(refs.count)") { allRefs = true }
                            .font(.caption).buttonStyle(.borderless)
                            .accessibilityIdentifier("crossrefs.showAll")
                    }
                }
                Attribution(ReferenceData.crossrefAttribution + (model.reference.hasTSK ? ". " + TSK.attribution : ""))
            }
            .onChange(of: place) { allRefs = false; chosen = []; added = nil; selecting = false }
        }
    }

    // MARK: Select (W1-73)

    private func selectRow(_ r: ReferenceData.CrossRef) -> some View {
        let on = chosen.contains(r.id)
        return Button { if on { chosen.removeAll { $0 == r.id } } else { chosen.append(r.id) } } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? Theme.accent : Theme.muted)
                    .frame(width: LibraryPage.touch ? 40 : 24, height: LibraryPage.touch ? 40 : 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.label).font(.caption.bold()).foregroundStyle(ContentKind.crossReference.color)
                    Text((r.start...max(r.start, r.end)).compactMap { model.library.verseText(r.book, r.chapter, $0) }.joined(separator: " "))
                        .font(.reading(13)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(r.label)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("crossref.select.\(r.id)")
    }

    /// "N selected · Add N to a topic study…": a live study (newest first) or a new one.
    private func selectBar(_ refs: [ReferenceData.CrossRef]) -> some View {
        HStack(spacing: 8) {
            Text("\(chosen.count) selected").font(.caption).foregroundStyle(Theme.muted)
            Menu("Add \(chosen.count) to a topic study…") {
                ForEach(studies, id: \.uid) { study in
                    Button(study.title) { add(refs, to: study.uid) }
                }
                if !studies.isEmpty { Divider() }
                Button("New topic study") { add(refs, to: nil) }
            }
            .font(.caption)
            .menuStyle(.button).buttonStyle(.borderless).fixedSize()
            .disabled(chosen.isEmpty)
            .accessibilityIdentifier("crossrefs.addToStudy")
        }
    }

    /// The ticked references, in the order shown, as passages ("cross reference of Romans 8:28"),
    /// added through `addToStudy` (read at save time; held ones left out), or as a new study's items.
    private func add(_ refs: [ReferenceData.CrossRef], to uid: String?) {
        let byID = Dictionary(refs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let reason = "cross reference of \(place.name)"
        let order = Dictionary(refs.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let items = chosen.sorted { (order[$0] ?? 0) < (order[$1] ?? 0) }.compactMap { byID[$0] }.flatMap { r in
            TopicStudies.items(book: r.book, chapter: r.chapter, start: r.start, end: max(r.start, r.end), endChapter: r.endChapter,
                               endVerse: r.endVerse, lastVerse: r.continues ? model.library.chapter(r.book, r.chapter)?.verses.last?.number : nil,
                               reason: reason)
        }
        guard !items.isEmpty else { return }
        do {
            if let uid, let study = model.topicStudy(uid) {
                let result = try model.actions.addToStudy(uid, items: items, library: model.library)
                added = (TopicStudies.addedLine(result, to: study.title), uid)
            } else {
                let study = try model.actions.createStudy(title: "Cross references of \(place.name)", query: place.name, introduction: "",
                                                          items: items, library: model.library)
                added = ("Saved “\(study.title)” with \(TopicStudies.items(study).count)", study.uid)
            }
            model.message = added?.line
            chosen = []
            selecting = false
            model.changed()
        } catch { model.report(error) }
    }

    /// The TSKe's entries on the chosen verses (up to ten), without the chapter's outline.
    private func tskEntries() -> [(verse: Int, groups: [TSK.Group])] {
        guard model.reference.hasTSK else { return [] }
        return (place.start...min(place.end, place.start + 9)).compactMap { verse in
            guard let groups = model.reference.tskEntry(book: place.book, chapter: place.chapter, verse: verse)?
                .filter({ $0.kind != .overview && $0.kind != .intro }), !groups.isEmpty else { return nil }
            return (verse, groups)
        }
    }

    private func row(_ r: ReferenceData.CrossRef, first: Bool) -> some View {
        let there = Daily.Passage(book: r.book, chapter: r.chapter, start: r.start, end: max(r.start, r.end))
        let keep = {
            model.save { try model.actions.link(.init(book: place.book, chapter: place.chapter, start: place.start, end: place.end),
                                                to: .init(book: r.book, chapter: r.chapter, start: r.start, end: r.end)) }
            model.message = "Kept as your link"
        }
        return Button {
            // Its preview first, with Show in a Tab (lane xref-popup; decision 130 opened a tab at once).
            peeking = there
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.label).font(.caption.bold()).foregroundStyle(ContentKind.crossReference.color)
                Text((r.start...max(r.start, r.end)).compactMap { model.library.verseText(r.book, r.chapter, $0) }.joined(separator: " "))
                    .font(.reading(13)).foregroundStyle(Theme.ink).lineLimit(3).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .kindEdge(.crossReference)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the verse in its section here, to open, show in a tab, highlight, copy or add to a note")
        .accessibilityIdentifier("crossref.row.\(r.id)")
        .id(first ? VerseStudyStrip.crossrefs : "crossref-\(r.id)")
        .popover(isPresented: Binding(get: { peeking == there }, set: { if !$0 { peeking = nil } })) {
            let target = PassageLinks.Target(passage: PassageRef(book: r.book, chapter: r.chapter, verse: r.start,
                                                                 endVerse: r.end != r.start ? r.end : nil))
            PassagePreview(target: target, controls: PassagePreviewControls(
                open: { peeking = nil; model.goToPassage(target.passage) },
                newWindow: passageLinks.newWindow.map { open in { peeking = nil; open(target) } },
                close: { peeking = nil },
                hover: { _ in },
                tab: AppModel.showsPassageTabs ? { peeking = nil; model.showPassageInTab(target) } : nil), section: true)
        }
        .contextMenu {
            Button("Open \(there.label)") { model.show(PassageRef(book: r.book, chapter: r.chapter, verse: r.start, endVerse: r.end == r.start ? nil : r.end)) }
            Button("Copy with reference") { model.copyPassage(there) }
            if model.editing != nil { Button("Add to note") { model.addPassageToNote(there) } }
            Button("Keep as your link", action: keep)
        }
    }
}

/// The Hebrew or Greek of the selected verses, in the study column's Words tab: each word with its
/// gloss and how many of your notes are on verses with it, opening its word study; in the BSB's
/// English order or as clauses; and which may render the exact words selected (WordMatchBox).
struct OriginalWordsSection: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    /// The Hebrew or Greek in its own order, or in the BSB's English order.
    @AppStorage("wordOrder") private var wordOrder = "original"

    /// The exact words selected (not whole verses), for matching with the Greek or Hebrew, while
    /// the column is on the selection itself (not locked elsewhere).
    private var selectedWords: String? {
        guard model.studyColumn.pinned == nil, let s = model.selection, s.startOffset != nil || s.endOffset != nil,
              let anchor = model.selectedAnchor(), !anchor.quote.isEmpty else { return nil }
        return anchor.quote
    }

    /// A word's study, from its place in these verses.
    private func open(_ strong: String, _ original: String, verse: Int, position: Int? = nil) {
        model.study(strong, original: original, at: WordAt(book: place.book, chapter: place.chapter, verse: verse, position: position))
    }

    var body: some View {
        if model.reference.hasWords {
            let verses = model.reference.verseWords(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
            if !verses.isEmpty { content(verses) }
        }
    }

    private func content(_ verses: [(verse: Int, words: [ReferenceData.Word])]) -> some View {
        let hebrew = verses.first?.words.first?.hebrew ?? false
        let clauses = wordOrder == "clauses" && model.syntax.isAvailable
        let aligned = wordOrder == "english"
            ? model.openLibrary.bsbInterlinear(book: place.book, chapter: place.chapter, start: place.start, end: min(place.end, place.start + 29))
            : []
        // Selected words matched with these by their English renderings, never as certain (idea 40).
        let found = selectedWords.map { words in
            WordMatch.match(selected: words, words: verses.flatMap(\.words),
                            bsb: WordMatch.bsbIndex(model.openLibrary.bsbInterlinear(book: place.book, chapter: place.chapter,
                                                                                     start: place.start, end: min(place.end, place.start + 2))))
        }
        let matched = Set(found?.matches.map(\.id) ?? [])
        let notes = model.wordNoteCounts()
        return VStack(alignment: .leading, spacing: 10) {
            ZoneHeading(hebrew ? "Hebrew" : "Greek", detail: place.name, kind: .original)
            VStack(alignment: .leading, spacing: 8) {
                if model.openLibrary.hasBSBWords {
                    Picker("Word order", selection: $wordOrder) {
                        Text(hebrew ? "Hebrew order" : "Greek order").tag("original")
                        Text("English order (BSB)").tag("english")
                        if model.syntax.isAvailable { Text("Clauses").tag("clauses") }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .help("English order shows which English words of the Berean Standard Bible render each word")
                }
                if let found, let words = selectedWords {
                    WordMatchBox(selected: words, found: found, verses: verses)
                }
                Text("Each word opens its word study: what it means, where else it's used, and your notes on those verses.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            // The tab bar's Words, and DebugScene's `jump=study-words`, go here.
            .id(VerseStudyStrip.words)
            if clauses {
                ClauseOutlineView(place: OutlinePlace(book: place.book, chapter: place.chapter, start: place.start, end: min(place.end, place.start + 29)))
                    .padding(.vertical, 4)
            } else if !aligned.isEmpty {
                ForEach(aligned, id: \.verse) { v in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Verse \(v.verse)").font(.caption2).foregroundStyle(Theme.muted)
                        FlowLayout {
                            ForEach(v.words) { w in
                                Button { open(w.strong, w.original, verse: v.verse) } label: {
                                    AlignedChip(word: w, matched: verses.first { $0.verse == v.verse }?.words
                                        .contains { matched.contains($0.id) && $0.strong.prefix(5) == w.strong.prefix(5) } ?? false)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("originalWords.word." + w.strong)
                                .disabled(w.strong.isEmpty)
                            }
                        }
                    }
                }
                Text("The Berean Standard Bible’s English, word by word, from its translation tables (public domain). \(StudyBible.id) isn’t aligned word by word; this shows how the BSB renders each word.")
                    .font(.caption2).foregroundStyle(Theme.muted)
            } else {
                ForEach(verses, id: \.verse) { v in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(v.verse == 0 ? "Title" : "Verse \(v.verse)").font(.caption2).foregroundStyle(Theme.muted)
                        FlowLayout {
                            ForEach(v.words) { w in
                                Button { open(w.strong, w.original, verse: w.verse, position: w.position) } label: {
                                    WordChip(word: w, matched: matched.contains(w.id), notes: notes[String(w.strong.prefix(5))] ?? 0)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("originalWords.word." + w.strong)
                                .environment(\.layoutDirection, .leftToRight)
                            }
                        }
                        .environment(\.layoutDirection, hebrew ? .rightToLeft : .leftToRight)
                    }
                }
            }
            Text(ReferenceData.wordAttribution).font(.caption2).foregroundStyle(Theme.muted)
        }
    }
}

/// The people, places and events a chapter names (Theographic), in the study column's Context
/// tab: those named in the selected verses first and marked, each opening its page; the chapter's
/// places on a map, and the journeys it tells.
struct PeopleAndPlacesSection: View {
    @Environment(AppModel.self) private var model
    let book: String
    let chapter: Int
    var place: VersePlace?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.reference.hasPeople {
                let here = model.reference.inChapter(book: book, chapter: chapter)
                if here.isEmpty {
                    Text("No people, places or events are named in \(book == "Psalms" ? "Psalm" : book) \(chapter).")
                        .font(.caption).foregroundStyle(Theme.muted)
                } else {
                    content(here)
                }
            }
            FlowLayout(spacing: 8) {
                if model.reference.hasPeople {
                    Button { model.openLibraryPage(.timeline) } label: {
                        Label("Open Interactive Biblical Timeline", systemImage: "calendar.day.timeline.left")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("studyPanel.openTimeline")
                }
                Button { model.openLibraryPage(.studyBoard(nil)) } label: {
                    Label("Open Study Board", systemImage: "rectangle.3.group")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("studyPanel.openStudyBoard")
            }
        }
    }

    /// Named in the selected verses.
    private func inPlace(_ verses: [Int]) -> Bool {
        guard let place else { return false }
        return verses.contains { $0 >= place.start && $0 <= place.end }
    }

    private func content(_ here: ReferenceData.Here) -> some View {
        let groups = [("People", here.people), ("Places", here.places), ("Events", here.events)].filter { !$0.1.isEmpty }
        let places = model.reference.chapterPlaces(book: book, chapter: chapter)
        let journeys = Atlas.toldIn(model.openLibrary, book: book, chapter: chapter)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(groups, id: \.0) { label, items in
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).font(.caption2).foregroundStyle(Theme.muted)
                    FlowLayout {
                        // Those in the selected verses first, the rest as the chapter has them.
                        ForEach(items.filter { inPlace($0.verses) } + items.filter { !inPlace($0.verses) }, id: \.item.id) { entry in
                            Button { model.studying = entry.item } label: {
                                Chip(text: entry.item.name, count: entry.verses.count > 1 ? entry.verses.count : nil,
                                     active: inPlace(entry.verses), kind: .context)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            // The chapter's places on a map, and the journeys it tells.
            if !places.isEmpty {
                AtlasMap(places: places, label: "Places in \(book) \(chapter)")
            }
            if !journeys.isEmpty {
                FlowLayout {
                    Label("Journeys", systemImage: "point.topleft.down.to.point.bottomright.curvepath").font(.caption2).foregroundStyle(Theme.muted)
                    ForEach(journeys) { r in
                        Button { model.libraryOpening = .journey(r.id) } label: { Chip(text: r.name) }.buttonStyle(.plain)
                    }
                }
            }
            Text(ReferenceData.peopleAttribution).font(.caption2).foregroundStyle(Theme.muted)
        }
    }
}

/// A Greek or Hebrew word of the verses: the word in plum (the Greek and Hebrew's colour), its
/// transliteration and gloss, and how many of your notes are on verses with it.
struct WordChip: View {
    let word: ReferenceData.Word
    /// A possible match for the selected English words (WordMatch), outlined.
    var matched = false
    /// Your notes on verses with this word (AppModel.wordNoteCounts).
    var notes = 0

    var body: some View {
        let kind = ContentKind.original
        // Its English words pointed at in the chapter (sympathetic highlighting, Interlinear.swift).
        let lit = SympatheticFocus.shared.lights(verse: word.verse, position: word.position)
        VStack(spacing: 1) {
            Text(word.original).font(Theme.original(word.hebrew ? 20 : 16, hebrew: word.hebrew)).foregroundStyle(kind.color)
            Text(word.translit).font(.caption2).italic().foregroundStyle(Theme.muted)
            Text(word.gloss).font(.caption2).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.center)
            if notes > 0 {
                Label("\(notes)", systemImage: ContentKind.note.symbol).font(.caption2.weight(.medium)).foregroundStyle(ContentKind.note.color)
                    .labelStyle(.titleAndIcon)
            }
        }
        .frame(maxWidth: 110)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(matched || lit ? kind.wash : Theme.card))
        .background(RoundedRectangle(cornerRadius: 6).stroke(matched || lit ? kind.color.opacity(0.8) : Theme.rule, lineWidth: matched || lit ? 1.5 : 1))
        .contentShape(Rectangle())
        .accessibilityLabel("\(word.original), \(word.translit), \(word.gloss)" + (matched ? ", may render your selected words" : "")
                            + (notes > 0 ? ", \(notes) of your notes" : ""))
    }
}

/// A word of the BSB's English order: the English, then the original it renders. "↘" marks a word
/// rendered with the next, "—" one the BSB leaves unrendered.
struct AlignedChip: View {
    let word: OpenLibrary.AlignedWord
    /// A possible match for the selected English words (WordMatch), outlined in green.
    var matched = false

    var body: some View {
        VStack(spacing: 1) {
            Text(word.english.isEmpty ? (word.withNext ? "↘" : "—") : word.english + word.punct)
                .font(.reading(14)).lineLimit(2).multilineTextAlignment(.center)
                .foregroundStyle(word.unrendered ? .secondary : .primary)
            Text(word.original).font(.custom(word.hebrew ? "Times New Roman" : "Palatino", size: word.hebrew ? 18 : 15))
            Text(word.translit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 120)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(matched ? Theme.accent.opacity(0.1) : .clear))
        .background(RoundedRectangle(cornerRadius: 6).stroke(matched ? Theme.accent.opacity(0.8) : .secondary.opacity(word.unrendered ? 0.2 : 0.35),
                                                             lineWidth: matched ? 1.5 : 1))
        .opacity(word.unrendered ? 0.7 : 1)
        .contentShape(Rectangle())
        .help("\(word.translit) · \(word.strong) · \(word.parsing)" + (word.withNext ? " · rendered with the next word" : word.unrendered ? " · not rendered in English" : ""))
    }
}

/// A word study, person, place or event, with links to follow (David → Jesse) and Back.
struct ReferenceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: ReferenceData.Item
    /// The narrow iPad window uses the same navigation as its regular-width popup.
    var popup: WordStudyPopupState? = nil

    var body: some View {
        Group {
            if let popup { AnyView(WordStudyPopupContent(state: popup, hidesNavigationBar: false)) }
            else { AnyView(sheet) }
        }
        #if os(iOS)
        .presentationSizing(.page)
        #endif
    }

    private var sheet: some View {
        NavigationStack {
            ReferencePage(item: root, close: { dismiss() })
                .referenceDestinations(close: { dismiss() })
        }
        .environment(\.libraryPushes, false) // Its own stack, even when shown over the Library tab.
        .sheetSize(minWidth: 520, minHeight: 640)
        #if os(macOS)
        // Wide enough on the Mac for the word study's two columns (WordStudyPage.twoColumns).
        .frame(idealWidth: root.kind == .word ? 980 : 560, idealHeight: 860)
        #endif
    }
}

extension View {
    /// Where a word study, person or place goes on within its own navigation: another word, a
    /// referent's word or a clause outline's at its place, a verse's clause outline
    /// (SyntaxViews.swift), a meaning's semantic domain, a dictionary article. For every host of
    /// ReferencePage: the sheet, and the study column's Words tab.
    func referenceDestinations(close: @escaping () -> Void,
                               hidingNavigationBar: Bool = false,
                               showing: ((ReferenceData.Item?, WordAt?) -> Void)? = nil) -> some View {
        self
            .navigationDestination(for: ReferenceData.Item.self) { item in
                AnyView(ReferencePage(item: item, close: close).onAppear { showing?(item, nil) }
                    .modifier(WordStudyPopupNavigationBar(hidden: hidingNavigationBar)))
            }
            .navigationDestination(for: WordPlace.self) { p in
                let item = ReferenceData.Item(kind: .word, id: p.strong, name: p.original)
                AnyView(ReferencePage(item: item, at: p.at, close: close).onAppear { showing?(item, p.at) }
                    .modifier(WordStudyPopupNavigationBar(hidden: hidingNavigationBar)))
            }
            .navigationDestination(for: OutlinePlace.self) { p in
                AnyView(ClauseOutlinePage(place: p, close: close).onAppear { showing?(nil, nil) }
                    .modifier(WordStudyPopupNavigationBar(hidden: hidingNavigationBar)))
            }
            .navigationDestination(for: OpenLibrary.Page.self) { page in
                AnyView(LibraryPageView(page: page, close: close).onAppear { showing?(nil, nil) }
                    .modifier(WordStudyPopupNavigationBar(hidden: hidingNavigationBar)))
            }
    }
}

struct ReferencePage: View {
    @Environment(AppModel.self) private var model
    let item: ReferenceData.Item
    /// The word's place, when it's opened at one within the sheet (a referent, an outline's word);
    /// else the place the sheet was opened from (`AppModel.studyingAt`).
    var at: WordAt? = nil
    let close: () -> Void
    @State private var shown = 25
    /// Grammar codes, domain codes and counts, open or closed (this device).
    @AppStorage("wordStudyDetails") private var details = false

    /// BDB's, LSJ's and the grammars' entries read for this page (LanguageViews.swift), and the
    /// entry or article a link in one opens.
    @State private var languageMemo = LanguageMemo()
    @State private var openedPage: OpenLibrary.Page?
    /// In a page's tab, a page or word opened here goes onto the tab's stack (Back on the Mac).
    @Environment(\.pagePush) private var pagePush
    /// The Mac's Library tab keeps its own stack, and a page's tab its own path: where a person's or
    /// place's chips push (`pushPage`, `pushRelated`).
    @Environment(\.libraryPushes) private var libraryPushes
    @Environment(\.pageTab) private var pageTab
    /// Another word a lexicon entry or a commentary names (its Greek as a link), opened within the study.
    @State private var openedWord: ReferenceData.Item?

    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if item.kind == .word {
                    ScrollView {
                        if let study = memo.study(item.id, model: model) {
                            wordPage(study)
                        } else {
                            Text("\(item.name.isEmpty ? item.id : item.name) isn’t in the word data on this device.")
                                .font(Theme.label).foregroundStyle(Theme.muted)
                                .padding(20)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .background(Theme.desk)
                } else {
                    List {
                        if let detail = model.reference.detail(item, order: model.bookOrder) { entitySections(detail) }
                    }
                    .scrollContentBackground(.hidden)
                    .background(Theme.desk)
                }
            }
            .onAppear {
                if let source = item.clippingSource {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { proxy.scrollTo("clipping-lexicon-" + source, anchor: .top) }
                }
                #if DEBUG
                if let target = DebugScene.scrollWordStudy {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(target, anchor: .top) }
                }
                #endif
            }
        }
        .navigationTitle(item.kind == .word ? "Word study" : item.name)
        .toolbar { ToolbarItem(placement: .confirmationAction) { SheetDone(action: close) } }
        .navigationDestination(item: $openedPage) { page in LibraryPageView(page: page, close: close) }
        .navigationDestination(item: $openedWord) { word in ReferencePage(item: word, close: close) }
    }

    /// The word study's data, worked out once per word (the renderings run to thousands of rows).
    @State private var memo = WordStudyMemo()

    /// A word study as a learning tool (decision 124, WordStudyPage): what the word means here and
    /// what it's getting at first, the word in this verse in plain words, the renderings of the Bible
    /// it was opened from (decision 122), its other meanings, where else it's used, words like it, and
    /// the lexicons, forms, books, clause and codes folded under Go deeper. Nothing is generated:
    /// every word and number shown comes from the data or PlainGrammar's fixed wording.
    @ViewBuilder private func wordPage(_ study: ReferenceData.WordStudy) -> some View {
        let here = wordHere(study)
        WordStudyPage(study: study, memo: memo, here: here,
                      commentaries: memo.commentaries(study, here: here, model: model),
                      inChapter: here == nil ? inChapter(study) : "",
                      close: close, open: { page in if let pagePush { pagePush.page(page) } else { openedPage = page } },
                      languageMemo: languageMemo, details: $details)
            // A Greek word in a lexicon's or a commentary's words opens its study here; a reference, the reader.
            .environment(\.openURL, OpenURLAction { url in
                if let word = CommentGreek.word(from: url) {
                    if word.strong.prefix(5) != study.strong.prefix(5) {
                        let item = ReferenceData.Item(kind: .word, id: word.strong, name: word.name)
                        if let pagePush { pagePush.word(item, nil) } else { openedWord = item }
                    }
                    return .handled
                }
                if let passage = VaultText.passage(from: url) {
                    close()
                    model.show(passage)
                    return .handled
                }
                return .systemAction
            })
    }

    /// With no word here: the chapter's verses that have it ("In Romans 8: verses 28, 29").
    private func inChapter(_ study: ReferenceData.WordStudy) -> String {
        let verses = passageContext(study).verses
        guard !verses.isEmpty else { return "" }
        return "In \(model.location.book == "Psalms" ? "Psalm" : model.location.book) \(model.location.chapter): "
            + (verses.count == 1 ? "verse " : "verses ") + verses.map { String($0) }.joined(separator: ", ")
    }

    /// Where the word stands in what's being read: the verse it was opened from (the word's place
    /// there when known), else its times in the selected verses. Nil when it's in neither.
    private func wordHere(_ study: ReferenceData.WordStudy) -> WordHere? {
        let key = study.strong.prefix(5)
        if let at = at ?? model.studyingAt {
            let words = model.reference.verseWords(book: at.book, chapter: at.chapter, start: max(1, at.verse), end: max(1, at.verse))
                .flatMap(\.words).filter { $0.verse == at.verse && $0.strong.prefix(5) == key }
            if let word = words.first(where: { $0.position == at.position }) ?? words.first {
                let label = (at.book == "Psalms" ? "Psalm" : at.book) + " \(at.chapter):\(at.verse == 0 ? "title" : String(at.verse))"
                return WordHere(label: label, at: at.keepingBible(forWordAt: word.position), occurrences: words, word: word,
                                english: model.openLibrary.bsbEnglish(study.strong, book: at.book, chapter: at.chapter, verse: max(1, at.verse),
                                                                      nth: words.firstIndex(of: word) ?? 0))
            }
        }
        let context = passageContext(study)
        guard let word = context.occurrences.first else { return nil }
        let at = WordAt(book: model.location.book, chapter: model.location.chapter, verse: word.verse, position: word.position,
                        bible: model.shownBible?.source.id)
        return WordHere(label: context.label, at: at, occurrences: context.occurrences, word: word,
                        english: model.openLibrary.bsbEnglish(study.strong, book: at.book, chapter: at.chapter, verse: max(1, word.verse)))
    }

    /// Where the word stands in what's being read: its occurrences in the selected verses, else
    /// the verses of the chapter showing that have it.
    private func passageContext(_ study: ReferenceData.WordStudy) -> (label: String, occurrences: [ReferenceData.Word], verses: [Int]) {
        let book = model.location.book, chapter = model.location.chapter
        let verses = study.places.filter { $0.book == book && $0.chapter == chapter }.map(\.verse)
        guard let s = model.selection, verses.contains(where: { $0 >= s.start && $0 <= s.end }) || (s.start == 1 && verses.contains(0)) else {
            return ("", [], verses)
        }
        let label = (book == "Psalms" ? "Psalm" : book) + " \(chapter):\(s.start)" + (s.end != s.start ? "–\(s.end)" : "")
        let words = model.reference.verseWords(book: book, chapter: chapter, start: s.start, end: s.end)
        return (label, WordMatch.occurrences(of: study.strong, in: words), verses)
    }

    @ViewBuilder private func entitySections(_ detail: ReferenceData.Detail) -> some View {
        // A place OpenBible.info knows shows every site proposed for it (Where it was), not
        // Theographic's one coordinate.
        let sited = item.kind == .place && !model.reference.geoPlaces(forPeoplePlace: item.id).isEmpty
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).font(Theme.display(28)).foregroundStyle(Theme.ink)
                ForEach(detail.lines.filter { !$0.isEmpty }, id: \.self) { PassageText(model.linked($0)).font(.callout).foregroundStyle(Theme.muted) }
                if !sited, let lat = detail.latitude, let lon = detail.longitude,
                   let url = URL(string: "https://maps.apple.com/?ll=\(lat),\(lon)&q=\(item.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")") {
                    Link("\(String(format: "%.3f", lat))°, \(String(format: "%.3f", lon))° · Open in Maps", destination: url).font(.caption)
                }
                if !sited, let lat = detail.latitude, let lon = detail.longitude {
                    AtlasMap(places: [Atlas.Place(id: item.id, name: item.name, lat: lat, lon: lon)], height: 200, span: 2, label: "Where \(item.name) was")
                }
                Text("Named in \(detail.places.count) verses").font(.callout.bold()).foregroundStyle(ContentKind.context.color)
            }
            .padding(.vertical, 4)
        }
        if item.kind == .place { WhereItWasSection(peoplePlace: item.id, name: item.name) }
        if item.kind != .event { ArticlesNamed(name: item.name, open: pushPage) }
        // Buttons, each opening its one page: as links, a tap on the iPad followed every chip of the row.
        ForEach(detail.groups, id: \.label) { group in
            Section(group.label) {
                FlowLayout {
                    ForEach(group.items) { other in
                        Button { pushRelated(other) } label: {
                            Text(other.name).font(.caption).foregroundStyle(ContentKind.context.color)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(ContentKind.context.wash))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("reference.related.\(other.kind.rawValue)." + other.id)
                    }
                }
            }
        }
        notesSection(detail.places, empty: "Nothing you’ve written is on a verse naming \(item.kind == .event ? "this event" : item.name) yet.")
        if !detail.description.isEmpty {
            Section("Easton’s Bible Dictionary") { NoteBody(text: detail.description, options: .prose) }
        }
        versesSection(detail.places)
        Section { Text(ReferenceData.peopleAttribution + " (1897, public domain).").font(.caption2).foregroundStyle(Theme.faint) }
    }

    /// A dictionary's article from a person's or place's page, onto the stack the page is in: a
    /// page's tab or the word study popup (`pagePush`), the Mac's Library tab, else this page's own
    /// push, as the word study's pages go (`wordPage`'s `open`).
    private func pushPage(_ page: OpenLibrary.Page) {
        if let pagePush { pagePush.page(page) }
        else if libraryPushes { model.pushLibrary(AnyHashable(page)) }
        else { openedPage = page }
    }

    /// A related person, place or event, onto the same stack. In a page's tab that is the tab's own
    /// path, as the chip's link went (`pagePush.word` there opens a word, or a look-up of its own).
    private func pushRelated(_ other: ReferenceData.Item) {
        if let pagePush {
            if pageTab.isEmpty { pagePush.word(other, nil) }
            else {
                model.pagePaths[pageTab, default: NavigationPath()].append(other)
                model.pageStacks[pageTab, default: []].append(AnyHashable(other))
            }
        } else if libraryPushes { model.pushLibrary(AnyHashable(other)) }
        else { openedWord = other }
    }

    private func notesSection(_ places: [ReferenceData.Place], empty: String) -> some View {
        let notes = model.notes(on: places)
        return Section("Your notes here (\(notes.count))") {
            if notes.isEmpty { Text(empty).font(.caption).foregroundStyle(Theme.muted) }
            ForEach(notes, id: \.uid) { note in
                Button {
                    close()
                    model.reveal(note)
                } label: { WordNoteCard(note: note) }
                .buttonStyle(.plain)
            }
        }
    }

    private func versesSection(_ places: [ReferenceData.Place]) -> some View {
        Section("Verses (\(places.count))") {
            ForEach(places.prefix(shown)) { p in
                Button {
                    close()
                    model.show(PassageRef(book: p.book, chapter: p.chapter, verse: max(1, p.verse)))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(p.book) \(p.chapter):\(p.verse == 0 ? "title" : String(p.verse))" + (p.detail.isEmpty ? "" : " · \(p.detail)"))
                            .font(.caption.bold()).foregroundStyle(ContentKind.crossReference.color)
                        if let text = model.library.verseText(p.book, p.chapter, max(1, p.verse)) {
                            Text(text).font(Theme.display(14)).foregroundStyle(Theme.ink)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if places.count > shown {
                Button("Show \(min(25, places.count - shown)) more") { shown += 25 }
                    .buttonStyle(.borderless)
            }
        }
    }
}
