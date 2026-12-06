import SwiftUI

// The sermon page as the redesign draws it (docs/redesign.md › "The iPad in church"; decision 80):
// The Study's sermon header (a microphone tile, the title in the reading face, the passage as a
// chip, the speaker and the day, End sermon) and the sermon's tabs (Text, Points, Questions,
// Prayer) over Lectern's notebook. Shared by the sermon's page in the notes column
// (SermonPage.swift) and the drawing box on a sermon's page (DrawingSheet.swift); the logic under
// them is Model/SermonTabs.swift.

// MARK: The tabs

/// The sermon's tabs: Text, Points, Questions and Prayer, with their counts, in a quiet track with
/// the chosen one raised. `selected` nil: none chosen (the drawing box, where the page is what
/// shows until a tab is asked for).
struct SermonTabBar: View {
    @Environment(AppModel.self) private var model
    let sermonUID: String
    let selected: SermonTab?
    var compact = false
    /// Fits the width it's given (the drawing box, 420 points beside the chapter): the bar as
    /// `compact` asks, else compact, else compact and scrolling sideways. Counts on most tabs
    /// (Questions, Prayer and Actions since 0.65.0) made it wider than a narrow box, and it drew
    /// past the box's edges (2026-10-12). Otherwise the bar is always its own width.
    var fits = false
    let choose: (SermonTab) -> Void
    @State private var counts = SermonTabCounts()

    var body: some View {
        bar
            // Counted after each change, off the body's way (the questions read the flags).
            .task(id: "\(sermonUID) \(model.revision)") {
                if let sermon = model.actions.sermon(sermonUID) { counts = model.actions.sermonTabCounts(sermon) }
            }
    }

    /// The one bar's counts in each choice, so each is measured with the counts it would show (a
    /// bar of its own in each would count only once shown, and fit, then not).
    @ViewBuilder private var bar: some View {
        if fits {
            ViewThatFits(in: .horizontal) {
                track(compact: compact)
                track(compact: true)
                ScrollView(.horizontal, showsIndicators: false) { track(compact: true) }
            }
        } else {
            track(compact: compact)
        }
    }

    private func track(compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(SermonTab.allCases) { tab in
                Button { choose(tab) } label: { face(tab, chosen: selected == tab, compact: compact) }
                    .buttonStyle(.plain)
                    .help(tab.about(journal: JournalDays.isJournal(sermonUID)))  // lane journal: a day's page is no sermon
                    .accessibilityLabel(label(tab))
                    .accessibilityAddTraits(selected == tab ? .isSelected : [])
                    .accessibilityIdentifier("sermonTab \(tab.rawValue)")
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius + 3, style: .continuous).fill(Theme.rule.opacity(0.55)))
        .fixedSize()
    }

    private func face(_ tab: SermonTab, chosen: Bool, compact: Bool) -> some View {
        HStack(spacing: 5) {
            Text(tab.name)
                .font((compact ? Theme.small : Theme.label).weight(chosen ? .semibold : .medium))
                .foregroundStyle(chosen ? ContentKind.sermon.color : Theme.muted)
            if let n = counts.count(tab), n > 0 { CountBadge(count: n, kind: .sermon, waiting: chosen) }
        }
        .lineLimit(1)
        .padding(.horizontal, compact ? 9 : 14)
        .frame(height: compact ? 26 : 30)
        .background {
            if chosen {
                RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .fill(Theme.card)
                    .shadow(color: Color.black.opacity(0.08), radius: 1.5, y: 0.5)
            }
        }
        .contentShape(Rectangle())
    }

    private func label(_ tab: SermonTab) -> String {
        guard let n = counts.count(tab), n > 0 else { return tab.name }
        return "\(tab.name), \(n)"
    }
}

// MARK: The header's pieces

/// End sermon, the header's one main action: what's written is kept, and the sermon is done with,
/// so the Sermon button starts the next one (AppModel.endSermon).
struct EndSermonButton: View {
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold))
                Text(compact ? "End" : "End sermon")
            }
        }
        .buttonStyle(.prominentPill)
        .fixedSize()
        .help("End the sermon: what you wrote is saved and kept under Sermons I heard, and Sermon starts the next one")
        .accessibilityLabel("End sermon")
        .accessibilityIdentifier("endSermon")
    }
}

/// A sermon page's one Done in the drawing box, with End sermon in the menu joined to it (lane w1-launch-sermon,
/// S12): the head's End sermon pill moved here. Two controls side by side, never a long press: Done (`saveAndClose`,
/// drawn by the box) and this chevron (`doneMenu`), whose item is End sermon (`endSermon`). The sermon page's own
/// header keeps `EndSermonButton`, the one place to end a sermon while its box is closed.
struct SermonDoneMenu: View {
    let endSermon: () -> Void

