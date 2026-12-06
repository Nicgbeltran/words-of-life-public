import SwiftUI

private struct MemoryPracticeHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 480 }
extension EnvironmentValues {
    var memoryPracticeOfferedHeight: CGFloat {
        get { self[MemoryPracticeHeightKey.self] }
        set { self[MemoryPracticeHeightKey.self] = newValue }
    }
}

struct MemoryWritingFocusPreference: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct MemoryInputPracticeView: View {
    @Environment(AppModel.self) private var model
    let text: String
    let verse: MemoryVerse
    let mode: MemoryPractice.Mode
    let remaining: Int
    let completed: (String?) -> Bool
    var offeredHeight: CGFloat = 480
    @State private var input = MemoryInputMode.firstLetters
    @State private var recall: MemoryPractice.Recall
    @State private var history: MemoryWritingAttempt

    init(text: String, verse: MemoryVerse, mode: MemoryPractice.Mode, remaining: Int,
         completed: @escaping (String?) -> Bool, offeredHeight: CGFloat = 480) {
        self.text = text; self.verse = verse; self.mode = mode; self.remaining = remaining
        self.completed = completed; self.offeredHeight = offeredHeight
        _recall = State(initialValue: .init(text: text))
        _history = State(initialValue: .init(target: text))
    }
    private var choices: [MemoryInputMode] {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? MemoryInputMode.allCases : [.firstLetters, .fullWords]
        #else
        [.firstLetters, .fullWords]
        #endif
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 8) {
                ForEach(choices, id: \.rawValue) { choice in
                    Button(choice.label) { history.select(choice); input = choice }
                        .buttonStyle(PillButtonStyle(look: input == choice ? .prominent : .quiet))
                        .accessibilityIdentifier("memory.input." + choice.rawValue)
                }
            }
            if input == .firstLetters {
                MemoryRecallView(verse: verse, mode: mode, remaining: remaining, completed: completed,
                                 recall: $recall, history: $history)
            }
            // Never unmount the PencilKit page when changing modes within a passage.
            MemoryWholePassageView(text: text, verse: verse, mode: mode, remaining: remaining,
                                   input: input, completed: completed, attempt: $history, offeredHeight: offeredHeight)
                .frame(height: input == .firstLetters ? 0 : nil)
                .clipped().opacity(input == .firstLetters ? 0 : 1)
                .allowsHitTesting(input != .firstLetters).accessibilityHidden(input == .firstLetters)
        }
        .onAppear {
            let saved = MemoryInputMode(rawValue: AppModel.viewDefaults.string(forKey: "memoryInputMode") ?? "") ?? .firstLetters
            input = choices.contains(saved) ? saved : .firstLetters
            history.select(input)
        }
        .onChange(of: input) { _, value in AppModel.viewDefaults.set(value.rawValue, forKey: "memoryInputMode") }
    }
}

private struct MemoryReadingCorrection: Identifiable {
    let indices: [Int]
    let reading: String
    let target: String
    let spacing: Bool
    var id: Int { indices.first ?? -1 }
}

private struct MemoryWholePassageView: View {
    @Environment(AppModel.self) private var model
    let text: String
    let verse: MemoryVerse
    let mode: MemoryPractice.Mode
    let remaining: Int
    let input: MemoryInputMode
    let completed: (String?) -> Bool
    @State private var answer = ""
    @Binding var attempt: MemoryWritingAttempt
    var offeredHeight: CGFloat
    @State private var recognition = MemoryRecognitionController()
    @State private var correction: MemoryReadingCorrection?
    #if os(iOS)
    @State private var focused = false
    @State private var page: MemoryInkPage
    #else
    @FocusState private var focused: Bool
    #endif

