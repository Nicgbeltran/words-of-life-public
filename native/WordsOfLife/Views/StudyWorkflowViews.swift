import SwiftUI
#if os(iOS)
import UIKit
#endif

private struct StudyWorkflowButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled

    init(prominent: Bool = false) { self.prominent = prominent }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.workflowTouchLabel(prominent: prominent)
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
    }
}

#if os(iOS)
/// Read the system keyboard's frame in this column's window, not the extent of our content.
/// SwiftUI still owns the keyboard safe area; this only frees the workflow's vertical space.
struct StudyWorkflowKeyboardObserver: UIViewRepresentable {
    @Binding var shown: Bool

    func makeUIView(context: Context) -> StudyWorkflowKeyboardProbe {
        let view = StudyWorkflowKeyboardProbe(frame: .zero)
        view.isUserInteractionEnabled = false
        view.changed = { (visible: Bool) in if shown != visible { shown = visible } }
        return view
    }

    func updateUIView(_ view: StudyWorkflowKeyboardProbe, context: Context) {
        view.changed = { (visible: Bool) in if shown != visible { shown = visible } }
    }
}

final class StudyWorkflowKeyboardProbe: UIView {
    var changed: (Bool) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                              name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                              name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // A column can open with a keyboard already up. Defer the binding change until
        // UIKit has attached the probe, without changing state during SwiftUI's update.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            self.changed(window.isKeyWindow && window.keyboardLayoutGuide.layoutFrame.height > 100)
        }
    }

    @objc private func keyboardChanged(_ notification: Notification) {
        guard let window, window.isKeyWindow else { return }
        if notification.name == UIResponder.keyboardWillHideNotification { changed(false); return }
        guard let value = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue,
              let screen = window.windowScene?.screen else { return }
        let local = window.convert(value.cgRectValue, from: screen.coordinateSpace)
        // Hardware keyboard accessories do not need the reduced workflow heading.
        changed(local.height > 100 && window.bounds.intersects(local))
    }
}
#endif

/// Kept above the ordinary note editor: workflow answers use every existing writing tool.
struct SavedStudyWorkflowPanel: View {
    @Environment(AppModel.self) private var model
    @Binding var researching: Bool
    let offeredHeight: CGFloat
    var keyboardWriting = false
    var shortWindow = false
    var continueTyping: (String) -> Void = { _ in }
    private enum PanelSheet: String, Identifiable {
        case methods, step, document
        var id: String { rawValue }
    }
    @State private var presentedSheet: PanelSheet?
    @State private var typingAfterDismissal: String?
    /// Why a step's tool couldn't open, shown under its button (lane w1-studies).
    @State private var toolProblem: (step: String, text: String)?

    /// NotesPane supplies its GeometryReader's offer. Nothing drawn by this panel
    /// participates in the choice, including when the step's controls are expanded.
    static func needsCompactStep(offeredHeight: CGFloat) -> Bool {
        #if os(iOS)
        return offeredHeight < 600
        #else
        return false
        #endif
    }

    var body: some View {
        let _ = model.revision
        Group {
            if let uid = model.studyColumn.workflowUID, let run = model.actions.workflowRun(uid), run.deletedAt == nil {
                #if os(iOS)
                if keyboardWriting || shortWindow {
                    compactPanel(run)
                } else {
                    expandedPanel(run)
                }
                #else
                expandedPanel(run)
                #endif
            } else {
                // No study under way: Start a study and Saved studies are in Study tools
                // (StudyToolsMenu: the reader head's, or the column head's where the column stands
                // alone), not a row of their own. Something stays here, with no height, so the
                // panel's modifiers (its sheet, the debug seed's task) still run.
                Color.clear.frame(height: 0)
            }
        }
        .background(Theme.card)
        .sheet(item: $presentedSheet, onDismiss: {
            if let uid = typingAfterDismissal, model.editing?.noteUID == uid { continueTyping(uid) }
            typingAfterDismissal = nil
        }) { (sheet: PanelSheet) in
            // w1-studies: Make a study document opens Study document's own sheet for this study.
            if sheet == .document, let uid = model.studyColumn.workflowUID {
                StudyDocumentSheet(studyRunUID: uid)
            } else {
                #if os(iOS)
                if sheet == .step, let uid = model.studyColumn.workflowUID, let run = model.actions.workflowRun(uid) {
                    stepSheet(run)
                } else {
                    StudyWorkflowLibrary()
                }
                #else
                StudyWorkflowLibrary()
                #endif
            }
        }
        #if DEBUG
        .task { model.seedWorkflowLayoutRegression() }
        #endif
    }

