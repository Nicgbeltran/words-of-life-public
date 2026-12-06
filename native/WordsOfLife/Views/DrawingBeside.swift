#if os(iOS)
import SwiftUI

/// iPad: the app (the sidebar and the tiles, every tab) with the drawing box beside it while it's
/// open, as GoodNotes sits beside a Bible app in Split View. Drag the handle between them to give
/// the app or the page more room (it settles on a third, half or two thirds when close), and
/// double-tap it to share the width evenly. The split is kept on this device. The app works as it
/// does with the box closed (lane S1; the author, 2026-10-23: "remove ALL restrictions there seems to be
/// when a sermon is open. Make it like a normal tab"): search, word studies, the Library, the
/// sidebar, every tab and its ×. The note being written stays the one the drawing goes into until
/// it's inserted or cancelled (AppModel.canReplaceEditor).
///
/// The app is one view whether the box is open or not, and the box one view whatever its width: the
/// app at the ZStack's first place, the box at its last (`.id(request.id)`), each only moved and
/// sized, so neither is built again (nor a stroke or the Bible's ink dropped) when the box opens,
/// the divider moves, Page only (the box's, `writingFocus`) changes or the window narrows.
///
/// With Page only on, or in a window too narrow for both (a small window, a third of the
/// screen), the box takes the whole width and the app stays built under it, out of sight; the box's
/// Show Bible slides the app itself in over it, and Back to writing or a tap beside it puts it away.
struct DrawingBeside<App: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder var app: App
    /// The app's share of the width beside the box.
    @AppStorage("drawingBesideShare") private var share = 0.5
    /// The box's Page only (lane S2): the box takes the whole width.
    @AppStorage("writingFocus", store: AppModel.viewDefaults) private var writingFocus = false
    /// Where the handle is while it's dragged (the app's width); the panes resize on release.
    @State private var dragging: CGFloat?
    /// The divider's one-time label (WritingTip.divider), the first time the box opens beside the app.
    @State private var dividerTip = false
    /// The app slid in over the box, where the box takes the whole width.
    @State private var appOver = false

    static var readerMin: CGFloat { 320 }
    static var drawingMin: CGFloat { 420 }
    static var gutter: CGFloat { 12 }
    /// The app over a narrow box at most this wide (as the chapter's panel was).
    static var overWidth: CGFloat { 520 }

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.width, height = geo.size.height
            // A sermon's box is in its tab (SermonBoxTab): the app takes the width, and it isn't built here too.
            // So is the study board's while the board is on screen (StudyBoardWriting.swift).
            let request = model.drawing.flatMap { $0.sermonUID == nil ? $0 : nil }.flatMap { model.boxHostedByPage($0) ? nil : $0 }
            let room = total >= Self.readerMin + Self.gutter + Self.drawingMin
            // The app and the box side by side; else the box takes the whole width over the app.
            let beside = request != nil && room && !writingFocus
            let over = request != nil && !beside
            let reader = Self.readerWidth(share: share, total: total)
            // Kept at its share under the box (Page only), so turning it off lays out nothing.
            let appWidth = request == nil ? total : room ? reader : min(total - 44, Self.overWidth)
            let shows = !over || appOver
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    if over { DrawingAppHead { toggle() } }
                    app
                }
                .frame(width: appWidth, height: height)
                // No shadow on the app over the box: a blur behind the whole window on every frame slowed the
                // iPad's launch past its baseline (lane S1's landing, 7.1 s against 5.5). A hairline shows its edge.
                .background { Rectangle().fill(Theme.deskStyle) }
                .overlay(alignment: .trailing) {
                    if over && appOver { Rectangle().fill(Theme.pageEdge).frame(width: 0.75).allowsHitTesting(false) }
                }
                // Out of sight under the box: moved off the window's leading edge, still built.
                .offset(x: shows ? 0 : -(appWidth + 30))
                .allowsHitTesting(shows)
                .accessibilityHidden(!shows)
                .zIndex(over ? 3 : 0)
                if over, appOver {
                    Color.black.opacity(0.18)
                        .frame(width: total, height: height)
                        .contentShape(Rectangle())
                        .onTapGesture { toggle() }
                        // A tap beside the app is a shortcut; Back to writing at its top is the way back.
                        .accessibilityHidden(true)
                        .transition(.opacity)
                        .zIndex(2)
                }
                if beside {
                    handle(total: total)
                        .frame(height: height)
                        .offset(x: reader)
                        .zIndex(1)
                }
                if let request {
                    DrawingSheet(request: request)
                        .id(request.id)
                        // Show Bible, and a passage gone to from a sermon's row, bring the app in over the
                        // box, with what it had in front (Today, Memory or the Bible, as the chapter's
                        // panel showed them).
                        .environment(\.showChapterOverDrawing, over ? { toggle() } : nil)
                        .environment(\.revealChapterOverDrawing, over ? { if !appOver { toggle() } } : nil)
                        .frame(width: beside ? max(0, total - reader - Self.gutter) : total, height: height)
                        .offset(x: beside ? reader + Self.gutter : 0)
                        .zIndex(1)
                }
            }
            .overlay {
                if beside, let at = dragging { preview(total: total, at: at) }
            }
            .overlay(alignment: .topLeading) {
                if beside, dividerTip, dragging == nil { dividerLabel(at: reader + Self.gutter, height: height) }
            }
            // Comes from the outer proposal, never a measured child. The root popup uses this
            // room only while the app and box are beside one another; otherwise it covers the box.
            // The model's `wordStudyAppRoom`, not a preference (lane speed-audit-9): nil while the box covers it.
            .onChange(of: beside ? CGRect(x: 0, y: 0, width: appWidth, height: height) : nil, initial: true) { _, room in
                if model.wordStudyAppRoom != room { model.wordStudyAppRoom = room }
            }
            .onDisappear { model.wordStudyAppRoom = nil }
            .coordinateSpace(.named("beside"))
            .onChange(of: over) {
                if !over { appOver = false }
                else if model.showingMemory, !appOver { toggle() }
            }
            // Go/Claude can open Memory while the app is out of sight under the box: in it comes.
            .onChange(of: model.memoryOpenRequest) {
                if over, model.showingMemory, !appOver { toggle() }
            }
            // What opens a tab beside the Bible asks whether the tiles can be seen (PassageTabs), per window.
            .onChange(of: over && !appOver, initial: true) { _, hidden in model.writingRoomAppHidden = hidden }
        }
        // Typing the note's words (at the top of the box) leaves both panes where they are; with the
        // box closed (or Memory's practice typed beside it), the app makes room for the keyboard as usual.
        .ignoresSafeArea(.keyboard, edges: model.drawing != nil && !model.showingMemory ? .bottom : [])
        .onChange(of: model.drawing?.id) { old, new in
            appOver = false
            // A box opening asked for its note in the Notes tab (`column = .detail`): the Bible comes to
            // the front instead, as the reader stood beside the box before (lane S1).
            if old == nil, new != nil, !model.boxHostedByPage(model.drawing), model.tiles.activeFront == Tiles.Tab.study { model.tab = nil }
        }
    }

    private func toggle() {
        withAnimation(.easeOut(duration: 0.22)) { appOver.toggle() }
        // Laid out afresh: show the note's words again.
        if appOver { model.revealNoteWords() }
    }

    /// The app's width for a share of `total`, keeping both panes usable.
    static func readerWidth(share: Double, total: CGFloat) -> CGFloat {
        let most = max(readerMin, total - gutter - drawingMin)
        return min(max((total - gutter) * CGFloat(share), readerMin), most).rounded()
    }

    /// The share a handle dropped at `x` gives the app: a third, half or two thirds when it's
    /// close to one, else where it was dropped.
    static func share(droppedAt x: CGFloat, total: CGFloat) -> Double {
        let width = max(total - gutter, 1)
        let raw = Double(readerWidth(share: Double(x / width), total: total) / width)
        let snap = [1.0 / 3, 0.5, 2.0 / 3].first { abs($0 - raw) < 0.035 }
        return snap ?? raw
    }

    private func handle(total: CGFloat) -> some View {
        ZStack {
            // The window's colour between the chapter's page and the drawing box's (the redesign's zones).
            Rectangle().fill(Theme.window)
            Capsule()
                .fill(dragging == nil ? Theme.faint.opacity(0.7) : Theme.accent)
                .frame(width: 5, height: 44)
        }
        .frame(width: Self.gutter)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.pageEdge).frame(width: 0.5) }
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.rule).frame(width: 0.5) }
        // A finger needs more than the gutter to catch: a few points over each pane too.
        .overlay {
            Color.clear
                .frame(width: Self.gutter + 16)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named("beside"))
                        .onChanged { drag in
                            let x = drag.location.x - Self.gutter / 2
                            dragging = Self.readerWidth(share: Double(x / max(total - Self.gutter, 1)), total: total)
                        }
                        .onEnded { drag in
                            let x = drag.location.x - Self.gutter / 2
                            withAnimation(.easeOut(duration: 0.2)) {
                                share = Self.share(droppedAt: x, total: total)
                                dragging = nil
                            }
                        })
                .onTapGesture(count: 2) {
                    withAnimation(.easeOut(duration: 0.2)) { share = 0.5 }
                }
        }
        .onAppear {
            // The first time on this device (idea 26): say the divider drags.
            let tips = WritingTips.standard
            guard tips.shouldShow(.divider, unaskedShown: false) else { return }
            tips.markSeen(.divider)
            withAnimation(.easeOut(duration: 0.2).delay(0.6)) { dividerTip = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Divider between the app and the drawing box")
        .accessibilityHint("Drag for more room for the drawing box or the app; double-tap to share evenly")
        .accessibilityValue("App \(Int((share * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.1 : -0.1
            share = Self.share(droppedAt: (total - Self.gutter) * CGFloat(share + step), total: total)
        }
    }

    /// A label beside the handle, on the page's side, for a few seconds: it takes no touches, so
    /// writing under it goes on, and it goes once the divider is dragged.
    private func dividerLabel(at x: CGFloat, height: CGFloat) -> some View {
        Label("Drag the divider for more room to write · double-tap it to share evenly", systemImage: "arrow.left.and.right")
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 300, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.25)))
            .offset(x: x + 8, y: height * 0.42)
            .allowsHitTesting(false)
            .transition(.opacity)
            .task {
                try? await Task.sleep(for: .seconds(7))
                withAnimation(.easeOut(duration: 0.3)) { dividerTip = false }
            }
    }

    /// While the handle moves, the two panes show where they'll end (as iPad's Split View does),
    /// so the chapter and the page are laid out once, on release.
    private func preview(total: CGFloat, at x: CGFloat) -> some View {
        HStack(spacing: 0) {
            ZStack {
                Rectangle().fill(.regularMaterial)
                Image(systemName: "book").font(.system(size: 34)).foregroundStyle(.secondary)
            }
            .frame(width: x)
            ZStack {
                Rectangle().fill(Theme.window)
                Capsule().fill(Theme.accent).frame(width: 5, height: 44)
            }
            .frame(width: Self.gutter)
            ZStack {
                Rectangle().fill(.regularMaterial)
                Image(systemName: "pencil.tip").font(.system(size: 34)).foregroundStyle(.secondary)
            }
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// Over the app where it has slid in over the drawing box: Back to writing. (A sermon's passage is
/// over the Bible's page in its tile: ReaderView.)
private struct DrawingAppHead: View {
    let back: () -> Void

    var body: some View {
        HStack {
            // Its name shown, at the leading end, where a way back is looked for (idea 26).
            Button { back() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.backward")
                    Text("Back to writing").lineLimit(1).fixedSize()
                }
                .font(Theme.label.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("Back to writing")
            .accessibilityIdentifier("memory.drawing.backToWriting")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
    }
}

/// Whether the app is out of sight under the drawing box (Page only, a narrow window):
/// a cross reference then shows its preview rather than a tab nobody can see (PassageTabs).
@MainActor enum WritingRoom {
    static var appHidden = false
}

/// The chapter over the iPhone's drawing box (it covers the screen; the iPhone has no tiles): the
/// box's Chapter button slides it in from the left, to read, select, copy or turn the page, and
/// Done, the button again or a tap beside it puts it away. The box stays underneath the whole time,
/// so its strokes, zoom and the note's words are as they were. The iPad slides the whole app in
/// instead (DrawingBeside).
struct ChapterOver: ViewModifier {
    @Environment(AppModel.self) private var model
    let enabled: Bool
    @State private var open = false

    func body(content: Content) -> some View {
        content
            .environment(\.showChapterOverDrawing, enabled ? { toggle() } : nil)
            // A passage gone to from a sermon's row (lane C2): in, and left in if it's in already.
            .environment(\.revealChapterOverDrawing, enabled ? { if !open { toggle() } } : nil)
            .overlay(alignment: .leading) {
                if enabled, open {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Color.black.opacity(0.18)
                                .contentShape(Rectangle())
                                .onTapGesture { toggle() }
                                .accessibilityLabel("Back to the drawing")
                                .accessibilityAddTraits(.isButton)
                            NavigationStack {
                                VStack(spacing: 0) {
                                    // Writing a sermon: its passage over the chapter (SermonNotebook.swift).
                                    SermonBesideSlot()
                                    DrawingReaderPage()
                                }
                                .toolbar {
                                    // Says where it goes (idea 26): the page is underneath, as it was.
                                    // At the leading end, where a way back is looked for: at the
                                    // trailing end the reader's own buttons (Sermon, Ink, Commentary,
                                    // Books…) pushed it into the bar's More menu in a 520-point panel,
                                    // and the page had no way back but a tap beside the panel.
                                    ToolbarItem(placement: .topBarLeading) {
                                        // Its name shown, which a Label's isn't in the iPad's toolbar
                                        // (a lone ‹ beside Previous and Next; see ToolbarFace).
                                        Button { toggle() } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "chevron.backward")
                                                Text("Back to writing").lineLimit(1).fixedSize()
                                            }
                                        }
                                        .accessibilityLabel("Back to writing")
                                        .accessibilityIdentifier("memory.drawing.backToWriting")
                                    }
                                }
                            }
                            .environment(\.horizontalSizeClass, .compact)
                            .frame(width: min(geo.size.width - 44, 520))
                            .background(Theme.page)
                            .overlay(alignment: .trailing) { Rectangle().fill(Theme.pageEdge).frame(width: 0.75).allowsHitTesting(false) }
                            .transition(.move(edge: .leading))
                        }
                    }
                    .transition(.opacity)
                }
            }
            .onChange(of: enabled) {
                if !enabled { open = false }
                else if model.showingMemory && !open { toggle() }
            }
            // Go/Claude can open Memory while the chapter panel is folded away. The drawing
            // stays mounted underneath; only its reading panel opens.
            .onChange(of: model.memoryOpenRequest, initial: true) {
                if enabled && model.showingMemory && !open { toggle() }
            }
    }

    private func toggle() {
        withAnimation(.easeOut(duration: 0.22)) { open.toggle() }
        // Laid out afresh: show the note's words again.
        if open { model.revealNoteWords() }
    }
}

/// The iPhone's reading pane over its drawing box, changing independently of DrawingSheet's stable
/// request/canvas identity.
private struct DrawingReaderPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if model.showingToday { AnyView(TodayView()) }
            else if model.showingMemory { AnyView(MemoryPage()) }
            else { AnyView(ReaderView()) }
        }
    }
}
#endif
