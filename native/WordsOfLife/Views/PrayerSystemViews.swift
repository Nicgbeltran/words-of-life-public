import CoreImage.CIFilterBuiltins
import SwiftUI

struct TodayNavigationBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(TodayAnchor.allCases, id: \.self) { anchor in
                Button(anchor.rawValue.capitalized) { model.scrollToday(to: anchor) }
                    .buttonStyle(.pill).accessibilityLabel("Go to Today’s " + anchor.rawValue + " section")
            }
        }
    }
}
struct TodayPrayerLinks: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        FlowLayout(spacing: 8) {
            Button("All prayers") { model.showPrayer() }.buttonStyle(.pill(.prayer))
            Button("Add request") { model.beginPrayerCapture() }.buttonStyle(.pill(.prayer))
        }
    }
}
struct PrayerStatusStrip: View {
    @Environment(AppModel.self) private var model
    @State private var diagnostics = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 8) {
                Button("Save and sync details") { diagnostics.toggle() }.buttonStyle(.pill)
                if model.prayerSessionStarted != nil {
                    Button("Return to prayer session") { model.showPrayer() }.buttonStyle(.pill(.prayer))
                    Button("End session") { model.endPrayerSession() }.buttonStyle(.pill)
                } else if model.showingPrayer {
                    Button("Start prayer session") { model.startPrayerSession() }.buttonStyle(.pill(.prayer))
                }
                Button("Privacy destinations") { model.showingPrivacyDestinations = true }.buttonStyle(.pill)
            }
            if let problem = model.prayerLiveActivityProblem { Text(problem).font(.caption) }
            if diagnostics {
                ForEach(model.pulse.ledger.details(enabled: Store.syncShown, device: Device.kind), id: \.self) { Text($0).font(.caption) }
                // The same words as Ready for Sunday's Backups line (lane daily-plain, W1-53).
                let backup = Readiness.backup(model.backupFacts, device: Device.kind, syncOn: Store.syncShown)
                Text(backup.title).font(.caption)
                Text(backup.detail).font(.caption).foregroundStyle(Theme.muted)
            }
            if model.pulse.surfaces.focusActive {
                Text("Focus presentation: " + (model.pulse.surfaces.focusCategory?.capitalized ?? "All prayers")
                     + (model.pulse.surfaces.suppressPrompts ? " · optional tips quiet" : ""))
                    .font(.caption)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
    }
}