    private func expandedPanel(_ run: StudyRun) -> some View {
        // Its height comes from NotesPane's parent GeometryReader, never this content.
        ScrollView {
            VStack(alignment: .leading, spacing: 8) { runPanel(run, height: offeredHeight) }.padding(12)
        }
        // Reserve room for the note editor's heading and writing surface in short windows.
        .frame(height: min(280, max(72, offeredHeight - 340)))
        .accessibilityElement(children: .contain).accessibilityIdentifier("workflow.panel")
    }

    #if os(iOS)
    /// The ordinary editor stays mounted and focused. Keep Save outside its scrolling text
    /// so it remains above the keyboard even when an answer has many lines or drawings.
    private func compactPanel(_ run: StudyRun) -> some View {
        let writingStep = model.editing.flatMap { $0.workflowRunUID == run.uid ? $0.workflowStepID : nil }
        let stepID = writingStep ?? run.currentStepID
        let step = run.steps.first { $0.id == stepID }
        let number = (run.steps.firstIndex { $0.id == stepID } ?? 0) + 1
        return HStack(spacing: 8) {
            Button { presentedSheet = .step } label: {
                HStack(spacing: 6) {
                    Text("\(number). \(step?.title ?? run.title)").font(Theme.label.weight(.semibold)).lineLimit(1)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                }
            }
            .buttonStyle(StudyWorkflowButtonStyle()).accessibilityIdentifier("workflow.expand")
            .accessibilityLabel("Open study step \(number): \(step?.title ?? run.title)")
            if let editing = model.editing, editing.workflowRunUID == run.uid {
                // As the editor's Save note, it ends writing into the answer (decision 1a).
                Button(editing.draftUID == nil ? "Save note" : "Accept") { model.saveNoteEndingTarget() }
                    .buttonStyle(StudyWorkflowButtonStyle(prominent: true))
                    .disabled(editing.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !editing.isUnsaved)
                    .accessibilityIdentifier("workflow.saveAnswer")
            }
            if keyboardWriting {
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: { Image(systemName: "keyboard.chevron.compact.down") }
                .buttonStyle(StudyWorkflowButtonStyle())
                .accessibilityLabel("Hide keyboard").accessibilityIdentifier("workflow.hideKeyboard")
            }
        }
        // Keep the 44-point buttons, but give both answer editors the 12 points of
        // heading padding while the software keyboard consumes the lower window.
        .font(Theme.small).padding(.horizontal, 12).padding(.vertical, keyboardWriting ? 0 : 6)
        .accessibilityElement(children: .contain).accessibilityIdentifier(keyboardWriting ? "workflow.typing" : "workflow.compact")
    }

