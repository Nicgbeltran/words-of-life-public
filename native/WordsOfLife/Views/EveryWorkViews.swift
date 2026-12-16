import SwiftUI
import UniformTypeIdentifiers

/// Every work on the verse, one card each (Model/EveryWork.swift, decision 90): in the Commentary
/// tab ("Every work" beside "One work") and in the column beside the text, where it follows the
/// verse being read (the middle of the iPad's Bible, commentary and writing pad). Its layout is
/// chosen from the width it's offered (an outer GeometryReader), never from what its cards
/// measure (docs/ipad-reliability.md): narrow, the cards are smaller and can be one line each.
struct EveryWorkStack: View {
    @Environment(\.tileSlim) private var tileSlim
    @Environment(AppModel.self) private var model
    let place: VersePlace
    /// In the column beside the text: steps move the reader's selection, which the column follows.
    var beside = false
    /// Back to one work at a time (the tab's own choice, or the column's last commentary).
    var oneWork: (() -> Void)?
    /// Below the text (CommentaryBeside): the column's own buttons, at the end of a head of one
    /// row (decision 93); nil for the usual head.
    var accessory: AnyView? = nil

    @AppStorage("everyWorkOrder") private var orderName = EveryWork.Order.group.rawValue
    @AppStorage("everyWorkVerse") private var showVerse = true
    @AppStorage("everyWorkPassage") private var showPassage = true
    @AppStorage("everyWorkChapter") private var showChapter = false
    /// One line each: wide and narrow places keep their own choice (narrow starts with lines).
    @AppStorage("everyWorkLines") private var linesWide = false
    @AppStorage("everyWorkLinesNarrow") private var linesNarrow = true
    /// Where they differ, open or folded: open in a wide column, folded to a line in a narrow one.
    @AppStorage("everyWorkDiffer") private var differOpen = true
    @AppStorage("everyWorkDifferNarrow") private var differOpenNarrow = false
    @AppStorage("studyColumnRecentCommentaries") private var recent = ""
    /// All works or only the works he picked (CommentaryOrder), a choice of each device.
    @AppStorage("everyWorkOnlyChosen") private var onlyChosen = false
    @State private var choosingWorks = false
    /// At a glance or Every work: beside the text it starts at a glance, in the Commentary tab with
    /// every work (each place keeps its own choice on this device).
    @AppStorage("verseColumnModeBeside") private var modeBeside = "glance"
    @AppStorage("verseColumnModeTab") private var modeTab = "every"
    /// Everything's Verses, Chapter or Book (EverythingTab's own choice, kept on this device).
    @AppStorage("everythingScope") private var everythingScope = CitationSpread.Scope.verses.rawValue
    /// The writer the fathers' sheet opens at, for these verses (GlanceFathersSheet).
    @AppStorage("nativeFather") private var father = ""
    /// Notes › Context's open groups, so the study column's All N lands on Everything open.
    @AppStorage(ContextGroups.openKey) private var contextOpen = ContextGroups.openAtFirst

    @State private var memo = EveryWorkMemo()
    /// Every work on the verses, as its worker read them (nil until it has).
    @State private var ready: EveryWorkMemo.Ready?
    @State private var open: Set<String> = []
    /// A quote to mark in a work's text, from Where they differ.
    @State private var marked: [String: EveryWorkMark] = [:]
    /// At a glance's gathering (the Everything tab's), for the verses it was made for.
    @State private var gathered: (place: VersePlace, groups: [Citations.Group])?
    /// A card to scroll to once Every work shows (from At a glance).
    @State private var pending: String?

    /// Kinds Everything shows whole (an At a glance card's All N), and the one to scroll to.
    @State private var everythingOpen: [String] = []
    @State private var everythingTarget: String?
    @State private var fathersOpen = false

