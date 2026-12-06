import SwiftUI

/// Finding your way on a long handwritten page (the newcomer walkthrough's idea 16): a button at
/// the page's top right opens the whole page in small down its right side, the part in view
/// outlined and the page's questions marked; a tap or a drag there goes to that part, Top to the
/// page's top, Latest to the last thing written. Open or folded is this device's (not a debug
/// copy's). The picture is made again only while it's open, a moment after writing stops, and off
/// the main thread, so it never slows the ink.
struct PageOverview: View {
    @Environment(AppModel.self) private var model
    let controller: DrawingController
    let page: CGSize
    let paper: String
    var dark = false
    @State private var open = Self.startsOpen
    @State private var picture: DrawingData?
    /// The page's marks that are answered (or done) in the study.
    @State private var answered: Set<String> = []
    static let openKey = "drawingPageOverview"

    static var startsOpen: Bool {
        #if DEBUG
        // A debug run's `WOL_DRAWING_OPEN=…,overview`: open for this run only.
        if ProcessInfo.processInfo.environment["WOL_DRAWING_OPEN"]?.split(separator: ",").contains("overview") == true { return true }
        #endif
        return UserDefaults.standard.bool(forKey: openKey)
    }
    static let width: CGFloat = 92

    var body: some View {
        let visible = controller.visible
        // Offered once the page runs past what the view shows.
        let long = visible.height > 1 && page.height > visible.height + 120
        Group {
            if controller.zoomWindow {
                // The Zoom Window's strip runs along the foot of the page: nothing over it.
                EmptyView()
            } else if open {
                panel(visible: visible)
                    .task(id: "\(controller.changes) \(Int(page.width)) \(Int(page.height))") {
                        // A moment after writing stops (not while it goes on).
                        if picture != nil { try? await Task.sleep(for: .seconds(1.2)) }
                        if Task.isCancelled { return }
                        await snapshot()
                    }
            } else if long {
                toggle
            }
        }
        .padding(8)
    }

