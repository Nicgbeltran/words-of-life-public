import SwiftUI

// The sermons the author heard, on screen (docs/native-plan.md decision 55; ideas 21, 27–30, 33, 35,
// 53 and 59 of docs/newcomer-walkthrough.md). Not Spurgeon's sermons (SermonViews.swift), which
// are the reference library's. The record is Model/SermonRecord.swift; the app model's half is
// App/SermonModel.swift.

// MARK: The sermon's page

/// A sermon's page, in the notes column beside the chapter (so a cited passage opens next to it).
/// The redesign's sermon header (SermonNotebook.swift: the microphone tile, the title in the
/// reading face, the speaker and the day, the main passage, End sermon), then the sermon's tabs:
/// - Text (the page as it was): its title, speaker, day, main passage and the translation the
///   speaker reads; the passages it cited; the church's outline; then Sermon capture, My study and
///   Discussion, each with its pages and the notes put in it, dated. Writing in My study or
///   Discussion adds a page; Sunday's ink is never touched.
/// - Points: its main points, numbered; Questions and Prayer: its questions and prayers,
///   typed and marked on the handwriting (QuestionViews.swift).
struct HeardSermonPage: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    @State private var prompt: PromptRequest?
    @State private var confirmTrash = false
    /// The tab showing: Text whenever the page opens (DebugScene draws the others).
    @State private var tab: SermonTab

    init(sermon: SermonSession, tab: SermonTab = .text) {
        self.sermon = sermon
        _tab = State(initialValue: tab)
    }

    var body: some View {
        _ = model.revision
        return List {
            Group {
                Section {
                    SermonPageHeader(sermon: sermon)
                    // Fitted as in the drawing box: five tabs with counts are wider than a
                    // 300-point notes column, so the track scrolls there rather than spilling out.
                    SermonTabBar(sermonUID: sermon.uid, selected: tab, compact: true, fits: true) { tab = $0 }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .listRowSeparator(.hidden)
                switch tab {
                case .text: textTab
                case .points:
                    Section { SermonPointsPanel(sermonUID: sermon.uid) } header: { Text("Main points") }
                case .questions:
                    Section { SermonQuestions(sermonUID: sermon.uid) }
                case .prayer:
                    // Lane 5's list of the sermon's prayers, typed and marked by hand (QuestionViews.swift).
                    Section { SermonPrayers(sermonUID: sermon.uid) }
                case .actions:
                    Section { SermonActions(sermonUID: sermon.uid) }
                }
            }
            .listRowBackground(Theme.sheet)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.desk)
        .sheet(item: $prompt) { p in TextPrompt(title: p.title, detail: p.detail, placeholder: p.placeholder, action: p.action, text: p.initial, done: p.done) }
        .confirmationDialog("Move “\(sermon.displayTitle)” to Trash?", isPresented: $confirmTrash) {
            Button("Move to Trash", role: .destructive) {
                if model.save({ try model.actions.trash(sermon) }) {
                    model.closeSermon()
                    model.message = "“\(sermon.displayTitle)” is in Trash, with its pages; restore it from Sermons I heard"
                }
            }
        } message: { Text("Its pages, passages and notes stay with it, and come back when it's restored.") }
    }

    /// Everything the page had before the tabs: the fields, the passages cited, the outline, the
    /// three parts with their pages, and when it was started, with Trash.
    @ViewBuilder private var textTab: some View {
        let items = model.actions.items(in: sermon)
        // The capture's pages written in the drawing box are its leaf's, not notes (decision 184).
        let boxPages = model.actions.sermonBoxPages(sermon)
        let numbers = SermonRecord.pointNumbers(items)
        Section { SermonFields(sermon: sermon) } header: { Text("This sermon") }
        Section("Recording") { SermonRecordingRow(sermon: sermon) }
        SermonPassagesSection(sermon: sermon)
        // The church's outline, kept with the sermon and read beside the text (SermonOutlineViews.swift).
        SermonOutlinesSection(sermon: sermon, prompt: $prompt)
        ForEach(SermonRecord.parts, id: \.self) { part in
            SermonPartSection(sermon: sermon, part: part, items: items.filter { $0.part == part }, numbers: numbers, prompt: $prompt,
                              boxPages: part == "capture" ? boxPages : [])
        }
        Section("Attached notes") {
            NoteAttachmentHereButton(target: SermonRecord.anchor(sermon.uid))
            ForEach(model.attachedNotes(resource: SermonRecord.resource(sermon.uid), book: "", chapter: 1).filter { pair in !items.contains { $0.note.uid == pair.note.uid } }, id: \.note.uid) { pair in
                Button { model.open(pair.note) } label: {
                    VStack(alignment: .leading) {
                        NoteAttachmentMark(note: pair.note, resource: SermonRecord.resource(sermon.uid), book: "", chapter: 1)
                        NoteCard(note: pair.note)
                    }
                }.buttonStyle(.plain)
            }
        }
        Section {
            Text("Started \((model.actions.sermonStart(sermon) ?? sermon.createdAt).formatted(date: .abbreviated, time: .shortened)) · changed \(sermon.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption2).foregroundStyle(Theme.muted)
            Button("Move this sermon to Trash", role: .destructive) { confirmTrash = true }
                .font(.caption).buttonStyle(.borderless)
        }
    }
}

/// The same compact row everywhere; iPhone reads and plays the choice set on Mac/iPad.
struct SermonRecordingRow: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    @State private var recordingLink: SermonRecordingLinkRequest?

    var body: some View {
        let _ = model.revision
        let row = model.actions.recording(of: sermon, includingRemoved: true)
        VStack(alignment: .leading, spacing: 8) {
            if let row, let choice = row.choice {
                Text(choice.link).font(.caption).textSelection(.enabled)
                if row.removedAt != nil {
                    Text("Recording removed").font(.caption).foregroundStyle(.secondary)
                    if !Device.isPhone { Button("Restore") { _ = model.save { try model.actions.restoreRecording(sermon) } } }
                } else {
                    HStack {
                        Text("Starts at \(ListeningMoments.time(choice.startsAt))").font(.callout.monospacedDigit())
                        if !Device.isPhone {
                            Button("−10 s") { nudge(-10) }.disabled(choice.startsAt < 10)
                            Button("+10 s") { nudge(10) }
                        }
                    }
                    Button("Listen") { model.listenToSermon(sermon) }.accessibilityIdentifier("sermonRecordingListen")
                    if !Device.isPhone {
                        Button("Remove Recording", role: .destructive) {
                            AudioPlayer.shared.pause()
                            _ = model.save { try model.actions.removeRecording(sermon) }
                        }
                    }
                }
            } else { Text("No recording").font(.caption).foregroundStyle(.secondary) }
            if !Device.isPhone {
                if row == nil {
                    ForEach(model.vault.recordingSuggestions(on: sermon.heldOn,
                        passages: [sermon.mainPassage].compactMap { $0 } + model.actions.passages(of: sermon).map(\.passage))) { suggestion in
                        Button("Confirm “\(suggestion.title)”") {
                            _ = model.save { _ = try model.actions.setRecording(sermon, choice: suggestion.choice) }
                        }
                    }
                }
                Button("Paste link") { recordingLink = SermonRecordingLinkRequest() }.accessibilityIdentifier("sermonRecordingPasteLink")
            }
        }
        .buttonStyle(.borderless)
        .sheet(item: $recordingLink) { request in
            SermonRecordingLinkSheet(initial: request.initial) { link in
                model.save { _ = try model.actions.setRecording(sermon, choice: SermonRecordings.pasted(link)) }
            }
        }
    }
    private func nudge(_ seconds: Double) { _ = model.save { try model.actions.nudgeRecording(sermon, by: seconds) } }
}

