import SwiftUI

/// Optional response in the reader and study desk, without enrollment, task creation or scores.
struct StudyMethodControls: View {
    @Environment(AppModel.self) private var model
    @State private var response: ResponseTarget?
    @State private var preparing = false
    @State private var walkthroughAnchor: Anchor?
    @State private var loadedAnchorIdentity: WalkthroughAnchorIdentity?
    var walkthroughStep: Walkthrough.Step? = nil
    // (The condensed Mac head's hands-icon menu, `asMenu`, is the head's Study tools since lane
    // w1-studies: `StudyToolsMenu(style: .head)`.)

    struct ResponseTarget: Identifiable {
        var purpose: QuestionPurpose
        var anchor: Anchor
        var id: String { purpose.rawValue }
    }

    var body: some View {
        row
        .sheet(item: $response) { StudyResponseSheet(anchor: $0.anchor, purpose: $0.purpose) }
        .sheet(isPresented: $preparing) { SundayPreparationSheet() }
        .task(id: anchorIdentity) {
            if let walk = model.walkthrough, let place = walk.place, let verse = walk.verse,
               let chapter = model.library.chapter(place.book, place.chapter) {
                walkthroughAnchor = try? StudyActions.anchor(in: chapter, start: verse, end: verse)
            } else { walkthroughAnchor = nil }
            loadedAnchorIdentity = anchorIdentity
        }
    }

    private var row: some View {
        FlowLayout(spacing: 8) {
            if walkthroughStep == nil || walkthroughStep == .respond {
                Button("Respond in prayer…") { open(.prayer) }
                    .disabled(responseAnchor == nil).accessibilityIdentifier("studyRespondInPrayer")
            }
            if walkthroughStep == nil || walkthroughStep == .practice {
                Button("Carry into practice…") { open(.action) }
                    .disabled(responseAnchor == nil).accessibilityIdentifier("studyCarryIntoPractice")
            }
            if walkthroughStep == nil {
                Button("Prepare for Sunday…") { preparing = true }.accessibilityIdentifier("studyPrepareSunday")
            }
        }
        .font(.caption).buttonStyle(.borderless)
    }

    private var responseAnchor: Anchor? {
        if walkthroughStep != nil, model.walkthrough?.place != nil, model.walkthrough?.verse != nil {
            return loadedAnchorIdentity == anchorIdentity ? walkthroughAnchor : nil
        }
        return model.selectedAnchor()
    }

    private var anchorIdentity: WalkthroughAnchorIdentity {
        WalkthroughAnchorIdentity(place: model.walkthrough?.place, verse: model.walkthrough?.verse,
                                  library: ObjectIdentifier(model.library), revision: model.revision)
    }

    private struct WalkthroughAnchorIdentity: Equatable {
        let place: AppModel.Location?
        let verse: Int?
        let library: ObjectIdentifier
        let revision: Int
    }

    private func open(_ purpose: QuestionPurpose) {
        if let anchor = responseAnchor { response = .init(purpose: purpose, anchor: anchor) }
    }
}

struct StudyResponseSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let anchor: Anchor
    let purpose: QuestionPurpose
    var recovered: PrayerUIDraft? = nil
    @State private var words = ""
    @State private var draft = PrayerUIDraft(kind: "study-response")
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var ready = false
    @State private var applied = false
    @State private var recoveryReady = false
    @State private var problem: String?

    var body: some View {
        PrayerEditorFrame(title: purpose == .prayer ? "Respond in prayer" : "Carry into practice",
                          dirty: !words.isEmpty || recovered != nil, problem: problem,
                          saveTitle: "Save response", canSave: ready && lease != nil && !applied && !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          save: save, discard: discard, keepDraft: { keep(flush: true); return recoveryReady },
                          retryRecovery: ready && lease != nil ? nil : prepare) {
            Text(anchor.reference).font(.caption)
            Text(purpose == .prayer ? "An optional prayer response, saved with this passage. It is not a record of praying or enrollment in daily rotation."
                 : "An optional practical response, saved with this passage. It does not create or complete a task in the task tracker.")
                .font(.caption).foregroundStyle(Theme.muted)
            TextEditor(text: $words).frame(minHeight: 130).accessibilityIdentifier("study-response-writing")
            Text("Unfinished writing is kept here and as an encrypted draft for iCloud sync. Resume from Prayer’s unfinished writing.").font(.caption).foregroundStyle(Theme.muted)
        }.onAppear(perform: prepare)
            .onChange(of: words) { keep() }
            .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
            .onDisappear { keep(flush: true); lease = nil }
    }
    private func prepare() {
        guard !ready else { return }
        do {
            if let recovered {
                let opened = try PrayerPeopleWritingDrafts.recover(recovered, store: .init(folder: Store.folder))
                let response = try PrayerPeopleWritingDrafts.response(opened.draft)
                guard response.anchor == anchor, response.purpose == purpose else { throw CocoaError(.fileReadCorruptFile) }
                draft = opened.draft; words = response.words; lease = opened.lease
            } else { lease = try PrayerUIDraftLease(store: .init(folder: Store.folder), id: draft.id) }
            ready = true; problem = nil
        } catch { problem = error.localizedDescription }
    }
    private func snapshot() throws {
        draft.fields["review"] = try PrayerSchema.json(PrayerPeopleWritingDrafts.Response(anchor: anchor, purpose: purpose, words: words))
        draft.fields["words"] = words; draft.fields["title"] = anchor.reference; draft.at = .now
    }
    private func keep(flush: Bool = false) {
        guard ready, lease != nil, !applied, !words.isEmpty || recovered != nil || autosave.hasWriting else { return }
        do {
            try snapshot()
            try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush,
                              changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription })
            recoveryReady = true
        } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func save() {
        guard ready, lease != nil, !applied else { return }
        do {
            try snapshot()
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                _ = try model.actions.applyStudyResponseDraft(draft, library: model.library, shelf: model.shelf)
            }
            applied = true; model.changed(); model.advanceWalkthrough()
            try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
    private func discard() throws {
        guard ready, lease != nil else { throw CocoaError(.fileWriteNoPermission) }
        try snapshot()
        try autosave.finish(draft, actions: model.actions, disposition: "dismissed")
        applied = true
        try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed()
    }
}


