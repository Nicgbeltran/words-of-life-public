import SwiftUI

// Sermon page templates on screen (idea 31, Model/SermonTemplates.swift): the menu that starts a
// page from one (the sermon page's capture, and for the Sermon button), the list to choose this
// device's template, and the editor for his own (or a built-in, kept as his edit).

/// A menu of the templates. Choosing one makes it the template this device starts sermons with
/// (the last one chosen, as GoodNotes keeps the last paper) and, with `.capture`, starts a sermon
/// on it at once (the Sermon button's menu: `model.startSermonCapture(template:)`), with `.page`
/// starts a page of the sermon you're in on it; with `.choose` it only chooses. "Templates…"
/// opens the list to make or change them.
struct SermonTemplateMenu<Label: View>: View {
    enum Use { case capture, page(part: String, handwritten: Bool), choose }
    @Environment(AppModel.self) private var model
    var use: Use = .choose
    @ViewBuilder let label: () -> Label
    @State private var managing = false

    var body: some View {
        Menu {
            let chosen = model.defaultSermonTemplateID
            Section(heading) {
                ForEach(model.pageTemplates()) { t in
                    Button { pick(t) } label: {
                        if t.id == chosen { SwiftUI.Label(t.name, systemImage: "checkmark") } else { Text(t.name) }
                    }
                }
            }
            Divider()
            Button("Templates…") { managing = true }
        } label: { label() }
        .sheet(isPresented: $managing) { SermonTemplatesSheet() }
    }

    private var heading: String {
        switch use {
        case .capture: "Start a sermon on"
        case .page: "Start the page as"
        case .choose: "New sermons start as"
        }
    }

    private func pick(_ t: SermonPageTemplate) {
        model.defaultSermonTemplateID = t.id
        switch use {
        case .capture: model.startSermonCapture(template: t.id)
        case .page(let part, let handwritten): model.addSermonPage(part: part, handwritten: handwritten, template: t.id)
        case .choose: model.message = "New sermons on this \(Device.kind) start as “\(t.name)”"
        }
    }
}

/// A template's page, small: its paper and headings as the drawing box will open it.
struct TemplatePagePreview: View {
    let template: SermonPageTemplate
    var width: CGFloat = 70

    var body: some View {
        Group {
            if let page = template.page {
                DrawingPicture(data: page)
                    .frame(width: width, height: width * CGFloat(page.height) / CGFloat(max(1, page.width)))
            } else {
                Image(systemName: "doc").font(.title2).foregroundStyle(.secondary)
                    .frame(width: width, height: width * 0.7)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
        .accessibilityHidden(true)
    }
}

/// Every template: choose the one this device starts sermons with, change one (a built-in is kept
/// as his edit, with "Put back as built"), make a new one, and bring back one removed.
struct SermonTemplatesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: TemplateDraft?

    var body: some View {
        let _ = model.revision
        let chosen = model.defaultSermonTemplateID
        let removed = model.actions.sermonTemplateRecords(inTrash: true)
        VStack(spacing: 0) {
            HStack {
                Text("Sermon page templates").font(.headline)
                Spacer()
                Button { editing = TemplateDraft(templateID: nil, name: "", paper: "lined", headings: "") } label: { Label("New template", systemImage: "plus") }
                    .accessibilityIdentifier("template-new")
                Button("Done") { dismiss() }
            }
            .padding([.horizontal, .top])
            Text("A template sets up a sermon’s first page: its paper, and headings printed on it with room to write under each (typed, they start the page’s words). Yours sync to every device; which one starts new sermons is this \(Device.kind)’s choice.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal).padding(.top, 2)
            List {
                ForEach(model.pageTemplates()) { t in
                    HStack(alignment: .top, spacing: 12) {
                        TemplatePagePreview(template: t)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(t.name).font(.callout.weight(.semibold))
                                if t.id == chosen {
                                    Text("This \(Device.kind)’s").font(.caption2.bold()).foregroundStyle(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Theme.accent, in: Capsule())
                                }
                            }
                            Text(t.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            Text((SermonTemplates.paperNames[t.paper] ?? t.paper) + (t.isBuiltIn ? (t.edited ? " · built in, changed by you" : " · built in") : " · yours"))
                                .font(.caption2).foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                if t.id != chosen {
                                    Button("Start sermons with this") { model.defaultSermonTemplateID = t.id }
                                        .accessibilityIdentifier("template-choose-\(t.name)")
                                }
                                Button("Change…") {
                                    editing = TemplateDraft(templateID: t.id, name: t.name, paper: t.paper, headings: t.headings.joined(separator: "\n"))
                                }
                                if t.record != nil {
                                    Button(t.isBuiltIn ? "Put back as built" : "Remove", role: t.isBuiltIn ? nil : .destructive) {
                                        model.save { try model.actions.removeSermonTemplate(t.id) }
                                    }
                                }
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                }
                if !removed.isEmpty {
                    Section("Removed") {
                        ForEach(removed, id: \.uid) { r in
                            HStack {
                                Text(r.name + (r.builtIn.isEmpty ? "" : " (a change to a built-in)"))
                                Spacer()
                                Button("Restore") { model.save { try model.actions.restoreSermonTemplate(r) } }
                            }
                            .font(.caption)
                        }
                    }
                }
            }
        }
        .sheet(item: $editing) { draft in SermonTemplateEditor(draft: draft) }
        .sheetSize(minWidth: 520, minHeight: 560)
    }
}

/// What's being written in the template editor: a new template (`templateID` nil) or a change.
struct TemplateDraft: Identifiable {
    let id = UUID()
    var templateID: String?
    var name: String
    var paper: String
    /// One heading per line.
    var headings: String

    var lines: [String] { headings.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
}

/// A template's name, paper and headings (one a line), with its page as it will open.
struct SermonTemplateEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var draft: TemplateDraft

    var body: some View {
        let preview = SermonPageTemplate(id: "preview", name: draft.name, paper: draft.paper,
                                         headings: (try? SermonTemplates.cleaned(draft.lines)) ?? [], about: "")
        VStack(alignment: .leading, spacing: 10) {
            Text(draft.templateID == nil ? "New template" : "Change “\(draft.name)”").font(.headline)
            if let id = draft.templateID, id.hasPrefix(SermonTemplates.builtInPrefix) {
                Text("A built-in: your change is kept as yours, on every device, and Put back as built undoes it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Name", text: $draft.name, prompt: Text("Sunday sheet"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("template-name")
                    Picker("Paper", selection: $draft.paper) {
                        ForEach(SermonTemplates.papers, id: \.self) { Text(SermonTemplates.paperNames[$0] ?? $0).tag($0) }
                    }
                    Text("Headings, one a line (up to \(SermonTemplates.mostHeadings))").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $draft.headings)
                        .font(.callout)
                        .frame(minHeight: 160)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                        .accessibilityIdentifier("template-headings")
                }
                VStack(spacing: 4) {
                    TemplatePagePreview(template: preview, width: 130)
                    Text("The page").font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let ok = model.save {
                        let saved = try model.actions.saveSermonTemplate(name: draft.name, paper: draft.paper, headings: draft.lines, editing: draft.templateID)
                        model.message = "Saved the template “\(saved.name)”"
                    }
                    if ok { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("template-save")
            }
        }
        .padding()
        .sheetSize(minWidth: 520, minHeight: 420)
    }
}