/// A text field that saves when you press Return or leave it, not at every key (each change is
/// logged in History and synced), and follows the sermon when it changes elsewhere.
struct SermonField: View {
    let label: String
    let value: String
    var placeholder = ""
    var font: Font = .body
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text, prompt: Text(placeholder))
            .font(font)
            .focused($focused)
            .onSubmit { commit(text) }
            .onChange(of: focused) { _, now in if !now, text != value { commit(text) } }
            .onAppear { text = value }
            .onChange(of: value) { _, now in if !focused { text = now } }
            // Typed, then straight to Write by hand (the drawing box takes the page's place): kept.
            .onDisappear { if text != value { commit(text) } }
    }
}

/// Title, speaker, day, main passage, and the translation the speaker reads (a label only).
struct SermonFields: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SermonField(label: "Title", value: sermon.title, placeholder: SermonRecord.untitled(sermon.heldOn), font: .title3.bold()) { title in
                model.renameSermon(sermon, title: title)
            }
            .textFieldStyle(.plain)
            row("Speaker") {
                SermonField(label: "Speaker", value: sermon.speaker, placeholder: "Who preached") { model.renameSermon(sermon, speaker: $0) }
            }
            row("Day") { day }
            row("Passage") {
                HStack(alignment: .top) {
                    // The main passage, and any others typed after ";" (cited): the passage editor's
                    // field (SermonCapture.swift), never an alert; the passages are listed below.
                    SermonPassagesField(sermon: sermon)
                    if let main = sermon.mainPassage {
                        // Back to the sermon's text from wherever the reading went (idea 64's chip).
                        Button { model.show(main) } label: { Label("Open", systemImage: "book") }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                            .help("Open \(main.formatted) in the reader")
                    }
                }
            }
            row("Speaker reads") { reads }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.vertical, 4)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
                content()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                content()
            }
        }
    }

    @ViewBuilder private var day: some View {
        if let held = sermon.heldOn, let date = Day.date(held) {
            HStack {
                DatePicker("Day", selection: Binding(get: { date }, set: { model.renameSermon(sermon, heldOn: .some(Day.string($0))) }),
                           displayedComponents: .date)
                    .labelsHidden()
                Button("No day") { model.renameSermon(sermon, heldOn: .some(nil)) }
                    .font(.caption).buttonStyle(.borderless)
                    .help("Take the day off (the sermon is then listed by when it was started)")
            }
        } else {
            Button("Set the day (today)") { model.renameSermon(sermon, heldOn: .some(model.today)) }
                .font(.caption).buttonStyle(.borderless)
        }
    }

    /// The translation the speaker reads (idea 33): typed, or chosen from those in the library;
    /// when the library has it, Compare puts it under each verse. NASB95 stays the study text.
    private var reads: some View {
        let choices = model.openLibrary.besideChoices().filter { $0.kind == "translation" }
        let source = model.speakerTranslation(sermon)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                SermonField(label: "Speaker reads", value: sermon.speakerReads, placeholder: "ESV, KJV, NIV…") { model.renameSermon(sermon, speakerReads: $0) }
                if !choices.isEmpty {
                    Menu {
                        ForEach(choices) { c in Button("\(c.short) · \(c.name)") { model.renameSermon(sermon, speakerReads: c.short) } }
                    } label: { Image(systemName: "chevron.down.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("A translation in your library")
                    .accessibilityLabel("Choose a translation in your library")
                }
            }
            if let source {
                let comparing = model.readerOptions.parallel == source.id
                Button { model.compareSpeakerTranslation(sermon) } label: {
                    Label(comparing ? "\(source.short) is under each verse (stop)" : "Compare: \(source.short) under each verse",
                          systemImage: "arrow.left.arrow.right")
                }
                .font(.caption).buttonStyle(.borderless)
            }
            if !sermon.speakerReads.isEmpty {
                Text(source == nil ? "A label only: that translation isn't in your library, and \(StudyBible.id) stays your study text."
                                   : "A label only: \(StudyBible.id) stays your study text.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Passages cited (idea 29)

struct SermonPassagesSection: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    @State private var adding = ""
    @State private var showRemoved = false

    var body: some View {
        // Redrawn after every change, as the page is: its section, given the same sermon, was kept
        // as it was, so a passage cited from the reader (Add reference only) was saved but the list
        // still said four (SermonPageUITests, 2026-10-07).
        let _ = model.revision
        let main = sermon.mainPassage
        let cited = model.actions.passages(of: sermon).filter { $0.label != main?.formatted }
        let removed = model.actions.passages(of: sermon, removed: true).filter { r in !cited.contains { $0.label == r.label } }
        Section {
            // The main passage first, as the strip has it (lane sermon-passages); changed in the
            // Passage row above, or from a cited one's menu.
            if let main {
                Button { model.show(main) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "house").font(.caption).foregroundStyle(ContentKind.sermon.color).frame(minWidth: 18, alignment: .trailing)
                        Text(main.formatted).font(.callout.weight(.semibold)).foregroundStyle(ContentKind.sermon.color)
                        if let verse = verseLine(main) {
                            Text(verse).font(.reading(13)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("The main passage: open \(main.formatted) in the reader (Back returns)")
                .accessibilityLabel("Main passage, \(main.formatted)")
                .accessibilityIdentifier("sermonPageMainPassageRow")
            }
            ForEach(Array(cited.enumerated()), id: \.element.uid) { i, p in
                Button { model.show(p.passage) } label: {
                    HStack(spacing: 8) {
                        Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.label).font(.callout.weight(.medium)).foregroundStyle(Theme.accent)
                            if let label = SermonRecord.citedLabel(p.citedAt, heldOn: sermon.heldOn) {
                                Text(label).font(Theme.small).foregroundStyle(Theme.muted)
                            }
                        }
                        if let verse = verseLine(p.passage) {
                            Text(verse).font(.reading(13)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open \(p.label) in the reader (Back returns)")
                .contextMenu {
                    Button("Open \(p.label)") { model.show(p.passage) }
                    Button("Move up") { model.moveCitation(p, by: -1) }.disabled(i == 0)
                    Button("Move down") { model.moveCitation(p, by: 1) }.disabled(i == cited.count - 1)
                    Button("Make It the Main Passage") { model.makeMainPassage(p.passage, of: sermon) }
                    Divider()
                    Button("Remove from the List", role: .destructive) {
                        if model.save({ try model.actions.remove(p) }) { model.message = "\(p.label) removed; it's under Removed, to restore" }
                    }
                }
            }
            .onMove { from, to in
                guard let first = from.first else { return }
                model.moveCitation(cited[first], toShown: to > first ? to - 1 : to)
            }
            HStack {
                TextField("Add a passage", text: $adding, prompt: Text("Add a passage: Rom 8:28"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(cite)
                // Its own style: a plain button would take every tap in the row (the field's too).
                Button("Cite", action: cite).buttonStyle(.bordered)
                    .disabled(adding.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !removed.isEmpty {
                DisclosureGroup("Removed (\(removed.count))", isExpanded: $showRemoved) {
                    ForEach(removed, id: \.uid) { p in
                        HStack {
                            Text(p.label).font(.caption)
                            Spacer()
                            Button("Restore") { model.save { try model.actions.remove(p, restore: true) } }.font(.caption).buttonStyle(.borderless)
                        }
                    }
                }
                .font(.caption)
            }
        } header: {
            Text(cited.isEmpty ? "Passages cited" : "Passages cited (\(cited.count))")
        } footer: {
            if cited.isEmpty {
                Text("References only, never the verses' words: type one here, or select verses in the chapter and choose Add reference only.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func cite() {
        let text = adding.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if model.cite(text, in: sermon) { adding = "" }
    }

    /// The passage's first words in NASB95, to recognise it by (never filled when missing).
    private func verseLine(_ ref: PassageRef) -> String? {
        model.library.verseText(ref.book, ref.chapter, ref.verse ?? 1)
    }
}

// MARK: Sermon capture, My study, Discussion (ideas 28, 35)

struct SermonPartSection: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    let part: String
    let items: [SermonItem]
    let numbers: [String: Int]
    @Binding var prompt: PromptRequest?
    /// The capture's pages written in the drawing box (`sermonBoxPages`), before its notes: written
    /// only in the box, a sermon's page said "Nothing written yet" (lane sermon-box-page).
    var boxPages: [(number: Int, leaf: String, page: String, data: DrawingData)] = []

    private static let about = [
        "capture": "What you caught while it was preached.",
        "study": "What you worked out afterwards. Sunday's pages stay as they were.",
        "discussion": "What came up with others: small group, a friend, a question asked.",
    ]

    var body: some View {
        Section {
            ForEach(boxPages, id: \.page) { place in
                SermonBoxPageRow(sermon: sermon, number: place.number, leaf: place.leaf, page: place.page, data: place.data)
            }
            ForEach(Array(items.enumerated()), id: \.element.note.uid) { i, item in
                // Notes under a main point sit in from it, as an outline.
                let underPoint = item.kind != "point" && items[..<i].contains { $0.kind == "point" }
                SermonItemRow(item: item, number: numbers[item.note.uid])
                    .padding(.leading, underPoint ? 18 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { model.reveal(item.note) }
                    .contextMenu { menu(item, at: i) }
            }
            .onMove { from, to in
                guard let first = from.first else { return }
                let item = items[first]
                model.save { try model.actions.put(item.note, in: sermon, part: part, kind: item.kind, at: to > first ? to - 1 : to) }
            }
            if items.isEmpty, boxPages.isEmpty {
                Text(part == "capture" ? "Nothing written yet: a page by hand or typed; the sermon's title, speaker and passage can wait."
                     + (firstPageTemplate.map { " The page starts as “\($0.name)”." } ?? "")
                                       : "Nothing here yet.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            buttons
        } header: {
            VStack(alignment: .leading, spacing: 1) {
                Text(SermonRecord.partNames[part] ?? part)
                Text(Self.about[part] ?? "").font(.caption2).foregroundStyle(.secondary).textCase(nil)
            }
        }
    }

    /// New handwritten page, Type and Main point; shorter names where the column is narrow (the
    /// iPad's notes column cut "Write by hand" to "Write by…"). A new page each: going back to the
    /// writing is the header's Back to writing (lane sermon-passages, issue 7: this button, then
    /// named Write by hand, took him to a new empty page when he wanted his sermon's ink).
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            buttonRow(short: false)
            buttonRow(short: true)
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .lineLimit(1)
        .disabled(model.drawing != nil)
    }

    /// The capture's first page starts from this device's template (SermonTemplates.swift); nil
    /// for Blank, and for every later page.
    private var firstPageTemplate: SermonPageTemplate? {
        guard part == "capture", items.isEmpty, boxPages.isEmpty else { return nil }
        let t = model.defaultSermonTemplate
        return t.page == nil && t.headings.isEmpty ? nil : t
    }

    private func buttonRow(short: Bool) -> some View {
        HStack(spacing: 10) {
            Button { model.addSermonPage(part: part, handwritten: true, template: firstPageTemplate?.id) } label: { PartButtonFace(name: short ? "By hand" : "New handwritten page", icon: "pencil.tip", prominent: true) }
                .buttonStyle(.borderedProminent)
                .help("A new page to write on by hand, after the others")
                .accessibilityLabel("New handwritten page")
                .accessibilityIdentifier("sermon-hand-\(part)")
            Button { model.addSermonPage(part: part, template: firstPageTemplate?.id) } label: { PartButtonFace(name: "Type", icon: "square.and.pencil") }
                .accessibilityIdentifier("sermon-type-\(part)")
            if part == "capture" {
                // A page from a template (idea 31): chosen here, it's this device's from then on.
                SermonTemplateMenu(use: .page(part: part, handwritten: true)) { PartButtonFace(name: short ? "Page" : "Template", icon: "doc.text") }
                    .menuStyle(.button)
                    .fixedSize()
                    .help("Write by hand on a page from a template; Templates… makes your own")
                    .accessibilityLabel("Page template")
                    .accessibilityIdentifier("sermon-template")
            }
            Button {
                prompt = PromptRequest(title: "A main point", detail: "Numbered in the outline; what you write after it sits under it.",
                                       placeholder: "God's love holds", action: "Add") { model.addMainPoint($0, part: part) }
            } label: { PartButtonFace(name: short ? "Point" : "Main point", icon: "list.number") }
            .accessibilityLabel("Main point")
            .accessibilityIdentifier("sermon-point-\(part)")
        }
        .fixedSize()
    }

    @ViewBuilder private func menu(_ item: SermonItem, at i: Int) -> some View {
        Button("Open") { model.reveal(item.note) }
        HandwritingExportMenuItem(note: item.note)
        Divider()
        Button(item.kind == "point" ? "Move this point (and its notes) up" : "Move up") { model.moveSermonItem(item, by: -1, in: sermon) }
            .disabled(i == 0)
        Button(item.kind == "point" ? "Move this point (and its notes) down" : "Move down") { model.moveSermonItem(item, by: 1, in: sermon) }
            .disabled(i == items.count - 1)
        Button(item.kind == "point" ? "Make it a note" : "Make it a main point") {
            model.placeSermonItem(item, kind: item.kind == "point" ? "note" : "point", in: sermon)
        }
        Menu("Move to") {
            ForEach(SermonRecord.parts.filter { $0 != part }, id: \.self) { other in
                Button(SermonRecord.partNames[other] ?? other) { model.placeSermonItem(item, part: other, in: sermon) }
            }
        }
        Divider()
        if item.isPage {
            Button("Move to Trash", role: .destructive) { model.trash(item.note.uid) }
        } else {
            Button("Take out of this sermon") {
                if model.save({ try model.actions.takeOut(item.note, of: sermon) }) { model.message = "Taken out; the note itself is unchanged" }
            }
        }
    }
}

/// One note in a sermon: a main point (numbered), a
/// page (its words and handwriting, large), or a note on Scripture or a book put in it (its words
/// named first). Each says when it was written or added, so later additions read as later.
struct SermonItemRow: View {
    @Environment(AppModel.self) private var model
    let item: SermonItem
    let number: Int?

    var body: some View {
        let words = model.lookup().words[item.note.uid]
        let text = words?.body ?? ""
        VStack(alignment: .leading, spacing: 6) {
            if let number {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(number).").font(Theme.display(17)).foregroundStyle(ContentKind.sermon.color)
                    SermonNoteBody(note: item.note, text: text).font(Theme.display(17))
                    Spacer(minLength: 0)
                }
            } else {
                if !item.isPage {
                    Text(item.note.anchor.reference + (item.note.quote.isEmpty ? "" : "  " + Quotation.marked(item.note.quote)))
                        .font(.caption.bold()).foregroundStyle(Theme.accent).lineLimit(1)
                }
                SermonNoteBody(note: item.note, text: text)
            }
            Text(dates(words?.written))
                .font(.caption2).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 4)
    }

    private func dates(_ edited: Date?) -> String {
        if item.isPage { return AppModel.noteDates(written: item.note.createdAt, edited: edited ?? item.note.createdAt) }
        let added = item.entry?.createdAt ?? item.note.createdAt
        return "Added " + added.formatted(date: .abbreviated, time: .shortened)
    }
}

/// One of the capture's pages written in the drawing box, as Sermon capture shows it: its top, large,
/// as a page of an older sermon shows (SermonNoteBody), so Monday's study can read Sunday's ink.
/// A tap opens it in the box, where its pages live (decision 184), as the box's own Pages menu does,
/// numbered as that menu numbers it, the box taking the Notes tab's place as Back to writing does
/// (decision 186).
struct SermonBoxPageRow: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    let number: Int
    let leaf: String
    let page: String
    let data: DrawingData

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Page \(number)").font(.caption.bold()).foregroundStyle(Theme.accent)
            DrawingPicture(data: data, tapped: open)
                .frame(maxHeight: 360, alignment: .top)
                .overlay(alignment: .bottomTrailing) {
                    Button(action: open) { Label("Write on this page", systemImage: "pencil.tip") }
                        .font(.caption).buttonStyle(.bordered).controlSize(.small).padding(6)
                        .disabled(sermon.deletedAt != nil)
                        .help("Open this page in the drawing box, to read it whole or write on it")
                        .accessibilityIdentifier("sermon-box-page-\(number)")
                }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Page \(number), written in the drawing box")
    }

    private func open() {
        guard sermon.deletedAt == nil else { return }
        model.writeInSermonHere(sermon, leaf: leaf, page: page)
    }
}

/// A note's words and handwriting as the sermon page shows them: the handwriting large (a long
/// page is cut to its top; Read shows it whole), so Monday's study can read Sunday's ink.
struct SermonNoteBody: View {
    @Environment(AppModel.self) private var model
    let note: Note
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(DrawingFormat.parts(of: text).enumerated()), id: \.offset) { _, part in
                switch part {
                case .text(let words):
                    let trimmed = words.trimmingCharacters(in: .newlines)
                    if !trimmed.trimmingCharacters(in: .whitespaces).isEmpty {
                        // Its references are links, as in every note (NoteBody).
                        PassageText(model.linked(NoteBody.formatted(trimmed), context: PassageLinks.context(of: note.anchor), options: .lists))
                            .lineLimit(12)
                    }
                case .drawing(let uid):
                    if let data = model.actions.drawing(uid) {
                        // A tap reads it; on tape, it lifts the tape (DrawingTape).
                        DrawingPicture(data: data, tapped: { model.readHandwriting(note, drawing: uid) })
                            .frame(maxHeight: 360, alignment: .top)
                            .overlay(alignment: .bottomTrailing) {
                                Button { model.readHandwriting(note, drawing: uid) } label: { Label("Read", systemImage: "eye") }
                                    .font(.caption).buttonStyle(.bordered).controlSize(.small).padding(6)
                                    .help("Read the handwriting")
                            }
                    } else {
                        Label("Drawing not here yet", systemImage: "scribble").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: The shelf (ideas 30, 53, 59)

/// The top of a page of handwriting, from where the writing starts: recognisable where the whole
/// page shrunk to a thumbnail isn't.
struct DrawingTop: View {
    let data: DrawingData
    /// How much of the page's width shows (the left part).
    var fraction: CGFloat = 1
    @Environment(\.colorScheme) private var scheme
    @AppStorage(DrawingTools.darkPaperKey) private var darkPaper = false

    var body: some View {
        Canvas { context, size in
            let scale = size.width / (CGFloat(max(data.width, 1)) * fraction)
            // From a little above the first writing, not the page's blank top.
            let ys = data.strokes.flatMap { $0.points.compactMap { $0.count > 1 ? $0[1] : nil } } + data.texts.map(\.y)
            let top = max(0, (ys.min() ?? 0) - 24)
            context.translateBy(x: 0, y: -top * scale)
            DrawingPicture.paint(data, in: &context, size: CGSize(width: CGFloat(data.width) * scale, height: CGFloat(data.height) * scale),
                                 dark: darkPaper && scheme == .dark)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.25)))
        .accessibilityLabel("Handwriting")
    }
}

/// A sermon as a card: its day first (idea 59), title, speaker and passages, and the top of its
/// handwriting.
struct SermonCardView: View {
    @Environment(AppModel.self) private var model
    let card: SermonCard
    var compact = false

    var body: some View {
        let thumbnail = card.thumbnail.flatMap { model.actions.drawing($0) }
        if compact {
            HStack(alignment: .top, spacing: 8) {
                details
                Spacer(minLength: 0)
                if let thumbnail { DrawingTop(data: thumbnail, fraction: 0.45).frame(width: 44, height: 44) }
            }
            .contentShape(Rectangle())
        } else {
            VStack(alignment: .leading, spacing: 6) {
                details
                if let thumbnail { DrawingTop(data: thumbnail).frame(height: 64) }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(card.dayLabel ?? "No day given").font(.caption2.bold()).foregroundStyle(.secondary)
            Text(card.title).font(compact ? .callout : .headline).lineLimit(compact ? 1 : 2)
                .foregroundStyle(card.untitled ? .secondary : .primary)
            let line = [card.speaker, card.passages].filter { !$0.isEmpty }.joined(separator: " · ")
            if !line.isEmpty { Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(compact ? 1 : 2) }
            if !compact {
                Text(card.notes.isEmpty ? "No pages yet" : card.notes.count == 1 ? "1 page or note" : "\(card.notes.count) pages and notes")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// The sidebar's sermons (idea 30): New sermon, the latest few, and the whole shelf. On the rail
/// (SidebarParts.swift): each sermon a row with the mic and its day at the end, the one you're
/// in on the rail's chosen colour; the speaker and passages show on hover.
struct SermonsSidebarSection: View {
    @Environment(AppModel.self) private var model
    @AppStorage("railSermons", store: AppModel.viewDefaults) private var open = true

    var body: some View {
        let cards = model.sermonRailCards()
        Section(isExpanded: $open) {
            RailRow(title: "New sermon", symbol: "plus") { model.startNewSermon() }
                .help("Start notes on a sermon, dated today; its title, speaker and passage can wait")
            ForEach(cards.prefix(5)) { card in
                RailRow(title: card.title, symbol: ContentKind.sermon.symbol, note: RailWords.shortDay(card.day, today: model.today),
                        chosen: model.sermonUID == card.id, faded: card.untitled) { model.openSermon(card.id) }
                    .help([card.dayLabel ?? "No day given", card.speaker, card.passages].filter { !$0.isEmpty }.joined(separator: " · "))
            }
            if !cards.isEmpty {
                RailRow(title: cards.count > 5 ? "All \(cards.count)…" : "Find a sermon…", symbol: "magnifyingglass", faded: true) {
                    model.openPlace(.sermons)  // lane w1-navigation: a place, its tab passing (App/PlaceTabs.swift)
                }
            }
        } header: {
            RailHeading("Sermons I heard", open: $open)
        }
    }
}

/// Every sermon you heard, searchable by title, speaker, day ("October"), passage ("Rom 8") and
/// what you wrote (idea 53); sermons in Trash at the end, to restore.
struct SermonShelfSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    /// Closes the sheet; in a tab (lane Every tab) the page stays: its tab's × closes it, and a
    /// dismiss there could take a collapsed iPad split back to the sidebar.
    private func leave() { if !inTab { dismiss() } }
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sermons I heard").font(.headline)
                Spacer()
                Button { open(nil) } label: { Label("New sermon", systemImage: "plus") }
                SheetDone { dismiss() }
            }
            .padding([.horizontal, .top])
            Text(StudyBible.isPublicEdition ? "Your notes on sermons you heard." : "Your notes on sermons you heard. Spurgeon's sermons are in the library.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal).padding(.top, 2)
            TextField("Title, speaker, day, passage or words", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .padding()
            let found = model.findSermons(query)
            let trashed = model.actions.sermons(inTrash: true)
            List {
                if found.isEmpty {
                    // w1-frontdoor: an empty shelf says why; its head's New sermon is the button.
                    if model.sermonCards().isEmpty { EmptyPageHint(.sermons) }
                    else { Text("No sermon matches.").foregroundStyle(.secondary) }
                }
                ForEach(found) { card in
                    Button { open(card.id) } label: { SermonCardView(card: card) }
                        .buttonStyle(.plain)
                }
                if !trashed.isEmpty, query.isEmpty {
                    Section("In Trash") { SermonTrashRows() }
                }
            }
        }
        .sheetSize(minWidth: 460, minHeight: 520)
    }

    private func open(_ uid: String?) {
        leave()
        if let uid { model.openSermon(uid) } else { model.startNewSermon() }
    }
}

/// Sermons in Trash, each with Restore (in Trash and on the shelf).
struct SermonTrashRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(model.actions.sermons(inTrash: true), id: \.uid) { s in
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.displayTitle)
                    Text([SermonRecord.dayLabel(s.heldOn), s.speaker.isEmpty ? nil : s.speaker].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Restore") {
                    if model.save({ try model.actions.trash(s, restore: true) }) { model.message = "“\(s.displayTitle)” is back, with its pages" }
                }
            }
        }
    }
}

/// Sermons in Trash, for the Trash sheet.
struct SermonTrashSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.actions.sermons(inTrash: true).isEmpty {
            Section("Sermons") { SermonTrashRows() }
        }
    }
}

// MARK: All notes, by sermon (idea 53)

/// A sermon found in All notes' search, with its notes under it.
struct SermonFoundHeader: View {
    @Environment(AppModel.self) private var model
    let group: SermonFound

    var body: some View {
        Button { model.openSermon(group.card.id) } label: {
            HStack(alignment: .top) {
                SermonCardView(card: group.card, compact: true)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .help("Open the sermon's page")
    }
}

// MARK: Add reference only (idea 21)

/// Beside Add to note: the passage's reference without its words. In a sermon it's cited there
/// (a line in Passages cited; the handwritten page isn't touched); else it goes at the end of the
/// open note alone.
struct AddReferenceOnlyButton: View {
    @Environment(AppModel.self) private var model
    var passage: Daily.Passage?
    var done: () -> Void = {}
    /// The selection bar's face in a slim tile (lane tiles-slim): its name is the same for VoiceOver.
    var shortName = false

    var body: some View {
        if let target = model.referenceOnlyTarget {
            Button {
                FeatureUse.count(.noteWay2)
                if let passage { model.addReferenceOnly(passage) } else { model.addSelectionReferenceOnly() }
                done()
            } label: { Label(shortName ? "Reference" : "Add reference only", systemImage: "number") }
            .accessibilityLabel("Add reference only")
            .help(model.currentSermon != nil ? "Cite it in \(target), without its words" : "Put its reference alone, without its words, in \(target)")
        }
    }
}

/// A note's menu item for the sermon you're in: put it in one of its parts (idea 27: a note on
/// Scripture or a book can belong to a sermon too, unchanged).
struct PutInSermonMenu: View {
    @Environment(AppModel.self) private var model
    let note: Note

    var body: some View {
        if let sermon = model.currentSermon, SermonRecord.sermonUID(of: note.resource) != sermon.uid {
            Menu("Put in “\(sermon.displayTitle)”") {
                ForEach(SermonRecord.parts, id: \.self) { part in
                    Button(SermonRecord.partNames[part] ?? part) { model.putInCurrentSermon(note, part: part) }
                }
            }
        }
    }
}

/// A sermon part's button face, its icon and name side by side. An HStack, not a Label: in the
/// iPad's list rows the Labels showed their icons alone, and Write by hand's prominent capsule not
/// even that, its icon drawn in the tint on the tint (a blank blue capsule; lane C1's iPad
/// screenshots, 2026-10-06), as ToolbarFace found for the toolbar.
struct PartButtonFace: View {
    let name: String
    let icon: String
    var prominent = false

    var body: some View {
        let face = HStack(spacing: 5) {
            Image(systemName: icon)
            Text(name)
        }
        #if os(iOS)
        face.foregroundStyle(prominent ? AnyShapeStyle(Color.white) : AnyShapeStyle(.tint))
        #else
        // The Mac's button styles colour it, dark on the grey a prominent button has in a window
        // that isn't in front (white there couldn't be read).
        face
        #endif
    }
}
