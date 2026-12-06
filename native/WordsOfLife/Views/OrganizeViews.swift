import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Organizing in the native app (Organizing.swift, StudyDocuments.swift; the web app's Notes &
/// highlights sidebar, Select and Study document).

/// In the app's sidebar: saved filters, notebooks and tags, each with how much it holds; a click
/// shows them in All notes. Notebooks and tags can be renamed, introduced or removed from here.
/// On the rail (SidebarParts.swift): notebooks as rows with their counts, tags as chips, each
/// section folding, the one All notes shows in the rail's chosen colour.
struct OrganizeSidebarSections: View {
    @Environment(AppModel.self) private var model
    @State private var prompt: PromptRequest?
    @State private var introducing: Tag?
    @AppStorage("railFilters", store: AppModel.viewDefaults) private var filtersOpen = true
    @AppStorage("railNotebooks", store: AppModel.viewDefaults) private var notebooksOpen = true
    @AppStorage("railTags", store: AppModel.viewDefaults) private var tagsOpen = true

    var body: some View {
        let saved = model.savedFilters()
        let notebooks = model.actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let tags = model.actions.fetch(Tag.self).filter { $0.deletedAt == nil }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        Group {
            if !saved.isEmpty {
                Section(isExpanded: $filtersOpen) {
                    ForEach(saved, id: \.uid) { s in
                        row(s.name, count: model.railCount(s.filter), icon: "line.3.horizontal.decrease.circle",
                            chosen: model.showingAll && model.activeSavedFilterUID == s.uid) { model.apply(s) }
                            .contextMenu {
                                Button("Rename…") {
                                    prompt = PromptRequest(title: "Rename “\(s.name)”", initial: s.name) { model.renameSavedFilter(s, to: $0) }
                                }
                                Button("Remove", role: .destructive) { model.removeFilter(s) }
                            }
                    }
                } header: {
                    RailHeading("Saved filters", open: $filtersOpen)
                }
            }
            // Always there, empty or not, so the heading's + can make the first one.
            Section(isExpanded: $notebooksOpen) {
                if notebooks.isEmpty {
                    RailRow(title: "New notebook", symbol: "plus", faded: true, staysOpen: true) { newNotebook() }
                }
                ForEach(notebooks, id: \.uid) { n in
                    row(n.name, count: model.railCount(NoteFilter(notebookUID: n.uid, view: "All")), icon: "folder",
                        chosen: shows(notebook: n.uid)) {
                        show(NoteFilter(notebookUID: n.uid, view: "All"))
                    }
                    .contextMenu {
                        Button("Rename…") {
                            prompt = PromptRequest(title: "Rename the notebook “\(n.name)”", initial: n.name) { name in
                                model.save { try model.actions.rename(n, to: name) }
                            }
                        }
                        Button("Remove", role: .destructive) {
                            if model.save({ try model.actions.remove(n) }) { model.message = "“\(n.name)” is in Trash; what was filed in it stays" }
                        }
                    }
                }
            } header: {
                RailHeading("Notebooks", open: $notebooksOpen,
                            add: RailAdd(label: "New notebook", id: "rail.new.notebook") { newNotebook() })
            }
            if !tags.isEmpty {
                Section(isExpanded: $tagsOpen) {
                    // The tags as chips, each with how much it holds.
                    FlowLayout(spacing: 6) {
                        ForEach(tags, id: \.uid) { tag in
                            Button {
                                show(NoteFilter(tagUID: tag.uid, view: "All"))
                            } label: {
                                RailChip(text: "#" + tag.name, detail: "\(model.railCount(NoteFilter(tagUID: tag.uid, view: "All")))",
                                         chosen: model.showingAll && model.activeSavedFilterUID == nil && model.filter.tagUID == tag.uid)
                            }
                            .buttonStyle(.plain)
                            .help("Your notes and highlights tagged #\(tag.name)")
                            .contextMenu {
                                Button("Rename…") {
                                    prompt = PromptRequest(title: "Rename the tag #\(tag.name)", initial: tag.name) { name in
                                        model.save { try model.actions.rename(tag, to: name) }
                                    }
                                }
                                Button(tag.introduction.isEmpty ? "Write an introduction…" : "Edit the introduction…") { introducing = tag }
                                Button("Remove", role: .destructive) {
                                    if model.save({ try model.actions.remove(tag) }) { model.message = "#\(tag.name) is in Trash; what was tagged with it stays" }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .railRow()
                } header: {
                    RailHeading("Tags", open: $tagsOpen)
                }
            }
        }
        .sheet(item: $prompt) { p in TextPrompt(title: p.title, detail: p.detail, placeholder: p.placeholder, action: p.action, text: p.initial, done: p.done).windowScheme() }
        .sheet(item: $introducing) { tag in
            IntroductionEditor(name: "#" + tag.name, text: tag.introduction) { value in
                model.save {
                    tag.introduction = value
                    tag.updatedAt = .now
                    try model.context.save()
                }
            }
            .windowScheme()
        }
    }

    /// Asks its name, makes it (or finds the one of that name) and shows it in All notes, empty and
    /// ready to file into. The sidebar steps aside on the iPad once it's made, as a row's click does.
    private func newNotebook() {
        prompt = PromptRequest(title: "New notebook", placeholder: "Name", action: "Create") { name in
            var made: Notebook?
            guard model.save({ made = try model.actions.notebook(named: name) }), let made else { return }
            show(NoteFilter(notebookUID: made.uid, view: "All"))
            model.sidebarAway += 1
        }
    }

    private func row(_ name: String, count: Int, icon: String, chosen: Bool, open: @escaping () -> Void) -> some View {
        RailRow(title: name, symbol: icon, count: count, chosen: chosen, action: open)
    }

    /// All notes is showing this notebook (chosen here, not through a saved filter).
    private func shows(notebook uid: String) -> Bool {
        model.showingAll && model.activeSavedFilterUID == nil && model.filter.notebookUID == uid
    }

    private func show(_ filter: NoteFilter) {
        model.showAllNotes(filter)
    }
}

/// Your own words on a notebook's or tag's topic.
struct IntroductionEditor: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    @State var text: String
    let save: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Introduction to \(name)").font(.headline)
            TextEditor(text: $text).frame(minHeight: 180).scrollContentBackground(.hidden)
                .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save introduction") {
                    save(String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10000)))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .sheetSize(minWidth: 420, minHeight: 300)
    }
}

/// In Trash: removed notebooks and tags, to restore (everything filed comes back with them) or,
/// when nothing uses them any more, to delete for good.
struct RemovedContainersSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let notebooks = model.actions.fetch(Notebook.self).filter { $0.deletedAt != nil }
        let tags = model.actions.fetch(Tag.self).filter { $0.deletedAt != nil }
        if !notebooks.isEmpty || !tags.isEmpty {
            Section("Removed notebooks and tags") {
                ForEach(notebooks, id: \.uid) { n in
                    container(Label(n.name, systemImage: "folder"), keeps: model.actions.keepsNotebook(n),
                              restore: { try model.actions.remove(n, restore: true) }, delete: { try model.actions.deleteForGood(n) })
                }
                ForEach(tags, id: \.uid) { tag in
                    container(Label("#" + tag.name, systemImage: "tag"), keeps: model.actions.keepsTag(tag),
                              restore: { try model.actions.remove(tag, restore: true) }, delete: { try model.actions.deleteForGood(tag) })
                }
            }
        }
    }

    private func container(_ label: Label<Text, Image>, keeps: String?, restore: @escaping () throws -> Void,
                           delete: @escaping () throws -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                label
                if let keeps { Text(keeps).font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer()
            Button("Restore") { model.save(restore) }
            if keeps == nil {
                Button("Delete for good", role: .destructive) { model.save(delete) }
            }
        }
    }
}