/// Study tools, the one menu (the plain study walkthrough's finding 8, 2026-10-16; in the reader head on
/// every device since lane w1-studies, S18): Back to the study (while one is under way), Respond in
/// prayer, Carry into practice, Prepare for Sunday, Start a study (every method, under headings) and
/// Saved studies. Its items keep their accessibility identifiers (studyRespondInPrayer,
/// workflow.start, workflow.saved…).
/// - `.head`: a button in the reader head (the iPad's tools, the iPhone's condensed head before ⋯, a
///   condensed Mac head).
/// - `.row`: the row under a wide Mac page's head (once the Respond row).
/// - `.column`: the capsule in the study column's head, only where the column stands alone
///   (`columnsCollapsed`: the iPhone's Notes tab, a compact iPad window), the head not beside it.
/// The items are child views behind `AnyView` (the 1 MB Release stack); the head's label reads
/// nothing from the store.
struct StudyToolsMenu: View {
    enum Style { case column, head, row }
    var style: Style = .column
    @Environment(AppModel.self) private var model
    @Environment(\.columnsCollapsed) private var collapsed
    @State private var response: StudyMethodControls.ResponseTarget?
    @State private var preparing = false
    @State private var savedStudies = false

    var body: some View {
        Group {
            switch style {
            case .row: AnyView(StudyToolsRow(actions: actions))
            case .head, .column: AnyView(menu)
            }
        }
        .sheet(item: $response) { StudyResponseSheet(anchor: $0.anchor, purpose: $0.purpose) }
        .sheet(isPresented: $preparing) { SundayPreparationSheet() }
        .sheet(isPresented: $savedStudies) { StudyWorkflowLibrary() }
    }

    private var actions: StudyToolsActions {
        StudyToolsActions(respond: { purpose in
            if let anchor = model.selectedAnchor() { response = .init(purpose: purpose, anchor: anchor) }
        }, prepare: { preparing = true }, saved: { savedStudies = true })
    }

    private var menu: some View {
        Menu { AnyView(StudyToolsItems(actions: actions)) } label: { label }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Respond in prayer, carry into practice, prepare for Sunday, or start or open a study")
            .accessibilityLabel("Study tools")
            // One "studyTools" on screen: the head's where the head stands beside the column, the
            // column's where the column stands alone (the iPhone, a compact iPad window).
            .accessibilityIdentifier(style == .head && collapsed ? "reader.studyTools" : "studyTools")
    }

    @ViewBuilder private var label: some View {
        if style == .head {
            // The head's other buttons' look (accent, an icon, its name with Button names where it fits).
            ToolbarFace(name: "Study tools", icon: "list.bullet.rectangle")
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                #else
                .frame(minWidth: 24, minHeight: 24)
                #endif
                .foregroundStyle(Theme.accent)
                .contentShape(Rectangle())
        } else {
            HStack(spacing: 4) {
                Image(systemName: "list.bullet.rectangle")
                Text("Study tools")
            }
            .font(Theme.small.weight(.medium))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Capsule().fill(Theme.card))
            .overlay(Capsule().strokeBorder(Theme.rule, lineWidth: 0.75))
            #if os(iOS)
            // A finger's target round the capsule, the capsule drawn as on the Mac.
            .frame(minWidth: 44, minHeight: 44)
            #endif
            .contentShape(Rectangle())
        }
    }
}