    /// At a glance, Every source or, beside the text, Everything (lane Everything beside).
    private var mode: EveryWork.Mode { EveryWork.Mode.read(beside ? modeBeside : modeTab, beside: beside) }
    private var glance: Bool { mode == .glance }
    private func setMode(_ mode: EveryWork.Mode) {
        if beside { modeBeside = mode.rawValue } else { modeTab = mode.rawValue }
        if mode == .everything { FeatureUse.count(.everyWorkEverything) }
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let narrow = width < 430
            let rail = width >= 820
            stack(width: width, narrow: narrow, rail: rail)
                .frame(width: width, height: geo.size.height)
        }
    }

    private var order: EveryWork.Order { EveryWork.Order(rawValue: orderName) ?? .group }
    private var showing: EveryWork.Showing { .init(verse: showVerse, passage: showPassage, chapter: showChapter) }

    private func stack(width: CGFloat, narrow: Bool, rail: Bool) -> some View {
        // Read on a worker once per verses (the .task below), never in the body: empty until then.
        let ready = self.ready?.place == place ? self.ready : memo.known(place)
        let items = ready?.items ?? []
        let reads = model.everyWorkReads(place)
        let template = model.commentaryOrder
        let sections = EveryWork.sections(items, order: order, showing: showing,
                                          recent: recent.split(separator: ",").map(String.init),
                                          template: template, onlyChosen: onlyChosen)
        let lines = narrow ? linesNarrow : linesWide
        let differences = ready?.differences
        // What At a glance and Everything share: gathered once for the verses (the task below).
        let groups = gathered?.place == place ? gathered?.groups : nil
        return VStack(spacing: 0) {
            EveryWorkHeader(place: place, items: items, reads: reads, narrow: narrow, beside: beside, mode: mode,
                            modes: EveryWork.Mode.offered(beside: beside),
                            // The verses' count: on Chapter or Book the list is another, and the line names none.
                            libraryWorks: everythingScope == CitationSpread.Scope.verses.rawValue ? groups.map(EveryWork.libraryWorks) : nil,
                            orderName: $orderName, showVerse: $showVerse, showPassage: $showPassage, showChapter: $showChapter,
                            lines: Binding(get: { lines }, set: { if narrow { linesNarrow = $0 } else { linesWide = $0 } }),
                            setMode: { everythingOpen = []; setMode($0) }, oneWork: oneWork, chosen: Set(template.works), onlyChosen: $onlyChosen,
                            chooseWorks: { choosingWorks = true }, compact: accessory != nil || tileSlim, accessory: accessory)
            Rectangle().fill(Theme.rule).frame(height: 0.5)
            if mode == .everything {
                // The whole library on the verses (the gathering needs none of the cards' reading).
                AnyView(everything(groups: groups, narrow: narrow) { showCard($0, mark: nil, items: items, lines: lines, narrow: narrow) })
            } else if ready == nil {
                // The works' place while a worker reads them (lane speed-audit, fix 2).
                AnyView(ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity))
            } else if glance {
                AnyView(VerseGlanceView(place: place, items: items, groups: groups,
                                        differences: differences, narrow: narrow, recent: template.leading(recent.split(separator: ",").map(String.init)),
                                        differOpen: $differOpenNarrow,
                                        showWork: { id, mark in showCard(id, mark: mark, items: items, lines: lines, narrow: narrow) },
                                        everyWork: { setMode(.every) },
                                        showAll: showAll))
            } else {
                AnyView(cards(items: items, reads: reads, sections: sections, template: template, lines: lines, differences: differences, narrow: narrow, rail: rail))
            }
        }
        .background(Theme.desk)
        .sheet(isPresented: $choosingWorks) {
            CommentaryOrderSheet { orderName = EveryWork.Order.mine.rawValue }
        }
        .sheet(isPresented: $fathersOpen) { GlanceFathersSheet(place: place) }
        // A kind opened whole is for the verses it was opened on.
        .onChange(of: place) { everythingOpen = []; everythingTarget = nil }
        // Every work's cards (the library read for some fifty works, and Where they differ) on a
        // worker, once per verses (lane speed-audit, fix 2); a verse read before shows at once.
        .task(id: place) {
            if let known = memo.known(place) { self.ready = known; return }
            let (library, sermons, groups) = (model.openLibrary, model.sermons, model.openLibrary.commentaryGroups)
            let built = await LatestSearch.onWorker { EveryWorkMemo.build(place, library: library, sermons: sermons, groups: groups) }
            guard !Task.isCancelled else { return }
            memo.store(built)
            self.ready = built
        }
        // At a glance and Everything gather the rest a moment after the verse settles (following the
        // reading, the verse changes as he scrolls), on a worker, once for both, and keep what they
        // gathered for each verse.
        .task(id: "\(place.label)|\(mode.gathers)") {
            guard mode.gathers, gathered?.place != place else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if let known = memo.knownCitations(place) { gathered = (place, known); return }
            let groups = await Citations.gatherLater(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                     library: model.openLibrary, commentaries: memo.known(place)?.all,
                                                     words: model.selectionWords(place.book, place.chapter, place.start, place.end),
                                                     around: model.aroundWords(place.book, place.chapter, place.start, place.end),
                                                     leading: model.commentaryOrder.leading(recent.split(separator: ",").map(String.init)))
            guard !Task.isCancelled else { return }
            memo.storeCitations(place, groups)
            gathered = (place, groups)
        }
        // Its own name without taking its cards' and buttons' (an identifier on a container replaces them).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("every-work")
    }

    /// Every Source's card for a work, open and scrolled to, from At a glance or Everything.
    private func showCard(_ id: String, mark: EveryWorkMark?, items: [EveryWork.Item], lines: Bool, narrow: Bool) {
        reveal(id, items: items)
        open.insert(id)
        marked[id] = mark
        if lines { if narrow { linesNarrow = false } else { linesWide = false } }
        pending = id
        setMode(.every)
    }

    /// An At a glance card's All N: beside the text, Everything on these verses with that kind
    /// whole and scrolled to; in the study column, Notes › Context's Everything, which is beside it.
    private func showAll(_ section: VerseGlance.Section) {
        guard beside else {
            // Context's Everything starts folded: open it before the jump, or All N lands on a
            // closed heading (ux-integrator, branch review).
            contextOpen = ContextGroups.opening("library-everything", in: contextOpen)
            model.openContextGroup("everything")
            return
        }
        everythingScope = CitationSpread.Scope.verses.rawValue
        everythingOpen = VerseGlance.everythingGroups(section)
        everythingTarget = everythingOpen.first
        setMode(.everything)
    }

    /// Everything on the verses: the whole library, kind by kind, with Verses, Chapter and Book at
    /// its top (EverythingTab, hosted: the groups are the ones gathered here).
    private func everything(groups: [Citations.Group]?, narrow: Bool, showWork: @escaping (String) -> Void) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                EverythingTab(place: place, hosted: true, hostGroups: groups, opened: everythingOpen, hostGo: { target in
                    switch target {
                    case .page(let page): model.libraryOpening = page
                    case .vault(let opening): model.vaultOpening = opening
                    case .commentary(let id): showWork(id)
                    case .fathers(let name):
                        father = "\(place.label)|\(name)"
                        fathersOpen = true
                    }
                })
                .padding(.horizontal, narrow ? 10 : 18).padding(.vertical, narrow ? 10 : 14)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The kind an All N asked for, once its list is laid out.
            .task(id: everythingTarget) {
                guard let group = everythingTarget else { return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(EverythingTab.groupID(group), anchor: .top) }
                everythingTarget = nil
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("every-work-everything-list")
    }

    /// Every work's cards, under the rail when the column is wide.
    private func cards(items: [EveryWork.Item], reads: Set<String>, sections: [EveryWork.Section], template: CommentaryOrder.Template, lines: Bool,
                       differences: Differences.Found?, narrow: Bool, rail: Bool) -> some View {
            ScrollViewReader { proxy in
                HStack(alignment: .top, spacing: 0) {
                    if rail {
                        AnyView(EveryWorkRail(sections: sections, reads: reads, open: open) { id in go(to: id, proxy: proxy) })
                            .frame(width: 190)
                        Rectangle().fill(Theme.rule).frame(width: 0.5)
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: narrow ? 8 : 12) {
                            Color.clear.frame(height: 0).id("every-top")
                            if let differences {
                                AnyView(DifferencesBox(found: differences, narrow: narrow, open: narrow ? $differOpenNarrow : $differOpen,
                                                       name: { id in items.first { $0.id == id }?.source.short ?? id }) { work in
                                    let id = work.source
                                    reveal(id, items: items)
                                    marked[id] = EveryWorkMark(quote: work.quote, comment: work.comment)
                                    open.insert(id)
                                    if lines { if narrow { linesNarrow = false } else { linesWide = false } }
                                    go(to: id, proxy: proxy)
                                })
                                .id("every-differ")
                            }
                            if sections.isEmpty {
                                Text(items.isEmpty ? "No commentary in the library has a note on \(place.name)."
                                     : onlyChosen && !template.works.isEmpty ? "None of your works has a note here with these choices; show All works above."
                                     : "Nothing to show with these choices; turn on chapter introductions above.")
                                    .font(.callout).foregroundStyle(Theme.muted).padding(.top, 8)
                            }
                            ForEach(sections) { section in
                                if !section.title.isEmpty {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text(section.title.uppercased()).font(.caption.weight(.semibold)).tracking(0.6)
                                        Text("\(section.items.count)").font(.caption).foregroundStyle(Theme.faint)
                                    }
                                    .foregroundStyle(Theme.muted)
                                    .padding(.top, 6)
                                    .accessibilityAddTraits(.isHeader)
                                }
                                ForEach(section.items) { item in
                                    row(item, lines: lines, narrow: narrow, read: reads.contains(item.id), template: template, proxy: proxy)
                                        // A work dragged onto this one takes its place (lane Commentary templates).
                                        .modifier(EveryWorkDropTarget(id: item.id) { dragged in drop(dragged, onto: item.id, sections: sections) })
                                        .id("work-\(item.id)")
                                }
                            }
                            let none = EveryWork.nothingHere(items, chapter: place.chapter)
                            if !none.isEmpty {
                                Text("Nothing on \(place.verses) itself: \(none).")
                                    .font(.caption).foregroundStyle(Theme.muted).padding(.top, 4)
                            }
                        }
                        .padding(.horizontal, narrow ? 10 : 18).padding(.vertical, narrow ? 10 : 14)
                        .frame(maxWidth: 820, alignment: .leading)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
                }
                .onChange(of: place) {
                    open = []
                    marked = [:]
                    proxy.scrollTo("every-top", anchor: .top)
                }
                // Opened, Where they differ comes into view with its questions (it may sit low).
                .onChange(of: narrow ? differOpenNarrow : differOpen) { _, opened in
                    guard opened else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("every-differ", anchor: .top) }
                    }
                }
                .task(id: pending) {
                    guard let id = pending else { return }
                    try? await Task.sleep(for: .milliseconds(150))
                    go(to: id, proxy: proxy)
                    pending = nil
                }
            }
    }

    @ViewBuilder
    private func row(_ item: EveryWork.Item, lines: Bool, narrow: Bool, read: Bool, template: CommentaryOrder.Template, proxy: ScrollViewProxy) -> some View {
        if lines && !open.contains(item.id) {
            AnyView(EveryWorkLine(item: item, take: memo.take(item, comment: item.comment, place: place, library: model.openLibrary), read: read) {
                open.insert(item.id)
                go(to: item.id, proxy: proxy)
            })
        } else {
            AnyView(EveryWorkCard(item: item, place: place, memo: memo, narrow: narrow, read: read,
                                  isOpen: open.contains(item.id), marked: marked[item.id],
                                  chosen: template.works.contains(item.id),
                                  templateName: model.commentaryTemplateName,
                                  reordered: { orderName = EveryWork.Order.mine.rawValue },
                                  toggle: {
                                      if open.contains(item.id) { open.remove(item.id); marked[item.id] = nil } else { open.insert(item.id) }
                                  }))
        }
    }

    /// A work dragged onto another's place (lane Commentary templates): kept in the template showing,
    /// read fresh as it lands, the works showing in the order he sees; the Order becomes the template's.
    /// Across the Your works heading (Your order or By group, with works ticked) it joins the target's list.
    private func drop(_ dragged: String, onto target: String, sections: [EveryWork.Section]) {
        let shown = sections.flatMap { $0.items.map(\.id) }
        guard dragged != target, shown.contains(dragged), shown.contains(target) else { return }
        let crossing = EveryWork.dropCrosses(sections)
        withAnimation(.easeOut(duration: 0.2)) {
            model.dropCommentary(dragged, onto: target, shown: shown, crossing: crossing)
            if order != .mine { orderName = EveryWork.Order.mine.rawValue }
        }
    }

    /// Turns on the kind of note a work's card is in, and All works for a work not his, so a jump to
    /// it lands on a card that shows (Codex, Commentary order round 1).
    private func reveal(_ id: String, items: [EveryWork.Item]) {
        if onlyChosen && !model.commentaryOrder.works.contains(id) { onlyChosen = false }
        switch items.first(where: { $0.id == id })?.tier {
        case .verse: showVerse = true
        case .passage: showPassage = true
        case .chapter: showChapter = true
        default: break
        }
    }

    private func go(to id: String, proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("work-\(id)", anchor: .top) }
        }
    }
}

