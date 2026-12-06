import SwiftUI
import UniformTypeIdentifiers

// Sermon preparation (lane w1-writing; newcomer audit § 5.8): one text's page, its steps in order,
// Gathered beside them where the tile is wide (below where narrow), Preach over it. Each step's
// section is joined through AnyView (the 1 MB Release stack rule); wide or narrow comes from an outer
// GeometryReader, never a size the page measured of itself.

struct SermonPrepPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    @Environment(\.scenePhase) private var scenePhase
    let uid: String
    @State private var session: SermonPrepSession?
    @State private var script: ManuscriptSession?
    @State private var titleDraft = SermonPrepTitleDraft(stored: "")
    @FocusState private var titleFocused: Bool
    @State private var passageText = ""
    @State private var passageProblem: String?
    @State private var preaching: SermonPrepPreach.Source?
    @State private var versionsOf: SermonPrepField?
    @State private var markdown: MarkdownFile?
    @State private var word: WordDocumentFile?

    var body: some View {
        let _ = model.revision
        let prep = model.actions.sermonPrep(uid)
        Group {
            if let prep, let session {
                GeometryReader { geo in
                    let wide = geo.size.width >= 900
                    ScrollViewReader { reader in
                        VStack(alignment: .leading, spacing: 0) {
                            AnyView(head(prep, session: session))
                                .padding(.horizontal, 14).padding(.vertical, 10)
                            Divider()
                            if wide {
                                HStack(alignment: .top, spacing: 0) {
                                    ScrollView { AnyView(steps(prep, session: session)).padding(14) }
                                    Divider()
                                    ScrollView { SermonPrepGatheredPanel(prep: prep, script: script).padding(12) }
                                        .frame(width: 320)
                                        .background(Theme.sheet)
                                }
                            } else {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 18) {
                                        AnyView(steps(prep, session: session))
                                        Divider()
                                        SermonPrepGatheredPanel(prep: prep, script: script)
                                    }
                                    .padding(14)
                                }
                            }
                        }
                        .onAppear { scrollIfAsked(reader) }
                        .onChange(of: model.writing.scrollTo[uid]) { scrollIfAsked(reader) }
                    }
                }
            } else if prep == nil {
                Text("This sermon preparation isn't on this device yet.").foregroundStyle(Theme.muted).padding()
            } else {
                Color.clear
            }
        }
        // Typing is watched by a view of its own, so a keystroke never rebuilds this page (its
        // preparation fetch, the passage's verses, the linked notes).
        .background { if let session { SermonPrepAutosave(session: session) } }
        .onAppear { load(); takePreach() }
        .onChange(of: prep != nil) { load() }
        .onChange(of: model.writing.preach[uid]) { takePreach() }
        .onChange(of: scenePhase) { if scenePhase != .active { saveTitle(); _ = session?.save(model.actions) } }
        // A rename made elsewhere (Claude's op, another device, a second tab) is shown and becomes the
        // title his typing is measured against, so leaving the page never writes the old one back.
        .onChange(of: prep?.title) { if let t = prep?.title { titleDraft.storedChanged(t, focused: titleFocused) } }
        .onChange(of: model.revision) { session?.refresh(model.actions) }
        .onDisappear { saveTitle(); _ = session?.save(model.actions) }
        .sheet(item: $versionsOf) { field in
            if let session { SermonPrepVersionsSheet(session: session, field: field) }
        }
        .modifier(PreachPresenter(preaching: $preaching, prepUID: uid, script: script))
        .fileExporter(isPresented: Binding(get: { markdown != nil }, set: { if !$0 { markdown = nil } }), document: markdown,
                      contentType: UTType(filenameExtension: "md") ?? .plainText, defaultFilename: ManuscriptExport.fileName(prep?.displayTitle ?? "Sermon")) { _ in markdown = nil }
        .fileExporter(isPresented: Binding(get: { word != nil }, set: { if !$0 { word = nil } }), document: word,
                      contentType: UTType(filenameExtension: "docx") ?? .data, defaultFilename: ManuscriptExport.fileName(prep?.displayTitle ?? "Sermon")) { _ in word = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sermonPrep.page")
    }

    private func load() {
        guard let prep = model.actions.sermonPrep(uid) else { return }
        if session == nil {
            let s = model.writing.prepSession(uid)
            if !s.loaded { s.load(model.actions) }
            session = s
        }
        titleDraft = SermonPrepTitleDraft(stored: prep.title)
        passageText = prep.passage?.formatted ?? ""
        if script == nil, prep.deletedAt == nil {
            // The preparation's manuscript, made the first time the page opens (one uid per preparation),
            // and the one session its own tab types into too.
            if let m = try? model.actions.prepManuscript(prep) { script = model.writing.manuscriptSession(m.uid) }
        }
    }

    /// Saves the title typed in the head when he typed one that differs from the preparation's (Return,
    /// focus lost, Done, the app leaving the foreground, the page going away). A title he never typed is
    /// never written, so a rename made elsewhere stays.
    private func saveTitle() {
        guard let prep = model.actions.sermonPrep(uid), prep.deletedAt == nil,
              let name = titleDraft.toSave(stored: prep.title) else { return }
        if model.save({ try model.actions.changeSermonPrep(uid, title: name) }) { titleDraft.saved(name) }
    }

    private func takePreach() {
        guard let source = model.writing.preach[uid] else { return }
        model.writing.preach[uid] = nil
        _ = session?.save(model.actions); _ = script?.save(model.actions)
        preaching = source
    }

    private func scrollIfAsked(_ reader: ScrollViewProxy) {
        guard let step = model.writing.scrollTo[uid] else { return }
        model.writing.scrollTo[uid] = nil
        DispatchQueue.main.async { withAnimation { reader.scrollTo("step." + step.rawValue, anchor: .top) } }
    }

    // MARK: Head

    private func head(_ prep: SermonPrep, session: SermonPrepSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                TextField(prep.passage.map { "Preparing: " + $0.formatted } ?? "Sermon preparation", text: $titleDraft.text)
                    .textFieldStyle(.plain)
                    .font(.study(22).weight(.semibold))
                    .focused($titleFocused)
                    .onSubmit(saveTitle)
                    // A title typed and left (a click into a step, a tap away) is kept too, as the manuscript's is.
                    .onChange(of: titleFocused) { if !titleFocused { saveTitle() } }
                    .accessibilityIdentifier("sermonPrep.title")
                Spacer()
                SermonPrepStatus(session: session)
                Menu {
                    ForEach(SermonPrepPreach.Source.allCases) { source in
                        Button(source.title) {
                            _ = session.save(model.actions); _ = script?.save(model.actions)
                            preaching = source
                        }
                    }
                } label: { Label("Preach", systemImage: "play.rectangle") }
                .menuStyle(.button).fixedSize()
                .disabled(prep.deletedAt != nil)
                .accessibilityIdentifier("sermonPrep.preach")
                Menu {
                    Button("Export Preparation as Markdown…") { markdown = MarkdownFile(text: preparationMarkdown(prep, session: session)) }
                    Button("Print or Save Preparation as PDF") {
                        // Built from the parts, so the manuscript's footnotes are numbered once.
                        StudyDocumentSheet.print(SermonPreps.printHTML(title: prep.displayTitle, passage: prep.passage, fields: session.texts,
                                                                       manuscript: script?.text ?? "", footnotes: script?.footnotes ?? []),
                                                 title: prep.displayTitle)
                    }
                    if let script {
                        Divider()
                        Text("The manuscript alone")
                        ManuscriptExportMenuItems(title: prep.displayTitle, session: script, markdown: $markdown, word: $word)
                    }
                    Divider()
                    Button("Move to Trash", role: .destructive) {
                        _ = session.save(model.actions); _ = script?.save(model.actions)
                        if model.save({ try model.actions.trashSermonPrep(uid) }) {
                            model.showMessage("“\(prep.displayTitle)” moved to Trash", action: .init(title: "Undo") { [weak model] in
                                _ = model?.save { try model?.actions.trashSermonPrep(uid, restore: true) }
                            })
                        }
                    }
                    .disabled(prep.deletedAt != nil)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.button).buttonStyle(.borderless).fixedSize()
                .accessibilityLabel("Preparation actions")
                .accessibilityIdentifier("sermonPrep.menu")
                if !inTab { SheetDone { saveTitle(); _ = session.save(model.actions); dismiss() } }
            }
            if prep.deletedAt != nil {
                Text("This preparation is in Trash. Restore it from the Trash page to write in it.").font(Theme.small).foregroundStyle(Theme.muted)
            }
        }
    }

    private func preparationMarkdown(_ prep: SermonPrep, session: SermonPrepSession) -> String {
        SermonPreps.markdown(title: prep.displayTitle, passage: prep.passage, fields: session.texts,
                             manuscript: script?.text ?? "", footnotes: script?.footnotes ?? [])
    }

    // MARK: Steps

    private func steps(_ prep: SermonPrep, session: SermonPrepSession) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(SermonPrepStep.allCases) { step in
                AnyView(section(step, prep: prep, session: session)).id("step." + step.rawValue)
            }
        }
        .disabled(prep.deletedAt != nil)
    }

    private func section(_ step: SermonPrepStep, prep: SermonPrep, session: SermonPrepSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(step.title).font(Theme.zoneTitle)
                Spacer()
                if step.takesHandwriting {
                    Button { writeByHand(step, prep: prep) } label: { Label("Write by Hand", systemImage: "pencil.and.scribble") }
                        .buttonStyle(.borderless).font(Theme.small)
                        .disabled(prep.passage == nil)
                        .help("A handwritten note on the whole passage, linked here")
                        .accessibilityIdentifier("sermonPrep.handwrite." + step.rawValue)
                }
            }
            Text(step.guide).font(Theme.small).foregroundStyle(Theme.muted)
            if step == .text { AnyView(textStep(prep)) }
            if step == .manuscript {
                if let script {
                    let trashed = model.actions.manuscript(script.uid)?.deletedAt != nil
                    if trashed {
                        HStack {
                            Text("This preparation's manuscript is in Trash. Restore it to write in it.").font(Theme.small).foregroundStyle(Theme.muted)
                            Button("Restore") { model.save { try model.actions.trashManuscript(script.uid, restore: true) } }
                                .buttonStyle(.borderless).font(Theme.small)
                                .accessibilityIdentifier("sermonPrep.manuscript.restore")
                        }
                    }
                    ManuscriptEditor(session: script, wide: false)
                        .disabled(trashed)
                    Button("Open the Manuscript in Its Own Tab") { _ = script.save(model.actions); model.openWritingPage(.manuscript(script.uid)) }
                        .buttonStyle(.borderless).font(Theme.small)
                }
            }
            ForEach(step.fields, id: \.self) { field in
                SermonPrepFieldEditor(session: session, field: field, labelled: step.fields.count > 1 || step == .text) { versionsOf = field }
            }
            let links = prep.links.filter { $0.step == step.rawValue }.compactMap { model.actions.note($0.note) }.filter { $0.deletedAt == nil }
            if !links.isEmpty {
                ForEach(links, id: \.uid) { note in
                    Button { model.open(note) } label: { Label(note.title.isEmpty ? "Handwritten note on " + note.anchor.reference : note.title, systemImage: "pencil.and.scribble") }
                        .buttonStyle(.borderless).font(Theme.small)
                }
            }
        }
    }

    private func textStep(_ prep: SermonPrep) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Passage, such as Romans 8:28–30", text: $passageText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { setPassage() }
                    .accessibilityIdentifier("sermonPrep.passage")
                Button("Set") { setPassage() }.disabled(passageText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let passageProblem { Text(passageProblem).font(Theme.small).foregroundStyle(.red) }
            if let p = prep.passage {
                let verses = SundayPreparation.comingPassage(p) { model.library.chapter($0, $1) }
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(verses) { part in
                        ForEach(part.verses ?? []) { v in
                            (Text("\(part.number):\(v.number) ").font(Theme.small).foregroundStyle(Theme.muted) + Text(v.missing ? "(not in this NASB95)" : v.text).font(.study(15)))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.card))
                HStack {
                    Stepper(value: Binding(get: { prep.targetMinutes }, set: { v in model.save { try model.actions.changeSermonPrep(uid, targetMinutes: v) } }),
                            in: 0...120, step: 5) {
                        Text(prep.targetMinutes == 0 ? "No target length" : "Target length: \(prep.targetMinutes) minutes").font(Theme.small)
                    }
                    .fixedSize()
                    .accessibilityIdentifier("sermonPrep.target")
                }
            }
        }
    }

    private func setPassage() {
        let books = model.books.map { ($0.name, $0.chapters) }
        switch References.parse(passageText, books: books) {
        case .passage(let ref):
            passageProblem = nil
            model.save { try model.actions.changeSermonPrep(uid, passage: .some(ref)) }
            passageText = ref.formatted
        case .problem(let p): passageProblem = p
        case nil: passageProblem = "That isn't a passage of the Bible"
        }
    }

    /// Write by Hand: an ordinary handwritten note on the preparation's whole passage, its title naming
    /// the step and the preparation, in the drawing box; linked here once he saves it.
    private func writeByHand(_ step: SermonPrepStep, prep: SermonPrep) {
        _ = session?.save(model.actions)
        model.writeSermonPrepByHand(uid, step: step)
    }
}

