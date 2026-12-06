import SwiftUI

// Today as the redesign lays it out (docs/redesign.md › "Today"; decision 80): Illuminated's
// calendar heading, where he left off, then "Read today" and "Practise and think" in balanced
// columns (TodayColumns, decision 191): one when the page is narrow (iPad portrait, a narrow
// window), two at a tile's width, three on a wide page. Every card has its
// kind's tile and edge (Theme.swift). The cards themselves are TodayView.swift's,
// TodayDevotional.swift's and these; the questions and prayers lists are QuestionViews.swift's
// TodayQuestions and TodayView.swift's LinesCard, each kept whole inside its card.

/// Today's page laid out at a width: the scroll view's (TodayView), or a render's (DebugScene+Daily).
struct TodayPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileFront) private var tileFront
    /// The width it has, its margins included.
    var width: CGFloat

    /// The side margins: the iPhone's usual 16, else the page's 28.
    static var margin: CGFloat { Device.isPhone ? 16 : 28 }
    /// Past this the page stops widening, so a line of the devotional stays readable.
    static let widest: CGFloat = 1280
    /// From these widths inside the margins, the cards stand in two and three columns.
    static let twoColumns: CGFloat = 720
    static let threeColumns: CGFloat = 1150

    static func columns(_ inner: CGFloat) -> Int { inner >= threeColumns ? 3 : inner >= twoColumns ? 2 : 1 }

    var body: some View {
        let inner = max(0, min(width, Self.widest) - 2 * Self.margin)
        VStack(alignment: .leading, spacing: 22) {
            // The chips are part of Read's section: Today opens (and Read jumps) with them on the
            // screen. Under the read anchor alone they opened under the iPhone's bar, where a tap
            // went to the bar (W1-41, 2026-11-01).
            VStack(alignment: .leading, spacing: 22) {
                TodayNavigationBar()
                // w1-frontdoor: the iPhone's Today's reading, Today's one full-size offer, and the
                // front door's line (FrontDoorViews.swift).
                TodayOfferSlot()
                top(inner)
            }
            .todayAnchor(.read)
            Rectangle().fill(Theme.rule).frame(height: 1)
            // Decision 191: the cards in order, down one column and on into the next, breaking
            // where the columns end closest together. Each title travels with the card under it.
            TodayColumns(columns: Self.columns(inner), front: tileFront) {
                VStack(alignment: .leading, spacing: 14) {
                    TodayColumnTitle("Read today")
                    DevotionalCard()
                }
                ReadingCard()
                // Not on the board: the devotional books in his vault, after the plan.
                DailyBooksCard()
                VStack(alignment: .leading, spacing: 14) {
                    TodayColumnTitle("Practise and think")
                    TodayStudyWorkflows()
                    MemoryCard()
                }
                DailyReviewCard().todayAnchor(.review)
                TodayQuestionsCard()
                PrayerHandCard().todayAnchor(.pray)
                TodayPrayerLinks()
                TodayPrayersCard()
                TodayActionsCard()
                // Not on the board: what he wrote on this day in other years.
                OnThisDayCard()
            }
            // How many columns, for the Today test (TodayNavigationUITests): which card starts the
            // second column moves with each day's devotional. Contain first, so the cards keep their own.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("today.columns.\(Self.columns(inner))")
        }
        // Exactly the width inside the margins: a card that asked for more once made the page
        // wider than the iPhone's screen, past both edges (docs/lanes/iphone-shell.md).
        .frame(width: inner, alignment: .leading)
        .padding(.horizontal, Self.margin)
        .padding(.vertical, Device.isPhone ? 12 : 24)
        .frame(maxWidth: .infinity)
    }

    /// The date with the journal's line under it (lane journal: one line, not a card in the
    /// columns), and beside them (or under them, narrower) where he left off.
    @ViewBuilder private func top(_ inner: CGFloat) -> some View {
        if inner >= 1000 {
            HStack(alignment: .bottom, spacing: 28) {
                VStack(alignment: .leading, spacing: 4) {
                    TodayCalendarHeading()
                    JournalTodayLine()
                }
                Spacer(minLength: 0)
                LeftOffCards(across: true).frame(maxWidth: 640)
            }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    TodayCalendarHeading()
                    JournalTodayLine()
                }
                LeftOffCards(across: inner >= 560)
            }
        }
    }
}

/// A column's title with a hairline running on after it: "Read today ————".
struct TodayColumnTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(Theme.zoneTitle).foregroundStyle(Theme.ink).fixedSize()
            Rectangle().fill(Theme.rule).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The heading as a calendar page: the day's number large in gold in the reading face, the