    var body: some View {
        Menu {
            Button(action: endSermon) {
                Label {
                    Text("End sermon")
                    Text("Kept under Sermons I heard")
                } icon: {
                    Image(systemName: "stop.fill")
                }
            }
            .accessibilityIdentifier("endSermon")
        } label: {
            Image(systemName: "chevron.down")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .fixedSize()
        .help("End the sermon: what you wrote is kept under Sermons I heard, and Sermon starts the next one")
        .accessibilityLabel("End sermon options")
        .accessibilityHint("Holds End sermon")
        .accessibilityIdentifier("doneMenu")
    }
}

/// Back to writing (lane sermon-passages, issue 7): the drawing box on the sermon's capture page
/// written in last, as it was left (AppModel.resumeSermonCapture), whatever the sermon's day; Write
/// by hand while its capture has no handwriting yet. The sermon page's first action, where the
/// sidebar's row and Sermons I heard open it.
struct BackToWritingButton: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    /// "Write" alone, where the notes column is narrow.
    var compact = false

    var body: some View {
        let back = model.canContinueWriting(sermon), off = sermon.deletedAt != nil
        Button { model.writeInSermonHere(sermon) } label: {
            HStack(spacing: 6) {
                Image(systemName: "pencil.tip")
                Text(compact ? "Write" : back ? "Back to writing" : "Write by hand")
            }
        }
        .buttonStyle(.pill(.sermon))
        .fixedSize()
        // The pill style draws no disabled look of its own.
        .opacity(off ? 0.45 : 1)
        .disabled(sermon.deletedAt != nil)
        .help(back ? "Back to writing by hand, on the page where you left off" : "Write by hand in this sermon")
        .accessibilityLabel(back ? "Back to writing" : "Write by hand")
        .accessibilityIdentifier("sermonPageBackToWriting")
    }
}

/// A sermon's main passage as the header's chip: a tap goes there (Back returns), its verses chosen.
struct SermonPassageChip: View {
    @Environment(AppModel.self) private var model
    let passage: PassageRef

