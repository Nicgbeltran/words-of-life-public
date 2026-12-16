import SwiftUI

// The lists of questions, prayers and actions (Model/Questions.swift; the newcomer walkthrough's
// ideas 34 and 60; docs/redesign.md "Questions and prayers, on any note"; decision 81): under every
// note opened (`NoteQuestionsAndPrayers`), on a sermon's page (`SermonQuestions`, `SermonPrayers`,
// `SermonActions`, for the sermon screens to place) and on Today (`TodayQuestions`,
// `TodayPrayers`, `TodayActions`). Each shows its words, or for one marked on handwriting the piece
// of the page it marks, with Open (where it was written), Answer… and Mark Answered (a prayer's:
// Answered; an action's: Mark Done); answered ones keep the question or prayer with its answer
// (an action, what was done), folded away under the open ones, and can be opened again.

/// A list of questions or prayers, each a card with its actions; Answer… opens its sheet.
struct QuestionList: View {
    @Environment(AppModel.self) private var model
    let items: [QuestionItem]
    /// Each one's note and place under it (not in the note's own list).
    var showsNote = true
    @State private var answering: QuestionItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items) { item in
                QuestionRow(item: item, showsNote: showsNote) { answering = $0 }
            }
        }
        .sheet(item: $answering) { QuestionSheet(item: $0) }
    }
}

/// The open ones, then the answered ones folded away ("Answered (3)"; actions: "Done (3)").
/// `limit`: only the first few open ones, with Show all (Today's).
struct OpenAndAnswered: View {
    let items: [QuestionItem]
    var showsNote = true
    var limit: Int?
    /// What the answered ones are called: "Answered", or for actions "Done".
    var answeredWord = "Answered"
    var showsCounts = true
    @State private var showAll = false
    @State private var showAnswered = false

    var body: some View {
        let open = items.filter { !$0.isAnswered }, answered = items.filter(\.isAnswered)
        VStack(alignment: .leading, spacing: 8) {
            if !open.isEmpty {
                QuestionList(items: showAll || limit == nil ? open : Array(open.prefix(limit ?? open.count)), showsNote: showsNote)
                if let limit, open.count > limit {
                    Button(showAll ? "Show fewer" : showsCounts ? "Show all \(open.count)" : "Show all") { showAll.toggle() }
                        .font(.caption).buttonStyle(.borderless)
                }
            }
            if !answered.isEmpty {
                DisclosureGroup(showsCounts ? "\(answeredWord) (\(answered.count))" : answeredWord, isExpanded: $showAnswered) {
                    QuestionList(items: answered, showsNote: showsNote).padding(.top, 6)
                }
                .font(.callout)
            }
        }
    }
}