    private var toggle: some View {
        Button { setOpen(true) } label: {
            Image(systemName: "sidebar.squares.right")
                .font(.system(size: 16, weight: .medium))
                .frame(width: 34, height: 34)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Page overview: the whole page in small, to go to any part of it")
        .accessibilityLabel("Page overview")
        .accessibilityIdentifier("pageOverviewButton")
    }

    private func panel(visible: CGRect) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 2) {
                Button { go(to: CGPoint(x: 0, y: 0), center: false) } label: { Image(systemName: "arrow.up.to.line").frame(width: 26, height: 26) }
                    .help("Back to the top of the page")
                    .accessibilityLabel("Back to top")
                    .accessibilityIdentifier("pageOverviewTop")
                Button { latest() } label: { Image(systemName: "pencil.and.scribble").frame(width: 26, height: 26) }
                    .help("Return to the latest writing")
                    .accessibilityLabel("Return to latest writing")
                    .accessibilityIdentifier("pageOverviewLatest")
                    .disabled(controller.surface?.latestInk() == nil)
                Button { setOpen(false) } label: { Image(systemName: "xmark").frame(width: 26, height: 26) }
                    .help("Fold the page overview away")
                    .accessibilityLabel("Close the page overview")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 13, weight: .semibold))
            GeometryReader { geo in
                let scale = min(geo.size.width / max(page.width, 1), geo.size.height / max(page.height, 1))
                let size = CGSize(width: page.width * scale, height: page.height * scale)
                ZStack(alignment: .topLeading) {
                    OverviewPicture(data: picture ?? DrawingData(width: Int(page.width), height: Int(page.height), paper: paper, strokes: []),
                                    dark: dark)
                        .equatable()
                        .frame(width: size.width, height: size.height)
                    // Each mark as its kind's badge (a question's ?, a prayer's heart, an action's
                    // walker), so the kinds tell apart by shape as well as colour; answered ones
                    // greyed with a tick.
                    ForEach(controller.questions) { q in
                        OverviewMark(purpose: q.purpose, answered: answered.contains(q.id))
                            .position(x: q.rect.midX * scale, y: q.rect.midY * scale)
                    }
                    Rectangle()
                        .stroke(Theme.accent, lineWidth: 1.5)
                        .background(Theme.accent.opacity(0.10))
                        .frame(width: max(6, min(visible.width, page.width) * scale), height: max(6, min(visible.height, page.height) * scale))
                        .offset(x: max(0, visible.minX) * scale, y: max(0, visible.minY) * scale)
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary.opacity(0.4)))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    go(to: CGPoint(x: value.location.x / max(scale, 0.0001), y: value.location.y / max(scale, 0.0001)), center: true)
                })
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityElement()
                .accessibilityLabel("The whole page; the part in view is outlined" + marksSaid)
                .accessibilityHint("Tap a part of the page to go there")
                .accessibilityIdentifier("pageOverview")
            }
        }
        .padding(6)
        .frame(width: Self.width)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
        // Which of the page's marks are answered (an action: done): the study's flags, read after
        // each change to the study, not in the body (it would redraw at every change to any flag).
        .task(id: "\(model.revision) \(controller.questions.map(\.id).joined(separator: ","))") {
            let answeredNow = Set(controller.questions.compactMap { q in Prayers.isAnswered(model.actions.questionFlag(q.id)) ? q.id : nil })
            if answeredNow != answered { answered = answeredNow }
        }
    }

    /// "; 2 questions (1 answered), 1 prayer" for VoiceOver.
    private var marksSaid: String {
        let parts = QuestionPurpose.allCases.compactMap { kind -> String? in
            let mine = controller.questions.filter { $0.purpose == kind }
            guard !mine.isEmpty else { return nil }
            let done = mine.filter { answered.contains($0.id) }.count
            let name = mine.count == 1 ? kind.noun : kind.plural.lowercased()
            return "\(mine.count) \(name)" + (done > 0 ? " (\(done) \(kind.answeredWord.lowercased()))" : "")
        }
        return parts.isEmpty ? "" : "; " + parts.joined(separator: ", ")
    }

    private func setOpen(_ now: Bool) {
        open = now
        if AppModel.keepsViewSettings { UserDefaults.standard.set(now, forKey: Self.openKey) }
    }

    /// Scrolls the page: this point at the view's top left, or (`center`) in the middle of it.
    private func go(to p: CGPoint, center: Bool) {
        let v = controller.visible
        let corner = center ? CGPoint(x: p.x - v.width / 2, y: p.y - v.height / 2) : p
        controller.surface?.scroll(toPage: CGPoint(x: max(0, corner.x), y: max(0, corner.y)))
    }

    /// The last thing written, a third of the way down the view.
    private func latest() {
        guard let r = controller.surface?.latestInk() else { return }
        go(to: DrawingController.corner(showingLatest: r, view: controller.visible.size), center: false)
    }

    /// The page as it is now, its strokes converted off the main thread.
    private func snapshot() async {
        guard let surface = controller.surface else { return }
        let make = surface.strokeSnapshot(), texts = surface.texts(), shapes = surface.shapes(), tapes = surface.tapes()
        let (w, h, kind) = (Int(page.width), Int(page.height), paper)
        let made = await Task.detached(priority: .utility) {
            DrawingData(width: w, height: h, paper: kind, strokes: make(), texts: texts, shapes: shapes, tapes: tapes)
        }.value
        if !Task.isCancelled { picture = made }
    }
}

/// A question, prayer or action on the page overview: its kind's badge (QuestionPurpose.badgeSymbol,
/// in ContentKind's colour, as the badge on the page), so a kind reads by its shape too. Answered
/// (an action: done): quiet grey, with a tick in its kind's colour.
struct OverviewMark: View {
    let purpose: QuestionPurpose
    var answered = false
    static let size: CGFloat = 12

    var body: some View {
        Image(systemName: purpose.badgeSymbol)
            .font(.system(size: Self.size, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(answered ? Theme.muted : Theme.onAccent, answered ? Theme.rule : purpose.kind.color)
            .background(Circle().fill(Theme.onAccent).padding(1))
            .overlay(alignment: .bottomTrailing) {
                if answered {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: Self.size * 0.62, weight: .bold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Theme.onAccent, purpose.kind.color)
                        .background(Circle().fill(Theme.onAccent))
                        .offset(x: 3, y: 3)
                }
            }
            .shadow(color: .black.opacity(0.18), radius: 0.8, y: 0.5)
            .accessibilityHidden(true)
    }
}

/// The page drawn small, redrawn only when what's on it changes.
struct OverviewPicture: View, Equatable {
    let data: DrawingData
    let dark: Bool

    var body: some View {
        Canvas { context, size in
            DrawingPicture.paint(data, in: &context, size: size, dark: dark)
        }
    }
}
