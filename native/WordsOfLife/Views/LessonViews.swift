import SwiftUI

// Group lessons (lane w1-lesson; Model/Lessons.swift). The Group lessons page lists his lessons and
// makes new ones; a group lesson's page holds its passage, main point and questions in three kinds,
// each tied to a verse, with Let them find / Tell them and a leader's note. A tab on the Mac and the
// iPad, a sheet on the iPhone (LessonPhoneSheets). Its words are saved on a pause, on leaving a
// field, and when the page goes (LessonPendingSaves): nothing is fetched per keystroke.

// MARK: Group lessons

struct LessonsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    @State private var showingRemoved = false
    @State private var pickingSermon = false
    /// The sermon picked, seeded once the picker has gone (review: swapping the iPhone's sheet while
    /// the picker is still going away can be refused, and the new lesson wouldn't open).
    @State private var chosenSermon: SermonSession?

    var body: some View {
        let lessons = model.actions.lessons(includeRemoved: true)
        let live = lessons.filter { $0.deletedAt == nil }, removed = lessons.filter { $0.deletedAt != nil }
        let here = model.lessonPassageHereLabel
        NavigationStack {
            List {
                Section {
                    FlowLayout(spacing: 8) {
                        Button(here.map { "New lesson on \($0)" } ?? "New lesson") { model.makeLessonHere() }
                            .buttonStyle(.prominentPill)
                            .disabled(here == nil)
                            .accessibilityIdentifier("lessons.new")
                        Button("Start from a sermon I heard…") { pickingSermon = true }
                            .buttonStyle(.pill)
                            .accessibilityIdentifier("lessons.fromSermon")
                    }
                    if here == nil {
                        Text("Open a chapter of the Bible, and select verses if you like, to make a lesson on them.")
                            .font(Theme.small).foregroundStyle(Theme.muted)
                    }
                } footer: {
                    Text("A group lesson: one main point, then observation, interpretation and application questions, each tied to a verse. Its handout leaves your leader’s notes out.")
                }
                Section("Your group lessons") {
                    if live.isEmpty {
                        Text("No group lessons yet.").font(Theme.small).foregroundStyle(Theme.muted)
                            .accessibilityIdentifier("lessons.empty")
                    }
                    ForEach(live, id: \.uid) { lesson in
                        LessonListRow(lesson: lesson, open: { model.openLesson(lesson.uid) })
                            .contextMenu {
                                Button("Move to Trash") { model.save { try model.actions.trashLesson(lesson) } }
                            }
                    }
                }
                if !removed.isEmpty {
                    Section {
                        DisclosureGroup("Removed (\(removed.count))", isExpanded: $showingRemoved) {
                            ForEach(removed, id: \.uid) { lesson in
                                HStack {
                                    Text(LessonListRow.title(lesson, model.actions)).font(Theme.label)
                                    Spacer()
                                    Button("Restore") { model.save { try model.actions.trashLesson(lesson, restore: true) } }
                                        .buttonStyle(.pill(.note, compact: true))
                                        .accessibilityIdentifier("lessons.restore." + lesson.uid)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Group lessons")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { if !inTab { ToolbarItem(placement: .confirmationAction) { SheetDone { dismiss() } } } }
        }
        .sheet(isPresented: $pickingSermon, onDismiss: {
            guard let sermon = chosenSermon else { return }
            chosenSermon = nil
            model.seedLessonFromSermon(sermon)
        }) {
            LessonSermonPicker { sermon in
                chosenSermon = sermon
                pickingSermon = false
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lessons.page")
    }
}

private struct LessonListRow: View {
    @Environment(AppModel.self) private var model
    let lesson: Lesson
    let open: () -> Void

    static func title(_ lesson: Lesson, _ actions: StudyActions) -> String {
        let title = actions.lessonText(lesson.uid, .title)
        return title.isEmpty ? lesson.passage.label : title + " · " + lesson.passage.label
    }

    var body: some View {
        let point = model.actions.lessonText(lesson.uid, .point)
        let balance = model.actions.lessonBalance(lesson.uid)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.title(lesson, model.actions)).font(Theme.label).foregroundStyle(Theme.ink)
                if !point.isEmpty { Text(point).font(Theme.small).foregroundStyle(Theme.ink).lineLimit(2) }
                Text(balance.line + " · " + Day.describe(Day.string(lesson.updatedAt), from: model.today))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lessons.lesson." + lesson.uid)
    }
}

/// Start from a sermon I heard: his last eight sermons, those held on or before today first.
struct LessonSermonPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let chosen: (SermonSession) -> Void

    var body: some View {
        let sermons = model.actions.lessonSermons(today: model.today)
        NavigationStack {
            List {
                if sermons.isEmpty {
                    Text("No sermons yet. A sermon you take notes on in Sermons I heard can start a lesson.")
                        .font(Theme.small).foregroundStyle(Theme.muted)
                }
                ForEach(sermons, id: \.uid) { sermon in
                    let passage = sermon.mainPassage?.formatted ?? model.actions.passages(of: sermon).first?.label
                    Button { chosen(sermon) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sermon.displayTitle).font(Theme.label).foregroundStyle(Theme.ink)
                            Text([sermon.heldOn.map { Day.describe($0, from: model.today) }, passage ?? "No passage yet"]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lessons.sermon." + sermon.uid)
                }
            }
            .navigationTitle("Start from a sermon I heard")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .sheetSize(minWidth: 420, minHeight: 420)
    }
}

// MARK: A group lesson

/// Which field has the keyboard: the lesson's title or main point, or a question's words or note.
enum LessonFocus: Hashable {
    case title, point, question(String), leader(String)
    func owner(_ lessonUID: String) -> (String, LessonField) {
        switch self {
        case .title: (lessonUID, .title)
        case .point: (lessonUID, .point)
        case .question(let uid): (uid, .question)
        case .leader(let uid): (uid, .leader)
        }
    }
    var questionUID: String? {
        switch self {
        case .question(let uid), .leader(let uid): uid
        default: nil
        }
    }
}

struct LessonPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    let lessonUID: String
    @State private var saves = LessonPendingSaves()
    @FocusState private var focus: LessonFocus?
    /// The question a tapped verse goes to (nil: a tap starts an observation question).
    @State private var target: String?
    @State private var changingPassage = false
    @State private var routes = LessonRoutes.shared

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Group lesson")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { if !inTab { ToolbarItem(placement: .confirmationAction) { SheetDone { saves.flushAll(); dismiss() } } } }
        }
        .onAppear { connectSaves() }
        .onDisappear { saves.flushAll() }
        // Going to the background or inactive saves what's typed (review P1); quitting does too,
        // through AppModel.flushAllUnsaved.
        .modifier(PrayerDraftLifecycle(flush: { saves.flushAll() }))
        .onChange(of: lessonUID) { saves.flushAll(); target = nil }
        .onChange(of: focus) { old, new in
            if let old, old != new { let (owner, field) = old.owner(lessonUID); saves.flush(owner, field) }
            if let uid = new?.questionUID { target = uid }
        }
        .sheet(isPresented: $changingPassage) {
            if let lesson = model.actions.lesson(lessonUID) { LessonPassageSheet(lesson: lesson) }
        }
        .sheet(item: Binding(get: { routes.handout == lessonUID ? LessonHandoutRequest(uid: lessonUID) : nil },
                             set: { if $0 == nil { routes.handout = nil } })) { request in
            if let lesson = model.actions.lesson(request.uid) { LessonHandoutSheet(lesson: lesson) }
        }
        // .contain, or the page's identifier replaces those of the line over the verses and its Done.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lesson.page")
    }

    private func connectSaves() {
        let model = model
        saves.recovery = StudyDrafts.folder(Store.folder)
        saves.save = { p in
            var row: LessonWriting?
            let ok = model.save { row = try model.actions.writeLesson(p.ownerUID, p.field, text: p.text, base: p.baseUID) }
            return (ok, row?.uid)
        }
    }

    private func clearTarget() { target = nil; focus = nil }

    @ViewBuilder private var content: some View {
        if let lesson = model.actions.lesson(lessonUID) {
            if lesson.deletedAt != nil {
                VStack(spacing: 12) {
                    Text("This group lesson is in Trash.").font(Theme.label)
                    Button("Restore") { model.save { try model.actions.trashLesson(lesson, restore: true) } }.buttonStyle(.prominentPill)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                editor(lesson)
            }
        } else {
            Text("This group lesson hasn’t arrived on this device yet.")
                .font(Theme.small).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func editor(_ lesson: Lesson) -> some View {
        let passage = lesson.passage
        let verses = passage.verses(in: model.library)
        let lists = model.actions.lessonQuestionStateLists(lesson.uid)
        let states = lists.live, removed = lists.removed
        // `numbers` count straight through (the identifiers); what shows counts within each kind, as
        // the handout does.
        let numbers = Dictionary(uniqueKeysWithValues: states.enumerated().map { ($1.id, $0 + 1) })
        let shown = Lessons.kindNumbers(states)
        let targetText = Lessons.targetLine(states.first { $0.id == target }, numbers: shown)
        let questions = AnyView(questionsColumn(lesson, passage: passage, verses: verses, states: states, removed: removed, numbers: numbers, shown: shown))
        return ViewThatFits(in: .horizontal) {
            // Wide (the Mac, a wide iPad tile): the passage's verses in a column to tap.
            HStack(alignment: .top, spacing: 0) {
                AnyView(verseColumn(lesson, passage: passage, verses: verses, targetText: targetText))
                    .frame(width: 280)
                Divider()
                questions
            }
            .frame(minWidth: 760)
            // Narrow (the iPhone, a slim tile): the verses fold into a Passage section.
            questionsNarrow(lesson, passage: passage, verses: verses, states: states, removed: removed, numbers: numbers, shown: shown,
                            targetText: targetText)
        }
        // Escape leaves tap-a-verse; with no target it goes on to whatever else wants it. The
        // Done button's Escape (cancelAction) covers a click on a row that moved no focus.
        .onKeyPress(.escape) { guard target != nil else { return .ignored }; clearTarget(); return .handled }
        #if os(macOS)
        .onExitCommand { clearTarget() }
        #endif
    }

    private func tapVerse(_ lesson: Lesson, _ v: LessonVerse) {
        if let target, let q = model.actions.lessonQuestion(target), q.removedAt == nil {
            model.save { try model.actions.setLessonQuestionVerse(q, chapter: v.chapter, verse: v.verse) }
        } else {
            var made: LessonQuestion?
            if model.save({ made = try model.actions.addLessonQuestion(to: lesson, kind: .observation, verse: (v.chapter, v.verse)) }), let made {
                target = made.uid
                focus = .question(made.uid)
            }
        }
    }

    private func verseList(_ lesson: Lesson, passage: LessonPassage, verses: [LessonVerse]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(verses) { v in
                Button { tapVerse(lesson, v) } label: {
                    (Text(passage.spansChapters ? "\(v.chapter):\(v.verse) " : "\(v.verse) ").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                     + Text(v.text).font(.study(15)).foregroundStyle(Theme.ink))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lesson.verse.\(v.chapter).\(v.verse)")
            }
            if verses.isEmpty {
                Text("The passage’s verses aren’t in the Bible here yet.").font(Theme.small).foregroundStyle(Theme.muted)
            }
            Text(StudyDocument.copyright).font(.caption2).foregroundStyle(Theme.faint)
        }
    }

    private func targetBar(_ targetText: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: target == nil ? "hand.tap" : "scope").foregroundStyle(Theme.accent)
            Text(targetText).font(Theme.small).foregroundStyle(Theme.ink)
                .accessibilityIdentifier("lesson.target")
            Spacer(minLength: 4)
            if target != nil {
                Button("Done") { clearTarget() }.buttonStyle(PillButtonStyle(look: .quiet, compact: true))
                    #if os(macOS)
                    .keyboardShortcut(.cancelAction)
                    #endif
                    .accessibilityIdentifier("lesson.target.done")
            }
        }
        .padding(8)
        .background(Theme.accentWash, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
    }

    private func verseColumn(_ lesson: Lesson, passage: LessonPassage, verses: [LessonVerse], targetText: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            targetBar(targetText)
            ScrollView { verseList(lesson, passage: passage, verses: verses).padding(.trailing, 6) }
        }
        .padding(12)
    }

    private func questionsColumn(_ lesson: Lesson, passage: LessonPassage, verses: [LessonVerse], states: [LessonQuestionState],
                                 removed: [LessonQuestionState], numbers: [String: Int], shown: [String: Int]) -> some View {
        ScrollView {
            // A tap anywhere that isn't a control or a question (beside the cards, below the last
            // one) leaves tap-a-verse: the iPad without a keyboard has no Escape. The room below
            // the last section is there to tap.
            AnyView(lessonBody(lesson, passage: passage, verses: verses, states: states, removed: removed, numbers: numbers, shown: shown, narrow: false))
                .padding(.bottom, 120)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { clearTarget() }.accessibilityIdentifier("lesson.away"))
        }
    }

    private func questionsNarrow(_ lesson: Lesson, passage: LessonPassage, verses: [LessonVerse], states: [LessonQuestionState],
                                 removed: [LessonQuestionState], numbers: [String: Int], shown: [String: Int], targetText: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DisclosureGroup("Passage") {
                    VStack(alignment: .leading, spacing: 8) {
                        targetBar(targetText)
                        verseList(lesson, passage: passage, verses: verses)
                    }
                }
                .accessibilityIdentifier("lesson.passageFold")
                AnyView(lessonBody(lesson, passage: passage, verses: verses, states: states, removed: removed, numbers: numbers, shown: shown, narrow: true))
            }
            .padding(.bottom, 120)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { clearTarget() }.accessibilityIdentifier("lesson.away"))
        }
    }

    @ViewBuilder
    private func lessonBody(_ lesson: Lesson, passage: LessonPassage, verses: [LessonVerse], states: [LessonQuestionState],
                            removed: [LessonQuestionState], numbers: [String: Int], shown: [String: Int], narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            AnyView(head(lesson, passage: passage))
            AnyView(mainPoint(lesson))
            AnyView(balance(states))
            if let sermonUID = lesson.sermonUID, let sermon = model.actions.sermon(sermonUID), sermon.deletedAt == nil {
                AnyView(LessonSermonTray(lesson: lesson, sermon: sermon, target: target, saves: saves))
            }
            ForEach(LessonKind.allCases, id: \.self) { kind in
                AnyView(section(kind, lesson: lesson, passage: passage, verses: verses,
                                states: states.filter { $0.kind == kind }, removed: removed.filter { $0.kind == kind }, numbers: numbers, shown: shown))
            }
        }
        .frame(maxWidth: 760, alignment: .leading)
    }

    private func head(_ lesson: Lesson, passage: LessonPassage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { changingPassage = true } label: {
                    Label(passage.label, systemImage: "book").font(Theme.zoneTitle)
                }
                .buttonStyle(.plain)
                .help("Change the lesson’s passage")
                .accessibilityIdentifier("lesson.passage")
                Spacer(minLength: 4)
                Button("Handout") { saves.flushAll(); routes.handout = lesson.uid }
                    .buttonStyle(.prominentPill)
                    .accessibilityIdentifier("lesson.handout")
                Menu {
                    Button("Change passage…") { changingPassage = true }
                    Divider()
                    Button("Move to Trash") { saves.flushAll(); model.save { try model.actions.trashLesson(lesson) } }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More for this lesson")
                .accessibilityIdentifier("lesson.more")
            }
            LessonWordsField(owner: lesson.uid, field: .title, heads: model.actions.lessonHeads(lesson.uid, .title),
                             prompt: "Title (optional)", saves: saves, axis: .horizontal)
                .font(Theme.label)
                .focused($focus, equals: .title)
                .accessibilityIdentifier("lesson.title")
            if let method = model.actions.workflowMethod("builtin:group-lesson") {
                Button("Study it first") { studyFirst(lesson, method) }
                    .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
                    .help("Study the passage with the Group lesson guided study, then write the lesson")
                    .accessibilityIdentifier("lesson.studyFirst")
            }
        }
    }

    private func studyFirst(_ lesson: Lesson, _ method: StudyMethodChoice) {
        saves.flushAll()
        let p = lesson.passage
        model.show(p.reference)
        if !p.spansChapters { model.selection = AppModel.Selection(start: p.start, end: p.end > 0 ? p.end : (model.chapter?.verses.map(\.number).max() ?? p.start)) }
        if !inTab { dismiss() }
        model.beginWorkflow(method)
    }

    private func mainPoint(_ lesson: Lesson) -> some View {
        let heads = model.actions.lessonHeads(lesson.uid, .point)
        let n = Lessons.sentences(heads.first?.text ?? "")
        return VStack(alignment: .leading, spacing: 4) {
            Text("Main point").font(Theme.cardTitle)
            LessonWordsField(owner: lesson.uid, field: .point, heads: heads, prompt: "The passage’s main point, in one sentence",
                             saves: saves, axis: .vertical)
                .font(.study(17))
                .focused($focus, equals: .point)
                .accessibilityIdentifier("lesson.point")
            Text(n > 1 ? "\(n) sentences · a main point is usually one" : "One sentence")
                .font(.caption).foregroundStyle(Theme.muted)
            LessonVersions(owner: lesson.uid, field: .point, heads: heads)
        }
    }

    private func balance(_ states: [LessonQuestionState]) -> some View {
        var b = LessonBalance()
        for s in states {
            switch s.kind {
            case .observation: b.observation += 1
            case .interpretation: b.interpretation += 1
            case .application: b.application += 1
            }
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(b.line).font(Theme.small).foregroundStyle(Theme.ink).accessibilityIdentifier("lesson.balance")
            if b.wantsMoreObservation { Text(LessonBalance.hint).font(.caption).foregroundStyle(Theme.muted).accessibilityIdentifier("lesson.balanceHint") }
        }
    }

    private func section(_ kind: LessonKind, lesson: Lesson, passage: LessonPassage, verses: [LessonVerse],
                         states: [LessonQuestionState], removed: [LessonQuestionState], numbers: [String: Int],
                         shown: [String: Int]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(kind.title).font(Theme.zoneTitle)
                Spacer()
                Button("Add question") {
                    var made: LessonQuestion?
                    if model.save({ made = try model.actions.addLessonQuestion(to: lesson, kind: kind) }), let made {
                        target = made.uid; focus = .question(made.uid)
                    }
                }
                .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
                .accessibilityIdentifier("lesson.add." + kind.rawValue)
            }
            if states.isEmpty {
                Text(Self.empty(kind)).font(.caption).foregroundStyle(Theme.muted)
            }
            ForEach(states) { state in
                AnyView(LessonQuestionRow(state: state, number: numbers[state.id] ?? 0, shown: shown[state.id] ?? 0, passage: passage, verses: verses,
                                          isTarget: target == state.id, focus: $focus, saves: saves,
                                          first: state.id == states.first?.id, last: state.id == states.last?.id,
                                          select: { target = state.id }))
            }
            if !removed.isEmpty {
                DisclosureGroup("Removed (\(removed.count))") {
                    ForEach(removed) { state in
                        HStack {
                            Text(state.text.isEmpty ? "A question with no words" : state.text).font(Theme.small).lineLimit(2)
                            Spacer()
                            Button("Restore") { model.save { try model.actions.removeLessonQuestion(state.record, restore: true) } }
                                .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
                                .accessibilityIdentifier("lesson.restore." + state.id)
                        }
                    }
                }
                .font(Theme.small)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lesson.section." + kind.rawValue)
    }

    static func empty(_ kind: LessonKind) -> String {
        switch kind {
        case .observation: "What does the passage say? Questions they answer from the verses."
        case .interpretation: "What does it mean? Questions about why and how."
        case .application: "What do we do with it? About two observation questions for each of these."
        }
    }
}

