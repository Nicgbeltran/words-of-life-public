import SwiftUI

// The drawing box's questions, prayers and actions (Model/Questions.swift; the newcomer
// walkthrough's idea 22, docs/redesign.md "Questions and prayers, on any note", decision 81): the
// Question, Prayer and Action buttons, the loops and badges on the page, and the next touch that
// marks where (a tap, or a free-form loop drawn round the writing, as the lasso draws one). Built
// to be reused: a sermon capture toolbar (idea 10) puts `QuestionButton` in its row as it is, and
// the canvas shows the marks whatever toolbar is above it. The marks are clipped to the canvas, so
// a page scrolled up never draws one over the box's header.

extension QuestionPurpose {
    /// Its colour, mark and name in the content grammar (Theme.swift).
    var kind: ContentKind {
        switch self {
        case .question: .question
        case .prayer: .prayer
        case .action: .action
        }
    }

    /// The box's button's symbol, filled while it waits for its mark.
    func buttonSymbol(on: Bool) -> String {
        switch self {
        case .question: on ? "questionmark.bubble.fill" : "questionmark.bubble"
        case .prayer: on ? "heart.fill" : "heart"
        case .action: on ? "figure.walk.circle.fill" : "figure.walk"
        }
    }

    /// A badge's symbol on the page.
    var badgeSymbol: String {
        switch self {
        case .question: "questionmark.circle.fill"
        case .prayer: "heart.circle.fill"
        case .action: "figure.walk.circle.fill"
        }
    }

    /// The accessibility identifier of its button ("questionButton") or badge ("questionBadge").
    func identifier(_ what: String) -> String { rawValue + what }
}

/// Question (or Prayer, or Action): one tap, then a mark on the page (a tap at the spot, or a loop
/// drawn round the writing, whose words are read). With the lasso holding writing, the tap alone
/// marks what it holds and reads its words. The pen in hand stays in hand, so writing goes on
/// straight after. Tapped again before the mark, it stops; another one switches to it.
struct QuestionButton: View {
    let controller: DrawingController
    /// The page's size in the format's units, to keep a flag on it.
    let page: CGSize
    /// Named ("Question", "Prayer", "Action") where the row has room; the icon alone otherwise.
    var label = true
    var purpose: QuestionPurpose = .question

    var body: some View {
        let on = controller.placingQuestion && controller.placingPurpose == purpose
        Button { controller.ask(purpose, page: page) } label: {
            Group {
                if label {
                    Label(purpose.name, systemImage: purpose.buttonSymbol(on: on))
                        .labelStyle(.titleAndIcon).padding(.horizontal, 8)
                } else {
                    Image(systemName: purpose.buttonSymbol(on: on)).frame(width: 34)
                }
            }
            .frame(height: 30)
            .foregroundStyle(on ? purpose.kind.color : Color.primary)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? purpose.kind.wash : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("\(purpose.name): tap the page where it is, or draw a loop round the writing. With the lasso holding writing, it marks that, and its words are read.")
        .accessibilityLabel(purpose.name)
        .accessibilityHint("Then tap the page where the \(purpose.noun) is, or draw a loop round it")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(purpose.identifier("Button"))
    }
}

/// What to do now that Question, Prayer or Action is on: a line at the top of the page, with
/// Cancel. Only the button takes a touch.
struct QuestionPlacingBanner: View {
    let controller: DrawingController

