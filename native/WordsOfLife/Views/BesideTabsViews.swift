import SwiftUI

// The tab strip over the column beside the text (Model/BesideTabs.swift, docs/lanes/beside-tabs.md):
// a tab for everything open there, the one or two showing marked, the one with the focus most; each
// with its link to the Bible and its ×; dragged to reorder, or onto a side of the column to show it
// there; its menu to move it to the other side, open it in a window of its own, link it, close it or
// the others. Then + (a commentary, a second beside it, Every work, a book), ⋯ (the stock
// arrangements and the layouts) and × (the column put away, its tabs kept).
//
// The strip takes the width it's offered and scrolls when its tabs need more: nothing in it is chosen
// from its own size (decision 11).

/// A tab dragged in the strip, as text other things can't mistake for theirs.
enum BesideTabDrag {
    static let prefix = "words-of-life-beside-tab:"
    static func payload(_ id: String) -> String { prefix + id }
    static func id(_ payload: String) -> String? {
        payload.hasPrefix(prefix) ? String(payload.dropFirst(prefix.count)) : nil
    }
}

/// What a tab holds, by its mark: a commentary, a book (its kind's), Every work, his writing.
enum BesideTabMark {
    static func symbol(_ id: String) -> String {
        if id == EveryWork.columnID { return "square.stack" }
        if id == VerseByVerse.columnID { return "list.bullet.indent" }
        if HandwritingColumn.parse(id) != nil { return "pencil.and.scribble" }
        if OutlineColumn.parse(id) != nil { return "doc.text" }
        if let book = BesideTabs.book(id) { return book.kind.icon }
        return "text.book.closed"
    }
}

struct BesideTabStrip: View {
    @Environment(AppModel.self) private var model
    /// Below the text, and whether two showing are side by side (else taking turns).
    let below: Bool
    let together: Bool
    @State private var adding: BesideChooser?

