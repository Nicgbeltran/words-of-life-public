import SwiftData
import SwiftUI

// Moving between the Mac and the iPad (docs/native-plan.md, lane E): the offers to continue
// unfinished work and reading places, the study's sync in honest words, the readiness page, the
// first-run reader, Recent across devices, and the menus for pen sets and study arrangements.
// The logic is in Model (UnfinishedWork, ReadingAcrossDevices, SyncLedger, Readiness, StudySetups).

/// Over the top of the reader: unfinished work from another device to continue, else where another
/// device was reading. One at a time, never moving the reader by itself.
struct AcrossDevicesBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// A place offer stays until it's answered or stops being true (this device reads elsewhere).
    @State private var place: PassageVisit?
    /// A sermon another device was in takes the place card's turn (SermonResume.swift), on the same terms.
    @State private var sermon: SermonVisit?

    var body: some View {
        Group {
            if model.pulse.surfaces.suppressPrompts { EmptyView() }
            else if let work = model.workOffers().first {
                WorkOfferCard(record: work, more: model.workOffers().count - 1)
            } else if let sermon, sermon.modelContext != nil, model.sermonResumeOffer(ignoringWindow: true)?.uid == sermon.uid {
                SermonResumeCard(visit: sermon)
            } else if let place, place.modelContext != nil, model.placeOffer(ignoringWindow: true)?.uid == place.uid {
                PlaceOfferCard(visit: place)
            }
        }
        .task(id: "\(model.revision) \(model.continuityRevision) \(scenePhase == .active)") {
            if sermon == nil || model.sermonResumeOffer(ignoringWindow: true)?.uid != sermon?.uid { sermon = model.sermonResumeOffer() }
            if place == nil || model.placeOffer(ignoringWindow: true)?.uid != place?.uid { place = model.placeOffer() }
        }
    }
}