/// Above the list while selecting: how many are chosen, and filing, tagging, untagging and Undo.
/// In one row where it fits; in a narrow notes column (the iPad's, Split View) the count goes
/// above the buttons, and narrower still the buttons fold into one Actions menu.
struct BulkBar: View {
    @Environment(AppModel.self) private var model
    @State private var prompt: PromptRequest?

    var body: some View {
        let notebooks = model.actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
        let tags = model.actions.fetch(Tag.self).filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                count
                Spacer()
                buttons(notebooks: notebooks, tags: tags)
            }
            VStack(alignment: .leading, spacing: 6) {
                count
                HStack(spacing: 10) { buttons(notebooks: notebooks, tags: tags) }
            }
            HStack(spacing: 10) {
                count
                Spacer()
                Menu("Actions") { actions(notebooks: notebooks, tags: tags) }.fixedSize()
            }
        }
        .disabled(model.selectedItems.isEmpty && model.lastBulk == nil)
        .padding(.horizontal, 10)
        .font(.caption)
        .sheet(item: $prompt) { p in TextPrompt(title: p.title, detail: p.detail, placeholder: p.placeholder, action: p.action, text: p.initial, done: p.done).windowScheme() }
    }

    private var count: some View {
        #if os(iOS)
        Text(model.selectedItems.isEmpty ? "Tap cards to choose them" : "\(model.selectedItems.count) chosen").lineLimit(1)
        #else
        Text(model.selectedItems.isEmpty ? "Click cards to choose them" : "\(model.selectedItems.count) chosen").lineLimit(1)
        #endif
    }

    private func fileMenu(_ notebooks: [Notebook]) -> some View {
        Menu("File in") {
            Button("Unfiled") { model.fileSelected(in: nil) }
            ForEach(notebooks, id: \.uid) { n in Button(n.name) { model.fileSelected(in: n) } }
            Divider()
            Button("New notebook…") {
                prompt = PromptRequest(title: "New notebook", action: "File them") { name in
                    if let book = try? model.actions.notebook(named: name) { model.fileSelected(in: book) }
                }
            }
        }
    }

    private func untagMenu(_ tags: [Tag]) -> some View {
        Menu("Remove tag") {
            ForEach(tags, id: \.uid) { tag in Button("#" + tag.name) { model.untagSelected(tag) } }
        }
        .disabled(tags.isEmpty)
    }

    private var addTag: some View {
        Button("Add tag…") { prompt = PromptRequest(title: "Tag the chosen items", placeholder: "Tag", action: "Add") { model.tagSelected($0) } }
    }

    @ViewBuilder private func buttons(notebooks: [Notebook], tags: [Tag]) -> some View {
        fileMenu(notebooks).fixedSize()
        addTag.fixedSize()
        untagMenu(tags).fixedSize()
        Button("Undo") { model.undoBulk() }.disabled(model.lastBulk == nil).fixedSize()
    }

    @ViewBuilder private func actions(notebooks: [Notebook], tags: [Tag]) -> some View {
        fileMenu(notebooks)
        addTag
        untagMenu(tags)
        Divider()
        Button("Undo") { model.undoBulk() }.disabled(model.lastBulk == nil)
    }
}