/// One question or prayer: what it says (or the piece of the handwriting it marks), where, its
/// answer, and what can be done with it.
struct QuestionRow: View {
    @Environment(AppModel.self) private var model
    let item: QuestionItem
    var showsNote = true
    let answer: (QuestionItem) -> Void
    @State private var placeText = ""
    @State private var answerNote: Note?
    @State private var answerHeading = ""

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            mark
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.callout.weight(item.text.isEmpty ? .regular : .semibold))
                    .italic(item.text.isEmpty)
                    .foregroundStyle(item.text.isEmpty ? Theme.muted : Theme.ink)
                    .lineLimit(3)
                if item.kind == .ink, let flag = item.flag { MarkWordsControl(flag: flag) }
                if showsNote {
                    Text(placeText).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                }
                answerLines
                actions
                if item.purpose == .prayer { PrayerJoinControls(item: PrayerItem(item), showsSourceThumbnail: false) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .studyCard(item.purpose.kind, padding: 10)
        .contextMenu { markItems }
        .accessibilityElement(children: .contain)
        .frontTask(id: "\(item.id)/\(showsNote)/\(model.revision)") {
            placeText = showsNote ? Self.place(item, model: model) : ""
            answerNote = item.answerNoteUID.flatMap { model.actions.note($0) }
            answerHeading = answerNote.map { model.heading($0.anchor) } ?? ""
        }
    }

    /// What the row's mark can do besides its pills: one marked on handwriting can become another
    /// kind (Change to Prayer: the same mark, its words and answer kept, in that kind's list) or
    /// come off the page; a typed one says its line is what changes.
    @ViewBuilder private var markItems: some View {
        if item.kind == .ink, let flag = item.flag {
            if MarkLabel.canRead(label: flag.wordLabel, origin: flag.wordOrigin) {
                Button("Read again") { model.rereadMarks([flag.uid]) }
            }
            Button("Read all machine labels again") { model.rereadAllMarks() }
            MarkKindItems(purpose: item.purpose) { model.changeQuestionKind(item, to: $0) }
            Divider()
            Button("Take the \(item.purpose.name) Off the Page") { _ = model.save { try model.actions.unflag(flag) } }
        } else {
            Text("A typed \(item.purpose.noun): change its line in the note to change what it is")
        }
    }

    /// The piece of the handwriting it marks, or its kind's mark (a tick once answered).
    @ViewBuilder private var mark: some View {
        if item.kind == .ink, let uid = item.drawingUID, let region = item.region {
            QuestionThumbnail(drawingUID: uid, region: region, outline: item.outline, purpose: item.purpose)
        } else {
            Image(systemName: item.isAnswered ? "checkmark.circle.fill" : item.purpose.kind.symbol)
                .font(.title3).foregroundStyle(item.purpose.kind.color)
                .frame(width: 28)
        }
    }

    @ViewBuilder private var answerLines: some View {
        if item.isAnswered {
            Label(item.answer.isEmpty ? Self.answered(item) : item.answer, systemImage: "checkmark")
                .font(.caption).foregroundStyle(Theme.accent).lineLimit(4)
        } else if !item.answer.isEmpty {
            Text("Earlier answer: " + item.answer).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
        }
        if let note = answerNote {
            Button { model.reveal(note) } label: { Label("Answered in the note on \(answerHeading)", systemImage: "note.text") }
                .font(.caption).buttonStyle(.borderless)
        }
    }

    /// Open, Answer… and Mark Answered (a prayer's: Answered; an action's: Mark Done), or Open
    /// Again once answered. An "Answered:" line is answered by its words, so only changing the line
    /// opens it again.
    private var actions: some View {
        // One row where it fits, else stacked: a narrow card wrapped "Mark Answered" mid-word (W1-48).
        ViewThatFits(in: .horizontal) {
            AnyView(HStack(spacing: 6) { actionButtons }.lineLimit(1))
            AnyView(VStack(alignment: .leading, spacing: 6) { actionButtons }.lineLimit(1))
        }
        .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
        .padding(.top, 2)
    }

    @ViewBuilder private var actionButtons: some View {
            Button("Open") { model.openQuestion(item) }
                .help(item.kind == .ink ? "Open the handwriting where you marked it" : "Open the note it's in")
                .accessibilityLabel(item.purpose == .question ? "Open where it was asked" : "Open where it was written")
            Button(item.purpose == .action ? (item.isAnswered ? "Edit What You Did…" : "What You Did…")
                   : item.isAnswered ? "Edit Answer…" : "Answer…") { answer(item) }
                .help(item.purpose == .action ? "Write what you did: the action stays, marked done"
                      : "Write the answer: the \(item.purpose.noun) stays, marked answered")
            if item.isAnswered {
                if !item.answeredLine, item.flag != nil {
                    Button("Open Again") { model.reopenQuestion(item) }
                        .help("Mark it open again (its answer stays)")
                }
            } else {
                Button(item.purpose.markAnswered) { model.answerQuestion(item) }
                    .buttonStyle(.pill(item.purpose.kind, compact: true))
                    .help("\(item.purpose.answeredWord): the \(item.purpose.noun) stays, with the day")
            }
            // Marked by hand: its kind, a tap from Change to … and Off the Page (picked the wrong kind
            // in church, put right later without losing it). Named by its kind since lane ni-ink (W1-48).
            if item.kind == .ink, item.flag != nil {
                Menu { markItems } label: {
                    HStack(spacing: 3) {
                        Text(item.purpose.noun.capitalized).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Change it to \(item.purpose.others.map(\.noun).joined(separator: " or ")), or take it off the page")
                .accessibilityLabel("Kind: \(item.purpose.noun). Change it, or take it off the page")
                .accessibilityIdentifier("questionMore")
            }
    }

    /// "Romans 8:28 · handwriting · 5 Oct", or for a sermon's page its sermon ("Called · …").
    static func place(_ item: QuestionItem, model: AppModel) -> String {
        var where_ = item.note.anchor.reference
        if let uid = SermonRecord.sermonUID(of: item.note.resource), let sermon = model.actions.sermon(uid) {
            where_ = sermon.displayTitle
        }
        let kind = item.kind == .ink ? "handwriting" : "typed"
        return "\(where_) · \(kind) · \(day(item.since))"
    }

    /// "Answered 5 Oct" (an action: "Done 5 Oct"), or for an "Answered:" line with no record, what
    /// its line says.
    static func answered(_ item: QuestionItem) -> String {
        if let at = item.answeredAt { return "\(item.purpose.answeredWord) \(day(at))" }
        if let on = item.flag?.prayerAnsweredOn { return "\(item.purpose.answeredWord) \(on)" }
        return item.answeredLine ? "Answered (its line in the note says so)" : item.purpose.answeredWord
    }

    static func day(_ date: Date?) -> String {
        date.map { $0.formatted(.dateTime.day().month(.abbreviated)) } ?? ""
    }
}

/// The piece of a handwritten page a question, prayer or action marks, with a little of what's
/// around it, and the loop (or box) drawn round it.
struct QuestionThumbnail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let drawingUID: String
    let region: CGRect
    /// The loop drawn round it, as x, y pairs (none: its box).
    var outline: [Double] = []
    var width: CGFloat = 96
    var purpose: QuestionPurpose = .question
    @State private var data: DrawingData?
    @State private var picture: CGImage?

    /// Drawings never change once saved, so each is read once per launch.
    @MainActor static var drawings: [String: DrawingData] = [:]

    var body: some View {
        let shown = Self.window(region, page: data.map { CGSize(width: $0.width, height: $0.height) })
        let scale = width / max(1, shown.width)
        let colour = purpose.kind.color
        let dark = scheme == .dark
        // The window of the page as a picture painted once on a worker and kept (PreviewPictures; a
        // Canvas here painted every stroke on the main thread at every draw of Today, lane
        // speed-audit-3), the loop or box drawn over it here.
        let key = PreviewPictures.Key(id: "question/" + drawingUID + "/" + Self.name(shown), version: 0, dark: dark, width: Int(width * 2))
        ZStack(alignment: .topLeading) {
            if let picture = picture ?? PreviewPictures.kept(key) {
                Image(decorative: picture, scale: 1).resizable()
            } else {
                Color.clear
            }
            let loop = Questions.points(outline)
            let r = CGRect(x: (region.minX - shown.minX) * scale, y: (region.minY - shown.minY) * scale,
                           width: region.width * scale, height: region.height * scale)
            let path = loop.isEmpty ? Path(roundedRect: r, cornerRadius: 4)
                : Path { $0.addLines(loop.map { CGPoint(x: ($0.x - shown.minX) * scale, y: ($0.y - shown.minY) * scale) }); $0.closeSubpath() }
            path.stroke(colour, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
        .frame(width: width, height: shown.height * scale)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.rule))
        .overlay {
            if data == nil {
                Text("Drawing not here yet").font(.caption2).multilineTextAlignment(.center)
                    .padding(4).background(Theme.sheet.opacity(0.9))
            }
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: purpose.badgeSymbol).symbolRenderingMode(.palette).foregroundStyle(Theme.onAccent, colour)
                .font(.system(size: 15)).padding(2)
        }
        .frontTask(id: "\(drawingUID)/\(model.revision)/\(dark)") {
            // Decoded on a worker the first time each launch (a whole page's strokes, 0.07 s of Today's
            // first open each, lane speed-audit-7); a leaf's page through the leaf cache, as before.
            var found = Self.drawings[drawingUID]
            if found == nil, let bytes = model.actions.storedDrawingBytes(drawingUID) {
                let uid = drawingUID
                found = await Task.detached(priority: .userInitiated) { DecodedDrawings.read(uid, bytes) }.value
                guard !Task.isCancelled else { return }
            }
            data = found ?? model.actions.drawing(drawingUID)
            guard let data else { return }
            Self.drawings[drawingUID] = data
            let window = Self.window(region, page: CGSize(width: data.width, height: data.height))
            let key = PreviewPictures.Key(id: "question/" + drawingUID + "/" + Self.name(window), version: 0, dark: dark, width: Int(width * 2))
            picture = await PreviewPictures.picture(key, of: DrawingPreview(data, window: window))
        }
        .accessibilityLabel("The handwriting the \(purpose.noun) marks")
    }

    /// A window's name for the picture's key.
    static func name(_ r: CGRect) -> String { "\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))" }

    /// What to show around a region: the region with room around it, at least a line or two of
    /// handwriting each way, wider than tall (a sermon's line runs across).
    static func window(_ region: CGRect, page: CGSize?) -> CGRect {
        let page = page ?? CGSize(width: max(region.maxX, 1), height: max(region.maxY, 1))
        var height = max(region.height + 60, 120)
        let width = max(region.width + 60, height * 1.5)
        height = max(height, width / 2.2)  // a wide region still shows a line or two around it
        var r = CGRect(x: region.midX - width / 2, y: region.midY - height / 2, width: width, height: height)
        r.origin.x = max(0, min(r.minX, page.width - r.width))
        r.origin.y = max(0, min(r.minY, page.height - r.height))
        return r
    }
}