private struct OfferCard<Buttons: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        if Device.isPhone {
            // The iPhone: one row over every tab, its words one line each (docs/lanes/iphone-shell.md).
            HStack(spacing: 10) {
                text.lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 6) { buttons }.fixedSize().controlSize(.small)
            }
            .studyCard(.reading, padding: 8)
            .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 2)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    text
                    Spacer(minLength: 8)
                    HStack(spacing: 8) { buttons }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    text
                    HStack(spacing: 8) { buttons }
                }
            }
            // A card on the window's colour, above the page, its edge in the reading gold (decision 80).
            .studyCard(.reading, padding: 12)
            .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 4)
        }
    }

    private var text: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(ContentKind.reading.color)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ContentKind.reading.wash))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.cardTitle).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: !Device.isPhone)
                Text(detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(Device.isPhone ? 1 : 2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Continue the note you started on the iPad".
struct WorkOfferCard: View {
    @Environment(AppModel.self) private var model
    let record: WorkInProgress
    var more = 0

    var body: some View {
        OfferCard(symbol: record.hasInk ? "pencil.and.scribble" : "square.and.pencil",
                  title: model.workOfferTitle(record),  // a sermon's page by its sermon (SermonResume.swift)
                  detail: Self.detail(record) + (more > 0 ? " · \(more) more on the readiness page" : "")) {
            Button("Continue") { model.takeUp(record) }
                .buttonStyle(.prominentPill)
            // The iPhone's one line: ✕ for Not now, so the words have the room.
            Button { model.setAside(record) } label: {
                if Device.isPhone { Image(systemName: "xmark").accessibilityLabel("Not now") } else { Text("Not now") }
            }
                .buttonStyle(.pill)
                .help("It stays in your study, and is offered again when it changes on \(Device.phrase(record.device))")
        }
    }

    static func detail(_ record: WorkInProgress) -> String {
        var parts = [record.reference, record.kindWords, ReadingAcross.when(record.updatedAt)]
        if !record.excerpt.isEmpty { parts.append("“\(record.excerpt)”") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// "On the iPad you were reading Romans 8:28".
struct PlaceOfferCard: View {
    @Environment(AppModel.self) private var model
    let visit: PassageVisit

    var body: some View {
        OfferCard(symbol: "book", title: "On \(Device.phrase(visit.device)) you were reading \(visit.reference)",
                  detail: "\(ReadingAcross.when(visit.visitedAt)). Go there, or stay where this \(Device.kind) is.") {
            Button("Go there") { model.answer(visit, go: true) }
                .buttonStyle(.prominentPill)
            Button("Stay here") { model.answer(visit, go: false) }
                .buttonStyle(.pill)
            Menu {
                Button("Don’t offer other devices’ places on this \(Device.kind)") {
                    model.answer(visit, go: false)
                    model.offersPlaces = false
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.button).buttonStyle(.borderless).fixedSize()
                .accessibilityLabel("More")
        }
    }
}

/// "Continue Sunday’s “Held by God” from the iPad" (idea 48, SermonResume.swift): the sermon
/// another device was last in, with the chapter read beside it. Keep this device’s place answers it.
struct SermonResumeCard: View {
    @Environment(AppModel.self) private var model
    let visit: SermonVisit

    var body: some View {
        OfferCard(symbol: visit.activity == "writing" ? "pencil.and.scribble" : "mic", title: model.resumeTitle(visit),
                  detail: model.resumeDetail(visit)) {
            Button("Continue") { model.answerResume(visit, go: true) }
                .buttonStyle(.prominentPill)
                .accessibilityIdentifier("resume-continue")
            Button("Keep this \(Device.kind)’s place") { model.answerResume(visit, go: false) }
                .buttonStyle(.pill)
                .help("Stay where this \(Device.kind) is; the sermon stays under Sermons I heard")
                .accessibilityIdentifier("resume-stay")
            Menu {
                Button("Don’t offer other devices’ places on this \(Device.kind)") {
                    model.answerResume(visit, go: false)
                    model.offersPlaces = false
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.button).buttonStyle(.borderless).fixedSize()
                .accessibilityLabel("More")
        }
    }
}

/// On RootView: leaving and coming back to the foreground, and the prompts and the readiness page.
struct AcrossDevices: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .onChange(of: scenePhase) { old, now in
                // Inactive and back (Control Center, the app switcher, another app in front on the
                // Mac) only flushes; the background may suspend the app.
                guard (old == .active) != (now == .active) || now == .background else { return }
                model.sceneChanged(active: now == .active, suspending: now == .background)
            }
            .sheet(item: $model.naming) { r in TextPrompt(title: r.title, detail: r.detail, action: "Save", text: r.initial, done: r.done) }
            .sheet(isPresented: $model.readinessSheet) { ReadinessSheet() }
            .sheet(isPresented: $model.myWordsSheet) { MyWordsPage() }
            .modifier(LessonPhoneSheets())  // Lane w1-lesson: Group lessons as sheets on the iPhone
    }
}

/// The study's sync in the sidebar, in words that claim only what its events show (SyncLedger);
/// tap for all of it.
struct StudySyncLine: View {
    @Environment(AppModel.self) private var model
    @State private var showing = false

    var body: some View {
        let line = model.pulse.ledger.headline(enabled: Store.syncShown, problem: model.syncProblem, device: Device.kind)
        Button { showing = true } label: {
            Label(line.words, systemImage: line.symbol)
                .font(.caption)
                .foregroundStyle(line.tone == .bad ? AnyShapeStyle(.orange) : AnyShapeStyle(Theme.muted))
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .railRow()  // quietly at the rail's foot (SidebarParts.swift)
        .accessibilityHint("Shows what iCloud sync of your study has done")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Your study and iCloud", systemImage: "icloud").font(.caption.weight(.semibold))
                ForEach(model.pulse.ledger.details(enabled: Store.syncShown, device: Device.kind), id: \.self) { line in
                    Text(line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Button("What’s on this \(Device.kind)…") { showing = false; model.showingReadiness = true }
                    .font(.caption).padding(.top, 4)
            }
            .padding()
            .frame(idealWidth: 340, alignment: .leading)
            .windowScheme()
        }
    }
}

/// The sidebar's row for the readiness page: one of the rail's quiet rows at its foot, with how
/// ready this device is at the end.
struct ReadinessRow: View {
    @Environment(AppModel.self) private var model
    /// Lane w1-navigation: the sidebar opens it as a place (`openPlace(.readiness)`).
    var open: (() -> Void)? = nil

    var body: some View {
        let summary = Readiness.summary(Readiness.items(model.readinessFacts(keptMissing: true)))
        Button { if let open { open() } else { model.showingReadiness = true } } label: {
            HStack(spacing: 8) {
                Image(systemName: "checklist").foregroundStyle(Theme.muted).frame(width: 20).accessibilityHidden(true)
                Text("Ready for Sunday?").foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: ReadinessSheet.symbol(summary.state)).foregroundStyle(ReadinessSheet.color(summary.state))
                    .accessibilityLabel(summary.words)
            }
            .font(.callout)
            .padding(.vertical, 2)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .railRow()
        .help("What this \(Device.kind) has without the internet: Scripture, your study, the library, unfinished work")
    }
}

/// What this device has before the internet is gone (idea 50): each line true now, with what to do.
struct ReadinessSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    /// Closes the sheet; in a tab (lane Every tab) the page stays: its tab's × closes it, and a
    /// dismiss there could take a collapsed iPad split back to the sidebar.
    private func leave() { if !inTab { dismiss() } }
    @State private var renaming: NamingRequest?
    /// Bible audio on this device, counted in a task (about 1,189 file checks), never in the body.
    @State private var audio: Readiness.AudioHere?
    @State private var showingAudio = false

    private var facts: Readiness.Facts {
        var facts = model.readinessFacts()
        facts.audio = audio
        return facts
    }

    var body: some View {
        NavigationStack {
            // Manage Layouts… lands on the Layouts (LayoutsMenu.swift's ManageLayouts).
            ScrollViewReader { proxy in
            List {
                Section {
                    ForEach(Readiness.items(facts)) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: Self.symbol(item.state)).foregroundStyle(Self.color(item.state)).font(.title3).frame(width: 26)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.body.weight(.medium))
                                Text(item.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                if item.action == .audio {
                                    Button("Audio on this device…") { showingAudio = true }
                                        .buttonStyle(.bordered).font(.caption)
                                        .accessibilityIdentifier("readiness-audio")
                                }
                                #if PUBLIC_EDITION
                                // A newer free library without a new build: the library's date and Check for
                                // a Newer Library, only when the app was built with a manifest address
                                // (LibraryUpdatesRow; lane library-packs).
                                if item.id == "library" { LibraryUpdatesRow() }
                                #endif
                            }
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("readiness-" + item.id)
                    }
                } footer: {
                    Text("Checked now, from what this \(Device.kind) has. It says what iCloud has, never what your other devices have.").fixedSize(horizontal: false, vertical: true)
                }
                let offers = model.workOffers()
                if !offers.isEmpty {
                    Section("Unfinished, to continue here") {
                        ForEach(offers, id: \.uid) { record in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Started \(AppModel.whose(record))")
                                    Text(WorkOfferCard.detail(record)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer()
                                Button("Continue") { leave(); model.takeUp(record) }.buttonStyle(.bordered)
                            }
                        }
                    }
                }
                let elsewhere = model.recentElsewhere(most: 5)
                if !elsewhere.isEmpty {
                    Section("Read lately on your other devices") {
                        ForEach(elsewhere, id: \.uid) { visit in
                            Button { leave(); model.show(visit.ref) } label: {
                                HStack {
                                    Text(visit.reference)
                                    Spacer()
                                    Text("\(Device.phrase(visit.device)) · \(ReadingAcross.when(visit.visitedAt))").font(.caption).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section {
                    // The words as a row: a Mac list's footer keeps to one line.
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Offer where my other devices left off", isOn: Binding(get: { model.offersPlaces }, set: { model.offersPlaces = $0 }))
                        Text("For two minutes after Words of Life opens or comes back, a banner offers the chapter another device read last. It never moves the reader by itself; this \(Device.kind) keeps its own place.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                setups
            }
            .onAppear { ManageLayouts.land(proxy, in: model) }
            .onReceive(NotificationCenter.default.publisher(for: ManageLayouts.asked)) { _ in ManageLayouts.land(proxy, in: model) }
            }
            .navigationTitle("Ready for Sunday")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { SheetDone { dismiss() } }
            }
        }
        .sheet(item: $renaming) { r in TextPrompt(title: r.title, detail: r.detail, action: "Rename", text: r.initial, done: r.done) }
        .sheet(isPresented: $showingAudio) { AudioBooksSheet() }
        #if os(iOS)
        // The Mac plays the recording from its downloads folder; the iPad and iPhone count what they keep.
        .task(id: AudioPlayer.shared.filesChanged) {
            let player = AudioPlayer.shared
            guard player.isAvailable else { audio = nil; return }
            let recording = player.recording, folder = player.folder
            let here = await Task.detached { recording.downloaded(in: folder) }.value
            audio = Readiness.AudioHere(chapters: here.reduce(0) { $0 + $1.have }, books: here.count, readAloud: player.canReadAloud)
        }
        #endif
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 600, minHeight: 520, idealHeight: 680)
        #endif
    }

    /// Pen sets and study arrangements: made to use on any device.
    @ViewBuilder private var setups: some View {
        let pens = model.actions.penSets()
        let arrangements = model.actions.arrangements()
        let removed = model.actions.penSets(inTrash: true).count + model.actions.arrangements(inTrash: true).count
        Section {
            // First, so Manage Layouts… lands on what this is (and the walk's TILES-45: the words
            // read before the rows they explain).
            Text("The window’s tiles and what’s in them, what’s beside the text and the translation under it, by name on every device. Each device lays it out for its own screen.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .id(ManageLayouts.section)
            ForEach(arrangements, id: \.uid) { a in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name)
                        Text(a.setup.summary(name: model.besideName)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button("Use") { leave(); model.use(a) }.buttonStyle(.bordered)
                    rowMenu("Layout \(a.name) actions", id: "readiness.layoutMenu") { layoutCommands(a) }
                }
                .contextMenu { layoutCommands(a) }
            }
            Button("Save Layout…") { model.saveArrangement() }
        } header: {
            Text("Layouts")
        }
        Section {
            ForEach(pens, id: \.uid) { set in
                HStack {
                    Text(set.name)
                    Spacer()
                    if let p = set.pens { PenSetSwatches(pens: p) }
                    rowMenu("Pen set \(set.name) actions", id: "readiness.penSetMenu") { penSetCommands(set) }
                }
                .contextMenu { penSetCommands(set) }
            }
            if pens.isEmpty { Text("None yet: save your pens as a set from the drawing box’s ⋯ menu.").font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text("Pen sets")
        } footer: {
            Text("Choose one in the drawing box’s ⋯ menu on any device: its pens take the set’s colours and thicknesses.").fixedSize(horizontal: false, vertical: true)
        }
        if removed > 0 {
            Section("Removed") {
                ForEach(model.actions.arrangements(inTrash: true), id: \.uid) { a in
                    HStack { Text(a.name); Spacer(); Button("Restore") { model.save { try model.actions.trash(a, restore: true) } } }
                }
                ForEach(model.actions.penSets(inTrash: true), id: \.uid) { set in
                    HStack { Text(set.name); Spacer(); Button("Restore") { model.save { try model.actions.trash(set, restore: true) } } }
                }
            }
        }
    }

    /// A saved layout's commands: its row's ⋯ menu, and the same under a long press or a right
    /// click (lane old-findings: they were only there, and a row showed Use alone).
    @ViewBuilder private func layoutCommands(_ a: StudyArrangement) -> some View {
        Button("Save This Window’s Layout as “\(a.name)”") { model.save { try model.actions.saveArrangement(model.currentSetup, named: a.name) } }
        Button("Rename…") {
            renaming = NamingRequest(title: "Rename the layout", initial: a.name) { name in model.save { try model.actions.rename(a, to: name) } }
        }
        Button("Remove", role: .destructive) { model.save { try model.actions.trash(a) } }
    }

    /// A pen set's commands, in its row's ⋯ menu and under a long press or a right click.
    @ViewBuilder private func penSetCommands(_ set: PenSet) -> some View {
        Button("Rename…") {
            renaming = NamingRequest(title: "Rename the pen set", initial: set.name) { name in model.save { try model.actions.rename(set, to: name) } }
        }
        Button("Remove", role: .destructive) { model.save { try model.actions.trash(set) } }
    }

    /// A row's ⋯ menu, named for its row (never "More": a list of rows would read "More, More, More").
    private func rowMenu(_ label: String, id: String, @ViewBuilder commands: () -> some View) -> some View {
        Menu {
            commands()
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: ReaderView.touch ? 44 : 24, minHeight: ReaderView.touch ? 44 : 22).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.borderless).fixedSize()
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    static func symbol(_ state: Readiness.State) -> String {
        switch state {
        case .ready: "checkmark.circle.fill"
        case .waiting: "clock.arrow.circlepath"
        case .problem: "exclamationmark.triangle.fill"
        case .off: "minus.circle"
        }
    }

    static func color(_ state: Readiness.State) -> Color {
        switch state {
        case .ready: Theme.accent
        case .waiting: .orange
        case .problem: .red
        case .off: .secondary
        }
    }
}

/// A pen set's first colours, small.
struct PenSetSwatches: View {
    let pens: PenSet.Pens

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array((pens.pen.colors.prefix(3) + pens.marker.colors.prefix(2)).enumerated()), id: \.offset) { _, color in
                Circle().fill(Color(hex: DrawingFormat.colors[color]?.light ?? color)).frame(width: 10, height: 10)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Why the reader has no Scripture yet, from what this device sees, and what to do (idea 1).
struct ScriptureReadinessView: View {
    @Environment(AppModel.self) private var model
    @State private var choosing = false
    @State private var folder = false

    var body: some View {
        #if PUBLIC_EDITION
        // The BSB comes inside the app and is read in at launch: nothing to bring in, no Mac to wait for.
        VStack(spacing: 14) {
            Image(systemName: "book.closed").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Reading in the \(StudyBible.name)").font(.title2)
            Text("It comes inside Words of Life. If this page stays, read it in again.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Read It In Again") { model.importPublicBible() }.buttonStyle(.borderedProminent)
            Button("What’s on this \(Device.kind)…") { model.showingReadiness = true }.font(.callout).padding(.top, 6)
        }
        .padding(40).frame(maxWidth: 560).frame(maxWidth: .infinity)
        #else
        privateBody
        #endif
    }

    @ViewBuilder private var privateBody: some View {
        let records = model.scriptureRecords
        #if os(macOS)
        let state = ScriptureState.of(isMac: true, vaultExists: FileManager.default.fileExists(atPath: ScriptureImport.vault.path),
                                      syncEnabled: Store.syncShown, syncProblem: model.syncProblem, ledger: model.pulse.ledger, records: records)
        #else
        let state = ScriptureState.of(isMac: false, vaultExists: false, syncEnabled: Store.syncShown, syncProblem: model.syncProblem,
                                      ledger: model.pulse.ledger, records: records)
        #endif
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: state.symbol).font(.system(size: 40)).foregroundStyle(.secondary)
                Text(state.title).font(.title2)
                Text(state.detail(device: Device.kind)).multilineTextAlignment(.center).foregroundStyle(.secondary)
                if case .arriving(let have, let of) = state {
                    ProgressView(value: Double(min(have, of)), total: Double(of)).frame(maxWidth: 320)
                }
                #if os(iOS)
                if !state.folderFirst {
                    let line = model.pulse.ledger.headline(enabled: Store.syncShown, problem: model.syncProblem, device: Device.kind)
                    Label(line.words, systemImage: line.symbol).font(.callout).foregroundStyle(.secondary)
                }
                #endif
                actions(state)
                Button("What’s on this \(Device.kind)…") { model.showingReadiness = true }
                    .font(.callout).padding(.top, 6)
            }
            .padding(40)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                model.importFolder(url)
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
        }
    }

    @ViewBuilder private func actions(_ state: ScriptureState) -> some View {
        #if os(macOS)
        if state == .importVault {
            Button("Import from Obsidian (\(StudyBible.id))") { model.importVault() }.buttonStyle(.borderedProminent)
            Button("Choose a folder…") { choosing = true }
        } else {
            Button("Choose a folder…") { choosing = true }.buttonStyle(.borderedProminent)
        }
        #else
        if state.folderFirst {
            Button("Import from Documents/Import") { model.importFolder(Documents.importFolder) }.buttonStyle(.borderedProminent)
            Button("Choose a folder…") { choosing = true }
        } else {
            DisclosureGroup("Or bring it in from a folder", isExpanded: $folder) {
                VStack(spacing: 10) {
                    Text("Copy the \(StudyBible.id) folder into Words of Life’s Documents/Import (Finder › your \(Device.kind) › Files), then import it.")
                        .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button("Import from Documents/Import") { model.importFolder(Documents.importFolder) }
                    Button("Choose a folder…") { choosing = true }
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: 380)
            .padding(.top, 6)
        }
        #endif
    }
}

/// The sidebar's Recent, from the other devices: after this device's own chapters, as chips
/// naming the device ("John 10 iPad"), among this device's in the rail's chips.
struct RecentElsewhereRows: View {
    @Environment(AppModel.self) private var model
    var most = 3

    var body: some View {
        ForEach(model.recentElsewhere(most: most), id: \.uid) { visit in
            Button { model.show(visit.ref) } label: {
                RailChip(text: RailWords.chapter(visit.book, visit.chapter),
                         detail: Device.phrase(visit.device).replacingOccurrences(of: "the ", with: ""))
            }
            .buttonStyle(.plain)
            .help("Read on \(Device.phrase(visit.device)) \(ReadingAcross.when(visit.visitedAt))")
        }
    }
}

/// The drawing box's ⋯ menu: choose a pen set, or save the pens as one (idea 51).
struct PenSetsMenu: View {
    @Environment(AppModel.self) private var model
    @Binding var tools: DrawingTools

    var body: some View {
        let sets = model.actions.penSets()
        Menu {
            ForEach(sets, id: \.uid) { set in
                if let pens = set.pens {
                    Button {
                        tools.use(pens)
                        model.message = "Pens set to “\(set.name)”"
                    } label: {
                        if pens == tools.pens { Label(set.name, systemImage: "checkmark") } else { Text(set.name) }
                    }
                }
            }
            if !sets.isEmpty { Divider() }
            Button("Save These Pens as a Set…") { model.savePenSet(tools.pens) }
        } label: {
            Label("Pen Sets", systemImage: "pencil.tip.crop.circle")
        }
    }
}

/// Inside the drawing box (a sheet on the Mac, the whole screen on iPhone): the pen set's name.
struct PenSetPrompt: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content.sheet(item: $model.namingPens) { r in TextPrompt(title: r.title, detail: r.detail, action: "Save", text: r.initial, done: r.done) }
    }
}
