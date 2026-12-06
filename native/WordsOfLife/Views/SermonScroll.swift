import SwiftUI
import PencilKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A scroll reads the pieces in their places; it owns no copy of their writing.
struct SermonScrollView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let sermonUID: String
    @State private var go = ""
    @State private var problem: String?
    @State private var passages = false
    /// The head folded to one line: the name, Pen, Done. Kept per device.
    @AppStorage("sermonScrollHeadFolded") private var headFolded = false
    private var input: SermonScrollInput { model.sermonScrollInput }
    /// The Go/chip problem and the save queue's, each once.
    private var sheetProblems: [String] {
        var out: [String] = []
        for issue in [problem, input.problem].compactMap({ $0 }) where !out.contains(issue) { out.append(issue) }
        return out
    }

    var body: some View {
        GeometryReader { offered in content(width: offered.size.width) }
        #if os(iOS)
        // The scroll owns this presentation. A chip-anchored popover in the
        // reflowing header can keep repositioning while autofocus brings up the keyboard,
        // leaving the regular-width iPad editor visible but unable to receive a touch.
        .sheet(isPresented: $passages) {
            if let sermon = model.actions.sermon(sermonUID) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            passageEditor(sermon).frame(maxWidth: .infinity)
                            // The header behind the sheet can't be seen: a refused chip says why here.
                            ForEach(sheetProblems, id: \.self) { issue in
                                Text(issue).font(.caption).foregroundStyle(.red).padding(.horizontal)
                                    .accessibilityIdentifier("sermonPassagesProblem")
                            }
                        }
                    }
                    .navigationTitle("Sermon passages")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { passages = false }
                                .accessibilityIdentifier("sermonPassagesDone")
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        #endif
    }
    private func content(width: CGFloat) -> AnyView {
        let _ = model.revision; let _ = model.writingRevision
        guard let sermon = model.actions.sermon(sermonUID), sermon.deletedAt == nil else {
            // Put in the Trash elsewhere: Done still closes the tab or the iPhone's cover (its writing waits for it).
            return AnyView(VStack(spacing: 12) {
                Text("This sermon is not here. Restore it from Sermons I Heard.")
                Button("Done") { model.sermonScrollUID = sermonUID; model.closeMissingSermonScroll() }
                    .accessibilityIdentifier("sermonScrollMissingDone")
                if let issue = input.problem { Text(issue).font(.caption).foregroundStyle(.red) }
            }.padding())
        }
        return AnyView(VStack(spacing: 0) {
            header(sermon, width: width)
            Divider()
            SermonScrollBoardHost(sermonUID: sermonUID, input: input)
            // Over the page, not beside it: opening or closing them never moves the page.
            .overlay(alignment: .topLeading) { SermonScrollUndoPill(input: input, sermonUID: sermonUID) }
            .overlay(alignment: .top) { SermonScrollPens(input: input, delete: { input.deleteLassoed?() }) }
        }
        .background(Theme.page)
        .onAppear {
            model.sermonScrollUID = sermonUID; model.enterSermon(sermonUID)
            input.model = model; input.session = sermonUID; input.recover()
            model.flushSermonScroll = { [weak input] in input?.flush() ?? true }
            if model.historyIsNow { _ = model.save { try model.actions.startSermonScroll(sermon) } }
        }
        .onDisappear { _ = input.flush(); model.settleScrollWriting() })
    }
    private func header(_ sermon: SermonSession, width: CGFloat) -> AnyView {
        // Keep one passage button and Go to field through width and passage changes.
        // The iOS editor is presented by the stable scroll root, outside this layout.
        let controls = width < 650
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            if headFolded {
                HStack(spacing: 10) {
                    Text(sermon.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    headEnd
                }
            } else {
                controls {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(sermon.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text([SermonRecord.dayLabel(sermon.heldOn), model.actions.sermonStart(sermon)?.formatted(date: .omitted, time: .shortened)]
                                .compactMap { $0 }.joined(separator: " · ")).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        passageButton(sermon)
                        goField(sermon)
                    }
                    HStack(spacing: 10) {
                        Spacer(minLength: 0)
                        #if os(macOS)
                        Toggle("Text", isOn: Binding(get: { input.typing }, set: { input.typing = $0; if $0 { input.tool = .pen } }))
                            .toggleStyle(.button).keyboardShortcut("t", modifiers: []).accessibilityIdentifier("sermonScrollTextTool")
                        #endif
                        Button("Sermon’s Page") { if input.flush() { model.showSermonsPage(sermon) } }
                            .accessibilityIdentifier("sermonScrollPage").disabled(model.drawing != nil)
                        headEnd
                    }
                }
            }
            ForEach(model.actions.items(in: sermon).filter { model.actions.editedOnOlderDevice($0.note.uid) }, id: \.note.uid) { item in
                Button("Edited on an older device") {
                    guard input.flush() else { return }
                    guard let old = model.actions.legacyNoteDrawings(item.note).first else {
                        model.message = "That older revision has no drawing link. Earlier Versions keeps its history."; return
                    }
                    model.openNoteLeaf(item.note, drawingUID: old)
                }
                .font(.caption).accessibilityIdentifier("leaf.olderDevice")
                .accessibilityLabel("Edited on an older device. Open handwritten page for " + (item.note.title.isEmpty ? sermon.displayTitle : item.note.title))
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red).accessibilityIdentifier("sermonGoProblem") }
            if let issue = input.problem {
                HStack { Text(issue).font(.caption); Button("Retry") { _ = input.flush() } }
                    .foregroundStyle(.red).accessibilityIdentifier("sermonScrollUnsaved")
            }
        }.padding(.horizontal, 12).padding(.vertical, 6))
    }
    /// Pen, Done and Page only, wherever the head stands: folded, it's one slim line (decision 138's).
    private var headEnd: some View {
        HStack(spacing: 10) {
            SermonScrollPensButton()
            Button("Done") { if input.flush() { model.doneSermonScroll() } }
                .accessibilityIdentifier("sermonScrollDone").disabled(model.drawing != nil)
            Button { withAnimation(.easeOut(duration: 0.15)) { headFolded.toggle() } } label: {
                Image(systemName: headFolded ? "chevron.down" : "chevron.up").frame(width: 30, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(headFolded ? "Show the passage, Go to and the sermon's page again" : "Fold this line away for more page")
            .accessibilityLabel("Page only").accessibilityValue(headFolded ? "On" : "Off")
            .accessibilityIdentifier("sermonScrollPageOnly")
        }
    }
    private func passageButton(_ sermon: SermonSession) -> some View {
        Button(sermon.mainPassage?.formatted ?? "Main passage…") { if input.flush() { passages = true } }
            .lineLimit(1).accessibilityIdentifier("sermonMainPassage")
            #if os(macOS)
            .popover(isPresented: $passages, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                passageEditor(sermon).presentationCompactAdaptation(.popover)
            }
            #endif
    }
    private func passageEditor(_ sermon: SermonSession) -> some View {
        SermonPassagesEditor(sermon: sermon) { chip in
            guard input.flush() else { if input.problem == nil { problem = "Finish saving the writing first" }; return }
            switch model.sermonScrollGo(chip.passage.formatted, sermon: sermon) {
            case .went: passages = false; problem = nil
            case .notAPassage(let text): problem = text
            }
        }
    }
    private func goField(_ sermon: SermonSession) -> some View {
        TextField("Go to", text: $go, prompt: Text("rom 8 28"))
            .textFieldStyle(.roundedBorder).frame(minWidth: 120, maxWidth: 300)
            .accessibilityIdentifier("sermonGoTo")
            .onSubmit {
                guard input.flush() else { return }
                switch model.sermonScrollGo(go, sermon: sermon) {
                case .went: go = ""; problem = nil
                case .notAPassage(let text): problem = text
                }
            }
    }
}

/// The board, on its own: a stroke or a choice of pen asks only this again, never the head above it
/// (whose start time reads the sermon's pieces).
struct SermonScrollBoardHost: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let sermonUID: String; let input: SermonScrollInput
    var body: some View {
        // What the board reads: these reach it, and a new layout only if what it lays out changed.
        let _ = (model.revision, model.writingRevision, model.inkRevision, model.scrollRevision)
        let _ = (input.tool, input.markerColor, input.markerSize, model.scriptureInk.color, model.scriptureInk.sizeIndex, model.scriptureInk.fingerDraws)
        GeometryReader { offered in
            SermonScrollNative(model: model, sermonUID: sermonUID, input: input, width: offered.size.width, dark: scheme == .dark)
        }
    }
}