struct LessonHandoutRequest: Identifiable { var uid: String; var id: String { uid } }

/// One field of a lesson's words: kept as he types, saved on a pause or when he leaves it.
struct LessonWordsField: View {
    let owner: String
    let field: LessonField
    let heads: [LessonWriting]
    let prompt: String
    let saves: LessonPendingSaves
    let axis: Axis
    @State private var text = ""

    var body: some View {
        let head = heads.first
        TextField(prompt, text: Binding(get: { text }, set: { typed in
            // Kept to the field's limit, so a save is never refused for its length (review P2).
            let new = Lessons.capped(typed, field)
            text = new
            saves.type(new, owner: owner, field: field, base: head?.uid)
        }), axis: axis)
        .textFieldStyle(.plain)
        .lineLimit(axis == .vertical ? 1...8 : 1...1)
        .onAppear { text = saves.recovered(owner, field) ?? head?.text ?? "" }
        .onChange(of: head?.uid) { if saves.text(owner, field) == nil { text = head?.text ?? "" } }
        .onSubmit { saves.flush(owner, field) }
        .padding(8)
        .background(Theme.page, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(Theme.rule, lineWidth: 0.75))
        .overlay(alignment: .topTrailing) {
            if head?.madeBy.hasPrefix("claude") == true {
                Text("Written by Claude").font(.caption2).foregroundStyle(ContentKind.claude.color).padding(4)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if text.count >= Lessons.limit(field) {
                Text("\(Lessons.limit(field)) characters at most").font(.caption2).foregroundStyle(Theme.muted).padding(4)
            }
        }
    }
}

/// "Two versions: keep this one", when two devices changed the same words before they synced.
struct LessonVersions: View {
    @Environment(AppModel.self) private var model
    let owner: String
    let field: LessonField
    let heads: [LessonWriting]