/// A question's or prayer's own sheet: its words (one marked on handwriting can be given or
/// corrected here: they were read from the ink), and its answer. Saving with an answer marks it
/// answered; the question or prayer itself is never taken away.
struct QuestionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: QuestionItem
    @State private var label = ""
    @State private var answer = ""
    @State private var placeText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(item.isAnswered ? "\(item.purpose.answeredWord) \(item.purpose.noun)" : item.purpose.name, systemImage: item.purpose.kind.symbol)
                .font(.headline).foregroundStyle(Theme.ink)
            if item.kind == .ink, let uid = item.drawingUID, let region = item.region {
                HStack(alignment: .top, spacing: 12) {
                    QuestionThumbnail(drawingUID: uid, region: region, outline: item.outline, width: 200, purpose: item.purpose)
                    TextField("Its words (optional)", text: $label, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .accessibilityIdentifier("questionWords")
                }
            } else {
                Text(item.text).font(.reading(16))
            }
            Text(placeText).font(.caption).foregroundStyle(Theme.muted)
            Text(item.purpose.answerHeading).font(.subheadline.weight(.semibold))
            TextEditor(text: $answer)
                .font(.body)
                .frame(minHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.rule))
                .accessibilityIdentifier("questionAnswer")
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !item.isAnswered, answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, item.kind == .ink {
                    Button("Save Words") { if saveLabel() { dismiss() } }
                        .disabled(label == item.text)
                }
                Button(item.isAnswered ? "Save" : item.purpose.markAnswered) {
                    guard saveLabel() else { return }
                    if model.answerQuestion(item, text: answer) { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("markAnswered")
            }
        }
        .padding(20)
        .sheetSize(minWidth: 460)
        .onAppear {
            label = item.text
            answer = item.answer
            placeText = QuestionRow.place(item, model: model)
        }
    }

    /// An ink question's or prayer's words, when changed.
    private func saveLabel() -> Bool {
        guard item.kind == .ink, let flag = item.flag, label != flag.wordLabel else { return true }
        return model.save { try model.actions.label(flag, label) }
    }
}