/// weekday in italic, the month and year in spaced capitals, and the line under them (the days
/// read this month, never a streak; the day of the plan; how many are waiting), from what the study has.
struct TodayCalendarHeading: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let words = heading
        HStack(alignment: .center, spacing: 16) {
            Text(words.day)
                .font(Theme.display(96))
                .foregroundStyle(ContentKind.today.color)
                .lineLimit(1)
                .fixedSize()
            VStack(alignment: .leading, spacing: 6) {
                Text(words.weekday).font(Theme.display(38).italic()).foregroundStyle(Theme.ink).lineLimit(1)
                Text(words.monthYear).font(Theme.display(14).weight(.semibold)).tracking(3).foregroundStyle(Theme.muted)
                if !words.line.isEmpty { line(words) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var heading: TodayHeading {
        model.pulse.todaySummary.snapshot.heading ?? TodayHeading.make(today: model.today, daysRead: 0, plan: nil, waiting: 0)
    }

    private func line(_ words: TodayHeading) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(words.line.enumerated()), id: \.offset) { i, part in
                if i > 0 { Text("·").foregroundStyle(Theme.faint) }
                // The days read first, in ink; the rest quieter.
                Text(part)
                    .fontWeight(i == 0 && words.daysRead != nil ? .semibold : .regular)
                    .foregroundStyle(i == 0 && words.daysRead != nil ? Theme.ink : Theme.muted)
            }
        }
        .font(.callout)
        .padding(.top, 2)
    }
}

/// A place to go back to, as a "Where you left off" card shows it.
struct LeftOff: Identifiable {
    var id: String
    var kind: ContentKind
    var symbol: String
    var title: String
    var detail: String
    /// The title in the reading face (a chapter of the Bible).
    var serif = false
    var open: () -> Void
}

/// Where you left off: up to three cards, from what the app already keeps: the chapter in the
/// reader (its verse and its notes), the sermon you're in or wrote in last, the book you're
/// reading. The first has a go arrow.
struct LeftOffCards: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileFront) private var tileFront
    @State private var hiddenPlaces = KeptWhileHidden<[LeftOff]>()
    /// In a row (a wide page), else one under another.
    var across: Bool

    var body: some View {
        let items = hiddenPlaces.value(front: tileFront) { places }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Where you left off", systemImage: "clock")
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
                if across {
                    HStack(alignment: .top, spacing: 12) { cards(items) }
                } else {
                    VStack(alignment: .leading, spacing: 8) { cards(items) }
                }
            }
        }
    }

    private func cards(_ items: [LeftOff]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
            LeftOffCard(item: item, go: i == 0)
        }
    }

    private var places: [LeftOff] {
        _ = model.revision
        var found: [LeftOff] = []
        if model.chapter != nil {
            let notes = model.scriptureNotes(book: model.location.book, chapter: model.location.chapter).count
            var parts: [String] = []
            if let verse = model.selection?.start ?? model.readingVerse { parts.append("at verse \(verse)") }
            if notes > 0 { parts.append(notes == 1 ? "1 note" : "\(notes) notes") }
            found.append(LeftOff(id: "bible", kind: .reading, symbol: "book.pages", title: "\(model.location.book) \(model.location.chapter)",
                                 detail: parts.isEmpty ? "In the reader" : parts.joined(separator: " · "), serif: true) {
                model.jump(to: model.location)
            })
        }
        let sermons = model.sermonCards()
        let inSermon = model.sermonUID.flatMap { uid in sermons.first { $0.id == uid } }
        let latest = sermons.max { $0.updatedAt < $1.updatedAt }
        if let card = inSermon ?? latest {
            let day = RailWords.shortDay(card.day, today: model.today)
            found.append(LeftOff(id: "sermon", kind: .sermon, symbol: ContentKind.sermon.symbol, title: card.title,
                                 detail: ["Sermon notes", day].compactMap { $0 }.joined(separator: " · ")) {
                model.openSermon(card.id)
            })
        }
        if let place = model.readingPlaces().first, let id = Reading.BookID(resource: place.uid), let info = model.shelf.info(id) {
            // A sermon source's place: the sermon he's on, in its own tab (lane sermon-items).
            let sermon = model.placeSermon(place) != nil
            let titles = model.placeTitles(place)
            found.append(LeftOff(id: "book", kind: .book, symbol: sermon ? ContentKind.sermon.symbol : ContentKind.reading.symbol,
                                 title: Reading.short(titles?.title ?? info.title, 32),
                                 detail: sermon ? titles?.detail ?? "" : (place.title.isEmpty ? info.author : place.title)) {
                model.continueReading(place)
            })
        }
        return found
    }
}