    var body: some View {
        let reading = model.isReading(passage)
        Button { model.show(passage) } label: {
            HStack(spacing: 5) {
                Image(systemName: reading ? "house.fill" : "house").font(.system(size: 11, weight: .semibold))
                Text(passage.formatted)
            }
            .font(Theme.small.weight(.semibold))
            .foregroundStyle(ContentKind.sermon.color)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(ContentKind.sermon.wash))
            .overlay(Capsule().strokeBorder(ContentKind.sermon.color.opacity(reading ? 0.45 : 0.2), lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Open \(passage.formatted) in the reader (Back returns)")
        .accessibilityLabel("Main passage, \(passage.formatted)")
        .accessibilityValue(reading ? "Reading now" : "")
        .accessibilityIdentifier("sermonPageMainPassage")
    }
}

/// The sermon's page's head in the notes column (SermonPage.swift): the microphone tile, the title
/// in the reading face, the speaker and the day (the day a text of its own, the page's first
/// words to find it by), the main passage as a chip; then Back to writing and End sermon for
/// today's sermon (else the close button), the handwriting's export and the shelf.
struct SermonPageHeader: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession

    var body: some View {
        let today = model.todaysSermon?.uid == sermon.uid
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                KindTile(kind: .sermon, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(sermon.displayTitle)
                        .font(Theme.display(24))
                        .foregroundStyle(sermon.title.isEmpty ? Theme.muted : Theme.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    who
                }
                Spacer(minLength: 0)
            }
            if sermon.mainPassage != nil || today {
                HStack(spacing: 8) {
                    if let main = sermon.mainPassage { SermonPassageChip(passage: main) }
                    Spacer(minLength: 0)
                }
            }
            // As much as fits the column: the full names, then short ones, then the tools on a row
            // of their own (Back to writing beside End sermon was wider than the iPad's notes column).
            ViewThatFits(in: .horizontal) {
                actions(today: today, compact: false)
                actions(today: today, compact: true)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        BackToWritingButton(sermon: sermon, compact: true)
                        if today { EndSermonButton(compact: true) { model.endSermon() } } else { ended }
                    }
                    HStack {
                        Spacer(minLength: 0)
                        tools(closes: !today)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func actions(today: Bool, compact: Bool) -> some View {
        HStack(spacing: 12) {
            BackToWritingButton(sermon: sermon, compact: compact)
            if today { EndSermonButton(compact: compact) { model.endSermon() } } else { ended }
            Spacer(minLength: 0)
            tools(closes: !today)
        }
    }

    /// Where End sermon stands while it runs: "Ended" once it doesn't (ended here, or dated before
    /// today; a sermon dated ahead isn't ended), so its page never looks like the one being heard (W1-48, lane
    /// ni-ink). Both devices work it out the same way from the sermon's day and writing.
    @ViewBuilder private var ended: some View {
        if model.sermonEnded(sermon.uid) || (sermon.heldOn.map { $0 < model.today } ?? false) {
            Label("Ended", systemImage: "checkmark.circle")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .fixedSize()
                .help("This sermon has ended; its pages are kept. Back to writing still adds to them.")
                .accessibilityIdentifier("sermonEnded")
        }
    }

    /// The speaker and the day, on one line where they fit.
    private var who: some View {
        let day = SermonRecord.dayLabel(sermon.heldOn, long: true)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                if !sermon.speaker.isEmpty {
                    Text(sermon.speaker)
                    Text("·")
                }
                Text(day ?? "Sermon · no day given")
            }
            .lineLimit(1)
            .fixedSize()
            VStack(alignment: .leading, spacing: 1) {
                if !sermon.speaker.isEmpty { Text(sermon.speaker).lineLimit(1) }
                Text(day ?? "Sermon · no day given").lineLimit(1)
            }
        }
        .font(Theme.small)
        .foregroundStyle(Theme.muted)
    }

    private func tools(closes: Bool) -> some View {
        HStack(spacing: 14) {
            // Every page's handwriting as a PDF or picture, to print or send (HandwritingExportSheet.swift).
            Button { model.exportHandwriting(sermon) } label: { Image(systemName: "square.and.arrow.up") }
                .help("Export this sermon’s handwriting: Letter or A4 pages, one PDF page to zoom, or a picture")
                .accessibilityLabel("Export the sermon’s handwriting")
            Button { model.browsingSermons = true } label: { Image(systemName: "list.bullet") }
                .help("Sermons I heard")
                .accessibilityLabel("All the sermons you heard")
            if closes {
                Button { model.closeSermon() } label: { Image(systemName: "xmark") }
                    .help("Close this sermon (it's kept; find it again under Sermons I heard)")
                    .accessibilityLabel("Close the sermon")
            }
        }
        // Each control in this List row owns its tap; automatic row buttons can also
        // run the neighbouring Close action when opening the shelf.
        .buttonStyle(.plain)
        .foregroundStyle(Theme.muted)
    }
}

// MARK: The tabs' pages

/// The sermon's main points (idea 28): each numbered in its part, its words in the reading face,
/// with "Main point" to type another. On the
/// sermon's page a point opens in the editor; in the drawing box, whose page stays open, the list
/// is only to read.
struct SermonPointsPanel: View {
    @Environment(AppModel.self) private var model
    let sermonUID: String
    var opens = true
    @State private var prompt: PromptRequest?

    var body: some View {
        let _ = model.revision
        let sermon = model.actions.sermon(sermonUID)
        let items = sermon.map { model.actions.items(in: $0) } ?? []
        let numbers = SermonRecord.pointNumbers(items)
        let points = items.filter { $0.kind == "point" }
        let words = model.lookup().words
        VStack(alignment: .leading, spacing: 10) {
            if points.isEmpty {
                // In the box's drawer, one line (w1-launch-sermon, SermonTab.drawerHint).
                Text(opens ? "No main points yet. Add each as it's preached: it's numbered, and what you write after it sits under it." : SermonTab.points.drawerHint(journal: JournalDays.isJournal(sermonUID)))
                    .font(Theme.small).foregroundStyle(Theme.muted)
                    .lineLimit(opens ? nil : 1)
                    .fixedSize(horizontal: false, vertical: opens)
            }
            ForEach(points, id: \.note.uid) { item in
                pointRow(item, number: numbers[item.note.uid], text: words[item.note.uid]?.body ?? "")
            }
            if let sermon, sermon.deletedAt == nil {
                Button { ask(sermon) } label: { Label("Main point", systemImage: "plus") }
                    .buttonStyle(.pill(.sermon, compact: true))
                    .help("Type a main point: numbered in the outline")
                    .accessibilityIdentifier("sermonTabAddPoint")
            }
        }
        .sheet(item: $prompt) { p in
            TextPrompt(title: p.title, detail: p.detail, placeholder: p.placeholder, action: p.action, text: p.initial, done: p.done)
        }
    }