/// Pen, in the scroll's head: the pens opened or closed over the page, as in the drawing box.
struct SermonScrollPensButton: View {
    @AppStorage(DrawingSheet.paletteKey) private var open = true
    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
            Label("Pen", systemImage: open ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                .font(.callout.weight(.semibold)).lineLimit(1).frame(height: 34).padding(.horizontal, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(open ? Theme.accent : Theme.ink.opacity(0.8))
        .fixedSize()
        .help(open ? "Put the pens away (the pen in hand stays in hand)" : "The pens: the pen, highlighter, eraser, lasso, colours and thicknesses")
        .accessibilityLabel("Pens").accessibilityValue(open ? "Open" : "Closed")
        .accessibilityAddTraits(open ? .isSelected : [])
        .accessibilityIdentifier("toolsPalette")
    }
}

/// Undo and Redo, a small pill at the page's top left, as in the drawing box.
struct SermonScrollUndoPill: View {
    @Environment(AppModel.self) private var model
    let input: SermonScrollInput; let sermonUID: String
    var body: some View {
        HStack(spacing: 2) {
            Button { input.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 32, height: 34).contentShape(Rectangle()) }
                .disabled(!input.undoSteps.contains { $0.session == sermonUID }).accessibilityLabel("Undo").accessibilityIdentifier("sermonScrollUndo")
            Button { input.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 32, height: 34).contentShape(Rectangle()) }
                .disabled(!input.redoSteps.contains { $0.session == sermonUID }).accessibilityLabel("Redo").accessibilityIdentifier("sermonScrollRedo")
        }
        .padding(.horizontal, 6).frame(height: 40)
        .background(Capsule(style: .continuous).fill(.regularMaterial))
        .overlay(Capsule(style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
        .buttonStyle(.plain).padding(8).disabled(!model.historyIsNow)
    }
}

/// One row floating over the page's top edge, the drawing box's (decision 138): the pen, highlighter,
/// eraser and lasso, then the tool's colours and thicknesses. It scrolls where the page is narrower.
struct SermonScrollPens: View {
    /// Room at the scroll's top for the row (its 50 points and their margin).
    static let clearance: CGFloat = 62
    @Environment(AppModel.self) private var model
    @AppStorage(DrawingSheet.paletteKey) private var open = true
    let input: SermonScrollInput; let delete: () -> Void
    var body: some View {
        if open {
            ViewThatFits(in: .horizontal) { row; ScrollView(.horizontal, showsIndicators: false) { row } }
                .background(Capsule(style: .continuous).fill(.regularMaterial))
                .overlay(Capsule(style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
                .clipShape(Capsule(style: .continuous))
                .buttonStyle(.plain)
                .padding(.top, 8).padding(.leading, 92).padding(.trailing, 12)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .disabled(!model.historyIsNow)
                .accessibilityElement(children: .contain).accessibilityLabel("The pens").accessibilityIdentifier("toolsPaletteRow")
        }
    }
    /// `AnyView`, as the box's row is: twice in a `ViewThatFits`, a deep generic type ran the 1 MB stack out (0.71.1).
    private var row: AnyView {
        AnyView(HStack(spacing: 8) {
            tool(.pen, "Pen", .ball, id: "sermonScrollPen") { input.tool = .pen; input.typing = false; model.chooseInkPen(.ball) }
            tool(.highlighter, "Highlighter", .marker, id: "sermonScrollHighlighter") { input.tool = .highlighter; input.typing = false }
            tool(.eraser, "Eraser", .eraser, id: "sermonScrollEraser") { input.tool = .eraser; input.typing = false }
            tool(.lasso, "Lasso", .lasso, id: "sermonScrollLasso") { input.tool = .lasso; input.typing = false }
            #if os(iOS)
            // Right after the tools: where the row scrolls, it stays in reach.
            Button { model.scriptureInk.fingerDraws.toggle() } label: {
                Image(systemName: "hand.draw").font(.system(size: 18)).frame(width: 40, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9).fill(model.scriptureInk.fingerDraws ? Theme.accentWash : .clear))
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Draw with Finger").accessibilityIdentifier("sermonScrollFinger")
            .accessibilityValue(model.scriptureInk.fingerDraws ? "On" : "Off")
            .accessibilityAddTraits(model.scriptureInk.fingerDraws ? .isSelected : [])
            #endif
            if input.tool == .pen || input.tool == .highlighter {
                rule; colors; rule; sizes
            }
            if input.tool == .lasso, input.lassoed > 0 {
                rule
                Button(role: .destructive, action: delete) { Label("Delete", systemImage: "trash").font(.callout).padding(.horizontal, 6).frame(height: 34).contentShape(Rectangle()) }
                    .accessibilityIdentifier("sermonScrollLassoDelete")
            }
        }
        .padding(.horizontal, 12).frame(height: 50))
    }
    private var rule: some View { Rectangle().fill(Theme.rule).frame(width: 0.75, height: 26) }
    private func tool(_ which: SermonScrollTool, _ name: String, _ mode: DrawingTools.Mode, id: String, choose: @escaping () -> Void) -> AnyView {
        let chosen = input.tool == which && !input.typing
        let inkless = which == .eraser || which == .lasso
        let color = which == .highlighter ? markerPresets.colors[safe: input.markerColor] ?? "gold" : model.scriptureInk.color
        return AnyView(Button(action: choose) {
            VStack(spacing: 3) {
                Image(systemName: DrawingSheet.symbol(mode)).font(.system(size: 19, weight: .medium)).frame(height: 22)
                Capsule().fill(inkless ? Color.clear : Color(hex: DrawingFormat.shades(color).light))
                    .overlay(Capsule().stroke(inkless ? .clear : Color.primary.opacity(0.2), lineWidth: 0.5))
                    .frame(width: 18, height: 3)
            }
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 9).fill(chosen ? Theme.accentWash : .clear))
            .contentShape(Rectangle())
        }
        .help(name).accessibilityLabel(name).accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier(id))
    }
    private var markerPresets: DrawingTools.Presets { model.scriptureInk.tools.presets(.marker) }
    private var penPresets: DrawingTools.Presets { model.scriptureInk.tools.presets(.ball) }
    private var colors: AnyView {
        let marking = input.tool == .highlighter
        let presets = marking ? markerPresets.colors : penPresets.colors
        let chosen = marking ? (presets[safe: input.markerColor] ?? "gold") : model.scriptureInk.color
        let shown = presets.contains(chosen) ? presets : [chosen] + presets
        return AnyView(HStack(spacing: 6) {
            ForEach(shown, id: \.self) { name in
                Button {
                    if marking { input.markerColor = presets.firstIndex(of: name) ?? 0 } else { model.chooseInkColor(name) }
                } label: {
                    Circle().fill(Color(hex: DrawingFormat.shades(name).light)).frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Theme.accent, lineWidth: name == chosen ? 2.5 : 0).padding(-3))
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .help(DrawingTools.Palette.name(name)).accessibilityLabel(DrawingTools.Palette.name(name))
                .accessibilityAddTraits(name == chosen ? .isSelected : [])
            }
            if !marking {
                ColorPicker("Another colour", selection: Binding(get: { Color(hex: DrawingFormat.shades(model.scriptureInk.color).light) }, set: { color in
                    #if os(macOS)
                    if let c = NSColor(color).usingColorSpace(.deviceRGB) { model.chooseInkColor(String(format: "#%02x%02x%02x", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))) }
                    #else
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) { model.chooseInkColor(String(format: "#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))) }
                    #endif
                }), supportsOpacity: false).labelsHidden().accessibilityIdentifier("sermonScrollColor")
            }
        })
    }
    private var sizes: AnyView {
        let marking = input.tool == .highlighter
        let mode: DrawingTools.Mode = marking ? .marker : .ball
        let sizes = model.scriptureInk.tools.presets(mode).sizes, range = DrawingTools.range(mode)
        let chosen = marking ? input.markerSize : model.scriptureInk.sizeIndex
        return AnyView(HStack(spacing: 4) {
            ForEach(Array(sizes.enumerated()), id: \.offset) { i, size in
                Button {
                    if marking { input.markerSize = i } else { model.chooseInkSize(i) }
                } label: {
                    let dot = 4 + 14 * (size - range.lowerBound) / max(1, range.upperBound - range.lowerBound)
                    Circle().fill(Color.primary).frame(width: dot, height: dot).frame(width: 34, height: 34)
                        .background(Circle().fill(chosen == i ? Theme.accentWash : .clear)).contentShape(Rectangle())
                }
                .help(DrawingSheet.sizeName(i, of: sizes.count)).accessibilityLabel(DrawingSheet.sizeName(i, of: sizes.count)).accessibilityIdentifier("sermonScrollSize\(i)")
                .accessibilityAddTraits(chosen == i ? .isSelected : [])
            }
        })
    }
}
private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

#if os(iOS)
/// Tells the board when it gets its size: made at no size, its canvas took the first stroke at none,
/// and that stroke was lost (a new sermon's first, seen 2026-11-03).
final class SermonScrollHost: UIScrollView {
    var resized: () -> Void = {}
    private var known = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != known { known = bounds.size; resized() }
    }
}
#endif