/// Watches a preparation's typing (the pause save, the 5-minute rule) from a view of its own.
private struct SermonPrepAutosave: View {
    @Environment(AppModel.self) private var model
    let session: SermonPrepSession
    @State private var edits = 0

    var body: some View {
        Color.clear
            .onChange(of: session.texts) { session.typed(); edits += 1 }
            .task(id: edits) {
                guard edits > 0, session.isDirty else { return }
                if session.overdue() { _ = session.save(model.actions); return }
                try? await Task.sleep(for: .seconds(ManuscriptSession.pause))
                guard !Task.isCancelled else { return }
                _ = session.save(model.actions)
            }
            .accessibilityHidden(true)
    }
}

/// "Not saved yet" or the last save's word, on its own so typing redraws only this.
private struct SermonPrepStatus: View {
    let session: SermonPrepSession
    var body: some View {
        Text(session.isDirty ? "Not saved yet" : session.status)
            .font(Theme.small)
            .foregroundStyle(session.status.hasPrefix("Not saved") ? Color.red : Theme.muted)
            .accessibilityIdentifier("sermonPrep.status")
    }
}

/// One step's typed field, its Earlier Versions… and the two-device choice.
private struct SermonPrepFieldEditor: View {
    @Environment(AppModel.self) private var model
    let session: SermonPrepSession
    let field: SermonPrepField
    let labelled: Bool
    let showVersions: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if labelled { Text(field.label).font(Theme.label) }
                Spacer()
                Button("Earlier Versions…") { _ = session.save(model.actions); showVersions() }
                    .buttonStyle(.borderless).font(Theme.small)
                    .accessibilityIdentifier("sermonPrep.earlier." + field.rawValue)
            }
            if session.hasTwoVersions(field) {
                AnyView(twoVersions)
            }
            TextEditor(text: Binding(get: { session.text(field) }, set: { session.texts[field] = $0 }))
                .font(.study(16))
                .scrollContentBackground(.hidden)
                .frame(minHeight: field == .subject || field == .complement ? 54 : 110)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.card))
                .accessibilityIdentifier("sermonPrep.field." + field.rawValue)
        }
    }

    private var twoVersions: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Edited on two devices; each version is kept. Choose one to go on from.").font(Theme.small).foregroundStyle(.orange)
            ForEach(model.actions.sermonPrepHeads(session.uid, field), id: \.uid) { head in
                HStack {
                    Text(head.createdAt.formatted(date: .abbreviated, time: .shortened) + (head.device.isEmpty ? "" : " · " + head.device)).font(Theme.small)
                    Text(String(head.text.prefix(60))).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                    Spacer()
                    Button("Use this version") { do { try session.keep(field, head.uid, model.actions) } catch { model.report(error) } }
                        .buttonStyle(.borderless).font(Theme.small)
                }
            }
        }
    }
}

