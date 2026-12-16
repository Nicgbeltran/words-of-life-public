import SwiftUI

/// Parent-offered width only; layout never feeds measured content back into state.
struct PrayerPage: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: PrayerSheetTarget?
    #if os(macOS) && !PUBLIC_EDITION
    @State private var reviewingImport = false
    #endif
    @AppStorage("prayerRestingOpen", store: AppModel.viewDefaults) private var restingOpen = false
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                PrayerPageContent(width: geometry.size.width, snapshot: model.pulse.prayerPresentation.snapshot?.filtered(category: model.pulse.surfaces.focusCategory),
                                  route: model.prayerRoute, clearFilter: model.clearPrayerFilter, restingOpen: $restingOpen) { sheet = $0 }
                    .frame(width: geometry.size.width)
            }
        }
        #if os(iOS)
        .modifier(PrayerCommandFocus())
        #endif
        .background(Theme.deskStyle)
        .navigationTitle("Prayer")
        #if os(macOS) && !PUBLIC_EDITION
        // What the window's toolbar held (decision 118: no toolbar row), at the page's top right.
        .overlay(alignment: .topTrailing) {
            Button("Import Ebenezer…") { reviewingImport = true }
                .buttonStyle(.borderless).font(.callout)
                .padding(.top, 10).padding(.trailing, 16)
        }
        #endif
        .modifier(PrayerPresentationLoader())
        .sheet(item: $sheet) { PrayerSheet(target: $0) }
        .sheet(item: Binding(get: { model.prayerReminderDigest }, set: { model.prayerReminderDigest = $0 })) { PrayerReminderDigestView(on: $0.on) }
        .modifier(PrayerLinkPresenter())
        #if os(macOS) && !PUBLIC_EDITION
        .sheet(isPresented: $reviewingImport) { PrayerImportReviewView() }
        #endif
    }
}
struct PrayerPageContent: View {
    @Environment(AppModel.self) private var model
    var width: CGFloat
    var snapshot: Prayers.Presentation?
    var route: PrayerRoute? = nil
    var clearFilter: () -> Void = {}
    @Binding var restingOpen: Bool
    var present: (PrayerSheetTarget) -> Void
    @SceneStorage("prayerSelectedRequest") private var selected = ""
    @AppStorage("prayerIntroductionDismissed", store: AppModel.viewDefaults) private var introduced = false
    @State private var filter = PrayerUI.Filter()
    @State private var data = PrayerUI.Data()
    @State private var problem: String?
    @State private var multi = Set<String>()
    /// Choosing requests for Review changes… and Selected export…; otherwise each row's check is Prayed today.
    @State private var selecting = false
    @State private var groupPeople = true
    @State private var collapsed = Set<String>()
    @State private var searchFocused = false
    @State private var pendingPrayer: PrayerItem?
    /// The list's keys act only while the list itself has focus (W1-08): letters typed in an editor
    /// opened from a row never reach them.
    @FocusState private var listFocused: Bool
    var body: some View {
        let inner = max(0, min(width, 1200) - 40)
        let chosen = items
        let notesOut = StudyActions.notePrayersOutsideRotation(chosen, route: resolvedRoute)
        let picked = multi.isEmpty ? [] : chosen.filter { multi.contains($0.id) }
        VStack(alignment: .leading, spacing: 22) {
            ViewThatFits(in: .horizontal) {
                HStack { heading; Spacer(); more; add }
                VStack(alignment: .leading, spacing: 12) { heading; HStack { add; more } }
            }
            PrayerLoadRecovery()
            if !introduced { introduction }
            if let route {
                Text("Prayer for " + (route.personName ?? "someone")).font(Theme.zoneTitle).accessibilityIdentifier("prayer-person-filter")
                Button("Clear filter", action: clearFilter).buttonStyle(.pill).accessibilityIdentifier("prayer-clear-filter")
            }
            PrayerHandCard(route: route)
            PrayerFilterControls(filter: $filter, people: snapshot?.people.filter(\.fromRequests) ?? [], groupPeople: $groupPeople, focusSearch: $searchFocused)
            if !multi.isEmpty {
                FlowLayout(spacing: 8) {
                    Text("\(picked.count) selected").font(Theme.label)
                    Button("Review changes…") { present(.bulk(picked)) }
                    Button("Selected export…") { present(.export(picked)) }
                    Button("Clear selection") { multi.removeAll() }
                }
            }
            if let problem {
                Text("Couldn’t read all Prayer data: " + problem).foregroundStyle(Theme.muted)
                Button("Retry", action: load)
            } else if snapshot == nil {
                ProgressView("Opening saved prayers…")
                if let error = model.problem { Text(error); Button("Retry") { model.loadPrayerPresentation(at: model.prayerClockDate(.now)); load() } }
            } else {
                PrayersFromNotesSection(route: route, presentedItems: notesOut)
                columns(inner, chosen: chosen, noteItems: notesOut)
            }
        }
        .padding(20).frame(maxWidth: 1200, alignment: .leading).frame(maxWidth: .infinity)
        .task(id: "\(model.pulse.prayerRevision)/\(model.pulse.dayRevision)") { load() }
        .onChange(of: filter) { multi.removeAll() }
        .onChange(of: resolvedRoute?.reloadIdentity, initial: true) {
            multi.removeAll()
            if let uid = resolvedRoute?.requestUID { selected = uid }
            // the task tracker's Add a Request: the form opens once, for the named person.
            if let route, route.opensAdd, route.confirmedPerson != nil {
                model.prayerRoute?.opensAdd = false
                // After the name sheet (or a cold launch's first draw) has finished, so the
                // form isn't dropped by a sheet still dismissing.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    present(.add)
                }
            }
        }
        .confirmationDialog("Record prayer today for “\(pendingPrayer?.title ?? "")”?", isPresented: Binding(get: { pendingPrayer != nil }, set: { if !$0 { pendingPrayer = nil } }), titleVisibility: .visible) {
            if let item = pendingPrayer { Button("Prayed today") { do { try model.actions.setPrayed(true, prayerUID: item.id, on: model.actions.prayerDay(at: model.prayerClockDate(.now)).key); model.changed(); pendingPrayer = nil } catch { problem = error.localizedDescription } } }
        }
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Prayer").font(Theme.display(34)).foregroundStyle(Theme.ink)
            Text("Bring these before God. Keep the answers here.").font(.study(15)).foregroundStyle(Theme.muted)
        }
    }
    private var add: some View { Button { present(.add) } label: { Label("Add a request", systemImage: "plus") }.buttonStyle(.prominentPill).accessibilityIdentifier("prayer-add") }
    /// Everything else on the page, in one menu (lane prayer-plain, W1-19): the Pray for card is where
    /// today's requests are reviewed and ticked Prayed, with its own Start a short session and settings.
    private var more: some View {
        Menu {
            Button("History") { present(.history) }
            Button("Person prayer cards") { present(.people) }
            Button("Add to today’s session") { present(.addSession) }
            Button("Week preview") { present(.forecast) }
            Button("Unfinished drafts") { present(.drafts) }
            Button("Paste requests") { present(.paste) }
            Button("Guided starters") { present(.guidance) }
            Button("Retention review") { present(.retention) }
            #if !PUBLIC_EDITION
            Divider()
            // Read Together's People agreements live here, not in the reader (W1-54, D13).
            Button("Continue reading together…") { model.beginSharedReadingFromPrayer() }
            #endif
        } label: {
            Label("More prayer tools", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.accent)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More prayer tools")
        .accessibilityIdentifier("prayer-more")
    }
    private var introduction: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How Prayer works").font(Theme.zoneTitle)
            Text("Add a request for someone, yourself or a topic. Pray for shows a few requests each day and stays the same all day; tick one when you’ve prayed for it. Answers stay here with their stories.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8) {
                Button("Add a request") { present(.add) }
                Button("Open history") { present(.history) }
                Button("Import existing prayers…") { present(.importHelp) }
                Button("Dismiss introduction") { introduced = true }
            }
        }.studyCard(.prayer)
    }
    private var routed: Prayers.Presentation? { snapshot?.filtered(for: route) }
    private var resolvedRoute: PrayerRoute? { snapshot?.resolvedRoute(route) ?? route }
    private var items: [PrayerItem] {
        let all = filter.status == "removed" ? data.removed.filter {
            (resolvedRoute == nil || resolvedRoute?.matches(prayerUID: $0.id, personUID: $0.details?.personUID) == true)
                && (model.pulse.surfaces.focusCategory == nil || $0.details?.category == model.pulse.surfaces.focusCategory)
        } : routed?.items ?? []
        return data.selected(all, filter: filter)
    }
    private var noteItems: [PrayerItem] { StudyActions.notePrayersOutsideRotation(items, route: resolvedRoute) }
    private var selectedItems: [PrayerItem] { items.filter { multi.contains($0.id) } }
    private func columns(_ width: CGFloat, chosen: [PrayerItem], noteItems: [PrayerItem]) -> AnyView {
        let filtered = filtered(chosen)
        if width >= 780 && filter.status == "all" {
            return AnyView(HStack(alignment: .top, spacing: 24) {
                requests(chosen: chosen, noteItems: noteItems).frame(maxWidth: .infinity)
                PrayerWall(snapshot: filtered, present: show).frame(width: min(380, width * 0.38))
            })
        }
        return AnyView(VStack(alignment: .leading, spacing: 24) {
            requests(chosen: chosen, noteItems: noteItems)
            if filter.status == "all" { PrayerWall(snapshot: filtered, present: show) }
        })
    }
    private func filtered(_ chosen: [PrayerItem]) -> Prayers.Presentation? {
        guard var value = routed else { return nil }
        let chosenIDs = Set(chosen.map(\.id))
        let anniversaries = value.anniversaries.filter { chosenIDs.contains($0.id) }
        value.items = chosen
        value.anniversaries = anniversaries
        return value
    }

    private func requests(chosen: [PrayerItem], noteItems: [PrayerItem]) -> some View {
        let outsideRotation = Set(noteItems.map(\.id))
        let listed = (filter.status == "all" ? chosen.filter { !$0.isAnswered } : chosen)
            .filter { !outsideRotation.contains($0.id) }
        let active = listed.filter { !$0.isResting }
        let resting = listed.filter(\.isResting)
        return LazyVStack(alignment: .leading, spacing: 14) {
            ZoneHeading(filter.status == "removed" ? "Prayer Trash" : "Requests", kind: .prayer)
            Button(selecting ? "Done selecting" : "Select requests…") { selecting.toggle(); if !selecting { multi.removeAll() } }
                .buttonStyle(.pill).accessibilityIdentifier("prayer-select-requests")
            if listed.isEmpty {
                // w1-frontdoor: the empty list's sentence; its button is the head's Add a request beside it.
                Text(filter.isEmpty && route == nil ? FrontDoor.EmptyPage.prayer.why : "No requests match these filters.").font(.study(15)).foregroundStyle(Theme.muted)
                if !filter.isEmpty { Button("Clear filters") { filter = .init() } }
            }
            #if os(macOS)
            Text("List keys: ↑/↓ select · Return detail · E edit · P prayer confirmation · / search. Keys operate only while the list has focus.").font(.caption).foregroundStyle(Theme.muted)
            #endif
            groups(active)
            if !resting.isEmpty {
                DisclosureGroup("Resting — daily rotation paused", isExpanded: $restingOpen) { groups(resting).padding(.top, 10) }
            }
        }
        .focusable()
        .focused($listFocused)
        .onKeyPress(keys: [.downArrow, .upArrow, .return, "e", "p", "/"]) { press in listKey(press.key) }
    }
    private func groups(_ requests: [PrayerItem]) -> some View {
        let sections = groupPeople ? PrayerUI.groups(requests) : [PrayerUI.Group(id: "all", title: "All requests", items: requests)]
        return ForEach(sections) { section in
            LazyVStack(alignment: .leading, spacing: 10) {
                if groupPeople {
                    Button { if collapsed.contains(section.id) { collapsed.remove(section.id) } else { collapsed.insert(section.id) } } label: {
                        Label(section.title, systemImage: collapsed.contains(section.id) ? "chevron.right" : "chevron.down").font(Theme.zoneTitle)
                    }.buttonStyle(.plain)
                }
                if !collapsed.contains(section.id) || !groupPeople {
                    ForEach(section.items) { item in
                        HStack(alignment: .top, spacing: 8) {
                            if selecting {
                                Toggle("Select \(item.title)", isOn: Binding(get: { multi.contains(item.id) }, set: { if $0 { multi.insert(item.id) } else { multi.remove(item.id) } })).labelsHidden().toggleStyle(.checkboxCompat)
                            } else if !item.isRemoved, let day = snapshot?.day, !day.isEmpty {
                                PrayedTodayCheck(item: item, day: day, prayed: data.hasPrayerEvidence(item.id, on: day))
                            }
                            PrayerRequestRow(item: item, latest: snapshot?.latestUpdates[item.id], conflicted: data.heads[item.id, default: []].count > 1, present: { target in selected = item.id; show(target) })
                                .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).stroke(selected == item.id ? ContentKind.prayer.color : .clear))
                                .onTapGesture { selected = item.id; listFocused = true }
                        }
                    }
                }
            }
        }
    }
    private func show(_ target: PrayerSheetTarget) {
        #if os(macOS)
        if case .detail(let item) = target { selected = item.id; return }
        #endif
        present(target)
    }
    private func listKey(_ key: KeyEquivalent) -> KeyPress.Result {
        let current = items.first { $0.id == selected }
        guard let action = PrayerUI.listKey(key.character, listFocused: listFocused, hasSelection: current != nil, canEdit: current?.details != nil) else { return .ignored }
        switch action {
        case .next: navigate(1)
        case .previous: navigate(-1)
        case .detail: if let current { show(.detail(current)) }
        case .edit: if let current { present(.edit(current)) }
        case .prayed: pendingPrayer = current
        case .search: searchFocused = true
        }
        return .handled
    }
    private func navigate(_ offset: Int) { selected = PrayerUI.nextSelection(items.map(\.id), current: selected, offset: offset) ?? selected }
    private func load() { do { data = try model.prayerUIKept(); problem = nil } catch { problem = error.localizedDescription } }
}
