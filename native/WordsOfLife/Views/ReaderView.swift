import SwiftUI

/// The chapter, with exact-word selection, on its page (the redesign the author chose, decision 80;
/// docs/redesign.md › The reader page): the page stands as a card on the window; its head has the
/// chapter's name (the passage picker), ‹ › for chapters, the chapter map and which Bible; the map
/// goes down the page's left instead when he chooses and the page has room (ChapterMap.swift); the
/// glosses stand beside the verses (MarginGlosses.swift). Selected words get a bar: a note, writing
/// by hand, the word study, cross references, copy, memorize, the highlight colours.
struct ReaderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.columnsCollapsed) private var collapsed
    /// Beside a book in the reader (ReadingPane): no toolbar or commentary of its own.
    var embedded = false

    /// The reader's size: the commentary goes beside the text when both fit, else below it (ReaderLayout).
    @State private var room = CGSize(width: 900, height: 800)
    /// The page has been offered a real width once (`page`): until then it isn't laid out.
    @State private var pageHasWidth = false
    /// The verses on screen, for the chapter map. Only the map reads it, so reading on redraws it alone.
    @State private var visible = ReaderVisible()
    @State private var maps = ChapterMapCache()
    @State private var glosses = GlossStore()
    @State private var showingClippings = false
    /// The head's title and arrows grow with the reader's chosen text size (W1-62), never past half
    /// as big again (the title shrinks to fit before anything else gives).
    @ScaledMetric(relativeTo: .title) private var headScale: CGFloat = 1
    /// The chapter's last line is in view: the card at its end shows (W1-75).
    @State private var atChapterEnd = false
    /// The chapter's end card and its unanchored marks' count, kept per study revision (lane speed-audit).
    @State private var endMemo = RevisionMemo<ReaderNavigation.EndCard>()
    // w1-frontdoor: the iPhone end card's Respond in prayer… sheet, held here, where it outlives the card.
    @State private var endCardPrayer: StudyMethodControls.ResponseTarget?
    @State private var unanchoredMemo = RevisionMemo<Int>()
    @AppStorage(Labs.askMyNotesKey, store: AppModel.viewDefaults) private var askMyNotes = false
    /// Where a reference goes from here, and a window of its own (PassageLinkRoot).
    @Environment(\.passageLinks) private var passageLinks
    /// Reader options › Chapter map (On top, Down the side, Off) and Glosses beside the verses:
    /// this device's choices.
    @AppStorage("chapterMap") private var chapterMap = ChapterMapMode.top.rawValue
    @AppStorage("marginGlosses") private var marginGlosses = true
    /// Reader options › Key word of each verse (the word a verse turns on among the glosses).
    @AppStorage("marginKeyWords") private var marginKeyWords = GlossLayout.keyWordsByDefault
    /// Reader options › Apple Pencil writes on the text (ScriptureInkView.swift): this device's choice.
    @AppStorage(ScriptureInks.pencilKey, store: AppModel.viewDefaults) private var pencilWrites = true
    /// Reader options › Writing margin: the lane at the text's right (PageWritingViews.swift).
    @AppStorage(MarginLane.key, store: AppModel.viewDefaults) private var writingMargin = MarginLane.note.rawValue
    /// Lock to the Text (lane side-margins): the page stays with the text centred, not moving sideways.
    @AppStorage(MarginLane.lockKey, store: AppModel.viewDefaults) private var lockedToText = false
    /// The Bible's page is its tile's front (decision 118): behind another tab, or kept built after
    /// its tab closed, its scrolling and resizing neither lead linked works nor move Back's place.
    @Environment(\.tileFront) private var tileFront
    @State private var hiddenLayout = KeptWhileHidden<(key: String, layout: ChapterLayout)>()
    @State private var hiddenWriting = KeptWhileHidden<PageWritingSpec?>()
    /// The tiles' room is upright: on the iPad the column beside the text goes below it.
    @Environment(\.tilesUpright) private var tilesUpright
    @Environment(\.tileSlim) private var tileSlim

    /// The commentary has a place on every device: beside the text, or below it.
    private var besideFits: Bool { model.openLibrary.kinds.contains("commentary") }

    /// Whether the column beside the text shows (beside it or below), from the model as it is now:
    /// a tapped word goes to its top then (decision 108). His own handwriting or a sermon's outline
    /// shows even where no commentary has arrived yet. The iPhone's only: on the Mac and the iPad
    /// what it held are tabs in the tiles (lane Every tab, E3; App/ColumnTabs.swift).
    static func besideShows(_ model: AppModel, embedded: Bool) -> Bool {
        guard !embedded, model.chapter != nil, !AppModel.columnsAreTabs else { return false }
        return (model.openLibrary.kinds.contains("commentary") || model.besideColumns.contains(where: OutlineColumn.isPersonal))
            && model.besideOpen
    }

    /// The iPad and iPhone, where the page keeps to reading and writing (decision 105): the
    /// study tools are in the notes column and the Pen named.
    static var touch: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    /// The text view's least margin each side (ChapterTextView's QuotingTextView).
    #if os(macOS)
    static let side: CGFloat = 28
    #else
    static let side: CGFloat = 22
    #endif
    /// The page as a card on the window: its gap from the window's edges, and its corners.
    static let cardInset: CGFloat = 8
    static let cardRadius: CGFloat = 12

    /// The map as chosen (beside a book, never down the side).
    private var mapChoice: ChapterMapMode {
        let chosen = PageChoices.map(chapterMap)
        return embedded && chosen == .side ? .top : chosen
    }

    /// What the page shows beside the text, by its room and the choices (PageRoom).
    private func pagePlan(width: CGFloat, map: ChapterMapMode? = nil) -> PageRoom.Plan {
        PageRoom.plan(pageWidth: width, side: Self.side, measure: ReadingLook.shared.style.measure(for: model.scriptureFontSize),
                      map: map ?? mapChoice, glosses: !embedded && PageChoices.glosses(marginGlosses),
                      // While the facing page is beside the text the lane is off and its written sections
                      // show in the glosses' column (the ✎ ticks are still to do; docs/lanes/laneA-facing-page.md).
                      // The iPhone keeps them off (lane side-margins): its page would always be wider than the
                      // screen, and a sideways drag would fight the swipe between reading tabs.
                      lane: embedded || Device.isPhone ? .off : MarginLane.chosen(writingMargin),
                      narrow: ReadingStyle.Measure.narrow.ems.map { ($0 * model.scriptureFontSize).rounded() })
    }

    var body: some View {
        // A mark of the launch (LaunchPhases.swift): the reader's first body. One ask of its table from then on.
        let _ = LaunchPhases.mark(.reader)
        let beside = Self.besideShows(model, embedded: embedded)
        // Books linked to the Bible follow the verse at the top, as the commentary does (a column's
        // commentary or Every work in a tab too).
        let follows = beside || !model.linkedBooksShowing.isEmpty || (!embedded && model.linkedColumnShowing)
        // Below the text where there isn't room beside it, where "The Bible and One Below" put it, or
        // on the iPad held upright (as before tiles; the Mac and the iPhone go by width).
        let below = ReaderLayout.below(readerWidth: room.width, chosen: beside && model.besideBelow,
                                       upright: !Device.isPhone && Self.touch && tilesUpright)
        // One layout whichever way, so the chapter's text isn't made afresh (losing its place)
        // when the commentary opens, closes or moves.
        let stack = below ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        stack {
            // Below the text, the selection's bar is the commentary's top (decision 93).
            page(beside: beside, follows: follows, docks: beside && below)
            if beside { CommentaryBeside(room: room, below: below) }
        }
        // The room the reader is given, never what the page and the column beside it ask for
        // (`room` decides what goes beside or below; the drawing box once hung measuring its own
        // rows, docs/native-plan.md decision 11).
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        // The window's colour round the page (beside a book, the book's column has its own); under a
        // binding with a cover, the cover (lane Olive, O4: the Bible's page lies on it).
        .background(embedded ? AnyShapeStyle(Color.clear) : AnyShapeStyle(Theme.band))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .onChange(of: model.location.book) { model.openNote = nil; model.wordBeside = nil }
        .onChange(of: model.location.chapter) { model.openNote = nil; model.wordBeside = nil }
    }

    // MARK: The page

    /// The page: ivory (or candlelit), standing as a card with a hairline edge on the window.
    private func page(beside: Bool, follows: Bool, docks: Bool) -> some View {
        // On the iPhone the page is the screen, edge to edge (docs/lanes/iphone-shell.md).
        let flat = embedded || Device.isPhone
        let shape = RoundedRectangle(cornerRadius: flat ? 0 : Self.cardRadius, style: .continuous)
        return GeometryReader { geometry in
            // The window's first pass offers the page no width: laid out then, the chapter was
            // built for a page 1 point wide (the room under verses for leaves follows the width)
            // and at once again for the real one, a second build in the launch (lane N3's gate,
            // 2026-10-31). Only before the first real width; a page narrowed later stays built.
            if pageHasWidth || geometry.size.width > 2 * Self.side {
                let plan = pagePlan(width: geometry.size.width)
                AnyView(pageContent(beside: beside, follows: follows, docks: docks, plan: plan, width: geometry.size.width)
                    .background(Theme.page)
                    .clipShape(shape)
                    .overlay {
                        if !flat { shape.strokeBorder(Theme.pageEdge, lineWidth: 1) }
                    }
                    // Measure this page directly: a deferred geometry callback could leave the
                    // text using another width after a split-column resize.
                    // Held while the page is hidden behind its tile's front, run once when it comes forward
                    // (a save loaded a hidden page's glosses again, lane speed-audit-12); the key isn't
                    // worked out then, so the hidden page doesn't follow the study's revision through it.
                    .frontTask(id: tileFront && plan.glosses && model.chapter != nil ? glossKey : "") {
                        if plan.glosses { await glosses.load(model, key: glossKey, keyWords: PageChoices.keyWords(marginKeyWords)) }
                    }
                    .onAppear {
                        pageHasWidth = true
                        TimingLog.firstContent()
                        #if DEBUG
                        SpeedMeter.firstContentCommitted()
                        #endif
                    })
            } else {
                AnyView(Theme.page.clipShape(shape))
            }
        }
        .padding(flat ? 0 : Self.cardInset)
    }

    /// What the glosses depend on: the chapter, the study, the commentary beside the text, the key words' switch.
    private var glossKey: String {
        guard let chapter = model.chapter else { return "" }
        return "\(chapter.book) \(chapter.chapter)#\(model.historyMode.key)#\(model.revision)#\(chapter.sha256.prefix(12))#" + model.besideColumns.joined(separator: ",") + "#" + (AppModel.viewDefaults.string(forKey: "nativeCommentary") ?? "")
            + (PageChoices.keyWords(marginKeyWords) ? "#k" : "")
    }

    private func pageContent(beside: Bool, follows: Bool, docks: Bool, plan: PageRoom.Plan, width: CGFloat) -> some View {
        return VStack(spacing: 0) {
            if let chapter = model.chapter {
                let map = maps.data(model)
                header(plan, map: map, pageWidth: width)
                if !embedded { BibleHistoryBar() }
                // The sermon you're in, while the drawing box isn't open (SermonCapture.swift).
                // In a slim tile the head's Sermon button says it and holds the rest (lane tiles-slim).
                if !embedded, model.historyIsNow, !tileSlim { SermonReaderBar() }
                // The sermon you're in, while the drawing box isn't open (SermonCapture.swift).
                // The note written into, one line under it (NoteStrip.swift, lane Tidy strips).
                // Beside the iPad's drawing box (the strip above hides): the sermon's passage, one tap
                // back to it (SermonNotebook.swift), where it stood over the chapter beside the box.
                // Not the Mac's (its box is a sheet) nor the iPhone's (its chapter panel has its own).
                if !embedded, AppModel.boxBesideWrites(model.drawing), !Device.isPhone { AnyView(SermonBesideSlot()) }
                // Ink mode's colours, eraser, Undo and Done (ScriptureInkView.swift).
                // On the iPhone it serves the book in the column below too, which has no bar (lane Pen on books).
                if !embedded, model.scriptureInk.active { ScriptureInkBar(also: model.booksBelowTheBible) }
                // Non-destructive inductive lenses bar (Wave 2, InductiveLensBar.swift).
                if !embedded, !model.activeLenses.isEmpty { InductiveLensBar() }
                // A newcomer's tips, one at a time and once each (FirstUseViews.swift).
                // Or, while it's being walked through, Try one verse (WalkthroughViews.swift).
                if !embedded {
                    if model.walkthrough != nil { WalkthroughCard() } else { ReaderTips() }
                    // While the walkthrough shows them, the three as its row. // w1-studies: else on a
                    // wide Mac page Study tools is a row under the head (once the Respond row); a narrow
                    // page, the iPad and the iPhone have it as a button in the head (StudyToolsMenu).
                    if model.walkthrough != nil {
                        StudyMethodControls().padding(.horizontal, Self.side).padding(.vertical, 6)
                    } else if !Self.condensed(width) && !Self.touch {
                        StudyToolsMenu(style: .row).padding(.horizontal, Self.side).padding(.vertical, 6)
                    }
                }
                HStack(alignment: .top, spacing: 0) {
                    // The chapter thread down the page's left (Lectern's), when chosen and there's room.
                    if plan.map == .side {
                        ChapterThread(data: map, visible: visible, current: model.selection?.start,
                                      go: { model.goToVerse($0) }, toTop: { chapterMap = ChapterMapMode.top.rawValue })
                    }
                    chapterText(chapter, beside: beside, follows: follows, plan: plan, ribbon: model.showsRibbon(pageWidth: width))
                        .frame(maxWidth: plan.textWidth ?? .infinity)
                }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .top) {
                    if let hud = model.scriptureInkHud, !model.scriptureInk.active {
                        Label(hud.label, systemImage: hud.label == "Eraser" ? "eraser" : (hud.label == "Highlighter" ? "highlighter" : "pencil.tip"))
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.rule, lineWidth: 0.5))
                            .padding(.top, 10)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                            .task(id: hud.id) {
                                try? await Task.sleep(for: .milliseconds(1100))
                                guard !Task.isCancelled, model.scriptureInkHud?.id == hud.id else { return }
                                withAnimation(.easeOut(duration: 0.2)) { model.scriptureInkHud = nil }
                            }
                    }
                }
                // The way on at the chapter's end (decision 3a): over the room the text keeps under its
                // last line. Not while the Pen is out (it would cover writing at a short chapter's foot)
                // or words are selected (their bar is at the foot).
                .overlay(alignment: .bottom) {
                    if !embedded, model.historyIsNow, atChapterEnd, !model.scriptureInk.active, model.selection == nil, model.walkthrough == nil {
                        // Worked out once per study revision, day and place (it asked the study at every redraw; lane speed-audit).
                        let card = endMemo.value(for: "\(model.revision)|\(model.today)|\(model.location)") { model.endCard() }
                        if card.shows { ChapterEndCard(card: card, praying: $endCardPrayer) }
                    }
                }
                // w1-frontdoor: the card goes as the page scrolls; its prayer sheet stays with the reader.
                .sheet(item: $endCardPrayer) { StudyResponseSheet(anchor: $0.anchor, purpose: $0.purpose) }
                // A chapter's restore entry belongs to its page, including Bible tiles and
                // readers beside books, which use the embedded layout on every device.
                RemovedLeaves(book: chapter.book, chapter: chapter.chapter)
                if !embedded, atChapterEnd, let own = model.unanchoredChapter {
                    // Counted once per study revision and chapter (it fetched the marks at every redraw; lane speed-audit).
                    let count = unanchoredMemo.value(for: "\(model.revision)|\(model.inkRevision)|\(own.book)|\(own.chapter)") {
                        model.unanchoredMarks(in: own).count
                    }
                    if count > 0 {
                        Button("\(count) unanchored \(count == 1 ? "mark" : "marks")") { model.showUnanchoredMarks() }
                            .buttonStyle(.borderless).font(Theme.small).foregroundStyle(Theme.muted)
                            .accessibilityIdentifier("unanchored.open").padding(.vertical, 4)
                    }
                }
                // English order on a narrow page: a verse at a time under the text (InterlinearViews.swift).
                if model.showsRibbon(pageWidth: width) { InterlinearRibbon(visible: visible) }
                if let open = model.openNote { NasbNoteCard(open: open) }
                if model.selection != nil, model.surface == nil, !docks { SelectionBar() }
                // The chapter read aloud (AudioViews.swift): the Bible's bar sits under the chapter; a book
                // page's or a sermon recording's at the window's foot (RootView).
                if !embedded, model.listening, AudioPlayer.shared.sermonSource == nil, !AudioPlayer.shared.readsPage { ChapterAudioBar() }
            } else {
                #if os(iOS)
                if !embedded {
                    HStack {
                        Spacer(minLength: 0)
                        readerMoreMenu()
                    }
                    .padding(.horizontal, Self.side).padding(.vertical, 8)
                }
                #endif
                EmptyLibraryView()
            }
        }
    }

    private func chapterText(_ chapter: Library.Chapter, beside: Bool, follows: Bool, plan: PageRoom.Plan, ribbon: Bool = false) -> some View {
        let palette = ReadingPalette.of(scheme)
        // Verse numbers the column has a note on are marked, as on the web.
        // Beside the Study lane the text is set smaller (PageRoom.textSize), from the plan.
        // While the page is hidden behind its tile's front, what it last laid out for this chapter (a save
        // worked out the text's inputs again for a page nobody sees, lane speed-audit-12).
        let laid = hiddenLayout.value(front: tileFront, key: "\(chapter.book) \(chapter.chapter)#\(chapter.sha256.prefix(12))#\(scheme == .dark)#\(ribbon)#\(beside)#\(plan)") {
            model.layout(chapter, dark: scheme == .dark, covered: beside ? model.besideCovered() : [], ribbon: ribbon, plan: plan)
        }
        let visible = visible
        let front = tileFront
        return ChapterTextView(layout: laid.layout, key: laid.key,
                               reveal: model.selection.flatMap { laid.layout.range(of: $0) }, revealToken: model.revealToken,
                               deselectToken: model.deselectToken,
                               scrollTo: model.bibleScrollVerse.flatMap { laid.layout.verseRanges[$0] },
                               scrollToken: model.bibleScrollToken,
                               // The verses on screen: the chapter map's outline, and the verse the
                               // column beside and linked books follow.
                               onVisible: { first, last in
                                   if visible.first != first || visible.last != last {
                                       visible.first = first
                                       visible.last = last
                                   }
                                   if follows && front { following(first, last) }
                                   // Read aloud's following judges by the verses on screen (lane read-aloud).
                                   if front { model.spokenBibleScreen = (model.location.book, model.location.chapter, first...max(first, last)) }
                               },
                               // The line at the top, kept with Back's entries and gone back to (idea 65).
                               onSpot: { if front { model.readerScrolled(to: $0) } },
                               spot: model.bibleSpot, spotToken: model.bibleSpotToken,
                               // ← → and Space in the scrolling reader (decision 4a), the Bible's page in
                               // front only; they rest beside the drawing box and under the word study popup.
                               turnChapter: embedded || !front ? nil : { model.go($0) },
                               keysRest: !front || model.drawing != nil || model.wordStudyPopup != nil,
                               isFront: front,
                               endRoom: embedded ? 0 : ChapterEndCard.room,
                               onEnd: embedded ? nil : { end in if atChapterEnd != end { atChapterEnd = end } },
                               onSelect: { s in
                                   ChapterTextUpdate.reports += 1
                                   // Reported from inside the text view's own update (new text, a range
                                   // kept or put back): set on the next turn, and only if it's still the
                                   // latest report and nothing has set the selection since (a reveal, a
                                   // tap, the model). Set inside it, live views beside the iPad's drawing
                                   // box made an AttributeGraph cycle that hung the app (lane S1).
                                   if ChapterTextUpdate.inside {
                                       let report = ChapterTextUpdate.reports, was = model.selection
                                       DispatchQueue.main.async {
                                           guard ChapterTextUpdate.reports == report, model.selection == was else { return }
                                           model.selection = s
                                           if s != nil { model.surface = nil }
                                       }
                                       return
                                   }
                                   model.selection = s
                                   if s != nil { model.surface = nil }
                               },
                               onTarget: { model.open($0) },
                               onVerse: { n, extend in
                                   // Done what its tip teaches: the tip goes for good.
                                   Hints.shared.done(.verseNumbers)
                                   model.selectVerse(n, extend: extend)
                               },
                               onKey: { key in
                                   model.surface = nil
                                   if key == "h", model.selection != nil { model.repeatLastStyle() }
                                   if key == "undo" { model.undoHighlight() }
                               },
                               onCopy: {
                                   model.surface = nil
                                   return model.copySelection()
                               },
                               undoesHighlights: model.drawing == nil && model.canUndoHighlight,
                               onDrag: { model.quote(for: $0) },
                               // The selected verses' whole Greek or Hebrew under them, first in their menu
                               // (Interlinear.swift), then the words' (WordStudyModel.swift), then their
                               // clause outline (SyntaxViews.swift).
                               wordMenu: { model.historyVerseMenu(for: $0) + model.greekUnderMenu(for: $0) + model.roomMenu(for: $0) + model.crossReferenceMenu(for: $0) + model.wordMenu(for: $0) + model.clauseMenu(for: $0) + model.leafMenu(for: $0) },
                               // Ink on the words (ScriptureInkView.swift; idea 23).
                               // (On NASB95's letters, so not on another Bible's page.)
                               ink: embedded || model.showsOtherBible ? nil : model.inkOnChapter(dark: scheme == .dark, pencil: pencilWrites),
                               // The page this handler was made for: a stroke handed off after the page
                               // turned (the text view waits for it) is kept where it was drawn.
                               onInk: { [drawnOn = model.inkPlace] in model.ink($0, drawnOn: drawnOn) },
                               onKeepInk: { [drawnOn = model.inkPlace] in model.keepInk($0, drawnOn: drawnOn) },
                               measure: plan.lane == .note ? plan.measure : ReadingLook.shared.style.measure(for: model.scriptureFontSize),
                               tint: palette.platform(palette.accent),
                               // The glosses beside the verses, in the text's right margin (MarginGlosses.swift),
                               // in the writing lane when it shows (PageWritingViews.swift).
                               margin: PageLaneMargin.margin(plan.glosses ? glossMargin(chapter) : nil, plan: plan, locked: lockedToText),
                               // The bracket over the note written into (NoteBracketLayer.swift).
                               bracket: embedded || model.showsOtherBible || !model.historyIsNow ? nil : model.noteBracket,
                               writing: embedded ? nil : hiddenWriting.value(front: tileFront, key: laid.key) { model.pageWritingSpec(plan: plan, dark: scheme == .dark) },
                               // One tap on a word (NASB95's, or another Bible's on the page): the Greek or
                               // Hebrew behind it (WordCard.swift), at the top of the column beside the text
                               // while it shows (decision 108).
                               wordCard: { [model, embedded] spot, controls in
                                   guard let info = model.wordCard(spot) else { return nil }
                                   if model.wordsBeside, Self.besideShows(model, embedded: embedded) {
                                       model.wordBeside = WordBeside(info: info, controls: controls)
                                       return .beside
                                   }
                                   // The word's tab, while it shows (Mac and iPad): it follows each tap.
                                   // Hidden by Hide Other Tiles, the card shows here instead, and the
                                   // other tiles stay hidden (lane Write on the Bible); so too while its
                                   // tile is folded away for room (`wordTabShows`, lane old-findings).
                                   if model.wordsBeside, AppModel.columnsAreTabs, !embedded, model.wordTabShows {
                                       model.wordBeside.map { $0.controls.close() }
                                       model.wordBeside = WordBeside(info: info, controls: controls)
                                       model.openWordTab()
                                       return .beside
                                   }
                                   return .card(AnyView(WordCard(info: info, controls: controls).environment(model)))
                               })
    }

    /// The glosses for the text view's margin: the chapter's own (never another chapter's while
    /// its are gathered); a click opens one in the study column.
    private func glossMargin(_ chapter: Library.Chapter) -> ChapterMargin {
        let name = "\(chapter.book) \(chapter.chapter)"
        let model = model, toNotes = collapsed
        let selected = model.selection.map { min($0.start, $0.end)...max($0.start, $0.end) }
        return MarginGlosses.margin(glosses.glosses(for: name), chapter: chapter.chapter, selected: selected,
                                    key: "\(name)#\(glosses.version)", open: { gloss in
            // After the text view's own handling of the click (on the iPad a tap clears its selection).
            DispatchQueue.main.async { model.openGloss(gloss, toNotes: toNotes) }
        })
    }

    /// "Previous chapter: Romans 7" (with its key on the Mac), for the arrows' tip and VoiceOver.
    private func chapterStep(_ offset: Int, key: Bool = false) -> String {
        let word = offset < 0 ? "Previous chapter" : "Next chapter"
        let to = model.neighbour(offset).map { ": \($0.book) \($0.chapter)" } ?? ""
        #if os(macOS)
        return word + to + (key ? (offset < 0 ? " (⌘[)" : " (⌘])") : "")
        #else
        return word + to
        #endif
    }

    /// The verse the column follows: the selection while it's on screen, else the first verse at the top.
    private func following(_ first: Int, _ last: Int) {
        let verse = model.selection.map { $0.start >= first && $0.start <= last ? $0.start : first } ?? first
        if model.readingVerse != verse { model.readingVerse = verse }
        model.bibleRead(verse: verse)
    }

    // MARK: The page's head

    /// A page narrower than this has the condensed head (decision 93, the layout the author approved
    /// on 2026-10-15): one row (the name, ‹ ›, Back, the Bible, Respond, More), the chapter map as
    /// a thin line under it, and Respond's three in a menu, so the text starts higher. Decided by
    /// the width the page is given, never by what the head holds.
    static func condensed(_ pageWidth: CGFloat) -> Bool {
        #if os(iOS)
        pageWidth < 760
        #else
        pageWidth < 620
        #endif
    }

    /// The chapter's name (the passage picker, ⌘K), ‹ ›, the chapter strip and which Bible, over the
    /// text's measure (and the glosses and the thread beside it), so the head starts where the
    /// lines do in a wide window. Narrow, the strip goes under the name.
    private func header(_ plan: PageRoom.Plan, map: ChapterMapData, pageWidth: CGFloat) -> some View {
        let measure = plan.lane == .note ? plan.measure : ReadingLook.shared.style.measure(for: model.scriptureFontSize)
        // With the margins on, the head spans the text alone: the margins lie either side, past the tile
        // where it's narrow (lane side-margins).
        let gutter = plan.lane == .note ? 0 : plan.gutter
        let text = plan.textWidth ?? measure.map { $0 + gutter + 2 * Self.side } ?? .infinity
        let width = plan.map == .side ? PageRoom.threadWidth + text : text
        let condensed = !embedded && Self.condensed(pageWidth)
        let slim = tileSlim && !embedded && !condensed
        return Group {
            if slim {
                slimHeader(plan, map: map, pageWidth: pageWidth)
            } else {
            #if os(iOS)
            if condensed {
                condensedHeader(plan, map: map, pageWidth: pageWidth)
            } else if !embedded {
                // The page head stays above the scrolling text. More gets its own place here,
                // outside the system toolbar's item/overflow budget in a split reader.
                HStack(alignment: .top, spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        AnyView(HStack(alignment: .center, spacing: 10) {
                            title
                            steps
                            if plan.map == .top {
                                strip(map, pageWidth: pageWidth).frame(minWidth: 120, maxWidth: .infinity)
                            } else {
                                Spacer(minLength: 8)
                            }
                            backButton
                            forwardButton(.full)
                            bible
                        })
                        AnyView(VStack(alignment: .leading, spacing: 6) {
                            title
                            HStack(alignment: .center, spacing: 10) {
                                steps
                                backButton
                                forwardButton(.full)
                                Spacer(minLength: 8)
                                bible
                            }
                            if plan.map == .top { strip(map, pageWidth: pageWidth) }
                        })
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
                    // With Button names on, the names go before the title would (W1-74).
                    headTools.environment(\.toolbarNames, Self.namesFit(pageWidth))
                    // One menu/presenter across fitting layouts and rotations, with reserved space.
                    readerMoreMenu()
                }
            } else {
                standardHeader(plan, map: map, pageWidth: pageWidth)
            }
            #else
            standardHeader(plan, map: map, pageWidth: pageWidth)
            #endif
            }
        }
        .padding(.horizontal, slim ? 14 : condensed ? Self.side - 8 : Self.side)
        .padding(.top, slim ? 0 : condensed ? 4 : 14)
        .padding(.bottom, slim ? 0 : condensed ? 4 : 8)
        .frame(maxWidth: slim ? .infinity : width)
        .frame(maxWidth: .infinity)
        // Another Bible on the page: where what's made on it goes (W1-47), one quiet row.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !embedded, model.showsOtherBible, let other = model.chosenBible {
                Text("\(other.short) · highlights and notes go on \(StudyBible.id)’s verses")
                    .font(Theme.small).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, condensed ? Self.side - 8 : Self.side)
                    .padding(.bottom, 4)
                    .accessibilityIdentifier("reader.otherBibleLimits")
            }
        }
        .overlay(alignment: .bottom) {
            if !embedded { Rectangle().fill(Theme.rule).frame(height: 0.5) }
        }
        // Reader options' panel, from Aa wherever it is (the head's own button, ⋯ on the iPhone):
        // on the head itself, which every layout keeps, not on the Bible's chip, which a narrow
        // head drops (W1-47).
        .modifier(ReaderOptionsPresenter(on: !embedded))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader.head")
    }

    /// Button names fit beside the head's title, ‹ › and the Bible's chip only on a page this wide.
    static func namesFit(_ pageWidth: CGFloat) -> Bool { pageWidth >= 1180 }

    /// The condensed head (`condensed(_:)`): as much as fits on its one row, Back shortening to
    /// "Job 28" and then to its arrow before the Bible's chip goes; the map a thin line under it.
    private func condensedHeader(_ plan: PageRoom.Plan, map: ChapterMapData, pageWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 4) {
                // ‹ › never go (W1-74: both tours lost the next chapter when they did): Back's words,
                // then the Bible's chip go first (its tab's menu and Reader options still switch the
                // Bible), and the chapter's name shrinks to fit before anything else.
                ViewThatFits(in: .horizontal) {
                    AnyView(HStack(alignment: .center, spacing: 8) {
                        title(24)
                        steps
                        Spacer(minLength: 4)
                        backButton(.short)
                        forwardButton(.icon)
                        bible
                    })
                    AnyView(HStack(alignment: .center, spacing: 4) {
                        title(22)
                        steps
                        Spacer(minLength: 2)
                        backButton(.icon)
                        forwardButton(.icon)
                        bible
                    })
                    // The narrowest (a three-tile window, the iPhone with Back showing): the name,
                    // ‹ › and Back (a finger keeps Back longest: after a link's Open it's the way home).
                    AnyView(HStack(alignment: .center, spacing: 4) {
                        title(18)
                        steps
                        Spacer(minLength: 2)
                        backButton(.icon)
                        forwardButton(.icon)
                    })
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                // w1-studies: Study tools in the condensed head: the Mac's (once the hands menu) and the
                // iPhone's, before ⋯ (the iPad's is in headToolsCompact).
                if !embedded, model.walkthrough == nil, !Self.touch || Device.isPhone {
                    StudyToolsMenu(style: .head).environment(\.toolbarNames, false)
                }
                headToolsCompact(studyTools: Self.studyToolsFit(pageWidth))
                #if os(iOS)
                // One menu/presenter across fitting layouts and rotations, with reserved space.
                if !embedded { readerMoreMenu(condensed: true) }
                #endif
            }
            if plan.map == .top { strip(map, pageWidth: pageWidth, compact: true).padding(.horizontal, 8) }
        }
    }

    @ViewBuilder private func standardHeader(_ plan: PageRoom.Plan, map: ChapterMapData, pageWidth: CGFloat) -> some View {
        if Self.condensed(pageWidth) {
            condensedHeader(plan, map: map, pageWidth: pageWidth)
        } else {
            // The title never slides off (W1-74, seen on the Mac with Button names on): the names go,
            // then Back's and Forward's words, then the strip and the tools take a second row.
            ViewThatFits(in: .horizontal) {
                AnyView(HStack(alignment: .center, spacing: 10) {
                    title
                    steps
                    if plan.map == .top {
                        strip(map, pageWidth: pageWidth).frame(minWidth: 120, maxWidth: .infinity)
                    } else {
                        Spacer(minLength: 8)
                    }
                    backButton
                    forwardButton(.full)
                    bible
                    headTools.environment(\.toolbarNames, Self.namesFit(pageWidth))
                })
                AnyView(HStack(alignment: .center, spacing: 10) {
                    title
                    steps
                    if plan.map == .top {
                        strip(map, pageWidth: pageWidth).frame(minWidth: 120, maxWidth: .infinity)
                    } else {
                        Spacer(minLength: 8)
                    }
                    backButton(.icon)
                    forwardButton(.icon)
                    bible
                    headTools.environment(\.toolbarNames, false)
                })
                AnyView(VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 10) {
                        title
                        steps
                        Spacer(minLength: 8)
                        backButton(.icon)
                        forwardButton(.icon)
                        bible
                    }
                    HStack(alignment: .center, spacing: 10) {
                        if plan.map == .top { strip(map, pageWidth: pageWidth).frame(minWidth: 120, maxWidth: .infinity) } else { Spacer(minLength: 0) }
                        headTools.environment(\.toolbarNames, false)
                    }
                })
            }
            .frame(minWidth: 0, maxWidth: .infinity)
        }
    }

    /// A slim tile's head (Tiles.slim, lane tiles-slim): always one row, however Back and Forward stand, with the
    /// chapter's map inline. As much as fits: Back's place, then its arrow; the map narrower; then the Bible's chip.
    private func slimHeader(_ plan: PageRoom.Plan, map: ChapterMapData, pageWidth: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                AnyView(HStack(alignment: .center, spacing: 10) {
                    title(18)
                    steps
                    backButton(.place)
                    forwardButton(.icon)
                    slimMap(plan, map: map, pageWidth: pageWidth, least: 120)
                    bible
                })
                AnyView(HStack(alignment: .center, spacing: 6) {
                    title(18)
                    steps
                    backButton(.icon)
                    forwardButton(.icon)
                    slimMap(plan, map: map, pageWidth: pageWidth, least: 60)
                    bible
                })
                AnyView(HStack(alignment: .center, spacing: 4) {
                    title(16)
                    steps
                    backButton(.icon)
                    forwardButton(.icon)
                    slimMap(plan, map: map, pageWidth: pageWidth, least: 36)
                })
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            headTools.environment(\.toolbarNames, Self.namesFit(pageWidth))
            #if os(iOS)
            readerMoreMenu()
            #endif
        }
        .frame(height: 40)
    }

    /// The chapter's map on the slim head's row, or the row's room where it's down the side.
    @ViewBuilder private func slimMap(_ plan: PageRoom.Plan, map: ChapterMapData, pageWidth: CGFloat, least: CGFloat) -> some View {
        if plan.map == .top {
            strip(map, pageWidth: pageWidth, compact: true, slim: true).frame(minWidth: least, maxWidth: .infinity)
        } else {
            Spacer(minLength: 4)
        }
    }

    /// The toolbar's buttons in the page's head (decision 118: the window has no toolbar row; the
    /// head's ‹ › and the strips' + do what its chapter arrows and Library did).
    @ViewBuilder private var headTools: some View {
        // (The iPhone's are in its ⋯, phoneBarActions.)
        if !embedded, !Device.isPhone {
            HStack(spacing: 10) {
                SermonButton()
                // (Read Together's People agreements: Prayer's ⋯ since lane prayer-plain, W1-54.)
                bookmarkButton
                inkButton
                ListenButton()
                #if os(iOS)
                // w1-studies: Study tools in the iPad's head (S18; the Mac's is the row under the head).
                if model.walkthrough == nil { StudyToolsMenu(style: .head) }
                #endif
                ReaderOptionsMenu()
                commentaryButton
                #if os(macOS)
                ClippingsShelfButton()
                #endif
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.accent)
            .fixedSize()
        }
    }

    /// The iPad's condensed head has room for Study tools beside the chapter's name only on a page
    /// this wide. Narrower (a 375-point window, three tiles side by side) its fixed tools pushed the
    /// name under 25 points and off the page's left edge (the w1-wave gate, 2026-11-28: the passage
    /// picker at x −14, 21 points wide), so there Study tools is the notes column's (decision 105),
    /// one tab away, and the name, ‹ › and the rest keep their room.
    static func studyToolsFit(_ pageWidth: CGFloat) -> Bool { pageWidth >= 520 }

    /// The head's tools where it's condensed: the Pen and Sermon, the rest in one menu. The iPhone
    /// has them all, Sermon and the Pen first, in its ⋯ (`phoneBarActions`, decision 117).
    @ViewBuilder private func headToolsCompact(studyTools: Bool) -> some View {
        if !embedded, !Device.isPhone {
            HStack(spacing: 8) {
                SermonButton(short: true)
                inkButton
                #if os(iOS)
                // w1-studies: Study tools in the iPad's condensed head (S18), where it fits (`studyToolsFit`).
                if model.walkthrough == nil, studyTools { StudyToolsMenu(style: .head).environment(\.toolbarNames, false) }
                #endif
                // Aa, the text's size, a tap away whatever the room (the facing page's tests and the
                // Pencil's page need it); the rest in ⋯.
                ReaderOptionsMenu()
                #if os(macOS)
                Menu {
                    Button(model.isReadToday ? "Read Today (Take Back)" : "Mark Read") { model.toggleRead() }
                    Button(model.isBookmarked ? "Bookmarked" : "Bookmark") { model.toggleBookmark() }
                    if besideFits { Button(model.besideOpen ? "Close the Commentary" : AppModel.columnsAreTabs ? "Commentary Linked to the Bible" : "Commentary Beside the Text") { model.besideOpen.toggle() } }
                    if model.canListen { Button(model.listeningToBible ? "Close the Player" : "Listen") { model.toggleBibleListening() } }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuIndicator(.hidden)
                .accessibilityLabel("More for this chapter")
                #endif
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.accent)
            .fixedSize()
        }
    }

    /// The passage's name opens the passage picker (⌘K, Go › Go to Passage…), which also takes a
    /// typed reference or words to search, as the box above the title did.
    private var title: some View { title(28) }

    private func title(_ size: CGFloat) -> some View {
        @Bindable var model = model
        return Button { model.pickPassage() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                // "Psalm 23" (W1-74); its accessibility label below keeps the book's name.
                Text(verbatim: ReaderNavigation.chapterTitle(model.location.book, model.location.chapter)).foregroundStyle(Theme.ink)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.faint)
            }
            .font(Theme.display(size * min(headScale, 1.5)))
            // One line, smaller if need be: a narrow chapter (beside the drawing box) broke
            // "2 Corinthians" in two.
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
        .help("Go to a book, chapter or verse, or search (⌘K)")
        .accessibilityLabel("\(model.location.book) \(model.location.chapter). Go to a passage")
        // Below the title: on iPad the arrow's edge is the popover's, on the Mac the title's.
        #if os(macOS)
        .popover(isPresented: $model.pickingPassage, arrowEdge: .bottom) { PassagePicker() }
        #else
        .popover(isPresented: $model.pickingPassage, arrowEdge: .top) { PassagePicker() }
        #endif
    }

    /// ‹ › on the page: the chapter before and after (the toolbar's pair, where the eye is).
    private var steps: some View {
        HStack(spacing: 2) {
            Button { model.go(-1) } label: {
                Image(systemName: "chevron.left").frame(width: Self.stepSide, height: Self.stepHeight).contentShape(Rectangle())
            }
            .disabled(model.neighbour(-1) == nil)
            .help(chapterStep(-1, key: true))
            .accessibilityLabel(chapterStep(-1))
            Button { model.go(1) } label: {
                Image(systemName: "chevron.right").frame(width: Self.stepSide, height: Self.stepHeight).contentShape(Rectangle())
            }
            .disabled(model.neighbour(1) == nil)
            .help(chapterStep(1, key: true))
            .accessibilityLabel(chapterStep(1))
        }
        .buttonStyle(.borderless)
        .font(.system(size: (Device.isPhone ? 17 : 13) * min(headScale, 1.5), weight: .semibold))
        .foregroundStyle(Theme.muted)
    }

    /// ‹ ›'s touch target: the iPhone's 44-point square (Apple's least); the iPad's 36 by 44 (W1-62:
    /// a finger's height in a slim head); the Mac's pointer the head's slim 24.
    static var stepSide: CGFloat { Device.isPhone ? 44 : touch ? 36 : 24 }
    static var stepHeight: CGFloat { touch ? 44 : 24 }

    /// The chapter strip, with "Show down the side" while the page has room for the thread.
    private func strip(_ map: ChapterMapData, pageWidth: CGFloat, compact: Bool = false, slim: Bool = false) -> some View {
        var toSide: (() -> Void)? = nil
        if PageChoices.map(chapterMap) == .top, !embedded, pagePlan(width: pageWidth, map: .side).map == .side {
            toSide = { chapterMap = ChapterMapMode.side.rawValue }
        }
        return ChapterStrip(data: map, visible: visible, selected: model.selection.map { min($0.start, $0.end)...max($0.start, $0.end) },
                            go: { model.goToVerse($0) }, toSide: compact && !slim ? nil : toSide, compact: compact, reach: slim ? 14 : 0)
    }

    /// Back to where you were before the last jump (a cross-reference, a search, a link). It says
    /// so in words, with a return arrow, so it isn't taken for the chapter arrows (newcomer
    /// walkthrough F15, idea 61).
    private var backButton: some View { backButton(.full) }

    /// Back in full ("Back to Job 28:12–28"), short ("Job 28", a condensed head) or as its arrow;
    /// its name for VoiceOver and the tests is the full one each way.
    enum BackFace { case full, place, short, icon }

    @ViewBuilder private func backButton(_ face: BackFace) -> some View {
        if let back = model.backStack.last {
            let name = ReaderNavigation.face(back.label)
            Button { model.goBack() } label: {
                switch face {
                case .full: Label("Back to \(name)", systemImage: "arrow.uturn.backward").lineLimit(1)
                case .place: Label(name, systemImage: "arrow.uturn.backward").lineLimit(1)
                case .short: Label(Self.shortBack(name), systemImage: "arrow.uturn.backward").lineLimit(1)
                case .icon: Label("Back to \(name)", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                }
            }
            .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .help("Back to \(name) (hold for the places before)")
            .accessibilityLabel("Back to \(back.label)")
            .contextMenu { historyMenu }
        }
    }

    /// Forward to where Back left (W1-26), while there's somewhere: by touch too (Go › Forward has no
    /// key, decision D9). The same list as Back's on a hold or right-click.
    @ViewBuilder private func forwardButton(_ face: BackFace) -> some View {
        if let forward = model.forwardStack.last {
            let name = ReaderNavigation.face(forward.label)
            Button { model.goForward() } label: {
                switch face {
                case .full: Label("Forward to \(name)", systemImage: "arrow.uturn.forward").lineLimit(1)
                case .place: Label(name, systemImage: "arrow.uturn.forward").lineLimit(1)
                case .short: Label(Self.shortBack(name), systemImage: "arrow.uturn.forward").lineLimit(1)
                case .icon: Label("Forward to \(name)", systemImage: "arrow.uturn.forward").labelStyle(.iconOnly)
                }
            }
            .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .help("Forward to \(name)")
            .accessibilityLabel("Forward to \(forward.label)")
            .accessibilityIdentifier("reader.forward")
            .contextMenu { historyMenu }
        }
    }

    /// Back's and Forward's places, nearest first, each gone to in one step (W1-26). Not a second
    /// Recent: it's this window's way here, as a browser's history menu is.
    @ViewBuilder private var historyMenu: some View {
        let forward = Array(model.forwardStack.reversed())
        let back = Array(model.backStack.reversed())
        if !forward.isEmpty {
            Section("Forward") {
                ForEach(Array(forward.enumerated()), id: \.offset) { i, place in
                    Button(ReaderNavigation.face(place.label), systemImage: "arrow.uturn.forward") { model.goForward(steps: i + 1) }
                }
            }
        }
        if !back.isEmpty {
            Section("Back") {
                ForEach(Array(back.enumerated()), id: \.offset) { i, place in
                    Button(place.historyLabel, systemImage: "arrow.uturn.backward") { model.goBack(steps: i + 1) }
                }
            }
        }
    }

    /// "Job 28:12–28" → "Job 28": the book and chapter, where the head has little room.
    static func shortBack(_ label: String) -> String {
        label.split(separator: ":", maxSplits: 1).first.map(String.init) ?? label
    }

    /// The Bible on the page as a chip (BibleSwitcher.swift), with Reader options' panel opening
    /// under it (the toolbar's Aa): it's on screen even when the button is in the toolbar's overflow.
    private var bible: some View { BibleMenu(color: Theme.muted) }

    // MARK: The head's buttons (the window's toolbar row is gone, decision 118: `headTools`)

    /// Each button has a name (shown beside its icon with Reader options › Button names), the same in
    /// its tip and for VoiceOver (newcomer walkthrough ideas 4, 61 and 71). Their keys are the menus'
    /// (StudyCommands).
    #if os(iOS)
    /// `condensed`: the head's one row (a narrow tile), where the head shows only Sermon and the Pen.
    private func readerMoreMenu(condensed: Bool = false) -> some View {
        Menu {
            // The iPhone has no bar above the page (PhoneRoot): its actions are here, Sermon and the
            // Pen first. A condensed head on the iPad: the chapter's actions the head has no room for
            // (decision 118: no toolbar row to hold them).
            if !embedded {
                if Device.isPhone { phoneBarActions } else if condensed { chapterActions } else { markReadAction }
            }
            // The margins either side stay with the text (lane side-margins); the iPhone has none.
            if !embedded, !Device.isPhone, MarginLane.chosen(writingMargin) != .off {
                Toggle(isOn: $lockedToText) { Label("Lock to the Text", systemImage: "lock") }
                    .accessibilityIdentifier("reader.lockToText")
            }
            Button { if Device.isPhone { showingClippings = true } else { model.showClippings() } } label: { Label("Clippings", systemImage: "rectangle.stack") }
                .accessibilityIdentifier("clippings.shelf")
            // The Library tab, by touch alone (decision 115): the iPad's sidebar starts hidden.
            if !Device.isPhone {  // the iPhone's Library is a tab (PhoneRoot)
                Button { model.openLibrary() } label: { Label("Library", systemImage: "books.vertical") }
                    .accessibilityIdentifier("reader.books")
            }
            // Ask my notes once Labs turns it on, and Labs itself (AskMyNotesViews.swift).
            if askMyNotes {
                Button { model.askingNotes = true } label: { Label("Ask My Notes", systemImage: "text.bubble") }
                    .accessibilityIdentifier("reader.ask")
            }
            Button { model.showingLabs = true } label: { Label("Labs", systemImage: "flask") }
                .accessibilityIdentifier("reader.labs")
        } label: { Label("More", systemImage: "ellipsis.circle") }
        // Grows with the text size only so far (W1-62): at the largest sizes it squeezed the
        // chapter's name to half its size.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(minWidth: 44, minHeight: 44)
        .fixedSize().layoutPriority(2)
        .accessibilityLabel("More reader actions")
        .accessibilityElement(children: .contain).accessibilityIdentifier("reader.more")
        // Anchor presentation on the persistent menu, not the disappearing menu-item button.
        .popover(isPresented: $showingClippings) { ClippingsView().frame(idealWidth: 520, idealHeight: 650) }
    }
    #endif

    #if os(iOS)
    /// The bar's actions on the iPhone, as menu items: sermon notes, the Pen, Mark Read, Bookmark,
    /// Listen, Reader options and the commentary (the same actions as the iPad's buttons).
    @ViewBuilder private var phoneBarActions: some View {
        Section {
            Button {
                // The phone's native menu must leave its action callback before the root
                // requests a confirmation dialog or full-screen scroll.
                DispatchQueue.main.async { [weak model] in model?.sermonButton() }
            } label: {
                Label(model.todaysSermon.map { "Back to Writing in “\($0.displayTitle)”" } ?? "Sermon Notes", systemImage: ContentKind.sermon.symbol)
            }
            .accessibilityIdentifier("reader.sermon")
            // The sermon you're in, whatever its day, when Sermon Notes would start today's.
            if let back = model.sermonToWriteIn, back.uid != model.todaysSermon?.uid {
                Button { DispatchQueue.main.async { [weak model] in _ = model?.resumeSermonCapture(back) } } label: {
                    Label("Back to Writing in “\(back.displayTitle)”", systemImage: "pencil.tip")
                }
            }
            Button { model.browsingSermons = true } label: { Label("Sermons I Heard…", systemImage: "list.bullet") }
            Button {
                if !model.scriptureInk.active, model.showsOtherBible { model.toNasbForInk() }
                model.setInking(!model.scriptureInk.active)
            } label: {
                Label(model.scriptureInk.active ? "Done with the Pen" : "Pen", systemImage: "pencil.tip.crop.circle")
            }
            .accessibilityIdentifier("inkOnText")
        }
        chapterActions
    }

    /// One item on every iPad head, even when its other tools fit beside the chapter title.
    private var markReadAction: some View {
        Button { model.toggleRead() } label: {
            Label(model.isReadToday ? "Read Today (Take Back)" : "Mark Read", systemImage: model.isReadToday ? "checkmark.circle.fill" : "checkmark.circle")
        }
        .accessibilityIdentifier("reader.markRead")
    }

    /// Mark Read, Bookmark, Listen, Reader options and the commentary, as menu items.
    @ViewBuilder private var chapterActions: some View {
        Section {
            markReadAction
            Button { model.toggleBookmark() } label: {
                Label(model.isBookmarked ? "Bookmarked" : (model.selection == nil ? "Bookmark Chapter" : "Bookmark Selection"),
                      systemImage: model.isBookmarked ? "bookmark.fill" : "bookmark")
            }
            if model.canListen {
                Button { model.toggleBibleListening() } label: { Label(model.listeningToBible ? "Close the Player" : "Listen", systemImage: "headphones") }
            }
            // The iPhone's Aa (the iPad's condensed head shows its own).
            if Device.isPhone {
                Button("Read Fresh") { model.showHistoryMode(.fresh) }
                    .accessibilityIdentifier("history.readFresh")
                Button("Show My Bible as in…") { model.historyDatePicker = true }
                    .accessibilityIdentifier("history.pickDate")
                Button("Earlier Versions…") { model.openPageVersions() }
                    .disabled(!model.pageVersionsOffered).accessibilityIdentifier("history.pageVersions")
                Button { model.readerOptionsOpen = true } label: { Label("Reader Options", systemImage: "textformat") }
                    .accessibilityIdentifier("readerOptions")
            }
            if besideFits {
                Button { model.besideOpen.toggle() } label: {
                    Label(model.besideOpen ? "Close the Commentary" : "Commentary", systemImage: "text.book.closed")
                }
            }
        }
    }
    #endif

    private var bookmarkButton: some View {
        Button { model.toggleBookmark() } label: { ToolbarFace(name: "Bookmark", icon: model.isBookmarked ? "bookmark.fill" : "bookmark") }
            // What it keeps, in its name and tip (W1-64); the face stays "Bookmark".
            .accessibilityLabel(model.selection == nil ? "Bookmark this chapter" : "Bookmark these verses")
            .accessibilityValue(model.bookmarkPlace)
            .help((model.selection == nil ? "Bookmark this chapter, " : "Bookmark these verses, ") + model.bookmarkPlace + " (⌘D)")
    }

    /// Ink on the words: circles and arrows with Apple Pencil (idea 23), until Done.
    private var inkButton: some View { PenButton(onBible: true) }

    @ViewBuilder private var commentaryButton: some View {
        if besideFits {
            Button { model.besideOpen.toggle() } label: {
                ToolbarFace(name: "Commentary", icon: model.besideOpen ? "text.book.closed.fill" : "text.book.closed")
            }
            .accessibilityLabel(AppModel.columnsAreTabs
                                ? (model.besideOpen ? "Close the commentary tabs" : "Commentary linked to the Bible")
                                : (model.besideOpen ? "Close the commentary beside the text" : "Commentary beside the text"))
            .help(AppModel.columnsAreTabs
                  ? (model.besideOpen ? "Close the commentary tabs (⌥⌘C); opened again, they come back" : "Commentary: a tab beside the Bible, following your reading (⌥⌘C)")
                  : (model.besideOpen ? "Close the commentary beside the text (⌥⌘C)" : "Commentary: read one beside the text, following your reading (⌥⌘C)"))
        }
    }

}