    var body: some View {
        if controller.placingQuestion {
            let purpose = controller.placingPurpose
            HStack(spacing: 10) {
                Image(systemName: purpose.buttonSymbol(on: true)).foregroundStyle(purpose.kind.color)
                Text("Tap where your \(purpose.noun) is, or draw a loop round it").font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                Button("Cancel") { controller.placingQuestion = false }
                    .buttonStyle(.bordered).controlSize(.small)
                    .accessibilityIdentifier("cancelQuestion")
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 8)
            .accessibilityElement(children: .contain)
        }
    }
}

/// The marks of the page's questions, prayers and actions (a loop, a box, or a tapped spot's badge
/// alone) and, while Question, Prayer or Action is on, the layer that takes the mark. `origin` and
/// `scale` place the page's units in this layer's points: on the Mac it sits inside the page
/// (origin zero), on the iPad over the canvas (`QuestionOverlay` follows its scroll). Marks the
/// lasso is moving with its writing follow the move as it goes (DrawingController.marksMove).
struct QuestionLayer: View {
    let controller: DrawingController
    let origin: CGPoint
    let scale: CGFloat
    let page: CGSize
    /// The loop being drawn, in this layer's points.
    @State private var path: [CGPoint] = []
    @State private var correcting: QuestionMark?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(Array(controller.questions.enumerated()), id: \.element.id) { i, mark in
                let q = controller.movingMarks.contains(mark.id) ? mark.applying(controller.marksMove, page: page) : mark
                // Numbered among its own kind: Question 2, Prayer 1.
                let number = controller.questions[..<i].filter { $0.purpose == q.purpose }.count + 1
                if !q.isSpot {
                    outline(q)
                        .stroke(q.purpose.kind.color.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [6, 4]))
                        .allowsHitTesting(false)
                }
                let b = viewPoint(q.badgePoint)
                QuestionBadge(number: number, label: q.label, purpose: q.purpose,
                              change: { controller.changeKind([q.id], to: $0) },
                              correct: { correcting = q },
                              reread: MarkLabel.canRead(label: q.label, origin: q.labelOrigin) ? { controller.readWords(in: q, page: page) } : nil) { controller.removeQuestion(q.id) }
                    .position(x: b.x, y: b.y)
            }
            if controller.placingQuestion { catcher }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $correcting) { selected in
            CanvasMarkWordsSheet(controller: controller, id: selected.id, page: page)
        }
    }

    /// A mark's shape in this layer: its loop, or its box with round corners.
    private func outline(_ q: QuestionMark) -> Path {
        let loop = q.loop
        if loop.isEmpty {
            let r = q.rect
            return Path(roundedRect: CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale),
                        cornerRadius: 6)
        }
        return Path { p in
            p.addLines(loop.map(viewPoint))
            p.closeSubpath()
        }
    }

    private func viewPoint(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }

    private func pagePoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - origin.x) / max(scale, 0.001), y: (p.y - origin.y) / max(scale, 0.001))
    }

    /// Takes the next touch (Pencil, finger or mouse): a tap marks a spot, a loop drawn round the
    /// writing marks it (its handwriting's words are then read for the lists), and a stroke across
    /// that encloses nothing marks its box (Questions.mark(path:)).
    private var catcher: some View {
        let tint = controller.placingPurpose.kind.color
        return ZStack(alignment: .topLeading) {
            tint.opacity(0.04)
            if path.count > 1 {
                Path { p in
                    p.addLines(path)
                    p.closeSubpath()
                }
                .fill(tint.opacity(0.06))
                Path { p in p.addLines(path) }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [6, 4]))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                if path.isEmpty { path = [value.startLocation] }
                if let last = path.last, hypot(value.location.x - last.x, value.location.y - last.y) >= 2 { path.append(value.location) }
            }
            .onEnded { value in
                let drawn = (path.isEmpty ? [value.startLocation] : path) + [value.location]
                path = []
                let mark = Questions.mark(path: drawn.map(pagePoint), page: page, purpose: controller.placingPurpose)
                controller.addQuestion(mark)
                if !mark.isSpot { controller.readWords(in: mark, page: page) }
            })
        .accessibilityLabel("The page: tap where the \(controller.placingPurpose.noun) is, or draw a loop round it")
        .accessibilityIdentifier("questionCatcher")
    }
}

/// A question's, prayer's or action's badge on the page: its number, and a menu with its words (if
/// any), Change to … (the other two kinds: the same mark, its words and place kept) and Remove.
struct QuestionBadge: View {
    let number: Int
    let label: String
    var purpose: QuestionPurpose = .question
    /// Change to Prayer (or Question, or Action); nil leaves them out.
    var change: ((QuestionPurpose) -> Void)? = nil
    var correct: (() -> Void)? = nil
    var reread: (() -> Void)? = nil
    let remove: () -> Void

    private var name: String { label.isEmpty ? "\(purpose.name) \(number)" : "\(purpose.name) \(number): \(label)" }

    var body: some View {
        Menu {
            Text(name)
            if let correct { Button("Correct words", action: correct).accessibilityIdentifier("mark.words.correct") }
            if let reread { Button("Read again", action: reread).accessibilityIdentifier("mark.words.reread") }
            if let change {
                MarkKindItems(purpose: purpose, change: change)
                Divider()
            }
            Button(role: .destructive, action: remove) { Label("Remove \(purpose.name)", systemImage: "xmark") }
        } label: {
            Image(systemName: purpose.badgeSymbol)
                .font(.system(size: 22, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(Theme.onAccent, purpose.kind.color)
                .frame(width: 30, height: 30)
                #if os(iOS)
                // A finger's room round it (44 points): over the iPad's canvas a tap on the 30-point
                // badge alone went to the canvas, so its menu never opened (2026-10-12, simulator).
                .padding(7)
                .contentShape(Rectangle())
                #else
                .contentShape(Circle())
                #endif
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(name)
        .accessibilityIdentifier(purpose.identifier("Badge"))
    }
}

/// Change to Question, Change to Prayer, Change to Action: the two kinds a mark isn't, for a menu
/// (its badge's, the Object Menu's More, a list row's). The mark stays the same one: its words, its
/// answer and its place go with it.
struct MarkKindItems: View {
    let purpose: QuestionPurpose
    let change: (QuestionPurpose) -> Void

    var body: some View {
        ForEach(purpose.others, id: \.self) { other in
            Button { change(other) } label: { Label(other.changeTitle, systemImage: other.kind.symbol) }
                .accessibilityIdentifier("changeTo" + other.name)
        }
    }
}

/// The iPad's marks over its canvas, following the page as it scrolls and zooms, and cut off at the
/// canvas's edges as the ink is (a mark scrolled above the page's top went on over the box's header,
/// tabs and passage). Reads where the page is only while there are questions, prayers or actions
/// (or one is being placed), so nothing redraws for them otherwise.
struct QuestionOverlay: View {
    let controller: DrawingController
    let page: CGSize

    var body: some View {
        if !controller.questions.isEmpty || controller.placingQuestion {
            QuestionLayer(controller: controller, origin: controller.pageOrigin, scale: controller.pageScale, page: page)
                .clipped()
        }
    }
}
