import SwiftUI

struct PrayerRequestDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var item: PrayerItem
    var inWorkspace = false
    @State private var data = PrayerUI.Data()
    @State private var problem: String?
    @State private var sheet: PrayerSheetTarget?
    @State private var removal = false
    @State private var correctingEvent: Prayers.Event?
    @State private var resumeOn: String?
    @State private var richerSchedule: String?
    @State private var lastAction = ""
    /// The request just added to today's session, for the line under the buttons (it showed nothing).
    @State private var addedToday: String?
    @State private var undoneItem: PrayerItem?
    @State private var undoState = ""
    @State private var undoStamp: Date?
    @State private var undoResumeOn: String?
    @State private var sharingSource: PrayerOutwardSnapshot?
    private var current: PrayerItem { model.pulse.prayerPresentation.snapshot?.itemsByUID[item.id] ?? item }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(PrayerUI.heading(current)).font(Theme.display(26)).fixedSize(horizontal: false, vertical: true)
                    PrayerReadableWords(words: current.details?.body ?? current.title, collapsesLong: false)
                    Text(PrayerUI.metadata(current)).font(.caption).foregroundStyle(Theme.muted)
                    if let richerSchedule { Text("Extra schedule: " + richerSchedule).font(.caption) }
                    if let uid = current.details?.thanksgivingSourceUID {
                        Text("Thanksgiving linked to request ID: " + uid).font(.caption).textSelection(.enabled)
                        if let source = model.pulse.prayerPresentation.snapshot?.itemsByUID[uid] { Button("Open original answer") { sheet = .detail(source) } }
                    }
                    if current.isResting {
                        Text(resumeOn.map { "Resting until " + $0 + ". It becomes eligible on that prayer day; today’s saved selection stays unchanged." } ?? "Daily rotation is paused until you resume. Today’s saved selection stays unchanged.").font(.callout)
                    }
                    if ["situation-changed", "no-longer-current"].contains(PrayerWU2.state(current)) { Text(PrayerWU2.stateLabel(PrayerWU2.state(current)) + " · outside rotation and the answered wall").font(.callout) }
                    if !current.historyConflicts.isEmpty { Text("Saved state or answer versions need comparison in the timeline.").font(.callout) }
                    if data.heads[item.id, default: []].count > 1 { Label("Request versions need review", systemImage: "exclamationmark.bubble") }
                    if !current.isRemoved, !current.isAnswered { PrayerDailyToggle(item: current) }
                    PrayerJoinControls(item: current, showsDaily: false).disabled(current.isRemoved)
                    PrayerUpdateTaskButton(item: current).disabled(current.isRemoved)
                    if current.isRemoved { Button("Restore request from Prayer Trash") { run { try model.actions.removePrayer(current, restore: true) } } }
                    FlowLayout(spacing: 8) {
                        Button("Edit request") { sheet = .edit(current) }.disabled(current.details == nil)
                        Button("Add development") { sheet = .update(current) }
                        Button(current.isAnswered ? "Edit answer and day" : "Answered…") { sheet = .answer(current) }
                        Button("Prayed today") { run { try model.actions.setPrayed(true, prayerUID: current.id, on: model.actions.prayerDay(at: model.prayerClockDate(.now)).key) } }
                        Button("Add to today’s session") {
                            let title = current.title
                            if run({ try model.actions.prayerWU2AddSession(.init(on: model.actions.prayerDay(at: model.prayerClockDate(.now)).key, prayerUID: current.id, title: title)) }) {
                                addedToday = title
                                PrayerAddedToday.announce(title)
                            }
                        }
                        Button("Richer schedule…") { sheet = .schedule(current) }
                        if let uid = current.details?.personUID { Button("Person prayer / history") { sheet = .person(uid, current.details?.personName ?? "Someone") } }
                        if current.isAnswered { Button("Continue in thanksgiving…") { sheet = .thanksgiving(current) } }
                        if current.isAnswered || ["situation-changed", "no-longer-current"].contains(PrayerWU2.state(current)) { Button("Reopen") { run { try model.actions.reopen(current) } } }
                        else { Button(current.isResting ? "Resume daily rotation" : "Pause daily rotation") { pause() } }
                        if !current.isAnswered { Button("Rest until a date…") { sheet = .restUntil(current) } }
                        Button("Situation changed / no longer current…") { sheet = .ending(current) }
                        if let note = current.note { Button("Open source note") { model.reveal(note); dismiss() } }
                        // Moved here from the request's row (lane prayer-plain, W1-19): privacy controls in the detail.
                        Button("Selected words…") {
                            do { sharingSource = try model.actions.prayerOutwardSnapshot(current.id) }
                            catch { problem = error.localizedDescription }
                        }
                        Button("Sharing permission…") { sheet = .permission(current) }
                        Button("Review duplicate merge…") { sheet = .merge(current) }
                        Button("Export selected…") { sheet = .export([current]) }
                        Button("Remove request…", role: .destructive) { removal = true }
                    }.buttonStyle(.pill).disabled(current.isRemoved)
                    if let addedToday { Text(PrayerAddedToday.line(addedToday)).font(.callout).accessibilityIdentifier("prayer-request-added-today") }
                    if !lastAction.isEmpty {
                        HStack { Text(lastAction).font(.caption); if undoneItem != nil { Button("Undo", action: undo) } }
                    }
                    if let problem { Text(problem).foregroundStyle(Theme.muted); Button("Retry", action: load) }
                    ZoneHeading("Timeline", kind: .prayer)
                    Text("Selection history and actual prayer records are separate. Removed entries retain their original writing.").font(.caption).foregroundStyle(Theme.muted)
                    ForEach(data.timeline(current)) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.kind + " · " + entry.day + (entry.removed ? " · Removed" : "")).font(Theme.label)
                            PrayerReadableWords(words: entry.text, collapsesLong: false)
                            if entry.kind.hasPrefix("Answer episode") {
                                Button("Edit this answer and day…") { showAnswerEpisode(entry) }.disabled(current.isRemoved)
                            }
                            if let event = data.events.first(where: { $0.id == entry.id }) {
                                if event.isLive { Button("Correct / remove prayed record…") { correctingEvent = event } }
                                else { Button("Restore prayed record") { run { try model.actions.removePrayerEvent(event, restore: true) } } }
                            }
                            if entry.kind == "Development" || entry.kind.hasPrefix("Development · original request ") {
                                Button(entry.removed ? "Review restoration / correction…" : "Review correction / removal…") { showAmendment(entry) }
                            }
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.sheet, in: RoundedRectangle(cornerRadius: 8))
                    }
                    ZoneHeading("On a saved selection", kind: .prayer)
                    ForEach(data.hands.filter { $0.entries.contains { entry in entry.prayerUID.map { (data.mergedUIDs[current.id] ?? [current.id]).contains($0) } == true } }) { hand in
                        Text(hand.day + " · " + hand.source + " · " + hand.candidate).font(.caption).textSelection(.enabled)
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Request detail")
            .toolbar { ToolbarItem(placement: .cancellationAction) { if !inWorkspace { Button("Close") { dismiss() } } } }
        }
        .sheetSize(minWidth: inWorkspace ? nil : 440, minHeight: inWorkspace ? nil : 560)
        .sheet(item: $sheet) { PrayerSheet(target: $0) }
        .sheet(item: $correctingEvent) { PrayerEventCorrectionSheet(event: $0) }
        .sheet(item: $sharingSource) { PrayerSharingPreviewView(observed: $0) }
        .frontTask(id: "\(model.revision)") { load() }
        .confirmationDialog("Remove “\(current.title)” to Prayer Trash?", isPresented: $removal, titleVisibility: .visible) {
            Button("Remove to Prayer Trash", role: .destructive) {
                if run({ try model.actions.removePrayer(current) }) { undoneItem = current; undoState = "removed"; undoStamp = model.actions.prayer(current.id, includeRemoved: true)?.flag?.updatedAt; lastAction = "Removed to Prayer Trash. History and backups are retained." }
            }
        } message: { Text("You can restore it from Prayer Trash. Saved selections, prayer records and source notes stay intact.") }
    }
    private func showAmendment(_ entry: PrayerUI.TimelineEntry) {
        guard let uid = entry.originalPrayerUID else { sheet = .amend(current, entry); return }
        do {
            try model.actions.checkPrayerReads()
            guard let original = model.actions.prayer(uid) else { throw StudyActions.Problem.message("Restore the original request before correcting its development.") }
            sheet = .amend(original, entry)
        } catch { problem = error.localizedDescription }
    }
    private func showAnswerEpisode(_ entry: PrayerUI.TimelineEntry) {
        let episode = String(entry.id.dropFirst("episode/".count))
        guard let uid = entry.originalPrayerUID else { sheet = .episodeAnswer(current, episode); return }
        do {
            try model.actions.checkPrayerReads()
            guard let original = model.actions.prayer(uid) else { throw StudyActions.Problem.message("Restore the original request before correcting its answer episode.") }
            sheet = .episodeAnswer(original, episode)
        } catch { problem = error.localizedDescription }
    }
    private func load() { do {
        data = try PrayerUI.load(model.actions); resumeOn = try model.actions.prayerState(item.id)?.resumeOn
        let schedules = try model.actions.prayerWU2Heads(PrayerSchedule.self, PrayerSchema.Schedule.self, target: item.id)
        richerSchedule = schedules.first.map { PrayerWU2.scheduleSummary($0.value) + (schedules.count > 1 ? " · versions need review" : "") }; problem = nil } catch { problem = error.localizedDescription } }
    @discardableResult private func run(_ action: () throws -> Void) -> Bool {
        do { try action(); model.changed(); return true } catch { problem = error.localizedDescription; return false }
    }
    private func pause() {
        let was = current
        let wasResting = was.isResting
        let oldResume = try? model.actions.prayerState(was.id)?.resumeOn
        if run({ if was.isResting { try model.actions.reopen(was) } else { try model.actions.restPrayer(was) } }) {
            undoneItem = was; undoState = wasResting ? "resting" : "active"; undoStamp = model.actions.prayer(was.id, includeRemoved: true)?.flag?.updatedAt; undoResumeOn = oldResume; lastAction = wasResting ? "Daily rotation resumed." : "Paused daily rotation. Find it under Resting; today stays the same."
        }
    }
    private func undo() {
        guard let before = undoneItem else { return }
        guard let now = model.actions.prayer(before.id, includeRemoved: true), now.flag?.updatedAt == undoStamp else {
            problem = "This request changed after that action. Review its current state before undoing."; return
        }
        let removed = now.isRemoved
        if run({
            if undoState == "removed" && removed { try model.actions.removePrayer(before, restore: true) }
            else if undoState == "resting" { if let day = undoResumeOn { try model.actions.restPrayer(now, until: day) } else { try model.actions.restPrayer(now) } }
            else { try model.actions.reopen(before) }
        }) { undoneItem = nil; lastAction = "Restored." }
    }
}

/// The Mac's adjacent pane is the selected Prayer request, not unrelated chapter notes.
struct PrayerWorkspaceDetail: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("prayerSelectedRequest") private var selected = ""
    @State private var remembered: PrayerItem?
    private var item: PrayerItem? { model.pulse.prayerPresentation.snapshot?.itemsByUID[selected] ?? (remembered?.id == selected ? remembered : nil) }
    var body: some View {
        Group {
        if let item {
            PrayerRequestDetail(item: item, inWorkspace: true).id(item.id)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ZoneHeading("Request detail", kind: .prayer)
                Text("Choose a request to read its full words, developments and history here.").foregroundStyle(Theme.muted)
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        }
        .frontTask(id: "\(selected)/\(model.revision)") {
            let removed = try? PrayerUI.load(model.actions).removed.first { $0.id == selected }
            if let removed { remembered = removed }
            else if let item = model.pulse.prayerPresentation.snapshot?.itemsByUID[selected] { remembered = item }
            else if remembered?.id != selected { remembered = nil }
        }
    }
}