    private func stepSheet(_ run: StudyRun) -> some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        runPanel(run, height: geometry.size.height)
                    }.padding(12)
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                .accessibilityElement(children: .contain).accessibilityIdentifier("workflow.panel")
            }
            .navigationTitle("Study step")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { presentedSheet = nil }
                        .buttonStyle(StudyWorkflowButtonStyle()).accessibilityIdentifier("workflow.collapse")
                }
            }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        // RootView's question can't show over this sheet: a step change the answer blocks asks here (W1-44).
        .modifier(EditorReplaceDialog())
    }
    #endif
    @ViewBuilder private func runPanel(_ run: StudyRun, height: CGFloat) -> some View {
        let writingStep = model.editing.flatMap { $0.workflowRunUID == run.uid ? $0.workflowStepID : nil }
        let currentID = writingStep ?? run.currentStepID
        let number = (run.steps.firstIndex { $0.id == currentID } ?? 0) + 1
        HStack {
            Text(run.title).font(Theme.label.weight(.semibold)).lineLimit(2)
            Spacer()
            Menu {
                Button("Saved studies…") { presentedSheet = .methods }
                Button("Make a study document…") { makeDocument() }.accessibilityIdentifier("workflow.documentMenu")
                if run.status == "done" { Button("Reopen") { model.save { try model.actions.finishWorkflow(run, reopen: true) } } }
                Button("Move study to Trash", role: .destructive) {
                    guard model.canReplaceEditor() else { return }
                    if model.save({ try model.actions.trashWorkflow(run) }) {
                        presentedSheet = nil; model.studyColumn.workflowUID = nil
                    }
                }
            } label: { Image(systemName: "ellipsis").workflowTouchLabel() }.accessibilityIdentifier("workflow.menu")
        }
        if run.status == "active", let current = run.steps.first(where: { $0.id == currentID }) {
            FlowLayout(spacing: 8) {
                // w1-wave review: a step whose work a page holds is written there, never also as a
                // note here (StudyRoleHooks.stepTargets); every other step is answered as before.
                if let target = StudyRoleHooks.target(for: run, stepID: current.id) {
                    Button(target.label) { presentedSheet = nil; model.openStepTarget(target, run) }
                        .accessibilityIdentifier("workflow.writeIn")
                } else {
                    Button("Type") {
                        let closingStep = presentedSheet == .step
                        presentedSheet = nil
                        model.writeWorkflowAnswer(run, stepID: current.id, handwritten: false); researching = false
                        if let editing = model.editing, editing.workflowRunUID == run.uid, editing.workflowStepID == current.id,
                           let uid = editing.noteUID {
                            if closingStep { typingAfterDismissal = uid } else { continueTyping(uid) }
                        }
                    }
                        .accessibilityIdentifier("workflow.type")
                    Button("Write by hand") {
                        presentedSheet = nil
                        model.writeWorkflowAnswer(run, stepID: current.id, handwritten: true); researching = false
                    }
                        .accessibilityIdentifier("workflow.handwrite")
                }
                // w1-wave review: Inductive's key words are marked, through the book, from here.
                if run.builtInID == "inductive", current.id == "key-words" { keyWordButton() }
                Button("Skip") {
                    // A changed answer that can't save itself asks first, then skips (W1-44).
                    guard model.canReplaceEditor(then: {
                        if model.save({ try model.actions.moveWorkflow(run, to: current.id, skip: true) }), model.editing?.workflowRunUID == run.uid { model.editing = nil }
                    }) else { return }
                    if model.save({ try model.actions.moveWorkflow(run, to: current.id, skip: true) }), model.editing?.workflowRunUID == run.uid { model.editing = nil }
                }.accessibilityIdentifier("workflow.skip")
                Button(number == run.steps.count ? "Finish" : "Next step") { next(run, from: current.id) }
                    .accessibilityIdentifier("workflow.next")
                Button("Continue later") { later() }.accessibilityIdentifier("workflow.later")
                // w1-studies: the method's page, where one holds its work (StudyRoleHooks).
                if let hook = StudyRoleHooks.hook(for: run) {
                    Button("Open \(hook.page)") { presentedSheet = nil; hook.open(model, run) }
                        .accessibilityIdentifier("workflow.openPage")
                }
            }.font(Theme.small).buttonStyle(StudyWorkflowButtonStyle())
            #if os(macOS)
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(run.steps.enumerated()), id: \.element.id) { index, step in
                            Button { go(run, step.id) } label: {
                                Text("\(index + 1). \(step.title)")
                                    .font(Theme.small.weight(step.id == current.id ? .semibold : .regular))
                                    .foregroundStyle(step.id == current.id ? Theme.accent : Theme.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain).accessibilityIdentifier("workflow.step." + step.id)
                        }
                    }
                }.frame(width: 118, height: 112)
                instruction(current, run: run, height: height)
            }
            #else
            // w1-studies: the step's tool beside its name, so the button and the instruction both
            // show in the panel's 280 points without scrolling (seen on an iPad simulator).
            FlowLayout(spacing: 8) {
                Menu {
                    ForEach(run.steps) { step in Button(step.title) { go(run, step.id) } }
                } label: { Text("Step \(number) of \(run.steps.count) · \(current.title)").workflowTouchLabel() }
                .accessibilityIdentifier("workflow.steps")
                toolButton(current, run: run)
            }
            toolProblemLine(current)
            instruction(current, run: run, height: height, withTool: false)
            #endif
            if let answer = model.actions.workflowAnswer(run.uid, current.id) {
                if answer.skipped { Text("Skipped; you can still answer this step.").font(Theme.small).foregroundStyle(Theme.muted) }
                if let uid = answer.noteUID {
                    if let note = model.actions.note(uid) {
                        if note.deletedAt == nil, StudyRoleHooks.target(for: run, stepID: current.id) != nil {
                            // An answer written here before the page held this step: still his, still opened from here.
                            Button("Open the earlier answer note") {
                                presentedSheet = nil
                                model.writeWorkflowAnswer(run, stepID: current.id, handwritten: false); researching = false
                            }
                            .font(Theme.small).buttonStyle(StudyWorkflowButtonStyle()).accessibilityIdentifier("workflow.earlierAnswer")
                        } else {
                            Text(note.deletedAt == nil ? "Answer kept as a note. Type or Write by hand opens it." : "Answer note is in Trash; restore it from All notes.")
                                .font(Theme.small).foregroundStyle(Theme.muted)
                        }
                    } else { Text("The answer note is still arriving on this device.").font(Theme.small).foregroundStyle(Theme.muted) }
                }
            }
        } else {
            Text("Study finished. Its answers are still your notes.").font(Theme.small).foregroundStyle(Theme.muted)
            // w1-studies: every study ends in something (S21): its answers as a Study document, or
            // its page where one holds the method's work.
            FlowLayout(spacing: 8) {
                Button("Make a study document…") { makeDocument() }.accessibilityIdentifier("workflow.document")
                if let hook = StudyRoleHooks.hook(for: run), let finish = hook.finish {
                    Button("Finish into \(hook.page)") { presentedSheet = nil; finish(model, run) }
                        .accessibilityIdentifier("workflow.finishInto")
                }
                Button("Close study") { later() }.accessibilityIdentifier("workflow.close")
            }.font(Theme.small).buttonStyle(StudyWorkflowButtonStyle())
        }
    }
    /// The step's tool (w1-studies). A tool this app doesn't know (a newer device's method) shows no
    /// button. Never below the instruction: its box is a fixed 130 points, and below it the button sat
    /// under the panel's fold on an iPad.
    @ViewBuilder private func toolButton(_ step: StudyMethodStep, run: StudyRun) -> some View {
        if let tool = step.opens, let label = StudyWorkflows.toolLabel(tool) {
            Button(label) { open(tool, run: run, step: step.id) }
                .font(Theme.small).buttonStyle(StudyWorkflowButtonStyle()).accessibilityIdentifier("workflow.tool." + tool)
        }
    }
    /// Inductive marking's Key words step (w1-wave review): Highlight “word” through <book>… for the
    /// one NASB95 word selected, the Styles menu's own item and sheet; else how to get there.
    @ViewBuilder private func keyWordButton() -> some View {
        if let anchor = model.selectedAnchor(), StudyActions.isOneWord(anchor) {
            Button("Highlight “\(anchor.quote.trimmingCharacters(in: .whitespacesAndNewlines))” through \(anchor.book)…") {
                // The step sheet (iOS) goes first: two sheets can't be up at once.
                PopoverHandoff.after(presentedSheet == nil ? nil : { presentedSheet = nil }) { KeyWordRequests.shared.ask(model, anchor: anchor) }
            }
            .accessibilityIdentifier("workflow.keyWord")
        } else {
            Text("Select one key word in the passage to highlight it through the book.")
                .font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("workflow.keyWordHint")
        }
    }
    /// Why the step's tool couldn't open, under it.
    @ViewBuilder private func toolProblemLine(_ step: StudyMethodStep) -> some View {
        if let problem = toolProblem, problem.step == step.id, step.opens.flatMap(StudyWorkflows.toolLabel) != nil {
            Text(problem.text).font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("workflow.toolProblem")
        }
    }
    private func instruction(_ step: StudyMethodStep, run: StudyRun, height: CGFloat, withTool: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // The Mac's column beside the step list: the tool first, then the instruction.
            if withTool {
                toolButton(step, run: run)
                toolProblemLine(step)
            }
            ScrollView {
                // The passages it names are links, as in a note (W1-44: "revisit Romans 8:28" opens it).
                NoteBody(text: step.instruction, context: run.anchor.flatMap(PassageLinks.context(of:)))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(130, max(0, height * 0.2)))
            .accessibilityElement(children: .contain).accessibilityIdentifier("workflow.instruction")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func go(_ run: StudyRun, _ step: String) {
        guard model.canReplaceEditor(then: { go(run, step) }) else { return }
        if model.save({ try model.actions.moveWorkflow(run, to: step) }), model.editing?.workflowRunUID == run.uid { model.editing = nil }
    }
    private func next(_ run: StudyRun, from stepID: String) {
        guard model.canReplaceEditor(then: { next(run, from: stepID) }) else { return }
        let index = run.steps.firstIndex { $0.id == stepID } ?? 0
        if index + 1 < run.steps.count { go(run, run.steps[index + 1].id) }
        else { model.save { try model.actions.finishWorkflow(run) } }
    }
    private func later() {
        guard model.canReplaceEditor(then: { later() }) else { return }
        if model.editing?.workflowRunUID == model.studyColumn.workflowUID { model.editing = nil }
        presentedSheet = nil; model.studyColumn.workflowUID = nil
    }
    /// A step's tool, on the run's passage (AppModel.openWorkflowTool, StudyWorkflowsTools.swift).
    private func open(_ tool: String, run: StudyRun, step: String) {
        presentedSheet = nil
        switch model.openWorkflowTool(tool, run: run) {
        case .researching: toolProblem = nil; researching = true
        case .opened: toolProblem = nil; if tool == "citations" { researching = false }
        case .cannot(let why): toolProblem = (step, why)
        }
    }
    /// Study document for this study, from its saved words: an answer open and changed asks first.
    private func makeDocument() {
        guard model.canReplaceEditor(then: { makeDocument() }) else { return }
        presentedSheet = .document
    }
}

