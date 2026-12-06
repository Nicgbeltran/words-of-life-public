import SwiftUI

// Writing a sermon down as it's preached, on screen (docs/native-plan.md decision 57; ideas 9, 19,
// 20, 63 and 64 of docs/newcomer-walkthrough.md; idea 10's toolbar is in DrawingSheet.swift, which
// keeps the tools). The model's half is App/SermonCaptureModel.swift.
//
// The drawing box's sermon rows go under its title line; the reader gets the same strip while a
// sermon is open and the box isn't; the reader's toolbar gets the Sermon button.

extension EnvironmentValues {
    /// Brings the chapter in over the drawing box where it can't stand beside it (ChapterOver), and
    /// leaves it in if it's there already: a passage gone to from the box's sermon row. Nil where
    /// the chapter is beside the box already, and on the Mac.
    @Entry var revealChapterOverDrawing: (() -> Void)? = nil
}

// MARK: The box's title line (ideas 9, 63)

/// The sermon's name in the drawing box's header (the redesign's sermon header, docs/redesign.md):
/// its title in the reading face, and under it the speaker, the day, the part being written in and
/// what the reader shows ("Pastor Ann Lee · Sunday 5 October 2026 · Sermon capture · Reading John
/// 3:16"). A tap opens the sermon's details (title, speaker, day, main passage, the translation the
/// speaker reads), which an untitled sermon invites. VoiceOver reads it as before: "Writing in
/// Held by God · Sermon capture. Reading John 3:16".
struct SermonWritingContext: View, Equatable {
    @Environment(AppModel.self) private var model
    let sermonUID: String
    /// The wide box's size (the board's ~28-point title); smaller where the box is narrow.
    let large: Bool
    @State private var details = false

    nonisolated static func == (a: Self, b: Self) -> Bool { a.sermonUID == b.sermonUID && a.large == b.large }

    var body: some View {
        // A journal day (lane journal, `JournalBox`): the day in place of the sermon's title, "Journal" in place
        // of its speaker, day and part, and nothing to open (a day has no title, speaker or main passage).
        if let journal = JournalBox(sermonUID: sermonUID) {
            AnyView(journalHead(journal))
        } else {
            AnyView(sermonHead)
        }
    }