/// One place to go back to: its mark on a tile of its kind's wash, the name, where in it, and on
/// the first a go arrow in the accent.
struct LeftOffCard: View {
    let item: LeftOff
    var go = false

    var body: some View {
        Button(action: item.open) {
            HStack(spacing: 12) {
                Image(systemName: item.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(item.kind.color)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(item.kind.wash))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(item.serif ? Theme.display(19) : Theme.cardTitle)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Text(item.detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                if go {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Theme.accent))
                        .accessibilityHidden(true)
                }
            }
            .studyCard(item.kind, padding: 12)
            // A rectangle, not the card's rounded shape: on the iPad a rounded rectangle's content
            // shape misplaces touches on its middle line (PillButtonStyle, 2026-10-12).
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

/// A Today card's head: its kind's tile, its name in the kind's colour, what it holds, and what
/// it offers at the end ("Practise").
struct TodayCardHeader<Trailing: View>: View {
    var title: String
    var kind: ContentKind
    var detail: String?
    var trailing: Trailing

    init(_ title: String, kind: ContentKind, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.kind = kind
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            KindTile(kind: kind)
            Text(title).font(Theme.zoneTitle).foregroundStyle(kind.color).lineLimit(1)
            if let detail, !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension TodayCardHeader where Trailing == EmptyView {
    init(_ title: String, kind: ContentKind, detail: String? = nil) {
        self.init(title, kind: kind, detail: detail) { EmptyView() }
    }
}

/// Today's readings as a ring: how many are ticked ("2/4").
struct TodayRing: View {
    let done: Int
    let total: Int

    var body: some View {
        ZStack {
            Circle().stroke(Theme.rule, lineWidth: 3)
            Circle()
                .trim(from: 0, to: total > 0 ? CGFloat(done) / CGFloat(total) : 0)
                .stroke(ContentKind.reading.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(done)/\(total)").font(Theme.small.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .frame(width: 38, height: 38)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) of \(total) read today")
        .help("\(done) of today’s \(total) readings")
    }
}

/// Daily Review in a card: a few of his own notes and highlights each day, one at a time (the
/// rest of today's on request), each with Keep, Sooner, Much later and Not again, and Undo for
/// the last.
struct DailyReviewCard: View {
    @Environment(AppModel.self) private var model
    @State private var more = 0
    @State private var undo: (card: StudyActions.ReviewCard, snapshot: StudyActions.ReviewSnapshot, label: String)?
    @State private var showingAll = false

    var body: some View {
        let queue = model.pulse.todaySummary.snapshot.queues[more] ?? (cards: [], waiting: 0, reviewedToday: 0)
        let _ = model.revision
        VStack(alignment: .leading, spacing: 12) {
            TodayCardHeader("Daily review", kind: .note,
                            detail: (queue.reviewedToday > 0 ? "\(queue.reviewedToday) reviewed today · " : "") + "\(queue.waiting) waiting")
            Text("A few of your own notes and highlights each day, so what you wrote years ago keeps speaking. Keep spaces a card further out each time.")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let undo { undoBar(undo.label) }
            if queue.cards.isEmpty { done(waiting: queue.waiting, reviewed: queue.reviewedToday) }
            if let first = queue.cards.first { ReviewCardView(card: first) { act(first, $0) } }
            if queue.cards.count > 1 {
                if showingAll {
                    ForEach(queue.cards.dropFirst()) { card in ReviewCardView(card: card) { act(card, $0) } }
                }
                Button(showingAll ? "One at a time" : "\(queue.cards.count - 1) more today") { showingAll.toggle() }
                    .buttonStyle(.pill(.note, compact: true))
            }
        }
        .studyCard(.note, padding: 14)
        .frontTask(id: "\(model.revision)/\(model.today)/\(more)") { model.loadTodaySummary(more: more) }
    }

    private func undoBar(_ label: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.callout).foregroundStyle(Theme.ink)
            Spacer(minLength: 4)
            Button("Undo") {
                if let undo { model.save { try model.actions.undoReview(undo.card, to: undo.snapshot) } }
                undo = nil
            }
            .buttonStyle(.pill)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.accentWash))
    }

    private func done(waiting: Int, reviewed: Int) -> some View {
        let nothing = waiting == 0 && reviewed == 0
        return VStack(spacing: 6) {
            Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(Theme.accent)
            Text(nothing ? "Nothing to review yet" : "Done for today").font(Theme.cardTitle).foregroundStyle(Theme.ink)
            Text(nothing ? "Your notes and highlights start coming back here once you’ve written some."
                 : "\(reviewed) reviewed. Cards you kept come back when they’re due.")
                .font(.callout)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            if waiting > 0 {
                Button("Review \(min(Daily.dailyCards, waiting)) more") { more += 1 }.buttonStyle(.pill)
            }
            // Your own writing in Obsidian, brought in, gives Daily Review something to bring back.
            let vaultWaiting = waiting == 0 ? model.vaultWaiting : 0
            if vaultWaiting > 0 {
                Button("Bring in your notes from Obsidian (\(vaultWaiting))") { model.importingVault = true }
                    .buttonStyle(.prominentPill)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .strokeBorder(Theme.rule, style: StrokeStyle(lineWidth: 1, dash: [4])))
    }

    private func act(_ card: StudyActions.ReviewCard, _ action: String) {
        do {
            let result = try model.actions.review(card, action: action, today: model.today)
            let label = ["keep": "Kept", "sooner": "Coming back sooner", "later": "Coming back much later", "retire": "Won’t come back in review"][action] ?? ""
            undo = (card, result.snapshot, label + (action == "retire" ? "" : ", back \(Day.describe(result.dueOn, from: model.today))") + ".")
            model.changed()
        } catch { model.report(error) }
    }
}

/// What he wrote on this day in other years.
struct OnThisDayCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.revision
        let found = model.pulse.todaySummary.snapshot.anniversaries
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                TodayCardHeader("On this day", kind: .note, detail: "\(found.count)")
                ForEach(found, id: \.card.id) { entry in
                    Button { open(entry.card) } label: { row(entry.card, yearsAgo: entry.yearsAgo) }
                        .buttonStyle(.plain)
                }
            }
            .studyCard(.note, padding: 14)
        }
    }

    private func row(_ card: StudyActions.ReviewCard, yearsAgo: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text((yearsAgo == 1 ? "A year ago" : "\(yearsAgo) years ago") + " · \(model.heading(card.anchor))")
                .font(Theme.small.weight(.semibold))
                .foregroundStyle(ContentKind.note.color)
            if !card.anchor.quote.isEmpty {
                Text(Quotation.marked(card.anchor.quote)).font(.reading(14)).foregroundStyle(Theme.ink).lineLimit(2)
            }
            if let note = card.note { NoteBody(text: model.actions.body(note), compact: true).font(.callout) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.sheet))
        .contentShape(Rectangle())
    }

    private func open(_ card: StudyActions.ReviewCard) {
        model.showingToday = false
        if let note = card.note { model.reveal(note) } else if let mark = card.mark {
            model.show(PassageRef(book: mark.book, chapter: mark.chapter, verse: mark.start, endVerse: mark.end == mark.start ? nil : mark.end))
        }
    }
}

