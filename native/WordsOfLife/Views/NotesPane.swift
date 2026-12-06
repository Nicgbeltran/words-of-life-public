import SwiftUI

/// The study column beside the chapter, the desk (docs/redesign.md › The study column; decision
/// 80): its head says which verses it's on (following the selection, or locked on some), with
/// search and its views (This chapter, All notes, a sermon's page); under it Your writing and the
/// research tabs (StudyDesk), or All notes, or the sermon's page, or the note being written. While
/// a note is open, the chapter's research is a tap away (This chapter), and the note waits with its
/// words, unsaved ones included: they used to be out of reach until the note closed (Codex's iPad
/// review, 2026-10-06). A cross-reference's peek can then put it in the note. On the iPad it's the
/// column beside the chapter, or a screen of its own where the columns are one stack.
struct NotesPane: View {
    @Environment(AppModel.self) private var model
    /// While a note is open: the chapter's research instead of the editor.
    @State private var researching = false
    @State private var workflowSoftwareKeyboard = false
    @State private var workflowTypingRequest: StudyWorkflowTypingRequest?

    private var writingWorkflowAnswer: Bool {
        #if os(iOS)
        return !researching && model.drawing == nil
            && model.editing?.workflowRunUID != nil
            && model.editing?.workflowRunUID == model.studyColumn.workflowUID
        #else
        return false
        #endif
    }

    var body: some View {
        GeometryReader { geometry in
            let shortWindow = SavedStudyWorkflowPanel.needsCompactStep(offeredHeight: geometry.size.height)
            let compactWriting = writingWorkflowAnswer && (workflowSoftwareKeyboard || shortWindow)
            VStack(spacing: 0) {
                if !compactWriting {
                    // Respond, Prepare for Sunday and the saved studies are in its Study tools.
                    StudyColumnHead(researching: $researching)
                }
                SavedStudyWorkflowPanel(researching: $researching, offeredHeight: geometry.size.height,
                                        keyboardWriting: writingWorkflowAnswer && workflowSoftwareKeyboard, shortWindow: shortWindow,
                                        continueTyping: { (uid: String) in workflowTypingRequest = .init(noteUID: uid, token: UUID()) })
                content
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.desk)
        #if os(iOS)
        .background(StudyWorkflowKeyboardObserver(shown: $workflowSoftwareKeyboard).frame(width: 0, height: 0))
        #endif
        .onAppear { if let run = model.editing?.workflowRunUID { model.studyColumn.workflowUID = run } }
        // Another note opened, or a new one started: its editor.
        .onChange(of: model.editing?.id) {
            researching = false
            if let editing = model.editing { model.studyColumn.workflowUID = editing.workflowRunUID }
        }
        // A research tab asked for while a note is open (a cross references gloss, the selection's
        // Cross references): the chapter's research, the note waiting with its words.
        .onChange(of: model.notesJump) { _, id in
            if model.editing != nil, let id, ResearchTab.holding(id) != nil { researching = true }
        }
    }

    /// The iPad's drawing box is open beside the tiles (DrawingBeside): the open note is its, so the
    /// column shows only a line naming the note being written (lane S1). No second editor of it (its
    /// Save, ×, Remove drawing), and none of the column's pages: live beside the box, the sermon's page
    /// and the chapter's column both made an AttributeGraph cycle when a passage typed in the box's row
    /// set the selection, which hung the iPad (docs/reliability/, lane S1).
    private var boxWrites: Bool { AppModel.boxBesideWrites(model.drawing) }

    /// The note open in the editor, never a study board's page (lane study-board-zones): a zone is no note, and
    /// saved as one it would be a stray note at verse 0.
    private var shownEditing: AppModel.Editing? {
        model.editing.flatMap { StudyBoards.placeName($0.anchor) == nil ? $0 : nil }
    }

    @ViewBuilder private var content: some View {
        if boxWrites, let sermon = model.drawing?.sermonUID {
            SermonCaptureBeside(sermonUID: sermon)  // w1-launch-sermon: the passage beside a sermon's box (S11)
        } else if let editing = shownEditing, researching || boxWrites {
            Label("Writing on \(StudyBoards.placeName(editing.anchor, title: editing.titleText) ?? model.heading(editing.anchor))" + (boxWrites ? (model.drawing?.leafTab != nil ? " in its tab. The column comes back when the page is done or its tab goes behind." : " in the drawing box. The column comes back when it's closed.") : editing.isUnsaved ? " · not saved yet" : "")
                  + (boxWrites ? "" : ". A cross-reference's Add to note puts it in the note."), systemImage: "square.and.pencil")
                .font(.caption).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.bottom, 4)
                .accessibilityIdentifier("notes.writingInBox")
            if !boxWrites { chapterColumn }
        } else if shownEditing != nil {
            NoteEditorView(workflowTypingRequest: workflowTypingRequest)
        } else {
            noteless
        }
    }

    /// What the column shows with no note open.
    @ViewBuilder private var noteless: some View {
        if let sermon = model.currentSermon, model.showingSermon {
            // With a sermon open (App/SermonModel.swift), its page is a third view.
            HeardSermonPage(sermon: sermon)
        } else if model.showingAll {
            AllNotesList()
        } else {
            if model.showingToday { TodaySideContext() }
            chapterColumn
        }
    }

    @ViewBuilder private var chapterColumn: some View {
        if let session = model.currentBook, let page = session.page {
            BookPageNotes(session: session, page: page)
        } else {
            StudyDesk()
        }
    }
}