/// The bar at the page's foot while words are selected (the redesign's, decision 80): the verse
/// ("8:28"), Note (the one main action), Write by hand, the word study (α), Cross references, copy,
/// memorize and the highlight colours; the rest (Copy with reference, erase, undo, link, the clause
/// outline) under More, every style under Styles. On a book's words (BookReader) what only
/// Scripture has (the word study, cross references, memorizing, links) is left out.
/// The Pen (idea 23; lane Pen on books): the window's one, in the Bible's head and a book's, so its
/// face, help and VoiceOver label are the same wherever it is. `onBible`: in the Bible's head, where
/// it first brings NASB95 forward from another Bible's page (ink sits on NASB95's words, decision
/// 116); a book's never switches the Bible.
struct PenButton: View {
    @Environment(AppModel.self) private var model
    var onBible = false
    var id = "inkOnText"

    var body: some View {
        Button {
            if onBible, !model.scriptureInk.active, model.showsOtherBible { model.toNasbForInk() }
            model.setInking(!model.scriptureInk.active)
        } label: {
            // Named on the iPad whatever Button names says: it's how the pens, colours and eraser are
            // found (decision 105).
            ToolbarFace(name: "Pen", icon: model.scriptureInk.active ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle",
                        named: ReaderView.touch)
        }
        .accessibilityLabel(model.scriptureInk.active ? "Stop inking the text" : "Ink on the text")
        .accessibilityIdentifier(id)
        .help(model.scriptureInk.active ? "Done with the pens"
              : "Pen: choose the pen, colour, highlighter or eraser for writing on the text; Apple Pencil writes on it any time")
    }
}

