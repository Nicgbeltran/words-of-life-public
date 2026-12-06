import SwiftUI

struct PrayerMergeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let source: PrayerItem
    @State private var candidates: [PrayerItem] = []
    @State private var destination = ""
    @State private var review: PrayerReviewWorkflows.MergeReview?
    @State private var reason = ""
    @State private var approved = false
    @State private var problem: String?
    var body: some View {
        PrayerEditorFrame(title: "Review duplicate requests", dirty: false, problem: problem, saveTitle: "Merge reviewed identities",
                          canSave: review != nil && approved, save: merge, discard: {}) {
            Text("Suggestions are advisory. Choose which request remains the destination. Neither request’s words are combined automatically; original revisions, updates, answers and saved-hand IDs remain intact.")
            Text("Source: " + source.title + " · " + source.id).font(Theme.label).textSelection(.enabled)
            Picker("Keep as destination", selection: $destination) {
                Text("Choose explicitly").tag("")
                ForEach(candidates) { Text($0.title + " · " + $0.id).tag($0.id) }
            }
            ForEach(candidates.filter { PrayerReviewWorkflows.duplicateReason(source, $0) != nil }) { item in
                Button("Possible duplicate: " + item.title) { destination = item.id }
                Text(PrayerReviewWorkflows.duplicateReason(source, item) ?? "").font(.caption)
            }
            Button("Review both requests and exact manifest", action: loadReview).disabled(destination.isEmpty)
            if let review {
                request(review.source, label: "Source")
                request(review.destination, label: "Destination")
                Text("Source state: " + review.sourceState + " · Destination state: " + review.destinationState).font(.caption)
                Text("Source answer: " + review.sourceAnswer).textSelection(.enabled)
                Text("Destination answer: " + review.destinationAnswer).textSelection(.enabled)
                DisclosureGroup("Exact source manifest (retained IDs)") { manifest(review.manifest) }
                DisclosureGroup("Destination history at review") { manifest(review.destinationManifest) }
                TextField("Reason (optional)", text: $reason)
                Toggle("I reviewed both identities and every retained source ID", isOn: $approved)
            }
            Text("Existing historical references retain their old IDs and use a redirect when displayed together. A merge does not create a prayed record or share either request.").font(.caption)
            Button("Reload candidates", action: load)
        }.onAppear(perform: load).onChange(of: destination) { review = nil; approved = false }
    }
    private func request(_ value: Prayers.Request, label: String) -> some View {
        let subject = ["Subject: " + value.subjectKind, value.personName, value.personUID ?? "Name only"].joined(separator: " · ")
        let requester = ["Requested by: " + value.requestedByName, value.requestedByUID ?? "No ID"].joined(separator: " · ")
        let topic = ["Topic: " + value.topicName, value.category, value.priority].joined(separator: " · ")
        let rotation = ["Rotation: " + String(value.dailyEnabled), value.prayOnKind, value.prayOnValue].joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 6) {
            Text(label + ": " + value.title).font(Theme.label)
            Text(subject).font(.caption)
            Text(requester).font(.caption)
            Text(topic).font(.caption)
            Text(rotation).font(.caption)
            Text(value.body).textSelection(.enabled)
        }
    }
    private func manifest(_ values: [String: [String]]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(values.keys.sorted(), id: \.self) { key in
                Text(key + ": " + (values[key]?.joined(separator: ", ") ?? "")).font(.caption).textSelection(.enabled)
            }
        }
    }
    private func load() { do { _ = try PrayerUI.load(model.actions); candidates = model.actions.prayers().filter { $0.id != source.id }; problem = nil; review = nil; approved = false } catch { problem = error.localizedDescription } }
    private func loadReview() { do { review = try PrayerReviewWorkflows.reviewMerge(model.actions, source: source.id, destination: destination); approved = false; problem = nil } catch { review = nil; problem = error.localizedDescription } }
    private func merge() { guard let review, approved else { return }; do { try PrayerReviewWorkflows.merge(model.actions, reviewed: review, reason: reason); model.changed(); dismiss() } catch { problem = error.localizedDescription; approved = false } }
}
