import SwiftUI

/// The clock only computes a key from cached settings. All reads happen in the task, shared
/// through StudyPulse; multiple cards/windows loading the same key reuse one presentation.
struct PrayerPresentationLoader: ViewModifier {
    @Environment(AppModel.self) private var model
    /// Today's cards: during a launch they wait for its first frame and its reading (`loadPrayersWhenReady`), and say
    /// "Opening today’s saved prayers…" meanwhile. The prayer page and the sheets load at once, always.
    var afterLaunch = false

    func body(content: Content) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let date = model.prayerClockDate(clock.date)
            let zone = model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? "UTC"
            let day = PrayerDealer.day(for: date, timeZoneID: zone)?.key ?? ""
            content.task(id: "\(model.pulse.prayerRevision)/\(day)/\(zone)") {
                if afterLaunch { await model.loadPrayersWhenReady(at: date) } else { model.loadPrayerPresentation(at: date) }
            }
        }
    }
}

struct PrayerHandCard: View {
    @Environment(AppModel.self) private var model
    var route: PrayerRoute? = nil
    @State private var sheet: PrayerSheetTarget?
    /// Every saved selection; the shown day's are its candidates, whichever of them and the snapshot is read first.
    @State private var hands: [PrayerUI.HandSnapshot] = []
    private var candidates: [PrayerUI.HandSnapshot] { hands.filter { $0.day == model.pulse.prayerPresentation.snapshot?.day } }
    @State private var readProblem: String?
    @SceneStorage("prayerSelectedRequest") private var selectedRequest = ""
    @State private var reconciled = false
    @State private var addedToday: String?
    @State private var addProblem: String?
    @SceneStorage("prayerShowAllRequests") private var showAll = false