extension SermonPrepField: Identifiable { var id: String { rawValue } }

/// Earlier Versions… of one step's field: every revision, newest first, with Bring Back.
struct SermonPrepVersionsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: SermonPrepSession
    let field: SermonPrepField

    var body: some View {
        let revisions = model.actions.sermonPrepRevisions(session.uid, field)
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Earlier Versions…").font(.headline); Text(field.label).foregroundStyle(Theme.muted); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
            List(revisions, id: \.uid) { r in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.createdAt.formatted(date: .abbreviated, time: .shortened) + (r.device.isEmpty ? "" : " · " + r.device) + (r.author == "claude" ? " · Claude" : ""))
                            .font(Theme.label)
                        Text(r.text).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(4)
                    }
                    Spacer()
                    Button("Bring Back") { do { try session.bringBack(field, r.uid, model.actions); dismiss() } catch { model.report(error) } }
                        .buttonStyle(.borderless)
                }
            }
            if revisions.isEmpty { Text("Nothing saved in this step yet.").foregroundStyle(Theme.muted) }
        }
        .padding(18)
        .sheetSize(minWidth: 520, minHeight: 400)
    }
}

/// Sermon preparations: every live preparation, latest first, and New Preparation. Trash is the app's
/// one Trash page.
struct SermonPrepShelf: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab

    var body: some View {
        let _ = model.revision
        let preps = model.actions.sermonPreps()
        NavigationStack {
            List {
                Section {
                    Button { model.prepareSermon() } label: { Label("New Preparation on the Passage Being Read", systemImage: "plus") }
                        .accessibilityIdentifier("sermonPreps.new")
                }
                Section {
                    if preps.isEmpty {
                        Text("A sermon preparation is a page for one text: its exegesis, main point, outlines, illustrations and manuscript, with what you already have on the passage beside it.")
                            .font(Theme.small).foregroundStyle(Theme.muted)
                    }
                    ForEach(preps, id: \.uid) { p in
                        Button { model.openSermonPrep(uid: p.uid) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayTitle).font(Theme.cardTitle).foregroundStyle(Theme.ink)
                                Text((p.passage?.formatted ?? "No passage yet") + " · changed " + p.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(Theme.small).foregroundStyle(Theme.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Move to Trash", role: .destructive) { model.save { try model.actions.trashSermonPrep(p.uid) } } }
                        .accessibilityIdentifier("sermonPreps.row." + p.uid)
                    }
                }
            }
            .navigationTitle("Sermon preparations")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { if !inTab { ToolbarItem(placement: .confirmationAction) { SheetDone { dismiss() } } } }
        }
        .accessibilityIdentifier("sermonPreps.page")
    }
}