/// The column's head: "◉ Romans 8:28 · follows the selection" (the chapter with nothing selected),
/// the lock that keeps it on these verses while others are selected, search, the column's views as
/// a quiet segmented control, and Study tools (StudyToolsMenu: respond, prepare for Sunday, start or
/// open a study) where the column stands alone (the iPhone's Notes tab, a compact iPad window) or no
/// Bible tab is in front beside it (a book, the Library, a step's tool in the Bible's tile); lane
/// w1-studies: elsewhere it's in the reader head beside the column. Beside them where the column is
/// wide and under them where not.
struct StudyColumnHead: View {
    @Environment(AppModel.self) private var model
    @Environment(\.columnsCollapsed) private var collapsed
    @Binding var researching: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                placeButton
                Spacer(minLength: 8)
                views.fixedSize()
                if collapsed || !model.bibleOnScreen { StudyToolsMenu() }  // w1-studies: only where the head isn't beside the column
                tools
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    placeButton
                    Spacer(minLength: 8)
                    tools
                }
                HStack(spacing: 8) {
                    views
                    if collapsed || !model.bibleOnScreen { StudyToolsMenu() }  // w1-studies
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
    }

    private var placeButton: some View {
        let pinned = model.studyColumn.pinned
        let name = pinned?.name ?? model.columnPlace?.name ?? model.readerPlaceName
        let follows = model.currentBook != nil && pinned == nil ? "this page" : pinned != nil ? "locked here" : "following your selection"
        return Button { goToPlace() } label: {
            HStack(spacing: 6) {
                Image(systemName: pinned != nil ? "lock.fill" : "smallcircle.filled.circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(name).font(Theme.label.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("· " + follows).font(Theme.small).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Theme.card))
            .overlay(Capsule().strokeBorder(Theme.rule, lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(pinned != nil ? "Go to \(name) in the reader" : "Show \(name) in the reader")
        .accessibilityLabel("\(name), \(follows)")
    }

    /// The column's verses in the reader: where it's locked, or the selection brought into view.
    private func goToPlace() {
        if let pinned = model.studyColumn.pinned {
            model.show(PassageRef(book: pinned.book, chapter: pinned.chapter, verse: pinned.start, endVerse: pinned.end == pinned.start ? nil : pinned.end))
        } else if model.selection != nil {
            model.revealToken += 1
        }
        // Where the columns are one stack (iPhone, a narrow iPad window), back to the reader.
        if collapsed { model.column = .content }
    }

    private var tools: some View {
        let pinned = model.studyColumn.pinned != nil
        return HStack(spacing: 2) {
            Button {
                model.studyColumn.pinned = pinned ? nil : model.columnPlace
            } label: {
                Image(systemName: pinned ? "lock.fill" : "lock.open").frame(width: 26, height: 22)
            }
            .disabled(!pinned && model.columnPlace == nil)
            .foregroundStyle(pinned ? Theme.accent : Theme.muted)
            .help(pinned ? "Follow the selection again" : "Stay on these verses while you select others")
            .accessibilityLabel(pinned ? "Follow the selection again" : "Stay on these verses")
            if model.editing == nil {
                Button { model.showingAll = true } label: {
                    Image(systemName: "magnifyingglass").frame(width: 26, height: 22)
                }
                .foregroundStyle(Theme.muted)
                .help("Search your notes and highlights (All notes, with its filter)")
                .accessibilityLabel("Search your notes")
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(Capsule().fill(Theme.card))
        .overlay(Capsule().strokeBorder(Theme.rule, lineWidth: 0.75))
    }

    /// The column's views: the note and the chapter while a note is open; else this chapter, all
    /// notes, and the sermon you're in.
    @ViewBuilder private var views: some View {
        if let editing = model.editing {
            Picker("Show", selection: $researching) {
                Text(editing.noteUID == nil && editing.draftUID == nil ? "New note" : "Note").tag(false)
                Text(model.currentBook == nil ? "This chapter" : "This page").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
        } else {
            let sermon = model.currentSermon
            Picker("Show", selection: Binding(get: { sermon != nil && model.showingSermon ? 2 : model.showingAll ? 1 : 0 }, set: { view in
                if view == 2 { model.showingSermon = true } else { model.showingAll = view == 1; model.showingSermon = false }
            })) {
                // Beside Today the chapter isn't on screen, so it's named (idea 67).
                Text(model.showingToday ? model.readerPlaceName : model.currentBook == nil ? "This chapter" : "This page").tag(0)
                Text("All notes").tag(1)
                if sermon != nil { Text("Sermon").tag(2) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
        }
    }
}

/// The desk under the head: Your writing on the column's verses, then the research tabs, one
/// source filling the rest. On the Mac a word study opens in its Words tab while it shows.
struct StudyDesk: View {
    @Environment(AppModel.self) private var model
    @State private var height: CGFloat = 800

    var body: some View {
        let place = model.columnPlace
        VStack(spacing: 0) {
            YourWriting(place: place, cap: max(150, height * 0.42))
            ResearchTabs(place: place)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle("Notes")
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        // A section asked for from outside the column (a menu, a debug step).
        .onChange(of: model.notesJump) { _, id in take(id) }
        .onAppear {
            guard model.notesJump != nil else { return }
            // Once the tabs have their rows.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { take(model.notesJump) }
        }
        // A section gone to is forgotten, so asking for it again goes again.
        .onChange(of: model.studyColumn.scrollTarget) { _, target in
            guard target != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { model.studyColumn.scrollTarget = nil }
        }
    }

    /// The tab holding the section, and the place in it; Your writing for the chapter's notes.
    private func take(_ id: String?) {
        guard let id else { return }
        model.notesJump = nil
        if let tab = ResearchTab.holding(id) {
            model.studyColumn.tab = tab
        } else {
            model.studyColumn.readingInFull = false
        }
        model.studyColumn.scrollTarget = id
    }
}

/// Beside Today, the notes are still the chapter's (or the book page's) left in the reader, which
/// Today stands in front of: say so, and offer the way back to it (idea 67 of the newcomer
/// walkthrough, F54: "Are these notes for today, or for the chapter I left?").
struct TodaySideContext: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let name = model.readerPlaceName
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label("Today is open. These are your notes on \(name), where you left \(model.currentBook == nil ? "the Bible" : "your reading").",
                  systemImage: "sparkles")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Back to \(name)") { model.leaveToday() }
                .buttonStyle(.borderless)
                .font(.caption.bold())
                .fixedSize()
                .help("Close Today and read \(name) again")
        }
        .padding(.horizontal, 14).padding(.bottom, 6)
    }
}

/// Every note, newest first, narrowed by words, book (or testament, or a group such as the
/// Gospels), notebook and date.
struct AllNotesList: View {
    @Environment(AppModel.self) private var model
    /// The search as typed; the filter takes it after a pause in the typing (LatestSearch), so each
    /// keystroke doesn't search every note three times over (lane speed-audit).
    @State private var typed = ""
    /// The name prompt for saving the filter (a sheet, which starts fresh each time).
    @State private var naming: FilterName?
    @State private var documenting = false
    /// The iPhone: the filters past the view and the search, open under Filters (docs/lanes/iphone-shell.md).
    @State private var filtersOpen = false
    /// The column it's given is narrow (an iPad tile, Slide Over, a narrow notes column): the
    /// filters fold behind Filters as on the iPhone (W1-37, lane ni-editor). From the width the
    /// parent offers, never a size the list measured of itself (docs/ipad-reliability.md).
    @State private var narrow = false
    private var compact: Bool { Device.isPhone || narrow }
    private var folded: Bool { compact && !filtersOpen }
    /// Under this many points the filters fold.
    static let foldWidth: CGFloat = 420

    /// How many of the folded filters are narrowing the list (Filters says so while they're shut).
    private var filtersOn: Int {
        let f = model.filter
        return [!f.content.isEmpty && f.view != "Highlights", !f.color.isEmpty, !f.palette.isEmpty || !f.meaning.isEmpty, !f.book.isEmpty,
                f.dates != .any, f.dateField != "edited", !f.from.isEmpty || !f.to.isEmpty, f.sort != "recent",
                !f.notebookUID.isEmpty, !f.tagUID.isEmpty].filter { $0 }.count
    }

    /// The filter as it is, with another view, for the views' counts.
    private func with(view: String) -> NoteFilter {
        var f = model.filter
        f.view = view
        return f
    }

    /// A card in Select: a tick before it, and a click chooses it.
    /// A Shift-click takes the range from the card clicked before (`order`: the list as shown).
    private func chosen<Card: View>(_ item: StudyActions.Item, in order: [StudyActions.Item], @ViewBuilder card: () -> Card) -> some View {
        HStack(alignment: .top) {
            Image(systemName: model.selectedItems.contains(item) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(model.selectedItems.contains(item) ? Theme.accent : .secondary)
                .padding(.top, 8)
            card()
        }
        .contentShape(Rectangle())
        .onTapGesture {
            #if os(macOS)
            model.toggle(item, extend: NSEvent.modifierFlags.contains(.shift), in: order)
            #else
            model.toggle(item, in: order)
            #endif
        }
        // The Mac's Shift-click, by touch: everything from the card chosen last to this one.
        .contextMenu {
            Button { model.toggle(item, extend: true, in: order) } label: { Label("Choose up to here", systemImage: "checklist") }
                .disabled(model.lastToggled == nil)
        }
    }

    /// A note's card in the list: chosen in Select, else opened; held, it can go in the sermon you're in.
    @ViewBuilder private func noteRow(_ note: Note, in order: [StudyActions.Item]) -> some View {
        if model.selecting {
            chosen(StudyActions.Item(type: "note", uid: note.uid), in: order) { ListedNoteCard(note: note) }
        } else {
            Button { model.reveal(note) } label: { ListedNoteCard(note: note) }
                .buttonStyle(.plain)
                .contextMenu {
                    HandwritingExportMenuItem(note: note)
                    PutInSermonMenu(note: note)
                    // Recoverable, as the editor's Move to Trash (W1-37): Trash keeps it to restore.
                    Button("Move to Trash", systemImage: "trash", role: .destructive) { model.trash(note.uid) }
                }
        }
    }

    /// When the filter's notebook or tag was removed since: say so, and offer to restore it or leave it out.
    @ViewBuilder private var removedNotice: some View {
        let notebook = model.filter.notebookUID.isEmpty || model.filter.notebookUID == "unfiled" ? nil
            : model.actions.fetch(Notebook.self).first { $0.uid == model.filter.notebookUID && $0.deletedAt != nil }
        let tag = model.filter.tagUID.isEmpty ? nil : model.actions.fetch(Tag.self).first { $0.uid == model.filter.tagUID && $0.deletedAt != nil }
        if notebook != nil || tag != nil {
            HStack {
                Text("This filter’s \(notebook != nil ? "notebook “\(notebook!.name)”" : "tag #\(tag!.name)") is in Trash, so nothing matches it.")
                    .font(.caption)
                Button("Restore it") {
                    if let notebook { model.save { try model.actions.remove(notebook, restore: true) } }
                    if let tag { model.save { try model.actions.remove(tag, restore: true) } }
                }
                Button("Leave it out") {
                    if notebook != nil { model.filter.notebookUID = "" }
                    if tag != nil { model.filter.tagUID = "" }
                }
            }
            .buttonStyle(.borderless)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(ContentKind.today.wash))
        }
    }

    struct FilterName: Identifiable {
        let id = UUID()
        var initial: String
    }

    var body: some View {
        @Bindable var model = model
        let notebooks = model.actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
        let tags = model.actions.fetch(Tag.self).filter { $0.deletedAt == nil }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let saved = model.savedFilters()
        let current = model.currentSavedFilter
        VStack(spacing: 8) {
            // Each view with how many it holds under the rest of the filter.
            // Notes count those a search finds through their sermon too (idea 53).
            let found = model.sermonGroups(model.allNotes(with(view: "Notes")), filter: with(view: "Notes"))
            let counts = (notes: found.groups.reduce(found.rest.count) { $0 + $1.notes.count }, marks: model.allHighlights(with(view: "Highlights")).count)
            Picker("View", selection: $model.filter.view) {
                Text("Notes \(counts.notes)").tag("Notes")
                Text("Highlights \(counts.marks)").tag("Highlights")
                Text("Both \(counts.notes + counts.marks)").tag("All")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            // Notes typed, handwritten or both (idea 58), with the rest of the filter; highlights
            // are left as they are.
            if model.filter.view != "Highlights", !folded {
                Picker("Kind of note", selection: $model.filter.content) {
                    Text("Any kind").tag("")
                    ForEach(NoteFilter.Content.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .help("Notes you typed, wrote by hand, or both")
            }
            removedNotice
            if model.filter.view != "Notes", !folded {
                let meanings = model.actions.meanings(includingRemoved: true)
                HStack {
                    Picker("Colour", selection: $model.filter.color) {
                        Text("Any colour").tag("")
                        ForEach(NoteFilter.colorChoices(chosen: model.filter.color, styles: model.actions.presets().map(\.color)), id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Meaning", selection: Binding(get: { model.filter.meaning }, set: {
                        model.filter.meaning = $0
                        model.filter.palette = ""
                    })) {
                        Text("Any meaning").tag("")
                        Text("Just colour").tag("none")
                        ForEach(meanings, id: \.meaningUID) { Text($0.name).tag($0.meaningUID) }
                    }
                }
                .labelsHidden()
            }
            HStack {
                TextField("Words, a reference, #tag or \"phrase\"", text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .onAppear { typed = model.filter.query }
                    // A saved filter, Clear or another window's change: the field follows the filter.
                    .onChange(of: model.filter.query) { _, now in if typed != now { typed = now } }
                    .task(id: typed) {
                        guard typed != model.filter.query else { return }
                        await LatestSearch.run(after: .milliseconds(150), { typed }) { phase in
                            if case .found(let query) = phase, model.filter.query != query { model.filter.query = query }
                        }
                    }
                // Named filters, shared with the web app and wol (server/filters.py's definitions).
                // "Saved filters" rather than "Saved", and the one showing by its name (newcomer
                // walkthrough F18, idea 70).
                Menu {
                    ForEach(saved, id: \.uid) { s in
                        Button(s.name) { model.filter = s.filter }
                    }
                    if !saved.isEmpty { Divider() }
                    Button(current == nil ? "Save this filter…" : "Save as…") { naming = FilterName(initial: current?.name ?? "") }
                    if let active = saved.first(where: { $0.uid == model.activeSavedFilterUID }), current == nil {
                        Button("Update “\(active.name)”") { model.updateSavedFilter(active) }
                    }
                    if let current {
                        Button("Remove “\(current.name)”", role: .destructive) { model.removeFilter(current) }
                    }
                    if model.filter != NoteFilter() {
                        Button("Clear the filter") { model.filter = NoteFilter() }
                    }
                } label: {
                    if compact {
                        Image(systemName: current == nil ? "bookmark" : "bookmark.fill")
                            .frame(width: 40, height: 44).contentShape(Rectangle())
                            .accessibilityLabel(current?.name ?? "Saved filters")
                    } else {
                        Label(current?.name ?? "Saved filters",
                              systemImage: current == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                            .lineLimit(1)
                    }
                }
                .fixedSize()
                .help(current.map { "Showing the saved filter “\($0.name)”" } ?? "Saved filters: open one, or save this filter by a name")
                // Back to everything in one click, whatever narrowed the list (keeping the view:
                // notes, highlights or both).
                if NoteFilter(view: model.filter.view) != model.filter {
                    Button { model.filter = NoteFilter(view: model.filter.view) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Clear the filter: every note and highlight")
                        .accessibilityLabel("Clear the filter")
                }
                if compact {
                    Button { withAnimation { filtersOpen.toggle() } } label: {
                        HStack(spacing: 3) {
                            Image(systemName: filtersOpen || filtersOn > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            if filtersOn > 0 { Text("\(filtersOn)").font(.footnote.weight(.bold)).monospacedDigit() }
                        }
                        .frame(minWidth: 40, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(filtersOpen ? "Hide the filters" : (filtersOn > 0 ? "Filters, \(filtersOn) on" : "Filters"))
                    .accessibilityIdentifier("notes.filters")
                }
            }
            if !folded {
            HStack {
                Picker("Book", selection: $model.filter.book) {
                    Text("All books").tag("")
                    Text("No passage yet").tag("unplaced")
                    Text("Old Testament").tag("ot")
                    Text("New Testament").tag("nt")
                    ForEach(NoteFilter.groups, id: \.name) { Text($0.name).tag("group:" + $0.name) }
                    Text("Books outside the 66").tag("other")
                    Divider()
                    ForEach(model.books) { Text($0.name).tag($0.name) }
                }
                // Each choice says which date it looks at (idea 59), chosen beside it before it's applied.
                Picker("Dates", selection: $model.filter.dates) {
                    ForEach(NoteFilter.Dates.allCases, id: \.self) { Text(model.filter.datesLabel($0)).tag($0) }
                }
            }
            .labelsHidden()
            HStack {
                Picker("Dates of", selection: $model.filter.dateField) {
                    Text("By last edit").tag("edited")
                    Text("By when written").tag("created")
                }
                .help("Which date the date filter looks at; a sermon's own day shows on its card")
                Picker("Order", selection: $model.filter.sort) {
                    Text("Newest first").tag("recent")
                    Text("Bible order").tag("canon")
                }
            }
            .labelsHidden()
            if model.filter.dates == .any && (!model.filter.from.isEmpty || !model.filter.to.isEmpty) {
                HStack {
                    Text("From \(model.filter.from.isEmpty ? "the start" : model.filter.from) to \(model.filter.to.isEmpty ? "today" : model.filter.to)")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Clear") { model.filter.from = ""; model.filter.to = "" }.font(.caption).buttonStyle(.borderless)
                }
            }
            if !notebooks.isEmpty || !tags.isEmpty {
                HStack {
                    if !notebooks.isEmpty {
                        Picker("Notebook", selection: $model.filter.notebookUID) {
                            Text("Any notebook").tag("")
                            Text("Unfiled").tag("unfiled")
                            ForEach(notebooks, id: \.uid) { Text($0.name).tag($0.uid) }
                        }
                    }
                    if !tags.isEmpty {
                        Picker("Tag", selection: $model.filter.tagUID) {
                            Text("Any tag").tag("")
                            ForEach(tags, id: \.uid) { Text("#" + $0.name).tag($0.uid) }
                        }
                    }
                }
                .labelsHidden()
            }
            }
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width < Self.foldWidth } action: { narrow = $0 }
        HStack {
            Toggle("Select", isOn: Binding(get: { model.selecting }, set: { model.selecting = $0; if !$0 { model.selectedItems = [] } }))
                .toggleStyle(.button)
            Spacer()
            Button { documenting = true } label: { Label("Study document", systemImage: "doc.richtext") }
        }
        .font(.caption)
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        if model.selecting { BulkBar() }
        if let tag = tags.first(where: { $0.uid == model.filter.tagUID }), !tag.introduction.isEmpty {
            NoteBody(text: tag.introduction).font(.callout).padding(.horizontal, 12)
        }
        Color.clear.frame(height: 0)
        .sheet(isPresented: $documenting) { StudyDocumentSheet() }
        .sheet(item: $naming) { request in
            FilterNamePrompt(initial: request.initial) { name in model.saveFilter(named: name) }
        }
        if let notebook = notebooks.first(where: { $0.uid == model.filter.notebookUID }) { NotebookIntroduction(notebook: notebook) }
        let notes = model.allNotes()
        let marks = model.filter.view != "Notes" ? model.allHighlights() : []
        // A search's notes under the sermons it finds (idea 53, App/SermonModel.swift).
        let bySermon = model.sermonGroups(notes)
        // Every card as the list shows them, for a Shift-click's range in Select.
        let order = (model.filter.view != "Highlights" ? (bySermon.groups.flatMap(\.notes) + bySermon.rest).map { StudyActions.Item(type: "note", uid: $0.uid) } : [])
            + marks.map { StudyActions.Item(type: "highlight", uid: $0.uid) }
        List {
            // Words that make a phrase are also looked for by meaning (as the web app's notes list does).
            let words = model.filter.query.trimmingCharacters(in: .whitespaces)
            if Meaning.available, words.split(separator: " ").count > 1, !words.hasPrefix("#"), words.first?.isNumber != true {
                Section { MeaningResults(query: words) }
            }
            if model.filter.view != "Highlights" {
                ForEach(bySermon.groups) { group in
                    Section(group.byItself ? "Sermon" : "In a sermon") {
                        SermonFoundHeader(group: group)
                        ForEach(group.notes, id: \.uid) { note in noteRow(note, in: order).padding(.leading, 14) }
                    }
                }
                let rest = bySermon.rest
                if bySermon.groups.isEmpty || !rest.isEmpty {
                    Section((rest.count == 1 ? "1 note" : "\(rest.count) notes") + (bySermon.groups.isEmpty ? "" : " besides")) {
                        ForEach(rest, id: \.uid) { note in noteRow(note, in: order) }
                    }
                }
            }
            if model.filter.view != "Notes" {
                Section(marks.count == 1 ? "1 highlight" : "\(marks.count) highlights") {
                    ForEach(marks, id: \.uid) { mark in
                        if model.selecting {
                            chosen(StudyActions.Item(type: "highlight", uid: mark.uid), in: order) { HighlightCard(mark: mark) }
                        } else {
                            HighlightCard(mark: mark)
                        }
                    }
                }
            }
        }
        // On the column's desk, as the chapter's cards are.
        .scrollContentBackground(.hidden)
    }
}

/// A note in All notes. Found by a passage its words name rather than its own, it says so, as the
/// chapter's list does ("Mentions Galatians 4:6").
struct ListedNoteCard: View {
    @Environment(AppModel.self) private var model
    let note: Note

    var body: some View {
        let named = model.namedBySearch(note)
        VStack(alignment: .leading, spacing: 2) {
            if !named.isEmpty {
                Label((model.attachments(of: note.uid).contains { row in row.resource == StudyBible.id && named.contains { $0.book == row.book && $0.chapter == row.chapter && $0.start <= row.end && $0.end >= row.start } } ? "Attached to " : "Mentions ") + named.map(\.label).joined(separator: ", "), systemImage: "paperclip")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            // Found by the words in its handwriting (idea 56): which words, and where on the page.
            if !model.filter.query.isEmpty, let found = model.handwritingMatch(in: note, query: model.filter.query) {
                HandwritingFound(note: note, match: found)
            }
            NoteCard(note: note, showReference: true)
        }
    }
}

struct NoteCard: View {
    @Environment(AppModel.self) private var model
    let note: Note
    var showReference = false

    var body: some View {
        // From the study's lookup (made once per change), not three fetches for each card.
        let lookup = model.lookup()
        let words = model.noteCardWords(note.uid)
        let sermon = note.anchor.isSermonPage ? model.sermon(of: note) : nil
        VStack(alignment: .leading, spacing: 6) {
            // A note with a title shows it first (idea 6): the name it was given, then where it is.
            if !note.title.isEmpty {
                Text(note.title).font(Theme.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
            }
            HStack {
                if note.anchor.isSermonPage {
                    // The sermon's day first, then its title (idea 59): the occasion, not the edit.
                    Label([SermonRecord.dayLabel(sermon?.heldOn), sermon?.displayTitle ?? "Sermon notes"].compactMap { $0 }.joined(separator: " · "),
                          systemImage: ContentKind.sermon.symbol).font(.caption.bold()).foregroundStyle(ContentKind.sermon.color)
                } else {
                    Label(note.anchor.reference, systemImage: "pencil.line").font(.caption.bold()).foregroundStyle(ContentKind.note.color)
                }
                if (words?.heads ?? 0) > 1 {
                    Text("Edited on two devices").font(.caption2).padding(.horizontal, 6).background(ContentKind.today.wash, in: Capsule())
                }
            }
            if !note.quote.isEmpty {
                Text(Quotation.marked(note.quote)).font(.reading(14).italic()).foregroundStyle(Theme.muted).lineLimit(2)
            }
            NoteBody(text: words?.body ?? "", compact: true, noteUID: note.uid).font(.study(14)).foregroundStyle(Theme.ink)
            let tags = lookup.tags[note.uid] ?? []
            let notebook = note.notebookUID.flatMap { lookup.notebooks[$0] }
            if notebook != nil || !tags.isEmpty {
                HStack(spacing: 6) {
                    if let notebook { Label(notebook, systemImage: "folder").font(.caption2) }
                    ForEach(tags, id: \.uid) { Text("#" + $0.name).font(.caption2).foregroundStyle(ContentKind.note.color) }
                }
                .foregroundStyle(Theme.muted)
            }
            Text(AppModel.noteDates(written: note.createdAt, edited: words?.written ?? note.createdAt))
                .font(.caption2).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .topTrailing) { EarlierVersionsButton(target: .init(kind: "note", item: note.uid)) }
        .contentShape(Rectangle())
    }
}

struct NoteEditorView: View {
    @Environment(AppModel.self) private var model
    var workflowTypingRequest: StudyWorkflowTypingRequest? = nil
    @State private var showHistory = false
    @State private var previewing = false
    @State private var confirmDiscard = false
    /// Also on this verse and Related notes, worked out after the study or the note's place changes
    /// (and, for Related, as typing pauses), not at every keystroke in the body (lane speed-audit).
    @State private var also: [Note] = []
    @State private var related: [(note: Note, shared: [String])] = []
    @Environment(\.scenePhase) private var scenePhase
    /// The plain editor, markers as characters, rather than formatting shown while typing (this device).
    @AppStorage("noteEditorMarkup") private var showMarkup = false
    /// A new typed note's one request for the keyboard (NewNoteFocus; lane ni-fixes, W1-03).
    @State private var newNoteFocus: StudyWorkflowTypingRequest?

    /// What the editor's text is asked to do as it opens: a workflow answer's placement, or a new
    /// typed note's focus (by the editor's ID, so it lapses once the note is saved or another opens).
    private func workflowAnswer(_ editing: AppModel.Editing) -> StudyWorkflowTypingRequest? {
        guard editing.workflowRunUID != nil, let uid = editing.noteUID else {
            return newNoteFocus?.noteUID == editing.id ? newNoteFocus : nil
        }
        if workflowTypingRequest?.noteUID == uid { return workflowTypingRequest }
        return .init(noteUID: uid)
    }

    /// As the editor opens (or another opens in it): the keyboard for a new typed note.
    private func focusIfNew() {
        guard let e = model.editing,
              let request = NewNoteFocus.request(for: e, drawingOpen: model.drawing != nil, handwriting: model.studyColumn.handwritingNote)
        else { return }
        newNoteFocus = request
    }

    private var noteTools: some View {
        HStack {
            Button { model.beginDrawing() } label: { Label("Draw", systemImage: "pencil.tip.crop.circle") }
                .buttonStyle(.pill)
            Menu("Prompt") {
                ForEach(Daily.prompts, id: \.label) { prompt in Button(prompt.label) { model.insertPrompt(prompt.text) } }
            }
            .help("Start a line: observe, interpret, apply, a question to come back to, a prayer…")
        }
        .fixedSize()
    }

    @ViewBuilder private func discardButton(_ editing: AppModel.Editing) -> some View {
        if editing.isUnsaved {
            Button("Discard changes", role: .destructive) { confirmDiscard = true }
                .buttonStyle(.borderless)
                .font(.caption)
                .fixedSize()
        }
    }

    /// Saved, or unsaved changes (saved by themselves as typing pauses, lane S2 step 2), or why the
    /// last save by themselves didn't work. "Saved" stands alone, with no button beside it (lane
    /// w1-navigation, S8: `NoteEditorFooter`).
    private func saveStatus(_ editing: AppModel.Editing) -> some View {
        Text(!editing.isUnsaved ? (editing.noteUID == nil ? "" : "Saved")
             : model.noteSaveProblem.map { "Not saved: \($0)" } ?? "Unsaved changes")
            .font(.caption).foregroundStyle(model.noteSaveProblem != nil && editing.isUnsaved ? .red : Theme.muted)
            .lineLimit(1)
            .fixedSize()
    }

    /// Save note (or Accept for a draft from Claude). Since lane S2 step 2 the note also saves itself
    /// as typing pauses and as the editor closes, so this is for saving at once (a study workflow's
    /// answer, ⌘↩): kept on purpose beside the saves by themselves. Shown only while there's
    /// something to save, or for a draft (lane w1-navigation, S8: never a disabled Save note beside
    /// "Saved"). The save path itself is unchanged.
    @ViewBuilder private func saveButton(_ editing: AppModel.Editing) -> some View {
        if NoteEditorFooter.shows(isUnsaved: editing.isUnsaved, draft: editing.draftUID != nil) != .saved {
            // Save note ends writing into the note (decision 1a); saves by themselves don't.
            Button(editing.draftUID != nil ? "Accept" : "Save note") { model.saveNoteEndingTarget() }
                .buttonStyle(.prominentPill)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(editing.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !editing.isUnsaved)
                .fixedSize()
        }
    }

    var body: some View {
        @Bindable var model = model
        if let editing = model.editing {
            VStack(spacing: 0) {
                // The note's verse stays at the top while the note scrolls, so you see what you're writing about.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        KindIcon(kind: editing.draftUID != nil ? .claude : .note)
                        Text(editing.draftUID != nil ? "Draft from Claude" : editing.noteUID == nil ? "New note" : "Your note")
                            .font(Theme.zoneTitle).foregroundStyle(Theme.ink)
                        Spacer()
                        Button {
                            // The drawing box writes into the open note: Done there first (lane S1). Otherwise closing
                            // saves what's unsaved; a draft, versions to choose between or a save that fails keep it
                            // open, saying why (lane S2 step 2).
                            if model.drawing != nil { model.problem = "Close the drawing box first (Done): it writes into this note" }
                            else if model.autosaveNote(quietly: false, keepingTyped: false) { model.editing = nil }
                        } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Close note")
                    }
                    // A name for the note, if wanted (idea 6): it leads its card and is searched.
                    // Saved with the note's words (Save note), kept in place rather than as a revision.
                    // The prompt faint and not bold, so an untitled note doesn't look named "Title, optional"
                    // (a plain field's own prompt on the Mac came out as dark as a title).
                    TextField("", text: $model.editingTitle)
                        .textFieldStyle(.plain)
                        .font(Theme.display(21).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .overlay(alignment: .leading) {
                            if editing.titleText.isEmpty {
                                Text("Title, optional").font(Theme.display(21)).foregroundStyle(Theme.faint).allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityLabel("Note title, optional")
                    if let sermon = SermonRecord.sermonUID(of: editing.anchor.resource) {
                        // A page of a sermon (App/SermonModel.swift): no verse; its sermon and part.
                        Button {
                            if model.drawing == nil, model.autosaveNote(quietly: false, keepingTyped: false) { model.editing = nil }
                            model.openSermon(sermon)
                        } label: { Label(model.writingHeading(editing), systemImage: ContentKind.sermon.symbol) }
                        .font(.caption.bold()).foregroundStyle(ContentKind.sermon.color).buttonStyle(.borderless)
                        .help("Back to the sermon's page (the note saved first)")
                    } else {
                        HStack {
                            let note = editing.noteUID.flatMap { model.attachmentLookup()?.notes[$0] }
                            Text(note.map(model.noteOrigin) ?? editing.anchor.reference).font(.caption.bold()).foregroundStyle(ContentKind.note.color)
                            if editing.anchor.isNoPassage { NoPassageAttachButton() }
                        }
                        if !editing.anchor.fullQuote.isEmpty {
                            Text(Quotation.marked(editing.anchor.fullQuote)).font(.reading(16).italic()).foregroundStyle(Theme.ink).lineLimit(3)
                        }
                        // NASB95's words only: a book's or commentary's page is named by its reference.
                        if editing.anchor.isScripture {
                            Text(editing.anchor.takesWholeVerses(in: model.library) ? StudyBible.id : "Anchored to these exact words · \(StudyBible.id)")
                                .font(.caption2).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top])
                .padding(.bottom, 8)
                Rectangle().fill(Theme.rule).frame(height: 0.5)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if editing.anchor.isScripture, model.location != AppModel.Location(book: editing.anchor.book, chapter: editing.anchor.chapter) {
                            // The note stays open while you read on; this goes back to its words (and Back to where you were).
                            Button {
                                model.jump(to: AppModel.Location(book: editing.anchor.book, chapter: editing.anchor.chapter), toReader: false)
                                model.selection = AppModel.Selection(start: editing.anchor.start, end: editing.anchor.end,
                                                                     startOffset: editing.anchor.startOffset, endOffset: editing.anchor.endOffset)
                                model.revealToken += 1
                            } label: { Label("This note is on \(editing.anchor.reference): back to its words", systemImage: "arrow.uturn.backward") }
                            .font(.caption).buttonStyle(.borderless)
                        }
                        if model.selectedAnchor().map({ !$0.sameWords(editing.anchor) }) ?? false {
                            Label("Add to note (in the bar under the chapter) puts the selected verses here, with the highlights and ink on them, and the note shows at them too. Nothing goes in by itself.",
                                  systemImage: "text.badge.plus")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if editing.draftUID != nil {
                            Label("Change the words as you like; Accept adds them as your note, and the draft remembers you edited it.",
                                  systemImage: "sparkles")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        // Lane w1-navigation (S8): the words first; notebook and tags under them, in File in….
                        if let uid = editing.noteUID { EarlierVersionsButton(target: .init(kind: "note", item: uid)) }
                        // Drawing links show as short placeholders; their pictures are below.
                        if previewing {
                            NoteBody(text: editing.body, context: PassageLinks.context(of: editing.anchor), noteUID: editing.noteUID)
                                .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                        } else if !showMarkup {
                            // Formatting shown while typing (newcomer walkthrough, idea 44); the same text underneath.
                            LiveNoteEditor(text: $model.editorText, workflowAnswer: workflowAnswer(editing))
                        } else if #available(macOS 15, iOS 18, *) {
                            FormattingEditor(text: $model.editorText, workflowAnswer: workflowAnswer(editing))
                        } else {
                            TextEditor(text: $model.editorText)
                                .font(.body)
                                .frame(minHeight: 160)
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                        }
                        HStack {
                            Toggle("Preview", isOn: $previewing).toggleStyle(.button).font(.caption)
                                .help("How the note reads, with its bold, italic, highlight and drawings")
                            Toggle("Show markup", isOn: $showMarkup).toggleStyle(.button).font(.caption)
                                .help("Type with the ** * == markers as plain characters, as the note keeps them")
                        }
                        // The note's notebook and tags, below the words (lane w1-navigation, S8).
                        FilingRow()
                        // Kept until the note's pages can have changed (AppModel.notePages(_ editor:)).
                        let drawings = model.notePages(editing)
                        ForEach(Array(drawings.enumerated()), id: \.element.0) { index, page in
                            let uid = page.0
                            VStack(alignment: .leading, spacing: 4) {
                                Text("✎ drawing \(index + 1)").font(.caption2).foregroundStyle(.secondary)
                                if let data = page.1 {
                                    // A tap opens the drawing; on tape, it lifts the tape (DrawingTape).
                                    // The same page isn't painted again at each keystroke (`.equatable()`).
                                    DrawingPicture(data: data, tapped: { model.editDrawing(uid) }).equatable().frame(maxHeight: 240)
                                } else {
                                    DrawingArriving(uid: uid)
                                }
                                HStack {
                                    // Read it large beside the text, without the drawing box (HandwritingReader).
                                    if let note = editing.noteUID {
                                        Button("Read beside the text") { model.readHandwriting(note: note, index: index) }
                                            .help("Your handwriting large beside Scripture, to zoom and read; the note stays here")
                                    }
                                    Button("Edit drawing") { model.editDrawing(uid) }
                                    // As a PDF or picture to print or send (HandwritingExportSheet.swift).
                                    Button("Export…") { model.exportHandwriting(editing: editing, drawing: uid) }
                                        .help("Save or share this handwriting as Letter or A4 pages, one PDF page to zoom, or a picture")
                                    Button("Remove", role: .destructive) { model.removeDrawing(uid) }
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                // What search finds in it, and Correct… (idea 56).
                                HandwritingRow(drawingUID: uid)
                            }
                        }
                        // Its questions and prayers, typed and marked on its handwriting (QuestionViews.swift).
                        if let uid = editing.noteUID {
                            NoteAttachmentPanel(noteUID: uid, offersAttach: !editing.anchor.isNoPassage)
                            NoteQuestionsAndPrayers(note: uid)
                        }
                        // Words and dates from the study's lookup (one fetch per change), not a fetch per listed note.
                        let words = model.lookup().words
                        Color.clear.frame(height: 0)
                            .task(id: "\(editing.id)|\(model.revision)|\(editing.anchor.reference)|\(editing.anchor.startOffset)|\(editing.anchor.endOffset)") {
                                also = model.alsoOnVerse()
                            }
                            .task(id: "\(editing.id)|\(model.revision)|\(model.keptReadsEpoch)|\(editing.body)") {
                                await LatestSearch.run(after: .milliseconds(300), { await model.relatedNotesBuilt() }) { phase in
                                    if case .found(let value) = phase { related = value }
                                }
                            }
                        if !also.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(editing.anchor.isSermonPage ? "Also in this sermon" : "Also on \(also.count == 1 ? "this verse" : "these verses")").font(.caption.bold()).foregroundStyle(.secondary)
                                ForEach(also.prefix(6), id: \.uid) { other in
                                    Button { model.reveal(other) } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            // In a sermon, its other pages by title (the sermon is the same); else place and words.
                                            Text((other.anchor.isSermonPage && !other.title.isEmpty ? other.title : model.placeLine(other))
                                                 + " · \((words[other.uid]?.written ?? other.createdAt).formatted(date: .abbreviated, time: .omitted))")
                                                .font(.caption.bold()).foregroundStyle(ContentKind.note.color).lineLimit(1)
                                            NoteBody(text: words[other.uid]?.body ?? "", compact: true).font(.caption)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                        }
                        if !related.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Related notes").font(.caption.bold()).foregroundStyle(.secondary)
                                ForEach(related, id: \.note.uid) { entry in
                                    Button { model.reveal(entry.note) } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(model.placeLine(entry.note)).font(.caption.bold()).foregroundStyle(ContentKind.note.color).lineLimit(1)
                                            NoteBody(text: words[entry.note.uid]?.body ?? "", compact: true).font(.caption)
                                            Text("Shares " + entry.shared.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                        }
                        if let uid = editing.noteUID {
                            Button("Move to Trash", role: .destructive) { model.trash(uid) }
                                .buttonStyle(.borderless)
                                .font(.caption)

                        }
                    }
                    .padding(18)
                }
                // The actions stay put under the note (W1-36, lane ni-editor): outside the scrolling
                // words, so Save note doesn't move as the title, tags and words grow, and above the
                // iPhone's keyboard. One row where it fits; in the iPad's notes column, Draw, Prompt
                // and the status above Discard and Save, which broke "Save note" in two (2026-10-05).
                Rectangle().fill(Theme.rule).frame(height: 0.5)
                // One row where it fits; in the iPad's notes column, Draw, Prompt and the
                // status above Discard and Save, which broke "Save note" in two (2026-10-05).
                ViewThatFits(in: .horizontal) {
                    HStack {
                        noteTools
                        Spacer(minLength: 8)
                        discardButton(editing)
                        saveStatus(editing)
                        saveButton(editing)
                    }
                    VStack(spacing: 8) {
                        HStack {
                            noteTools
                            Spacer(minLength: 8)
                            saveStatus(editing)
                        }
                        HStack {
                            discardButton(editing)
                            Spacer(minLength: 8)
                            saveButton(editing)
                        }
                    }
                }
                .lineLimit(1)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("noteEditor.actions")
            }
            .onChange(of: workflowTypingRequest) { (_: StudyWorkflowTypingRequest?, request: StudyWorkflowTypingRequest?) in
                if let request, request.noteUID == editing.noteUID { previewing = false }
            }
            // Lane S2 step 2: the words saved by themselves 30 seconds after typing pauses (as typed,
            // a space at the end kept), and when the app goes to the background.
            .task(id: "\(editing.id)\u{1}\(editing.body)\u{1}\(editing.titleText)") {
                guard editing.isUnsaved else { return }
                try? await Task.sleep(for: .seconds(30 * DrawingSheet.autosaveScale))
                if Task.isCancelled { return }
                model.autosaveNote(id: editing.id)
            }
            .onChange(of: scenePhase) { _, now in if now == .background { model.autosaveNote() } }
            .disabled(!model.historyIsNow)
            .onAppear { focusIfNew() }
            .onChange(of: editing.workLineage) { focusIfNew() }
            .confirmationDialog(editing.noteUID == nil ? "Discard this new note?" : "Discard the changes to this note?",
                                isPresented: $confirmDiscard) {
                Button(editing.noteUID == nil ? "Discard note" : "Discard changes", role: .destructive) { model.discardChanges() }
            } message: {
                Text(editing.noteUID == nil ? "Its words won't be kept." : "The note goes back to its last saved words.")
            }
        }
    }
}

/// The note was changed on two devices before they synced. Both versions are kept; saving here
/// records the others as merged into this one.
/// The note's notebook (one, as in Logos) and tags. A new note keeps them until its first save.
struct FilingRow: View {
    @Environment(AppModel.self) private var model
    @State private var newTag = ""
    @State private var naming = false
    @State private var notebookName = ""
    /// File in…, open or folded, on this device (lane w1-navigation, S8): folded at first, under the words.
    @AppStorage("noteEditorFileInOpen", store: AppModel.viewDefaults) private var fileInOpen = false

    var body: some View {
        if let editing = model.editing {
            // From the study's lookups (one fetch per change), not five fetches at every keystroke
            // in the editor (lane speed-audit).
            let lookup = model.lookup()
            let notebooks = lookup.notebooks.map { (uid: $0.key, name: $0.value) }.sorted { ($0.name, $0.uid) < ($1.name, $1.uid) }
            let current = editing.noteUID.flatMap { uid in (model.attachmentLookup()?.notes[uid] ?? model.actions.note(uid))?.notebookUID } ?? editing.notebookUID
            let tags = editing.noteUID.map { uid in (lookup.tags[uid] ?? []).map(\.name) } ?? editing.tags
            let filedIn = current.flatMap { uid in notebooks.first { $0.uid == uid }?.name }
            let open = FileIn.isOpen(chosen: fileInOpen, pendingTags: TagEntry.names(in: newTag))
            VStack(alignment: .leading, spacing: 6) {
                // File in…, saying where the note is filed (lane w1-navigation, S8); held open while
                // tags are typed but not added.
                Button { withAnimation(.snappy(duration: 0.2)) { fileInOpen = !open } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(Theme.muted)
                        Image(systemName: current == nil ? "folder" : "folder.fill")
                            .font(.caption).foregroundStyle(current == nil ? Theme.muted : ContentKind.note.color)
                        Text(FileIn.label(notebook: filedIn, tags: tags))
                            .font(.caption).foregroundStyle(Theme.muted)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(FileIn.label(notebook: filedIn, tags: tags))
                .accessibilityValue(open ? "Open" : "Folded")
                .accessibilityIdentifier("noteEditor.fileIn")
                if open { fields(editing, notebooks: notebooks, current: current, tags: tags, lookup: lookup) }
            }
            .alert("New notebook", isPresented: $naming) {
                TextField("Name", text: $notebookName)
                Button("Create") { model.createNotebook(notebookName); notebookName = "" }
                Button("Cancel", role: .cancel) { notebookName = "" }
            }
        }
    }

    /// The notebook picker, New notebook… and the tags, inside File in….
    private func fields(_ editing: AppModel.Editing, notebooks: [(uid: String, name: String)], current: String?,
                        tags: [String], lookup: AppModel.Lookup) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Picker("Notebook", selection: Binding(get: { current ?? "" }, set: { model.setNotebook($0.isEmpty ? nil : $0) })) {
                        Text("No notebook").tag("")
                        ForEach(notebooks, id: \.uid) { Text($0.name).tag($0.uid) }
                    }
                    .fixedSize()
                    Button("New notebook…") { naming = true }.buttonStyle(.borderless).font(.caption)
                }
                // A new note isn't filed until it's saved: say where it will go, and its tags (W1-36).
                if editing.noteUID == nil {
                    Text(FilingRow.pending(notebook: current.flatMap { uid in notebooks.first { $0.uid == uid }?.name }, tags: tags))
                        .font(.caption2).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("noteEditor.filingPending")
                }
                // Tags (idea 7 of the newcomer walkthrough): each added one a chip with its ×, the
                // field with an Add button beside it (Return does the same), the study's other tags
                // a menu away, and words typed but not added yet said to be so.
                let pending = TagEntry.names(in: newTag)
                VStack(alignment: .leading, spacing: 4) {
                    if !tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(tags, id: \.self) { tag in
                                    Button { model.removeTag(tag) } label: { TagChip(name: tag) }
                                        .buttonStyle(.plain)
                                        .help("Remove #\(tag) from this note")
                                        .accessibilityLabel("Remove tag \(tag)")
                                }
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        TextField("Add tags, commas between", text: $newTag)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 260)
                            .onSubmit(addPending)
                        Button("Add", action: addPending)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(pending.isEmpty)
                            .help("Add these tags to the note (Return)")
                        let others = TagEntry.others(lookup.tagNames, on: tags)
                        if !others.isEmpty {
                            Menu {
                                ForEach(others, id: \.self) { name in Button("#" + name) { model.addTag(name) } }
                            } label: { Image(systemName: "tag") }
                            .fixedSize()
                            .help("Add one of your tags")
                            .accessibilityLabel("Add one of your tags")
                        }
                    }
                    .buttonStyle(.borderless)
                    if !pending.isEmpty {
                        Text("Not added yet: Return or Add puts " + pending.map { "#" + $0 }.joined(separator: ", ") + " on the note.")
                            .font(.caption2).foregroundStyle(ContentKind.today.color)
                    }
                }
                .id(model.revision)
            }
            .padding(.leading, 18)
    }

    /// Where a new note goes once saved: "Filed in Romans with #grace when saved" (W1-36).
    static func pending(notebook: String?, tags: [String]) -> String {
        let tagged = tags.isEmpty ? "" : " with " + tags.map { "#" + $0 }.joined(separator: ", ")
        return (notebook.map { "Filed in \($0)" } ?? "Not in a notebook") + tagged + " when saved"
    }

    /// The tags typed in the field, onto the note, and the field emptied.
    private func addPending() {
        for name in TagEntry.names(in: newTag) { model.addTag(name) }
        newTag = ""
    }
}

/// A tag on the note being written: its name and the × that takes it off.
struct TagChip: View {
    let name: String

    var body: some View {
        HStack(spacing: 4) {
            Text("#" + name)
            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
        }
        .font(.caption)
        .foregroundStyle(ContentKind.note.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(ContentKind.note.wash))
        .contentShape(Capsule())
    }
}

/// A notebook's introduction: your own words about the topic (the web app's notebook description).
struct NotebookIntroduction: View {
    @Environment(AppModel.self) private var model
    let notebook: Notebook
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !notebook.introduction.isEmpty { NoteBody(text: notebook.introduction).font(.callout) }
            Button(notebook.introduction.isEmpty ? "Write an introduction to this notebook" : "Edit introduction") {
                text = notebook.introduction
                editing = true
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(.horizontal, 12)
        .sheet(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Introduction to \(notebook.name)").font(.headline)
                TextEditor(text: $text).frame(minHeight: 180).scrollContentBackground(.hidden)
                    .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                HStack {
                    Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Save introduction") {
                        let value = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10000))
                        model.save {
                            notebook.introduction = value
                            notebook.updatedAt = .now
                            try model.context.save()
                        }
                        editing = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .sheetSize(minWidth: 420, minHeight: 300)
        }
    }
}

/// The name for a saved filter: a small sheet whose text starts fresh each time it opens.
struct FilterNamePrompt: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    let done: (String) -> Void

    init(initial: String, done: @escaping (String) -> Void) {
        _name = State(initialValue: initial)
        self.done = done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Save this filter").font(.headline)
            Text("Saved filters are kept with your study, and the web app and wol read them too.").font(.caption).foregroundStyle(.secondary)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding()
        .sheetSize(minWidth: 340)
    }

    private func save() {
        let text = name.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        done(text)
        dismiss()
    }
}

/// The note's text box with bold, italic and highlight for the selected words, written as the
/// portable `**bold**`, `*italic*` and `==highlight==` the web app uses.
@available(macOS 15, iOS 18, *)
struct FormattingEditor: View {
    @Binding var text: String
    var workflowAnswer: StudyWorkflowTypingRequest? = nil
    @State private var selection: TextSelection?
    @State private var nextWorkflowFocusAtEnd = false
    @State private var workflowEditGeneration = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { wrap("**") } label: { Image(systemName: "bold") }.accessibilityLabel("Bold").help("Bold the selected words")
                Button { wrap("*") } label: { Image(systemName: "italic") }.accessibilityLabel("Italic").help("Italicize the selected words")
                Button { wrap("==") } label: { Image(systemName: "highlighter") }.accessibilityLabel("Highlight").help("Highlight the selected words")
            }
            .buttonStyle(.borderless)
            TextEditor(text: workflowText, selection: $selection)
                .focused($focused)
                .accessibilityIdentifier("note-text")
                .font(.body)
                .frame(minHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
        }
        .onAppear { prepareWorkflowFocus(previous: nil) }
        .onChange(of: workflowAnswer) { (previous: StudyWorkflowTypingRequest?, _: StudyWorkflowTypingRequest?) in prepareWorkflowFocus(previous: previous) }
        .onChange(of: focused) { (_: Bool, now: Bool) in
            guard now, nextWorkflowFocusAtEnd else { return }
            nextWorkflowFocusAtEnd = false
            let answer = workflowAnswer
            let requestedText = text
            let requestedSelection = workflowSelectionRange
            let requestedGeneration = workflowEditGeneration
            DispatchQueue.main.async {
                guard focused, workflowAnswer == answer, LiveMarkup.same(text, requestedText),
                      workflowEditGeneration == requestedGeneration,
                      workflowSelectionRange == requestedSelection else { return }
                selection = TextSelection(range: text.endIndex..<text.endIndex)
            }
        }
    }

    private var workflowText: Binding<String> {
        Binding(get: { text }, set: { (words: String) in
            if !LiveMarkup.same(words, text) {
                workflowEditGeneration &+= 1
                nextWorkflowFocusAtEnd = false
            }
            text = words
        })
    }

    private var workflowSelectionRange: Range<String.Index>? {
        guard case .selection(let range)? = selection?.indices else { return nil }
        return range
    }

    private func prepareWorkflowFocus(previous: StudyWorkflowTypingRequest?) {
        let changedAnswer = previous?.noteUID != workflowAnswer?.noteUID
        let wantsFocus = workflowAnswer?.token != nil && previous?.token != workflowAnswer?.token
        if changedAnswer || wantsFocus {
            nextWorkflowFocusAtEnd = workflowAnswer != nil
            if workflowAnswer != nil { selection = TextSelection(range: text.endIndex..<text.endIndex) }
        }
        if wantsFocus {
            if focused { nextWorkflowFocusAtEnd = false }
            focused = true
        }
    }

    /// Wraps the selection in a marker (or takes it off when it's already there).
    private func wrap(_ marker: String) {
        guard case .selection(let range)? = selection?.indices, !range.isEmpty,
              range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else { return }
        let (updated, words) = NoteFormatting.toggled(text, range, marker)
        text = updated
        selection = TextSelection(range: words)
    }

}

/// The notes pane with a book showing: your notes on this page in reading order, then the rest
/// of your notes in the book. A note opens in the editor; its words are selected in the book.
struct BookPageNotes: View {
    @Environment(AppModel.self) private var model
    let session: BookSession
    let page: Reading.Page

    var body: some View {
        List {
            let here = model.notes(onPage: page)
            if let target = model.attachmentPlace(in: session) { NoteAttachmentHereButton(target: target) }
            Section(here.isEmpty ? "No notes on this page yet" : "On this page, in reading order") {
                ForEach(here, id: \.note.uid) { pair in
                    Button {
                        session.selection = AppModel.Selection(start: pair.anchor.start, end: pair.anchor.end,
                                                               startOffset: pair.anchor.startOffset, endOffset: pair.anchor.endOffset)
                        session.revealToken += 1
                        model.surface = session
                        model.open(pair.note)
                    } label: {
                        VStack(alignment: .leading) {
                            NoteAttachmentMark(note: pair.note, resource: page.id.book.resource, book: page.id.key, chapter: page.id.number)
                            NoteCard(note: pair.note)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if here.isEmpty {
                Text("Select words in the book, then Add note, Write by hand or a colour, as on the Bible.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            let elsewhere = model.notes(inBook: session.book).filter { note in !here.contains { $0.note.uid == note.uid } }
            if !elsewhere.isEmpty {
                Section("Elsewhere in \(session.info?.title ?? "this book") (\(elsewhere.count))") {
                    ForEach(elsewhere, id: \.uid) { note in
                        Button { model.reveal(note) } label: { NoteCard(note: note) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("Notes")
        .scrollContentBackground(.hidden)
    }
}