    var body: some View {
        let snapshot = model.pulse.prayerPresentation.snapshot?.filtered(for: route).filtered(category: model.pulse.surfaces.focusCategory)
        VStack(alignment: .leading, spacing: 12) {
            PrayerLoadRecovery()
            if let readProblem { Text(readProblem).font(.caption); Button("Retry reading Prayer", action: readCandidates) }
            TodayCardHeader("Pray for", kind: .prayer) {
                Button { sheet = .settings } label: { Label("Prayer settings", systemImage: "gearshape") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted).accessibilityLabel("Prayer settings").minimumTouchTarget()
            }
            if let snapshot {
                if snapshot.setupState != .ready {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Review prayer setup").font(Theme.cardTitle)
                        Text("Shared prayer time zone: " + snapshot.settings.timeZoneID).font(.callout)
                        Text(snapshot.hasSavedHand
                             ? "Your saved selection and prayer records are kept. Confirm this shared time zone and review the selection before new daily selections are made."
                             : "Confirm the shared time zone and review the first selection before saving it. If your prayers are still arriving from iCloud, wait for them before confirming.")
                            .font(.callout).foregroundStyle(Theme.muted)
                        Text("Reminders stay off until you confirm setup and choose reminder settings.").font(.caption).foregroundStyle(Theme.muted)
                        Button("Review prayer setup") { sheet = .settings }.buttonStyle(.pill(.prayer))
                            .accessibilityIdentifier("prayer-setup-review")
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("prayer-setup-required")
                }
                if route == nil, let added = model.pulse.prayerPresentation.justAdded { justAddedNote(added, snapshot) }
                if let addedToday {
                    HStack(spacing: 8) {
                        Text("“" + addedToday + "” is in today’s Pray for.").font(.callout)
                            .accessibilityIdentifier("prayer-added-today")
                        Button("OK") { self.addedToday = nil }.buttonStyle(.pill)
                    }
                }
                if snapshot.hasSavedHand {
                    let hand = snapshot.hand
                    // Plain words (W1-19): the time zone stays in Prayer settings and the setup review.
                    Text(PrayerDayWords.label(day: hand.on, zone: hand.timeZoneID ?? snapshot.settings.timeZoneID, localDay: model.today) + " · Stays the same all day"
                         + (hand.timeZoneID == snapshot.settings.timeZoneID ? "" : " · Chosen in " + hand.savedTimeZoneLabel))
                        .font(Theme.small).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("prayer-hand-saved")
                        #if DEBUG
                        .accessibilityValue(ProcessInfo.processInfo.environment["WOL_STORE_DIR"] == nil ? "" : hand.savedValue)
                        #endif
                    if isProvisional(snapshot) {
                        Text(Store.syncShown ? "Saved here; waiting for today’s iCloud sync." : "Saved on this device. iCloud sync is off.")
                            .font(Theme.small).foregroundStyle(Theme.muted)
                    }
                    if hand.rows.isEmpty {
                        Text(route == nil ? "There are no requests in today’s saved hand. New requests will join the next hand."
                             : "No requests for this person are in today’s saved hand.")
                            .font(.study(14)).foregroundStyle(Theme.muted)
                    }
                    if candidates.count > 1 || reconciled {
                        Text("Offline devices saved different selections. The shared selection now shown follows the saved candidate order. Your earlier selections and prayer records are kept.").font(.caption).foregroundStyle(Theme.muted)
                        Button("Compare earlier selections") { sheet = .history }
                    }
                    if hand.rows.count > snapshot.settings.quota + PrayerDealer.forMe {
                        Text("Pinned overflow: pinned requests exceed the usual selection size. A shorter session is always available.").font(.caption)
                    }
                    Button("Start a short session") { sheet = .session }.buttonStyle(.pill)
                    // Decision 187: other people first (one each), then his own.
                    let mine = hand.rows.filter(Self.isMine), others = hand.rows.filter { !Self.isMine($0) }
                    if !others.isEmpty && !mine.isEmpty { ZoneHeading("For others", kind: .prayer) }
                    ForEach(others) { row in PrayerHandRow(row: row, on: hand.on) { show($0) } }
                    if !mine.isEmpty {
                        ZoneHeading("For you", kind: .prayer)
                        ForEach(mine) { row in PrayerHandRow(row: row, on: hand.on) { show($0) } }
                    }
                    if !hand.manualRows.isEmpty {
                        ZoneHeading("Added to today’s session", kind: .prayer)
                        ForEach(hand.manualRows) { row in PrayerHandRow(row: row, on: hand.on) { show($0) } }
                    }
                    if !hand.alsoPrayed.isEmpty {
                        Rectangle().fill(Theme.rule).frame(height: 0.5)
                        ZoneHeading("Also prayed today", kind: .prayer)
                        ForEach(hand.alsoPrayed) { row in PrayerHandRow(row: row, on: hand.on) { show($0) } }
                    }
                    if route == nil && !hand.restRows.isEmpty {
                        Button(showAll ? "Hide other requests" : "Show all requests (\(hand.restRows.count) more)") { showAll.toggle() }
                            .buttonStyle(.pill).accessibilityIdentifier("prayer-show-all")
                        if showAll {
                            ZoneHeading("All other requests", kind: .prayer)
                            ForEach(hand.restRows) { row in PrayerHandRow(row: row, on: hand.on) { show($0) } }
                        }
                    }
                } else if snapshot.setupState == .ready {
                    Text("No selection has been saved for this prayer day. Save or cancel any pending study edit, then retry.")
                        .font(.callout).foregroundStyle(Theme.muted)
                    Button("Retry saving today’s selection") { model.pulse.prayerPresentation.retry(); model.loadPrayerPresentation(at: model.prayerClockDate(.now)) }
                        .buttonStyle(.pill)
                }
                // At the very foot, after the hand and every other request (lane content-plans): one
                // unreached people group for the prayer day, never one of the ten or four.
                if route == nil { UnreachedPeopleGroupSection(day: snapshot.day) }
            } else {
                ProgressView("Opening today’s saved prayers…")
                if let readProblem = readProblem ?? model.problem {
                    Text(readProblem).font(.callout).foregroundStyle(Theme.muted)
                    Button("Retry") { model.loadPrayerPresentation(at: model.prayerClockDate(.now)); readCandidates() }
                }
            }
        }
        .studyCard(.prayer, padding: 14)
        // Keep the card identifier on the group, preserving its children's identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("prayer-hand")
        .modifier(PrayerPresentationLoader(afterLaunch: true))
        .sheet(item: $sheet) { PrayerSheet(target: $0) }
        .task(id: "\(model.pulse.prayerRevision)/\(model.pulse.dayRevision)") {
            // Behind a launch's first frame too: it reads every prayer, and so the study's writing (lane ipad-2x).
            await model.launchReadingBuilt()
            if !Task.isCancelled { readCandidates() }
        }
        .onChange(of: model.pulse.prayerPresentation.snapshot?.hand.candidateUID) { old, new in
            if let old, let new, old != new { reconciled = true }
        }
    }