    var body: some View {
        if heads.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                Text("Two versions: keep this one").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                ForEach(heads, id: \.uid) { head in
                    HStack(alignment: .top) {
                        Text(head.text.isEmpty ? "(empty)" : head.text).font(.caption).foregroundStyle(Theme.ink).lineLimit(4)
                        Spacer(minLength: 6)
                        Button("Keep this one") { model.save { try model.actions.keepLessonVersion(owner, field, keep: head.uid) } }
                            .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
                    }
                }
            }
            .padding(8)
            .background(ContentKind.question.wash, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
            .accessibilityIdentifier("lesson.versions." + owner)
        }
    }
}

struct LessonQuestionRow: View {
    @Environment(AppModel.self) private var model
    let state: LessonQuestionState
    /// Straight through the lesson (its identifiers); `shown` is its number within its kind.
    let number: Int
    let shown: Int
    let passage: LessonPassage
    let verses: [LessonVerse]
    let isTarget: Bool
    var focus: FocusState<LessonFocus?>.Binding
    let saves: LessonPendingSaves
    let first: Bool
    let last: Bool
    let select: () -> Void
    @State private var showingNote = false

    var body: some View {
        let q = state.record
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(shown).").font(Theme.label).foregroundStyle(Theme.muted)
                LessonWordsField(owner: q.uid, field: .question, heads: state.textHeads, prompt: "A question for the group",
                                 saves: saves, axis: .vertical)
                    .focused(focus, equals: .question(q.uid))
                    .accessibilityIdentifier("lesson.question.\(number)")
                moreMenu(q)
            }
            LessonVersions(owner: q.uid, field: .question, heads: state.textHeads)
            HStack(spacing: 10) {
                verseChip(q)
                Picker("", selection: Binding(get: { q.tell }, set: { tell in model.save { try model.actions.setLessonQuestionTell(q, tell) } })) {
                    Text("Let them find").tag(false)
                    Text("Tell them").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("lesson.tell.\(number)")
            }
            DisclosureGroup("Leader’s note", isExpanded: Binding(get: { showingNote || !state.leader.isEmpty }, set: { showingNote = $0 })) {
                LessonWordsField(owner: q.uid, field: .leader, heads: state.leaderHeads, prompt: "Only on your leader’s copy",
                                 saves: saves, axis: .vertical)
                    .font(Theme.small)
                    .focused(focus, equals: .leader(q.uid))
                    .accessibilityIdentifier("lesson.leader.\(number)")
                LessonVersions(owner: q.uid, field: .leader, heads: state.leaderHeads)
            }
            .font(Theme.small)
        }
        .padding(10)
        .background(isTarget ? Theme.accentWash : Color.clear, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(isTarget ? Theme.accent : Color.clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { select() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lesson.row.\(number)")
        .accessibilityValue(isTarget ? "Tapped verses go here" : "")
    }

    private func verseChip(_ q: LessonQuestion) -> some View {
        let label = q.verse.map { passage.verseLabel(chapter: q.verseChapter ?? passage.chapter, verse: $0) } ?? "Verse"
        return Menu {
            ForEach(verses) { v in
                Button(passage.verseLabel(chapter: v.chapter, verse: v.verse) + " · " + String(v.text.prefix(40))) {
                    model.save { try model.actions.setLessonQuestionVerse(q, chapter: v.chapter, verse: v.verse) }
                }
            }
            if q.verse != nil {
                Divider()
                Button("No verse") { model.save { try model.actions.setLessonQuestionVerse(q, chapter: nil, verse: nil) } }
            }
        } label: {
            Label(label, systemImage: "link").font(.caption.weight(.medium))
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityIdentifier("lesson.verseChip.\(number)")
    }

    private func moreMenu(_ q: LessonQuestion) -> some View {
        Menu {
            Button("Move up") { model.save { try model.actions.moveLessonQuestion(q, by: -1) } }.disabled(first)
            Button("Move down") { model.save { try model.actions.moveLessonQuestion(q, by: 1) } }.disabled(last)
            Menu("Change kind") {
                ForEach(LessonKind.allCases.filter { $0 != q.lessonKind }, id: \.self) { kind in
                    Button(kind.title) { model.save { try model.actions.setLessonQuestionKind(q, kind) } }
                }
            }
            Divider()
            Button("Remove") { saves.flush(q.uid, .question); saves.flush(q.uid, .leader); model.save { try model.actions.removeLessonQuestion(q) } }
        } label: { Image(systemName: "ellipsis") }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More for \(state.kind.title.lowercased()) question \(shown)")
        .accessibilityIdentifier("lesson.questionMore.\(number)")
    }
}

/// From the sermon: its points and open questions, to bring into the lesson. The sermon is only read.
struct LessonSermonTray: View {
    @Environment(AppModel.self) private var model
    let lesson: Lesson
    let sermon: SermonSession
    let target: String?
    let saves: LessonPendingSaves
    @State private var open = true

    var body: some View {
        let parts = model.actions.lessonSermonParts(sermon)
        DisclosureGroup("From the sermon “\(sermon.displayTitle)”", isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) {
                if parts.points.isEmpty && parts.questions.isEmpty {
                    Text("The sermon has no points or open questions yet.").font(.caption).foregroundStyle(Theme.muted)
                }
                ForEach(Array(parts.points.enumerated()), id: \.offset) { _, point in
                    row(point.text, kind: "Point") {
                        Button("Use as main point") {
                            saves.flush(lesson.uid, .point)  // typing still pending there goes first
                            let base = model.actions.lessonHeads(lesson.uid, .point).first?.uid
                            model.save { try model.actions.writeLesson(lesson.uid, .point, text: point.text, base: base) }
                        }
                        Button("Add as a question") { add(point.text, from: point.noteUID) }
                    }
                }
                ForEach(parts.questions.filter { !$0.text.isEmpty }) { q in
                    row(q.text, kind: "Question") {
                        Button("Add as a question") { add(q.text, from: q.note.uid) }
                        Button("Add to leader’s note") { addToNote(q.text) }.disabled(target == nil)
                    }
                }
            }
            .padding(.top, 4)
        }
        .font(Theme.small)
        .padding(10)
        .background(ContentKind.sermon.wash, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .accessibilityIdentifier("lesson.sermonTray")
    }

    private func row(_ text: String, kind: String, @ViewBuilder actions: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kind + ": " + text).font(.caption).foregroundStyle(Theme.ink).lineLimit(3)
            FlowLayout(spacing: 6) { actions() }.buttonStyle(PillButtonStyle(look: .quiet, compact: true))
        }
    }

    private func add(_ text: String, from noteUID: String) {
        model.save { try model.actions.addLessonQuestion(to: lesson, kind: .interpretation, text: String(text.prefix(StudyActions.lessonTextLimit)), sourceNoteUID: noteUID) }
    }

    private func addToNote(_ text: String) {
        guard let target else { return }
        saves.flush(target, .leader)  // typing still pending in that note goes first, then this joins it
        let heads = model.actions.lessonHeads(target, .leader)
        let current = heads.first?.text ?? ""
        let joined = current.isEmpty ? text : current + "\n" + text
        model.save { try model.actions.writeLesson(target, .leader, text: String(joined.prefix(StudyActions.lessonTextLimit)), base: heads.first?.uid) }
    }
}

/// The lesson's passage, typed as a reference ("John 3:1-8").
struct LessonPassageSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let lesson: Lesson
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Passage", text: $text, prompt: Text("John 3:1-8"))
                    .onSubmit(save)
                    .accessibilityIdentifier("lesson.passageField")
                if let problem { Text(problem).font(Theme.small).foregroundStyle(.red) }
                Text("Questions keep their verses; a verse outside the new passage still shows on its question.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            .navigationTitle("Group lesson passage")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .onAppear { text = lesson.passage.label.replacingOccurrences(of: "–", with: "-") }
        .sheetSize(minWidth: 380, minHeight: 220)
    }

    private func save() {
        switch References.parse(text, books: model.books.map { ($0.name, $0.chapters) }) {
        case .passage(let ref):
            var p = LessonPassage(ref)
            if p.isWholeChapter, let ch = model.library.chapter(p.book, p.chapter) { p.end = ch.verses.map(\.number).max() ?? 0 }
            if model.save({ try model.actions.setLessonPassage(lesson, p, library: model.library) }) { dismiss() }
        case .problem(let message): problem = message
        case nil: problem = "That isn’t a passage of the Bible here"
        }
    }
}

// MARK: The iPhone's sheets

struct LessonPhoneSheets: ViewModifier {
    @State private var routes = LessonRoutes.shared

    func body(content: Content) -> some View {
        content.sheet(item: $routes.sheet) { sheet in
            switch sheet {
            case .list: LessonsPage()
            case .lesson(let uid): LessonPage(lessonUID: uid)
            }
        }
    }
}