/// The stack's head: the verse, stepping to the next or previous verse, how many works and how
/// many read, what shows and in what order, and back to one work.
private struct EveryWorkHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileSlim) private var tileSlim
    let place: VersePlace
    let items: [EveryWork.Item]
    let reads: Set<String>
    let narrow: Bool
    let beside: Bool
    /// The mode showing, the modes this place offers, and how many works Everything holds (nil
    /// while it gathers).
    let mode: EveryWork.Mode
    let modes: [EveryWork.Mode]
    let libraryWorks: Int?
    @Binding var orderName: String
    @Binding var showVerse: Bool
    @Binding var showPassage: Bool
    @Binding var showChapter: Bool
    @Binding var lines: Bool
    let setMode: (EveryWork.Mode) -> Void
    let oneWork: (() -> Void)?
    /// The works he picked, whether only they show, and his order's sheet (CommentaryOrder).
    let chosen: Set<String>
    @Binding var onlyChosen: Bool
    let chooseWorks: () -> Void
    /// One row (the modes, the count, the order, the column's buttons) and the kinds of note on a
    /// line under it that scrolls, below the text (decision 93).
    var compact = false
    var accessory: AnyView? = nil

    private var glance: Bool { mode == .glance }
    /// The cards' own controls (one line each, the order, the kinds of note): Every source only.
    private var cardControls: Bool { mode.showsCardControls }

    var body: some View {
        Group { if compact { AnyView(compactBody) } else { AnyView(fullBody) } }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("every-work-head")
    }

    @ViewBuilder private var compactBody: some View {
        let counts = EveryWork.counts(items)
        let shownCount = items.filter { shows($0) }.count
        let readCount = items.filter { reads.contains($0.id) }.count
        // What the mode showing lists, so the three read apart (lane Everything beside).
        let count = mode.countLine(shown: shownCount, read: readCount, library: libraryWorks)
        // With words selected the bar just above names the verse; following the reading, it's here.
        // In a slim tile the selection's bar is in another tile: the verse is named here.
        let named = model.selection == nil || tileSlim
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    AnyView(HStack(spacing: 6) {
                        placeSteps(named: named)
                        compactModes(short: false)
                        Spacer(minLength: 4)
                        Text(count).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                        if cardControls { controls }
                    })
                    // Narrower, short names ("Glance · Every · Everything · One"), as the head had them
                    // before lane Everything beside: each mode one tap wherever they fit (the screen walk).
                    AnyView(HStack(spacing: 4) {
                        placeSteps(named: named)
                        compactModes(short: true)
                        Spacer(minLength: 2)
                        Text(count).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                        if cardControls { controls }
                    })
                    AnyView(HStack(spacing: 2) {
                        placeSteps(named: false)
                        compactModes(short: true)
                        Spacer(minLength: 0)
                        if cardControls { controls(named: false) }
                    })
                    // Narrower still (beside the text Everything makes four), one menu named for the
                    // mode showing, with One work in it.
                    AnyView(HStack(spacing: 2) {
                        placeSteps(named: named)
                        modeMenu(compact: true)
                        Spacer(minLength: 0)
                        if cardControls { controls(named: false) }
                    })
                    AnyView(HStack(spacing: 2) {
                        placeSteps(named: false)
                        modeMenu(compact: true)
                        Spacer(minLength: 0)
                        if cardControls { controls(named: false) }
                    })
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                if let accessory { accessory }
            }
            .frame(height: tileSlim ? 40 : nil)
            if cardControls && !narrow {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        worksChoice
                        tierToggle("On \(place.verses) alone · \(counts.verse)", $showVerse, id: "verse")
                        tierToggle("In a passage · \(counts.passage)", $showPassage, id: "passage")
                        tierToggle("Chapter introductions · \(counts.chapter)", $showChapter, id: "chapter")
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: tileSlim ? 32 : nil)
            }
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.top, tileSlim ? 0 : 2).padding(.bottom, tileSlim ? 2 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.desk)
    }

    /// ‹ ◆ 4:1–3 ›: the verse the column follows, with a step either way; the steps alone when
    /// the selection's bar just above names it.
    private func placeSteps(named: Bool) -> some View {
        HStack(spacing: 0) {
            stepButton(-1)
            if named {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("◆").font(.system(size: 10)).foregroundStyle(ContentKind.commentary.color).accessibilityHidden(true)
                    Text(place.verses).font(Theme.display(18)).foregroundStyle(Theme.ink).lineLimit(1)
                }
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(place.name)
            }
            stepButton(1)
        }
    }

    /// The modes as a small segmented control, each named in full, or short where room is tight.
    private func compactModes(short: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(modes) { each in
                modeButton(short ? each.shortTitle : each.title, on: each == mode, id: "every-work-\(each.rawValue)", compact: true) { setMode(each) }
                    .help(each.help)
                    .accessibilityLabel(each.title)
            }
            if let oneWork {
                modeButton(short ? "One" : "One work", on: false, id: "every-work-one", compact: true, action: oneWork)
                    .accessibilityLabel("One work")
            }
        }
        .padding(2)
        .background(Theme.rule.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .fixedSize()
    }

    /// The modes as one menu named for the one showing, where their row doesn't fit.
    private func modeMenu(compact: Bool) -> some View {
        Menu {
            ForEach(modes) { each in
                Button { setMode(each) } label: {
                    if each == mode { Label(each.title, systemImage: "checkmark") } else { Text(each.title) }
                }
                .accessibilityIdentifier("every-work-menu-\(each.rawValue)")
            }
            if let oneWork {
                Divider()
                Button("One work", action: oneWork).accessibilityIdentifier("every-work-menu-one")
            }
        } label: {
            HStack(spacing: 4) {
                Text(mode.title).font((compact ? Font.subheadline : .callout).weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10)
            .frame(minHeight: compact ? 34 : 38)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .help("What this tab shows: \(mode.help)")
        .accessibilityLabel("Showing \(mode.title)")
        .accessibilityIdentifier("every-work-mode")
    }

    @ViewBuilder private var fullBody: some View {
        let counts = EveryWork.counts(items)
        let shownCount = items.filter { shows($0) }.count
        let readCount = items.filter { reads.contains($0.id) }.count
        VStack(alignment: .leading, spacing: narrow ? 6 : 10) {
            HStack(spacing: 6) {
                stepButton(-1)
                VStack(alignment: narrow ? .center : .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("◆").font(.system(size: narrow ? 11 : 13)).foregroundStyle(ContentKind.commentary.color).accessibilityHidden(true)
                        Text(place.name).font(Theme.display(narrow ? 19 : 25)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Text(mode.countLine(shown: shownCount, read: readCount, library: libraryWorks)).font(Theme.small).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("every-work-count")
                }
                .frame(maxWidth: narrow ? .infinity : nil)
                stepButton(1)
                if !narrow { Spacer(minLength: 8) }
                if !narrow && cardControls { controls }
            }
            modesRow
            if cardControls {
                if narrow {
                    // On a row of its own there's room to name the template ordering the works (the
                    // branch review); only the condensed heads above show the icon alone.
                    HStack(spacing: 6) {
                        Spacer(minLength: 4)
                        controls(named: true)
                    }
                } else {
                    FlowLayout(spacing: 6) {
                        worksChoice
                        tierToggle("On \(place.verses) alone · \(counts.verse)", $showVerse, id: "verse")
                        tierToggle("In a passage · \(counts.passage)", $showPassage, id: "passage")
                        tierToggle("Chapter introductions · \(counts.chapter)", $showChapter, id: "chapter")
                    }
                }
            }
        }
        .padding(.horizontal, narrow ? 10 : 16).padding(.vertical, narrow ? 8 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.desk)
    }

    /// Whether a work's card shows with these choices (its kind of note, and his works only).
    private func shows(_ item: EveryWork.Item) -> Bool {
        EveryWork.Showing(verse: showVerse, passage: showPassage, chapter: showChapter).shows(item.tier)
            && (!onlyChosen || chosen.isEmpty || chosen.contains(item.id))
    }

    /// All works · N | Your works · N: every work on the verses, or only those he picked; with none
    /// picked, Your works opens his order's sheet to pick them.
    private var worksChoice: some View {
        let tiers = items.filter { EveryWork.Showing(verse: showVerse, passage: showPassage, chapter: showChapter).shows($0.tier) }
        let only = onlyChosen && !chosen.isEmpty
        return HStack(spacing: 6) {
            Button { onlyChosen = false } label: { Chip(text: "All works · \(tiers.count)", active: !only, kind: .commentary) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(!only ? .isSelected : [])
                .accessibilityIdentifier("every-work-all")
            Button {
                if chosen.isEmpty { chooseWorks() } else { onlyChosen = true }
            } label: {
                Chip(text: chosen.isEmpty ? "Your works…" : "Your works · \(tiers.filter { chosen.contains($0.id) }.count)", active: only, kind: .commentary)
            }
            .buttonStyle(.plain)
            .help(chosen.isEmpty ? "Choose the works you want first, in your order" : "Only your works")
            .accessibilityAddTraits(only ? .isSelected : [])
            .accessibilityIdentifier("every-work-yours")
            Rectangle().fill(Theme.rule).frame(width: 0.5, height: 18).accessibilityHidden(true)
        }
    }

    /// At a glance · Every source · Everything (beside the text) · One work (back to one commentary
    /// at a time): a row where it fits what it's offered, else one menu named for the mode showing.
    private var modesRow: some View {
        ViewThatFits(in: .horizontal) {
            AnyView(HStack(spacing: 0) {
                ForEach(modes) { each in
                    modeButton(each.title, on: each == mode, id: "every-work-\(each.rawValue)") { setMode(each) }
                        .help(each.help)
                }
                if let oneWork { modeButton("One work", on: false, id: "every-work-one", action: oneWork) }
            }
            .padding(3)
            .background(Theme.rule.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .frame(maxWidth: narrow ? .infinity : modes.count > 2 ? 520 : 420))
            AnyView(modeMenu(compact: false))
        }
    }

    private func modeButton(_ title: String, on: Bool, id: String, compact: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font((compact ? Font.subheadline : .callout).weight(on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(on ? Theme.ink : Theme.muted)
                .padding(.horizontal, compact ? 10 : 8)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 30 : 34)
                .background(on ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    static let templateTag = "template:"

    /// The menu's choice: a template (the Order is Your order, showing that template) or an order
    /// worked out from the works.
    private var orderChoice: Binding<String> {
        Binding(get: {
            EveryWork.Order(rawValue: orderName) == .mine ? Self.templateTag + model.commentaryTemplateShowing : orderName
        }, set: { value in
            if value.hasPrefix(Self.templateTag) {
                model.showCommentaryTemplate(String(value.dropFirst(Self.templateTag.count)))
                orderName = EveryWork.Order.mine.rawValue
            } else {
                orderName = value
            }
        })
    }

    /// The template showing, named on the menu's button while he has more than one and it's the order.
    private var templateNamed: String? {
        guard EveryWork.Order(rawValue: orderName) == .mine, model.commentaryTemplates.count > 1 else { return nil }
        return model.commentaryTemplateName
    }

    private var orderTitle: String {
        EveryWork.Order(rawValue: orderName) == .mine ? model.commentaryTemplateName : EveryWork.Order(rawValue: orderName)?.title ?? "Order"
    }

    private var controls: some View { controls(named: true) }

    /// One line each or cards, and the order (narrow: and what shows); `named`: the template's name
    /// on the order's button where there's room.
    private func controls(named: Bool) -> some View {
        let counts = EveryWork.counts(items)
        return HStack(spacing: 2) {
                Button { lines.toggle() } label: {
                    Image(systemName: lines ? "rectangle.grid.1x2" : "list.bullet")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.muted)
                .frame(minWidth: 32, minHeight: 32)
                .contentShape(Rectangle())
                .help(lines ? "Show each work's opening words" : "One line for each work")
                .accessibilityLabel(lines ? "Show each work's opening words" : "One line for each work")
                .accessibilityIdentifier("every-work-lines")
                Menu {
                    // His templates by name (lane Commentary templates), then the orders worked out.
                    Picker("Order", selection: orderChoice) {
                        ForEach(model.commentaryTemplates, id: \.uid) { t in Text(t.name).tag(EveryWorkHeader.templateTag + t.uid) }
                        Divider()
                        ForEach(EveryWork.Order.allCases.filter { $0 != .mine }) { Text($0.title).tag($0.rawValue) }
                    }
                    Button("Templates…", systemImage: "list.number", action: chooseWorks)
                        .accessibilityIdentifier("every-work-choose")
                    Divider()
                    if narrow {
                        Picker("Show", selection: $onlyChosen) {
                            Text("All works").tag(false)
                            Text("Your works").tag(true)
                        }
                        .disabled(chosen.isEmpty)
                        Toggle("On \(place.verses) alone (\(counts.verse))", isOn: $showVerse)
                        Toggle("In a passage (\(counts.passage))", isOn: $showPassage)
                        Toggle("Chapter introductions (\(counts.chapter))", isOn: $showChapter)
                    }
                } label: {
                    // With more than one template, the template showing is named ("⇅ Gospels").
                    if let name = templateNamed, named {
                        Label(name, systemImage: "arrow.up.arrow.down").labelStyle(.titleAndIcon)
                            .font(Theme.small.weight(.semibold)).lineLimit(1)
                    } else {
                        Label(orderTitle, systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
                    }
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(minWidth: 32, minHeight: 32)
                .help(templateNamed.map { "Order: \($0), and what shows" } ?? "Order, and what shows")
                .accessibilityLabel("Order, and what shows")
                .accessibilityIdentifier("every-work-order")
        }
    }

    private func tierToggle(_ title: String, _ on: Binding<Bool>, id: String) -> some View {
        Button { on.wrappedValue.toggle() } label: { Chip(text: title, active: on.wrappedValue, kind: .commentary) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
            .accessibilityIdentifier("every-work-tier-\(id)")
    }

    @ViewBuilder private func stepButton(_ by: Int) -> some View {
        let last = model.library.verseText(place.book, place.chapter, place.end + 1) != nil ? place.end + 1 : place.end
        if let next = StudyColumn.neighbour(of: place, by: by, last: last) {
            Button { step(to: next) } label: {
                Image(systemName: by < 0 ? "chevron.left" : "chevron.right").font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.ink)
            .keyboardShortcut(by < 0 ? .leftArrow : .rightArrow, modifiers: .option)
            .help("Every source on \(next.name) (⌥\(by < 0 ? "←" : "→"))")
            .accessibilityLabel("Every source on \(next.name)")
            .accessibilityIdentifier(by < 0 ? "every-work-previous" : "every-work-next")
        } else {
            Color.clear.frame(width: 36, height: 36)
        }
    }

    private func step(to next: VersePlace) {
        if beside {
            model.show(PassageRef(book: next.book, chapter: next.chapter, verse: next.start, endVerse: next.end > next.start ? next.end : nil))
            model.readingVerse = next.start
        } else if let place = model.columnPlace {
            model.studyColumn.step(from: place, to: next)
        }
    }
}

/// A work's card: its name and date, how closely it keeps to the verse, its opening words, and,
/// open, all it says there; Quote (onto the page when the note open is handwritten), Clip, Open
/// as a book; read or not.
private struct EveryWorkCard: View {
    @Environment(AppModel.self) private var model
    let item: EveryWork.Item
    let place: VersePlace
    let memo: EveryWorkMemo
    let narrow: Bool
    let read: Bool
    let isOpen: Bool
    /// A quote from Where they differ to mark, and the note it's in.
    let marked: EveryWorkMark?
    /// In his works (CommentaryOrder).
    let chosen: Bool
    /// The template showing, for the name's menu ("Your order" for the first).
    let templateName: String
    /// His order changed from the card's menu: the stack shows Your order.
    let reordered: () -> Void
    let toggle: () -> Void
    /// Which of the work's notes shows (Spurgeon has many on a verse).
    @State private var index = 0
    @State private var quoting: Quotation?

    var body: some View {
        let comment = item.comments.isEmpty ? nil : item.comments[min(index, item.comments.count - 1)]
        VStack(alignment: .leading, spacing: narrow ? 6 : 9) {
            head
            if item.comments.count > 1, let comment { several(comment) }
            if isOpen {
                fullText(comment)
            } else {
                Text(memo.take(item, comment: comment, place: place, library: model.openLibrary))
                    .font(.study(narrow ? 14.5 : 15.5))
                    .lineSpacing(3)
                    .foregroundStyle(read ? Theme.muted : Theme.ink)
                    .lineLimit(narrow ? 3 : 5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: toggle)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens all \(item.source.short) says here")
            }
            foot(comment)
        }
        .padding(.leading, narrow ? 10 : 16).padding(.trailing, narrow ? 4 : 10).padding(.vertical, narrow ? 8 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(isOpen ? ContentKind.commentary.color.opacity(0.55) : Theme.rule, lineWidth: isOpen ? 1 : 0.5)
        }
        .sheet(item: Binding(get: { quoting.map { QuoteItem(quotation: $0) } }, set: { quoting = $0?.quotation })) { q in
            QuotationSheet(quotation: q.quotation, passage: Daily.Passage(book: place.book, chapter: place.chapter, start: place.start, end: place.end))
        }
        .onAppear { focus() }
        .onChange(of: marked) { focus() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("every-work-card-\(item.id)")
    }

    /// The note a marked quote is in, showing.
    private func focus() {
        if let id = marked?.comment, let i = item.comments.firstIndex(where: { $0.id == id }) { index = i }
    }

    private struct QuoteItem: Identifiable {
        var quotation: Quotation
        var id: String { quotation.words.prefix(40) + quotation.place }
    }

    private var head: some View {
        HStack(alignment: .center, spacing: 8) {
            if !narrow { KindTile(kind: .commentary) }
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if chosen {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(ContentKind.commentary.color)
                            .accessibilityLabel("in your works")
                    }
                    Text(item.source.short).font(Theme.cardTitle).foregroundStyle(Theme.ink).lineLimit(1)
                    if let date = item.date { Text("· \(date)").font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Text(narrow ? span : "\(item.group) · \(span)")
                    .font(Theme.small.weight(narrow ? .semibold : .regular))
                    .foregroundStyle(narrow ? ContentKind.commentary.color : Theme.muted)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            // The name drags onto another work's place (lane Commentary templates).
            .draggable(EveryWorkDragItem(id: item.id)) { EveryWorkDrag.preview(item.source.short) }
            Spacer(minLength: 4)
            if !narrow {
                Text(span).font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.commentary.color)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(ContentKind.commentary.wash))
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            Button { model.setEveryWorkRead(item.id, on: place, read: !read) } label: {
                Image(systemName: read ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(read ? Theme.accent : Theme.faint)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(read ? "Read: mark as not read" : "Mark as read")
            .accessibilityLabel(read ? "\(item.source.short), read; mark as not read" : "Mark \(item.source.short) as read")
            .accessibilityIdentifier("every-work-read-\(item.id)")
        }
        .help(item.source.name)
        // His order and his works, from the card's name (right-click, or a long press on the iPad).
        .contextMenu {
            Button("Move to the Top of \(EveryWorkDrag.menuName(templateName))", systemImage: "arrow.up.to.line") {
                model.moveCommentaryToTop(item.id)
                reordered()
            }
            Button(chosen ? "Take Out of Your Works" : "Add to Your Works", systemImage: chosen ? "star.slash" : "star") {
                model.chooseCommentary(item.id, !chosen)
            }
        }
    }

    /// "on 8:28", "on 8:28–30", "on chapter 8".
    private var span: String {
        guard let c = item.comment else { return "on chapter \(place.chapter) as a whole" }
        return StudyColumn.span(chapter: place.chapter, verse: c.verse, last: c.last)
    }

    private func several(_ comment: OpenLibrary.Comment) -> some View {
        HStack(spacing: 6) {
            Button { index = max(0, index - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(index == 0)
                .accessibilityLabel("Previous note by \(item.source.short)")
            Text("\(index + 1) of \(item.comments.count)").font(Theme.small).foregroundStyle(Theme.muted).monospacedDigit()
            Button { index = min(item.comments.count - 1, index + 1) } label: { Image(systemName: "chevron.right") }
                .disabled(index >= item.comments.count - 1)
                .accessibilityLabel("Next note by \(item.source.short)")
            if let sermon = comment.sermon { SermonLinkButton(link: sermon).lineLimit(1) }
        }
        .buttonStyle(.borderless)
        .font(Theme.small)
    }

    /// The note without the verse its work prints again (lane printed-verse), for a quotation.
    private func note(_ comment: OpenLibrary.Comment) -> String {
        PrintedVerseMemo.shared.note(source: item.id, book: place.book, chapter: place.chapter, verse: comment.verse,
                                     last: comment.last, text: comment.text, library: model.openLibrary)
    }

    @ViewBuilder private func fullText(_ comment: OpenLibrary.Comment?) -> some View {
        if let comment {
            // The verse the work prints again before its note, one tap away.
            if let printed = PrintedVerseMemo.shared.parts(source: item.id, book: place.book, chapter: place.chapter, verse: comment.verse,
                                                           last: comment.last, text: comment.text, library: model.openLibrary)?.printed {
                AsPrintedRow(printed: printed, work: item.source.short) { EmptyView() }
            }
            PassageText(model.linked(memo.text(comment, item: item, place: place, model: model, marked: marked?.comment == nil || marked?.comment == comment.id ? marked?.quote : nil),
                                     context: PassageLinks.context(place.book, place.chapter, verse: comment.verse, last: comment.last)))
                .font(.study(narrow ? 14.5 : 15.5))
                .lineSpacing(4)
                .foregroundStyle(Theme.ink)
                .tint(ContentKind.crossReference.color)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in follow(url) })
        } else if let overview = item.overview {
            LongText(text: overview, lines: 40, size: narrow ? 14 : 15, context: PassageLinks.context(place.book, place.chapter))
        }
    }

    private func foot(_ comment: OpenLibrary.Comment?) -> some View {
        let quotation = Quotation(words: comment.map(note) ?? item.overview ?? "", work: item.source.name,
                                  place: comment.map { Quotation.place(book: place.book, chapter: place.chapter, verse: $0.verse, last: $0.last) }
                                    ?? "on \(place.book) \(place.chapter)")
        let onPage = model.addsToHandwriting
        // One line (decision 93): Read more, then the rest as icons, named for VoiceOver and in their tips.
        return HStack(spacing: 4) {
            Button(isOpen ? "Show less" : "Read more", action: toggle)
                .buttonStyle(.pill(.commentary, compact: narrow))
                .accessibilityIdentifier("every-work-more-\(item.id)")
            Spacer(minLength: 4)
            Button { quoting = quotation } label: {
                Label(onPage ? "Put on the page" : "Quote in a note", systemImage: onPage ? "square.and.pencil" : "text.quote")
            }
            .buttonStyle(.pill)
            .labelStyle(.iconOnly)
            .help(onPage ? "Put on the page: choose words from \(item.source.short) and put them on the handwritten page, with where they come from"
                  : "Quote in a note: put these words in a note with where they come from (you choose the words first)")
            .accessibilityIdentifier("every-work-quote-\(item.id)")
            if let comment {
                KeepClippingButton(words: note(comment), source: .commentary(comment, source: item.source, book: place.book, chapter: place.chapter))
                    .labelStyle(.iconOnly)
            }
            if item.source.kind == "commentary" {
                Button {
                    let book = Reading.BookID(kind: .commentary, id: item.source.id)
                    model.openBook(book, page: Reading.PageID(book: book, key: place.book, number: place.chapter), paragraph: nil)
                } label: { Label("Open as a book", systemImage: "book") }
                .buttonStyle(.pill)
                .labelStyle(.iconOnly)
                .help("Open as a book: read \(item.source.short) through, a chapter a page")
            }
        }
    }

    /// A reference opens in the reader (Back returns); a Greek word, its word study.
    private func follow(_ url: URL) -> OpenURLAction.Result {
        if model.followGloss(url) { return .handled }
        if let word = CommentGreek.word(from: url) {
            model.study(word.strong, original: word.name)
            return .handled
        }
        if let passage = VaultText.passage(from: url) {
            model.show(passage)
            return .handled
        }
        return .systemAction
    }
}

/// A work dragged in Every source (lane Commentary templates), as its own type rather than text
/// (the branch review): a note's text view never takes it, and the rows take only works, so a tab
/// dropped on the pane still reaches the pane's own drop (BesideViews). The type is declared in each
/// app's Info.plist as `<bundle id>.every-work-item` (project.yml).
struct EveryWorkDragItem: Codable, Transferable {
    let id: String

    static let type = UTType(exportedAs: (Bundle.main.bundleIdentifier ?? AppIdentity.bundleID) + ".every-work-item")

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: EveryWorkDragItem.type)
    }
}

enum EveryWorkDrag {

    static func preview(_ name: String) -> some View {
        Label(name, systemImage: "line.3.horizontal")
            .font(Theme.label)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
    }

    /// "Your Order" for the first template (as the menu had it), else the template's name.
    static func menuName(_ template: String) -> String {
        template == CommentaryOrder.firstName ? "Your Order" : template
    }
}

/// Where a work dragged onto this one goes: a bar at its top while one is over it.
private struct EveryWorkDropTarget: ViewModifier {
    let id: String
    let drop: (String) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if targeted {
                    Capsule().fill(ContentKind.commentary.color).frame(height: 3).offset(y: -3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .dropDestination(for: EveryWorkDragItem.self) { items, _ in
                guard let dragged = items.first?.id, dragged != id else { return false }
                drop(dragged)
                return true
            } isTargeted: { targeted = $0 }
    }
}

/// A work in one line: its name, its first words, read or not. A tap opens its card.
private struct EveryWorkLine: View {
    let item: EveryWork.Item
    /// Its opening words on the verse, as the card has them.
    let take: String
    let read: Bool
    let openCard: () -> Void

    var body: some View {
        Button(action: openCard) {
            HStack(spacing: 8) {
                Text(item.source.short).font(Theme.label).foregroundStyle(Theme.ink).lineLimit(1)
                    .frame(width: 96, alignment: .leading)
                Text(take)
                    .font(.study(13.5)).foregroundStyle(read ? Theme.faint : Theme.muted).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if read { Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityLabel("read") }
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
        // Onto another work's place (lane Commentary templates).
        .draggable(EveryWorkDragItem(id: item.id)) { EveryWorkDrag.preview(item.source.short) }
        .accessibilityIdentifier("every-work-line-\(item.id)")
    }
}

/// The works down the side (wide columns), each a jump to its card; the open ones marked, read ticked.
private struct EveryWorkRail: View {
    let sections: [EveryWork.Section]
    let reads: Set<String>
    let open: Set<String>
    let jump: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(sections) { section in
                    if !section.title.isEmpty {
                        Text(section.title.uppercased()).font(.caption2.weight(.semibold)).tracking(0.5)
                            .foregroundStyle(Theme.muted).padding(.top, 10).padding(.leading, 6)
                    }
                    ForEach(section.items) { item in
                        Button { jump(item.id) } label: {
                            HStack(spacing: 4) {
                                Text(item.source.short).lineLimit(1)
                                Spacer(minLength: 2)
                                if reads.contains(item.id) { Image(systemName: "checkmark").font(.caption2) }
                            }
                            .font(.callout.weight(open.contains(item.id) ? .semibold : .regular))
                            .foregroundStyle(open.contains(item.id) ? ContentKind.commentary.color : Theme.ink)
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(open.contains(item.id) ? ContentKind.commentary.wash : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 10)
        }
    }
}

/// Where they differ: each question, its answers, and the works giving each, a tap on one opening
/// its card at its own words. Prepared ahead and checked against the texts (Differences).
struct DifferencesBox: View {
    let found: Differences.Found
    let narrow: Bool
    @Binding var open: Bool
    let name: (String) -> String
    let show: (Differences.Work) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: ContentKind.claude.symbol).foregroundStyle(ContentKind.claude.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Where they differ").font(Theme.cardTitle).foregroundStyle(Theme.ink)
                        if !narrow || open {
                            Text("\(found.questions.count) question\(found.questions.count == 1 ? "" : "s"), read from these works by \(madeBy). Each name opens the work's own words.")
                                .font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("every-work-differ")
            .accessibilityValue(open ? "open" : "folded")
            if open {
                ForEach(found.questions) { q in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(q.question).font(.study(narrow ? 14.5 : 15.5).weight(.semibold)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(q.answers, id: \.answer) { a in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(a.answer).font(.study(narrow ? 13.5 : 14.5)).foregroundStyle(Theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                FlowLayout(spacing: 5) {
                                    ForEach(a.works, id: \.source) { w in
                                        Button { show(w) } label: { Chip(text: name(w.source), kind: .commentary) }
                                            .buttonStyle(.plain)
                                            .help("“\(w.quote)”")
                                            .accessibilityLabel("\(name(w.source)): \(w.quote)")
                                    }
                                }
                            }
                            .padding(.leading, 4)
                        }
                    }
                }
            }
        }
        .padding(narrow ? 10 : 14)
        .background(ContentKind.claude.wash, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(ContentKind.claude.color.opacity(0.3), lineWidth: 0.5) }
    }

    private var madeBy: String { found.madeBy.lowercased().contains("claude") ? "Claude" : found.madeBy }
}

/// Every work's cards and texts on a verse, made once (the library is read for some fifty works).
final class EveryWorkMemo {
    /// Every work on the verses, read once on a worker (`build`): the commentaries as read, the
    /// cards made from them, and Where they differ checked against them.
    struct Ready {
        var place: VersePlace
        var all: [OpenLibrary.Commentary]
        var items: [EveryWork.Item]
        var differences: Differences.Found?
    }

    private let commentaries = CommentaryMemo()
    private var ready: [VersePlace: Ready] = [:]
    private var takes: [String: String] = [:]
    private var marked: [String: AttributedString] = [:]
    private var gathered: [VersePlace: [Citations.Group]] = [:]

    /// The reading for these verses, when it has been made.
    func known(_ place: VersePlace) -> Ready? { ready[place] }

    func store(_ built: Ready) {
        if ready.count > 40 { ready.removeAll() }
        ready[built.place] = built
    }

    /// Every work on the verses, from the readers, on a worker (lane speed-audit, fix 2): this was
    /// read on the main actor at every verse, and Where they differ opened its file each time.
    static func build(_ place: VersePlace, library: OpenLibrary, sermons: Sermons, groups: [String: (name: String, order: Int)]) -> Ready {
        // As AppModel.commentaries reads them: the library's, then Spurgeon's expositions.
        let all = library.commentaries(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
            + [sermons.commentary(book: place.book, chapter: place.chapter, start: place.start, end: place.end)].compactMap { $0 }
        let items = EveryWork.items(all, place: place, groups: groups)
        var checked: Differences.Found?
        if let found = Differences.on(place) { checked = Differences.checked(found, notes: EveryWork.notes(items)) }
        return Ready(place: place, all: all, items: items, differences: checked)
    }

    /// The Everything tab's gathering on the verses (sermons, books, fathers, confessions…), kept once made.
    func knownCitations(_ place: VersePlace) -> [Citations.Group]? { gathered[place] }

    func storeCitations(_ place: VersePlace, _ groups: [Citations.Group]) {
        if gathered.count > 20 { gathered.removeAll() }
        gathered[place] = groups
    }

    @MainActor func all(_ place: VersePlace, model: AppModel) -> [OpenLibrary.Commentary] {
        ready[place]?.all ?? commentaries.commentaries(place, model: model)
    }

    /// The opening words of the work's note shown: what the work says, not the verse it prints
    /// again before its note (lane printed-verse).
    @MainActor func take(_ item: EveryWork.Item, comment: OpenLibrary.Comment?, place: VersePlace, library: OpenLibrary) -> String {
        let key = "\(place.label)|\(item.id)|\(comment?.id ?? "overview")"
        if let known = takes[key] { return known }
        if takes.count > 400 { takes.removeAll() }
        let said = comment.map {
            PrintedVerseMemo.shared.opening(source: item.id, book: place.book, chapter: place.chapter, verse: $0.verse, last: $0.last,
                                            text: $0.text, library: library)
        }
        let text = EveryWork.take(said ?? item.overview ?? "", verse: place.start, chapter: place.chapter, from: comment?.verse ?? 1)
        takes[key] = text
        return text
    }

    /// The note in full, with its heads, references and Greek (CommentaryMemo), and a quote from
    /// Where they differ marked.
    @MainActor func text(_ c: OpenLibrary.Comment, item: EveryWork.Item, place: VersePlace, model: AppModel, marked quote: String?) -> AttributedString {
        let full = commentaries.text(c, source: item.id, place: place, model: model)
        guard let quote else { return full }
        let key = "\(place.label)|\(item.id)|\(c.id)|\(quote)"
        if let known = marked[key] { return known }
        if marked.count > 40 { marked.removeAll() }
        var out = full
        let plain = String(full.characters)
        if let range = Differences.range(of: quote, in: plain) {
            let start = plain.distance(from: plain.startIndex, to: range.lowerBound)
            let length = plain.distance(from: range.lowerBound, to: range.upperBound)
            let lower = out.characters.index(out.startIndex, offsetBy: start)
            let upper = out.characters.index(lower, offsetBy: length)
            out[lower..<upper].backgroundColor = ContentKind.claude.wash
            out[lower..<upper].underlineStyle = .single
        }
        marked[key] = out
        return out
    }

    /// Where they differ on the verses, checked against the notes each work's card shows (never a
    /// nearest earlier note, nor a passage the card left for a closer note), note by note.
}

extension AppModel {
    /// The works marked read on the verses (redrawn after every change to the study).
    func everyWorkReads(_ place: VersePlace) -> Set<String> {
        _ = revision
        return actions.commentaryReads(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
    }

    func setEveryWorkRead(_ source: String, on place: VersePlace, read: Bool) {
        do {
            try actions.setCommentaryRead(book: place.book, chapter: place.chapter, start: place.start, end: place.end, source: source, read: read)
            changed()
        } catch {
            problem = "Couldn't mark it read: \(error.localizedDescription)"
        }
    }
}