struct SelectionBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileSlim) private var tileSlim
    @Environment(\.columnsCollapsed) private var collapsed
    @State private var finding = false
    @State private var clipping: ClippingCapture?
    /// Where More sits on screen, for Share quote…'s popover on the iPad (lane plain-quote).
    @State private var moreFrame: CGRect = .zero
    /// The colours and styles, from the one highlight button of a one-row bar (decision 93).
    @State private var highlighting = false
    /// The selected words' Greek or Hebrew, kept per selection (lane speed-audit).
    @State private var originalMemo = RevisionMemo<AppModel.OriginalChoices?>()
    /// On a book's words (BookReader): what only Scripture has (memorizing, links) is left out.
    var book = false
    /// The top of the commentary below the text (CommentaryBeside), rather than a card on the
    /// page's foot: the verse is named once, there (decision 93).
    var docked = false

    /// How much of the bar's actions show on its row: all named, as icons, without copy and
    /// memorize (still under More), or only the main one and More, the rest moved into More.
    /// `phone`: the iPhone's row (lane reader-phone, W1-12): Note, Cross refs and Copy as icons
    /// beside the verse, the rest in More, and × to put the selection away.
    enum Level { case full, short, lean, minimal, phone, phoneIcons }

    /// Precomputed once per `SelectionBar.body` so `ViewThatFits`'s 7 branches don't execute
    /// 14x `marksOnSelection`, 7x `pinBoardShowing`, 7x `plainQuote`, or N+1 `HistoryEvent` scans.
    private struct BarState {
        var marks: [Mark] = []
        var target: Mark? = nil
        var noted: [Note] = []
        var pinBoard: StudyBoard? = nil
        var plainQuote: String? = nil
        var canUndo = false
        var canMakeRoom = false
        var reviewedPresets: Set<String> = []
        var unreviewedPresets: [StylePreset] = []
    }
    private final class BarStateBox { var current = BarState() }
    @State private var barBox = BarStateBox()

    var body: some View {
        @Bindable var model = model
        let _ = model.revision
        let anchor = model.selectedAnchor()
        // Beside the drawing box (iPad) the open note is the drawing's until it's inserted, so the
        // note buttons wait (Add to note still puts the verses in it).
        let notes = model.drawing == nil
        // The selected words' Greek or Hebrew (WordStudyViews.swift), worked out once per selection for
        // the rows below (two queries ran at every redraw of the bar; lane speed-audit, fix 14).
        let original = book ? nil : originalMemo.value(for: "\(String(describing: model.selection))|\(model.location)|\(model.surface == nil)") {
            model.originalChoices()
        }
        let marks = model.marksOnSelection()
        let target = marks.first { $0.uid == model.targetMarkUID } ?? marks.first
        let noted = anchor.map { model.notes(on: $0) } ?? []
        let reviewed = model.actions.reviewedPresetUIDs()
        let allPresets = model.actions.presets()
        let bar = BarState(
            marks: marks,
            target: target,
            noted: noted,
            pinBoard: (!Device.isPhone && !book) ? model.pinBoardShowing(for: anchor) : nil,
            plainQuote: model.plainQuote(),
            canUndo: model.canUndoHighlight,
            canMakeRoom: model.canMakeRoom,
            reviewedPresets: reviewed,
            unreviewedPresets: allPresets.filter { !reviewed.contains($0.uid) }
        )
        let _ = { barBox.current = bar }()
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius + 2, style: .continuous)
        let flat = tileSlim && !docked
        // One row (decision 93): everything with the colours when it fits; else the colours and
        // styles behind one highlight button, the actions as words, as icons, without copy and
        // memorize, or only the main one with the rest under More. Nothing scrolls sideways, and no
        // label is squeezed or broken in two (the iPad's bar did both, 2026-10-05). Each row is
        // its own AnyView, so no one generic type spans them all (docs/ipad-reliability.md).
        rows(anchor, notes: notes, original: original)
        .lineLimit(1)
        .padding(.horizontal, docked ? 14 : 12)
        .padding(.vertical, docked ? 2 : flat ? 0 : 6)
        .frame(minHeight: flat ? 46 : nil)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A card standing on the page's foot, as the board draws it; docked, the commentary's top;
        // in a slim tile, flat on the page's foot (lane tiles-slim).
        .background { if flat { Theme.card } else if !docked { shape.fill(Theme.card) } }
        .overlay { if !docked, !flat { shape.strokeBorder(Theme.pageEdge, lineWidth: 1) } }
        .overlay(alignment: .top) { if flat { Rectangle().fill(Theme.pageEdge).frame(height: 1) } }
        .padding(.horizontal, docked || flat ? 0 : 12)
        .padding(.top, docked || flat ? 0 : 4)
        .padding(.bottom, docked || flat ? 0 : 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(docked ? "selection-bar-docked" : "selection-bar")
        // The colours and styles from the highlight button, on the bar (not on a button that a
        // narrower row may not have).
        .background {
            Color.clear.popover(isPresented: $highlighting) {
                styles(anchor, then: { highlighting = false })
                    .padding(12)
                    .environment(model)
                    .presentationCompactAdaptation(.popover)
            }
        }
        .sheet(item: $clipping) { KeepClippingSheet(source: $0.source, words: $0.words) }
        .popover(isPresented: $finding) { StyleFinder(presets: bar.unreviewedPresets) }
        // The verses' Greek or Hebrew words, from the button below or the words' edit menu.
        .background { Color.clear.popover(isPresented: $model.pickingOriginal) { OriginalWordsPicker() } }
        // The verses as clauses, from the menu below, the words' popover or their edit menu (SyntaxViews.swift).
        .background { Color.clear.popover(isPresented: $model.outliningClauses) { ClauseOutlinePanel() } }
        // w1-studies: a study step's clause outline on the iPhone, once the Bible tab's bar shows.
        .onAppear {
            guard let pending = model.pendingClauseOutline else { return }
            model.pendingClauseOutline = nil
            if pending == model.selection { Task { @MainActor in model.outliningClauses = true } }
        }
        .onChange(of: model.selection) { model.targetMarkUID = nil }
    }

    /// The bar's row: the iPhone's own (W1-12: on 402 points the others fell to `.lean`, Cross refs
    /// and Copy under More), Note named if it fits, else all icons; elsewhere the widest that fits.
    private func rows(_ anchor: Anchor?, notes: Bool, original: AppModel.OriginalChoices?) -> AnyView {
        if Device.isPhone, !docked {
            return AnyView(ViewThatFits(in: .horizontal) {
                AnyView(oneRow(anchor, notes: notes, level: .phone, original: original))
                AnyView(oneRow(anchor, notes: notes, level: .phoneIcons, original: original))
                AnyView(oneRow(anchor, notes: notes, level: .phoneIcons, original: original, abbreviated: true))
            })
        }
        return AnyView(ViewThatFits(in: .horizontal) {
            // In a slim tile this first choice is one row, the colours on it (no child more to measure on a verse's tap).
            AnyView(HStack(spacing: tileSlim ? 6 : 8) {
                info(anchor)
                Divider().frame(height: 22)
                actions(anchor, notes: notes, level: .full, original: original)
                Spacer(minLength: 4)
                styles(anchor, inline: tileSlim)
            })
            AnyView(oneRow(anchor, notes: notes, level: .full, original: original))
            AnyView(oneRow(anchor, notes: notes, level: .short, original: original))
            AnyView(oneRow(anchor, notes: notes, level: .lean, original: original))
            AnyView(oneRow(anchor, notes: notes, level: .minimal, original: original))
            // The book shortened ("Lam 5:22") before the verse leaves the row (lane xref-popup).
            AnyView(oneRow(anchor, notes: notes, level: .minimal, original: original, abbreviated: true))
            AnyView(VStack(alignment: .leading, spacing: 8) {
                info(anchor)
                actions(anchor, notes: notes, level: .minimal, original: original)
                highlightButton(anchor)
            })
        })
    }

    /// "Romans 8:28", the words in its tip (the author, 2026-11-27: "it has to say the verse", however
    /// narrow the tile: a slim tile's head doesn't name the book); "Rom 8:28" where `abbreviated`. On
    /// another Bible's page its words, and that marks go on NASB95's verses (BibleSwitcher.swift).
    @ViewBuilder
    private func info(_ anchor: Anchor?, abbreviated: Bool = false) -> some View {
        if !book, model.showsOtherBible, let s = model.selection, let other = model.otherWords(s) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(other.reference) · marks on \(StudyBible.id) \(anchor.map { Self.short($0) } ?? "")")
                    .font(Theme.small.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(Quotation.marked(other.words)).font(Theme.small).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            .frame(maxWidth: 240, alignment: .leading)
            .help("Highlights and notes from here go on the whole \(StudyBible.id) verses, your study text; a new note begins with these words")
        } else if let anchor {
            // Scripture's whole, never cut (the rows choose one it fits in); a book's place up to 200 points.
            Text(Self.label(anchor, abbreviated: abbreviated))
                .font(Theme.label.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .frame(maxWidth: anchor.isScripture ? nil : 200, alignment: .leading)
                .fixedSize(horizontal: anchor.isScripture, vertical: false)
                .help(Quotation.marked(anchor.quote))
                .accessibilityLabel(anchor.reference)
                .accessibilityIdentifier("selection-reference")
        } else {
            Text(book ? "Select words in the book" : "Missing verse")
                .font(Theme.small).foregroundStyle(Theme.muted)
                .help(book ? "Headings and the space between paragraphs can't be noted" : "Words that are missing in the source can't be annotated")
        }
    }

    /// The verse, the actions at `level`, and the one highlight button at the row's end.
    private func oneRow(_ anchor: Anchor?, notes: Bool, level: Level, original: AppModel.OriginalChoices?,
                        abbreviated: Bool = false) -> some View {
        let phone = level == .phone || level == .phoneIcons
        return HStack(spacing: phone ? 4 : 6) {
            info(anchor, abbreviated: abbreviated)
            if !phone { Divider().frame(height: 22) }
            actions(anchor, notes: notes, level: level, original: original)
            Spacer(minLength: 2)
            highlightButton(anchor)
            if phone { clearButton }
        }
    }

    /// × on the iPhone's bar: the selection put away (the bar stood over 150 points of the page with
    /// no way to close it but a tap on the text; W1-12).
    private var clearButton: some View {
        Button {
            // A book's words are its session's selection (BookReader's bar), the Bible's the model's.
            if book, let session = model.surface {
                session.selection = nil
                session.deselectToken += 1
            } else {
                model.selection = nil
                model.deselectToken += 1
            }
        } label: {
            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
                .frame(minWidth: 32, minHeight: Self.target).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear selection")
        .accessibilityIdentifier("selection-clear")
    }

    /// The colour the selection has (or the last one used), with the colours and styles under it.
    private func highlightButton(_ anchor: Anchor?) -> some View {
        let color = barBox.current.target?.color ?? model.lastColor
        return Button { highlighting = true } label: {
            HStack(spacing: 3) {
                Circle().fill(Color(hex: ChapterLayout.highlightColors[color]?.light ?? "#f5e8aa")).frame(width: 22, height: 22)
                    .overlay(Circle().stroke(Theme.rule))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
            }
            .frame(minWidth: Self.target, minHeight: Self.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(anchor == nil)
        .help("Highlight: the colours, your recent styles and every style")
        .accessibilityLabel("Highlight: colours and styles")
        .accessibilityIdentifier("selection-highlight")
    }

    /// "8:28", "8:28–30": beside another Bible's own reference, which names the book.
    static func short(_ anchor: Anchor) -> String {
        guard anchor.isScripture else { return anchor.reference }
        return "\(anchor.chapter):\(anchor.start)" + (anchor.end != anchor.start ? "–\(anchor.end)" : "")
    }

    /// The bar's name for the selection: "Lamentations 5:22", "Romans 8:28–30", the book always named
    /// (lane xref-popup: a slim tile's head doesn't name it); `abbreviated`, "Lam 5:22". A book's place
    /// as its reference has it.
    static func label(_ anchor: Anchor, abbreviated: Bool = false) -> String {
        abbreviated ? anchor.shortReference : anchor.reference
    }

    /// The plain study flow (decision 105): Add to note while a note is open, then Note, Write by
    /// hand, Make room and Cross refs, each named where the row has room; everything else (Title,
    /// the Greek or Hebrew, Copy, Memorize, the rest) under More. Note and Make room keep their
    /// names on the narrower rows: Write by hand and Cross refs are icons at `.short` and go into
    /// More at `.lean`; at `.minimal` Make room goes too.
    private func actions(_ anchor: Anchor?, notes: Bool, level: Level, original: AppModel.OriginalChoices?) -> some View {
        let bar = barBox.current
        let short = level != .full
        // Write by hand stays while a leaf's page is live in its tab: that page parks, saved (lane leaf-tabs).
        let byHand = notes || model.drawing?.leafTab != nil
        let phone = level == .phone || level == .phoneIcons
        let target = bar.target
        let noted = bar.noted
        // The open note (or the drawing's) takes these verses in, with their reference, and from
        // then on shows at them too.
        // With no note in the editor, the note written into (its page open from the bar, or restored
        // at launch): Add to note opens it and goes into it (decision 1a: the one way marks go in).
        let into = model.editing?.anchor ?? model.writingIntoNote?.anchor
        let adding = into.flatMap { open in anchor.map { !$0.sameWords(open) } } ?? false
        // The bar's one main action: Add to note while a note is open, else Note.
        let main = PillButtonStyle(look: adding ? .quiet : .prominent, compact: tileSlim)
        // A slim tile's pills are the small ones (a finger's height all the same).
        let quiet = PillButtonStyle(look: .quiet, compact: tileSlim)
        let roomy = level == .full || level == .short
        return HStack(spacing: 6) {
            if adding, let open = into {
                Button { FeatureUse.count(.noteWay1); model.addSelectionToNote() } label: { Label("Add to note", systemImage: "text.badge.plus") }
                    .buttonStyle(PillButtonStyle(look: .prominent, compact: tileSlim))
                    .help(model.addsToHandwriting
                          ? "Put these verses, with their reference, on the handwritten page, in one box to drag into place"
                          : "Put these verses, with their reference, and the highlights and ink on them, in the open note on \(open.reference)")
                // On a handwritten page, the verses a box each instead (the author, 2026-10-28).
                if model.addsToHandwriting, let anchor, anchor.isScripture, anchor.end > anchor.start {
                    Button { model.addSelectionToNote(perVerse: true) } label: { Label("Box per verse", systemImage: "rectangle.split.1x2") }
                        .buttonStyle(quiet)
                        .modifier(IconsOnly(on: short))
                        .help("Put each verse in a box of its own, its number beside it, so the lasso moves one on its own")
                        .accessibilityLabel("Add to note, a box per verse")
                        .accessibilityIdentifier("selection-add-per-verse")
                }
            }
            // The reference without the words: cited in the sermon you're in, else in the open note (SermonPage.swift).
            if !book, adding || model.currentSermon != nil {
                AddReferenceOnlyButton(shortName: tileSlim).buttonStyle(quiet).modifier(IconsOnly(on: short))
            }
            if notes {
                Group {
                    if let newest = noted.first {
                        // Words that already have a note: open it (the newest), or start another on the same words.
                        Button { model.reveal(newest) } label: {
                            Label(noted.count > 1 ? "Open note (\(noted.count))" : "Open note", systemImage: "note.text")
                        }
                        .buttonStyle(main)
                        Button {
                            FeatureUse.count(.noteWay3)
                            if let anchor { model.newNote(on: anchor, highlightUID: target?.uid) }
                        } label: { Image(systemName: "plus") }
                        .buttonStyle(quiet)
                        .help("Another note on these words")
                        .accessibilityLabel("Another note on these words")
                    } else {
                        Button {
                            FeatureUse.count(.noteWay4)
                            if let anchor { model.newNote(on: anchor, highlightUID: target?.uid) }
                        } label: { Label("Note", systemImage: "square.and.pencil") }
                        .buttonStyle(main)
                        .disabled(anchor == nil)
                        .help("A typed note on these words")
                        // Its name for VoiceOver and the UI tests, as it was before the redesign.
                        .accessibilityLabel("Add note")
                    }
                }
                .modifier(IconsOnly(on: (adding && short) || level == .phoneIcons))
            }
            if byHand, roomy {
                Button { FeatureUse.count(.noteWay5); model.handwrite() } label: { Label("Write by hand", systemImage: "pencil.tip") }
                    .buttonStyle(quiet)
                    .modifier(IconsOnly(on: short))
                    .disabled(anchor == nil)
                    .help("A handwritten note on these words: a page with the verses on it")
            }
            // Make room under the last selected verse; it grows as he writes. The handle
            // sets its minimum. Compact phone rows keep the same action in More.
            if level != .minimal, !phone, bar.canMakeRoom {
                Button { FeatureUse.count(.noteWay7); model.makeRoom() } label: { Label("Space to write", systemImage: "text.append") }
                .buttonStyle(quiet)
                .modifier(IconsOnly(on: adding && short))
                .fixedSize()
                .help(book ? "Space to write under this paragraph, on the book's page; it grows as you write."
                      : "Space to write under these verses, on the Bible's page; it grows as you write.")
                .accessibilityLabel("Space to write")
                .accessibilityIdentifier("selection-makeRoom")
            }
            // Lane board-zones-pin: Pin on the bar itself while a board of this book shows in a tile.
            if !phone, !book, let board = bar.pinBoard {
                Button { model.pinNow(to: board, fromBar: true) } label: { Label("Pin", systemImage: "pin") }
                    .buttonStyle(quiet)
                    .modifier(IconsOnly(on: short))
                    .help("Pin these verses to \(board.title.isEmpty ? "the board" : board.title): where you last tapped it, else in their chapter's zone")
                    .accessibilityLabel("Pin to \(board.title.isEmpty ? "the board" : board.title)")
                    .accessibilityIdentifier("selection-pin")
            }
            if roomy || phone, !book, model.reference.hasCrossrefs {
                Button { showCrossReferences() } label: { Label("Cross refs", systemImage: ContentKind.crossReference.symbol) }
                    .buttonStyle(quiet)
                    .modifier(IconsOnly(on: short))
                    .disabled(anchor == nil)
                    .help("Every passage that speaks to these verses, with its words, beside the commentary")
                    .accessibilityLabel("Cross references")
                    .accessibilityIdentifier("selection-crossrefs")
            }
            // Copy with reference on the iPhone's row, moved out of More (W1-12).
            if phone {
                Button { model.copySelection() } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .buttonStyle(.pill)
                    .modifier(IconsOnly(on: true))
                    .disabled(anchor == nil)
                    .accessibilityLabel("Copy with reference")
                    .accessibilityIdentifier("selection-copy")
            }
            // The note layer's chip on the iPhone, where the strip doesn't show (NoteStrip.swift).

            Menu {
                if let anchor, !model.showsOtherBible {
                    Button("New Leaf After \(anchor.chapter):\(anchor.end)") { model.newLeafAfterSelection() }
                        .accessibilityIdentifier("newLeafAfterSelection")
                }
                if !roomy {
                    // What the row had no room for.
                    if byHand { Button("Write by hand") { FeatureUse.count(.noteWay6); model.handwrite() } }
                    if !phone, !book, model.reference.hasCrossrefs { Button("Cross references") { showCrossReferences() } }
                }
                if level == .minimal || phone, bar.canMakeRoom {
                    Button("Space to write") { FeatureUse.count(.noteWay9); model.makeRoom() }

                }
                if !phone, !book { PinToBoardMenuItems(anchor: anchor) }
                Divider()
                if !book { TitleFromWordsMenuItem() }
                if let original {
                    // "Greek: Ἰησοῦς" where the words have one original word behind them, else the verse's words.
                    let one = original.matches.count == 1 ? original.matches.first : nil
                    Button(one.map { "\(original.language): \($0.original)" } ?? "\(original.language) words…") {
                        if let one { model.study(one) } else { model.pickingOriginal = true }
                    }
                    .accessibilityIdentifier("selection-original")
                }
                if !book, model.openLibrary.kinds.contains("translation") { Button("Compare translations") { model.compareSelection(); if collapsed { model.column = .detail } }.accessibilityIdentifier("selection-compare") }
                // Copy and Share, together (W1-12): Share sends a plain quote, the words and their
                // reference (another Bible's own words with its name), whose sheet's Copy is the plain
                // copy on the iPhone and iPad (lane plain-quote). The iPhone's Copy is on its row.
                Section {
                    if !phone { Button("Copy with reference") { model.copySelection() } }
                    if let shared = bar.plainQuote {
                        #if os(iOS)
                        // iOS's own sheet with the text itself, so it has Copy (ShareLink hands a
                        // String over as a file: Save to Files, no Copy).
                        Button { QuoteShare.present(shared, from: moreFrame) } label: { Label("Share quote…", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("selection-share")
                        #else
                        // Plain Button instead of ShareLink inside Menu: macOS ShareLink synchronously
                        // queries PlugInKit/NSSharingService via XPC on EVERY click of `...` (300-1500ms stall).
                        Button {
                            if let window = NSApp.keyWindow, let view = window.contentView {
                                let picker = NSSharingServicePicker(items: [shared])
                                let loc = window.mouseLocationOutsideOfEventStream
                                picker.show(relativeTo: NSRect(x: loc.x, y: loc.y, width: 1, height: 1), of: view, preferredEdge: .minY)
                            }
                        } label: {
                            Label("Share quote…", systemImage: "square.and.arrow.up")
                        }
                        .help("The words and their reference, without verse numbers, footnotes or headings")
                        .accessibilityIdentifier("selection-share")
                        #endif
                    }
                }
                if !book { Button("Memorize these verses") { model.memorizeSelection() } }
                Button("Keep as clipping") { if let source = model.selectedClippingSource(), let anchor = source.anchor { clipping = ClippingCapture(words: anchor.quote, source: source) } }
                    .accessibilityIdentifier("clippings.keepSelection")
                // wordsoflife://ref/… to paste into the task tracker, Obsidian or Mail; it opens here (PassageURL.swift).
                if !book { Button("Copy link to passage") { model.copyPassageLink() } }
                // The same verses in his Logos library (LinksOut.logos: the Mac app, or the iPad's).
                if !book, let anchor, let logos = LinksOut.logos(anchor.book, anchor.chapter, anchor.start, anchor.end) {
                    Link(destination: logos) { Label("Open in Logos", systemImage: "arrow.up.forward.app") }
                        .accessibilityIdentifier("selection-logos")
                }
                if !book, original != nil, model.syntax.isAvailable {
                    Button("Clause outline of these verses") { model.outliningClauses = true }
                }
                Button("Erase marks in selection") { model.eraseSelection() }
                Button("Undo highlight change") { model.undoHighlight() }.disabled(!bar.canUndo)
                if !book {
                    Divider()
                    // Presented at the root with its passage (lane prayer-plain, W1-07): never a blank sheet,
                    // and it stays up when the selection bar goes.
                    Button("Prayer from these verses…") { if let anchor { model.prayFromPassage(anchor) } }
                    Button("Link these verses to another passage…") { model.linking = true }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: Self.target, minHeight: Self.target)
                    .contentShape(Rectangle())
            }
            .fixedSize()
            // In the order written, whatever edge of the screen it opens from (a menu from the
            // iPhone's bar at the foot opened mid-list, reversed; W1-12).
            .menuOrder(.fixed)
            .disabled(anchor == nil)
            .accessibilityLabel("More: copy, title, Greek and Hebrew, memorize, erase, prayer, link")
            .accessibilityIdentifier("selection-more")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { moreFrame = $0 }
        }
        .fixedSize()
    }

    /// The selected verses' cross references: the commentary tab's band on the Mac and the iPad,
    /// Notes › Cross refs on the iPhone (ColumnCrossRefs.swift).
    private func showCrossReferences() { model.showCrossReferences() }

    /// The recent styles, the five usual colours (the current mark's ringed) and the Styles menu.
    /// `inline`: on a slim tile's one row, side by side, a rule before the plain colours; the highlight button's
    /// popover keeps them stacked under "Just colour".
    private func styles(_ anchor: Anchor?, inline: Bool = false, then done: (() -> Void)? = nil) -> some View {
        @Bindable var model = model
        let bar = barBox.current
        let marks = bar.marks
        let target = bar.target
        let presets = bar.unreviewedPresets
        let reviewed = bar.reviewedPresets
        let unreviewedRecent = model.recentStyles.filter { $0.meaning == nil && $0.preset.map { !reviewed.contains($0) } != false }
        let stack = inline ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        return stack {
            MeaningChips(done: done, width: inline ? 340 : 300)
            if !unreviewedRecent.isEmpty {
                HStack(spacing: 4) {
                // Recent styles first (as on the web), then the five usual colours.
                ForEach(unreviewedRecent.prefix(3), id: \.self) { choice in
                    Button {
                        model.highlight(choice.color, style: choice.style, preset: choice.preset.flatMap { id in presets.first { $0.uid == id } },
                                        meaning: choice.meaning.flatMap { id in model.actions.meanings(includingRemoved: true).first { $0.meaningUID == id } })
                        done?()
                    } label: { StyleSwatch(color: choice.color, style: choice.style).frame(minHeight: Self.target).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help(Self.label(choice, presets: presets))
                    .accessibilityLabel("Highlight: \(Self.label(choice, presets: presets))")
                }
                }
            }
            if inline {
                Rectangle().fill(Theme.rule).frame(width: 1, height: 22).accessibilityHidden(true)
            } else {
                Text("Just colour").font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: inline ? 6 : 10) {
            HStack(spacing: 4) {
                ForEach(["gold", "green", "blue", "rose", "purple"], id: \.self) { color in
                    let current = target?.color == color
                    Button { model.highlight(color); done?() } label: {
                        Circle().fill(Color(hex: ChapterLayout.highlightColors[color]?.light ?? "#f5e8aa")).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Theme.rule))
                            .overlay(Circle().stroke(Theme.accent, lineWidth: current ? 2 : 0).padding(-3))
                            .frame(width: inline ? 30 : Self.target - 6, height: Self.target)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Highlight \(color)")
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
            }
            .disabled(anchor == nil)
            Menu {
                if !presets.isEmpty {
                    ForEach(Dictionary(grouping: presets, by: \.palette).keys.sorted(), id: \.self) { palette in
                        Section(palette) {
                            ForEach(presets.filter { $0.palette == palette }, id: \.uid) { preset in
                                Button(preset.name) { model.highlight(preset.color, style: preset.style, preset: preset) }
                            }
                        }
                    }
                }
                ForEach(HighlightStyle.groups, id: \.name) { group in
                    Section(group.name) {
                        // Each by what the page draws for it (W1-16): "Box — shows as a highlight".
                        ForEach(group.styles) { style in
                            Button(style.menuTitle) {
                                model.highlight(style.group == "Study symbols" ? style.color : model.lastColor, style: style.id)
                            }
                        }
                    }
                }
                Divider()
                Toggle("Keep the existing mark and add this style", isOn: $model.stackNextStyle)
                    .disabled(marks.isEmpty)
                if marks.count > 1 {
                    Picker("Change which mark", selection: Binding(get: { target?.uid ?? "" }, set: { model.targetMarkUID = $0 })) {
                        ForEach(marks, id: \.uid) { m in Text(model.highlightDescription(m)).tag(m.uid) }
                    }
                }
                // From the highlight button's popover: that closes first, as two can't be open at once.
                // Once the menu has gone (a popover asked for while it closes never came: the crawl, 2026-10-21).
                Button("Find a style or symbol…") { after(done ?? {}) { finding = true } }
                Button("Meanings…") { after(done) { model.editingStyles = true } }
                // w1-inductive: Highlight “Spirit” through Romans… (KeyWordsMarkingViews.swift).
                MarkThroughBookMenuItem(anchor: anchor, done: done)
                if let target {
                    Divider()
                    Button(marks.count > 1 ? "Remove this mark (\(model.highlightDescription(target)))" : "Remove highlight", role: .destructive) {
                        model.removeHighlight(target)
                    }
                }
            } label: { Label("Styles", systemImage: "paintpalette") }
            .fixedSize()
            .disabled(anchor == nil)
        }
        }
        .fixedSize()
    }

    /// Runs `next` at once, or once the popover `close` puts away has gone.
    private func after(_ close: (() -> Void)?, _ next: @escaping () -> Void) {
        PopoverHandoff.after(close, next) // w1-inductive: one copy of the timing (KeyWordsMarkingViews.swift)
    }

    /// How tall a colour's button is: a fingertip's worth on iPhone and iPad (Apple's 44 points),
    /// a pointer's on the Mac.
    #if os(iOS)
    static let target: CGFloat = 44
    #else
    static let target: CGFloat = 30
    #endif

    static func label(_ choice: AppModel.StyleChoice, presets: [StylePreset]) -> String {
        if let id = choice.preset, let p = presets.first(where: { $0.uid == id }) { return p.name }
        return "\(HighlightStyle.named(choice.style)?.label ?? choice.style), \(choice.color)"
    }
}

/// Labels as icons alone, when the bar is full.
private struct IconsOnly: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.labelStyle(.iconOnly) } else { content }
    }
}

/// The palette's search: type part of a style's name ("bracket", "margin", "glow") or one of your
/// own styles' names, palettes or colours, and click one to put it on the selection.
struct StyleFinder: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let presets: [StylePreset]
    @State private var query = ""

    var body: some View {
        let mine = presets.filter { !model.actions.presetWasReviewed($0.uid) && HighlightStyle.matches($0, query) }
        let styles = HighlightStyle.matching(query)
        VStack(alignment: .leading, spacing: 8) {
            Button("Meanings…") {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.editingStyles = true }
            }.buttonStyle(.borderless)
            TextField("Find a style or symbol…", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(mine, id: \.uid) { p in
                        row(color: p.color, style: p.style, label: "\(p.name) (\(p.palette))") {
                            model.highlight(p.color, style: p.style, preset: p)
                        }
                    }
                    ForEach(styles) { style in
                        let color = style.group == "Study symbols" ? style.color : model.lastColor
                        row(color: color, style: style.id, label: style.menuTitle + " · " + style.group) {
                            model.highlight(color, style: style.id)
                        }
                    }
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty && mine.isEmpty && styles.isEmpty {
                        Text("No style or symbol is called that.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 240)
        }
        .padding(12)
        .frame(width: 320)
    }

    private func row(color: String, style: String, label: String, apply: @escaping () -> Void) -> some View {
        Button {
            apply()
            dismiss()
        } label: {
            HStack { StyleSwatch(color: color, style: style); Text(label).font(.callout); Spacer() }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }
}

/// A small sample of a colour and style, for recent styles and the list of marks.
struct StyleSwatch: View {
    let color: String
    let style: String

    /// Drawn as the page draws the style (HighlightStyle.Look, W1-16), in the page's own colours.
    var body: some View {
        let fill = Color(hex: ChapterLayout.highlightColors[color]?.light ?? "#f5e8aa")
        let ink = Color(hex: ChapterLayout.inkColors[color]?.light ?? "#b08800")
        let looks = Set(HighlightStyle.named(style)?.looks ?? [.highlight])
        let underline: Text.LineStyle.Pattern? = looks.contains(.dashDotUnderline) ? .dashDot
            : looks.contains(.dottedUnderline) ? .dot
            : looks.isDisjoint(with: [.underline, .thinUnderline, .doubleUnderline, .thickDoubleUnderline]) ? nil : .solid
        let words = !looks.isDisjoint(with: [.coloredWords, .bold, .italic, .smallCaps]) ? ink : looks.contains(.fire) ? Color(hex: "#c2410c") : Color.primary
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(looks.contains(.solid) ? ink.opacity(0.45) : looks.contains(.highlight) ? fill : .clear)
            Text("Aa")
                .font(.system(size: looks.contains(.larger) ? 12 : 10, weight: looks.contains(.bold) ? .bold : .regular))
                .italic(looks.contains(.italic))
                .underline(underline != nil, pattern: underline ?? .solid, color: ink)
                .strikethrough(looks.contains(.strike), color: ink)
                .foregroundStyle(words)
                .shadow(color: looks.isDisjoint(with: [.shadow, .glow, .fire]) ? .clear : ink.opacity(0.8),
                        radius: looks.contains(.shadow) ? 0.5 : 2, x: looks.contains(.shadow) ? 1 : 0, y: looks.contains(.shadow) ? 1 : 0)
                .modifier(SmallCaps(on: looks.contains(.smallCaps)))
        }
        .frame(width: 26, height: 20)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary.opacity(0.3)))
    }

    private struct SmallCaps: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View {
            if on { content.font(.system(size: 10).smallCaps()) } else { content }
        }
    }

    static func describe(_ m: Mark) -> String {
        m.presetName.isEmpty ? "\(HighlightStyle.named(m.style)?.label ?? m.style), \(m.color)" : m.presetName
    }
}

/// No Scripture in the reader yet: why, from what this device sees, and what to do
/// (ScriptureReadinessView, the newcomer walkthrough's idea 1).
struct EmptyLibraryView: View {
    var body: some View { ScriptureReadinessView() }
}

enum Documents {
    static var importFolder: URL { URL.documentsDirectory.appending(path: "Import", directoryHint: .isDirectory) }
}

/// Reader options: the page's look (White or Dark, the typeface, size, spacing, line length:
/// ReadingLookViews.swift, decision 62) and, as the web app's toolbar has them, the Greek or Hebrew
/// under each verse, NASB's translators' notes and italics, its headings; and whether the toolbar's
/// buttons show their names. "Aa" rather than a book, so it isn't taken for the commentary or the
/// books (newcomer walkthrough F1, idea 71). A panel since 2026-10-07, so the look shows as it's chosen.
struct ReaderOptionsMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // The panel opens from the page's running head (ReaderView.header), not from this button:
        // in the toolbar's overflow menu a popover on the button had nothing to stand on.
        Button { model.readerOptionsOpen.toggle() } label: { ToolbarFace(name: "Reader options", icon: "textformat") }
            .accessibilityIdentifier("readerOptions")
            #if DEBUG && os(iOS)
            // `WOL_READER_OPTIONS=1`: open at launch, to be seen in a simulator's screenshot (the
            // Mac's debug run draws the panel alone, DebugScene.renderWindow).
            .task {
                guard ProcessInfo.processInfo.environment["WOL_READER_OPTIONS"] == "1" else { return }
                try? await Task.sleep(for: .seconds(2))
                model.readerOptionsOpen = true
            }
            #endif
            .accessibilityLabel("Reader options: white or dark, text size, typeface, line spacing, Greek and Hebrew, another translation, translators’ notes, headings, button names")
            .help("Reader options: white or dark, text size, typeface, line spacing and length, Greek and Hebrew under the text, another translation beside \(StudyBible.id), \(StudyBible.isPublicEdition ? "translators’ notes" : "NASB’s translators’ notes and italics"), section headings, the chapter map, glosses beside the verses, button names")
    }
}

