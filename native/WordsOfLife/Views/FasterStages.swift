import SwiftUI

/// The dropdowns beside the FASTER stages on a journal day's page (lane journal, `FasterScale`): a small
/// button after each printed stage, with how many behaviours it has, that opens them in a list over the
/// page. `origin` and `scale` place the page's units in this layer's points, as `QuestionLayer`'s do: on the
/// Mac it sits inside the page (origin zero), on the iPad over the canvas (`FasterStageOverlay`).
///
/// Nothing here is on the page: the buttons and the list are never saved, exported or searched, the lasso
/// can't take them, and opening a list moves nothing (decision 233: no space he didn't add).
///
/// `takesTouches`: whether a button takes its own taps. On the iPad with Apple Pencil it doesn't: a stroke
/// begun where a button stands is writing beside the stage, and the canvas opens the list from a finger's
/// tap there (`CanvasTools.pageTapped`, `FasterScale.hit`). Where fingers write (the iPhone, Draw with
/// Finger) and on the Mac the button is the only thing to tap, and takes it.
struct FasterStageLayer: View {
    let controller: DrawingController
    let placed: [FasterScale.Placed]
    let origin: CGPoint
    let scale: CGFloat
    var takesTouches = true

    #if os(iOS)
    private static let room = FasterScale.fingerRoom
    #else
    private static let room = 0.0
    #endif

    var body: some View {
        // One list open at a time (`DrawingController.fasterOpen`).
        let open = controller.fasterOpen
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(placed) { stage in
                let frame = FasterScale.button(stage, perUnit: scale)
                FasterStageButton(stage: stage, room: Self.room,
                                  isOpen: Binding(get: { open == stage.id },
                                                  set: { on in
                                                      if on { controller.fasterOpen = stage.id } else if controller.fasterOpen == stage.id { controller.fasterOpen = nil }
                                                  }))
                    .offset(x: origin.x + frame.minX * scale - Self.room, y: origin.y + frame.minY * scale - Self.room)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(takesTouches)
    }
}

/// One stage's dropdown and its list.
struct FasterStageButton: View {
    let stage: FasterScale.Placed
    let room: CGFloat
    @Binding var isOpen: Bool

    var body: some View {
        let count = stage.behaviours.count
        Button { isOpen.toggle() } label: {
            HStack(spacing: 3) {
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8)
            .frame(height: FasterScale.buttonSize.height)
            .background(Capsule().fill(isOpen ? Theme.accentWash : Theme.card))
            .overlay(Capsule().strokeBorder(isOpen ? Theme.accent : Theme.rule, lineWidth: 1))
            .padding(room)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Show the behaviours of \(stage.name)")
        .accessibilityLabel("\(stage.name), \(count) \(count == 1 ? "behaviour" : "behaviours")")
        .accessibilityHint("Shows them to read")
        .accessibilityValue(isOpen ? "open" : "closed")
        .accessibilityIdentifier("faster.stage.\(stage.id)")
        .popover(isPresented: $isOpen) {
            FasterBehaviours(stage: stage)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// A stage's behaviours, to read: two columns in his template's order, in the page's own type; one column
/// where two don't fit (the iPhone).
struct FasterBehaviours: View {
    let stage: FasterScale.Placed

    var body: some View {
        let half = (stage.behaviours.count + 1) / 2
        VStack(alignment: .leading, spacing: 12) {
            Text(stage.name)
                .font(.custom("Palatino-Bold", size: 17))
                .foregroundStyle(Theme.ink)
            // The longest stage has 28: a list taller than the screen scrolls, never cuts its last lines off.
            ScrollView {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        column(Array(stage.behaviours.prefix(half)))
                        column(Array(stage.behaviours.dropFirst(half)))
                    }
                    column(stage.behaviours)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("faster.card.\(stage.id)")
    }

    private func column(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, behaviour in
                Text(behaviour)
                    .font(.custom("Palatino-Roman", size: 16))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 250, alignment: .leading)
    }
}

/// The iPad's and iPhone's dropdowns over the canvas, cut off at the canvas's edges as the ink is. The box
/// puts it only over a journal day's page (`DrawingRequest.journal`). Which stages are on the page is worked
/// out here, again only when the page changes; where the page is (it moves with every scroll and zoom) is
/// read only by `FasterStagesOverCanvas`, and only while there is a stage to place: so nothing redraws for
/// it on a later page of the day, on the public edition or without the behaviours' file.
struct FasterStageOverlay: View {
    let controller: DrawingController
    /// Whether a finger writes on the page now: then the buttons take their own taps (`FasterStageLayer`).
    let fingersWrite: Bool

    var body: some View {
        if JournalDays.printsFaster, !FasterScale.stages.isEmpty {
            // A stage the lasso moved, or he typed over, is found again after the change.
            let _ = controller.changes
            let placed = FasterScale.placed(controller.surface?.texts() ?? [], stages: FasterScale.stages)
            if !placed.isEmpty {
                FasterStagesOverCanvas(controller: controller, placed: placed, takesTouches: fingersWrite)
                    .clipped()
            }
        }
    }
}

/// The placed stages following the page as it scrolls and zooms.
private struct FasterStagesOverCanvas: View {
    let controller: DrawingController
    let placed: [FasterScale.Placed]
    let takesTouches: Bool

    var body: some View {
        FasterStageLayer(controller: controller, placed: placed, origin: controller.pageOrigin, scale: controller.pageScale,
                         takesTouches: takesTouches)
    }
}

/// The Mac's dropdowns, inside its page (they scroll and zoom with it): on a journal day's page only.
struct FasterStagesInPage: View {
    let controller: DrawingController
    let scale: CGFloat

    var body: some View {
        if JournalDays.printsFaster, !FasterScale.stages.isEmpty {
            // `journalPage` is set as the box opens, after the canvas's first drawing, and is observed. The
            // stages are found again after a change (one the lasso moved, or he typed over).
            if controller.journalPage {
                let _ = controller.changes
                FasterStageLayer(controller: controller, placed: FasterScale.placed(controller.surface?.texts() ?? [], stages: FasterScale.stages),
                                 origin: .zero, scale: scale)
            }
        }
    }
}
