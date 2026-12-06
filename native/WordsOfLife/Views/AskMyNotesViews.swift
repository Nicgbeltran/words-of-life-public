import SwiftUI

/// Ask my notes (Model/AskMyNotes.swift, decision 91): a question, and an answer from his own
/// notes, highlights and prayers only, each sentence citing its sources; a citation (in the
/// answer or the list under it) opens what it cites. A Labs feature: Study › Ask My Notes… (⇧⌘A)
/// and the iPad reader's More, once Settings › Labs turns it on. The layout takes the width its
/// parent offers (a stack in a scroll view); nothing in it is chosen from its own measured size.
struct AskMyNotesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    @Environment(\.pageTab) private var host
    /// Closes the sheet; in a tab (lane Every tab) the page stays: its tab's × closes it, and a
    /// dismiss there could take a collapsed iPad split back to the sidebar.
    private func leave() { if !inTab { dismiss() } }
    @AppStorage(Labs.askModelKey, store: AppModel.viewDefaults) private var choice = LocalModels.Choice.automatic.rawValue
    @AppStorage(AskLibraryFilter.storageKey, store: AppModel.viewDefaults) private var filterData = Data()
    @State private var scope: AskScope
    @State private var filter = AskLibraryFilter()
    @State private var question: String
    @State private var phase: Phase
    @State private var running: Task<Void, Never>?
    @FocusState private var fieldFocused: Bool
    /// The question not asked yet, kept for this window's tab as it's typed (StudyDrafts, W2-06): a
    /// closed tab, a layout applied or the iPad's window going never loses it.
    private var draftURL: URL { StudyDrafts.ask(Store.folder, slot: model.slot, host: host) }

    enum Phase: Equatable {
        case idle
        case looking(String)
        case done(question: String, answer: AskAnswer)
        case failed(String)
    }

    /// `asked`: a question already answered (the debug scene's picture).
    init(asked: (question: String, answer: AskAnswer)? = nil, initialScope: AskScope = .notesOnly) {
        _scope = State(initialValue: asked?.answer.scope ?? initialScope)
        _question = State(initialValue: asked?.question ?? "")
        _phase = State(initialValue: asked.map { .done(question: $0.question, answer: $0.answer) } ?? .idle)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field
                    scopeControls
                    content
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Ask My Notes")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetDone { dismiss() }.accessibilityIdentifier("ask.done")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 660, minHeight: 480, idealHeight: 660)
        #endif
        .onAppear {
            if !filterData.isEmpty, let decoded = try? JSONDecoder().decode(AskLibraryFilter.self, from: filterData) {
                filter = decoded
            }
            if phase == .idle, question.isEmpty, let draft = StudyDrafts.read(StudyDrafts.Ask.self, draftURL) {
                question = draft.text
            }
            fieldFocused = phase == .idle
            #if DEBUG
            // The debug scene's question (DebugScene+Ask.swift), asked as he would.
            if phase == .idle, let asked = ProcessInfo.processInfo.environment["WOL_ASK"], !asked.isEmpty {
                question = asked
                ask()
            }
            #endif
        }
        .onChange(of: filter) { _, next in
            if let encoded = try? JSONEncoder().encode(next) { filterData = encoded }
        }
        .onChange(of: question) { _, typed in keepDraft(typed) }
        .onDisappear { running?.cancel() }
    }

    private var field: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            TextField(scope.includesLibrary ? "Ask your notes & offline library…" : "What do my notes say about…", text: $question)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onSubmit(ask)
                .accessibilityIdentifier("ask.question")
            Button("Ask", action: ask)
                .buttonStyle(.borderedProminent)
                .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLooking || (scope == .libraryOnly && !filter.hasAny))
                .accessibilityIdentifier("ask.ask")
        }
    }

    private var scopeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Scope", selection: $scope) {
                ForEach(AskScope.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("ask.scope")

            if scope.includesLibrary {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        shelfChip("Commentaries", isOn: $filter.commentaries, id: "ask.filter.commentaries")
                        shelfChip("Classic Books", isOn: $filter.books, id: "ask.filter.books")
                        shelfChip("Sermons", isOn: $filter.sermons, id: "ask.filter.sermons")
                        shelfChip("Obsidian Vault", isOn: $filter.vault, id: "ask.filter.vault")
                        shelfChip("Confessions & Dicts", isOn: $filter.confessions, id: "ask.filter.confessions")
                    }
                }
            }
        }
    }

    private func shelfChip(_ title: String, isOn: Binding<Bool>, id: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.caption2)
                Text(title)
                    .font(.caption.weight(isOn.wrappedValue ? .semibold : .regular))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(isOn.wrappedValue ? Theme.accent.opacity(0.14) : Color.secondary.opacity(0.08), in: Capsule())
            .foregroundStyle(isOn.wrappedValue ? Theme.accent : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private var isLooking: Bool {
        if case .looking = phase { return true }
        return false
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .idle:
            Text(scope.includesLibrary
                 ? "Research Mode answers from your chosen notes and offline library works (commentaries, books, Spurgeon’s sermons, Obsidian vault, confessions), cites every claim with [n], and highlights where commentators agree or differ. Everything runs on this \(Device.kind)."
                 : "Answers come only from your notes, highlights and prayers, and say which ones; tap a number to open it. The model runs on this \(Device.kind), so nothing leaves it.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Labs: an early feature. The model can misread a source, so check what it cites.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .looking(let asked):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(scope.includesLibrary ? "Researching your library for “\(asked)”…" : "Looking in your notes for “\(asked)”…")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("ask.looking")
        case .done(let asked, let answer):
            answerView(asked, answer)
        case .failed(let why):
            // Why, in plain words, and Try again: the question stays in the field (W1-45).
            VStack(alignment: .leading, spacing: 8) {
                Label(why, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ask.failed")
                Button("Try again") { ask() }
                    .buttonStyle(.pill)
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("ask.again")
            }
        }
    }

    @ViewBuilder private func answerView(_ asked: String, _ answer: AskAnswer) -> some View {
        Text(asked).font(.headline).fixedSize(horizontal: false, vertical: true)
        switch answer.outcome {
        case .answered:
            // Its references previewed and followed as everywhere (PassageText); its [n] open their notes or library works.
            PassageText(model.linked(Self.linked(answer.text), options: .lists))
                .font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    if let source = Self.source(url, in: answer) { open(source) }
                    return .handled
                })
                .passageGo { target in leave(); model.goToPassage(target.passage) }
                .accessibilityIdentifier("ask.answer")
            if !answer.agreements.isEmpty {
                synthesisBox("Where they agree", icon: "checkmark.seal", tint: Theme.accent,
                             body: answer.agreements, answer: answer, id: "ask.agreements")
            }
            if !answer.differences.isEmpty {
                synthesisBox("Where commentators differ", icon: "arrow.left.arrow.right", tint: .orange,
                             body: answer.differences, answer: answer, id: "ask.differences")
            }
            sources("Sources", answer.cited)
            if !answer.uncited.isEmpty { sources("Also found", answer.uncited, quiet: true) }
        case .notInNotes:
            Label(answer.text, systemImage: "questionmark.circle").font(.callout.weight(.semibold))
                .accessibilityIdentifier("ask.notInNotes")
            sources("What came closest", answer.consulted, quiet: true)
        case .nothingFound:
            Label(answer.text, systemImage: "magnifyingglass").font(.callout).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ask.nothingFound")
        case .noModel(let why):
            Label(why, systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ask.noModel")
            sources("These match your question", answer.consulted, quiet: true)
        }
        if case .nothingFound = answer.outcome {} else {
            let scopeNote = answer.scope == .notesOnly ? "From your notes only"
                : (answer.scope == .libraryOnly ? "From your offline library" : "From your notes and offline library")
            Text("\(scopeNote), by \(answer.modelName) on this \(Device.kind); nothing leaves it.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func synthesisBox(_ title: String, icon: String, tint: Color, body: String, answer: AskAnswer, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            PassageText(model.linked(Self.linked(body), options: .lists))
                .font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    if let source = Self.source(url, in: answer) { open(source) }
                    return .handled
                })
                .passageGo { target in leave(); model.goToPassage(target.passage) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.22), lineWidth: 0.75))
        .accessibilityIdentifier(id)
    }

    private func sources(_ title: String, _ list: [AskSource], quiet: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(list) { source in
                Button { open(source) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(source.number)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(quiet ? Color.secondary : Theme.accent)
                            .frame(minWidth: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(source.kind) · \(source.heading)").font(.caption.bold()).foregroundStyle(Theme.accent)
                                .lineLimit(1)
                            if !source.detail.isEmpty { Text(source.detail).font(.caption2).foregroundStyle(.secondary) }
                            Text(source.text).font(.callout).lineLimit(3).multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask.source.\(source.number)")
            }
        }
    }

    private func ask() {
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty, phase != .looking(asked) else { return }
        running?.cancel()
        phase = .looking(asked)
        let chosenScope = scope
        let chosenFilter = filter
        let search: any AskSearching = chosenScope == .notesOnly
            ? StudyNotesSearch(model: model)
            : AskLibrarySearch(model: model, scope: chosenScope, filter: chosenFilter)
        let pipeline = AskMyNotes(model: LocalModels.model(for: LocalModels.Choice(rawValue: choice) ?? .automatic),
                                  search: search)
        running = Task {
            do {
                let answer = try await pipeline.ask(asked, scope: chosenScope)
                // A newer question (or the sheet closing) has taken over: this one shows nothing.
                guard !Task.isCancelled else { return }
                phase = .done(question: asked, answer: answer)
                if question.trimmingCharacters(in: .whitespacesAndNewlines) == asked { StudyDrafts.remove(draftURL) }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                phase = .failed(AskMyNotes.plainReason(error))
            }
        }
    }

    /// The question as typed, kept until it's answered (one already answered keeps no file).
    private func keepDraft(_ typed: String) {
        if case .done(let asked, _) = phase, asked == typed.trimmingCharacters(in: .whitespacesAndNewlines) {
            StudyDrafts.remove(draftURL)
        } else if !StudyDrafts.keepAsk(typed, draftURL) {
            model.message = "Your question couldn’t be kept in case the page closes: ask it before closing it."
        }
    }

    /// Closes the sheet, then opens what the citation cites.
    private func open(_ source: AskSource) {
        let model = model
        leave()
        DispatchQueue.main.async { AskMyNotes.open(source, in: model) }
    }

    /// The answer with each "[n]" a link (wol-ask://source/n) to its source.
    static func linked(_ text: String) -> AttributedString {
        var out = AttributedString()
        var rest = Substring(text)
        while let match = rest.firstMatch(of: #/\[(\d+)\]/#) {
            out += AttributedString(String(rest[..<match.range.lowerBound]))
            var link = AttributedString("[\(match.output.1)]")
            link.link = URL(string: "wol-ask://source/\(match.output.1)")
            link.foregroundColor = Theme.accent
            out += link
            rest = rest[match.range.upperBound...]
        }
        out += AttributedString(String(rest))
        return out
    }

    static func source(_ url: URL, in answer: AskAnswer) -> AskSource? {
        guard url.scheme == "wol-ask", let n = Int(url.lastPathComponent) else { return nil }
        return answer.consulted.first { $0.number == n }
    }
}

/// On RootView: the Ask my notes and Labs sheets, opened from the menus.
struct AskMyNotesHost: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .sheet(isPresented: $model.askingNotesSheet) { AskMyNotesSheet() }
            .sheet(isPresented: $model.showingLabs) { LabsSheet() }
    }
}
