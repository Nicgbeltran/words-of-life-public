import SwiftUI

// The front door's views (lane w1-frontdoor; the rules are Model/FrontDoor.swift's): the panel of
// six roles, the studies offered above the chapter, Today's one full-size offer at its top, the
// reading plan offer, the iPhone's Today's reading button, and an empty page's sentence and button.

/// "What are you here to do?": six roles in a grid where there's room, a list at compact width,
/// chosen from the width offered (ViewThatFits, never a measured width fed back into the layout).
/// Its foot keeps Try one verse in reach (the iPhone has no Help menu).
struct FrontDoorPanel: View {
    @Environment(AppModel.self) private var model
    var dismissLabel: String
    var dismiss: () -> Void

    static let cardWidth: CGFloat = 230

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("What are you here to do?").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(dismissLabel, action: dismiss).buttonStyle(.bordered).controlSize(.small)
                    .accessibilityIdentifier("frontDoor.dismiss")
            }
            // Joined through AnyView: three arrangements of six cards made a deep view type (the
            // 1 MB Release stack rule, native/AGENTS.md).
            ViewThatFits(in: .horizontal) {
                AnyView(grid(columns: 3))
                AnyView(grid(columns: 2))
                AnyView(list)
            }
            Button { model.startWalkthrough() } label: {
                Text("New to the app? Try one verse (seven short steps).").font(Theme.small)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.accent)
            .accessibilityIdentifier("frontDoor.tryOneVerse")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent.opacity(0.22)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("frontDoor")
    }

    private func grid(columns: Int) -> some View {
        let roles = FrontDoor.Role.allCases
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: roles.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(roles[start..<min(start + columns, roles.count)]) { role in
                        // An ideal width of its own: ViewThatFits asks each arrangement its ideal size,
                        // and a card's ideal was its detail on one line, so even a wide page fell to the list.
                        card(role).frame(minWidth: Self.cardWidth, idealWidth: Self.cardWidth, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
        // Its own ideal height: the cards' maxHeight only evens a row, and without this each row
        // grew to a third of the reader's height (seen on the iPad, 2026-11-28).
        .fixedSize(horizontal: false, vertical: true)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(FrontDoor.Role.allCases) { role in card(role).frame(maxWidth: .infinity, alignment: .leading) }
        }
        // Its own ideal height too, as the grid: in a slim tile the list is chosen, and the reader's
        // tips sit in a column of fixed height, so the cards' maxHeight stretched them to fill it.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ role: FrontDoor.Role) -> some View {
        Button { model.chooseRole(role) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: role.symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.accent)
                    .frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(role.title).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(role.detail).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.page))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.rule, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(role.title)
        .accessibilityHint(role.detail)
        .accessibilityIdentifier("frontDoor.\(role.rawValue)")
    }
}

/// The front door above the iPhone's chapter (w1-wave review, the walk's finding 1): the panel was
/// 531 points fixed over a page that doesn't scroll it away, leaving the chapter a strip. One line
/// here; the six roles in a sheet, which a choice or Done closes.
struct FrontDoorPhoneRow: View {
    @Environment(AppModel.self) private var model
    var dismiss: () -> Void
    @State private var showing = false

    var body: some View {
        HStack(spacing: 8) {
            Button { showing = true } label: {
                Label("What are you here to do?", systemImage: "signpost.right")
                    .font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("frontDoor.open")
            Button("Not now", action: dismiss).buttonStyle(.bordered).controlSize(.small)
                .accessibilityIdentifier("frontDoor.dismiss")
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent.opacity(0.22)))
        .sheet(isPresented: $showing) {
            NavigationStack {
                ScrollView {
                    FrontDoorPanel(dismissLabel: "Not now") { showing = false; dismiss() }.padding(16)
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } } }
            }
            .presentationDetents([.large])
        }
        // A role chosen in the sheet (its card calls chooseRole, which marks the front door done) closes it.
        .onChange(of: model.frontDoor.offer != nil) { if model.frontDoor.offer != nil { showing = false } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("frontDoor.row")
    }
}

/// A role's guided studies, offered above the chapter (the one way the front door offers a study
/// by ID): how to choose the passage, Start for each study in this version, and Not now. A study
/// not in this version says so and starts nothing.
struct StudyOfferCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let offer = model.frontDoor.offer {
            let available = model.offeredStudies()
            #if os(macOS)
            let mac = true
            #else
            let mac = false
            #endif
            VStack(alignment: .leading, spacing: 8) {
                Label { Text(offer.role.title).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink) } icon: {
                    Image(systemName: offer.role.symbol).foregroundStyle(Theme.accent)
                }
                Text(FrontDoor.offerWords(offer, available: available, mac: mac))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("frontDoor.offer.words")
                FlowLayout(spacing: 8) {
                    ForEach(Array(available.enumerated()), id: \.offset) { _, study in
                        if case .ready(let method) = study {
                            Button("Start \(method.title)") { model.startOfferedStudy(method.id) }
                                .buttonStyle(.borderedProminent).tint(Theme.accent)
                                .accessibilityIdentifier("frontDoor.offer.start")
                        }
                    }
                    // w1-wave: the role's own pages, beside its studies (nothing written until a New there).
                    ForEach(offer.role.pages) { page in
                        Button(page.title(book: model.frontDoorBook)) { model.openRolePage(page) }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("frontDoor.offer.page.\(page.rawValue)")
                    }
                    Button("Not now") { model.frontDoor.offer = nil }.buttonStyle(.bordered)
                        .accessibilityIdentifier("frontDoor.offer.notNow")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.09)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent.opacity(0.25)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("frontDoor.offer")
        }
    }
}