/// WX supplies the system intake/editor route. The owner’s richer prayer editor may consume
/// this same draft later. No external route accepts a silent save operation.
struct PrayerCaptureReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let draft: PrayerCaptureDraft
    var recovered: PrayerUIDraft? = nil
    @State private var writingDraft = PrayerUIDraft(kind: "capture")
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var ready = false
    @State private var applied = false
    @State private var localKept = false
    @State private var request = Prayers.Request(title: "", body: "")
    @State private var updateUID = ""
    @State private var problem: String?
    @State private var keepSource = true
    @State private var discarding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.updating ? "Review prayer update" : "Review prayer request").font(.title2)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if draft.updating {
                        Picker("Request", selection: $updateUID) {
                            Text("Choose a request").tag("")
                            ForEach(model.pulse.prayerPresentation.snapshot?.items ?? []) { item in Text(item.title).tag(item.id) }
                        }
                    } else {
                        Picker("Subject", selection: $request.subjectKind) {
                            Text("Topic").tag("topic"); Text("For me").tag("self"); Text("Person").tag("person")
                        }
                        if request.subjectKind == "person" {
                            PrayerPersonField(name: $request.personName, uid: $request.personUID,
                                              people: model.pulse.prayerPresentation.snapshot?.people ?? [])
                        }
                        TextField("Title", text: $request.title).textFieldStyle(.roundedBorder).accessibilityIdentifier("prayer.capture.title")
                    }
                    TextEditor(text: $request.body).frame(minHeight: 160).font(.body).accessibilityLabel("Selected words to review")
                        .accessibilityIdentifier("prayer.capture.words")
                    if let source = draft.sourceURL {
                        Toggle("Keep source link with these words", isOn: $keepSource)
                        Text(source.absoluteString).font(.caption).textSelection(.enabled)
                    }
                    Text("Nothing is recorded until you choose Save. Edited writing is kept locally and as an encrypted synced draft; resume it from Prayer’s unfinished writing.").font(.caption)
                }
                .disabled(lease == nil)
                if let problem { Text(problem).foregroundStyle(Theme.muted) }
                if lease == nil {
                    Button("Retry recovery", action: prepareDraft).accessibilityIdentifier("prayer.capture.retry")
                    Text("Close leaves the recovery file and shared intake unchanged. This window will wait for you to resume it deliberately.").font(.caption)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack { close; discard; Spacer(); saveButton }
                VStack { HStack { close; discard }; saveButton }
            }
        }
        .padding(20).sheetSize(minWidth: 420, minHeight: 450)
        #if os(iOS)
        .modifier(PrayerCommandFocus(takesUnusedKeyboard: false))
        #endif
        .interactiveDismissDisabled()
        .modifier(PrayerPresentationLoader())
        .onAppear(perform: prepareDraft)
        .modifier(PrayerDraftLifecycle(flush: { keepDraft(flush: true) }))
        .onDisappear { keepDraft(flush: true); lease = nil }
        .onChange(of: request) { keepDraft() }.onChange(of: updateUID) { keepDraft() }.onChange(of: keepSource) { keepDraft() }
        .confirmationDialog("Discard this unsaved shared draft?", isPresented: $discarding) {
            Button("Keep draft and close") { keepDraft(flush: true); if localKept { model.finishPrayerCapture(draft.id); dismiss() } }
            Button("Discard draft", role: .destructive) {
                do {
                    guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }
                    try autosave.finish(writingDraft, actions: model.actions, disposition: "dismissed")
                    try PrayerUIDraftStore(folder: Store.folder).remove(writingDraft.id, lease: lease)
                    model.changed(); model.finishPrayerCapture(draft.id); dismiss()
                } catch { problem = error.localizedDescription }
            }
        } message: { Text("Saved requests stay as they are.") }
    }
    private var close: some View {
        Button(lease == nil ? "Close without changing recovery" : "Cancel…") {
            if lease == nil { model.closePrayerCaptureWithoutChangingRecovery(draft.id); dismiss() }
            else { discarding = true }
        }.keyboardShortcut(.cancelAction).accessibilityIdentifier("prayer.capture.close")
    }
    private var discard: some View { Button("Discard…") { discarding = true }.disabled(lease == nil) }
    private var saveButton: some View { Button(draft.updating ? "Save update" : "Save request", action: save).buttonStyle(.prominentPill).keyboardShortcut(.defaultAction).disabled(lease == nil || applied) }
    private func save() {
        keepDraft(flush: true)
        guard problem == nil, lease != nil else { return }
        do {
            try autosave.finish(writingDraft, actions: model.actions, disposition: "applied") {
            var value = request
            if keepSource, let source = draft.sourceURL {
                value.body += (value.body.isEmpty ? "" : "\n\n") + "Source: " + source.absoluteString
            }
            let day = try model.actions.prayerDay().key
            if draft.updating {
                guard let item = model.actions.prayer(updateUID) else { throw StudyActions.Problem.message("Choose a live request") }
                try model.actions.updatePrayer(item, on: day, text: value.body, uid: "update/" + writingDraft.id)
            } else {
                value = try model.actions.validatePrayerRequest(value); value.createdOn = day
                try model.actions.addPrayer(value, uid: "request/" + writingDraft.id, requiringMatchingExisting: true)
            }
            }
            applied = true; model.changed(); try? PrayerUIDraftStore(folder: Store.folder).remove(writingDraft.id, lease: lease)
            model.finishPrayerCapture(draft.id); dismiss()
        } catch { problem = error.localizedDescription; model.pulse.ledger.localSaveFailure = error.localizedDescription }
    }
    private func prepareDraft() {
        guard lease == nil, !applied else { return }
        if !ready {
            request = model.prayerRoute?.prefilling(request) ?? request; request.body = draft.text
            writingDraft.id = draft.id.uuidString.lowercased(); writingDraft.request = request
        }
        do {
            let opened = try PrayerCaptureRecovery(store: PrayerUIDraftStore(folder: Store.folder), draft: writingDraft, recovered: recovered)
            writingDraft = opened.draft; lease = opened.lease
            request = writingDraft.request; updateUID = writingDraft.prayerUID ?? ""; keepSource = writingDraft.fields["keepSource"] != "false"
            problem = nil
        } catch { problem = error.localizedDescription }
        ready = true
    }
    private func keepDraft(flush: Bool = false) {
        guard ready, lease != nil, !applied else { return }
        writingDraft.request = request; writingDraft.prayerUID = draft.updating && !updateUID.isEmpty ? updateUID : nil
        writingDraft.fields["updating"] = String(draft.updating); writingDraft.fields["keepSource"] = String(keepSource)
        writingDraft.fields["sourceURL"] = draft.sourceURL?.absoluteString; writingDraft.at = .now
        do { try autosave.keep(&writingDraft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); localKept = true; problem = nil }
        catch { localKept = PrayerSyncedDrafts.hasLocalRecovery(writingDraft, folder: Store.folder); problem = (localKept ? "Local recovery is retained; the synced review could not be saved: " : "The recovery draft could not be kept: ") + error.localizedDescription }
    }

}