#if os(macOS)
struct SermonScrollNative: NSViewRepresentable {
    var model: AppModel; var sermonUID: String; var input: SermonScrollInput; var width: CGFloat; var dark: Bool
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: SermonScrollPens.clearance, left: 0, bottom: 0, right: 0)
        scroll.setAccessibilityIdentifier("sermonScroll")
        let board = SermonScrollBoard(); scroll.documentView = board
        board.configure(model, sermonUID, input, width, dark)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? SermonScrollBoard)?.update(model, sermonUID, input, width, dark)
    }
}
#else
struct SermonScrollNative: UIViewRepresentable {
    var model: AppModel; var sermonUID: String; var input: SermonScrollInput; var width: CGFloat; var dark: Bool
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = SermonScrollHost(); let board = SermonScrollBoard(); scroll.addSubview(board); board.scroll = scroll
        scroll.resized = { [weak board] in board?.visible() }
        // The page starts below the pens floating over it, and scrolls under them.
        scroll.contentInset.top = SermonScrollPens.clearance; scroll.contentOffset.y = -SermonScrollPens.clearance
        // Keep the container's identity on this view. A SwiftUI ancestor identifier replaces
        // the header controls' own identifiers on iPad/iPhone.
        scroll.accessibilityIdentifier = "sermonScroll"
        scroll.delegate = board; board.configure(model, sermonUID, input, width, dark)
        return scroll
    }
    func updateUIView(_ scroll: UIScrollView, context: Context) {
        (scroll.subviews.first { $0 is SermonScrollBoard } as? SermonScrollBoard)?.update(model, sermonUID, input, width, dark)
    }
}
#endif

#if os(iOS)
/// The iPhone's full-screen scroll owns its fallback box; the covered root never builds a second
/// canvas. (The iPad's scroll is a tab, with the box beside the app.)
struct SermonScrollPresentation: View {
    @Environment(AppModel.self) private var model
    let sermonUID: String
    var body: some View {
        SermonScrollView(sermonUID: sermonUID)
            .fullScreenCover(item: Binding(get: { model.drawing }, set: { model.drawing = $0 })) { request in
                DrawingSheet(request: request).modifier(ChapterOver(enabled: true))
                    .sheet(item: Binding(get: { model.prayerFromPassage }, set: { model.prayerFromPassage = $0 })) { PrayerPassageSheet(passage: $0.passage) }
            }
            .modifier(EditorReplaceDialog())
            .alert("Words of Life", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
                Button("OK") { model.problem = nil }
            } message: { Text(model.problem ?? "") }
    }
}
#endif