/// A Markdown file to save.
struct MarkdownFile: FileDocument {
    static var readableContentTypes: [UTType] { [UTType(filenameExtension: "md") ?? .plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

/// Study document: what the list shows (or the cards chosen) as a readable study in Bible order,
/// to print or save as PDF, or to save as Markdown.
struct StudyDocumentSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var fullVerses = false
    @State private var includeMarks = true
    @State private var saving: MarkdownFile?
    // w1-studies: a study made into its Study document (S21), the same sheet with a shape picker in
    // place of the two toggles (StudyRunDocument, Model/StudyWorkflowsDocument.swift).
    var studyRunUID: String? = nil
    @State private var shape: StudyRunDocument.Shape?
    // end w1-studies

    var body: some View {
        // w1-studies: a study that's in Trash or gone says so, never the notes list's document.
        if let uid = studyRunUID, StudyRunDocument.liveRun(uid, actions: model.actions) == nil {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Study document").font(.headline)
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Text("This study isn't here").font(.body.weight(.semibold))
                Text("It may be in Trash, or removed on another device. Restore it from Saved studies to make its document.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(20).sheetSize(minWidth: 420, minHeight: 200)
            .accessibilityIdentifier("studyDocument.missing")
        } else {
            document
        }
    }

    @ViewBuilder private var document: some View {
        // w1-studies
        let run = studyRunUID.flatMap { StudyRunDocument.liveRun($0, actions: model.actions) }
        let doc = run.map { StudyRunDocument.build(run: $0, shape: shape ?? StudyRunDocument.defaultShape($0.builtInID), title: title,
                                                   actions: model.actions, library: model.library) }
            ?? model.studyDocument(title: title, fullVerses: fullVerses, includeMarks: includeMarks)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Study document").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            if let run {  // w1-studies
                Picker("Shape", selection: Binding(get: { shape ?? StudyRunDocument.defaultShape(run.builtInID) }, set: { shape = $0 })) {
                    ForEach(StudyRunDocument.Shape.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).accessibilityIdentifier("studyDocument.shape")
                Text("\(doc.notes) \(doc.notes == 1 ? "answer" : "answers"), in the study's order. Only saved words go in; Trash is never included.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
            Toggle("Full verses (the chosen words marked)", isOn: $fullVerses)
            Toggle("Highlights without notes", isOn: $includeMarks)
            Text("\(doc.notes) \(doc.notes == 1 ? "note" : "notes") and \(doc.highlights) \(doc.highlights == 1 ? "highlight" : "highlights"), in Bible order"
                 + (model.selecting && !model.selectedItems.isEmpty ? " (the cards you chose)" : "") + ". Trash is never included.")
                .font(.caption).foregroundStyle(.secondary)
            }
            List {
                ForEach(Array(doc.sections.enumerated()), id: \.offset) { _, section in
                    Section(section.title) {
                        ForEach(Array(section.entries.enumerated()), id: \.offset) { _, e in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.reference).font(.caption.bold()).foregroundStyle(Theme.accent)
                                if !e.quote.isEmpty { Text(Quotation.marked(e.quote)).font(.reading(13).italic()).lineLimit(2) }
                                if !e.verses.isEmpty {  // w1-studies: a study's passage
                                    Text(e.verses.map { "\($0.number) \($0.text)" }.joined(separator: " ")).font(.reading(13)).lineLimit(3)
                                }
                                if let body = e.body { NoteBody(text: body, compact: true).font(.caption) }
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 220)
            HStack {
                Button { Self.print(doc.printable(drawing: { Self.png($0, model) }), title: doc.title) } label: {
                    Label("Print or save as PDF", systemImage: "printer")
                }
                .buttonStyle(.borderedProminent)
                Button { saving = MarkdownFile(text: doc.markdown(drawing: { Self.svgLink($0, model) })) } label: { Label("Markdown…", systemImage: "square.and.arrow.down") }
            }
        }
        .padding(20)
        .sheetSize(minWidth: 520, minHeight: 560)
        .onAppear { if title.isEmpty { title = run?.title ?? model.studyDocumentTitle } }
        .fileExporter(isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), document: saving,
                      contentType: UTType(filenameExtension: "md") ?? .plainText, defaultFilename: doc.filename) { result in
            if case .failure(let error) = result { model.report(error) } else { model.message = "Study saved as Markdown" }
        }
    }

    /// A drawing for Markdown: its SVG, inside the file, so the document stands alone.
    @MainActor static func svgLink(_ id: String, _ model: AppModel) -> String {
        guard let data = model.actions.drawing(id) else { return "" }
        return "data:image/svg+xml;base64," + Data(DrawingFormat.svg(data).utf8).base64EncodedString()
    }

    /// A drawing for printing: a picture on light paper.
    @MainActor static func png(_ id: String, _ model: AppModel) -> String {
        guard let data = model.actions.drawing(id) else { return "" }
        let area = DrawingPicture.area(data)
        let renderer = ImageRenderer(content: DrawingPicture(data: data).frame(width: 500, height: 500 * area.height / max(area.width, 1))
            .environment(\.colorScheme, .light).environment(model))
        renderer.scale = 2
        #if os(macOS)
        guard let tiff = renderer.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return "" }
        #else
        guard let png = renderer.uiImage?.pngData() else { return "" }
        #endif
        return "data:image/png;base64," + png.base64EncodedString()
    }

    @MainActor static func print(_ html: String, title: String) {
        #if os(macOS)
        guard let text = NSAttributedString(html: Data(html.utf8), documentAttributes: nil) else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        info.topMargin = 48
        info.bottomMargin = 48
        info.leftMargin = 54
        info.rightMargin = 54
        info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = true
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.textStorage?.setAttributedString(text)
        view.backgroundColor = .white
        view.sizeToFit()
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        operation.run()
        #else
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = title
        controller.printInfo = info
        controller.printFormatter = UIMarkupTextPrintFormatter(markupText: html)
        controller.present(animated: true)
        #endif
    }
}
