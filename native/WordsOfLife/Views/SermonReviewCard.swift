import SwiftUI

/// "After Sunday's sermon" (lane w1-launch-sermon, S12; § 5.2's next-day prompt): from the day after a sermon for six
/// days, Today offers the After the sermon study on it (builtin:after-sermon), with Start and Not now. Shown only while
/// no After the sermon run exists on that sermon: once one does (from Start, or the end card's main point), Today's
/// Continue row carries it, and it names the sermon. No action list of its own: Today's actions card lists a sermon's.
///
/// Today belongs to lane frontdoor: its `TodayOfferSlot` leaves this hook, and the merger plugs `SermonReviewCard()`
/// in (CROSS-LANE). It draws nothing when there's nothing to offer.
struct SermonReviewCard: View {
    @Environment(AppModel.self) private var model
    @State private var offer: SermonReview.Offer?

    var body: some View {
        VStack(spacing: 0) {
            if let offer {
                VStack(alignment: .leading, spacing: 10) {
                    TodayCardHeader(offer.heading, kind: .sermon, detail: offer.title) { EmptyView() }
                    Text("Say its main point in one sentence, then go back to the passages it cited.")
                        .font(.callout).foregroundStyle(Theme.muted)
                        .lineLimit(2)
                    HStack(spacing: 10) {
                        Button("Start") { model.startSermonReview(offer.uid) }
                            .buttonStyle(.pill(.sermon, compact: true))
                            .accessibilityIdentifier("sermonReview.start")
                        Button("Not now") {
                            model.dismissSermonReview(offer.uid)
                            self.offer = nil
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("sermonReview.notNow")
                    }
                }
                .studyCard(.sermon)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sermonReview")
            } else {
                Color.clear.frame(width: 0, height: 0)  // something to hang the task on
            }
        }
        // One look at the six days' sermons, at its turn (MainSteps through frontTask), after any change.
        .frontTask(id: "sermon-review \(model.revision) \(model.today)") {
            offer = model.sermonReviewOffer()
        }
    }
}
