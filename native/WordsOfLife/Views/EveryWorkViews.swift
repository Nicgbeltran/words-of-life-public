import SwiftUI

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

    private var glance: Bool { (beside ? modeBeside : modeTab) == "glance" }
    private func setMode(_ mode: String) { if beside { modeBeside = mode } else { modeTab = mode } }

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
        return VStack(spacing: 0) {
            EveryWorkHeader(place: place, items: items, reads: reads, narrow: narrow, beside: beside, glance: glance,
                            orderName: $orderName, showVerse: $showVerse, showPassage: $showPassage, showChapter: $showChapter,
                            lines: Binding(get: { lines }, set: { if narrow { linesNarrow = $0 } else { linesWide = $0 } }),
                            setMode: setMode, oneWork: oneWork, chosen: Set(template.works), onlyChosen: $onlyChosen,
                            chooseWorks: { choosingWorks = true }, compact: accessory != nil || tileSlim, accessory: accessory)
            Rectangle().fill(Theme.rule).frame(height: 0.5)
            if ready == nil {
                // The works' place while a worker reads them (lane speed-audit, fix 2).
                AnyView(ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity))
            } else if glance {
                AnyView(VerseGlanceView(place: place, items: items, groups: gathered?.place == place ? gathered?.groups : nil,
                                        differences: differences, narrow: narrow, recent: template.leading(recent.split(separator: ",").map(String.init)),
                                        differOpen: $differOpenNarrow,
                                        showWork: { id, mark in
                                            reveal(id, items: items)
                                            open.insert(id)
                                            marked[id] = mark
                                            if lines { if narrow { linesNarrow = false } else { linesWide = false } }
                                            pending = id
                                            setMode("every")
                                        },
                                        everyWork: { setMode("every") }))
            } else {
                AnyView(cards(items: items, reads: reads, sections: sections, template: template, lines: lines, differences: differences, narrow: narrow, rail: rail))
            }
        }
        .background(Theme.desk)
        .sheet(isPresented: $choosingWorks) {
            CommentaryOrderSheet { orderName = EveryWork.Order.mine.rawValue }
        }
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
        // At a glance gathers the rest a moment after the verse settles (following the reading,
        // the verse changes as he scrolls), on a worker, and keeps what it gathered for each verse.
        .task(id: "\(place.label)|\(glance)") {
            guard glance, gathered?.place != place else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if let known = memo.knownCitations(place) { gathered = (place, known); return }
            let groups = await Citations.gatherLater(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                     library: model.openLibrary, commentaries: memo.known(place)?.all,
                                                     words: model.selectionWords(place.book, place.chapter, place.start, place.end))
            guard !Task.isCancelled else { return }
            memo.storeCitations(place, groups)
            gathered = (place, groups)
        }
        // Its own name without taking its cards' and buttons' (an identifier on a container replaces them).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("every-work")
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
                                  reordered: { orderName = EveryWork.Order.mine.rawValue },
                                  toggle: {
                                      if open.contains(item.id) { open.remove(item.id); marked[item.id] = nil } else { open.insert(item.id) }
                                  }))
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
    let glance: Bool
    @Binding var orderName: String
    @Binding var showVerse: Bool
    @Binding var showPassage: Bool
    @Binding var showChapter: Bool
    @Binding var lines: Bool
    let setMode: (String) -> Void
    let oneWork: (() -> Void)?
    /// The works he picked, whether only they show, and his order's sheet (CommentaryOrder).
    let chosen: Set<String>
    @Binding var onlyChosen: Bool
    let chooseWorks: () -> Void
    /// One row (the modes, the count, the order, the column's buttons) and the kinds of note on a
    /// line under it that scrolls, below the text (decision 93).
    var compact = false
    var accessory: AnyView? = nil

    var body: some View {
        Group { if compact { AnyView(compactBody) } else { AnyView(fullBody) } }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("every-work-head")
    }

    @ViewBuilder private var compactBody: some View {
        let counts = EveryWork.counts(items)
        let shownCount = items.filter { shows($0) }.count
        let readCount = items.filter { reads.contains($0.id) }.count
        let count = glance ? "everything on it" : "\(shownCount) works · \(readCount) read"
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
                        if !glance { controls }
                    })
                    AnyView(HStack(spacing: 4) {
                        placeSteps(named: named)
                        compactModes(short: true)
                        Spacer(minLength: 2)
                        Text(count).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                        if !glance { controls }
                    })
                    AnyView(HStack(spacing: 2) {
                        placeSteps(named: false)
                        compactModes(short: true)
                        Spacer(minLength: 0)
                        if !glance { controls }
                    })
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                if let accessory { accessory }
            }
            .frame(height: tileSlim ? 40 : nil)
            if !glance && !narrow {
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

    /// The three modes as a small segmented control, named in full or in a word.
    private func compactModes(short: Bool) -> some View {
        HStack(spacing: 0) {
            modeButton(short ? "Glance" : "At a glance", on: glance, id: "every-work-glance", compact: true) { setMode("glance") }
            modeButton(short ? "Every" : "Every source", on: !glance, id: "every-work-every", compact: true) { setMode("every") }
            if let oneWork { modeButton(short ? "One" : "One work", on: false, id: "every-work-one", compact: true, action: oneWork) }
        }
        .padding(2)
        .background(Theme.rule.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .fixedSize()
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
                    Text(glance ? "everything on it" : "\(shownCount) works · \(readCount) read").font(Theme.small).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: narrow ? .infinity : nil)
                stepButton(1)
                if !narrow { Spacer(minLength: 8) }
                if !narrow && !glance { controls }
            }
            modes
            if !glance {
                if narrow {
                    HStack(spacing: 6) {
                        Spacer(minLength: 4)
                        controls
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

    /// At a glance · Every work · One work (back to one commentary at a time).
    private var modes: some View {
        HStack(spacing: 0) {
            modeButton("At a glance", on: glance, id: "every-work-glance") { setMode("glance") }
            modeButton("Every source", on: !glance, id: "every-work-every") { setMode("every") }
            if let oneWork { modeButton("One work", on: false, id: "every-work-one", action: oneWork) }
        }
        .padding(3)
        .background(Theme.rule.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .frame(maxWidth: narrow ? .infinity : 420)
    }

    private func modeButton(_ title: String, on: Bool, id: String, compact: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font((compact ? Font.subheadline : .callout).weight(on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(on ? Theme.ink : Theme.muted)
                .padding(.horizontal, compact ? 10 : 0)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 30 : 34)
                .background(on ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    /// One line each or cards, and the order (narrow: and what shows).
    private var controls: some View {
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
                    Picker("Order", selection: $orderName) {
                        ForEach(EveryWork.Order.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    Button("Choose Your Works…", systemImage: "star", action: chooseWorks)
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
                    Label(EveryWork.Order(rawValue: orderName)?.title ?? "Order", systemImage: "arrow.up.arrow.down")
                        .labelStyle(.iconOnly)
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(minWidth: 32, minHeight: 32)
                .help("Order, and what shows")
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
            Button("Move to the Top of Your Order", systemImage: "arrow.up.to.line") {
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
