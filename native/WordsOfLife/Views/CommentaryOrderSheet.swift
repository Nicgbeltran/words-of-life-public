import SwiftUI

/// Templates… (lane Commentary order, then lane Commentary templates): the template showing on this
/// device, every commentary in its order: the works he picked at the top, a divider, then every other
/// work, all in one list he drags (the iPad's list stays in edit mode for its handles); a drag across
/// the divider ticks or unticks a work, as a drop across Every source's headings does. Its menu picks,
/// makes, renames, removes and restores templates. Each change is kept at once (CommentaryOrder,
/// synced), so a sheet swiped away loses nothing.
struct CommentaryOrderSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The stack shows the template's order once he has changed it.
    let reordered: () -> Void

    /// New Template… or Rename…, asked in a small sheet of its own (a text field in an `.alert`
    /// shows its text only the first time on the Mac: the branch review, and the Apple notes).
    private struct Naming: Identifiable {
        let renaming: Bool
        let initial: String
        var id: Bool { renaming }
    }
    @State private var naming: Naming?

    /// The divider between his works and the others, a row of the one list.
    private static let divider = "\u{0}divider"

    var body: some View {
        let works = model.commentaryWorks
        let byID = Dictionary(works.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let template = model.commentaryOrder
        let yours = template.works.filter { byID[$0] != nil }
        let others = template.full(works.map(\.id)).filter { byID[$0] != nil && !template.works.contains($0) }
        let rows = yours + [Self.divider] + others
        let showing = model.commentaryTemplateShowing
        NavigationStack {
            List {
                Section {
                    if yours.isEmpty {
                        Text("None ticked: every work below is in your order. Tick works to put them first; Your works shows only them, and Verse by verse mixes them through the chapter.")
                            .font(.callout).foregroundStyle(Theme.muted)
                    }
                    ForEach(rows, id: \.self) { id in
                        if id == Self.divider {
                            dividerRow(others: others.count)
                                .moveDisabled(true)
                        } else if let work = byID[id] {
                            row(work, yours: template.works.contains(id), first: id == yours.first)
                        }
                    }
                    .onMove { from, to in
                        var moved = rows
                        moved.move(fromOffsets: from, toOffset: to)
                        let cut = moved.firstIndex(of: Self.divider) ?? moved.count
                        // Ids the library no longer has keep their place at the end of their list.
                        save(CommentaryOrder.Template(
                            works: Array(moved[..<cut]) + template.works.filter { byID[$0] == nil },
                            others: Array(moved[min(cut + 1, moved.count)...]) + template.others.filter { byID[$0] == nil }))
                    }
                } header: {
                    Text("Your works · \(yours.count)")
                } footer: {
                    Text("Every source on this verse shows the works with a note on it, in this order. Your works come first there, in At a glance and the commentary chips, and Verse by verse mixes them through the chapter. Kept on all your devices; which template shows is each device's choice.")
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
            .navigationTitle(model.commentaryTemplateName)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { templateMenu(showing: showing) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("commentary-order-done")
                }
            }
            .sheet(item: $naming) { asked in
                TemplateNamePrompt(renaming: asked.renaming, initial: asked.initial, copying: model.commentaryTemplateName) { given in
                    finishNaming(given, renaming: asked.renaming, showing: showing)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 560, idealHeight: 680)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commentary-order-sheet")
    }

    /// The templates, the one showing ticked; New, Rename, Remove; the removed ones to restore.
    private func templateMenu(showing: String) -> some View {
        Menu {
            Picker("Template", selection: Binding(get: { showing }, set: { pick($0) })) {
                ForEach(model.commentaryTemplates, id: \.uid) { Text($0.name).tag($0.uid) }
            }
            .pickerStyle(.inline)
            Divider()
            Button("New Template…", systemImage: "plus") { naming = Naming(renaming: false, initial: "") }
                .accessibilityIdentifier("commentary-template-new")
            Button("Rename…", systemImage: "pencil") { naming = Naming(renaming: true, initial: model.commentaryTemplateName) }
                .accessibilityIdentifier("commentary-template-rename")
            Button("Reset Other Works to the Library's Order", systemImage: "arrow.uturn.backward") {
                save(model.commentaryOrder.resettingOthers)
            }
            .disabled(model.commentaryOrder.others.isEmpty)
            Button("Remove Template", systemImage: "minus.circle", role: .destructive) {
                model.removeCommentaryTemplate(showing)
                reordered()
            }
            .disabled(showing == CommentaryOrder.mine)
            .accessibilityIdentifier("commentary-template-remove")
            let removed = model.removedCommentaryTemplates
            if !removed.isEmpty {
                Menu("Removed (\(removed.count))") {
                    ForEach(removed, id: \.uid) { t in
                        Button("Restore \(t.name)", systemImage: "arrow.uturn.backward") {
                            model.restoreCommentaryTemplate(t.uid)
                            reordered()
                        }
                    }
                }
            }
        } label: {
            Label("Templates", systemImage: "list.number").labelStyle(.titleAndIcon)
        }
        .help("Pick, make, rename or remove a template")
        .accessibilityIdentifier("commentary-template-menu")
    }

    private func pick(_ uid: String) {
        model.showCommentaryTemplate(uid)
        reordered()
    }

    private func finishNaming(_ given: String, renaming: Bool, showing: String) {
        if renaming {
            model.renameCommentaryTemplate(showing, to: given)
        } else {
            model.newCommentaryTemplate(named: given, model.commentaryOrder)
            reordered()
        }
    }

    /// Between his works and the others: drag a work across it to tick or untick it.
    private func dividerRow(others: Int) -> some View {
        HStack(spacing: 6) {
            Text("Other works · \(others), in your order").font(.caption.weight(.semibold)).textCase(.uppercase)
            Spacer(minLength: 4)
        }
        .foregroundStyle(Theme.muted)
        .padding(.top, 6)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("commentary-order-divider")
    }

    private func row(_ work: OpenLibrary.Source, yours: Bool, first: Bool) -> some View {
        HStack(spacing: 10) {
            Button { save(model.commentaryOrder.choosing(work.id, !yours)) } label: {
                Image(systemName: yours ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(yours ? ContentKind.commentary.color : Theme.faint)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(yours ? "\(work.short), in your works; take out" : "Add \(work.short) to your works")
            .accessibilityIdentifier("commentary-order-tick-\(work.id)")
            VStack(alignment: .leading, spacing: 1) {
                Text(work.short).font(Theme.label).foregroundStyle(Theme.ink).lineLimit(1)
                if work.name != work.short {
                    Text(work.name).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if yours && !first {
                Button { save(model.commentaryOrder.movingToTop(work.id)) } label: {
                    Image(systemName: "arrow.up.to.line").frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.muted)
                .help("Move \(work.short) to the top")
                .accessibilityLabel("Move \(work.short) to the top")
                .accessibilityIdentifier("commentary-order-top-\(work.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commentary-order-row-\(work.id)")
    }

    private func save(_ template: CommentaryOrder.Template) {
        model.setCommentaryOrder(template)
        reordered()
    }
}

/// The name for a new template or a renamed one: a small sheet that starts fresh each time.
private struct TemplateNamePrompt: View {
    @Environment(\.dismiss) private var dismiss
    let renaming: Bool
    let copying: String
    let done: (String) -> Void
    @State private var name: String
    /// Return on the Mac can reach both the field's submit and the default button: one finish only.
    @State private var finished = false

    init(renaming: Bool, initial: String, copying: String, done: @escaping (String) -> Void) {
        self.renaming = renaming
        self.copying = copying
        self.done = done
        _name = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(renaming ? "Rename Template" : "New Template").font(.headline)
            if !renaming {
                Text("It starts as a copy of \(copying); drag it into the order you want.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(finish)
                .accessibilityIdentifier("commentary-template-name")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(renaming ? "Rename" : "Make", action: finish)
                    .keyboardShortcut(.defaultAction)
                    .disabled(renaming && trimmed.isEmpty)
                    .accessibilityIdentifier("commentary-template-name-done")
            }
        }
        .padding()
        .sheetSize(minWidth: 340)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func finish() {
        guard !finished, !renaming || !trimmed.isEmpty else { return }
        finished = true
        done(trimmed)
        dismiss()
    }
}