    /// A journal day's two lines: "Wednesday, 2 December" and, under it, "Journal · Reading John 3:16". Not a
    /// button: there are no details to open. VoiceOver: "Writing in the journal, Wednesday, 2 December. Reading …".
    private func journalHead(_ journal: JournalBox) -> some View {
        let reading = model.readingLabel
        return VStack(alignment: .leading, spacing: 2) {
            Text(journal.title())
                .font(Theme.display(large ? 28 : 19))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            ViewThatFits(in: .horizontal) {
                metaLine(JournalBox.kind, reading: reading, fixed: true)
                metaLine(JournalBox.kind, reading: nil, fixed: false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(journal.writingIn() + (reading.map { ". Reading \($0)" } ?? ""))
        .accessibilityIdentifier("journalWritingContext")
    }

    private var sermonHead: some View {
        let sermon = model.actions.sermon(sermonUID)
        let heading = model.editing.map { model.writingHeading($0) } ?? sermon?.displayTitle ?? "Sermon notes"
        let untitled = sermon.map { $0.title.isEmpty } ?? false
        let reading = model.readingLabel
        let part = model.sermonPart(of: model.editing).flatMap { SermonRecord.partNames[$0] }
        return Button { details = true } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(sermon?.displayTitle ?? "Sermon notes")
                    .font(Theme.display(large ? 28 : 19))
                    .foregroundStyle(untitled ? Theme.muted : Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                // As much as fits: then without what's being read, then cut short.
                // The start line in the row below asks for a title, speaker and passage (w1-launch-sermon): no invitation here.
                ViewThatFits(in: .horizontal) {
                    meta(sermon, part: part, reading: reading, fixed: true)
                    meta(sermon, part: part, reading: nil, fixed: false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $details) {
            if let sermon { SermonDetails(sermon: sermon) }
        }
        .help(untitled ? "Give this sermon a title, speaker and passage" : "This sermon's title, speaker, day and passage")
        .accessibilityLabel("Writing in \(heading)" + (reading.map { ". Reading \($0)" } ?? ""))
        .accessibilityHint("Shows the sermon's title, speaker, day and main passage")
        .accessibilityIdentifier("sermonWritingContext")
    }

    /// The line under the title: the speaker and the day, the part, what's being read.
    private func meta(_ sermon: SermonSession?, part: String?, reading: String?, fixed: Bool) -> some View {
        let day = sermon.flatMap { SermonRecord.dayLabel($0.heldOn, long: large) } ?? ""
        let line = [sermon?.speaker ?? "", day, part ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return metaLine(line, reading: reading, fixed: fixed)
    }

    /// The line's words, then what's being read.
    private func metaLine(_ line: String, reading: String?, fixed: Bool) -> some View {
        HStack(spacing: 5) {
            if !line.isEmpty { Text(line).foregroundStyle(Theme.muted) }
            if let reading { Text((line.isEmpty ? "" : "· ") + "Reading \(reading)").foregroundStyle(Theme.muted) }
        }
        .font(large ? Font.system(size: 13) : Theme.small)
        .lineLimit(1)
        .fixedSize(horizontal: fixed, vertical: false)
    }
}

/// The sermon's details in a popover from the box's title line: the sermon page's own fields
/// (each saved on Return or leaving it), so naming it never takes the page away.
struct SermonDetails: View {
    let sermon: SermonSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(SermonRecord.dayLabel(sermon.heldOn, long: true) ?? "Sermon", systemImage: "mic").font(.caption.bold())
            SermonFields(sermon: sermon)
            Text("All optional. The page is kept as you write, whatever's filled in.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 420)
        .presentationCompactAdaptation(.popover)
    }
}

// MARK: The box's passage row (ideas 19, 20, 64)

/// Under the box's title line on a sermon's page: a field to go to a passage (typed, or written in
/// it with Apple Pencil), which takes the reader there and cites it in the sermon; the main
/// passage's chip, always in the same place, whose tap opens the sermon's passage editor (lane
/// sermon-passages: change the main passage, add others, go to one; its menu still goes there); and
/// the passages cited, in order, one tap each. Always this tall, whatever it holds, so nothing in it
/// moves the page; going anywhere moves only the reader (beside the box, or in over it where
/// there's no room beside; on the Mac, a peek over the page).
struct SermonPassageRow: View, Equatable {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.revealChapterOverDrawing) private var revealChapter
    #endif
    let sermonUID: String
    let narrow: Bool
    var focus: FocusState<Bool>.Binding
    @State private var typed = ""
    /// What couldn't be read as a passage, said in the row for a few seconds (never an alert).
    @State private var note: String?
    /// The chip just cited or gone to, outlined for a moment.
    @State private var fresh: String?
    /// The passage editor, open from the main chip (or "+ Main passage").
    @State private var editingPassages = false
    /// The Mac: the passage peeked at over the page, and from which chip ("field" for the field).
    @State private var peek: String?
    @State private var peekPassage: Daily.Passage?

    static let height: CGFloat = 30

    nonisolated static func == (a: Self, b: Self) -> Bool { a.sermonUID == b.sermonUID && a.narrow == b.narrow }

    /// A journal day's row (lane journal, `JournalBox`): Go to & cite and the cited chips, with no start
    /// line, no main passage and no chip to add one.
    private var journal: Bool { JournalBox(sermonUID: sermonUID) != nil }

    var body: some View {
        let sermon = model.sermon(writing: model.editing) ?? model.actions.sermon(sermonUID)
        let journal = self.journal
        // A day has no main passage; were one ever there (an older build, a sync), its chip is a cited one here.
        let chips = (sermon.map { model.sermonStrip($0) } ?? []).map { c in
            journal && c.isMain ? SermonStripChip(id: c.id, passage: c.passage, isMain: false, reading: c.reading) : c
        }
        let main = chips.first { $0.isMain }
        HStack(spacing: 8) {
            // w1-launch-sermon (S10): while a new sermon has nothing named, the start line; its Passage is this row's
            // Go to & cite field, so there's one passage field, not two.
            if let sermon, model.showsStartLine(sermon) {
                // First call on the row's width, before the chips' scroll: on the line's own body the priority was lost
                // under its frame, and a 760-point tile scrolled a line that fits (seen on the iPad simulator).
                SermonStartLine(sermonUID: sermon.uid, narrow: narrow, said: { words in withAnimation { note = words } })
                    .layoutPriority(1)
                if !narrow { addMain(sermon) }
            } else {
                field
            }
            if let main { mainChip(main, sermon: sermon) } else if let sermon, !journal, !model.showsStartLine(sermon) { addMain(sermon) }
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chips.filter { !$0.isMain }) { c in chip(c, sermon: sermon).id(c.id) }
                    }
                }
                .onChange(of: fresh) { _, now in if let now { withAnimation { scroller.scrollTo(now) } } }
            }
            .overlay(alignment: .leading) { if let note { problem(note) } }
        }
        .frame(height: Self.height)
        .task(id: fresh) {
            guard fresh != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            withAnimation { fresh = nil }
        }
        .task(id: note) {
            guard note != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            withAnimation { note = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(journal ? JournalBox.passagesLabel : "This sermon's passages")
    }

    private var field: some View {
        TextField("Go to a passage", text: $typed, prompt: Text(narrow ? "Go to…" : "Go to & cite: John 3:16"))
            .textFieldStyle(.roundedBorder)
            .font(Theme.label.weight(.regular))
            .frame(width: narrow ? 118 : 196)
            .focused(focus)
            .onSubmit(go)
            .submitLabel(.go)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.words)
            #endif
            .onChange(of: typed) { if note != nil { note = nil } }
            .help("Type a passage (or write it here with Apple Pencil) and press Return: the reader goes there and it's cited in this "
                  + (journal ? "journal day" : "sermon"))
            .accessibilityLabel("Go to a passage and cite it")
            .accessibilityIdentifier("sermonGoTo")
            .popover(isPresented: peeking("field")) { peekView }
            // A journal day has no main chip for its passage editor to hang from: it hangs from behind the field,
            // opened from a cited chip's menu (Change the Passages…). A popover of its own, as the peek's is.
            .background {
                if journal {
                    Color.clear.popover(isPresented: $editingPassages) {
                        editor(model.sermon(writing: model.editing) ?? model.actions.sermon(sermonUID))
                    }
                }
            }
    }

    /// Return in the field: the reader goes there and it's cited; the keyboard goes, so the Pencil
    /// carries on. A problem stays in the row with the words, to fix.
    private func go() {
        switch model.goWhileWriting(typed) {
        case .went(let ref, _, _):
            typed = ""
            focus.wrappedValue = false
            let chip = (model.sermon(writing: model.editing) ?? model.actions.sermon(sermonUID)).flatMap { s in
                model.sermonStrip(s).first { $0.label == ref.formatted }
            }
            withAnimation { fresh = chip?.id }
            reveal(ref, from: "field")
        case .notAPassage(let words):
            withAnimation { note = words }
        }
    }

    /// The passage beside or over the page: the reader beside the box is there already; where the
    /// chapter has no room beside it, it comes in over the page; on the Mac (the box is a sheet
    /// over the window) the passage's peek opens.
    private func reveal(_ ref: PassageRef, from: String) {
        #if os(iOS)
        // A sermon's tab: the Bible in another tile has gone there already; with none on screen, its
        // peek, so a verse cited in church is seen without losing the page.
        if model.sermonBoxInTab != nil {
            if !model.bibleOnScreen { peekPassage = model.peekPassage(ref); peek = from }
        } else { revealChapter?() }
        #else
        if model.sermonBoxInTab != nil, model.bibleOnScreen { return }
        peekPassage = model.peekPassage(ref)
        peek = from
        #endif
    }

    private func open(_ c: SermonStripChip) {
        model.sermonBesideGoes(sermonUID, to: c.passage)  // w1-launch-sermon: the passage beside turns to it (S11)
        if model.sermonBoxInTab == nil || model.bibleOnScreen { model.show(c.passage) }
        withAnimation { fresh = c.id }
        reveal(c.passage, from: c.id)
    }

    private func chip(_ c: SermonStripChip, sermon: SermonSession?) -> some View {
        Button { open(c) } label: {
            SermonChipFace(chip: c, fresh: fresh == c.id, short: narrow)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .contextMenu {
            Button { open(c) } label: { Label("Go to \(c.label)", systemImage: "book") }
            if let sermon, !c.isMain {
                if journal {
                    // No main passage on a journal day; its passages' editor, which a sermon's main chip opens.
                    Button { editingPassages = true } label: { Label(JournalBox.changePassages, systemImage: "pencil") }
                } else {
                    Button { model.makeMainPassage(c.passage, of: sermon) } label: { Label("Make it the main passage", systemImage: "house") }
                }
                Button(role: .destructive) { model.takeOffStrip(c, of: sermon) } label: {
                    Label("Take off the list", systemImage: "minus.circle")
                }
            }
        }
        .help(c.isMain ? "Back to the main passage, \(c.label), wherever the reading went" : "Go to \(c.label)")
        .accessibilityLabel(c.isMain ? "Main passage, \(c.label)" : c.label)
        .accessibilityValue(c.reading ? "Reading now" : "")
        .accessibilityIdentifier(c.isMain ? "sermonMainPassage" : "sermonCited \(c.label)")
        .popover(isPresented: peeking(c.id)) { peekView }
    }

    /// The main passage's chip: its tap opens the passage editor (a pencil on the chip says so);
    /// going there is the editor's chip, the chip's menu, the pill beside the box and the bar.
    private func mainChip(_ c: SermonStripChip, sermon: SermonSession?) -> some View {
        Button { editingPassages = true } label: {
            SermonChipFace(chip: c, fresh: fresh == c.id, short: narrow, edits: true)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .contextMenu {
            Button { open(c) } label: { Label("Go to \(c.label)", systemImage: "book") }
            Button { editingPassages = true } label: { Label("Change the Sermon's Passages…", systemImage: "pencil") }
        }
        .help("The sermon's passages: change the main one, add others after ;, or go to one")
        .accessibilityLabel("Main passage, \(c.label)")
        .accessibilityValue(c.reading ? "Reading now" : "")
        .accessibilityHint("Changes the sermon's passages")
        .accessibilityIdentifier("sermonMainPassage")
        .popover(isPresented: $editingPassages) { editor(sermon) }
        // The peek is a popover of its own, so it hangs from behind the chip, not the chip's editor.
        .background { Color.clear.popover(isPresented: peeking(c.id)) { peekView } }
    }

    /// No main passage yet: a chip to give it one, in the same editor.
    private func addMain(_ sermon: SermonSession) -> some View {
        Button { editingPassages = true } label: {
            Label(narrow ? "Main" : "Main passage", systemImage: "plus")
                .font(Theme.small.weight(.semibold))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .overlay(Capsule().strokeBorder(ContentKind.sermon.color.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .foregroundStyle(ContentKind.sermon.color)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .popover(isPresented: $editingPassages) { editor(sermon) }
        .help("Give this sermon its main passage (and any others): its chip stays here")
        .accessibilityLabel("Add the main passage")
        .accessibilityIdentifier("sermonAddMain")
    }

    @ViewBuilder private func editor(_ sermon: SermonSession?) -> some View {
        if let sermon {
            SermonPassagesEditor(sermon: sermon) { goFromEditor($0) }
                .presentationCompactAdaptation(.popover)
        }
    }

    /// A chip tapped in the editor: it closes, and the reader goes there (on the Mac its peek opens,
    /// once the editor's popover has gone).
    private func goFromEditor(_ c: SermonStripChip) {
        editingPassages = false
        #if os(macOS)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { open(c) }
        #else
        open(c)
        #endif
    }

    private func problem(_ words: String) -> some View {
        Label(words, systemImage: "exclamationmark.circle")
            .font(.caption)
            .foregroundStyle(.red)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.background)
            .accessibilityIdentifier("sermonGoProblem")
    }

        private func peeking(_ id: String) -> Binding<Bool> {
        Binding(get: { peek == id && peekPassage != nil }, set: { if !$0 { peek = nil } })
    }

    @ViewBuilder private var peekView: some View {
        if let peekPassage { PassagePeek(passage: peekPassage) }
    }
}

// MARK: w1-launch-sermon (S10): the start line

/// The start line: one optional line in a new sermon's passage row, Speaker · Title · Passage · Skip, never a form.
/// Nothing takes focus by itself, so the Pencil and finger write at once; writing puts any field's keyboard away. The
/// speaker last heard is a prompt with a button to take it, written only when taken (or Return in the empty field).
/// The title saves on Return or on leaving the field. The passage is the row's Go to & cite field: it becomes the main
/// passage (the passage editor's parsing), the Bible goes there, and the line is done. Each field holds the sermon's
/// uid, so words committed after the sermon ended land on their own sermon. The row's 30 points don't change.
struct SermonStartLine: View {
    @Environment(AppModel.self) private var model
    let sermonUID: String
    let narrow: Bool
    /// What couldn't be read as a passage, said in the row.
    let said: (String) -> Void
    enum Field: Hashable { case speaker, title, passage }
    @FocusState private var field: Field?
    @State private var speaker = ""
    @State private var title = ""
    @State private var passage = ""
    @State private var remembered: String?
    /// What each field last kept or loaded: its base. Words unchanged since are never written again (Skip, the line
    /// going away), and a value changed elsewhere meanwhile is refused until he presses Return after being told.
    @State private var keptTitle = ""
    @State private var keptSpeaker = ""
    @State private var titleChangedElsewhere = false
    @State private var speakerChangedElsewhere = false

    var body: some View {
        let line = HStack(spacing: 6) {
            speakerField
            TextField("Title", text: $title, prompt: Text("Title"))
                .textFieldStyle(.roundedBorder)
                .frame(width: narrow ? 110 : 160)
                .focused($field, equals: .title)
                .onSubmit { keepTitle(explicit: true); field = .passage }
                .accessibilityIdentifier("sermonStart.title")
            passageField
            Button("Skip") { skip() }
                .buttonStyle(.borderless)
                .font(Theme.small)
                .help("Hide this line for this sermon: nothing is written")
                .fixedSize()  // never squeezed to nothing by the chips' scroll beside it (seen at 0 wide on the iPad)
                .accessibilityIdentifier("sermonStart.skip")
        }
        .font(Theme.label.weight(.regular))
        .autocorrectionDisabled()
        // Whole where the width offered holds it, else scrolling sideways: chosen from the width offered, not the
        // box's (a tile 560–680 points wide held less than the whole line and "+ Main passage", which spilled past
        // both edges of the box). First call on the row's width before the chips' scroll beside it.
        Group {
            if narrow {
                ScrollView(.horizontal, showsIndicators: false) { line }
            } else {
                ViewThatFits(in: .horizontal) {
                    line.fixedSize(horizontal: true, vertical: false)
                    ScrollView(.horizontal, showsIndicators: false) { line }
                }
            }
        }
        .frame(height: SermonPassageRow.height)
        .onAppear {
            remembered = model.rememberedSpeaker(excluding: sermonUID)
            follow()
        }
        // A title or speaker set elsewhere (Details, Claude, another device) shows here while its field is idle.
        .onChange(of: model.revision) { follow() }
        .onChange(of: field) { old, now in
            model.sermonSession.startFieldFocused = now != nil
            if old == .title, now != .title { keepTitle() }
            if old == .speaker, now != .speaker { keepSpeaker(taking: false) }
        }
        .onChange(of: model.sermonSession.startFieldsAway) { field = nil }
        // Ended or put away with words typed: they're kept on this sermon, or, refused because the sermon's value
        // changed elsewhere meanwhile, said in the window with his words (never dropped without a word).
        .onDisappear {
            keepTitle()
            keepSpeaker(taking: false)
            sayRefused()
            model.sermonSession.startFieldFocused = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Speaker, title and passage, all optional")
        .accessibilityIdentifier("sermonStart")
    }

    private var speakerField: some View {
        HStack(spacing: 2) {
            TextField("Speaker", text: $speaker, prompt: Text(remembered ?? "Speaker"))
                .textFieldStyle(.roundedBorder)
                .frame(width: narrow ? 100 : 130)
                .focused($field, equals: .speaker)
                .onSubmit { keepSpeaker(taking: true); field = .title }
                .accessibilityIdentifier("sermonStart.speaker")
            if let remembered, speaker.isEmpty {
                Button { speaker = remembered; keepSpeaker(taking: false) } label: { Image(systemName: "return") }
                    .buttonStyle(.borderless)
                    .help("Use \(remembered), the speaker last time")
                    .accessibilityLabel("Use \(remembered)")
                    .accessibilityIdentifier("sermonStart.takeSpeaker")
            }
        }
    }

    private var passageField: some View {
        HStack(spacing: 4) {
            TextField("Passage", text: $passage, prompt: Text(narrow ? "Passage" : "Passage: John 3:16"))
                .textFieldStyle(.roundedBorder)
                .frame(width: narrow ? 110 : 150)
                .focused($field, equals: .passage)
                .onSubmit(keepPassage)
                .submitLabel(.go)
                #if os(iOS)
                .textInputAutocapitalization(.words)
                #endif
                .help("The main passage (others after ;): the Bible goes there and it's kept as this sermon's")
                .accessibilityLabel("Main passage, go to and cite")
                // The row's one passage field, so it keeps the Go to & cite field's identifier.
                .accessibilityIdentifier("sermonGoTo")
            // One inline completion, never a popover the first Pencil touch would close.
            if let book = model.passageCompletion(passage) {
                Button(book) { passage = SermonStart.completing(passage, with: book) }
                    .buttonStyle(.pill(.sermon, compact: true))
                    .fixedSize()
                    .accessibilityLabel("Complete to \(book)")
                    .accessibilityIdentifier("sermonStart.completion")
            }
        }
    }

    /// Skip keeps what's typed first; while a field is refused (changed elsewhere), the line stays so his Return can
    /// still keep his words.
    private func skip() {
        keepTitle()
        keepSpeaker(taking: false)
        guard !titleChangedElsewhere, !speakerChangedElsewhere else { return }
        model.skipStartLine(sermonUID)
    }

    private func sayRefused() {
        guard let sermon = model.actions.sermon(sermonUID) else { return }
        model.startFieldsNotKept(title: titleChangedElsewhere ? (title, sermon.title) : nil,
                                 speaker: speakerChangedElsewhere ? (speaker, sermon.speaker) : nil)
    }

    /// The sermon's own title and speaker into fields that are idle and hold nothing new.
    private func follow() {
        guard let sermon = model.actions.sermon(sermonUID) else { return }
        if field != .title, title == keptTitle, sermon.title != keptTitle {
            title = sermon.title
            keptTitle = sermon.title
        }
        if field != .speaker, speaker == keptSpeaker, sermon.speaker != keptSpeaker {
            speaker = sermon.speaker
            keptSpeaker = sermon.speaker
        }
    }

    /// `explicit`: his Return. Only that writes over a title changed elsewhere, and only after he was told.
    private func keepTitle(explicit: Bool = false) {
        switch model.keepStartField(sermonUID, .title, title, base: keptTitle, overriding: explicit && titleChangedElsewhere) {
        case .kept:
            keptTitle = model.actions.sermon(sermonUID)?.title ?? keptTitle
            titleChangedElsewhere = false
        case .unchanged: break
        case .changedElsewhere(let now):
            titleChangedElsewhere = true
            said("The title is now “\(now)”, changed elsewhere. Return keeps yours.")
        }
    }

    /// Return in the empty field takes the suggestion; otherwise what's typed, if anything.
    private func keepSpeaker(taking: Bool) {
        if speaker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, taking, let remembered { speaker = remembered }
        switch model.keepStartField(sermonUID, .speaker, speaker, base: keptSpeaker, overriding: taking && speakerChangedElsewhere) {
        case .kept:
            keptSpeaker = model.actions.sermon(sermonUID)?.speaker ?? keptSpeaker
            speakerChangedElsewhere = false
        case .unchanged: break
        case .changedElsewhere(let now):
            speakerChangedElsewhere = true
            said("The speaker is now “\(now)”, changed elsewhere. Return keeps yours.")
        }
    }

    private func keepPassage() {
        if let problem = model.keepStartPassage(sermonUID, typed: passage) {
            said(problem)
        } else {
            passage = ""
            field = nil
        }
    }
}

/// A passage's chip in a sermon's strip, in the sermons' brown (ContentKind.sermon): the main
/// passage marked as home, the one the reader is on filled, the one just cited or gone to outlined.
struct SermonChipFace: View {
    let chip: SermonStripChip
    var fresh = false
    var short = false
    /// Its tap edits the sermon's passages (the box row's main chip): a small pencil says so.
    var edits = false

    var body: some View {
        let sermon = ContentKind.sermon
        HStack(spacing: 4) {
            if chip.isMain { Image(systemName: chip.reading ? "house.fill" : "house") }
            if chip.isMain, !short { Text("Main passage").foregroundStyle(sermon.color.opacity(0.8)) }
            Text(chip.label)
            if edits { Image(systemName: "pencil").font(.system(size: 10, weight: .semibold)).opacity(0.7) }
        }
        .font(Theme.small.weight(.semibold))
        .foregroundStyle(chip.isMain || chip.reading ? sermon.color : Theme.ink)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(chip.reading ? sermon.wash : Theme.card))
        .overlay(Capsule().strokeBorder(fresh ? sermon.color : chip.reading ? sermon.color.opacity(0.35) : Theme.rule,
                                        lineWidth: fresh ? 1.5 : 0.75))
        .contentShape(Capsule())
    }
}

// MARK: The reader's strip (ideas 20, 63, 64)

/// Above the chapter while a sermon is open and the drawing box isn't: the sermon's name, the
/// main passage's chip and the passages cited (each one tap; the reader's title already says what's
/// being read), and Back to writing, to the capture's handwriting. In the sermons' brown, on its soft
/// wash, so it reads as the sermon's and not the chapter's (the redesign's content grammar).
struct SermonReaderBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Never for a journal day (lane journal): a day is never the sermon you're in, and this says so again.
        if model.drawing == nil, let sermon = model.currentSermon, JournalBox(sermonUID: sermon.uid) == nil {
            let chips = model.sermonStrip(sermon)
            let back = model.canContinueWriting(sermon)
            HStack(spacing: 8) {
                // The title gives way to the chips (it truncates), which are what's tapped here.
                Button { model.openSermon(sermon.uid) } label: {
                    HStack(spacing: 6) {
                        KindIcon(kind: .sermon, size: 12)
                        // An untitled sermon's name starts with "Sermon" already.
                        // Always "Sermon" (lane tidy-strips: the note strip under it says "Writing into").
                        if !sermon.title.isEmpty {
                            Text("Sermon").foregroundStyle(Theme.muted).fixedSize()
                        }
                        Text(sermon.displayTitle).font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.sermon.color)
                    }
                    .font(Theme.small)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 280, alignment: .leading)
                .help("This sermon's page, in the notes")
                .accessibilityLabel("Sermon: " + sermon.displayTitle)
                .accessibilityIdentifier("sermonReaderBarTitle")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chips) { c in
                            Button { model.show(c.passage) } label: { SermonChipFace(chip: c, short: true) }
                                .buttonStyle(.plain)
                                .help(c.isMain ? "Back to the main passage, \(c.label)" : "Go to \(c.label)")
                                .accessibilityLabel(c.isMain ? "Main passage, \(c.label)" : c.label)
                                .accessibilityValue(c.reading ? "Reading now" : "")
                        }
                    }
                }
                .frame(minWidth: 120)
                // Back to writing (lane sermon-passages, issue 7): the page last written in, whatever
                // the sermon's day; Write by hand starts its first page. "Write" where there's no room.
                Button { model.resumeSermonCapture(sermon) } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(back ? "Back to writing" : "Write by hand", systemImage: "pencil.tip")
                        Label("Write", systemImage: "pencil.tip")
                    }
                }
                .buttonStyle(.pill(.sermon, compact: true))
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .help(back ? "Back to writing by hand in this sermon, on the page where you left off" : "Write by hand in this sermon")
                .accessibilityLabel(back ? "Back to writing" : "Write by hand")
                .accessibilityIdentifier("sermonReaderBarWrite")
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(ContentKind.sermon.wash.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .strokeBorder(ContentKind.sermon.color.opacity(0.18), lineWidth: 0.75))
            .padding(.horizontal, 18)
            .padding(.top, 6)
        }
    }
}

