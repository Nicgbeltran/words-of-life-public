import SwiftUI

/// A place to memorise without waiting for the daily schedule. All session state is ephemeral.
struct MemoryPage: View {
    @Environment(AppModel.self) private var model
    @State private var session: MemoryPractice.Session?
    @State private var reference = ""
    @State private var addProblem: String?
    @State private var added: String?
    #if os(iOS)
    @State private var calibrating = false
    @State private var writingFocused = false
    #endif
    #if os(iOS)
    @State private var referenceFocused = false
    #else
    @FocusState private var referenceFocused: Bool
    #endif

    var body: some View {
        GeometryReader { geometry in
          ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heading.frame(height: compactWriting ? 0 : nil).clipped().opacity(compactWriting ? 0 : 1).accessibilityHidden(compactWriting)
                    practice(offeredHeight: geometry.size.height).id("memory.practice.top")
                    addVerses
                    verseList
                }
                .padding(20)
                .frame(minWidth: 0, maxWidth: 760, alignment: .leading)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .top)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .onChange(of: session?.currentID) { _, id in
                if id != nil { withAnimation { proxy.scrollTo("memory.practice.top", anchor: .top) } }
            }
            #if os(iOS)
            // The scroll view follows the keyboard's safe area, then reveals the active field.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                if !referenceFocused { withAnimation { proxy.scrollTo("memory.practice.input", anchor: .bottom) } }
            }
            #endif
          }
        }
        .background(Theme.deskStyle)
        .navigationTitle("Memory")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("memory.page")
        #if os(iOS)
        .onPreferenceChange(MemoryWritingFocusPreference.self) { writingFocused = $0 }
        #endif
        #if os(iOS)
        .sheet(isPresented: $calibrating) { MemoryCalibrationView() }
        #endif
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Memory", systemImage: ContentKind.memory.symbol)
                    .font(Theme.cardTitle).foregroundStyle(ContentKind.memory.color)
                Text("\(model.memoryDueCount) due now · \(model.memoryVerses.filter { $0.retiredAt == nil }.count) learning"
                     + (model.studiedWords.contains { $0.reviewing && !$0.removed } ? " · words from My words too" : ""))
                    .font(Theme.small).foregroundStyle(Theme.muted)
                Text("Practise any verse or Practise all leaves your review schedule unchanged.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("memory.free.explanation")
            }
            Spacer(minLength: 8)
            // What the window's toolbar held (decision 118: no toolbar row): back to the reader,
            // and on the iPad the handwriting's calibration.
            Button { model.leaveToday() } label: { Label(model.readerPlaceName, systemImage: "book") }
                .accessibilityIdentifier("memory.back")
                .buttonStyle(.pill)
            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .pad {
                Menu {
                    Button("Calibrate handwriting") { calibrating = true }
                        .accessibilityIdentifier("memory.calibrate")
                } label: { Label("Memory options", systemImage: "ellipsis.circle").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }
                .accessibilityIdentifier("memory.menu")
            }
            #endif
        }
    }

    private var compactWriting: Bool {
        #if os(iOS)
        writingFocused
        #else
        false
        #endif
    }

    private func practice(offeredHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 8) {
                Button("Practise due") {
                    // Due verses, then My words' due words (lane my-words): one practice, one count.
                    guard model.memoryDueCount > 0 else { return }
                    session = MemoryPractice.session(model.memoryVerses, words: model.studiedWords, today: model.today)
                }
                    .buttonStyle(.prominentPill)
                    .disabled(model.memoryDueCount == 0)
                    .accessibilityIdentifier("memory.practise")
                Button("Practise all") { start(model.memoryVerses.filter { $0.retiredAt == nil }, mode: .free) }
                    .buttonStyle(.pill(.memory))
                    .disabled(!model.memoryVerses.contains { $0.retiredAt == nil })
                    .accessibilityIdentifier("memory.practiseAll")
                if session != nil {
                    Button("Stop practice") { session = nil }
                        .buttonStyle(.pill)
                        .accessibilityIdentifier("memory.stop")
                }
            }
            .frame(height: compactWriting ? 0 : nil).clipped().opacity(compactWriting ? 0 : 1).accessibilityHidden(compactWriting)
            // Why Practise due is off (lane daily-plain, W1-40).
            if session == nil, model.wordsDue.isEmpty, let why = MemoryPractice.nothingDue(model.memoryVerses, today: model.today) {
                Text(why).font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("memory.nothingDue")
            }
            if let session, let uid = session.currentUID {
                if let verse = model.memoryVerses.first(where: { $0.uid == uid }) {
                    MemoryPracticeView(verse: verse, mode: session.mode, remaining: session.remaining, skipped: skip) { grade in
                        guard model.finishMemoryPractice(verse, mode: session.mode, grade: grade) else { return false }
                        advance()
                        return true
                    }
                    .environment(\.memoryPracticeOfferedHeight, offeredHeight)
                    .id(session.currentID)
                } else if let word = model.studiedWords.first(where: { $0.uid == uid }) {
                    MyWordPracticeCard(word: word, remaining: session.remaining, skipped: skip, graded: advance)
                        .id(session.currentID)
                } else {
                    Text("This memory verse is no longer available.").font(Theme.small).foregroundStyle(Theme.muted)
                    Button("Next verse") { advance() }.buttonStyle(.pill).accessibilityIdentifier("memory.next")
                }
            } else {
                Text(model.memoryDueCount == 0 ? "Choose a verse below to practise whenever you like." : "Review what’s due, or choose a verse below for free practice.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
            }
        }
        .studyCard(.memory, padding: 14)
    }

    private var addVerses: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add verses").font(Theme.cardTitle).foregroundStyle(Theme.ink)
            Text("One to five verses in one chapter, from \(StudyBible.id).").font(Theme.small).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                #if os(iOS)
                MemoryPracticeField(text: $reference, focused: $referenceFocused, placeholder: "Rom 8:28–30",
                                    identifier: "memory.add.field", submitted: add)
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .accessibilityLabel("Memory verse reference")
                #else
                TextField("Rom 8:28–30", text: $reference)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .accessibilityLabel("Memory verse reference")
                    .accessibilityIdentifier("memory.add.field")
                    .focused($referenceFocused)
                    .autocorrectionDisabled()
                    .onSubmit(add)
                #endif
                Button("Add", action: add).buttonStyle(.pill(.memory))
                    .accessibilityIdentifier("memory.add.button")
            }
            if let addProblem {
                Text(addProblem).font(Theme.small).foregroundStyle(.red).accessibilityIdentifier("memory.add.error")
            } else if let added {
                Text(added).font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("memory.add.result")
            }
        }
        .studyCard(.memory, padding: 14)
    }

    private var verseList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("All memory verses").font(Theme.cardTitle).foregroundStyle(Theme.ink)
            if model.memoryVerses.isEmpty {
                // w1-frontdoor: why, and the Bible to choose verses in.
                EmptyPageHint(.memory) { model.frontDoorShowBible() }
            }
            ForEach(model.memoryVerses, id: \.uid) { verse in
                MemoryVerseRow(verse: verse) {
                    start([verse], mode: .free)
                }
            }
            // Words from My words whose review he turned on (lane my-words): Retire turns it off, keeping
            // the schedule; Restore turns it on again.
            let words = model.studiedWords.filter { !$0.removed && ($0.reviewing || $0.reps > 0) }
            if !words.isEmpty {
                Text("Words from My words").font(Theme.cardTitle).foregroundStyle(Theme.ink).padding(.top, 8)
                ForEach(words) { word in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(word.lemma).font(.study(18)).foregroundStyle(Theme.ink)
                        Text(word.reviewing ? MyWordMeaning.next(word, today: model.today) : "Retired")
                            .font(Theme.small).foregroundStyle(Theme.muted)
                            .accessibilityIdentifier("memory.word.status." + word.strong)
                        Spacer(minLength: 6)
                        Button(word.reviewing ? "Retire" : "Restore") {
                            model.save { try model.actions.reviewWord(word.strong, on: !word.reviewing, today: model.today) }
                        }
                        .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
                    }
                    .studyCard(.memory, padding: 12)
                }
            }
        }
    }

    private func start(_ verses: [MemoryVerse], mode: MemoryPractice.Mode) {
        guard !verses.isEmpty else { return }
        session = MemoryPractice.session(verses, mode: mode, today: model.today)
    }

    private func advance() {
        guard var next = session else { return }
        next.advance()
        session = next.currentUID == nil ? nil : next
    }

    private func skip() {
        guard var next = session else { return }
        next.skip()
        session = next.currentUID == nil ? nil : next
    }

    private func add() {
        do {
            let verse = try model.addMemory(reference: reference)
            added = "\(verse.reference) added. Its first review is today; after that it comes back sooner or later as you grade it."
            addProblem = nil
            reference = ""
            referenceFocused = false
        } catch {
            added = nil
            addProblem = error.localizedDescription
        }
    }
}