struct StudyWorkflowLibrary: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: StudyMethodChoice?
    @State private var newMethod = false
    @State private var documentRun: RunID?
    struct RunID: Identifiable { let id: String }
    var body: some View {
        let _ = model.revision
        NavigationStack {
            List {
                Section("Methods") {
                    ForEach(model.actions.workflowMethods()) { method in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(method.title).font(.headline)
                            Text(method.summary).font(.caption).foregroundStyle(Theme.muted)
                            FlowLayout {
                                Button("Start") { model.beginWorkflow(method); if model.studyColumn.workflowUID != nil { dismiss() } }
                                Button(method.recordUID == nil ? "Edit a copy" : "Edit") { editing = method }
                                if let uid = method.recordUID {
                                    Button("Trash") { if let record = model.actions.workflowMethodRecords().first(where: { $0.uid == uid }) { model.save { try model.actions.trashWorkflowMethod(record) } } }
                                }
                            }.buttonStyle(.borderless)
                        }.accessibilityElement(children: .contain).accessibilityIdentifier("workflow.method." + method.id)
                    }
                    Button("Make a method") { newMethod = true }.accessibilityIdentifier("workflow.makeMethod")
                }
                Section("Your studies") {
                    ForEach(model.actions.workflowRuns(includeRemoved: true), id: \.uid) { run in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(run.title)
                                Text(run.deletedAt != nil ? "In Trash" : run.status == "done" ? "Finished" : "Step \(run.stepNumber) of \(run.steps.count)").font(.caption)
                            }
                            Spacer()
                            if run.deletedAt != nil {
                                Button("Restore") { model.save { try model.actions.trashWorkflow(run, restore: true) } }
                            } else {
                                // w1-studies: a finished study's Study document.
                                if run.status == "done" {
                                    Button("Make a study document…") { documentRun = .init(id: run.uid) }
                                        .accessibilityIdentifier("workflow.runDocument." + run.uid)
                                }
                                Button("Open") { model.resumeWorkflow(run); if model.studyColumn.workflowUID == run.uid { dismiss() } }
                            }
                        }.accessibilityElement(children: .contain).accessibilityIdentifier("workflow.run." + run.uid)
                    }
                }
                Section("Removed methods") {
                    ForEach(model.actions.workflowMethodRecords().filter { $0.deletedAt != nil }, id: \.uid) { m in
                        HStack { Text(m.title); Spacer(); Button("Restore") { model.save { try model.actions.trashWorkflowMethod(m, restore: true) } } }
                    }
                }
            }
            .navigationTitle("Saved studies")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $editing) { method in StudyWorkflowMethodEditor(original: method) }
            .sheet(isPresented: $newMethod) { StudyWorkflowMethodEditor() }
            .sheet(item: $documentRun) { StudyDocumentSheet(studyRunUID: $0.id) }
        }.sheetSize(minWidth: 440, minHeight: 540)
    }
}