/// Today's open questions in a card: the list is QuestionViews.swift's TodayQuestions (its own
/// heading and rows, kept whole), here with the questions' tile and edge.
struct TodayQuestionsCard: View {
    var body: some View {
        TodayQuestions()
            .padding(.leading, 36)
            .overlay(alignment: .topLeading) { KindTile(kind: .question) }
            .studyCard(.question, padding: 14)
    }
}

/// Today's prayers in a card: the list is TodayView.swift's LinesCard (its own heading and rows,
/// kept whole), here with the prayers' tile and edge.
struct TodayPrayersCard: View {
    var body: some View {
        LinesCard()
            .padding(.leading, 36)
            .overlay(alignment: .topLeading) { KindTile(kind: .prayer) }
            .studyCard(.prayer, padding: 14)
    }
}

/// Today's actions in a card (decision 81): QuestionViews.swift's TodayActions, with the actions'
/// tile and edge.
struct TodayActionsCard: View {
    var body: some View {
        TodayActions()
            .padding(.leading, 36)
            .overlay(alignment: .topLeading) { KindTile(kind: .action) }
            .studyCard(.action, padding: 14)
    }
}

/// Where each of Today's chip sections starts on its page, in the page's own coordinates, so a chip
/// can bring its section up (TodayView, W1-41).
struct TodayAnchorTops: PreferenceKey {
    static let space = "today.page"
    static let defaultValue: [TodayAnchor: CGFloat] = [:]
    static func reduce(value: inout [TodayAnchor: CGFloat], nextValue: () -> [TodayAnchor: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// A section a Today chip jumps to: its id for the proxy, and its top for TodayAnchorTops.
    func todayAnchor(_ anchor: TodayAnchor) -> some View {
        id(anchor).background {
            GeometryReader { geometry in
                Color.clear.preference(key: TodayAnchorTops.self,
                                       value: [anchor: geometry.frame(in: .named(TodayAnchorTops.space)).minY])
            }
        }
    }
}