/// A translators' note, opened from its footnote letter: its words (with their italics) and what
/// NASB's abbreviations in it mean.
struct NasbNoteCard: View {
    @Environment(AppModel.self) private var model
    let open: AppModel.OpenNote

    var body: some View {
        let meanings = NasbPieces.meanings(open.note.text)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.shownBible.map { "\($0.source.short) footnote \(open.note.letter) · \(open.reference)" }
                     ?? "Translators’ note \(open.note.letter) · \(open.reference)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { model.openNote = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close the note")
            }
            // Its references are links, previewed and followed as everywhere ("v. 5": this verse's chapter).
            PassageText(model.linked((try? AttributedString(markdown: open.note.text)) ?? AttributedString(open.note.text),
                                     context: References.parse(open.reference, books: model.referenceBooks).flatMap {
                                         if case .passage(let ref) = $0 { ref } else { nil } }))
                .font(.study(16))
                .textSelection(.enabled)
            if !meanings.isEmpty, !model.showsOtherBible {
                Text(meanings.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sheet)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
    }
}

/// The Bible on the page, as the running head names it ("NASB95", "ESV · with NASB95"), and the menu
/// to change it: NASB95 (the study text) or any translation the library holds as the page's only
/// text, and another under each verse (BibleSwitcher.swift, decision 66).
/// Every Bible, for a Bible tab of its own (the Bible menu's and a Bible tab's Open in New Tab).
struct NewBibleTabChoices: View {
    @Environment(AppModel.self) private var model
    /// One was chosen (a tab's menu for a finger closes).
    var chosen: () -> Void = {}

