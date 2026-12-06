import SwiftUI
import UniformTypeIdentifiers

// A manuscript's tab (lane w1-writing): its title, the one editor, the research tray beside it where
// the tile is wide (a sheet where it's narrow), and its exports in the head's ⋯.

/// A Word document for the file exporter.
struct WordDocumentFile: FileDocument {
    static var readableContentTypes: [UTType] { [UTType(filenameExtension: "docx") ?? .data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// The exports of a manuscript's words (shared by the manuscript's page and a preparation's step).
struct ManuscriptExportMenuItems: View {
    let title: String
    let session: ManuscriptSession
    @Binding var markdown: MarkdownFile?
    @Binding var word: WordDocumentFile?

    var body: some View {
        Button("Export Markdown…") {
            markdown = MarkdownFile(text: ManuscriptExport.markdown(title: title, body: session.text, footnotes: session.footnotes))
        }
        Button("Word Document (.docx)…") {
            word = WordDocumentFile(data: ManuscriptExport.docx(title: title, body: session.text, footnotes: session.footnotes))
        }
        Button("Print or Save as PDF") {
            StudyDocumentSheet.print(ManuscriptExport.html(title: title, body: session.text, footnotes: session.footnotes), title: title)
        }
    }
}

struct ManuscriptPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    let uid: String
    @State private var session: ManuscriptSession?
    @State private var title = ""
    @State private var trayShown = true
    @State private var traySheet = false
    @State private var markdown: MarkdownFile?
    @State private var word: WordDocumentFile?
    @FocusState private var titleFocused: Bool

    var body: some View {
        let _ = model.revision
        let m = model.actions.manuscript(uid)
        Group {
            if let m, let session {
                GeometryReader { geo in
                    let wide = geo.size.width >= 760
                    VStack(alignment: .leading, spacing: 10) {
                        head(m, session: session, wide: wide)
                        if m.deletedAt != nil {
                            Text("This manuscript is in Trash. Restore it from the Trash page to write in it.")
                                .font(Theme.small).foregroundStyle(Theme.muted)
                        }
                        HStack(alignment: .top, spacing: 14) {
                            // The editor takes the height the tab offers (proposed, never measured):
                            // the text scrolls inside it, the outline beside it stays in view.
                            ManuscriptEditor(session: session, wide: wide && geo.size.width >= 980 || (wide && !trayShown), fill: true)
                                .disabled(m.deletedAt != nil)
                                .frame(maxHeight: .infinity, alignment: .top)
                            if wide && trayShown {
                                ManuscriptTray(uid: uid, session: session)
                                    .frame(width: 280)
                            }
                        }
                    }
                    .padding(14)
                }
            } else if m == nil {
                Text("This manuscript isn't on this device yet.").foregroundStyle(Theme.muted).padding()
            } else {
                Color.clear
            }
        }
        .onAppear {
            if session == nil, m != nil { session = model.writing.manuscriptSession(uid) }
            title = Manuscripts.shownTitle(m?.title ?? "")
        }
        // The record may arrive by sync after the tab opened: the page fills in then.
        .onChange(of: m != nil) { if session == nil, m != nil { session = model.writing.manuscriptSession(uid); title = Manuscripts.shownTitle(m?.title ?? "") } }
        .onChange(of: m?.title) { if let t = m?.title { title = Manuscripts.shownTitle(t) } }
        .sheet(isPresented: $traySheet) {
            if let session { NavigationStack { ManuscriptTray(uid: uid, session: session).padding().toolbar { ToolbarItem(placement: .confirmationAction) { SheetDone { traySheet = false } } } } }
        }
        .fileExporter(isPresented: Binding(get: { markdown != nil }, set: { if !$0 { markdown = nil } }), document: markdown,
                      contentType: UTType(filenameExtension: "md") ?? .plainText, defaultFilename: ManuscriptExport.fileName(title)) { _ in markdown = nil }
        .fileExporter(isPresented: Binding(get: { word != nil }, set: { if !$0 { word = nil } }), document: word,
                      contentType: UTType(filenameExtension: "docx") ?? .data, defaultFilename: ManuscriptExport.fileName(title)) { _ in word = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manuscript.page")
    }

    private func head(_ m: Manuscript, session: ManuscriptSession, wide: Bool) -> some View {
        HStack(spacing: 10) {
            TextField("Title", text: $title, prompt: Text(Manuscripts.untitled))
                .textFieldStyle(.plain)
                .font(.study(22).weight(.semibold))
                .focused($titleFocused)
                .onSubmit(rename)
                // w1-wave review: a name typed and left (a click into the text) is kept too.
                .onChange(of: titleFocused) { if !titleFocused { rename() } }
                .accessibilityIdentifier("manuscript.title")
            Spacer()
            Button { if wide { trayShown.toggle() } else { traySheet = true } } label: {
                Label("Research tray", systemImage: "tray.full")
            }
            .buttonStyle(.borderless)
            .help("Notes and clippings gathered beside the manuscript")
            .accessibilityIdentifier("manuscript.trayToggle")
            Menu {
                ManuscriptExportMenuItems(title: m.title, session: session, markdown: $markdown, word: $word)
                Divider()
                Button("Rename") { titleFocused = true }
                Button("Move to Trash", role: .destructive) {
                    _ = session.save(model.actions)
                    if model.save({ try model.actions.trashManuscript(uid) }) {
                        model.showMessage("“\(m.title)” moved to Trash", action: .init(title: "Undo") { [weak model] in
                            _ = model?.save { try model?.actions.trashManuscript(uid, restore: true) }
                        })
                    }
                }
                // A preparation's manuscript goes to Trash with its preparation, never on its own.
                .disabled(m.deletedAt != nil || belongsToLivePrep(m))
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.button).buttonStyle(.borderless).fixedSize()
            .accessibilityLabel("Manuscript actions")
            .accessibilityIdentifier("manuscript.menu")
            if !inTab { SheetDone { _ = session.save(model.actions); dismiss() } }
        }
    }

    private func belongsToLivePrep(_ m: Manuscript) -> Bool {
        !m.prepUID.isEmpty && model.actions.sermonPrep(m.prepUID).map { $0.deletedAt == nil } == true
    }

    private func rename() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = model.actions.manuscript(uid), !name.isEmpty, name != m.title else {
            title = model.actions.manuscript(uid).map { Manuscripts.shownTitle($0.title) } ?? title; return
        }
        model.save { try model.actions.retitleManuscript(uid, to: name) }
    }
}

/// The research tray: Gather… a notebook, tag or clipping collection; their notes and clippings, each
/// with Add (at the editor's cursor, with its footnote).
struct ManuscriptTray: View {
    @Environment(AppModel.self) private var model
    let uid: String
    let session: ManuscriptSession

    /// What the tray gathers, read after the tray draws and again when the study changes (never in
    /// its body: every note's current words are read for it).
    @State private var items: [ManuscriptTrayItem] = []

    var body: some View {
        let _ = model.revision
        let tray = model.actions.manuscript(uid)?.tray ?? []
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Research tray").font(Theme.label)
                Spacer()
                gatherMenu(tray)
            }
            ForEach(tray) { source in
                HStack {
                    Text(model.actions.manuscriptTrayName(source) ?? "Removed").font(Theme.small).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { set(tray.filter { $0 != source }) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Take out of the tray")
                }
            }
            if tray.isEmpty {
                Text("Gather a notebook, a tag or a clipping collection to have its notes and clippings here while you write.")
                    .font(Theme.small).foregroundStyle(Theme.faint)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(Theme.small.weight(.semibold)).lineLimit(1)
                            Text(item.words).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(4)
                            Button("Add") { model.addToManuscript(uid, item.insert) }
                                .buttonStyle(.borderless).font(Theme.small)
                                .accessibilityIdentifier("manuscript.tray.add." + item.id)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.card))
                    }
                }
            }
        }
        .task(id: "\(model.revision)|" + tray.map { $0.kind + ":" + $0.uid }.joined(separator: ",")) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            items = model.actions.manuscriptTrayItems(tray)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manuscript.tray")
    }

    private func gatherMenu(_ tray: [ManuscriptTraySource]) -> some View {
        Menu("Gather…") {
            let notebooks = model.actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
            let tags = model.actions.fetch(Tag.self).filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
            let collections = ((try? model.actions.clippingCollections()) ?? []).filter { $0.deletedAt == nil }
            Section("Notebooks") {
                ForEach(notebooks, id: \.uid) { nb in Button(nb.name) { add(.init(kind: "notebook", uid: nb.uid), to: tray) } }
            }
            Section("Tags") {
                ForEach(tags, id: \.uid) { t in Button("#" + t.name) { add(.init(kind: "tag", uid: t.uid), to: tray) } }
            }
            Section("Clipping collections") {
                ForEach(collections, id: \.uid) { c in Button(c.title) { add(.init(kind: "collection", uid: c.uid), to: tray) } }
            }
        }
        .menuStyle(.button).buttonStyle(.borderless).fixedSize().font(Theme.small)
        .accessibilityIdentifier("manuscript.gather")
    }

    private func add(_ source: ManuscriptTraySource, to tray: [ManuscriptTraySource]) {
        guard !tray.contains(source) else { return }
        set(tray + [source])
    }
    private func set(_ tray: [ManuscriptTraySource]) { model.save { try model.actions.setManuscriptTray(uid, tray) } }
}