    private func pointRow(_ item: SermonItem, number: Int?, text: String) -> some View {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number.map { "\($0)." } ?? "•")
                .font(Theme.display(17))
                .foregroundStyle(ContentKind.sermon.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(NoteBody.formatted(words)).font(Theme.display(17)).foregroundStyle(Theme.ink)
                if item.part != "capture" {
                    Text(SermonRecord.partNames[item.part] ?? item.part).font(Theme.small).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { if opens { model.reveal(item.note) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(opens ? .isButton : [])
    }

    /// A main point, typed: saved at once as a page of its own, in the sermon's capture.
    private func ask(_ sermon: SermonSession) {
        prompt = PromptRequest(title: "A main point", detail: "Numbered in the outline, what you write after it sits under it.",
                               placeholder: "God's love holds", action: "Add") { text in
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return }
            if model.save({ try model.actions.addPage(to: sermon, body: words, part: "capture", kind: "point", notebookUID: model.filingNotebookUID) }) {
                model.message = "Main point added"
            }
        }
    }
}

/// The sermon's typed words, page by page (the Mac drawing box's Text tab: the iPad's box types this
/// page's words there instead). Points are the Points tab's; handwriting is the page itself.
struct SermonTextPanel: View {
    @Environment(AppModel.self) private var model
    let sermonUID: String

    private struct Typed: Identifiable {
        let id: String
        let part: String
        let text: String
    }

    var body: some View {
        let _ = model.revision
        let items = model.actions.sermon(sermonUID).map { model.actions.items(in: $0) } ?? []
        let words = model.lookup().words
        let typed = items.compactMap { item -> Typed? in
            guard item.kind != "point" else { return nil }
            let text = DrawingFormat.typedWords(of: words[item.note.uid]?.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Typed(id: item.note.uid, part: SermonRecord.partNames[item.part] ?? item.part, text: text)
        }
        VStack(alignment: .leading, spacing: 12) {
            if typed.isEmpty {
                Text(JournalDays.isJournal(sermonUID) ? SermonTab.text.drawerHint(journal: true)
                     : "Nothing typed in this sermon yet: its words typed on any device, and pages typed afterwards, show here.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(typed) { t in
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.part).font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.sermon.color)
                    Text(NoteBody.formatted(t.text)).font(.callout).foregroundStyle(Theme.ink).lineLimit(8)
                }
            }
        }
    }
}

// MARK: The passage beside the box (iPad)

/// Over the chapter beside the drawing box (DrawingBeside.swift): the sermon's passage while a page
/// of it is being written, nothing otherwise. A view of its own, so the note's words changing as
/// they're typed redraw this alone, not the panes around it.
struct SermonBesideSlot: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.showingToday, let sermon = model.sermon(writing: model.editing) {
            SermonBesideHeader(sermon: sermon)
        }
    }
}

/// Over the chapter beside the drawing box on a sermon's page (the redesign's passage on the left):
/// the sermon's passage as a chip ("Main passage", filled while it's read; a tap goes back there
/// with its verses chosen, wherever the reading went) and the verses of the chapter in view the
/// sermon cited, so its verses are marked where they're read.
struct SermonBesideHeader: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession

    var body: some View {
        let chips = model.sermonStrip(sermon)
        let main = chips.first { $0.isMain }
        let here = citedHere(chips.filter { !$0.isMain })
        if main != nil || !here.isEmpty {
            HStack(spacing: 10) {
                if let main {
                    Button { model.show(main.passage) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: main.reading ? "house.fill" : "house").font(.system(size: 11, weight: .semibold))
                            Text("Main passage")
                            Text(main.label).foregroundStyle(ContentKind.sermon.color.opacity(0.75))
                        }
                        .font(Theme.small.weight(.semibold))
                        .foregroundStyle(ContentKind.sermon.color)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(ContentKind.sermon.wash))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Back to the sermon's main passage, \(main.label), wherever the reading went")
                    .accessibilityLabel("Main passage, \(main.label)")
                    .accessibilityValue(main.reading ? "Reading now" : "")
                }
                Spacer(minLength: 4)
                if !here.isEmpty {
                    HStack(spacing: 5) {
                        Circle().fill(ContentKind.sermon.color).frame(width: 6, height: 6)
                        Text("cited here: " + here.joined(separator: ", "))
                    }
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.page)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
        }
    }

    /// The cited passages in the chapter being read, by their verses ("31", "35–37"), or "the
    /// chapter" for one cited whole.
    private func citedHere(_ chips: [SermonStripChip]) -> [String] {
        let book = model.location.book, chapter = model.location.chapter
        return chips.compactMap { c in
            let p = c.passage
            let last = max(p.chapter, p.endChapter ?? p.chapter)
            guard p.book == book, p.chapter <= chapter, chapter <= last else { return nil }
            guard p.chapter == chapter, let verse = p.verse else { return "the chapter" }
            if let end = p.endVerse, p.endChapter == nil, end != verse { return "\(verse)–\(end)" }
            return "\(verse)"
        }
    }
}
