import SwiftUI

/// A tip: a line of words, a way to put it away, and maybe one thing to do.
struct TipCard: View {
    let text: String
    var action: (label: String, run: () -> Void)?
    var dismissLabel = "Got it"
    let dismiss: () -> Void
    /// The buttons beside the words from this width (inside the card's padding), else below.
    static let besideWidth: CGFloat = 440

    var body: some View {
        Arrangement {
            words
            buttons
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent.opacity(0.25)))
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "lightbulb").foregroundStyle(Theme.accent) }
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if let action {
                Button(action.label, action: action.run).buttonStyle(.borderedProminent).tint(Theme.accent)
            }
            Button(dismissLabel, action: dismiss).buttonStyle(.bordered)
        }
        .controlSize(.small)
        .fixedSize()
    }

    /// The words, and the buttons beside them where the card is offered `besideWidth` or more, else
    /// under them at the trailing edge. Chosen from the width the parent offers in the same layout
    /// pass: the card used to measure its own width into state and lay itself out from that, the
    /// pattern behind the iPad's resize hangs (docs/ipad-reliability.md;
    /// wol-1015-tipcard-measured-layout), which also drew a new card's first pass from a stale width.
    struct Arrangement: Layout {
        var beside: CGFloat = 12
        var under: CGFloat = 6

        /// No width offered (an ideal size) has room for both.
        static func besideRoom(_ width: CGFloat?) -> Bool { (width ?? .infinity) >= TipCard.besideWidth }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard subviews.count == 2 else { return .zero }
            let buttons = subviews[1].sizeThatFits(.unspecified)
            if Self.besideRoom(proposal.width) {
                let words = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width.map { max(0, $0 - buttons.width - beside) }, height: nil))
                return CGSize(width: proposal.width ?? words.width + beside + buttons.width, height: max(words.height, buttons.height))
            }
            let words = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            return CGSize(width: proposal.width ?? max(words.width, buttons.width), height: words.height + under + buttons.height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard subviews.count == 2 else { return }
            let buttons = subviews[1].sizeThatFits(.unspecified)
            // The same choice as the size was given for (an ideal size's bounds can be narrower).
            if Self.besideRoom(proposal.width) {
                let room = ProposedViewSize(width: max(0, bounds.width - buttons.width - beside), height: nil)
                subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: room)
                subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
            } else {
                let room = ProposedViewSize(width: bounds.width, height: nil)
                let words = subviews[0].sizeThatFits(room)
                subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading, proposal: room)
                subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.minY + words.height + under), anchor: .topTrailing, proposal: .unspecified)
            }
        }
    }
}