    /// Where a request just added went, and the one explicit way to pray for it today (decision D6:
    /// today's selection stays as it was dealt; a new request is not prayer evidence).
    private func justAddedNote(_ added: Prayers.JustAdded, _ snapshot: Prayers.Presentation) -> some View {
        let inToday = snapshot.hand.rows.contains { $0.entry.prayerUID == added.uid } || snapshot.hand.manualRows.contains { $0.entry.prayerUID == added.uid }
        return VStack(alignment: .leading, spacing: 8) {
            Text("“" + added.title + "” is saved.").font(Theme.cardTitle)
            Text(inToday ? "It’s in today’s Pray for." : "Today’s Pray for stays the same all day, so it comes up on a coming day.")
                .font(.callout).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if let addProblem { Text(addProblem).font(.caption).foregroundStyle(Theme.muted) }
            HStack(spacing: 8) {
                if !inToday {
                    if snapshot.setupState == .ready && snapshot.hasSavedHand {
                        Button("Add to today’s session") { addToToday(added, shownDay: snapshot.day) }
                            .buttonStyle(.pill(.prayer)).accessibilityIdentifier("prayer-just-added-today")
                    } else {
                        Button("Review prayer setup") { sheet = .settings }.buttonStyle(.pill(.prayer))
                    }
                }
                Button("OK") { model.pulse.prayerPresentation.justAdded = nil; addProblem = nil }
                    .buttonStyle(.pill).accessibilityIdentifier("prayer-just-added-ok")
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(ContentKind.prayer.color.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("prayer-just-added")
    }

    /// The prayer day is worked out on the tap; if it isn't the day the card shows (midnight passed,
    /// another time zone), the card reloads instead of adding to a day he isn't looking at.
    private func addToToday(_ added: Prayers.JustAdded, shownDay: String) {
        do {
            let day = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key
            guard let target = PrayerUI.addToTodayDay(current: day, shown: shownDay) else {
                addProblem = "The prayer day has changed. Check today’s Pray for, then add it again."
                model.loadPrayerPresentation(at: model.prayerClockDate(.now))
                return
            }
            try model.actions.prayerWU2AddSession(.init(on: target, prayerUID: added.uid, title: added.title))
            model.changed()
            model.pulse.prayerPresentation.justAdded = nil
            addProblem = nil; addedToday = added.title
            Theme.announce("Added " + added.title + " to today’s session")
        } catch { addProblem = error.localizedDescription }
    }

    static func isMine(_ row: Prayers.HandRow) -> Bool { row.item?.details?.subjectKind == "self" }

    private func show(_ target: PrayerSheetTarget) {
        #if os(macOS)
        if case .detail(let item) = target, model.showingPrayer { selectedRequest = item.id; return }
        #endif
        sheet = target
    }
    private func readCandidates() {
        do {
            let data = try model.prayerUIKept()  // read once per change (lane speed-audit-3)
            hands = data.hands
            readProblem = nil
        } catch { readProblem = error.localizedDescription }
    }

    private func isProvisional(_ snapshot: Prayers.Presentation) -> Bool {
        guard Store.syncShown, let received = model.pulse.ledger.receivedAt else { return true }
        return PrayerDealer.day(for: received, timeZoneID: snapshot.settings.timeZoneID)?.key != snapshot.day
    }
}

struct PrayerHandRow: View {
    @Environment(AppModel.self) private var model
    let row: Prayers.HandRow
    let on: String
    var present: (PrayerSheetTarget) -> Void
    @State private var problem: String?
    @State private var undoTap: StudyActions.PrayerUndoToken?
    @State private var correctingEvent: Prayers.Event?
    @State private var resumeOn: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(row.item.map(PrayerUI.heading) ?? row.entry.title).font(Theme.cardTitle).foregroundStyle(Theme.ink)
            PrayerReadableWords(words: row.item?.details?.body ?? row.entry.title, title: "Read full request").font(.study(15)).foregroundStyle(Theme.ink)
            if let item = row.item {
                if item.isResting { Text(resumeOn.map { $0 <= on ? "Rest complete · eligible for this selection" : "Resting until " + $0 } ?? "Resting from the next selection").font(.caption).foregroundStyle(Theme.muted) }
                if let latest = model.pulse.prayerPresentation.snapshot?.latestUpdates[item.id] {
                    PrayerReadableWords(words: latest.on + " · " + latest.text, title: "Read full development").font(.callout).foregroundStyle(Theme.muted)
                }
                Button("Detail / timeline") { present(.detail(item)) }.buttonStyle(.pill)
                PrayerPersonLink(personUID: item.details?.personUID)
                PrayerSourceContext(item: item)
                PrayerUpdateTaskButton(item: item)
                FlowLayout(spacing: 7) {
                    // The same check as the Requests list (PrayedTodayCheck): on records Prayed for
                    // this day, on again takes it back, and a taken-back record comes back with it.
                    Button {
                        if model.save({ try model.actions.setPrayed(!row.isPrayed, prayerUID: item.id, on: on) }) {
                            problem = nil; Theme.announce((row.isPrayed ? "Prayed record taken back for " : "Prayed for ") + Prayers.subject(item))
                        } else { problem = model.problem }
                    } label: { Label("Prayed", systemImage: row.isPrayed ? "checkmark.circle.fill" : "circle") }
                        .buttonStyle(.pill(.prayer))
                        .help(row.isPrayed ? "Prayed today. Click to take it back." : "Mark prayed today")
                        .accessibilityIdentifier("prayer-prayed-\(item.id)")
                        .accessibilityValue(row.isPrayed ? "Prayed" : "Not marked prayed")
                        .accessibilityLabel("Prayed for " + Prayers.subject(item))
                    Button("Add development…") { present(.update(item)) }.buttonStyle(.pill).accessibilityLabel("Add development for " + Prayers.subject(item))
                    if !item.isAnswered {
                        Button("Answered…") { present(.answer(item)) }.buttonStyle(.pill).accessibilityLabel("Answer " + Prayers.subject(item))
                    } else {
                        Label("Answered", systemImage: "checkmark").font(Theme.small).foregroundStyle(ContentKind.prayer.color)
                    }
                }
                if let problem { Text(problem).font(.caption) }
            } else {
                if let target = row.entry.prayerUID, target.hasPrefix("person-card/") {
                    let personUID = String(target.dropFirst("person-card/".count))
                    Button("Person prayer / history") { present(.person(personUID, row.entry.title)) }.buttonStyle(.pill)
                    Text(row.isPrayed ? "Prayed for this person" : "Person prayer card").font(Theme.small).foregroundStyle(Theme.muted)
                    if !row.canRestorePrayedRecord {
                        Button(row.isPrayed ? "Prayer recorded" : "Prayed for this person") {
                            if model.save({ undoTap = try model.actions.prayedWithUndo(personUID: personUID, on: on).1 }) { problem = nil }
                            else { problem = model.problem }
                        }.buttonStyle(.pill(.prayer)).disabled(row.isPrayed)
                    }
                } else {
                    Text(row.isPrayed ? "Prayed · request not here" : "Saved request · not here")
                        .font(Theme.small).foregroundStyle(Theme.muted)
                }
            }
            recordedEventControls
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sheet, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .sheet(item: $correctingEvent) { event in PrayerEventCorrectionSheet(event: event) }
        .task(id: "\(model.pulse.prayerRevision)/\(model.pulse.dayRevision)") { if let item = row.item { do { resumeOn = try model.actions.prayerState(item.id)?.resumeOn } catch { problem = error.localizedDescription } } }
    }

    private var recordedEventControls: some View {
        FlowLayout(spacing: 7) {
            if let token = undoTap, row.isPrayed {
                Button("Undo Prayed") { if model.save({ try model.actions.undoPrayerTap(token) }) { undoTap = nil } }.buttonStyle(.pill)
            }
            if let event = row.recordedEvent {
                if row.canCorrectPrayedDay {
                    Button("Correct prayed day…") { correctingEvent = event }.buttonStyle(.pill)
                        .accessibilityIdentifier("prayer-correct-\(row.id)")
                } else if row.canRestorePrayedRecord {
                    Button("Restore prayed record") { model.save { try model.actions.removePrayerEvent(event, restore: true) } }
                        .buttonStyle(.pill).accessibilityIdentifier("prayer-restore-\(row.id)")
                }
            }
        }
    }
}

/// One unreached people group a prayer day at the foot of Pray for (Joshua Project's data, lane
/// content-plans): reference data, read once per day, with Joshua Project's credit always beside it.
/// No Prayed check: it isn't a request (decision 113's check is a request's prayer record).
struct UnreachedPeopleGroupSection: View {
    @Environment(AppModel.self) private var model
    let day: String

    var body: some View {
        // Read once per prayer day and library (PeopleGroupMemo), so a redraw reads nothing.
        if let group = PeopleGroupMemo.group(on: day, in: model.openLibrary) {
            VStack(alignment: .leading, spacing: 6) {
                Rectangle().fill(Theme.rule).frame(height: 0.5)
                ZoneHeading("Unreached people group", kind: .prayer)
                Text(group.name + ", " + group.country).font(Theme.cardTitle).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(group.facts).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { page(group); credit }
                    VStack(alignment: .leading, spacing: 4) { page(group); credit }
                }
                .font(.caption)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("prayer-people-group")
        }
    }

    @ViewBuilder private func page(_ group: PeopleGroup) -> some View {
        if let url = group.url { Link("Their page on joshuaproject.net", destination: url).foregroundStyle(ContentKind.prayer.color) }
    }

    private var credit: some View {
        Link(PeopleGroup.credit, destination: PeopleGroup.creditURL).foregroundStyle(Theme.muted)
            .accessibilityIdentifier("prayer-people-group-credit")
    }
}

/// The day's people group, kept for the day and the library it was read from (Pray for redraws often).
@MainActor
enum PeopleGroupMemo {
    private static var key = ""
    private static var kept: PeopleGroup?

    static func group(on day: String, in library: OpenLibrary) -> PeopleGroup? {
        let wanted = "\(ObjectIdentifier(library).hashValue)/\(day)"
        if wanted != key { kept = library.peopleGroup(on: day); key = wanted }
        return kept
    }
}