/// What Study tools' items do that needs the menu's own sheets.
struct StudyToolsActions {
    let respond: (QuestionPurpose) -> Void
    let prepare: () -> Void
    let saved: () -> Void
}

/// Study tools' items, read when the menu is: the selection (Respond needs verses), the study under
/// way and the methods (StudyMethodItems).
struct StudyToolsItems: View {
    @Environment(AppModel.self) private var model
    let actions: StudyToolsActions

    var body: some View {
        let _ = model.revision
        let anchor = model.selectedAnchor()
        let running = model.workflowUnderWay
        // A study under way has its own panel in the study column: this is the way back to its step
        // from whatever a step's tool opened (lane w1-studies).
        if let running {
            Button(StudyWorkflows.backLabel(running)) { model.resumeWorkflow(running) }
                .accessibilityIdentifier("workflow.back")
            Divider()
        }
        Button("Respond in prayer…") { actions.respond(.prayer) }
            .disabled(anchor == nil).accessibilityIdentifier("studyRespondInPrayer")
        Button("Carry into practice…") { actions.respond(.action) }
            .disabled(anchor == nil).accessibilityIdentifier("studyCarryIntoPractice")
        Button("Prepare for Sunday…") { actions.prepare() }.accessibilityIdentifier("studyPrepareSunday")
        // w1-wave (the merger, CROSS-LANE › Entry points): the preacher's page, under the listener's.
        Button("Prepare a sermon…") { model.prepareSermon() }.accessibilityIdentifier("sermonPrep.prepare")
        Divider()
        // A new study waits for the one under way.
        if running == nil {
            Menu("Start a study") { AnyView(StudyMethodItems()) }
                .accessibilityIdentifier("workflow.start")
        }
        Button("Saved studies…") { actions.saved() }.accessibilityIdentifier("workflow.saved")
        // w1-wave: the role pages (the iPad's and iPhone's way in; the Mac's Study menu has each too).
        Button("Group lessons…") { model.openLessons() }.accessibilityIdentifier("lessons.open")
        // w1-wave review: the writer's pages, here on every device while their sidebar rows wait for a first one.
        Button("Sermon preparations…") { model.showSermonPreparations() }.accessibilityIdentifier("sermonPreps.open")
        Button("Manuscripts…") { model.showManuscripts() }.accessibilityIdentifier("manuscripts.open")
        Button(StudyToolsItems.bookOverviewTitle(model.location.book)) { model.openBookOverview(model.location.book) }
            .accessibilityIdentifier("bookOverview.open")
        Button("Doctrine…") { model.openRolePage(library: .doctrine("")) }.accessibilityIdentifier("doctrine.open")
    }

    /// "Romans · Book Overview": the tab's own title (CROSS-LANE › Names).
    static func bookOverviewTitle(_ book: String) -> String { "\(book) · \(BookOverviewPart.overview.name)" }
}

/// Every method, under Start a study's headings (`StudyWorkflows.groups`, then Your methods).
struct StudyMethodItems: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.revision
        ForEach(StudyWorkflows.grouped(model.actions.workflowMethods()), id: \.title) { group in
            Section(group.title) {
                ForEach(group.methods) { method in
                    Button(method.title) { model.beginWorkflow(method) }
                        .accessibilityIdentifier("workflow.begin." + method.id)
                }
            }
        }
    }
}

/// The row under a wide Mac page's head: Back to the study while one is under way, the three, Start
/// a study ▾ and Saved studies… (lane w1-studies; once the three-button Respond row).
private struct StudyToolsRow: View {
    @Environment(AppModel.self) private var model
    let actions: StudyToolsActions

    var body: some View {
        let _ = model.revision
        let anchor = model.selectedAnchor()
        let running = model.workflowUnderWay
        FlowLayout(spacing: 8) {
            if let running {
                Button(StudyWorkflows.backLabel(running)) { model.resumeWorkflow(running) }
                    .accessibilityIdentifier("workflow.back")
            }
            Button("Respond in prayer…") { actions.respond(.prayer) }
                .disabled(anchor == nil).accessibilityIdentifier("studyRespondInPrayer")
            Button("Carry into practice…") { actions.respond(.action) }
                .disabled(anchor == nil).accessibilityIdentifier("studyCarryIntoPractice")
            Button("Prepare for Sunday…") { actions.prepare() }.accessibilityIdentifier("studyPrepareSunday")
            if running == nil {
                Menu("Start a study") { AnyView(StudyMethodItems()) }
                    .menuStyle(.button).fixedSize()
                    .accessibilityIdentifier("workflow.start")
            }
            Button("Saved studies…") { actions.saved() }.accessibilityIdentifier("workflow.saved")
        }
        .font(.caption).buttonStyle(.borderless)
        .accessibilityElement(children: .contain).accessibilityIdentifier("studyToolsRow")
    }
}
