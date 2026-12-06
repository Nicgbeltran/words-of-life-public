import SwiftUI

/// Reusable on the note/sermon prayer rows and Lane 3's request rows.
struct PrayerPersonLink: View {
    let personUID: String?

    var body: some View {
        if let personUID, let url = PrayerRoute.taskTrackerURL(personUID) {
            PrayerHandoffButton(title: "Open in the task tracker", url: url)
                .font(.caption).buttonStyle(.borderless).minimumTouchTarget()
        } else if let personUID {
            VStack(alignment: .leading, spacing: 4) {
                Text("This person link is invalid. Edit the association or keep a name only.").font(.caption).foregroundStyle(Theme.muted)
                Button("Copy person ID") { _ = CopiedText(plain: personUID).write() }
                    .font(.caption).buttonStyle(.borderless).minimumTouchTarget()
            }
        }
    }
}

struct PrayerJoinControls: View {
    @Environment(AppModel.self) private var model
    let item: PrayerItem
    var showsSourceThumbnail = true
    /// Add to daily prayers / Turn off daily rotation. The Prayer page's rows and a request's own
    /// page leave it out: the rows' check is Prayed today, and the page has PrayerDailyToggle.
    var showsDaily = true
    /// The person and linking choices and the boundary panel: the request's detail has them; the
    /// Prayer page's rows show only what the request is and where it came from (lane prayer-plain).
    var showsPeopleAndPrivacy = true
    @State private var choosingPerson = false
    @State private var relinking = false
    private var prayer: PrayerItem { model.pulse.prayerPresentation.snapshot?.itemsByUID[item.id] ?? item }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PrayerSourceContext(item: prayer, showsThumbnail: showsSourceThumbnail)
            if prayer.kind == .typed, prayer.sourceChanged {
                ViewThatFits(in: .horizontal) {
                    HStack { sourceChoices }
                    VStack(alignment: .leading) { sourceChoices }
                }
            }
            if showsPeopleAndPrivacy {
                ViewThatFits(in: .horizontal) {
                    HStack { joinChoices }
                    VStack(alignment: .leading) { joinChoices }
                }
            }
            if let details = prayer.details, details.subjectKind == "person" {
                Text(details.personName.isEmpty ? "For someone" : "For " + details.personName).font(.caption).foregroundStyle(Theme.muted)
                PrayerPersonLink(personUID: details.personUID)
            }
            if let details = prayer.details {
                if !details.requestedByName.isEmpty || details.requestedByUID != nil {
                    Text("Requested by " + (details.requestedByName.isEmpty ? "linked person" : details.requestedByName)).font(.caption).foregroundStyle(Theme.muted)
                    PrayerPersonLink(personUID: details.requestedByUID)
                }
                if !details.topicName.isEmpty { Text("Topic: " + details.topicName).font(.caption).foregroundStyle(Theme.muted) }
            }
            PrayerAttachedPassages(prayerUID: prayer.id)
            if showsPeopleAndPrivacy { PrayerBoundaryPanel(item: prayer) }
        }
        .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
        .modifier(PrayerPresentationLoader())
        .sheet(isPresented: $choosingPerson) { PrayerRolesEditor(item: prayer) }
        .sheet(isPresented: $relinking) { PrayerRelinkSheet(item: prayer) }
    }

    @ViewBuilder private var sourceChoices: some View {
        Button("Link again…") { relinking = true }.accessibilityIdentifier("relinkPrayer")
        Button("Keep separate") { _ = model.save(savingContext: false) { try model.actions.keepPrayerSeparate(prayer.id) } }
            .help("Keep this saved request and its history; source writing stays separate")
    }

    @ViewBuilder private var joinChoices: some View {
        if !showsDaily {
        } else if prayer.details?.dailyEnabled != true {
            Button("Add to daily prayers") {
                _ = model.save { _ = try model.actions.addToDailyPrayers(prayer) }
            }
            .accessibilityIdentifier("addToDailyPrayers")
        } else {
            Button("Turn off daily rotation") {
                _ = model.save(savingContext: false) { try model.actions.setPrayerAssociation(prayer.id, person: nil, dailyEnabled: false, from: prayer.details) }
            }
        }
        Button("Edit recipient, requester or topic…") { choosingPerson = true }.accessibilityIdentifier("prayerForSomeone")
    }
}

/// Daily rotation on a request's own page, a switch of its own: on, the request can come up in
/// Pray for on its turn (PrayerDealer); off, it stays in Requests to pray when you choose. The
/// same two actions as Add to daily prayers and Turn off daily rotation.
struct PrayerDailyToggle: View {
    @Environment(AppModel.self) private var model
    let item: PrayerItem
    private var prayer: PrayerItem { model.pulse.prayerPresentation.snapshot?.itemsByUID[item.id] ?? item }

