import SwiftUI

/// A separate words editor never marks a prayer answered or an action done.
struct MarkWordsEditor: View {
    @Environment(\.dismiss) private var dismiss
    let mark: QuestionMark
    var source: MarkLabel.Lease? = nil
    let readAgain: () -> Void
    let save: (QuestionMark, String, MarkLabel.Lease?) -> MarkLabel.Delivery
    @State private var draft = MarkWordsDraft()
    @State private var reading = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(mark.purpose.name) words").font(.headline)
                if !mark.rawLabel.isEmpty {
                    Text("Read from ink").font(.caption.weight(.semibold))
                    Text(mark.rawLabel).textSelection(.enabled).accessibilityIdentifier("mark.words.raw")
                }
                if !mark.labelSuggestion.isEmpty {
                    Text("Suggested spelling").font(.caption.weight(.semibold))
                    Text(mark.labelSuggestion).textSelection(.enabled).accessibilityIdentifier("mark.words.suggestion")
                    Button("Use suggestion") { draft.words = mark.labelSuggestion }
                        .accessibilityIdentifier("mark.words.useSuggestion")
                }
                TextField("Your words", text: $draft.words, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...6)
                    .accessibilityIdentifier("mark.words.edit")
                Text("Your correction is kept when the app reads again.").font(.caption).foregroundStyle(.secondary)
                Button(reading ? "Reading…" : "Read again") { reading = true; readAgain() }
                    .disabled(reading).accessibilityIdentifier("mark.words.reread")
                if !MarkLabel.canRead(label: mark.label, origin: mark.labelOrigin) {
                    Text("Read again compares the ink with these protected words. Only Save words changes them.").font(.caption).foregroundStyle(.secondary)
                }
                if let conflict = draft.conflict {
                    Text("Newer saved words: " + (conflict.label.isEmpty ? "(empty)" : conflict.label)).font(.caption)
                    Button("Use newer words") { draft.compare(conflict, source: draft.conflictSource, keepDraft: false) }
                        .accessibilityIdentifier("mark.words.useNewer")
                    Button("Save my draft instead") {
                        draft.compare(conflict, source: draft.conflictSource, keepDraft: true)
                        saveDraft()
                    }.disabled(draft.words.count > Questions.labelLimit)
                        .accessibilityIdentifier("mark.words.saveDraft")
                }
                if let problem = draft.problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
                HStack {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Save words", action: saveDraft)
                    .disabled(draft.words.count > Questions.labelLimit || draft.conflict != nil)
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("mark.words.save")
                }
            }.padding(20)
        }
        #if os(macOS)
        .frame(minWidth: 360, idealWidth: 480, minHeight: 280, idealHeight: 420)
        #endif
        .onAppear { if draft.observed == nil { draft.open(mark, source: source) } }
        .onChange(of: mark) { _, _ in
            draft.receive(mark, source: source)
            reading = false
        }
        .onChange(of: source) { _, _ in draft.receive(mark, source: source) }
        .onChange(of: mark.rawLabel) { _, _ in reading = false }
        // A failed recognition doesn't change the revision. Allow retry without a stuck button.
        .task(id: reading) {
            if reading { try? await Task.sleep(for: .seconds(10)); reading = false }
        }
    }
    private func saveDraft() {
        guard let observed = draft.observed else { return }
        let delivery = save(observed, draft.words, draft.source)
        if delivery.accepted { dismiss(); return }
        if let latest = delivery.mark,
           draft.receive(latest, source: delivery.lease, preservingDraft: true), let rebased = draft.observed {
            // A machine-only update may win the last tick before Save. Retry once against that
            // validated revision, retaining exactly the words the user just chose to save.
            let retry = save(rebased, draft.words, draft.source)
            if retry.accepted { dismiss(); return }
            if let current = retry.mark { draft.receive(current, source: retry.lease, preservingDraft: true) }
            draft.problem = retry.problem ?? "Could not save these words. Your draft is kept."
            return
        }
        draft.problem = delivery.problem ?? "Could not save these words. Your draft is kept."
    }
}

