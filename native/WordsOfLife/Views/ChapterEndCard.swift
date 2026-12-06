import SwiftUI

/// The card at a chapter's end (lane reader-nav, W1-75, decision 3a): "Next: Romans 9 ›", and on
/// one of today's plan readings Mark Read and the next reading. It shows over the foot of the page
/// once the chapter's end is in view; the text scrolls far enough that its last verse sits above it
/// (ChapterText's `endRoom`). Its Mark Read only marks (`markReadToday`), never takes back.
///
/// On the iPhone, at the end of today's reading (one of today's plan readings, or the chapter
/// Today's reading opened), it offers Mark Read · + Note · Respond in prayer… instead
/// (lane w1-frontdoor, § 5.1: the daily habit), the app's existing actions under their own names.
struct ChapterEndCard: View {
    @Environment(AppModel.self) private var model
    let card: ReaderNavigation.EndCard
    /// Respond in prayer…'s sheet, presented by the reader (ReaderView): the card leaves the view
    /// tree as the page scrolls, and a sheet on it would go with it, the prayer half written.
    @Binding var praying: StudyMethodControls.ResponseTarget?

    /// The room the text keeps under its last line for the card. More on the iPhone, where today's
    /// reading's end card takes two rows (seen 2026-11-28: at 76 the last verse sat under it).
    static var room: CGFloat { Device.isPhone ? 128 : 76 }

    var body: some View {
        let pills = FrontDoor.phonePills(onPhone: Device.isPhone, card: card, here: model.location,
                                         opened: model.frontDoor.todaysReading, readToday: card.plan?.read ?? model.isReadToday)
        // A capsule for one row; the phone's two rows get rounded corners (a capsule as tall as two
        // rows cut its corners through the lower pills). The radius clamps to a capsule's.
        let shape = RoundedRectangle(cornerRadius: pills == nil ? 100 : 20, style: .continuous)
        Group {
            if let pills { phone(pills) } else { plain }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(shape.fill(Theme.page))
        .overlay(shape.strokeBorder(Theme.rule, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .padding(.bottom, 12)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader.endCard")
    }

    /// Today's reading's end on the iPhone: three pills, two rows where one doesn't fit.
    private func phone(_ pills: [FrontDoor.PhonePill]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { phonePills(pills) }
            VStack(spacing: 6) {
                phonePills(Array(pills.prefix(1)))
                HStack(spacing: 8) { phonePills(Array(pills.dropFirst()), compact: true) }
            }
        }
    }

    /// `compact` for the second row: two full names side by side on a phone's width.
    @ViewBuilder private func phonePills(_ pills: [FrontDoor.PhonePill], compact: Bool = false) -> some View {
        let anchor = model.chapter.flatMap { StudyActions.chapterAnchor(in: $0) }
        ForEach(Array(pills.enumerated()), id: \.offset) { _, pill in
            switch pill {
            case .markRead:
                Button { model.markReadToday() } label: { Label("Mark Read", systemImage: "checkmark.circle") }
                    .buttonStyle(PillButtonStyle(look: .prominent))
                    .accessibilityIdentifier("reader.endCard.markRead")
            case .next(let label, let place):
                Button { model.frontDoor.todaysReading = place; model.show(PassageRef(book: place.book, chapter: place.chapter)) } label: { nextFace(label) }
                    .buttonStyle(PillButtonStyle(look: .prominent))
                    .accessibilityIdentifier("reader.endCard.next")
            case .note(let name):
                Button { model.noteOnChapter() } label: { Label(name, systemImage: "square.and.pencil") }
                    .buttonStyle(PillButtonStyle(look: .quiet, compact: compact))
                    .disabled(anchor == nil || model.drawing != nil)
                    .accessibilityIdentifier("reader.endCard.note")
            case .pray:
                Button { if let anchor { praying = .init(purpose: .prayer, anchor: anchor) } } label: {
                    Label("Respond in prayer…", systemImage: "hands.sparkles")
                }
                .buttonStyle(PillButtonStyle(look: .quiet, compact: compact))
                .disabled(anchor == nil || model.drawing != nil)
                .accessibilityIdentifier("reader.endCard.pray")
            }
        }
    }

    private var plain: some View {
        HStack(spacing: 10) {
            if let plan = card.plan {
                if plan.read {
                    // Read today: said, not a toggle (the card only marks; ⋯ › Read Today takes it back).
                    Label("Read Today", systemImage: "checkmark.circle.fill")
                        .font(Theme.label).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("reader.endCard.read")
                } else {
                    Button { model.markReadToday() } label: { Label("Mark Read", systemImage: "checkmark.circle") }
                        .buttonStyle(PillButtonStyle(look: .prominent))
                        .accessibilityIdentifier("reader.endCard.markRead")
                }
                if let reading = plan.nextReading {
                    Button { model.show(PassageRef(book: reading.book, chapter: reading.chapter)) } label: {
                        nextFace(ReaderNavigation.readingLabel(plan))
                    }
                    .buttonStyle(PillButtonStyle(look: .quiet))
                    .accessibilityIdentifier("reader.endCard.nextReading")
                }
            }
            if let next = card.next, card.plan?.nextReading == nil {
                Button { model.go(1) } label: { nextFace(ReaderNavigation.nextLabel(next)) }
                    .buttonStyle(PillButtonStyle(look: card.plan == nil ? .prominent : .quiet))
                    .accessibilityIdentifier("reader.endCard.next")
            }
        }
    }

    private func nextFace(_ words: String) -> some View {
        HStack(spacing: 4) {
            Text(words)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
    }
}