    var body: some View {
        let tabs = model.besideTabs
        HStack(spacing: 2) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(tabs.tabs) { tab in
                            BesideTabChip(tab: tab, side: tabs.side(of: tab.id), focused: tabs.activeID == tab.id,
                                          twoShowing: tabs.shown.count == 2 && !Device.isPhone, together: together)
                                .id(tab.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .onChange(of: tabs.activeID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("beside.tabs")
            BesideAddMenu(adding: $adding)
            BesideArrangeMenu()
            Button { model.besideOpen = false } label: {
                Image(systemName: "xmark").frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.muted)
            .help("Put the column away (its tabs stay open: ⌥⌘C brings it back)")
            .accessibilityLabel("Close the commentary")
            .accessibilityIdentifier("beside.putAway")
            .padding(.trailing, 6)
        }
        .frame(minHeight: 38)
    }
}

/// One tab: its mark and name (choosing it shows it), its link, its ×, and its menu.
struct BesideTabChip: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var multipleWindows
    let tab: BesideTabs.Tab
    /// Where it shows (nil: waiting in the strip), whether it has the focus, whether two show.
    let side: Int?
    let focused: Bool
    let twoShowing: Bool
    let together: Bool
    @State private var targeted = false

    var body: some View {
        let title = model.besideTabTitle(tab.id)
        let linked = model.isBesideLinked(tab.id)
        let hasLink = AppModel.besideHasLink(tab.id)
        HStack(spacing: 3) {
            Button { withAnimation(.easeOut(duration: 0.15)) { model.selectBesideTab(tab.id) } } label: {
                HStack(spacing: 4) {
                    Image(systemName: BesideTabMark.symbol(tab.id)).font(.caption)
                        .foregroundStyle(side != nil ? ContentKind.commentary.color : Theme.muted)
                    Text(title).font(.callout.weight(side != nil ? .semibold : .regular)).lineLimit(1)
                        .frame(maxWidth: 170)
                    if twoShowing, let side {
                        // Which side it shows on, two showing.
                        Image(systemName: side == 0 ? "rectangle.lefthalf.filled" : "rectangle.righthalf.filled")
                            .font(.caption2).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.leading, 8).padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title + (side != nil ? (twoShowing ? (side == 0 ? ", showing on the left" : ", showing on the right") : ", showing") : ""))
            .accessibilityValue(focused ? "focused" : "")
            .accessibilityIdentifier("beside.tab.\(tab.id)")
            if hasLink {
                Button { model.setBesideLink(tab.id, !linked) } label: {
                    Image(systemName: linked ? "link" : "link.badge.plus").font(.caption2)
                        .frame(width: 22, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(linked ? Theme.accent : Theme.faint)
                .help(linked ? "Linked: follows the Bible's reading (click to stay where it is)" : "Unlinked: stays where it is (click to follow the Bible's reading)")
                .accessibilityLabel(linked ? "Unlink \(title) from the Bible" : "Link \(title) to the Bible")
                .accessibilityValue(linked ? "linked" : "unlinked")
                .accessibilityIdentifier("beside.tab.link.\(tab.id)")
            }
            Button { withAnimation(.easeOut(duration: 0.15)) { model.closeBesideTab(tab.id) } } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.muted)
            .help("Close this tab (open it again from +)")
            .accessibilityLabel("Close \(title)")
            .accessibilityIdentifier("beside.tab.close.\(tab.id)")
            .padding(.trailing, 4)
        }
        .background(background, in: Capsule())
        .overlay(Capsule().stroke(focused ? Theme.accent.opacity(0.55) : side != nil ? Theme.accent.opacity(0.25) : .clear, lineWidth: focused ? 1.5 : 1))
        .overlay(alignment: .leading) {
            // Where a tab dropped here goes: before this one.
            if targeted { Capsule().fill(Theme.accent).frame(width: 3).offset(x: -3) }
        }
        .contentShape(Capsule())
        .draggable(BesideTabDrag.payload(tab.id)) {
            Label(title, systemImage: BesideTabMark.symbol(tab.id)).padding(6).background(.regularMaterial, in: Capsule())
        }
        .dropDestination(for: String.self) { items, _ in
            guard let dropped = items.lazy.compactMap(BesideTabDrag.id).first, dropped != tab.id, model.besideTabs.contains(dropped) else { return false }
            withAnimation(.easeOut(duration: 0.15)) { model.besideTabs.move(dropped, before: tab.id) }
            return true
        } isTargeted: { targeted = $0 }
        .contextMenu { menu(title: title, linked: linked, hasLink: hasLink) }
    }

    private var background: Color {
        if focused { return Theme.accent.opacity(0.16) }
        if side != nil { return Theme.accent.opacity(0.08) }
        return Color.secondary.opacity(0.06)
    }

    @ViewBuilder private func menu(title: String, linked: Bool, hasLink: Bool) -> some View {
        if side == nil {
            Button { model.selectBesideTab(tab.id) } label: { Label("Show Here", systemImage: "rectangle") }
            // The iPhone's one column shows one at a time (lane BOOK, W1-91).
            if !Device.isPhone {
                Button { model.besideTabs.showBeside(tab.id); model.besideOpen = true } label: {
                    Label(twoShowing ? "Show on the Other Side" : "Show Side by Side", systemImage: "rectangle.split.2x1")
                }
            }
        } else {
            if model.besideTabs.canMoveToOtherSide(tab.id) {
                Button { model.besideTabs.toOtherSide(tab.id) } label: { Label("Move to Other Side", systemImage: "arrow.left.arrow.right") }
            }
            if twoShowing {
                Button { model.besideTabs.select(tab.id); model.besideTabs.unsplit() } label: { Label("Show Alone", systemImage: "rectangle") }
            }
        }
        if hasLink {
            Button { model.setBesideLink(tab.id, !linked) } label: {
                Label(linked ? "Unlink from the Bible" : "Link to the Bible", systemImage: linked ? "link" : "link.badge.plus")
            }
        }
        if multipleWindows {
            Button {
                openWindow(value: WindowPlace(book: model.location.book, chapter: model.location.chapter, verse: model.selection?.start,
                                              endVerse: model.selection.map { $0.end == $0.start ? nil : $0.end } ?? nil, beside: tab.id))
            } label: { Label("Open in New Window", systemImage: "macwindow.badge.plus") }
        }
        Divider()
        Button(role: .destructive) { model.closeBesideTab(tab.id) } label: { Label("Close", systemImage: "xmark") }
        if model.besideTabs.tabs.count > 1 {
            Button { model.closeOtherBesideTabs(tab.id) } label: { Label("Close Other Tabs", systemImage: "xmark.square") }
        }
    }
}

/// What + is choosing a commentary for: a tab of its own, or a second beside the one showing.
enum BesideChooser: String, Identifiable {
    case tab, compare
    var id: String { rawValue }
}

/// + : a commentary (as a tab, or a second side by side, chosen with what each has here), Every
/// work on the verse, a book.
struct BesideAddMenu: View {
    @Environment(AppModel.self) private var model
    @Binding var adding: BesideChooser?

    var body: some View {
        Menu {
            Button { adding = .tab } label: { Label("Commentary…", systemImage: "text.book.closed") }
            Button { adding = .compare } label: { Label("Compare with a Second Commentary…", systemImage: "rectangle.split.2x1") }
            if !model.besideTabs.contains(EveryWork.columnID) {
                Button { model.openBesideTab(EveryWork.columnID) } label: { Label("Every Source on This Verse", systemImage: "square.stack") }
            }
            if !model.besideTabs.contains(VerseByVerse.columnID) {
                // Your works through the chapter, verse by verse (lane Verse by verse).
                Button { model.openBesideTab(VerseByVerse.columnID) } label: { Label("Verse by Verse", systemImage: "list.bullet.indent") }
            }
            // A book opens in a tile of its own now (decision 118: ⌥⌘O, the Library's Open in a New Tile).
        } label: {
            Image(systemName: "plus").frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(AppModel.columnsAreTabs ? "Open another tab linked to the Bible: a commentary, a second side by side, or Every source on this verse"
              : "Open beside the text: a commentary, a second side by side, or Every source on this verse")
        .accessibilityLabel(AppModel.columnsAreTabs ? "Open another commentary" : "Open beside the text")
        .accessibilityIdentifier("beside.add")
        // On the menu itself, which stays, not on its passing items.
        .popover(item: $adding) { Chooser(kind: $0) { adding = nil } }
    }
}

/// ⋯ : the stock arrangements (re-tiling what's open), and the layouts (named, and as each device
/// last closed).
struct BesideArrangeMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            // Every tab by name, where the strip has room for two or three (a phone): Logos's Tabs list.
            Section("Tabs") {
                ForEach(model.besideTabs.tabs) { tab in
                    Button { model.selectBesideTab(tab.id) } label: {
                        let shown = model.besideTabs.side(of: tab.id) != nil
                        Label(model.besideTabTitle(tab.id), systemImage: shown ? "checkmark" : BesideTabMark.symbol(tab.id))
                    }
                }
            }
            BesideTilingButtons()
        } label: {
            Image(systemName: "rectangle.3.group").frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Arrange: the Bible alone, one beside, two side by side, one below; layouts")
        .accessibilityLabel("Arrange the tabs beside the text")
        .accessibilityIdentifier("beside.arrange")
    }
}

/// The four stock arrangements, the one the window is in checked.
struct BesideTilingButtons: View {
    @Environment(AppModel.self) private var model
    @State private var comparing = false

    var body: some View {
        let now = model.tiling
        ForEach(BesideTiling.allCases) { tiling in
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    if !model.tile(tiling) { model.message = "Open a second tab beside the text first (+)" }
                }
            } label: {
                Label(tiling.title, systemImage: now == tiling ? "checkmark" : tiling.symbol)
            }
            .disabled(tiling == .two && model.besideTabs.tabs.count < 2)
        }
    }
}

