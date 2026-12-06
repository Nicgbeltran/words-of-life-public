import SwiftUI

/// Check the operating system's open result. A successful open is navigation, never a receipt.
struct PrayerHandoffButton: View {
    @Environment(\.openURL) private var openURL
    let title: String
    let url: URL
    var copyText: String? = nil
    @State private var failed = false

    var body: some View {
        Button(title) { open() }
            .alert("The task tracker couldn't be opened", isPresented: $failed) {
                Button("Retry") { open() }
                Button("Copy link or draft") { _ = CopiedText(plain: copyText ?? url.absoluteString).write() }
                Button("Close", role: .cancel) { }
            } message: {
                Text("Open the task tracker on this device, then retry. You can also copy the link or draft and open it there. No task or contact was recorded here.")
            }
    }

    private func open() { openURL(url) { accepted in if !accepted { failed = true } } }
}

struct PrayerUpdateTaskButton: View {
    @Environment(AppModel.self) private var model
    let item: PrayerItem
    @State private var presenting = false
    @State private var suggestionAllowed = false

    var body: some View {
        if item.details?.personUID.flatMap(PrayerRoute.personUID) != nil {
            Button(suggestionAllowed ? (item.isAnswered ? "Tell them about the answer…" : "Ask for an update…") : "Review contact boundary…") { presenting = true }.font(.caption).buttonStyle(.borderless)
                .sheet(isPresented: $presenting) { PrayerUpdateTaskSheet(item: item) }
                // Once per change for every button on the page, not two full reads each (lane speed-audit-3).
                .frontTask(id: "\(model.revision)") { suggestionAllowed = model.prayerUpdateSuggestionAllowed(item) }
        }
    }
}

private struct PrayerUpdateTaskSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    @State private var action = PrayerTaskHandoff.Action.askForUpdate
    @State private var overriding = Set<String>()
    @State private var problem: String?
    @State private var handoffFailed = false
    @State private var reviewed: PrayerOutwardSnapshot?

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            Text("Plan a contact in the task tracker").font(.headline)
            Text("For " + (reviewed?.recipientName ?? "this person")).font(.callout)
            Picker("Chosen action", selection: $action) {
                ForEach(PrayerTaskHandoff.Action.choices(answered: item.isAnswered), id: \.self) { Text($0.rawValue).tag($0) }
            }
            PrayerBoundaryReview(prayerUID: item.id, personUIDs: reviewed?.recipientUID.map { [$0] } ?? [], kind: action == .call ? "contact" : "text-discussion", overriding: $overriding).id(action)
            if let reviewed, let uid = reviewed.recipientUID {
                let draft = PrayerTaskHandoff(action: action, personUID: uid, prayerUID: item.id)
                if let url = draft.url {
                    Text("Draft: " + action.rawValue).font(.callout.weight(.semibold))
                    Text("Person ID: " + uid).font(.caption).textSelection(.enabled)
                    Text("Source: " + (draft.sourceURL?.absoluteString ?? "")).font(.caption).textSelection(.enabled)
                    Text("Only this action, person ID and source link go to the task draft. Review and add it in the task tracker using your normal planning capacity. Prayer words, answers and updates stay here.")
                        .font(.caption).foregroundStyle(Theme.muted)
                    Button(handoffFailed ? "Retry task draft in the task tracker" : "Review task draft in the task tracker") {
                        guard check(draft) else { return }
                        openURL(url) { accepted in handoffFailed = !accepted }
                    }.buttonStyle(.borderedProminent)
                    Button("Copy reviewed draft") { if check(draft) { _ = CopiedText(plain: draft.copyText).write() } }
                }
            }
            if handoffFailed { Text("The task tracker couldn't be opened. Open it on this device and retry, or copy the reviewed draft.").font(.caption) }
            if let problem { Text(problem).font(.caption) }
            Button("Review current recipient") { review() }
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }.sheetSize(minWidth: 420, minHeight: 450)
            .onAppear { if item.isAnswered { action = .tellAnswer }; review() }
            .onChange(of: action) { overriding = []; problem = nil }
    }
    private func review() {
        overriding = []; handoffFailed = false
        do { reviewed = try model.actions.prayerOutwardSnapshot(item.id); problem = nil }
        catch { reviewed = nil; problem = error.localizedDescription }
    }
    private func check(_ draft: PrayerTaskHandoff) -> Bool {
        do {
            let day = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key
            guard let reviewed else { throw StudyActions.Problem.message("Review the current recipient first") }
            try model.actions.checkPrayerTaskHandoff(draft, reviewed: reviewed, on: day, overriding: overriding)
            problem = nil; return true
        } catch { overriding = []; problem = error.localizedDescription; return false }
    }
}