struct PrivacyDestinationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showingEntryPoints = false
    @State private var showingReminderSettings = false
    var body: some View {
        @Bindable var surfaces = model.pulse.surfaces
        NavigationStack {
            Form {
                Section("On this device") {
                    Text("These choices affect system visibility on this device. Prayer writing stays in the study; its iCloud delivery is shown separately under Save and sync details.")
                    Toggle("Generic Prayer destination in Spotlight", isOn: $surfaces.spotlightGeneric)
                    // The public edition has no widgets or Live Activities.
                    if !StudyBible.isPublicEdition {
                        Toggle("Private saved-hand preview in the Prayer widget", isOn: $surfaces.widgetPreview)
                        Text("This reveals up to five request titles on this device’s Home Screen. Previews expire after 15 minutes or a prayer-day change. Recording opens a confirmation inside the app.").font(.caption)
                        Toggle("Generic prayer-session Live Activity", isOn: $surfaces.liveActivity)
                        Text("Live Activities start only when you start a session. They show no names, private words, totals or achievement timer.").font(.caption)
                    }
                }
                Section("Names you choose for Spotlight") {
                    ForEach(model.pulse.prayerPresentation.snapshot?.people.filter { $0.uid != nil && $0.fromRequests } ?? []) { person in
                        if let uid = person.uid {
                            Toggle(person.name, isOn: Binding(get: { surfaces.spotlightPeople.contains(uid) }, set: { selected in
                                if selected { surfaces.spotlightPeople.insert(uid) } else { surfaces.spotlightPeople.remove(uid) }
                            }))
                        }
                    }
                    Text("Only selected names and an opaque navigation link are indexed. Request writing and dates are never indexed. Turning a name off removes it from Spotlight.").font(.caption)
                    if let failure = PrayerSpotlight.shared.failure { Text(failure).font(.caption) }
                }
                Section("Other destinations") {
                    Text(StudyBible.isPublicEdition ? "Calendar: Prayer writes no events or calendar notes."
                         : "Calendar: Prayer writes no events or calendar notes. Open the task tracker to choose any calendar action.")
                    Text(PrayerReminders.privacyDescription)
                    Button("Prayer reminder settings") { showingReminderSettings = true }
                        .accessibilityIdentifier("prayer.privacy.reminder-settings")
                    if !StudyBible.isPublicEdition {
                        Text("Widgets: add the generic Prayer widget in the system widget gallery. It contains Open and Add controls only. Remove it in the same gallery; private previews are off.")
                    }
                    Text("Siri and Shortcuts: Open, Add request and Update request use generic names. Select the private request inside the app; opening records nothing.")
                    Text("Focus: choose Prayer presentation in System Settings or Settings › Focus › Focus Filters. It changes this device’s visible category and optional tips, never the study’s status.")
                    Text("Exports and sharing: a study export can include private writing. Choose its destination deliberately. Shared text is received only from your explicit selection, then reviewed before saving.")
                    Text("Model processing: these system surfaces send no prayer words to a model. On-device AI features have their own off-by-default selection and review controls.")
                    Button("Generic QR and NFC entry points") { showingEntryPoints = true }
                }
            }
            .formStyle(.grouped).navigationTitle("Privacy destinations")
            .toolbar { Button("Done") { dismiss() } }
        }
        .sheetSize(minWidth: 520, minHeight: 600)
        .sheet(isPresented: $showingEntryPoints) { PrayerEntryPointsView() }
        .sheet(isPresented: $showingReminderSettings) {
            NavigationStack {
                Form { PrayerReminderSettings() }.formStyle(.grouped)
                    .navigationTitle("Prayer reminders")
                    .toolbar { Button("Done") { showingReminderSettings = false } }
            }.sheetSize(minWidth: 520, minHeight: 600)
        }
        .modifier(PrayerPresentationLoader())
        .onAppear { model.refreshSystemSurfaces() }
        .onChange(of: surfaces.spotlightGeneric) { model.refreshSystemSurfaces() }
        .onChange(of: surfaces.spotlightPeople) { model.refreshSystemSurfaces() }
        .onChange(of: surfaces.widgetPreview) { model.refreshSystemSurfaces() }
        .onChange(of: surfaces.liveActivity) { model.refreshSystemSurfaces() }
    }
}