/// Every opened note's questions, prayers and actions, under its words (only when it has some):
/// typed ("?", "Prayer:", "Answered:", "Action:" lines) and marked on its handwriting, each kind with its open ones
/// and its answered ones folded (docs/redesign.md "Questions and prayers, on any note").
struct NoteQuestionsAndPrayers: View {
    @Environment(AppModel.self) private var model
    let noteUID: String
    @State private var items: [QuestionItem] = []

    init(note: Note) { noteUID = note.uid }
    init(note uid: String) { noteUID = uid }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Something always there to start the task (an empty group never appears).
            Color.clear.frame(height: 0)
                // Worked out after each change to the study, not at each keystroke in the editor.
                .frontTask(id: "\(noteUID) \(model.revision)") {
                    items = model.actions.note(noteUID).map { model.actions.questionsAndPrayers(of: $0) } ?? []
                }
            ForEach(QuestionPurpose.allCases, id: \.self) { purpose in
                let mine = items.filter { $0.purpose == purpose }
                if !mine.isEmpty { section(purpose, mine) }
            }
        }
    }

    /// "Questions in this note (2 open)", then its list.
    private func section(_ purpose: QuestionPurpose, _ mine: [QuestionItem]) -> some View {
        let open = mine.filter { !$0.isAnswered }.count
        return VStack(alignment: .leading, spacing: 8) {
            ZoneHeading("\(purpose.plural) in this note" + (open > 0 ? " (\(open) open)" : ""), kind: purpose.kind)
            OpenAndAnswered(items: mine, showsNote: false, answeredWord: purpose.answeredWord)
        }
    }
}

