import SwiftUI

/// The frozen title stays visible alongside the overlay; provenance is never replaced.
struct PrayerHistoricalAliasRow: View {
    @Environment(AppModel.self) private var model
    let hand: PrayerUI.HandSnapshot
    let index: Int
    var present: (PrayerSheetTarget) -> Void
    @State private var linked: PrayerItem?
    @State private var status = "Unresolved label"
    @State private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Original label: " + (hand.entries.indices.contains(index) ? hand.entries[index].title : "Unavailable")).font(.caption).textSelection(.enabled)
            if let linked { Button("Linked request: " + linked.title) { present(.detail(linked)) } }
            Text(status).font(.caption).foregroundStyle(Theme.muted)
            Button("Review link / promote label…") { present(.alias(hand, index)) }
            if let problem { Text(problem).font(.caption); Button("Retry label", action: load) }
        }.task(id: model.revision) { load() }
    }
    private func load() {
        do {
            linked = nil
            let heads = try model.actions.prayerVersionHeads(PrayerHandAlias.self, targetUID: hand.id + "/" + String(index))
            if heads.count > 1 { status = "Competing links need explicit review" }
            else if let row = heads.first {
                let alias = try PrayerSchema.decode(PrayerSchema.Alias.self, row.payloadJSON)
                guard hand.entries.indices.contains(index), alias.originalTitle == hand.entries[index].title else { throw StudyActions.Problem.message("The link does not match this exact saved label.") }
                if alias.removed { status = "Link removed; original label retained" }
                else {
                    let uid = try model.actions.canonicalPrayerUID(alias.prayerUID)
                    try model.actions.checkPrayerReads()
                    linked = model.actions.prayer(uid, includeRemoved: true)
                    status = "Reviewed link · original ID " + alias.prayerUID + (linked?.isRemoved == true ? " · in Trash" : "")
                    let data = try PrayerUI.load(model.actions)
                    status += data.hasPrayerEvidence(alias.prayerUID, on: hand.day) ? " · Separate prayer record on this day" : " · Linking recorded no prayer"
                }
            } else { status = "Unresolved label" }
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}