/// Today's top (CROSS-LANE `TodayOfferSlot`): the iPhone's Today's reading, then at most one
/// full-size offer (Review Sunday's sermon, the front door in full for a newcomer, the reading
/// plan offer), then, unless the front door is that offer, the quiet line that opens it in place.
struct TodayOfferSlot: View {
    @Environment(AppModel.self) private var model
    /// w1-wave (the merger): whether lane launch-sermon's "After Sunday's sermon" applies, by the
    /// card's own check (`sermonReviewOffer`), read at its turn after any change (never in the body:
    /// it fetches the six days' sermons), as the card itself reads it.
    @State private var sermonReview = false

    var body: some View {
        let hints = Hints.shared
        let top = model.todayTopOffer(sermonReview: sermonReview)
        VStack(alignment: .leading, spacing: 12) {
            if Device.isPhone { TodaysReadingButton() }
            switch top {
            case .sermonReview: SermonReviewCard()
            case .frontDoor: FrontDoorPanel(dismissLabel: "Not now") { hints.done(.frontDoorToday) }
            case .planOffer: PlanOffer()
            case nil: EmptyView()
            }
            if top != .frontDoor {
                if model.frontDoor.panelOpen {
                    FrontDoorPanel(dismissLabel: "Close") { model.frontDoor.panelOpen = false }
                } else {
                    Button { model.frontDoor.panelOpen = true } label: {
                        Label("What are you here to do?", systemImage: "signpost.right")
                    }
                    .buttonStyle(.borderless)
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("frontDoor.open")
                }
            }
        }
        // Today may be the first page a study shows: a study with notes isn't a newcomer's.
        .onAppear { hints.settle(established: !model.lookup().words.isEmpty) }
        // Its Not now (this device's list) changes no revision, so its count is in the key too.
        .frontTask(id: "sermon-review-slot \(model.revision) \(model.today) \(model.reviewDismissed.count)") {
            sermonReview = model.sermonReviewOffer() != nil
        }
    }
}

/// The iPhone's one way into the day's reading: "Today's reading · Romans 9".
struct TodaysReadingButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.revision
        let place = model.todaysReadingPlace
        Button { model.openTodaysReading() } label: {
            Label(FrontDoor.todaysReadingTitle(place), systemImage: "book")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(ContentKind.reading.color)
        .controlSize(.large)
        .accessibilityIdentifier("today.todaysReading")
    }
}

/// The reading plan offer at Today's top, while no plan runs: three plain plans, More plans… (the
/// reading card's own menu, PlanStartMenuItems), and Not now. While it shows, the reading card's
/// Start a plan stays hidden (one button for one action on a screen).
struct PlanOffer: View {
    @Environment(AppModel.self) private var model
    @State private var choosingBooks = false
    @State private var choosingDayByDay = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Read through with a plan?", systemImage: ContentKind.reading.symbol)
                .font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
            Text("A plan gives each day's chapters. A missed day takes nothing away; the next ones are a little longer.")
                .font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8) {
                ForEach(FrontDoor.offeredPlans, id: \.self) { kind in
                    if let plan = Daily.planKinds.first(where: { $0.kind == kind }) {
                        Button(plan.label) { model.save { try model.actions.startPlan(kind: plan.kind, books: model.books, today: model.today) } }
                            .buttonStyle(.pill(.reading))
                            .accessibilityIdentifier("planOffer.\(kind)")
                    }
                }
                Menu("More plans…") { PlanStartMenuItems(choosingBooks: $choosingBooks, choosingDayByDay: $choosingDayByDay) }
                    .fixedSize()
                    .accessibilityIdentifier("planOffer.more")
                Button("Not now") { Hints.shared.done(.planOffer) }.buttonStyle(.bordered).controlSize(.small)
                    .accessibilityIdentifier("planOffer.notNow")
            }
        }
        .studyCard(.reading, padding: 14)
        .modifier(PlanStartSheets(choosingBooks: $choosingBooks, choosingDayByDay: $choosingDayByDay))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("planOffer")
    }
}

/// An empty page's one sentence of why and its one button (S5).
struct EmptyPageHint: View {
    let page: FrontDoor.EmptyPage
    /// Its button; nil where the page already shows that action beside it (Prayer's head).
    var action: (() -> Void)?

    init(_ page: FrontDoor.EmptyPage, action: (() -> Void)? = nil) {
        self.page = page
        self.action = action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(page.why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let action {
                Button(page.action, action: action).buttonStyle(.bordered).tint(Theme.accent).controlSize(.small)
                    .accessibilityIdentifier("emptyPage.action")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("emptyPage")
    }
}