    var body: some View {
        Button("\(StudyBible.id) · your study text") {
            chosen()
            model.openBibleTab(AppModel.studyBible)
        }
        ForEach(model.openLibrary.readingChoices()) { source in
            Button("\(source.short) · \(source.name)" + (model.openLibrary.coverage(source).map { " (\($0))" } ?? "")) {
                chosen()
                model.openBibleTab(source.id)
            }
        }
    }
}

struct BibleMenu: View {
    @Environment(AppModel.self) private var model
    var color: Color

    var body: some View {
        let choices = model.openLibrary.readingChoices()
        let chosen = model.readerOptions.bible.isEmpty ? AppModel.studyBible : model.readerOptions.bible
        let under = model.openLibrary.besideChoices().filter { $0.id != chosen }
        Menu {
            Picker("Bible on the page", selection: Binding(get: { chosen }, set: { model.readBible($0) })) {
                Text("\(StudyBible.id) · your study text").tag(AppModel.studyBible)
                // A Bible of part of the Bible says which part (the OEB, Onkelos, the SR).
                ForEach(choices) { source in
                    Text("\(source.short) · \(source.name)" + (model.openLibrary.coverage(source).map { " (\($0))" } ?? "")).tag(source.id)
                }
            }
            .pickerStyle(.inline)
            // Any Bible by itself in a tab of its own, this one staying as it is (decision 116).
            Menu("Open in New Tab") { NewBibleTabChoices() }
            if let wanted = model.chosenBible, model.chapter != nil, !model.showsOtherBible, model.surface == nil {
                Text(BibleCoverage.missing(wanted.short, book: model.location.book, part: model.openLibrary.coverage(wanted)))
            }
            Picker("Under each verse", selection: Binding(get: { model.readerOptions.parallel }, set: { model.readerOptions.parallel = $0 })) {
                Text("Nothing under the verses").tag("")
                if chosen != AppModel.studyBible { Text("\(StudyBible.id) · your study text").tag(AppModel.studyBible) }
                ForEach(under) { source in
                    Text("\(source.short) · \(source.name)" + (model.openLibrary.coverage(source).map { " (\($0))" } ?? "")).tag(source.id)
                }
            }
            .pickerStyle(.menu)
            // Every Bible that has the chapter in turn, keeping the verse (⌥⌘← ⌥⌘→ from the keyboard).
            if model.surface == nil, model.chapter != nil, !choices.isEmpty {
                Button("Next Bible (⌥⌘→)") { model.stepBible(1) }
                Button("Previous Bible (⌥⌘←)") { model.stepBible(-1) }
            }
            // The books the 66 don't hold (the Apocrypha, the Septuagint's own) are read on their own page.
            if model.openLibrary.hasOtherBooks {
                Divider()
                Button("Books Outside the 66…") { model.openLibraryPage(.otherBooks) }
            }
        } label: {
            // A chip at the page's head, as the board draws it ("BSB ⌄").
            HStack(spacing: 4) {
                Text(model.pageBibleName)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(Device.isPhone ? .footnote.weight(.semibold) : .caption2.weight(.semibold)).tracking(1.2).foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
            // The iPhone's 44-point touch, the chip drawn as it is.
            .frame(minHeight: Device.isPhone ? 44 : 0)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityIdentifier("bibleMenu")
        .accessibilityLabel("\(model.pageBibleName) on the page. Choose another Bible")
        .help("The Bible on the page: \(StudyBible.id), your study text, or another to read alone (your notes and highlights show by verse), and another under each verse")
    }
}

/// Reader options' panel (the head's Aa, the iPhone's ⋯ › Reader Options), presented from the
/// page's head, which every layout keeps (W1-47: on the Bible's chip, a narrow head that dropped the
/// chip opened nothing).
private struct ReaderOptionsPresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    let on: Bool

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            #if os(macOS)
            .popover(isPresented: on ? $model.readerOptionsOpen : .constant(false), arrowEdge: .bottom) { ReaderOptionsPanel().environment(model) }
            #else
            .popover(isPresented: on ? $model.readerOptionsOpen : .constant(false), arrowEdge: .top) {
                // On the iPhone a sheet: half the screen first, so the page shows the change.
                ReaderOptionsPanel().environment(model)
                    .presentationDetents(Device.isPhone ? [.medium, .large] : [.large])
                    .presentationDragIndicator(Device.isPhone ? .visible : .automatic)
                    // The appearance picked here, at once (W1-93): a presentation keeps the scheme it
                    // opened with, so the panel stayed dark after Light. Named outright, never nil
                    // (going back to nil doesn't undo a scheme a presentation took).
                    .environment(\.colorScheme, Self.scheme)
                    .preferredColorScheme(Self.scheme)
            }
            #endif
    }