/// The open note's questions: its questions and prayers since prayers came (kept for callers
/// that name it).
struct NoteQuestions: View {
    let noteUID: String

    var body: some View { NoteQuestionsAndPrayers(note: noteUID) }
}

/// A sermon's questions or prayers, in the sermon's order (idea 34).
private struct SermonPurposeList: View {
    @Environment(AppModel.self) private var model
    let sermonUID: String
    let purpose: QuestionPurpose
    /// w1-launch-sermon: in the drawing box's drawer, the one-line hint (SermonTab.drawerHint).
    var compact = false
    @State private var items: [QuestionItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let open = items.filter { !$0.isAnswered }.count
            ZoneHeading(purpose.plural, detail: open == 0 ? (purpose == .action ? "None to do" : "None open")
                        : purpose == .action ? "\(open) to do" : "\(open) open", kind: purpose.kind)
            if items.isEmpty {
                Text(compact ? Self.drawerTab(purpose).drawerHint : Self.empty(purpose)).font(.caption).foregroundStyle(Theme.muted)
                    .lineLimit(compact ? 1 : nil)
            }
            OpenAndAnswered(items: items, answeredWord: purpose.answeredWord)
        }
        .frontTask(id: "\(sermonUID) \(model.revision)") {
            items = model.actions.sermon(sermonUID).map { purpose == .prayer ? model.actions.prayers(of: $0).compactMap(\.questionItem) : model.actions.questions(of: $0, purpose: purpose) } ?? []
        }
    }

    static func drawerTab(_ purpose: QuestionPurpose) -> SermonTab {
        switch purpose {
        case .question: .questions
        case .prayer: .prayer
        case .action: .actions
        }
    }

    static func empty(_ purpose: QuestionPurpose) -> String {
        switch purpose {
        case .question: "Flag one while you write with Question in the drawing box (draw a loop round the writing, or use the lasso), or start a line with “?”."
        case .prayer: "Mark one while you write with Prayer in the drawing box (draw a loop round the writing, or use the lasso), or start a line with “Prayer:”."
        case .action: "Mark what you'll do while you write with Action in the drawing box (draw a loop round the writing, or use the lasso), or start a line with “Action:”."
        }
    }
}

/// A sermon's questions and follow-ups (idea 34), in the sermon's order, for the sermon's page:
/// put `SermonQuestions(sermonUID:)` where its parts are listed.
struct SermonQuestions: View {
    let sermonUID: String
    var compact = false  // w1-launch-sermon: the drawer's one-line hint

    var body: some View { SermonPurposeList(sermonUID: sermonUID, purpose: .question, compact: compact) }
}

/// A sermon's prayers, typed and marked by hand, in the sermon's order, beside its questions:
/// `SermonPrayers(sermonUID:)`.
struct SermonPrayers: View {
    let sermonUID: String
    var compact = false  // w1-launch-sermon: the drawer's one-line hint

    var body: some View { SermonPurposeList(sermonUID: sermonUID, purpose: .prayer, compact: compact) }
}