// MARK: The Sermon button (idea 9)

/// The reader toolbar's Sermon button, named on every device: one tap starts a sermon dated today
/// with a handwritten page open, before any verse is chosen, or goes back to writing in today's
/// sermon if it's the one you're in (`todaysSermon`, its four hours). Held (or its arrow), Back to
/// Writing in the sermon you're in whatever its day, and the other choices.
struct SermonButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileSlim) private var tileSlim
    /// A condensed slim head's face for Back to writing, a word.
    var short = false

    var body: some View {
        let today = model.todaysSermon
        // A slim tile has no bar over the chapter: while it would show, this is its Back to writing, any day's,
        // with its page and passages in the menu (SermonReaderBar; lane tiles-slim).
        let going = tileSlim && model.drawing == nil && model.historyIsNow ? model.currentSermon : nil
        let writes = going.map { model.canContinueWriting($0) } ?? false
        Menu {
            if let going {
                Button { model.openSermon(going.uid) } label: { Label("Sermon’s Page: \(going.displayTitle)", systemImage: ContentKind.sermon.symbol) }
                    .accessibilityIdentifier("sermonReaderBarTitle")
                // Without what's being read: a verse tap doesn't draw this button again.
                ForEach(model.sermonStrip(going, reading: false)) { c in
                    Button { model.show(c.passage) } label: { Text(c.isMain ? "Main passage: \(c.label)" : c.label) }
                        .accessibilityLabel(c.isMain ? "Main passage, \(c.label)" : c.label)
                }
                Divider()
            }
            // Back to writing in the sermon you're in, whatever its day (the plain tap goes back to
            // today's only, else starts today's). In a slim tile the button itself says it.
            if going == nil, let back = model.sermonToWriteIn {
                Button { model.resumeSermonCapture(back) } label: { Label("Back to Writing in “\(back.displayTitle)”", systemImage: "pencil.tip") }
            }
            Button { model.startSermonCapture() } label: {
                Label(today == nil ? "Start Sermon Notes" : "Start Another Sermon", systemImage: "plus")
            }
            // Lane H's templates (idea 31): start on one, which becomes this device's choice for the
            // button (its ticked one is what a plain tap starts on).
            Section("Start a sermon on") {
                let chosen = model.defaultSermonTemplateID
                ForEach(model.pageTemplates()) { t in
                    Button {
                        model.defaultSermonTemplateID = t.id
                        model.startSermonCapture(template: t.id)
                    } label: {
                        if t.id == chosen { Label(t.name, systemImage: "checkmark") } else { Text(t.name) }
                    }
                }
            }
            Divider()
            Button { model.browsingSermons = true } label: { Label("Sermons I Heard…", systemImage: "list.bullet") }
        } label: {
            // Named everywhere (not only with Button names on): the way in on a Sunday. In the
            // sermons' brown, as the board's toolbar has it.
            HStack(spacing: 4) {
                Image(systemName: going == nil ? ContentKind.sermon.symbol : "pencil.tip")
                Text(going == nil ? "Sermon" : short ? "Write" : writes ? "Back to writing" : "Write by hand").font(.callout.weight(.semibold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(ContentKind.sermon.color)
        } primaryAction: {
            if let going { model.resumeSermonCapture(going) } else { model.sermonButton() }
        }
        .tint(ContentKind.sermon.color)
        .help(going.map { (writes ? "Back to writing by hand in “\($0.displayTitle)”" : "Write by hand in “\($0.displayTitle)”") + "; hold for its page and passages" }
              ?? today.map { "Back to writing in “\($0.displayTitle)” (⌥⌘S)" } ?? "Sermon notes: a page dated today to write on at once, before any verse is chosen (⌥⌘S)")
        .accessibilityLabel(going != nil ? (writes ? "Back to writing" : "Write by hand")
                            : today.map { "Sermon: back to writing in \($0.displayTitle)" } ?? "Sermon: start sermon notes dated today")
        .accessibilityIdentifier(going != nil ? "sermonReaderBarWrite" : "sermonButton")
    }
}

// MARK: The passage editor (lane sermon-passages, issue 2)

/// A sermon's passages, edited: a field to type the main passage and any others after ";" (each
/// checked against the Bible; the first is the main one, the rest are cited, and the main passage
/// it replaces stays cited), then the passages, the main one first: a tap goes there, the house
/// makes one the main passage, × takes one off (the main one stays cited; a cited one is restorable
/// under Removed). The host chooses its presentation: a chip popover in the drawing box
/// or on the Mac, a sheet owned by the iOS sermon scroll. It opens only on his tap.
struct SermonPassagesEditor: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    let go: (SermonStripChip) -> Void

    /// A journal day's (lane journal, `JournalBox`): the same field and list, with no main passage to make
    /// (every passage typed is cited, as Go to & cite cites one).
    private var journal: Bool { JournalBox(sermonUID: sermon.uid) != nil }

    var body: some View {
        let chips = model.sermonStrip(sermon)
        VStack(alignment: .leading, spacing: 10) {
            Text(journal ? JournalBox.passagesLabel : "This sermon's passages").font(.headline)
            SermonPassagesField(sermon: sermon, prefilled: false, autofocus: true)
            if !chips.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(chips) { row($0) }
                    }
                }
                .frame(maxHeight: 240)
                .fixedSize(horizontal: false, vertical: true)
            }
            Text(journal ? JournalBox.passagesHint : "The first passage typed is the main one, the rest are cited. A main passage replaced stays cited.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(idealWidth: 340, maxWidth: 340, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sermonPassagesEditor")
    }

    private func row(_ c: SermonStripChip) -> some View {
        HStack(spacing: 10) {
            Button { go(c) } label: { SermonChipFace(chip: c) }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Go to \(c.label)")
                .accessibilityLabel((c.isMain ? "Main passage, " : "") + c.label)
                .accessibilityHint("Goes there")
                .accessibilityIdentifier("sermonPassage \(c.label)")
            Spacer(minLength: 0)
            if !c.isMain, !journal {
                Button { model.makeMainPassage(c.passage, of: sermon) } label: { Image(systemName: "house") }
                    .buttonStyle(.borderless)
                    .help("Make \(c.label) the main passage (the main one now stays cited)")
                    .accessibilityLabel("Make \(c.label) the main passage")
                    .accessibilityIdentifier("sermonPassageMain \(c.label)")
            }
            Button { remove(c) } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .help(c.isMain ? "Not the main passage any more: it stays cited"
                      : journal ? "Remove \(c.label) from the list (citing it again brings it back)" : "Remove \(c.label) from the list (Restore brings it back)")
                .accessibilityLabel(c.isMain ? "Not the main passage any more" : "Remove \(c.label)")
                .accessibilityIdentifier("sermonPassageRemove \(c.label)")
        }
        .foregroundStyle(ContentKind.sermon.color)
    }

    private func remove(_ c: SermonStripChip) {
        if c.isMain { model.clearMainPassage(sermon) } else { model.takeOffStrip(c, of: sermon) }
    }
}