    #if os(iOS)
    /// Light or Dark as chosen, or as the device is (the screen's own style, not the windows' override).
    @MainActor static var scheme: ColorScheme {
        ReadingLook.shared.colorScheme ?? (UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light)
    }
    #endif
}

#if os(iOS)
/// Share quote…'s sheet on the iPhone and iPad (lane plain-quote): the plain quote as text, so the
/// sheet has Copy (the plain copy) beside Messages, Mail and Notes.
@MainActor
enum QuoteShare {
    /// `from`: More's place in the window, where the iPad's popover points.
    static func present(_ text: String, from: CGRect) {
        // After the More menu has gone, from the front window's topmost controller.
        DispatchQueue.main.async {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .filter { $0.activationState == .foregroundActive }.compactMap(\.keyWindow)
            guard let window = windows.first, var top = window.rootViewController else { return }
            while let shown = top.presentedViewController, !shown.isBeingDismissed { top = shown }
            let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
            if let popover = sheet.popoverPresentationController {
                // The iPad's popover, from More in the selection bar.
                popover.sourceView = window
                popover.sourceRect = from.isEmpty ? CGRect(x: window.bounds.midX, y: window.bounds.maxY - 80, width: 1, height: 1) : from
                popover.permittedArrowDirections = .any
            }
            top.present(sheet, animated: true)
        }
    }
}
#endif