    var body: some View {
        let on = prayer.details?.dailyEnabled == true
        Toggle(isOn: Binding(get: { on }, set: { set($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Include in daily rotation", systemImage: "repeat")
                Text(on ? "Comes up in Pray for on its turn." : "Not in Pray for. Check it off when you pray it.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .toggleStyle(.switch)
        .accessibilityIdentifier("prayer-daily-rotation")
    }

    private func set(_ on: Bool) {
        if on { _ = model.save { _ = try model.actions.addToDailyPrayers(prayer) } }
        else { _ = model.save(savingContext: false) { try model.actions.setPrayerAssociation(prayer.id, person: nil, dailyEnabled: false, from: prayer.details) } }
    }
}

/// Renaming the display name never changes the selected UID. Identity changes are explicit.
struct PrayerPersonField: View {
    @Binding var name: String
    @Binding var uid: String?
    let people: [Prayers.Person]
    @State private var choosing = false
    @State private var query = ""
    @State private var allNames = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(uid == nil ? (StudyBible.isPublicEdition ? "Name only" : "Name only · not linked to People") : uid.flatMap(PrayerRoute.personUID) == nil ? "Person link needs repair" : "Linked to People")
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            if uid != nil { Text("Display name · renaming keeps this identity").font(.caption).foregroundStyle(Theme.muted) }
            TextField(uid == nil ? "Person's name" : "Rename display name", text: $name)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("prayerPersonName")
            if let uid { Text("Person ID: " + uid).font(.caption2).foregroundStyle(Theme.muted).textSelection(.enabled) }
            FlowLayout(spacing: 8) {
                Button("Change person…") { choosing.toggle() }.font(.caption).minimumTouchTarget()
                if uid != nil {
                    Button("Unlink · keep name only") { uid = nil }.font(.caption).minimumTouchTarget()
                }
            }
            if choosing {
                TextField("Search names, prior names or requests", text: $query)
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("prayerPersonSearch")
                Text(query.isEmpty && !allNames ? "Recently used in this study" : "Names used in this study")
                    .font(.caption).foregroundStyle(Theme.muted)
                let matches = Prayers.personChoices(people, query: query)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(query.isEmpty && !allNames ? Array(matches.prefix(8)) : matches) { person in
                            Button {
                                name = person.name; uid = person.uid; choosing = false; query = ""
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(person.name + (person.uid == nil ? " · name only" : " · linked"))
                                    if !person.aliases.isEmpty { Text("Also used: " + person.aliases.joined(separator: ", ")).font(.caption) }
                                    if !person.requestTitle.isEmpty { Text(person.requestTitle).font(.caption).lineLimit(2) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.bordered).minimumTouchTarget()
                        }
                        if matches.isEmpty { Text("No matching names. You can write a name without linking it.").font(.caption) }
                    }
                }.frame(maxHeight: 220)
                if query.isEmpty, !allNames, matches.count > 8 {
                    Button("Show all names") { allNames = true }.font(.caption).minimumTouchTarget()
                }
            }
        }
    }
}

struct PrayerForSomeoneSheet: View {
    let item: PrayerItem

    var body: some View { PrayerRolesEditor(item: item) }
}

struct PrayerRelinkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    @State private var candidates: [PrayerRelinkCandidate] = []
    @State private var selected: PrayerRelinkCandidate?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Link again").font(.headline).foregroundStyle(Theme.ink)
            Text("Choose the source line for “\(item.title)”. Its saved request words and prayer history stay. Relinking does not copy the new line into the saved request.")
                .font(.callout).foregroundStyle(Theme.muted)
            if candidates.isEmpty {
                Text("No unlinked prayer lines. Start a line with “Prayer:” in a note, then return here.")
                    .font(.callout).foregroundStyle(Theme.muted)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(candidates) { candidate in
                            Button {
                                selected = candidate
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(candidate.title).foregroundStyle(Theme.ink)
                                    Text(candidate.heading).font(.caption).foregroundStyle(Theme.muted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }.frame(maxHeight: 350)
            }
            if let selected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Earlier source: " + item.text)
                        Text("New source: " + selected.title)
                        Text("Request kept: " + (item.details?.body ?? item.title))
                    }.font(.caption).textSelection(.enabled)
                }.frame(maxHeight: 180)
                Button("Link this source · keep saved request words") {
                    if model.save(savingContext: false, { try model.actions.relinkPrayer(item.id, to: selected.prayer) }) { dismiss() }
                    else { problem = model.problem }
                }.buttonStyle(.borderedProminent)
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(Theme.muted) }
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(20).sheetSize(minWidth: 420)
        .task(id: model.revision) { candidates = model.prayerRelinkSnapshots(item.id) }
    }
}

/// The reader supplies a passage reference before opening this sheet, never selected Scripture.
struct PrayerPassageSheet: View {
    let passage: PassageRef

    var body: some View { PrayerPassageEditor(passage: passage) }
}

/// The Prayer page asks once for an unknown linked person before prefilling a new request.
struct PrayerLinkPresenter: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top) {
            if let route = model.prayerRoute, let updated = route.suggestedName {
                VStack(alignment: .leading, spacing: 6) {
                    Text("People supplied “" + updated + "”. This study still uses “" + (route.personName ?? "") + "” for the same person ID.")
                        .font(.caption)
                    Button("Use updated name") { _ = model.confirmPrayerPerson(route, name: updated) }
                        .buttonStyle(.bordered)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.sheet)
            }
        }.sheet(isPresented: Binding(get: { model.prayerRoute?.needsName == true }, set: { showing in
            if !showing { model.cancelPrayerPerson() }
        })) {
            if let route = model.prayerRoute { PrayerLinkNameSheet(route: route).id(route.personUID) }
        }
    }
}

private struct PrayerLinkNameSheet: View {
    let route: PrayerRoute

    var body: some View { PrayerPersonNameConfirmation(route: route) }
}