/// Every work alone below the text (decision 93): its head takes the column's buttons, under ⋯.
struct BesideCondensedButtons: View {
    @Environment(AppModel.self) private var model
    @State private var adding: BesideChooser?

    var body: some View {
        let linked = model.isBesideLinked(EveryWork.columnID)
        HStack(spacing: 0) {
            Menu {
                Toggle(isOn: Binding(get: { linked }, set: { model.setBesideLink(EveryWork.columnID, $0) })) {
                    Label("Follow Your Reading", systemImage: "link")
                }
                Button { adding = .compare } label: { Label("Compare with a Second Commentary…", systemImage: "rectangle.split.2x1") }
                Button { adding = .tab } label: { Label("Another Commentary…", systemImage: "text.book.closed") }
                Divider()
                BesideTilingButtons()
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 34, height: 34).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Follow your reading, compare, or a book beside")
            .accessibilityIdentifier("beside-more")
            .popover(item: $adding) { kind in
                BesideAddMenu.Chooser(kind: kind) { adding = nil }
            }
            Button { model.besideOpen = false } label: { Image(systemName: "xmark").frame(width: 34, height: 34).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.muted)
                .help("Close the commentary")
                .accessibilityLabel("Close the commentary")
        }
    }
}

extension BesideAddMenu {
    /// The chooser on its own, for a menu other than +.
    struct Chooser: View {
        @Environment(AppModel.self) private var model
        let kind: BesideChooser
        let done: () -> Void
        @AppStorage("besideCompareWith") private var lastCompared = ""

        var body: some View {
            let book = model.location.book, chapter = model.location.chapter
            let verses = model.selection.map { ($0.start, $0.end) } ?? model.readingVerse.map { ($0, $0) }
            SourceChooser(title: kind == .compare ? "Compare with a second commentary" : AppModel.columnsAreTabs ? "Another commentary" : "A commentary beside the text",
                          chapterLabel: book == "Psalms" ? "Psalm \(chapter)" : "\(book) \(chapter)",
                          versesLabel: verses.map { "\(chapter):\($0.0)" + ($0.1 != $0.0 ? "–\($0.1)" : "") },
                          choices: model.columnChoices(book: book, chapter: chapter, start: verses?.0, end: verses?.1)
                            .filter { kind == .tab || !model.besideTabs.shown.contains($0.id) },
                          current: kind == .tab ? model.besideTabs.ids : [],
                          suggested: kind == .compare && !lastCompared.isEmpty ? lastCompared : nil, suggestedLabel: "Compared last time",
                          scope: .chapter) { id in
                // The iPhone compares in a sheet, one under the other, the column's tabs unchanged.
                // Against the commentary in front, else the column's first (from Every work's menu); with
                // none to compare against, it opens as a tab, never as two showing.
                if kind == .compare, Device.isPhone {
                    let first = [model.besideTabs.activeID].compactMap { $0 }.filter(model.openLibrary.isCommentary).first
                        ?? model.besideTabs.ids.first { $0 != id && model.openLibrary.isCommentary($0) }
                    if let first {
                        model.phoneCompare = CommentaryPair(first: first, second: id,
                                                            place: VersePlace(book: book, chapter: chapter, start: verses?.0 ?? 1, end: verses?.1 ?? verses?.0 ?? 1))
                        lastCompared = id
                    } else {
                        model.openBesideTab(id)
                    }
                    done()
                    return
                }
                model.openBesideTab(id, split: kind == .compare)
                if kind == .compare { lastCompared = id }
                done()
            }
        }
    }
}