    init(text: String, verse: MemoryVerse, mode: MemoryPractice.Mode, remaining: Int,
         input: MemoryInputMode, completed: @escaping (String?) -> Bool,
         attempt: Binding<MemoryWritingAttempt>, offeredHeight: CGFloat) {
        self.text = text; self.verse = verse; self.mode = mode; self.remaining = remaining
        self.input = input; self.completed = completed
        _attempt = attempt; self.offeredHeight = offeredHeight
        #if os(iOS)
        _page = State(initialValue: MemoryInkPage(words: MemoryTextComparison.words(text).count))
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !keyboardWriting {
              HStack {
                Text(verse.reference).font(Theme.cardTitle).foregroundStyle(ContentKind.memory.color)
                    .accessibilityIdentifier("memory.writing.reference")
                Spacer(minLength: 4)
                Text("\(remaining) to go").font(Theme.small).foregroundStyle(Theme.muted)
            }
            Text(mode == .free ? "Free practice · schedule unchanged" : "Due review")
                .font(Theme.small).foregroundStyle(Theme.muted)
            }
            if input == .fullWords {
                if !keyboardWriting { Text("Write the whole passage, then Check.").font(Theme.small).foregroundStyle(Theme.muted) }
                #if os(iOS)
                MemoryFullWordsField(text: answerBinding, focused: $focused, checkEnabled: !recognition.busy && !isEmpty,
                                     check: check, reveal: { attempt.reveal(); focused = false }, retry: retry)
                    .frame(height: focused ? min(220, max(88, offeredHeight - 160)) : 220).id("memory.practice.input")
                #else
                TextEditor(text: answerBinding).font(.reading(18)).frame(minHeight: 220)
                    .focused($focused).autocorrectionDisabled()
                    .accessibilityLabel("Type the whole passage").accessibilityIdentifier("memory.words.field")
                #endif
            }
            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .pad {
                inkControls
                    .frame(height: input == .handwriting ? nil : 0)
                    .clipped().opacity(input == .handwriting ? 1 : 0)
                    .allowsHitTesting(input == .handwriting).accessibilityHidden(input != .handwriting)
            }
            #endif
            if !keyboardWriting {
              FlowLayout(spacing: 8) {
                Button(recognition.busy ? "Reading…" : "Check", action: check)
                    .buttonStyle(.prominentPill).disabled(recognition.busy || isEmpty)
                    .accessibilityIdentifier("memory.writing.check")
                Button("Show answer") { attempt.reveal(); focused = false }
                    .buttonStyle(.pill).accessibilityIdentifier("memory.writing.show")
                Button("Try again", action: retry).buttonStyle(.pill).accessibilityIdentifier("memory.writing.again")
            }
            }
            if let problem = recognition.problem { Text(problem).font(Theme.small).foregroundStyle(.red) }
            if let result = attempt.result { feedback(result) }
            if attempt.revealed {
                Text(text).font(.reading(18)).accessibilityIdentifier("memory.writing.answer")
            }
            if attempt.finished { grades }
        }
        .onChange(of: input) { _, _ in recognition.invalidate(); focused = false }
        .onDisappear { recognition.invalidate() }
        #if os(iOS)
        .onChange(of: page.revision) { _, _ in recognition.invalidate(); attempt.rewrite(.handwriting) }
        .preference(key: MemoryWritingFocusPreference.self, value: focused && input == .fullWords)
        #endif
        .sheet(item: $correction) { item in
            MemoryReadingCorrectionSheet(reading: item.reading, target: item.target, spacing: item.spacing) { corrected in
                attempt.correctReading(indices: item.indices, to: corrected)
            } confirmSpacing: {
                attempt.confirmSpacing(indices: item.indices)
            }
        }
    }

    private var keyboardWriting: Bool {
        #if os(iOS)
        focused && input == .fullWords
        #else
        false
        #endif
    }

    private var answerBinding: Binding<String> {
        Binding(get: { answer }, set: { value in
            if answer != value { recognition.invalidate(); attempt.rewrite(.fullWords); answer = value }
        })
    }

    private var isEmpty: Bool {
        if input == .fullWords { return MemoryTextComparison.words(answer).isEmpty }
        #if os(iOS)
        return page.drawing.strokes.isEmpty
        #else
        return true
        #endif
    }

    #if os(iOS)
    private var inkControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Write the whole passage. Two fingers scroll the page; your ink stays after Check.")
                .font(Theme.small).foregroundStyle(Theme.muted)
            MemoryInkCanvas(page: page).frame(height: 380).clipShape(RoundedRectangle(cornerRadius: 8))
            FlowLayout(spacing: 8) {
                Button("Undo") { page.undo() }.buttonStyle(.pill).accessibilityIdentifier("memory.ink.undo")
                Button(page.erasing ? "Pen" : "Eraser") { page.erasing.toggle() }
                    .buttonStyle(.pill).accessibilityIdentifier("memory.ink.eraser")
                Button("More room") { page.height = min(6000, page.height + 800) }
                    .buttonStyle(.pill).disabled(page.height >= 6000).accessibilityIdentifier("memory.ink.grow")
                Button(page.fingerInk ? "Pencil only" : "Finger ink") { page.fingerInk.toggle() }.buttonStyle(.pill)
            }
            Text("\(page.drawing.strokes.count) strokes · leaving practice discards this page")
                .font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("memory.ink.strokes")
        }
    }
    #endif

    private func feedback(_ result: MemoryTextComparison.Result) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(result.matched) matched · \(result.slips) slips · \(result.unclear) unclear")
                .font(Theme.small).accessibilityIdentifier("memory.writing.result")
            Text("\(result.missing) missing · \(result.extras.count) extra. The unwritten remainder counts as missing.")
                .font(Theme.small).foregroundStyle(Theme.muted)
            Text("I read: " + attempt.reading.map(\.original).joined(separator: " "))
                .font(Theme.small).accessibilityIdentifier("memory.writing.reading")
            FlowLayout(spacing: 8) {
                ForEach(result.target) { word in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(word.original).foregroundStyle(color(word.status))
                        if word.status == .wrong { Text("You wrote: " + word.reading).font(Theme.small) }
                        if word.status == .missing { Text("Missing").font(Theme.small) }
                        if word.status == .unclear { Text("I read: " + word.reading).font(Theme.small) }
                    }
                    .font(.reading(16)).accessibilityElement(children: .combine)
                    .accessibilityIdentifier("memory.word.\(word.index).\(word.status.rawValue)")
                }
            }
            ForEach(result.extras) { extra in
                Text("Extra: " + extra.word.original).foregroundStyle(extra.requiresConfirmation ? .orange : .red)
                    .accessibilityIdentifier("memory.extra.\(extra.index)")
            }
            ForEach(result.unclearGroups, id: \.self) { indices in
                FlowLayout(spacing: 8) {
                    let reading = indices.filter { attempt.reading.indices.contains($0) }.map { attempt.reading[$0].original }.joined(separator: " ")
                    let targets = result.target.filter { $0.inputIndices == indices }
                    let expected = targets.map(\.original).joined(separator: " ")
                    Text("Unclear: " + reading).foregroundStyle(.orange).font(Theme.small)
                    Button("Fix what I read") {
                        correction = .init(indices: indices, reading: reading, target: expected,
                                           spacing: result.spacingGroups.contains(indices))
                    }
                        .buttonStyle(.pill).accessibilityIdentifier("memory.fix.\(indices.first ?? -1)")
                    Button("Rewrite", action: retry).buttonStyle(.pill).accessibilityIdentifier("memory.rewrite.\(indices.first ?? -1)")
                }
            }
        }
    }
    private func color(_ status: MemoryTextComparison.Status) -> Color {
        switch status { case .matched: .green; case .wrong, .missing: .red; case .unclear: .orange }
    }
    private var grades: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(attempt.suggestedGrade.map { "Suggested from your first check: " + $0.capitalized } ??
                 (attempt.firstResult == nil ? "Answer shown · choose your grade." : attempt.showingFirst ?
                  "Resolve the first check’s unclear reading for a suggestion, or choose your grade." :
                  "Your first check still has unclear words. Choose your grade; this retry doesn’t replace it."))
                .font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("memory.writing.suggestion")
            FlowLayout(spacing: 8) {
                if MemoryPractice.canGrade(verse, mode: mode, today: model.today) {
                    ForEach(["again", "hard", "good", "easy"], id: \.self) { grade in
                        Button(grade.capitalized) { _ = completed(grade) }
                            .buttonStyle(PillButtonStyle(look: grade == attempt.suggestedGrade ? .prominent : .quiet))
                            .accessibilityIdentifier("memory.grade." + grade)
                    }
                } else {
                    Button(remaining > 1 ? "Next verse" : "Finish practice") { _ = completed(nil) }
                        .buttonStyle(.prominentPill).accessibilityIdentifier("memory.practice.next")
                }
            }
        }
    }
    private func retry() {
        recognition.invalidate(); attempt.rewrite(input)
        if input == .fullWords { answer = "" }
        #if os(iOS)
        if input == .handwriting { page.clear() }
        #endif
    }
    private func check() {
        focused = false
        guard attempt.result == nil else { return }
        if input == .fullWords {
            recognition.checkWords(MemoryTextComparison.words(answer, verseNumbers: Set(verse.start...verse.end)), target: text) { result in
                attempt.check(result.words, comparison: result.comparison, from: .fullWords)
            }
            return
        }
        #if os(iOS)
        var engine: any MemoryHandwritingEngine = VisionMemoryHandwritingEngine()
        #if DEBUG
        if ProcessInfo.processInfo.environment["WOL_MEMORY_RECOGNIZER"] == "mixed",
           let debug = DebugMemoryHandwritingEngine.mixed(target: text, scratchStore: ProcessInfo.processInfo.environment["WOL_STORE_DIR"]) {
            engine = debug
        }
        #endif
        let revision = page.revision
        recognition.check(page.snapshot(), engine: engine, target: text, verseNumbers: Set(verse.start...verse.end)) { result in
            guard page.revision == revision else { return }
            attempt.check(result.words, comparison: result.comparison, from: .handwriting)
        }
        #endif
    }
}