struct PrayerEntryPointsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var route = PrayerSystemRoute.open
    private var entryURL: URL { PrayerUniversalLink.url(for: route, host: PrayerUniversalLink.configuredHost) ?? route.url }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Generic entry points").font(.title2)
            Picker("Action", selection: $route) {
                Text("Open Prayer").tag(PrayerSystemRoute.open)
                Text("Add request").tag(PrayerSystemRoute.add)
                Text("Update request").tag(PrayerSystemRoute.update)
            }
            if let image = qr(entryURL.absoluteString) {
                Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit().frame(maxHeight: 260)
                    .accessibilityLabel("QR code for " + route.rawValue + " in Words of Life")
            }
            Text(entryURL.absoluteString).textSelection(.enabled)
            ShareLink("Share generic link", item: entryURL)
            if PrayerUniversalLink.configuredHost != nil {
                Text("Write this generic HTTPS link as an NFC tag’s URL. On a supported iPhone, tap the tag notification to open the chosen editor. Opening records nothing.").font(.callout)
            } else {
                Text("QR links open the chosen editor. Background NFC is not enabled in this build: it needs a signed associated website. Shortcuts NFC automations can use the Open/Add/Update actions on this device. Opening records nothing.").font(.callout)
            }
            Button("Done") { dismiss() }
        }.padding(20).sheetSize(minWidth: 400)
    }
    private func qr(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8)
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        return CIContext().createCGImage(scaled, from: scaled.extent)
    }
}

struct PrayerRecordingReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var route: PrayerRecordingRoute
    @State private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Review prayer recording").font(.title2)
            if let item = model.pulse.prayerPresentation.snapshot?.itemsByUID[route.requestUID], !item.isRemoved {
                Text(item.title).font(.headline)
                Text(item.details?.body ?? item.title).font(.body)
                Text("Record that you prayed on \(route.on)? Opening the widget did not record anything.").font(.callout)
                if let problem { Text(problem).font(.caption) }
                Button("Record prayer") {
                    do {
                        let currentDay = try model.actions.prayerDay().key
                        guard route.on <= currentDay else { throw StudyActions.Problem.message("A prayer record cannot be in the future") }
                        guard model.save({ try model.actions.prayed(prayerUID: route.requestUID, on: route.on) }) else { return }
                        Theme.announce("Prayer recorded for " + item.title); dismiss()
                    } catch { problem = error.localizedDescription }
                }.buttonStyle(.prominentPill)
            } else { Text("This request is no longer available. Nothing has been recorded.") }
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding(20).sheetSize(minWidth: 400).modifier(PrayerPresentationLoader())
    }
}
