import SwiftUI
import SwiftData

/// Same settings on Mac, iPad and iPhone. Drafts stay local until an explicit Save;
/// the delivery policy and exact anniversary occurrence choices sync with the study.
struct PrayerReminderSettings: View {
    @Environment(AppModel.self) private var model
    @State private var draft = PrayerSchema.Reminder()
    @State private var observed: [StudyActions.ReminderChoice] = []
    @State private var input: PrayerReminders.Input?
    @State private var cache = PrayerReminderPlanCache()
    @State private var previewDigest: PrayerReminders.Digest?
    @State private var inputProblem: String?
    @State private var problem: String?
    @State private var loaded = false
    @State private var saving = false
    @State private var resolvesConflicts = false
    @State private var choosingDevice = false
    @State private var saved = false
    private var deviceID: String { Device.id }
    private var today: String { PrayerDealer.day(for: .now, timeZoneID: input?.settings.timeZoneID ?? TimeZone.current.identifier)?.key ?? "" }

    private var inputRevision: String { model.pulse.prayerReminders.inputRevision(model.pulse.prayerRevision) }
    private var previewIdentity: String { inputRevision + "/" + today + "/" + String(loaded) + "/" + ((try? PrayerSchema.json(draft)) ?? "") }

    var body: some View {
        DisclosureGroup("Quiet prayer reminders") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Off until you choose them. One device receives one small digest a day. Lock-screen words are always generic, with no names or prayer writing, sound or badge.").font(.callout).foregroundStyle(Theme.muted)
                if loaded {
                    if observed.count > 1 { conflicts }
                    Toggle("Quiet reminders", isOn: $draft.enabled).accessibilityIdentifier("prayer-reminders-enabled")
                    Text(draft.ownerDeviceID == nil ? "No reminder device chosen" : (draft.ownerDeviceID == deviceID ? "Reminder device: this " + Device.kind : "Reminder device: another device"))
                    if draft.ownerDeviceID != deviceID {
                        Button("Choose this " + Device.kind) { choosingDevice = true }.buttonStyle(.pill)
                    }
                    Stepper("Hour: \(draft.hour)", value: $draft.hour, in: 0...23)
                    Stepper("Minute: \(draft.minute)", value: $draft.minute, in: 0...59)
                    Text("Time uses the shared prayer zone: " + (input?.settings.timeZoneID ?? "not chosen")).font(.caption)
                    Stepper("At most \(draft.maximum) items in the digest", value: $draft.maximum, in: 1...10)
                    Stepper("Dated requests: \(draft.leadDays) days ahead", value: $draft.leadDays, in: 0...365)
                    anniversaries
                    if input?.settings.firstDealConfirmed != true {
                        Text("Confirm the shared zone and first selection before turning reminders on.").font(.callout)
                    }
                    preview
                    Text("The next 30 days are scheduled locally. Open Words of Life to refresh them. To move reminders, turn them off and open the previous device so it receives that change before choosing another device.").font(.caption).foregroundStyle(Theme.muted)
                    Button(saving ? "Saving…" : "Save reminder settings", action: save)
                        .buttonStyle(.pill).disabled(saving || (observed.count > 1 && !resolvesConflicts))
                        .accessibilityIdentifier("prayer-reminders-save")
                    if saved { Text("Reminder settings saved.").font(.callout) }
                }
                if let inputProblem { Text(inputProblem).font(.callout).foregroundStyle(Theme.muted) }
                if let problem { Text(problem).font(.callout).foregroundStyle(Theme.muted) }
                if let problem = model.pulse.prayerReminders.problem { Text(problem).font(.callout).foregroundStyle(Theme.muted) }
                Button("Reload reminder settings / Retry") { load(); model.refreshPrayerReminders() }.disabled(saving)
            }.padding(.top, 8)
        }
        .disabled(saving)
        .onAppear(perform: load)
        .task(id: previewIdentity) { refreshPreview() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                refreshPreview()
            }
        }
        .onChange(of: draft) { saved = false }
        .onChange(of: draft.enabled) { if draft.enabled && draft.ownerDeviceID == nil { draft.ownerDeviceID = deviceID } }
        .confirmationDialog("Choose this device for reminders?", isPresented: $choosingDevice, titleVisibility: .visible) {
            Button("Choose this " + Device.kind) { draft.ownerDeviceID = deviceID }
        } message: { Text("An offline previous device cannot cancel its local reminders until the shared change arrives. Turn reminders off there first. Save applies this choice.") }
    }
    private var conflicts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Different devices saved competing settings. Reminders pause until you compare and resolve them.").font(.callout)
            ForEach(observed) { choice in
                Button("Use \(choice.value.enabled ? "On" : "Off") · \(choice.value.hour):\(String(format: "%02d", choice.value.minute)) · \(choice.value.maximum) items · \(choice.value.ownerDeviceID == deviceID ? "this device" : "another device")") { draft = choice.value; resolvesConflicts = false }
                Text("\(choice.value.leadDays) days ahead").font(.caption)
                ForEach(Array(choice.value.selectedAnniversaryUIDs.enumerated()), id: \.offset) { _, uid in
                    if let occurrence = PrayerReminders.Occurrence(uid: uid) {
                        Text((input?.anniversaries.first { $0.uid == occurrence.anniversaryUID }?.title ?? "Earlier answer") + " · " + occurrence.on).font(.caption)
                    } else { Text("Earlier undated selection is inactive").font(.caption) }
                }
            }
            Toggle("I compared the saved choices; use the settings displayed here", isOn: $resolvesConflicts)
        }
    }
    private var anniversaries: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Answer anniversaries · choose each occurrence").font(Theme.label)
            Text("Nothing is selected automatically or repeated every year. Each choice is for the exact day shown; unknown answer dates are omitted.").font(.caption).foregroundStyle(Theme.muted)
            ForEach(input?.anniversaries ?? []) { anniversary in
                if let occurrence = PrayerReminders.nextOccurrence(anniversary, from: today) {
                    Toggle(anniversary.title + " · " + occurrence.on, isOn: Binding(get: { draft.selectedAnniversaryUIDs.contains(occurrence.uid) }, set: { enabled in
                        draft.selectedAnniversaryUIDs.removeAll { $0 == occurrence.uid }
                        if enabled { draft.selectedAnniversaryUIDs.append(occurrence.uid) }
                    }))
                }
            }
            if !draft.selectedAnniversaryUIDs.isEmpty {
                Text("Saved occurrence choices: \(draft.selectedAnniversaryUIDs.count)").font(.caption)
                Button("Clear all anniversary choices") { draft.selectedAnniversaryUIDs = [] }
            }
        }
    }
    private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            if input != nil {
                if let digest = previewDigest {
                    Text("Next private digest · " + digest.day).font(Theme.label)
                    ForEach(digest.entries) { entry in
                        Text(entry.title + (entry.kind == .prayer ? "" : " · " + entry.on)).font(.callout)
                    }
                } else { Text("No upcoming digest with these settings.").font(.caption) }
            }
        }
    }
    private func load() {
        do {
            let reader = StudyActions(context: ModelContext(model.context.container))
            observed = try reader.prayerReminderChoices()
            draft = observed.count == 1 ? observed[0].value : .init()
            loaded = true; resolvesConflicts = false; saved = false; problem = nil
            cache.clear(); refreshPreview()
        } catch { loaded = false; input = nil; previewDigest = nil; problem = error.localizedDescription }
    }
    private func refreshPreview() {
        guard loaded else { return }
        do {
            input = try cache.load(revision: inputRevision) {
                try StudyActions(context: ModelContext(model.context.container)).prayerReminderInput(includeChoices: true)
            }
            previewDigest = cache.plan(policy: draft, deviceID: draft.ownerDeviceID ?? "", now: .now).first
            inputProblem = nil
        } catch {
            input = nil; previewDigest = nil
            inputProblem = "Couldn’t read the private digest. You can still turn reminders off. " + error.localizedDescription
        }
    }
    private func save() {
        saving = true; problem = nil
        let value = draft, versions = observed, resolves = resolvesConflicts
        Task { @MainActor in
            defer { saving = false }
            do {
                if value.enabled {
                    guard input?.settings.firstDealConfirmed == true else { throw StudyActions.Problem.message("Confirm the first prayer selection before enabling reminders") }
                    if value.ownerDeviceID == deviceID, !(await model.pulse.prayerReminders.client.authorized()) {
                        guard try await model.pulse.prayerReminders.client.requestPermission() else { throw StudyActions.Problem.message("Notifications are off in this device’s system settings. Allow Words of Life there and Retry, or leave reminders off.") }
                    }
                }
                let actions = model.studyActions(in: ModelContext(model.context.container))
                try actions.saveReviewedPrayerReminder(value, observed: versions, resolving: resolves)
                // Saved in a context of its own, which no save watcher hears.
                model.changedForSync()
                if model.keepsArchive { model.pulse.ledger.write(in: Store.folder) }
                model.changed(); model.refreshPrayerReminders(); load(); saved = true
            } catch { problem = error.localizedDescription }
        }
    }
}