private struct MemoryReadingCorrectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    #if os(iOS)
    @State private var focused = false
    #endif
    let saved: (String) -> Void
    let target: String
    let spacing: Bool
    let confirmSpacing: () -> Void
    init(reading: String, target: String, spacing: Bool, saved: @escaping (String) -> Void, confirmSpacing: @escaping () -> Void) {
        _text = State(initialValue: reading); self.saved = saved; self.target = target; self.spacing = spacing; self.confirmSpacing = confirmSpacing
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Fix what I read").font(Theme.cardTitle)
            Text("Enter what you actually wrote. This corrects recognition, not your recall.").font(Theme.small)
            if spacing {
                Text("Word boundaries can change the meaning. The target words are: " + target).font(Theme.small)
                Text("Confirming spacing leaves any unclear letters unresolved. Use the reading field to confirm those too.").font(Theme.small)
                Button("I wrote those words; only spacing differs") { confirmSpacing(); dismiss() }
                    .buttonStyle(.pill).accessibilityIdentifier("memory.correction.spacing")
            }
            #if os(iOS)
            MemoryPracticeField(text: $text, focused: $focused, placeholder: "Your written word", identifier: "memory.correction.field")
            #else
            TextField("Your written word", text: $text).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("memory.correction.field").autocorrectionDisabled()
            #endif
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.pill)
                Button("Use reading") { saved(text); dismiss() }.buttonStyle(.prominentPill)
                    .disabled(MemoryTextComparison.normalize(text).isEmpty).accessibilityIdentifier("memory.correction.save")
            }
        }.padding(24).frame(minWidth: 0, maxWidth: 460)
    }
}