struct SavedMarkWordsSheet: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var mark: QuestionMark?
    @State private var source: MarkLabel.Lease?
    @State private var comparison: MarkReading.Result?
    var body: some View {
        Group {
            if let mark {
                MarkWordsEditor(mark: compared(mark), source: source, readAgain: readAgain) { observed, words, lease in
                    let delivery = model.correctMarkWords(observed, words: words, source: lease)
                    if let latest = delivery.mark, let box = model.activeDrawing {
                        box.receiveReading(latest, expected: observed)
                        if let lease = delivery.lease { box.savedMarkLeases[id] = lease }
                    }
                    return delivery
                }
            } else { Text("This mark is no longer on the page").padding() }
        }
        .task(id: [model.revision, model.writingRevision]) {
            let current = model.actions.questionFlag(id)
            source = current.map { model.actions.markLease($0) }; mark = source?.mark
        }
    }
    private func compared(_ mark: QuestionMark) -> QuestionMark {
        guard let comparison else { return mark }
        var shown = mark
        shown.rawLabel = comparison.raw
        shown.labelSuggestion = comparison.suggestion.isEmpty ? comparison.text : comparison.suggestion
        return shown
    }
    private func readAgain() {
        guard let mark else { return }
        if MarkLabel.canRead(label: mark.label, origin: mark.labelOrigin) { comparison = nil; model.rereadMarks([id]); return }
        Task { @MainActor in
            guard let flag = model.actions.questionFlag(id), let snapshot = model.actions.markReadingSnapshot(flag) else { return }
            let lease = snapshot.lease, data = snapshot.drawing, mark = snapshot.mark, vocabulary = model.actions.markVocabulary()
            let result = await MarkReadingWorker.shared.read({ MarkReading.region(data, mark: mark) }, vocabulary: vocabulary)
            guard let current = model.actions.questionFlag(id), model.actions.markLease(current) == lease else { return }
            comparison = result // Comparison only. No study mutation or change of origin.
        }
    }
}

struct CanvasMarkWordsSheet: View {
    let controller: DrawingController
    let id: String
    let page: CGSize
    @State private var comparison: MarkReading.Result?
    var body: some View {
        if let mark = controller.questions.first(where: { $0.id == id }) {
            MarkWordsEditor(mark: compared(mark), source: controller.savedMarkLeases[id], readAgain: { readAgain(mark) }) { observed, words, lease in
                controller.correctMark(observed, words: words, source: lease)
            }
        } else { Text("This mark is no longer on the page").padding() }
    }
    private func compared(_ mark: QuestionMark) -> QuestionMark {
        guard let comparison else { return mark }
        var shown = mark
        shown.rawLabel = comparison.raw; shown.labelSuggestion = comparison.suggestion.isEmpty ? comparison.text : comparison.suggestion
        return shown
    }
    private func readAgain(_ mark: QuestionMark) {
        if MarkLabel.canRead(label: mark.label, origin: mark.labelOrigin) { comparison = nil; controller.readWords(in: mark, page: page); return }
        guard let surface = controller.surface else { return }
        let snapshot = surface.strokeSnapshot(), texts = surface.texts(), changes = controller.changes, vocabulary = controller.markVocabulary
        Task { @MainActor in
            let result = await MarkReadingWorker.shared.read({
                MarkReading.region(DrawingData(width: Int(page.width), height: Int(page.height), paper: "plain", strokes: snapshot(), texts: texts), mark: mark)
            }, vocabulary: vocabulary)
            guard controller.changes == changes, let current = controller.questions.first(where: { $0.id == id }), MarkLabel.sameLabel(current, mark) else { return }
            comparison = result
        }
    }
}

/// Reused by questions/actions and by the prayer surfaces, including Today and the prayer wall.
struct MarkWordsControl: View {
    let flag: QuestionFlag
    /// A saved prayer request has its own body/title; show its marked source words separately.
    var showsWords = false
    @State private var correcting = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsWords, !flag.wordLabel.isEmpty {
                Text("Marked words: " + flag.wordLabel).font(.caption).lineLimit(3)
            }
            if !flag.labelSuggestion.isEmpty {
                Text("Suggested: " + flag.labelSuggestion).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Button("Correct words") { correcting = true }
                .font(.caption).buttonStyle(.borderless).accessibilityIdentifier("mark.words.correct")
        }
        .sheet(isPresented: $correcting) { SavedMarkWordsSheet(id: flag.uid) }
    }
}
