import SwiftUI

/// Used on note, request and daily-hand rows. No source data is fetched from a view's body.
struct PrayerSourceContext: View {
    @Environment(AppModel.self) private var model
    let item: PrayerItem
    var showsThumbnail = true
    @State private var source: PrayerSourceSnapshot?
    @State private var problem: String?
    @State private var retry = 0
    @State private var revising = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.kind == .ink, let flag = item.flag { MarkWordsControl(flag: flag, showsWords: true) }
            if let source {
                if let explanation = source.state.explanation {
                    Text(explanation).font(.caption).foregroundStyle(Theme.muted)
                }
                if let note = source.note {
                    if note.deletedAt != nil {
                        Button("Restore source note from Trash") { _ = model.save { try model.actions.trash(note, restore: true) } }
                    } else {
                        Button(item.kind == .ink ? "Open marked writing" : "Open source note") {
                            if let question = item.questionItem { model.openQuestion(question) } else { model.reveal(note) }
                        }.accessibilityIdentifier("prayerOpenSource")
                    }
                }
                if showsThumbnail, item.kind == .ink, let uid = item.drawingUID, let region = item.region {
                    QuestionThumbnail(drawingUID: uid, region: region, outline: item.outline, width: 160, purpose: .prayer).id(retry)
                }
                if source.offersRevision, item.details != nil {
                    DisclosureGroup("Compare saved and current words") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Saved source: " + item.text)
                            Text("Saved request: " + (item.details?.body ?? item.title))
                            if let explanation = source.comparisonExplanation { Text(explanation) }
                            ForEach(Array(source.currentLines.enumerated()), id: \.offset) { _, line in Text("Current source: " + line) }
                            Button("Revise saved request…") { revising = true }
                        }.font(.caption).textSelection(.enabled)
                    }
                }
                if source.state == .arriving || source.state == .drawingArriving {
                    Button("Check source again") { retry += 1 }.font(.caption)
                }
            }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(Theme.muted)
                Button("Retry source") { retry += 1 }
            }
        }
        .buttonStyle(.borderless)
        .frontTask(id: "\(item.id)/\(model.revision)/\(retry)") {
            do { source = try model.actions.prayerSource(item); problem = nil }
            catch { source = nil; problem = "The source couldn't be read. " + error.localizedDescription }
        }
        .sheet(isPresented: $revising) { PrayerRequestEditor(item: item) }
    }
}

struct PrayersFromNotesSection: View {
    @Environment(AppModel.self) private var model
    var route: PrayerRoute?
    var presentedItems: [PrayerItem]? = nil
    @State private var items: [PrayerItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZoneHeading("Prayers from your notes", kind: .prayer)
            Text("These prayers aren't in daily rotation. Open their source, associate a person, or enroll them deliberately.")
                .font(.caption).foregroundStyle(Theme.muted)
            if (presentedItems ?? items).isEmpty { Text("No open note prayers outside rotation.").font(.caption).foregroundStyle(Theme.muted) }
            ForEach(presentedItems ?? items) { item in
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.title).font(.callout.weight(.semibold))
                    if item.kind == .ink, let flag = item.flag { MarkWordsControl(flag: flag) }
                    PrayerJoinControls(item: item)
                }.studyCard(.prayer, padding: 10)
            }
        }
        .task(id: ReloadIdentity(revision: model.revision, route: route?.reloadIdentity)) {
            guard presentedItems == nil else { return }
            items = StudyActions.notePrayersOutsideRotation(model.actions.prayers(), route: route)
        }
    }

    private struct ReloadIdentity: Equatable {
        let revision: Int
        let route: [String?]?
    }
}