private struct MemoryVerseRow: View {
    @Environment(AppModel.self) private var model
    let verse: MemoryVerse
    let practise: () -> Void
    @State private var revealed = false

    var body: some View {
        let text = try? MemoryPractice.text(verse, library: model.library)
        return VStack(alignment: .leading, spacing: 8) {
            Text(verse.reference).font(Theme.cardTitle).foregroundStyle(ContentKind.memory.color)
            Text(MemoryPractice.status(verse, today: model.today))
                .font(Theme.small).foregroundStyle(Theme.muted)
                .accessibilityIdentifier("memory.status.\(verse.uid)")
            if let text {
                Text(revealed ? text : MemoryPractice.cue(text)).font(.reading(16)).foregroundStyle(Theme.ink)
                    .accessibilityIdentifier("memory.cue.\(verse.uid)")
            } else {
                Text("\(StudyBible.id) text unavailable on this device.").font(Theme.small).foregroundStyle(Theme.muted)
            }
            FlowLayout(spacing: 8) {
                Button("Practise any verse", action: practise)
                    .buttonStyle(.pill(.memory))
                    .disabled(text == nil)
                    .accessibilityLabel("Practise \(verse.reference) freely")
                    .accessibilityIdentifier("memory.practiseAny.\(verse.uid)")
                Button(revealed ? "Hide words" : "Reveal words") { revealed.toggle() }
                    .buttonStyle(.pill)
                    .disabled(text == nil)
                    .accessibilityIdentifier("memory.reveal.\(verse.uid)")
                Button("Open in reader") {
                    model.tab = nil
                    model.readBible(StudyBible.id)
                    model.show(.init(book: verse.book, chapter: verse.chapter, verse: verse.start, endVerse: verse.end))
                }
                .buttonStyle(.pill)
                .accessibilityIdentifier("memory.open.\(verse.uid)")
                Button(verse.retiredAt == nil ? "Retire" : "Restore") {
                    model.save { try model.actions.retireMemory(verse, restore: verse.retiredAt != nil) }
                }
                .buttonStyle(.pill)
                .accessibilityIdentifier("memory.retire.\(verse.uid)")
            }
        }
        .studyCard(.memory, padding: 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("memory.verse.\(verse.uid)")
    }
}

/// The very same first-letter practice controls on Today and the full Memory page.
struct MemoryPracticeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.memoryPracticeOfferedHeight) private var offeredHeight
    let verse: MemoryVerse
    let mode: MemoryPractice.Mode
    let remaining: Int
    let skipped: () -> Void
    let completed: (String?) -> Bool

    var body: some View {
        if let text = try? MemoryPractice.text(verse, library: model.library) {
            MemoryInputPracticeView(text: text, verse: verse, mode: mode, remaining: remaining, completed: completed, offeredHeight: offeredHeight)
                .id(text)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(verse.reference).font(Theme.cardTitle)
                Text("The complete \(StudyBible.id) passage isn't available on this device with its original source. Open it in the reader to check.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
                Button("Open in reader") {
                    model.tab = nil
                    model.readBible(StudyBible.id)
                    model.show(.init(book: verse.book, chapter: verse.chapter, verse: verse.start, endVerse: verse.end))
                }
                .buttonStyle(.pill).accessibilityIdentifier("memory.practice.open")
                Button("Skip for now", action: skipped)
                    .buttonStyle(.pill).accessibilityIdentifier("memory.practice.skip")
            }
        }
    }
}

