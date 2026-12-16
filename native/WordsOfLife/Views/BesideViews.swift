import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The column beside the text (the web app's src/CommentaryBeside.tsx, and since 2026-10-16 Logos's
/// tab group, docs/lanes/beside-tabs.md): everything open there is a tab in one strip (commentaries,
/// books, Every work, his handwriting, a sermon's outline; Model/BesideTabs.swift), and one or two of
/// them show, side by side where the column has room, else taking turns. Each linked tab follows the
/// reading: a commentary keeps the entry for the verse being read (the selection while it's on
/// screen, else the first verse at the top) at the top; a book turns with the Bible. Where the reader
/// hasn't room for it beside the text (an iPad in portrait or Split View, an iPhone), or "The Bible
/// and One Below" put it there, it sits below the text (ReaderLayout).
///
/// Every size here is a share of the room the reader offers (`room`, measured by the reader's
/// flexible frame), never of what the column or its tabs drew: the column's width beside the text,
/// its height below it, and the first of two tabs' width (decision 11, docs/ipad-reliability.md).
/// Each tab's view is its own `AnyView`, so no one generic type spans the column.
struct CommentaryBeside: View {
    @Environment(AppModel.self) private var model
    /// The reader's size, which the column's own is worked out from.
    let room: CGSize
    /// Below the text rather than beside it.
    var below = false
    /// The column's share of the reader's width beside the text (0: its usual width), and a width
    /// dragged before shares, which counts until it's dragged again.
    @AppStorage(AppModel.BesideKeys.share) private var savedShare = 0.0
    @AppStorage(AppModel.BesideKeys.legacyWidth) private var legacyWidth = 0.0
    /// Two side by side: the first's share of the column (0: half).
    @AppStorage(AppModel.BesideKeys.split) private var savedSplit = 0.0
    /// Below the text: its share of the reader's height (0: the usual).
    @AppStorage(AppModel.BesideKeys.heightShare) private var savedHeightShare = 0.0
    /// A tapped word at the top (decision 108): its share of the column's height (0: the usual).
    @AppStorage(AppModel.BesideKeys.wordShare) private var savedWordShare = 0.0
    @State private var dragFrom: Double?
    @State private var splitFrom: Double?
    @State private var wordFrom: Double?

    var body: some View {
        // Beside the iPad's pad with only the Word tab open: the word alone (lane Every tab, E3).
        if AppModel.columnsAreTabs, model.besideTabs.isEmpty { wordAlone } else { column }
    }

    /// The tapped word alone in the column's place, as the Word tab shows it.
    private var wordAlone: some View {
        WordTabPage()
            .frame(width: below ? nil : ReaderLayout.besideWidth(share: savedShare, legacyWidth: legacyWidth, columns: 1, readerWidth: room.width),
                   height: below ? ReaderLayout.belowHeight(share: savedHeightShare, readerHeight: room.height) : nil)
            .background(Theme.sheet)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("beside.column")
    }

    @ViewBuilder private var column: some View {
        let tabs = model.besideTabs
        let shown = tabs.shown.isEmpty ? [AppModel.usualCommentary] : tabs.shown
        let width = below ? Double(room.width)
            : ReaderLayout.besideWidth(share: savedShare, legacyWidth: legacyWidth, columns: shown.count, readerWidth: room.width)
        let together = shown.count < 2 || ReaderLayout.sideBySide(shown.count, width: width)
        // Below the text, Every work alone: its head takes the strip's buttons, under ⋯, and the
        // selection's bar is the top (decision 93), so the verse and chapter are named once.
        let condensed = below && tabs.ids == [EveryWork.columnID]
        // The column's height, as the reader offers it (never what the column drew).
        let height = below ? ReaderLayout.belowHeight(share: savedHeightShare, readerHeight: room.height) : Double(room.height)
        VStack(spacing: 0) {
            if below { heightHandle }
            if below, model.selection != nil, model.surface == nil { SelectionBar(docked: true) }
            if !condensed {
                BesideTabStrip(below: below, together: together)
                Divider()
            }
            // A tapped word and its Greek sentence, over the tabs (decision 108).
            if let word = model.wordBeside {
                WordBesidePanel.panel(word, model: model)
                    .frame(height: WordBesidePanel.height(share: savedWordShare, column: height))
                wordHandle(column: height)
            }
            panes(shown, together: together, width: width, condensed: condensed)
        }
        .frame(width: below ? nil : width,
               height: below ? ReaderLayout.belowHeight(share: savedHeightShare, readerHeight: room.height) : nil)
        .background(Theme.sheet)
        .overlay(alignment: .leading) { if !below { resizer(columns: shown.count) } }
        // ⇧⌘] and ⇧⌘[ as well as ⌃Tab (the Go menu's): the next and previous tab, while it's here.
        .background { tabKeys }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("beside.column")
    }

    // MARK: The tabs showing

    /// One tab, two side by side with a divider between, or (no room for two) the one with the focus.
    private func panes(_ shown: [String], together: Bool, width: Double, condensed: Bool) -> AnyView {
        if shown.count == 2, together {
            let first = ReaderLayout.splitWidth(share: savedSplit, width: width)
            return AnyView(HStack(spacing: 0) {
                pane(shown[0], side: 0, width: first, condensed: false)
                    .frame(width: first)
                splitter(width: width)
                pane(shown[1], side: 1, width: width - first - ReaderLayout.splitGap, condensed: false)
                    .frame(maxWidth: .infinity)
            })
        }
        let side = together ? 0 : min(model.besideTabs.active, shown.count - 1)
        return pane(shown[side], side: side, width: width, condensed: condensed)
    }

    /// One tab's view, swiped (below the text) to the next or previous, and taking a tab dropped on
    /// it: there, or (one showing) beside it when dropped on its right half.
    private func pane(_ id: String, side: Int, width: Double, condensed: Bool) -> AnyView {
        let book = model.location.book, chapter = model.location.chapter
        let linked = model.isBesideLinked(id)
        var content: AnyView
        if HandwritingColumn.parse(id) != nil {
            // A note's handwriting, read large (HandwritingReader).
            content = AnyView(HandwritingReader(column: id, close: { model.closeHandwriting() }))
        } else if let uid = OutlineColumn.parse(id) {
            // A sermon's outline: the church's PDF or picture, or pasted words (SermonOutlineViews.swift).
            content = AnyView(OutlineReader(uid: uid, close: { model.closeOutline() }))
        } else if let session = model.besideSession(id) {
            // A book (BookReader), following the Bible when it's linked.
            content = AnyView(BookReader(session: session, beside: true, closeColumn: { model.closeBesideTab(id) })
                .frame(maxWidth: .infinity))
        } else if id == EveryWork.columnID {
            // Every work on the verse being read, one card each (decision 90).
            content = AnyView(EveryWorkStack(place: everyWorkPlace(book: book, chapter: chapter, linked: linked), beside: true, oneWork: {
                model.besideTabs.replace(id, with: AppModel.usualCommentary)
            }, accessory: condensed ? AnyView(BesideCondensedButtons()) : nil)
            .frame(maxWidth: .infinity))
        } else if id == VerseByVerse.columnID {
            // Your works through the chapter, verse by verse (lane Verse by verse).
            content = AnyView(VerseByVerseColumn(focus: linked ? model.readingVerse : model.selection?.start, oneWork: {
                model.besideTabs.replace(id, with: AppModel.usualCommentary)
            }, everything: {
                // Everything alongside (opened, or brought forward), never in this tab's place.
                FeatureUse.count(.everyWorkEverything)
                AppModel.viewDefaults.set(EveryWork.Mode.everything.rawValue, forKey: "verseColumnModeBeside")
                model.openBesideTab(EveryWork.columnID)
            }))
        } else {
            content = AnyView(BesideColumn(source: id, focus: linked ? model.readingVerse : model.selection?.start, choose: { chosen in
                model.besideTabs.replace(id, with: chosen)
                if side == 0, !chosen.hasPrefix("vault-"), chosen != Sermons.preached.id { AppModel.viewDefaults.set(chosen, forKey: "nativeCommentary") }
            }, everyWork: {
                // The cards, not At a glance: he asked for every work (Codex, Commentary order round 1).
                AppModel.viewDefaults.set("every", forKey: "verseColumnModeBeside")
                if model.besideTabs.contains(EveryWork.columnID) { model.openBesideTab(EveryWork.columnID) } else { model.besideTabs.replace(id, with: EveryWork.columnID) }
            }, verseByVerse: {
                if model.besideTabs.contains(VerseByVerse.columnID) { model.openBesideTab(VerseByVerse.columnID) } else { model.besideTabs.replace(id, with: VerseByVerse.columnID) }
            }, everything: {
                FeatureUse.count(.everyWorkEverything)
                AppModel.viewDefaults.set(EveryWork.Mode.everything.rawValue, forKey: "verseColumnModeBeside")
                if model.besideTabs.contains(EveryWork.columnID) { model.openBesideTab(EveryWork.columnID) } else { model.besideTabs.replace(id, with: EveryWork.columnID) }
            }))
        }
        // w1-inductive: Observe first: other writers' commentary waits while a study observes (beside
        // the iPad's drawing box, and below the chapter on the iPhone); the cross references stay.
        if model.besideSession(id) == nil, ObserveFirst.holdsBack(column: id) {
            let inner = content
            content = AnyView(ObserveFirstGate { inner })
        }
        // Beside the iPad's drawing box, where the column's tabs show here: a commentary's or Every
        // work's cross references at its top, as in its tab (lane Cross refs in the column). Never
        // the iPhone's column below the text.
        if ColumnCrossRefs.shows, AppModel.hasCrossRefsBand(id), model.besideSession(id) == nil {
            let inner = content
            content = AnyView(WithColumnCrossRefs(place: model.crossRefsPlace(linked: linked)) { inner })
        }
        return AnyView(content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .simultaneousGesture(swipe, including: below ? .all : .subviews)
            .dropDestination(for: String.self) { items, at in
                guard let dropped = items.lazy.compactMap(BesideTabDrag.id).first, model.besideTabs.contains(dropped) else { return false }
                // One showing, dropped on its right half: the two side by side.
                let split = model.besideTabs.shown.count == 1 && model.besideTabs.side(of: dropped) == nil && at.x > width / 2
                model.besideTabs.place(dropped, side: split ? 1 : side)
                model.besideOpen = true
                return true
            }
            // Where the tab shows, as an element of its own behind it: an identifier on the tab's view
            // would replace the tab's own (Every work's "every-work", which ThreePaneUITests finds).
            .background {
                Color.clear
                    .accessibilityElement()
                    // The iPhone's one column has no sides (lane BOOK, W1-91).
                    .accessibilityLabel(Device.isPhone ? "Showing: \(model.besideTabTitle(id))"
                                        : side == 0 ? "Showing on the left: \(model.besideTabTitle(id))" : "Showing on the right: \(model.besideTabTitle(id))")
                    .accessibilityIdentifier("beside.pane.\(side)")
            })
    }

    /// Below the text, a swipe across the tab showing goes to the next or previous one (Logos's
    /// phone); a scroll up or down is left alone.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                let dx = drag.translation.width, dy = drag.translation.height
                guard below, abs(dx) > 90, abs(dx) > 2.2 * abs(dy) else { return }
                withAnimation(.easeOut(duration: 0.15)) { model.stepBesideTab(dx < 0 ? 1 : -1) }
            }
    }

    // MARK: Dividers

    /// The column's left edge: drag to resize (nearly to the right edge puts the column away),
    /// double-click (double-tap) to go back to its usual width. A fingertip's width on iPhone and
    /// iPad, with a grip to show it's there.
    private func resizer(columns: Int) -> some View {
        ZStack {
            Color.clear
            #if os(iOS)
            Capsule().fill(.secondary.opacity(0.45)).frame(width: 4, height: 36)
            #endif
        }
        .frame(width: Self.grip)
        .contentShape(Rectangle())
        .offset(x: -Self.grip / 2)
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { drag in
                let from = dragFrom ?? ReaderLayout.besideWidth(share: savedShare, legacyWidth: legacyWidth, columns: columns, readerWidth: room.width)
                dragFrom = from
                savedShare = ReaderLayout.besideShare(width: from - drag.translation.width, readerWidth: room.width)
                legacyWidth = 0
            }
            .onEnded { drag in
                let from = dragFrom ?? 0
                dragFrom = nil
                if ReaderLayout.closesBeside(draggedWidth: from - drag.translation.width) {
                    // Dragged to the edge: the column goes, its width as it was before.
                    savedShare = ReaderLayout.besideShare(width: from, readerWidth: room.width)
                    model.besideOpen = false
                }
            })
        .onTapGesture(count: 2) { savedShare = 0; legacyWidth = 0 }
        #if os(macOS)
        .onHover { inside in
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        #endif
        .help("Drag to resize the column beside the text (to the edge to put it away); double-click for its usual width")
        .accessibilityElement()
        .accessibilityLabel("Resize the commentary")
        .accessibilityIdentifier("beside.resize")
    }

    /// Below the text: a handle along the top to drag it taller or shorter (to the foot puts it
    /// away); double-tap for the usual.
    private var heightHandle: some View {
        Capsule().fill(.secondary.opacity(0.45)).frame(width: 40, height: 5)
            .frame(maxWidth: .infinity, minHeight: Self.grip)
            .contentShape(Rectangle())
            .overlay(alignment: .top) { Divider() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = dragFrom ?? ReaderLayout.belowHeight(share: savedHeightShare, readerHeight: room.height)
                    dragFrom = from
                    let height = ReaderLayout.belowHeight(share: (from - drag.translation.height) / max(1, room.height), readerHeight: room.height)
                    savedHeightShare = height / max(1, room.height)
                }
                .onEnded { drag in
                    let from = dragFrom ?? 0
                    dragFrom = nil
                    if ReaderLayout.closesBelow(draggedHeight: from - drag.translation.height) {
                        savedHeightShare = from / max(1, room.height)
                        model.besideOpen = false
                    }
                })
            .onTapGesture(count: 2) { savedHeightShare = 0 }
            .accessibilityElement()
            .accessibilityLabel("Resize the commentary")
            .accessibilityHint("Drag up or down; to the foot to put it away")
            .accessibilityIdentifier("beside.height")
    }

    /// Under a tapped word's panel: drag to make it taller or shorter; double-click (double-tap)
    /// for its usual height.
    private func wordHandle(column: Double) -> some View {
        Capsule().fill(.secondary.opacity(0.45)).frame(width: 40, height: 4)
            .frame(maxWidth: .infinity, minHeight: Self.grip)
            .background(Theme.sheet)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Divider() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = wordFrom ?? WordBesidePanel.height(share: savedWordShare, column: column)
                    wordFrom = from
                    savedWordShare = WordBesidePanel.share(height: from + drag.translation.height, column: column)
                }
                .onEnded { _ in wordFrom = nil })
            .onTapGesture(count: 2) { savedWordShare = 0 }
            #if os(macOS)
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            #endif
            .help("Drag to give the word more or less of the column; double-click for its usual height")
            .accessibilityElement()
            .accessibilityLabel("Resize the word")
            .accessibilityHint("Drag up or down")
            .accessibilityIdentifier("wordBeside.resize")
    }

    /// Between two tabs side by side: drag to share the column out; double-click for halves.
    private func splitter(width: Double) -> some View {
        ZStack {
            Rectangle().fill(Theme.window)
            Capsule().fill(.secondary.opacity(0.45)).frame(width: 3, height: 32)
        }
        .frame(width: ReaderLayout.splitGap)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.rule).frame(width: 0.5) }
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.rule).frame(width: 0.5) }
        .overlay {
            // A finger needs more than the gap to catch.
            Color.clear
                .frame(width: ReaderLayout.splitGap + 14)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let from = splitFrom ?? ReaderLayout.splitWidth(share: savedSplit, width: width)
                        splitFrom = from
                        savedSplit = ReaderLayout.splitShare(x: from + drag.translation.width, width: width)
                    }
                    .onEnded { _ in splitFrom = nil })
                .onTapGesture(count: 2) { savedSplit = 0 }
                #if os(macOS)
                .onHover { inside in
                    if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                }
                #endif
        }
        .help("Drag to share the column between the two; double-click for halves")
        .accessibilityElement()
        .accessibilityLabel("Divider between the two tabs beside the text")
        .accessibilityIdentifier("beside.split")
    }

    #if os(iOS)
    static let grip: CGFloat = 22
    #else
    static let grip: CGFloat = 8
    #endif

    /// The keys that step through the tabs besides the Go menu's ⌃Tab: ⇧⌘] and ⇧⌘[, as Safari and
    /// Logos take them.
    private var tabKeys: some View {
        HStack {
            Button("Next Tab Beside the Text") { model.stepBesideTab(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab Beside the Text") { model.stepBesideTab(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The commentary Every work gives way to: the one chosen last (never Every work itself).
    static var oneWorkSource: String { AppModel.usualCommentary }

    /// The verses Every work is on beside the text: those selected, else the verse being read
    /// (linked), else the first.
    private func everyWorkPlace(book: String, chapter: Int, linked: Bool) -> VersePlace {
        if let s = model.selection { return VersePlace(book: book, chapter: chapter, start: s.start, end: s.end) }
        let verse = (linked ? model.readingVerse : nil) ?? 1
        return VersePlace(book: book, chapter: chapter, start: verse, end: verse)
    }
}

/// One commentary in a tab, chosen in SourceChooser with what each has here.
struct BesideColumn: View {
    @Environment(AppModel.self) private var model
    let source: String
    let focus: Int?
    /// Another source in this tab's place.
    let choose: (String) -> Void
    /// At the head's end: a column tab's + (lane Every tab, E3).
    var accessory: AnyView? = nil
    /// This tab turned into Every work on the same verses (lane Commentary order).
    var everyWork: (() -> Void)? = nil
    /// This tab turned into Your works, verse by verse, through the chapter (lane Verse by verse).
    var verseByVerse: (() -> Void)? = nil
    /// This tab turned into Everything on the same verses: the whole library, then the chapter or
    /// the book (Every Source's third mode, lane Everything beside).
    var everything: (() -> Void)? = nil
    @State private var choosing = false

    var body: some View {
        let book = model.location.book, chapter = model.location.chapter
        // Both read once per chapter (OpenLibraryMemo): the column redraws at every verse scrolled.
        let commentaries = model.openLibrary.columnSources(book: book, chapter: chapter)
        let commentary = model.columnCommentary(source, book: book, chapter: chapter)
        VStack(spacing: 0) {
            // The column's source, chosen with what each has here (newcomer walkthrough, idea 37).
            let verses = model.selection.map { ($0.start, $0.end) } ?? focus.map { ($0, $0) }
            let chapterLabel = book == "Psalms" ? "Psalm \(chapter)" : "\(book) \(chapter)"
            let versesLabel = verses.map { "\(chapter):\($0.0)" + ($0.1 != $0.0 ? "–\($0.1)" : "") }
            // Its ideal width is a short name's, so the head's choice below (ViewThatFits) asks whether
            // the chips fit beside a name cut short, not beside the longest name; it takes what's left.
            // `ideal`: how short the name may be cut before the chips give way (120, then 56: the
            // head before lane Everything beside cut it as short as the chips needed).
            let chooser = { (ideal: CGFloat) in AnyView(
                SourceChooserButton(current: commentary.map { c in
                                        SourceChoice.column(.init(source: c.source, count: c.entries.count, overview: c.overview != nil),
                                                            entries: c.entries, group: "", order: 0, start: verses?.0, end: verses?.1)
                                    },
                                    fallback: source, chapterLabel: chapterLabel, versesLabel: versesLabel, open: $choosing)
                    .frame(minWidth: 0, idealWidth: ideal, maxWidth: .infinity, alignment: .leading)) }
            let tail = AnyView(headTail(book: book, chapter: chapter, asBook: commentaries.contains(where: { $0.id == source })))
            Group {
                if everyWork == nil && verseByVerse == nil && everything == nil {
                    AnyView(HStack(spacing: 6) { chooser(120); tail })
                } else {
                    // Chosen from the width offered, so none is ever cut off the head's end (lane
                    // Everything beside): the chips by name, the name cut shorter first; then Every
                    // source and Verse by verse still one tap each, Everything in Show; only where
                    // neither fits, one Show menu holding all three (the screen walk: the two
                    // chips he had were never to cost a second tap where they used to fit).
                    AnyView(ViewThatFits(in: .horizontal) {
                        AnyView(HStack(spacing: 6) { chooser(120); showChips(everything: true); tail })
                        AnyView(HStack(spacing: 6) { chooser(56); showChips(everything: true); tail })
                        if everything != nil {
                            AnyView(HStack(spacing: 6) { chooser(56); showChips(everything: false); showMenu(all: false); tail })
                        }
                        AnyView(HStack(spacing: 6) { chooser(56); showMenu(all: true); tail })
                    })
                }
            }
            // On the head, not the chooser: the chooser is in both of the head's layouts, and one
            // popover must open whichever shows (ux-integrator, branch review).
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                SourceChooser(title: AppModel.columnsAreTabs ? "Commentary" : "Commentary beside the text", chapterLabel: chapterLabel, versesLabel: versesLabel,
                              choices: model.columnChoices(book: book, chapter: chapter, start: verses?.0, end: verses?.1),
                              current: [source], scope: .chapter, choose: choose)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            // The verse being read picks the entry at the top, in a view of its own (lane speed-audit).
            BesideScroll(commentary: commentary, others: commentaries, focus: focus, book: book, chapter: chapter,
                         lastVerse: model.chapter?.verses.last?.number ?? 999, choose: choose)
        }
        .frame(maxWidth: .infinity)
        // The lexicon a note's Greek links through, built on a worker before the first note needs it.
        .task { model.reference.warmLexicons() }
    }

    /// What else this tab can show on these verses, each by name (Everything left to Show's menu
    /// when `everything` is false).
    @ViewBuilder private func showChips(everything showsEverything: Bool) -> some View {
        if let everyWork {
            // All the works on the verses selected, in his order (lane Commentary order): the
            // study column's own chip (CommentaryInFull's "Every work · N").
            Button(action: everyWork) { Chip(text: "Every source", icon: "square.stack") }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Every commentary's words on these verses, one after another, your works first")
                .accessibilityIdentifier("column-every-work")
        }
        if let verseByVerse {
            // Your works through the chapter, each verse's comments together (lane Verse by verse).
            Button(action: verseByVerse) { Chip(text: "Verse by verse", icon: "list.bullet.indent") }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Your works mixed through the chapter, verse by verse, in your order")
                .accessibilityIdentifier("column-verse-by-verse")
        }
        if showsEverything, let everything {
            // The whole library on the verses, not the commentaries alone (lane Everything beside).
            Button(action: everything) { Chip(text: "Everything", icon: "square.stack.3d.up") }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Every book, sermon, father, confession and note of yours that cites these verses; then the chapter or the book")
                .accessibilityIdentifier("column-everything")
        }
    }

    /// The same three in one menu, where the head is too narrow for their names; Everything alone
    /// (`all` false) where Every source and Verse by verse still show as chips.
    private func showMenu(all: Bool) -> some View {
        Menu {
            if all, let everyWork {
                Button("Every source", systemImage: "square.stack", action: everyWork).accessibilityIdentifier("column-show-every-work")
            }
            if all, let verseByVerse {
                Button("Verse by verse", systemImage: "list.bullet.indent", action: verseByVerse).accessibilityIdentifier("column-show-verse-by-verse")
            }
            if let everything {
                Button("Everything", systemImage: "square.stack.3d.up", action: everything).accessibilityIdentifier("column-show-everything")
            }
        } label: {
            // The chip's look, a finger's target: in a slim tile this is the only way to the three.
            Chip(text: "Show", icon: "chevron.up.chevron.down")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .help(all ? "Every source, Verse by verse or Everything on these verses" : "Everything on these verses: the whole library")
        .accessibilityLabel("Show")
        .accessibilityIdentifier("column-show")
    }

    /// The head's end: the commentary read as a book, and the column's own buttons.
    private func headTail(book: String, chapter: Int, asBook: Bool) -> some View {
        HStack(spacing: 6) {
                if asBook {
                    // The commentary read through as a book, a chapter a page, notes and all.
                    Button {
                        // In a commentary's tab, the work opens in that tab's own tile, in front (on the
                        // iPad nothing else makes that tile the one works open in).
                        let work = Reading.BookID(kind: .commentary, id: source)
                        let tile = model.tiles.tile(holding: TabPage.column(source).id)?.id
                        model.openBook(work, page: Reading.PageID(book: work, key: book, number: chapter), paragraph: nil)
                        if let tile, model.tiles.contains(work.resource) {
                            model.tiles.move(work.resource, to: tile)
                            model.saveTabs()
                        }
                    } label: { Image(systemName: "book") }
                    .buttonStyle(.borderless)
                    .help("Read this commentary as a book: select its words for notes and highlights, linked to the Bible")
                    .accessibilityLabel("Read this commentary as a book")
                }
                if let accessory { accessory }
        }
    }
}

/// The column's entries with the one for the verse being read at the top: what depends on that
/// verse, kept small (lane speed-audit): the entries are laid out lazily, and each one's words are
/// made once (CommentTextMemo), so a verse scrolled costs the column a lookup, not a chapter read.
struct BesideScroll: View {
    let commentary: OpenLibrary.ChapterCommentary?
    let others: [OpenLibrary.ColumnSource]
    let focus: Int?
    let book: String
    let chapter: Int
    let lastVerse: Int
    let choose: (String) -> Void

    var body: some View {
        let current = focus.flatMap { OpenLibrary.entry(for: $0, in: commentary?.entries ?? []) }
        ScrollViewReader { proxy in
            ScrollView {
                BesideEntries(commentary: commentary, others: others, current: current, lastVerse: lastVerse, choose: choose)
                    .padding(.horizontal, 12).padding(.bottom, 24)
            }
            .onAppear { pin(proxy, current, animated: false) }
            .onChange(of: "\(commentary?.source.id ?? "")|\(book)|\(chapter)") { pin(proxy, current, animated: false) }
            .onChange(of: current) { pin(proxy, current, animated: true) }
        }
    }

    /// The entry for the verse being read at the top, or the column's top when every entry starts later.
    private func pin(_ proxy: ScrollViewProxy, _ current: Int?, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(current.map { "entry-\($0)" } ?? "top", anchor: .top) }
            } else {
                proxy.scrollTo(current.map { "entry-\($0)" } ?? "top", anchor: .top)
            }
        }
    }
}

/// A column's contents: the overview, Tyndale's profiles and themes, the entries in verse order
/// (those on the chapter as a whole last), the introduction and the credit.
struct BesideEntries: View {
    @Environment(AppModel.self) private var model
    let commentary: OpenLibrary.ChapterCommentary?
    let others: [OpenLibrary.ColumnSource]
    let current: Int?
    let lastVerse: Int
    let choose: (String) -> Void

    var body: some View {
        let book = model.location.book, chapter = model.location.chapter
        let place = book == "Psalms" ? "Psalm \(chapter)" : "\(book) \(chapter)"
        // Lazy: only the entries in view are built (a chapter of fifty was built whole at every redraw).
        LazyVStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: 1).id("top")
            if let c = commentary {
                if let overview = c.overview {
                    if c.entries.isEmpty {
                        Text("\(c.source.short) on \(place) as a whole").font(.caption.weight(.semibold))
                        LongText(text: overview, lines: 30, linked: CommentGreek.attributed(overview, source: c.source.id,
                                                                                             lexicon: model.reference.greekLexicon(for: overview)),
                                 context: PassageLinks.context(book, chapter))
                    } else {
                        DisclosureGroup("\(c.source.short) on \(place) as a whole") {
                            LongText(text: overview, lines: 12, linked: CommentGreek.attributed(overview, source: c.source.id,
                                                                                                 lexicon: model.reference.greekLexicon(for: overview)),
                                     context: PassageLinks.context(book, chapter))
                        }
                        .font(.caption)
                    }
                }
                if !c.articles.isEmpty { ArticleChips(articles: c.articles) }
                if c.entries.isEmpty && c.overview == nil {
                    // A known gap in the source as loaded says so (K&D's Song of Solomon), not "nothing on".
                    Text(model.openLibrary.hasGap(source: c.source.id, book: book) ? BibleCoverage.gap(c.source.short, book: book)
                         : "\(c.source.short) has nothing on \(place).").font(.caption).foregroundStyle(.secondary)
                    FlowLayout {
                        ForEach(others.filter { $0.count > 0 && $0.id != c.source.id }.prefix(6)) { s in
                            Button { choose(s.id) } label: { Chip(text: s.source.short, count: s.count) }.buttonStyle(.plain).help(s.source.name)
                        }
                    }
                }
                // A word study's Greek links to the word study when the note's verses have the word
                // (whether any entry has Greek was found when the chapter was read, not per redraw).
                let greek = c.source.kind != "vault" && (c.hasGreek ?? c.entries.contains { CommentGreek.hasGreek($0.text) })
                    ? model.reference.chapterGreek(book: book, chapter: chapter) : []
                ForEach(Array(c.entries.enumerated()), id: \.offset) { i, e in
                    if e.whole && (i == 0 || !c.entries[i - 1].whole) {
                        Text("On \(place) as a whole").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                    }
                    BesideEntry(entry: e, source: c.source.id, sourceName: c.source.name, greek: greek, current: i == current, lastVerse: lastVerse)
                        .id("entry-\(i)")
                }
                if c.introduction {
                    Button("\(c.source.short)’s introduction to \(book)") { model.libraryOpening = .introduction(book: book, source: c.source.id) }
                        .font(.caption).buttonStyle(.borderless)
                }
                Attribution(OpenLibrary.credit(c.source))
            } else if !model.openLibrary.isAvailable {
                Text("The commentaries aren’t on this device yet (README › Open library).").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Choose a commentary above.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One entry: its verses (a tap selects them in the text), the vault document it's from, its words.
struct BesideEntry: View {
    @Environment(AppModel.self) private var model
    let entry: OpenLibrary.ColumnEntry
    var source = ""
    /// The work's title, for a quotation's source line.
    var sourceName = ""
    var greek: [(verse: Int, words: [CommentGreek.Word])] = []
    let current: Bool
    let lastVerse: Int
    /// The work's short name before its verses, where several works' entries mix (Verse by verse).
    var work: String? = nil

    private var clippingSource: ClippingSource? {
        if let doc = entry.doc, let full = model.vault.document(doc.id) { return .vault(full.card, paragraph: 0) }
        if let sermon = entry.sermon, let full = model.sermons.sermon(sermon.id) { return .sermon(full.card, paragraph: sermon.at ?? 0) }
        return .commentary(source: source, title: sourceName, book: model.location.book, chapter: model.location.chapter, start: entry.verse, end: entry.last)
    }

    var body: some View {
        let last = min(entry.last, lastVerse)
        let picked = !entry.whole && model.selection.map { entry.verse <= $0.end && max(entry.last, entry.verse) >= $0.start } == true
        // The verse a work prints again before its note is folded behind As printed (lane printed-verse).
        let parts = entry.doc != nil ? nil : PrintedVerseMemo.shared.parts(
            source: source, book: model.location.book, chapter: model.location.chapter, verse: entry.verse, last: entry.last,
            text: entry.text, library: model.openLibrary)
        let note = parts?.note ?? entry.text
        VStack(alignment: .leading, spacing: 4) {
            AsPrintedRow(printed: parts?.printed, work: work ?? sourceName) {
                Button((work.map { "\($0) · " } ?? "") + OpenLibrary.span(entry, lastVerse: lastVerse)) {
                    model.show(PassageRef(book: model.location.book, chapter: model.location.chapter, verse: entry.verse,
                                          endVerse: last > entry.verse ? last : nil))
                }
                .font(.caption.weight(.semibold)).foregroundStyle(ContentKind.commentary.color).buttonStyle(.borderless)
                .help("Select these verses in the text")
            }
            // Into the note with its source (idea 42); a new note goes on the entry's verses.
            QuoteButton(quotation: Quotation(words: note, work: entry.doc?.title ?? sourceName,
                                             place: Quotation.place(book: model.location.book, chapter: model.location.chapter,
                                                                    verse: entry.verse, last: entry.last)
                                                 + (entry.sermon.map { ", with the sermon “\($0.title)”" } ?? "")),
                        passage: Daily.Passage(book: model.location.book, chapter: model.location.chapter,
                                               start: max(1, entry.verse), end: max(max(1, entry.verse), last)),
                        resolveClippingSource: { clippingSource })
            if let sermon = entry.sermon { SermonLinkButton(link: sermon) }
            if let doc = entry.doc {
                Button(doc.title) { model.vaultOpening = .init(id: doc.id, at: doc.at) }
                    .font(.callout.weight(.semibold)).buttonStyle(.borderless).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    Text(doc.described + (doc.label.map { " · on \($0)" } ?? "")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    if let watch = doc.watch {
                        Link(destination: watch) { Label(doc.at.map(VaultText.clock) ?? "Watch", systemImage: "play.circle") }.font(.caption2)
                    }
                }
            }
            // The words made once per entry (styled, Greek linked, references linked): CommentTextMemo.
            LongText(text: note, lines: note.count > 2400 ? 14 : 60,
                     ready: entry.doc != nil ? nil : CommentTextMemo.shared.text(
                        source: source, book: model.location.book, chapter: model.location.chapter, verse: entry.verse,
                        last: entry.last, text: entry.text, greek: greek, model: model),
                     context: PassageLinks.context(model.location.book, model.location.chapter, verse: entry.verse, last: entry.last))
                .opensWordStudies()
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(picked ? ContentKind.commentary.wash : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .leading) {
            if current { Rectangle().fill(ContentKind.commentary.color).frame(width: 3) }
        }
    }
}

/// A tapped word at the top of the column beside the text (decision 108): the word card as the
/// column's (WordCard's `.beside`), its Greek sentence open, scrolling within. Its height is a share
/// of the column's height as the reader offers it (ReaderLayout.wordHeight), dragged on the line
/// under it; nothing here is sized by what the card holds (decision 11).
enum WordBesidePanel {
    static func height(share: Double, column: Double) -> Double { ReaderLayout.wordHeight(share: share, column: column) }
    static func share(height: Double, column: Double) -> Double { ReaderLayout.wordShare(height: height, column: column) }

    /// Its own `AnyView`, so no one generic type spans the column (docs/ipad-reliability.md).
    static func panel(_ word: WordBeside, model: AppModel) -> AnyView {
        AnyView(ScrollView {
            WordCard(info: word.info, controls: word.controls, style: .beside)
        }
        .background(Theme.sheet)
        .environment(model))
    }
}