/// The selection bar's More: Pin to <board> (lane board-zones-pin). The board on screen first when it's this
/// book's (or of no book), then this book's other boards; several make it a menu; none offers a new board for
/// the book. Left off on the iPhone (its board is read-only) and on a book's words.
private struct PinToBoardMenuItems: View {
    @Environment(AppModel.self) private var model
    let anchor: Anchor?

    var body: some View {
        let boards = model.pinBoards(for: anchor)
        let name: (StudyBoard) -> String = { $0.title.isEmpty ? model.actions.boardBook($0) : $0.title }
        if boards.count == 1, let board = boards.first {
            Button { model.pinNow(to: board, fromBar: true) } label: { Label("Pin to \(name(board))", systemImage: "pin") }
                .accessibilityIdentifier("selection-pinTo")
        } else if boards.count > 1 {
            Menu {
                ForEach(boards, id: \.uid) { board in
                    Button(name(board)) { model.pinNow(to: board, fromBar: true) }
                }
            } label: { Label("Pin to Study Board", systemImage: "pin") }
            .accessibilityIdentifier("selection-pinTo")
        } else if let anchor, anchor.isScripture {
            Button {
                do {
                    let board = try model.actions.createStudyBoard(title: "", book: anchor.book)
                    model.changed()
                    model.pinNow(to: board, fromBar: true)
                } catch { model.showMessage(error.localizedDescription) }
            } label: { Label("Pin to a New Board for \(anchor.book)", systemImage: "pin") }
            .accessibilityIdentifier("selection-pinTo")
        }
    }
}