/// A sermon's actions (what he'll do about it), typed and marked by hand, in the sermon's order:
/// `SermonActions(sermonUID:)`.
struct SermonActions: View {
    let sermonUID: String
    var compact = false  // w1-launch-sermon: the drawer's one-line hint

    var body: some View { SermonPurposeList(sermonUID: sermonUID, purpose: .action, compact: compact) }
}

/// Today's questions (idea 60): every open one, newest first, typed and flagged on handwriting
/// alike, then the answered ones folded away.
struct TodayQuestions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileFront) private var tileFront
    @State private var showing = PageShowing()
    @State private var items: [QuestionItem] = []
    /// The first list has come: until then no count and no "flag a question" hint, which would tell him
    /// he has none while the leaves are prepared (lane speed-audit-9's review).
    @State private var loaded = false
    @State private var showAll = false
    @State private var showAnswered = false
    static let shown = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let open = items.filter { !$0.isAnswered }, answered = items.filter(\.isAnswered)
            HStack {
                Text("Open questions").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                if loaded { CountBadge(count: open.count) }
                Spacer()
            }
            if open.isEmpty, loaded {
                // w1-frontdoor: why, and the Bible to write in.
                EmptyPageHint(.openQuestions) { model.frontDoorShowBible() }
            } else {
                QuestionList(items: showAll ? open : Array(open.prefix(Self.shown)))
                if open.count > Self.shown {
                    Button(showAll ? "Show fewer" : "Show all \(open.count)") { showAll.toggle() }
                        .font(.caption).buttonStyle(.borderless)
                }
            }
            if !answered.isEmpty {
                DisclosureGroup("Answered (\(answered.count))", isExpanded: $showAnswered) { QuestionList(items: answered) }
                    .font(.caption)
            }
        }
        .onChange(of: tileFront, initial: true) { _, front in showing.now = front }
        .frontTask(id: "\(model.revision)|\(model.keptReadsEpoch)") { if let list = await model.questionsKeptPaced(showing: { showing.now }) { items = list; loaded = true } }  // kept until the study changes (lane speed-audit-3), read again at the quiet moment (lane 4)
    }
}

/// Today's prayers: the "Prayer:" lines of every note and the prayers marked by hand in the
/// drawing box, open ones newest first, then the answered ones ("Answered:" lines too) folded away.
struct TodayPrayers: View {
    @Environment(AppModel.self) private var model
    static let shown = 8

    var body: some View {
        let items = model.todayNotePrayerItems
        VStack(alignment: .leading, spacing: 8) {
            let open = items.filter { !$0.isAnswered }
            HStack {
                Text("Prayers from your notes").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                Spacer()
            }
            if open.isEmpty, model.pulse.prayerPresentation.snapshot != nil {
                Text("A note line starting “Prayer:” is listed here, and so is handwriting marked with Prayer in the drawing box. Answered keeps it, marked answered; so does changing the line to “Answered:”.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            OpenAndAnswered(items: items, limit: Self.shown, showsCounts: false)
        }
        .modifier(PrayerPresentationLoader(afterLaunch: true))
    }
}

/// Today's actions: the "Action:" lines of every note and what was marked with Action in the
/// drawing box, the ones to do newest first, then the done ones folded away.
struct TodayActions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileFront) private var tileFront
    @State private var showing = PageShowing()
    @State private var items: [QuestionItem] = []
    @State private var loaded = false  // as TodayQuestions'
    static let shown = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let open = items.filter { !$0.isAnswered }
            HStack {
                Text("Actions").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                if loaded { CountBadge(count: open.count) }
                Spacer()
            }
            if open.isEmpty, loaded {
                Text("A note line starting “Action:” is listed here, and so is handwriting marked with Action in the drawing box. Mark Done keeps it, marked done, with what you did.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            OpenAndAnswered(items: items, limit: Self.shown, answeredWord: QuestionPurpose.action.answeredWord)
        }
        .onChange(of: tileFront, initial: true) { _, front in showing.now = front }
        .frontTask(id: "\(model.revision)|\(model.keptReadsEpoch)") { if let list = await model.questionsKeptPaced(purpose: .action, showing: { showing.now }) { items = list; loaded = true } }
    }
}