struct StudyWorkflowMethodEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let original: StudyMethodChoice?
    @State private var title: String
    @State private var summary: String
    @State private var steps: [StudyMethodStep]
    init(original: StudyMethodChoice? = nil) {
        self.original = original
        _title = State(initialValue: original.map { $0.title + ($0.recordUID == nil ? " copy" : "") } ?? "")
        _summary = State(initialValue: original?.summary ?? "")
        _steps = State(initialValue: original?.steps ?? [.init(id: UUID().uuidString.lowercased(), title: "", instruction: "")])
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title).accessibilityIdentifier("workflow.methodTitle")
                TextField("Summary", text: $summary, axis: .vertical).accessibilityIdentifier("workflow.methodSummary")
                ForEach($steps) { $step in
                    Section {
                        TextField("Step title", text: $step.title).accessibilityIdentifier("workflow.stepTitle." + step.id)
                        TextField("Instruction", text: $step.instruction, axis: .vertical).accessibilityIdentifier("workflow.stepInstruction." + step.id)
                        Picker("Open beside", selection: Binding(get: { step.opens ?? "" }, set: { step.opens = $0.isEmpty ? nil : $0 })) {
                            Text("No tool").tag("")
                            // The twelve places a step can open (w1-studies).
                            ForEach(StudyWorkflows.toolOrder, id: \.self) { Text(StudyWorkflows.toolName($0)).tag($0) }
                        }.accessibilityIdentifier("workflow.stepTool." + step.id)
                        FlowLayout {
                            Button("Earlier") { move(step.id, by: -1) }.disabled(steps.first?.id == step.id)
                            Button("Later") { move(step.id, by: 1) }.disabled(steps.last?.id == step.id)
                            Button("Remove step") { steps.removeAll { $0.id == step.id } }.disabled(steps.count <= 1)
                        }.buttonStyle(.borderless)
                    }
                }.onDelete { steps.remove(atOffsets: $0) }.onMove { steps.move(fromOffsets: $0, toOffset: $1) }
                Button("Add step") { steps.append(.init(id: UUID().uuidString.lowercased(), title: "", instruction: "")) }
            }.navigationTitle(original == nil ? "Make a method" : "Edit method")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if model.save({ _ = try model.actions.saveWorkflowMethod(uid: original?.recordUID ?? UUID().uuidString.lowercased(), title: title,
                                                                                summary: summary, steps: steps, builtInID: original?.builtInID) }) { dismiss() }
                    }.accessibilityIdentifier("workflow.saveMethod")
                }
            }
        }.sheetSize(minWidth: 440, minHeight: 540)
    }
    private func move(_ id: String, by direction: Int) {
        guard let index = steps.firstIndex(where: { $0.id == id }), steps.indices.contains(index + direction) else { return }
        steps.swapAt(index, index + direction)
    }
}

struct TodayStudyWorkflows: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let _ = model.revision
        let runs = model.actions.workflowRuns().filter { $0.status == "active" }
        if !runs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                TodayCardHeader("Continue your studies", kind: .note)
                ForEach(runs, id: \.uid) { run in
                    Button("Continue: \(run.title) — step \(run.stepNumber) of \(run.steps.count)") { model.resumeWorkflow(run) }
                        .buttonStyle(.plain).font(Theme.label).accessibilityIdentifier("workflow.continue." + run.uid)
                }
            }.studyCard(.note, padding: 14)
        }
    }
}