struct MemoryRecallView: View {
    @Environment(AppModel.self) private var model
    let verse: MemoryVerse
    let mode: MemoryPractice.Mode
    let remaining: Int
    let completed: (String?) -> Bool
    @Binding var recall: MemoryPractice.Recall
    @Binding var history: MemoryWritingAttempt
    #if os(iOS)
    @State private var focused = false
    #else
    @FocusState private var focused: Bool
    #endif
    @State private var clozeExpanded = false
    @State private var clozeLevel: MemoryCloze.Level = .reveal50
    @State private var peekedTokenIDs: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verse.reference).font(Theme.cardTitle).foregroundStyle(ContentKind.memory.color)
                    .accessibilityIdentifier("memory.practice.reference")
                Spacer(minLength: 4)
                Text("\(remaining) to go").font(Theme.small).foregroundStyle(Theme.muted)
            }
            Text(mode == .free ? "Free practice · schedule unchanged" : "Due review")
                .font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("memory.practice.mode")
            Text(recalledText).font(.reading(16)).accessibilityIdentifier("memory.practice.words")
            DisclosureGroup("Active Recall Cloze & Whole-Passage Scaffold", isExpanded: $clozeExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Cloze Level", selection: $clozeLevel) {
                        ForEach(MemoryCloze.Level.allCases) { lvl in
                            Text(lvl.rawValue).tag(lvl)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: clozeLevel) { _, newLevel in
                        peekedTokenIDs.removeAll()
                        if clozeExpanded, newLevel != .blank {
                            history.markScaffoldAssisted()
                        }
                    }

                    let passageVerses = model.library.verses(verse.book, verse.chapter, verse.start, verse.end, 20)
                        .map { ($0.verse, $0.text) }
                    let segments = MemoryCloze.passageSegments(
                        verses: passageVerses.isEmpty ? [(verse.start, recall.words.map(\.word).joined(separator: " "))] : passageVerses,
                        level: clozeLevel
                    )
                    ForEach(segments) { seg in
                        VStack(alignment: .leading, spacing: 4) {
                            if segments.count > 1 {
                                Text("\(verse.book) \(verse.chapter):\(seg.verse)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            FlowLayout(spacing: 4) {
                                ForEach(seg.tokens.filter(\.isWord)) { tok in
                                    let key = seg.verse * 10000 + tok.id
                                    let revealed = !tok.hidden || peekedTokenIDs.contains(key)
                                    Button {
                                        if tok.hidden {
                                            if peekedTokenIDs.contains(key) {
                                                peekedTokenIDs.remove(key)
                                            } else {
                                                peekedTokenIDs.insert(key)
                                                history.markScaffoldAssisted()
                                            }
                                        }
                                    } label: {
                                        Text(revealed ? tok.text : tok.hint)
                                            .font(.reading(15))
                                            .padding(.horizontal, tok.hidden ? 5 : 1)
                                            .padding(.vertical, 2)
                                            .background(tok.hidden ? (revealed ? Theme.accent.opacity(0.16) : Color.secondary.opacity(0.14)) : .clear,
                                                        in: RoundedRectangle(cornerRadius: 4))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    Text(history.scaffoldAssisted
                         ? "Scaffold used — recall grade suggestion caps at Hard."
                         : "Tap any blank to peek; raise the cloze level as the passage sticks.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            }
            .onChange(of: clozeExpanded) { _, expanded in
                if expanded, clozeLevel != .blank {
                    history.markScaffoldAssisted()
                }
            }
            .font(.caption.weight(.medium))
            .accessibilityIdentifier("memory.cloze.scaffold")
            if !recall.finished {
                HStack(spacing: 8) {
                    #if os(iOS)
                    MemoryPracticeField(text: typedBinding, focused: $focused)
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .id("memory.practice.input")
                    #else
                    TextField("Type the first letter of each word", text: typedBinding)
                        .textFieldStyle(.roundedBorder).labelsHidden().autocorrectionDisabled()
                        .focused($focused)
                        .accessibilityLabel("Type the first letter of each word")
                        .accessibilityIdentifier("memory.practice.field")
                        .id("memory.practice.input")
                    #endif
                    Button("Show") { recall.revealed = true; history.reveal(); focused = false }
                        .buttonStyle(.pill).accessibilityIdentifier("memory.practice.show")
                }
            } else {
                Text(recall.result).font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("memory.practice.result")
                Text(history.suggestedGrade.map { "Suggested from your first attempt: " + $0.capitalized } ?? "No grade suggestion while the first reading is unclear.")
                    .font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("memory.first.suggestion")
                FlowLayout(spacing: 8) {
                    if MemoryPractice.canGrade(verse, mode: mode, today: model.today) {
                        ForEach(["again", "hard", "good", "easy"], id: \.self) { grade in
                            Button(grade.capitalized) { finish(grade) }
                                .buttonStyle(PillButtonStyle(look: grade == history.suggestedGrade ? .prominent : .quiet))
                                .accessibilityIdentifier("memory.grade.\(grade)")
                        }
                    } else {
                        Button(remaining > 1 ? "Next verse" : "Finish practice") { finish(nil) }
                            .buttonStyle(.prominentPill).accessibilityIdentifier("memory.practice.next")
                    }
                    Button("Practise again") { recall.reset(); history.rewrite(.firstLetters) }
                        .buttonStyle(.pill).accessibilityIdentifier("memory.practice.again")
                }
            }
        }
        .onChange(of: recall.finished) { if recall.finished { focused = false } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("memory.practice")
    }

    private var typedBinding: Binding<String> {
        Binding(get: { recall.typed }, set: { value in
            recall.typed = value
            let progress = recall.progress
            history.observeFirstLetters(words: recall.words.map(\.word), missed: progress.missed, done: progress.done)
        })
    }

    private var recalledText: AttributedString {
        let progress = recall.progress
        return recall.words.enumerated().map { (index: Int, word: Daily.RecallWord) -> AttributedString in
            let visible = recall.revealed || index < progress.shown
            let masked = String(word.word.map { $0.isLetter || $0.isNumber ? "_" : $0 })
            var piece = AttributedString((visible ? word.word : masked) + " ")
            if progress.missed.contains(index) { piece.foregroundColor = .red }
            else if !visible { piece.foregroundColor = .secondary }
            return piece
        }.reduce(AttributedString(), +)
    }

    private func finish(_ grade: String?) {
        guard completed(grade) else { return }
        recall.reset()
        focused = false
    }
}