/// The main passage typed, and any others after ";": the passage editor's field (empty, the main
/// passage its prompt, focused as it opens) and the sermon page's Passage row (the main passage in
/// it, set on Return or leaving it; emptied, the main passage goes to the cited ones). Return sets
/// them (AppModel.setSermonPassages); what can't be read is said under the field, never an alert.
struct SermonPassagesField: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    var prefilled = true
    var autofocus = false
    @State private var text = ""
    @State private var problem: String?
    @FocusState private var focused: Bool
    @State private var presented = false
    private var journal: Bool { JournalBox(sermonUID: sermon.uid) != nil }

    var body: some View {
        let main = sermon.mainPassage?.formatted ?? ""
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                // A journal day has no main passage (lane journal, `JournalBox`): each passage typed is cited.
                TextField(journal ? "Passages" : "Main passage", text: $text, prompt: Text(prompt(main)))
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { commit(keepingFocus: true) }
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.words)
                    #endif
                    .accessibilityLabel(journal ? JournalBox.passagesFieldLabel : "The sermon's main passage, then any others after a semicolon")
                    .accessibilityIdentifier("sermonMainField")
                if !prefilled {
                    Button("Set") { commit() }
                        .buttonStyle(.bordered)
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("sermonPassagesSet")
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sermonPassagesProblem")
            }
        }
        .onAppear {
            presented = true
            if prefilled { text = main }
            if autofocus { focused = true }
        }
        .onChange(of: main) { _, now in if prefilled, !focused { text = now } }
        .onChange(of: text) { if problem != nil { problem = nil } }
        .onChange(of: focused) { _, now in if prefilled, !now, text != main { commit() } }
        // Typed, then straight to Back to writing or a new page (the drawing box takes the page's
        // place before the focus moves): kept, as SermonField keeps its words.
        .onDisappear { presented = false; if prefilled, text != main { commit() } }
    }

    private func prompt(_ main: String) -> String {
        if prefilled || main.isEmpty { return "1 Peter 1:17-22; Exodus 12:3-8" }
        return "\(main) · type to change"
    }

    private func commit(keepingFocus: Bool = false) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            if prefilled { model.clearMainPassage(sermon) }
            return
        }
        guard !prefilled || typed != sermon.mainPassage?.formatted else { return }
        switch model.setSermonPassages(sermon, typed: typed) {
        case .set(let main, _):
            problem = nil
            text = prefilled ? main.formatted : ""
        case .problem(let words):
            problem = words
            if keepingFocus {
                // Return's Done action ends UIKit editing after this callback. An invalid
                // passage stays editable; blur/disappearance must never reclaim focus.
                focused = false
                DispatchQueue.main.async { if presented { focused = true } }
            }
        }
    }
}
