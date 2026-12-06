import SwiftUI

struct PrayerBulkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let items: [PrayerItem]
    @State private var category = "unchanged"
    @State private var priority = "unchanged"
    @State private var enrollment = "unchanged"
    @State private var pause = "unchanged"
    @State private var pinKind = "unchanged"
    @State private var pinValue = ""
    @State private var review = false
    @State private var groupPrayer = false
    @State private var confirmedPrayer = false
    @State private var applied = false
    @State private var batch = 1
    @State private var finished = Set<String>()
    @State private var undone = Set<String>()
    @State private var errors: [String: String] = [:]
    @State private var baselines: [String: Prayers.Request] = [:]
    @State private var undoTokens: [PrayerUI.BulkUndo] = []
    @State private var tokenBatches: [UUID: Int] = [:]
    @State private var groupDay = ""
    @State private var groupUndo: PrayerUI.GroupPrayerUndo?
    @State private var groupSaved = false
    @State private var groupUndone = false
    @State private var groupProblem: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Record prayer for selected requests", isOn: $groupPrayer).disabled(applied)
                    if groupPrayer {
                        Text("Review the named requests below. Viewing or selecting them records nothing.")
                        Text("Prayer day: " + groupDay).font(.caption)
                        Toggle("I prayed for every request listed here", isOn: $confirmedPrayer).disabled(groupSaved)
                        Text("All new prayer records save together. Existing prayer evidence stays intact; Undo only removes records created by this group.").font(.caption).foregroundStyle(Theme.muted)
                        Button("Record prayer for these requests", action: recordGroup)
                            .disabled(!confirmedPrayer || groupSaved || groupDay.isEmpty || items.isEmpty)
                        if groupSaved { Text(groupUndone ? "Group recording undone; earlier evidence retained." : "Prayer recorded for every selected request on " + groupDay).font(.caption) }
                        if let groupUndo, !groupUndo.created.isEmpty { Button("Undo this group recording") { undoGroup(groupUndo) } }
                        if let groupProblem { Text(groupProblem).font(.caption) }
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                        Picker("Category", selection: $category) { Text("Keep categories").tag("unchanged"); ForEach(Prayers.categories, id: \.self) { Text($0.capitalized).tag($0) } }
                        Picker("Priority", selection: $priority) { Text("Keep priorities").tag("unchanged"); ForEach(Prayers.priorities, id: \.self) { Text($0.capitalized).tag($0) } }
                        Picker("Daily rotation", selection: $enrollment) { Text("Keep enrollment").tag("unchanged"); Text("Include").tag("enabled"); Text("Keep outside rotation").tag("disabled") }
                        Picker("Pause", selection: $pause) { Text("Keep state").tag("unchanged"); Text("Pause daily rotation").tag("rest"); Text("Resume resting requests").tag("resume") }
                        Picker("Always include", selection: $pinKind) { Text("Keep pin").tag("unchanged"); Text("No fixed day").tag("none"); Text("Weekday").tag("weekday"); Text("Date").tag("date") }
                        if pinKind == "weekday" { Picker("Weekday", selection: $pinValue) { ForEach(Prayers.weekdays, id: \.self) { Text($0.capitalized).tag($0) } } }
                        if pinKind == "date" { PrayerDayPicker(title: "Pinned day", day: $pinValue, zone: model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier) }
                        }.disabled(applied)
                        Text("Today stays unchanged. Each request saves its metadata and state together, with an exact outcome and its own Undo.").font(.caption)
                        if applied {
                            Text("Batch \(batch) is fixed. Retry failed requests or start a new batch; earlier Undo choices stay available.").font(.caption)
                            if finished.count < items.count { Button("Retry failed requests", action: apply) }
                            Button("Start a new batch", action: newBatch)
                        } else {
                            Button("Review changes") { review = true }
                            if review { Button("Apply reviewed changes", action: apply).buttonStyle(.prominentPill) }
                        }
                    }
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(PrayerUI.heading(item)).font(Theme.label)
                            if review && !groupPrayer { Text(PrayerUI.metadata(item)); Text(summary).font(.caption) }
                            if finished.contains(item.id) { Text(undone.contains(item.id) ? "Undone in batch \(batch)" : "Saved in batch \(batch)").font(.caption) }
                            ForEach(undoTokens.filter { $0.prayerUID == item.id }) { token in
                                Button("Undo batch \(tokenBatches[token.id] ?? 1) for this request") { undo(token) }
                            }
                            if let error = errors[item.id] { Text(error).font(.caption) }
                        }.studyCard(.prayer)
                    }
                }.padding(20)
            }.navigationTitle("Review selected requests")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 440, minHeight: 560)
        .task {
            do { groupDay = try model.actions.prayerDay().key }
            catch { groupProblem = error.localizedDescription }
        }
        .onChange(of: category) { review = false }.onChange(of: priority) { review = false }.onChange(of: enrollment) { review = false }
        .onChange(of: pause) { review = false }.onChange(of: pinKind) { review = false; pinValue = pinKind == "weekday" ? "monday" : model.pulse.prayerPresentation.snapshot?.day ?? "" }.onChange(of: pinValue) { review = false }
    }
    private var summary: String { [category == "unchanged" ? "" : "Category: " + category, priority == "unchanged" ? "" : "Priority: " + priority, enrollment == "unchanged" ? "" : "Rotation: " + enrollment, pause == "unchanged" ? "" : "State: " + pause, pinKind == "unchanged" ? "" : "Pin: " + pinKind + " " + pinValue].filter { !$0.isEmpty }.joined(separator: " · ") }
    private var change: PrayerUI.BulkChange {
        .init(category: category == "unchanged" ? nil : category,
              priority: priority == "unchanged" ? nil : priority,
              dailyEnabled: enrollment == "unchanged" ? nil : enrollment == "enabled",
              pinKind: pinKind == "unchanged" ? nil : pinKind, pinValue: pinValue,
              resting: pause == "unchanged" ? nil : pause == "rest")
    }
    private func newBatch() {
        // Refresh baselines outside rendering. No new operation silently reuses stale selected values.
        for item in items {
            if let current = model.actions.prayer(item.id) { baselines[item.id] = PrayerUI.request(current) }
        }
        batch += 1; applied = false; review = false; finished = []; undone = []; errors = [:]
        category = "unchanged"; priority = "unchanged"; enrollment = "unchanged"
        pause = "unchanged"; pinKind = "unchanged"; pinValue = ""
    }
    private func apply() {
        applied = true
        for item in items where !finished.contains(item.id) {
            do {
                let token = try model.actions.applyPrayerUIBulk(item.id, original: baselines[item.id] ?? PrayerUI.request(item), change: change)
                undoTokens.append(token); tokenBatches[token.id] = batch
                finished.insert(item.id); errors[item.id] = nil; model.changed()
            } catch { errors[item.id] = error.localizedDescription }
        }
    }
    private func undo(_ token: PrayerUI.BulkUndo) {
        do {
            try model.actions.undoPrayerUIBulk(token)
            if tokenBatches[token.id] == batch { undone.insert(token.prayerUID) }
            undoTokens.removeAll { $0.id == token.id }; tokenBatches[token.id] = nil
            errors[token.prayerUID] = nil; model.changed()
        } catch { errors[token.prayerUID] = error.localizedDescription }
    }
    private func recordGroup() {
        do {
            groupUndo = try model.actions.recordPrayerUIGroup(items.map(\.id), on: groupDay, confirmed: confirmedPrayer)
            groupSaved = true; groupUndone = false; applied = true; groupProblem = nil
            model.changed()
        } catch { groupProblem = error.localizedDescription }
    }
    private func undoGroup(_ token: PrayerUI.GroupPrayerUndo) {
        do {
            try model.actions.undoPrayerUIGroup(token)
            groupUndo = nil; groupUndone = true; groupProblem = nil
            model.changed()
        } catch { groupProblem = error.localizedDescription }
    }
}
