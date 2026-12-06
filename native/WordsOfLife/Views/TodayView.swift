import SwiftUI

/// The web app's Today page, natively: Daily Review and On this day, reading (plans, the log, the
/// whole-Bible map), Scripture memory, open questions and prayers. Laid out as the redesign's
/// calendar page (TodayPage.swift) on the window's colour, its cards on `Theme.card`.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    /// Where each chip's section starts on the page (TodayAnchorTops), for the jump.
    @State private var tops: [TodayAnchor: CGFloat] = [:]
    @State private var position = ScrollPosition(edge: .top)
    #endif
    var body: some View {
        // Choose columns from the space the parent offers. Measuring the scroll view's
        // content and feeding that width back into its layout can alternate forever
        // between one and two columns on an iPad with a wide reader column.
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    // Not until it has a width: at launch on the iPhone it was laid out at zero width
                    // first, every card at its narrowest and the page some 12,000 points tall, and
                    // its sections' tops came from that page (W1-41, 2026-11-01).
                    if geometry.size.width > 0 {
                        TodayPage(width: geometry.size.width).frame(width: geometry.size.width)
                            .coordinateSpace(.named(TodayAnchorTops.space))
                    }
                }
                #if os(iOS)
                .onPreferenceChange(TodayAnchorTops.self) { tops = $0 }
                // On the iPhone (iOS 27) the proxy's scrollTo left the page where it was for Pray
                // and Review, why isn't known (W1-41, 2026-11-01). The page goes to the point each
                // section reported instead.
                .scrollPosition($position)
                .onChange(of: model.todayScrollRequest) { jump() }
                .onAppear { jump() }
                #else
                .onChange(of: model.todayScrollRequest) { proxy.scrollTo(model.todayAnchor, anchor: .top) }
                .onAppear { proxy.scrollTo(model.todayAnchor, anchor: .top) }
                #endif
            }
        }
        .background(Theme.deskStyle)
        .navigationTitle("Today")
        .task(id: "\(model.revision)/\(model.today)") { model.loadTodaySummary() }
        // Back to the reader is the Bible's tab (decision 118: no toolbar row), and Notes beside
        // Today says where it left off with a Back to … (TodaySideContext). An overlay here lay over
        // the page's own buttons (the daily review's, release gate 2026-10-19).
    }
    #if os(iOS)
    /// Read is the page's top, chips and all; another section, where it starts.
    private func jump() {
        let anchor = model.todayAnchor
        guard anchor != .read, let top = tops[anchor] else { withAnimation { position.scrollTo(edge: .top) }; return }
        withAnimation { position.scrollTo(y: top) }
    }
    #endif
}

/// Today's entry in each daily devotional in the Obsidian vault (Keller's The Songs of Jesus and
/// God's Wisdom for Navigating Life), as on the web's Today page: the heading and reflection beside
/// the passage in NASB95, its chapters to mark read, and the whole entry in the vault reader.
/// A card in "Read today" (TodayPage.swift), each book's entry on its own sheet.
struct DailyBooksCard: View {
    @Environment(AppModel.self) private var model
    @State private var reading: Set<Int> = []

    var body: some View {
        let entries = model.vault.daily(on: model.today)
        if !entries.isEmpty {
            let _ = model.revision
            let reads = model.pulse.todaySummary.snapshot.reads
            VStack(alignment: .leading, spacing: 12) {
                TodayCardHeader("Devotionals in your vault", kind: .today, detail: entries.count > 1 ? "\(entries.count) books" : nil)
                ForEach(entries) { entry in
                    entryView(entry, reads: reads)
                }
            }
            .studyCard(.today, padding: 14)
        }
    }

    private func entryView(_ entry: VaultData.DailyEntry, reads: [String: Set<String>]) -> some View {
        let open = reading.contains(entry.id)
        let paragraphs = entry.reflection.components(separatedBy: "\n\n")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.bookName + (entry.author.map { " · \($0)" } ?? ""))
                    .font(Theme.small.weight(.semibold))
                    .foregroundStyle(ContentKind.today.color)
                Spacer()
                if let series = entry.series { Text(series).font(Theme.small).foregroundStyle(Theme.muted) }
            }
            if let heading = entry.heading {
                Text(heading).font(.reading(16).uppercaseSmallCaps()).foregroundStyle(Theme.ink)
            }
            ForEach(entry.refs) { ref in
                PassageButton(passage: model.passage(ref, most: 12), lines: open ? 12 : 4) { model.showingToday = false }
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(paragraphs.prefix(open ? paragraphs.count : 1).enumerated()), id: \.offset) { _, p in
                    PassageText(model.linked(p, context: entry.refs.first?.opening)).font(.callout).foregroundStyle(Theme.ink).lineLimit(open ? nil : 5)
                }
            }
            .textSelection(.enabled)
            FlowLayout(spacing: 6) {
                Button(open ? "Show less" : "Read on") {
                    if open { reading.remove(entry.id) } else { reading.insert(entry.id) }
                }
                .buttonStyle(.pill)
                Button { model.vaultOpening = .init(id: entry.id, at: nil) } label: { Label("In the book", systemImage: "book") }
                    .buttonStyle(.pill)
                ForEach(entry.chapters, id: \.chapter) { c in
                    let done = reads["\(c.book)|\(c.chapter)"]?.contains(model.today) ?? false
                    let name = "\(c.book == "Psalms" ? "Psalm" : c.book) \(c.chapter)"
                    Button {
                        model.save { try model.actions.markRead(book: c.book, chapter: c.chapter, today: model.today, read: !done) }
                    } label: {
                        Label(done ? "\(name) read today" : "Mark \(name) read", systemImage: done ? "checkmark" : "flame")
                    }
                    .buttonStyle(.pill(.reading, compact: false))
                }
            }
            Attribution("From your Obsidian vault: \(entry.bookName), \(entry.title). The book quotes its own translation; the passage above is your \(StudyBible.id).")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.sheet))
    }
}

/// One card of Daily Review: the words it's on (a highlight in its colour), the note, and Keep,
/// Sooner, Much later and Not again as the board's row of pills, Keep the main one.
struct ReviewCardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let card: StudyActions.ReviewCard
    let act: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    model.showingToday = false
                    if let note = card.note { model.reveal(note) } else {
                        model.show(PassageRef(book: card.anchor.book, chapter: card.anchor.chapter, verse: card.anchor.start,
                                              endVerse: card.anchor.end == card.anchor.start ? nil : card.anchor.end))
                    }
                } label: {
                    Label(model.heading(card.anchor), systemImage: card.anchor.isSermonPage ? "mic" : "arrow.up.right")
                        .font(Theme.small.weight(.semibold))
                        .foregroundStyle(ContentKind.note.color)
                }
                .buttonStyle(.plain)
                Spacer()
                Text((card.note == nil ? "Highlight" : "Note") + " · " + card.created.formatted(date: .abbreviated, time: .omitted)
                     + (card.state?.lastReviewedOn.map { " · last seen \(Day.describe($0, from: model.today))" } ?? ""))
                    .font(Theme.small).foregroundStyle(Theme.faint).lineLimit(1)
            }
            words
            if let note = card.note {
                if !note.title.isEmpty { Text(note.title).font(Theme.cardTitle).foregroundStyle(Theme.ink) }
                NoteBody(text: model.actions.body(note), context: PassageLinks.context(of: note.anchor)).font(.callout)
            }
            buttons
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.page))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.5))
    }

    /// The words it's on, on the sheet with his writing's edge.
    @ViewBuilder private var words: some View {
        if let mark = card.mark {
            Text(mark.quote).font(.reading(17)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 4)
                .background(Color(hex: scheme == .dark ? (ChapterLayout.highlightColors[mark.color]?.dark ?? "#655b2d") : (ChapterLayout.highlightColors[mark.color]?.light ?? "#f5e8aa")).opacity(0.8))
        } else if !card.anchor.quote.isEmpty {
            // A sermon's own page is on no words: its sermon's title heads the card instead.
            Text(Quotation.marked(card.anchor.quote)).font(.reading(16)).foregroundStyle(Theme.ink)
                .padding(.vertical, 8)
                .padding(.trailing, 10)
                .kindEdge(.note, width: 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.sheet))
        }
    }

    /// In a row where they fit, else two by two.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { keep; sooner; later; retire }.fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 8) {
                HStack(spacing: 8) { keep; sooner }
                HStack(spacing: 8) { later; retire }
            }
        }
    }

    private var keep: some View {
        Button { act("keep") } label: { Label("Keep", systemImage: "checkmark").frame(maxWidth: .infinity) }
            .buttonStyle(.prominentPill)
            .help("Comes back later, further apart each time")
    }

    private var sooner: some View {
        Button { act("sooner") } label: { Text("Sooner").frame(maxWidth: .infinity) }
            .buttonStyle(.pill)
            .help("Show this one more often")
    }

    private var later: some View {
        Button { act("later") } label: { Text("Much later").frame(maxWidth: .infinity) }
            .buttonStyle(.pill)
            .help("Show this one rarely")
    }

    private var retire: some View {
        Button { act("retire") } label: { Text("Not again").frame(maxWidth: .infinity) }
            .buttonStyle(.pill)
            .help("Stop showing it in review (the note stays)")
    }
}

/// Reading: plans with today's chapters, the log's totals, and the whole-Bible map. "Today's
/// reading" in the redesign (TodayPage.swift): each chapter a box to tick, a ring of today's
/// readings, and at the foot the days read, the chapters read and the Bible map.
struct ReadingCard: View {
    @Environment(AppModel.self) private var model
    @State private var choosingBooks = false
    @State private var choosingDayByDay = false
    @State private var showingMap = false

    /// A plan by name and the day it's at: "M‘Cheyne’s calendar · day 280".
    static func planDay(_ plan: ReadingPlan, today: String) -> String {
        let day = Day.between(plan.startOn, today) + 1
        return day >= 1 ? "\(plan.name) · day \(day.formatted())" : plan.name
    }

    var body: some View {
        let _ = model.revision
        let reads = model.pulse.todaySummary.snapshot.reads
        let chapters = Dictionary(model.books.map { ($0.name, $0.chapters) }, uniquingKeysWith: { a, _ in a })
        let plans = model.pulse.todaySummary.snapshot.plans
        let live = plans.filter { $0.removedAt == nil }
        let removed = plans.filter { $0.removedAt != nil }
        // One plan: its name and day head the card; more: each names itself.
        let detail: String? = live.count == 1 ? Self.planDay(live[0], today: model.today) : live.isEmpty ? nil : "\(live.count) plans"
        // w1-frontdoor: while Today's plan offer shows at its top, its More plans… is this menu
        // (one button for one action on a screen). Asked with the sermon review's answer, as
        // TodayOfferSlot draws it: while "After Sunday's sermon" holds the top, Start a plan stays here.
        let offering = model.todayTopOffer() == .planOffer
        VStack(alignment: .leading, spacing: 12) {
            TodayCardHeader("Today’s reading", kind: .reading, detail: detail) { if !offering { startMenu } }
            ForEach(live, id: \.uid) { plan in
                // Its reading days and the days skipped (lane Plan reading days).
                let schedule = ReadingSchedule(plan: plan, skipped: model.pulse.todaySummary.snapshot.skips[plan.uid] ?? [])
                PlanRow(status: Daily.status(plan, today: model.today, reads: reads, chapters: chapters, schedule: schedule),
                        schedule: schedule, named: live.count > 1)
            }
            if live.isEmpty {
                Text(offering ? "Mark chapters read in the reader (✓ in the toolbar), or start a plan above. A missed day just makes the next ones a little longer."
                     : "Mark chapters read in the reader (✓ in the toolbar), or start a plan. A missed day just makes the next ones a little longer.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
            } else {
                Text("Today’s readings start fresh at midnight.").font(.caption).foregroundStyle(Theme.faint)
                    .accessibilityIdentifier("today-readings-midnight")
            }
            if !removed.isEmpty { removedPlans(removed) }
            Rectangle().fill(Theme.rule).frame(height: 0.5)
            footer(reads)
            if showingMap { BibleMap(reads: reads) }
        }
        .studyCard(.reading, padding: 14)
        .modifier(PlanStartSheets(choosingBooks: $choosingBooks, choosingDayByDay: $choosingDayByDay))
        // The sermon review's answer at its turn, on the same key as TodayOfferSlot's (never in the body: it
        // fetches the six days' sermons); its Not now changes no revision, so its count is in the key too.
        .frontTask(id: "sermon-review-slot \(model.revision) \(model.today) \(model.reviewDismissed.count)") {
            model.noteTodaySermonReview()
        }
    }

    private var startMenu: some View {
        Menu("Start a plan") { PlanStartMenuItems(choosingBooks: $choosingBooks, choosingDayByDay: $choosingDayByDay) }
            .font(Theme.label)
            .fixedSize()
    }

    private func removedPlans(_ removed: [ReadingPlan]) -> some View {
        DisclosureGroup("Removed plans (\(removed.count))") {
            ForEach(removed, id: \.uid) { plan in
                HStack {
                    Text(plan.name).font(.caption).foregroundStyle(Theme.ink)
                    Spacer()
                    Button("Restore") { model.save { try model.actions.changePlan(plan, remove: false, today: model.today) } }
                        .buttonStyle(.pill(.reading, compact: true))
                }
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.muted)
    }

    /// The days read (never a run of days: lane w1-frontdoor, § 5.1), the Bible's chapters read,
    /// and the Bible map (the board's "Reading history").
    private func footer(_ reads: [String: Set<String>]) -> some View {
        let days = Set(reads.values.flatMap { $0 })
        let month = Daily.daysRead(days, month: String(model.today.prefix(7))), all = Daily.daysRead(days, month: nil)
        let total = model.books.reduce(0) { $0 + $1.chapters }
        let daysRead = HStack(spacing: 5) {
            Image(systemName: "calendar").foregroundStyle(ContentKind.reading.color).accessibilityHidden(true)
            Text(FrontDoor.daysReadFooter(month: month, all: all)).foregroundStyle(Theme.ink)
        }
        .accessibilityIdentifier("today.daysRead")
        let read = HStack(spacing: 8) {
            ProgressView(value: Double(reads.count), total: Double(max(1, total)))
                .tint(ContentKind.reading.color)
                .frame(width: 110)
            Text("\(reads.count.formatted())").fontWeight(.semibold).foregroundStyle(Theme.ink)
            Text("of \(total.formatted()) chapters read, all time").foregroundStyle(Theme.muted)
        }
        let map = Button { showingMap.toggle() } label: {
            Label(showingMap ? "Hide the Bible map" : "Bible map", systemImage: showingMap ? "chevron.up" : "chevron.right")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(ContentKind.reading.color)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { daysRead; read; Spacer(minLength: 8); map }
            VStack(alignment: .leading, spacing: 8) {
                HStack { daysRead; Spacer(minLength: 8); map }
                read
            }
        }
        .font(.callout)
        .lineLimit(1)
    }
}

/// Every way to start a reading plan, as menu items: the reading card's Start a plan and Today's
/// plan offer's More plans… (one copy; lane w1-frontdoor pulled it out of the reading card).
struct PlanStartMenuItems: View {
    @Environment(AppModel.self) private var model
    @Binding var choosingBooks: Bool
    @Binding var choosingDayByDay: Bool

    var body: some View {
        ForEach(Daily.planKinds, id: \.kind) { kind in
            Button(kind.label) { model.save { try model.actions.startPlan(kind: kind.kind, books: model.books, today: model.today) } }
        }
        // M'Cheyne's calendar: each day's four readings, joined at today's date (as he meant
        // it, everyone reading the same portion) or from 1 January's.
        if model.openLibrary.hasCalendar("mcheyne") {
            Divider()
            Button("M‘Cheyne’s calendar, from today’s readings") {
                let mcheyne = model.openLibrary.calendar("mcheyne")
                model.save {
                    try model.actions.startPlan(kind: "mcheyne", books: model.books,
                                                calendar: Daily.calendarDays(mcheyne, start: model.today, fromJanuary: false),
                                                named: "M‘Cheyne’s calendar", today: model.today)
                }
            }
            Button("M‘Cheyne’s calendar, from 1 January’s readings") {
                let mcheyne = model.openLibrary.calendar("mcheyne")
                model.save {
                    try model.actions.startPlan(kind: "mcheyne", books: model.books,
                                                calendar: Daily.calendarDays(mcheyne, start: model.today, fromJanuary: true),
                                                named: "M‘Cheyne’s calendar, from 1 January", today: model.today)
                }
            }
        }
        // The Five Day schedule (five readings a week, Monday to Friday, from week 1) and Horner's ten
        // lists (ten chapters a day, each list round and round), both calendar plans (lane content-plans).
        Divider()
        if model.openLibrary.hasCalendar(Daily.fiveDay) {
            Button(Daily.fiveDayName) {
                let fiveDay = model.openLibrary.calendar(Daily.fiveDay)
                model.save {
                    try model.actions.startPlan(kind: Daily.fiveDay, books: model.books,
                                                calendar: Daily.fiveDayDays(fiveDay, start: model.today),
                                                named: Daily.fiveDayName, today: model.today)
                }
            }
        }
        Button(Daily.hornerName + ", ten chapters a day") {
            model.save {
                try model.actions.startPlan(kind: Daily.horner, books: model.books, calendar: Daily.hornerDays(books: model.books),
                                            named: Daily.hornerName, today: model.today)
            }
        }
        // Koechlin's Day by Day: five years, a reading a day with his comment, from a day you choose.
        if model.openLibrary.hasDayByDay() {
            Divider()
            Button("Day by Day (Koechlin), five years…") { choosingDayByDay = true }
        }
        Divider()
        Button("Topical reading plan…") { model.openLibraryPage(.topicalPlans) }
        Button("Books of your choosing…") { choosingBooks = true }
    }
}

/// The sheets PlanStartMenuItems opens: books of your choosing, and Day by Day's start.
struct PlanStartSheets: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var choosingBooks: Bool
    @Binding var choosingDayByDay: Bool
    @State private var customFrom = ""
    @State private var customThrough = ""
    @State private var customDays = 30

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $choosingBooks) {
                let names = model.books.map(\.name)
                Form {
                    Picker("From", selection: $customFrom) { ForEach(names, id: \.self) { Text($0).tag($0) } }
                    Picker("Through", selection: $customThrough) {
                        ForEach(names.drop { $0 != (customFrom.isEmpty ? names.first ?? "" : customFrom) }, id: \.self) { Text($0).tag($0) }
                    }
                    Stepper("In \(customDays) days", value: $customDays, in: 1...1000)
                    HStack {
                        Button("Cancel") { choosingBooks = false }
                        Spacer()
                        Button("Start today") {
                            let from = customFrom.isEmpty ? names.first ?? "" : customFrom
                            let through = customThrough.isEmpty ? from : customThrough
                            if let a = names.firstIndex(of: from), let b = names.firstIndex(of: through), a <= b {
                                model.save { try model.actions.startPlan(kind: "custom", books: model.books, custom: Array(names[a...b]), days: customDays, today: model.today) }
                            }
                            choosingBooks = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
                .sheetSize(minWidth: 360)
            }
            .sheet(isPresented: $choosingDayByDay) { StartDayByDay() }
    }
}

/// Starting Day by Day: the day it starts (today, or another), from Year 1, 1 January.
struct StartDayByDay: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date.now

    var body: some View {
        Form {
            Text("Jean Koechlin’s Day by Day: a reading a day through the Bible in five years (1,825 days), each with his short comment. "
                 + "It starts at Year 1, 1 January (Genesis 1) on the day you choose; a missed day waits under “From earlier days”.")
                .font(.callout).foregroundStyle(.secondary)
            DatePicker("Starts on", selection: $start, displayedComponents: .date)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Start") {
                    let day = Day.string(start)
                    model.save { try model.actions.startDayByDay(books: model.books, calendar: model.openLibrary.calendar(Daily.koechlin), start: day) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .sheetSize(minWidth: 380)
    }
}

/// Under a Day by Day plan: the day's passages in your NASB95 and Koechlin's comment, with the
/// days before and after to look at (the plan's progress is the reading log, as for any plan).
struct DayByDayBox: View {
    @Environment(AppModel.self) private var model
    let plan: ReadingPlan
    /// Days from today's, to look at others (this view only).
    @State private var offset = 0
    @State private var reading = false

    var body: some View {
        let index = Day.between(plan.startOn, model.today) + offset
        if let key = Daily.koechlinKey(index), let day = model.openLibrary.dayByDay(key) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Label("Day by Day", systemImage: "book.pages").font(.caption.bold()).foregroundStyle(ContentKind.reading.color)
                    Text("\(Daily.koechlinLabel(key)) · day \(index + 1) of \(Daily.koechlinLength.formatted())")
                        .font(.caption).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { offset -= 1; reading = false } label: { Image(systemName: "chevron.left") }
                        .disabled(index <= 0).accessibilityLabel("The day before")
                    if offset != 0 { Button("Today") { offset = 0; reading = false }.font(.caption) }
                    Button { offset += 1; reading = false } label: { Image(systemName: "chevron.right") }
                        .disabled(index + 1 >= Daily.koechlinLength).accessibilityLabel("The day after")
                }
                .buttonStyle(.borderless)
                ForEach(day.refs) { ref in
                    let verses = OpenLibrary.verses(of: ref, most: reading ? 200 : 4) { model.library.verses($0, $1, $2, $3, $4) }
                    Button {
                        model.showingToday = false
                        model.show(ref.opening)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ref.label).font(.caption.bold()).foregroundStyle(Theme.accent)
                            if !verses.isEmpty {
                                NumberedVerses(verses: verses, firstChapter: ref.chapter)
                                    .lineLimit(reading ? nil : 4).multilineTextAlignment(.leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(day.comment.prefix(reading ? day.comment.count : 1).enumerated()), id: \.offset) { _, p in
                        PassageText(model.linked(p, context: day.refs.first?.opening)).font(.study(14)).lineLimit(reading ? nil : 5).textSelection(.enabled)
                    }
                }
                Button(reading ? "Show less" : "Read on") { reading.toggle() }.font(.caption).buttonStyle(.borderless)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.sheet))
        }
    }
}

/// A plan in "Today's reading": how far it's got, today's readings as boxes to tick (a ring of
/// how many are ticked), and its own controls.
struct PlanRow: View {
    @Environment(AppModel.self) private var model
    let status: Daily.PlanStatus
    /// Its reading days and skipped days (lane Plan reading days).
    var schedule = ReadingSchedule()
    /// Its name and day on a line of its own (the card's head carries them when it's the only plan).
    var named = true
    private var calendar: Bool { Daily.calendars.contains(status.plan.kind) }
    /// Add 30 days shows what it does to the pace before doing it (lane daily-plain, W1-42).
    @State private var previewingDays = false
    /// Reading days… and Skip a day… (lane Plan reading days).
    @State private var choosingDays = false
    @State private var skipping = false
    /// All days (lane plan-all-days): the sheet of every day of a calendar plan.
    @State private var showingDays = false

    /// "Now: 412 chapters left, about 5 a day, last day 12 Dec. With 30 more days: about 4 a day,
    /// last day 11 Jan." from the same rule changePlan uses.
    private var paceWords: String {
        let preview = Daily.pacePreview(left: status.total - status.done - status.skipped, endOn: status.plan.endOn, adding: 30,
                                        today: model.today, schedule: schedule)
        let each = schedule.everyDay ? "a day" : "a reading day"
        let unit = calendar ? "readings" : "chapters"
        func day(_ d: String) -> String { Day.date(d)?.formatted(.dateTime.day().month(.abbreviated).year()) ?? d }
        let now = preview.now.days > 0
            ? "Now: \(preview.now.left.formatted()) \(unit) left, about \(preview.now.perDay) \(each), last day \(day(preview.now.endOn))."
            : "Now: \(preview.now.left.formatted()) \(unit) left, and its last day has passed."
        return now + " With 30 more days: about \(preview.after.perDay) \(each), last day \(day(preview.after.endOn)). It only moves the last day; nothing is marked read."
    }

    /// The readings to tick, each opening its chapter (a calendar's part of one at its verses).
    private func ticks(_ portion: [Daily.Portion]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(portion, id: \.self) { p in PlanTick(p: p) }
        }
    }

    /// "250 of 1,189 chapters · 85 days left · on pace".
    private var progressWords: String {
        let unit = calendar ? "readings" : "chapters"
        let pace: String
        if status.finished {
            pace = "Finished"
        } else if status.daysLeft == 0 {
            pace = "Its last day has passed; \(status.total - status.done) \(unit) left"
        } else {
            // "reading days left" only when not every day is one (lane Plan reading days), or a calendar
            // has days with no readings (lane content-plans).
            let everyDay = schedule.everyDay && !status.daysOff
            let left = "\(status.daysLeft) \(everyDay ? "days" : "reading days") left"
            if status.ahead > 0 {
                pace = "\(left) · \(status.ahead) ahead"
            } else if status.ahead < 0 {
                pace = "\(left) · \(-status.ahead) to catch up" + (calendar ? "" : ", spread over the \(everyDay ? "days" : "reading days") left")
            } else {
                pace = "\(left) · on pace"
            }
        }
        let skipped = status.skipped > 0 ? " · \(status.skipped) skipped" : ""
        return "\(status.done.formatted()) of \(status.total.formatted()) \(unit)\(skipped) · " + pace
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    if named {
                        Text(ReadingCard.planDay(status.plan, today: model.today)).font(Theme.cardTitle).foregroundStyle(Theme.ink)
                    }
                    Text(progressWords).font(Theme.small).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                if !status.portion.isEmpty {
                    TodayRing(done: status.portion.filter(\.read).count, total: status.portion.count)
                }
            }
            ProgressView(value: Double(status.done), total: Double(max(1, status.total))).tint(ContentKind.reading.color)
            if !status.finished {
                if !status.readingToday {
                    // A day off (not one of its weekdays, or skipped), and the next reading day.
                    Text("Not a reading day" + (status.nextReadingDay.flatMap(Day.date).map { " · next: \($0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))" } ?? ""))
                        .font(Theme.small).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("plan-day-off")
                }
                ticks(status.portion)
                if !status.catchUp.isEmpty {
                    DisclosureGroup("From earlier days (\(status.catchUp.count))") { ticks(Array(status.catchUp.prefix(40))) }
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
            if !schedule.skipped.isEmpty { skippedDays }
            if status.plan.kind == Daily.koechlin && !status.finished { DayByDayBox(plan: status.plan) }
            if calendar, !Daily.calendarAttribution(status.plan.kind).isEmpty {
                Text(Daily.calendarAttribution(status.plan.kind)).font(.caption2).foregroundStyle(Theme.faint)
            }
            HStack(spacing: 8) {
                // A calendar plan's every day and its readings (lane plan-all-days); Koechlin keeps Day by Day.
                if calendar && status.plan.kind != Daily.koechlin {
                    Button("All days") { showingDays = true }
                        .buttonStyle(.pill(.reading, compact: true))
                        .accessibilityIdentifier("plan-all-days")
                }
                if !calendar && !status.finished {
                    Button("Add 30 days") { previewingDays = true }
                        .buttonStyle(.pill(.reading, compact: true))
                        .accessibilityIdentifier("plan-add-days")
                        .confirmationDialog("Add 30 days to \(status.plan.name)?", isPresented: $previewingDays, titleVisibility: .visible) {
                            Button("Add 30 days") { model.save { try model.actions.changePlan(status.plan, extend: 30, today: model.today) } }
                            Button("Cancel", role: .cancel) {}
                        } message: { Text(paceWords) }
                }
                // The plan's own actions in one menu: Reading days…, Skip a day…, Remove plan (lane Plan
                // reading days: the card gains no visible button; Add 30 days stays a pill).
                Menu {
                    if !calendar && !status.finished {
                        Button("Reading days…") { choosingDays = true }
                    }
                    if !status.finished { Button("Skip a day…") { skipping = true } }
                    Divider()
                    Button("Remove plan") { model.save { try model.actions.changePlan(status.plan, remove: true, today: model.today) } }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(minWidth: 32, minHeight: 32).contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .foregroundStyle(Theme.muted)
                .accessibilityLabel("Plan options")
                .accessibilityIdentifier("plan-options")
            }
        }
        .padding(.top, 2)
        .sheet(isPresented: $choosingDays) { ReadingDaysSheet(status: status, schedule: schedule) }
        .sheet(isPresented: $skipping) { SkipDaySheet(plan: status.plan) }
        .sheet(isPresented: $showingDays) { PlanDaysSheet(status: status, schedule: schedule) }
    }

    /// The days skipped, one line each with Undo (lane Plan reading days).
    private var skippedDays: some View {
        DisclosureGroup("Skipped days (\(schedule.skipped.count))") {
            ForEach(schedule.skipped.sorted(), id: \.self) { day in
                HStack {
                    Text((Day.date(day)?.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) ?? day) + " skipped")
                        .font(Theme.small)
                    Spacer()
                    Button("Undo") { model.save { try model.actions.undoSkip(status.plan, day: day) } }
                        .buttonStyle(.borderless).font(.caption)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.muted)
        .accessibilityIdentifier("plan-skipped-days")
    }
}

/// A plan reading to tick, opening its chapter (a calendar's part of one at its verses): the row's and
/// All days' one tick (lane plan-all-days).
struct PlanTick: View {
    @Environment(AppModel.self) private var model
    let p: Daily.Portion
    /// After opening the reading (All days closes its sheet).
    var opened: () -> Void = {}

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        HStack(spacing: 10) {
            Button { model.toggleRead(book: p.book, chapter: p.chapter) } label: {
                Image(systemName: p.read ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(p.read ? Theme.accent : Theme.faint)
            }
            .buttonStyle(.plain)
            .accessibilityLabel((p.read ? "Unmark " : "Mark ") + "\(p.book) \(p.chapter) read")
            Button(p.label) {
                model.showingToday = false
                let verses = p.verses?.split(separator: "–").compactMap { Int($0) } ?? []
                model.show(PassageRef(book: p.book, chapter: p.chapter, verse: verses.first, endVerse: verses.last))
                opened()
            }
            .buttonStyle(.plain)
            .font(.reading(16))
            .foregroundStyle(p.read ? Theme.muted : Theme.ink)
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(shape.fill(Theme.sheet))
        .overlay(shape.strokeBorder(Theme.rule, lineWidth: 0.5))
    }
}

/// All days (lane plan-all-days): every day of a calendar plan with its readings as the row's ticks,
/// opening on today. Skipped days are named here; Undo stays on the row's Skipped days.
struct PlanDaysSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let status: Daily.PlanStatus
    var schedule = ReadingSchedule()

    var body: some View {
        let days = Daily.planDays(status)
        let today = Day.between(status.plan.startOn, model.today)
        let skipped = Set(schedule.skipped)
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(days, id: \.index) { d in
                            row(d, today: today, skipped: skipped.contains(d.date)).id(d.index)
                        }
                    }
                    .padding()
                }
                .onAppear { if !days.isEmpty { proxy.scrollTo(min(max(today, 0), days.count - 1), anchor: .top) } }
            }
            .navigationTitle("\(status.plan.name) · All days")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .accessibilityIdentifier("plan-all-days-sheet")
        .sheetSize(minWidth: 520, minHeight: 600)
    }

    /// "Thu 3 Dec · day 4 · Today", what's left of it, then its readings.
    private func row(_ d: Daily.PlanDay, today: Int, skipped: Bool) -> some View {
        let isToday = d.index == today
        let unread = d.readings.filter { !$0.read }.count
        let note: String
        if skipped { note = "Skipped" }
        else if d.readings.isEmpty { note = "Not a reading day" }
        else if unread == 0 { note = "Read" }
        else if d.index < today { note = "\(unread) to read" }
        else { note = "\(d.readings.count) " + (d.readings.count == 1 ? "reading" : "readings") }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Day.date(d.date)?.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) ?? d.date)
                    .font(Theme.cardTitle).foregroundStyle(Theme.ink)
                Text("day \(d.index + 1)").font(Theme.small).foregroundStyle(Theme.muted)
                if isToday { Text("Today").font(.caption.bold()).foregroundStyle(Theme.accent) }
                Spacer(minLength: 8)
                if unread == 0 && !d.readings.isEmpty { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
                Text(note).font(Theme.small).foregroundStyle(d.index < today && unread > 0 && !skipped ? Theme.accent : Theme.muted)
            }
            if !d.readings.isEmpty {
                // Wider than the row's, so "1 Thessalonians 5" and "Acts 18:19–28" show whole.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(d.readings, id: \.self) { p in PlanTick(p: p) { dismiss() } }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
            .fill(isToday ? Theme.accent.opacity(0.08) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
            .strokeBorder(isToday ? Theme.accent.opacity(0.5) : Theme.rule, lineWidth: isToday ? 1 : 0.5))
        .accessibilityIdentifier("plan-day-\(d.index + 1)")
    }
}

/// Reading days… (lane Plan reading days): the weekdays a sequence plan is read on, with what each
/// way of fitting it comes to before saving, in Add 30 days' words (W1-42's preview).
struct ReadingDaysSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let status: Daily.PlanStatus
    let schedule: ReadingSchedule
    @State private var weekdays: Set<String> = []

    /// Two letters on one line, so the week fits a 402-point iPhone (three wrapped: "M / on"); the
    /// whole name for VoiceOver.
    private static let names = ["mon": "Mo", "tue": "Tu", "wed": "We", "thu": "Th", "fri": "Fr", "sat": "Sa", "sun": "Su"]
    private static let spoken = ["mon": "Monday", "tue": "Tuesday", "wed": "Wednesday", "thu": "Thursday", "fri": "Friday", "sat": "Saturday", "sun": "Sunday"]

    private func line(_ keep: StudyActions.Keep) -> (words: String, endOn: String) {
        let shown = StudyActions.preview(status.plan, weekdays: weekdays, keep: keep, left: status.total - status.done - status.skipped,
                                         daysLeft: status.daysLeft, skipped: schedule.skipped, today: model.today)
        let end = Day.date(shown.endOn)?.formatted(.dateTime.day().month(.abbreviated).year()) ?? shown.endOn
        return ("about \(shown.perDay) chapters a reading day, last day \(end)", shown.endOn)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 4) {
                        ForEach(ReadingSchedule.weekdayNames, id: \.self) { day in
                            let on = weekdays.contains(day)
                            Button { if on { weekdays.remove(day) } else { weekdays.insert(day) } } label: {
                                Text(Self.names[day] ?? day).lineLimit(1).fixedSize().frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(on ? Theme.accent : .secondary)
                            .accessibilityLabel(Self.spoken[day] ?? day)
                            .accessibilityValue(on ? "on" : "off")
                            .accessibilityIdentifier("reading-day-\(day)")
                        }
                    }
                } header: { Text("Read on") } footer: {
                    Text("From today. Days before keep counting as they did; nothing is marked read.")
                }
                // Only once the weekdays differ from the plan's own: else both lines are the plan as it is.
                if !weekdays.isEmpty, weekdays != (schedule.everyDay ? Set(ReadingSchedule.weekdayNames) : schedule.weekdays) {
                    Section("How it fits") {
                        let end = line(.end), pace = line(.pace)
                        Button { save(.end, end.endOn) } label: {
                            VStack(alignment: .leading, spacing: 2) { Text("Keep the end date"); Text(end.words).font(.caption).foregroundStyle(.secondary) }
                        }
                        .accessibilityIdentifier("reading-days-keep-end")
                        Button { save(.pace, pace.endOn) } label: {
                            VStack(alignment: .leading, spacing: 2) { Text("Keep the pace"); Text(pace.words).font(.caption).foregroundStyle(.secondary) }
                        }
                        .accessibilityIdentifier("reading-days-keep-pace")
                    }
                }
            }
            .navigationTitle("Reading days")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear { weekdays = schedule.everyDay ? Set(ReadingSchedule.weekdayNames) : schedule.weekdays }
        .sheetSize(minWidth: 460, minHeight: 360)
    }

    private func save(_ keep: StudyActions.Keep, _ endOn: String) {
        model.save { try model.actions.setReadingDays(status.plan, weekdays: weekdays, newEnd: keep == .pace ? endOn : nil, today: model.today) }
        dismiss()
    }
}

/// Skip a day… (lane Plan reading days): any day of the plan, today to begin with.
struct SkipDaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let plan: ReadingPlan
    @State private var day = Date.now

    var body: some View {
        NavigationStack {
            Form {
                let first = Day.date(plan.startOn) ?? .distantPast, last = Day.date(plan.endOn) ?? .distantFuture
                DatePicker("Day", selection: $day, in: first...max(first, last), displayedComponents: .date)
                    .accessibilityIdentifier("skip-day-picker")
                Text("A skipped day isn't a reading day and never counts as behind. Reading done that day still counts.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("Skip a day")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Skip") {
                        model.save { try model.actions.skipPlanDay(plan, day: Day.string(day)) }
                        dismiss()
                    }
                    .accessibilityIdentifier("skip-day-confirm")
                }
            }
        }
        .onAppear { day = min(max(Day.date(model.today) ?? .now, Day.date(plan.startOn) ?? .now), Day.date(plan.endOn) ?? .now) }
        .sheetSize(minWidth: 420, minHeight: 260)
    }
}

/// Every chapter as a square, shaded by how often you've read it or (switched over) by your notes
/// and highlights, as the web app's Bible map is; click one to open it.
struct BibleMap: View {
    @Environment(AppModel.self) private var model
    let reads: [String: Set<String>]
    @AppStorage("bibleMapShows") private var shows = "reads"

    static let readShades = ["#b9d6c0", "#7fb08f", "#4b8062", "#2c5a41"]
    static let noteShades = ["#f1df92", "#e3c25a", "#c79a1c", "#8a6a07"]

    /// Worked out in the task below once per change (lane daily-plain, W1-41), never in the body.
    @State private var summary: Daily.MapSummary?

    /// A square's side and the gap to the next, in points.
    static let side: CGFloat = 8, gap: CGFloat = 2
    private static let space = "bibleMap"
    /// Each book's row of squares in the map's own space, for placing a tap.
    private final class Places { var rows: [String: CGRect] = [:] }
    @State private var places = Places()

    private func open(_ book: String, _ chapter: Int) {
        model.showingToday = false
        model.show(PassageRef(book: book, chapter: chapter))
    }

    /// The square a tap fell on: its book's row, then the line and place in it (squares stand
    /// `side + gap` apart from the row's leading edge, as FlowLayout sets them). A tap in the gap
    /// counts for the square before it; one past a row's last square is nobody's.
    private func square(at point: CGPoint) -> (String, Int)? {
        guard let summary else { return nil }
        let pitch = Self.side + Self.gap
        for row in summary.rows {
            guard let frame = places.rows[row.book], frame.insetBy(dx: 0, dy: -Self.gap / 2).contains(point) else { continue }
            let perLine = max(1, Int((frame.width + Self.gap) / pitch))
            let column = Int(max(0, point.x - frame.minX) / pitch), line = Int(max(0, point.y - frame.minY) / pitch)
            let index = line * perLine + column
            guard column < perLine, row.cells.indices.contains(index) else { return nil }
            return (row.book, row.cells[index].chapter)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(summary.map { "\($0.yearChapters) chapters this year, on \($0.yearDays) days" } ?? " ").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Colour the map by", selection: $shows) {
                    Text("Reading").tag("reads")
                    Text("Notes & highlights").tag("notes")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding(.bottom, 4)
            if let summary {
                let shades = shows == "notes" ? Self.noteShades : Self.readShades
                ForEach(summary.rows) { row in
                    HStack(alignment: .top, spacing: 6) {
                        Text(row.book).font(.system(size: 9)).foregroundStyle(.secondary).frame(width: 74, alignment: .trailing)
                        FlowLayout(spacing: Self.gap) {
                            ForEach(row.cells, id: \.chapter) { cell in
                                // Not a button of its own: 1,189 of them 10 points apart took each
                                // other's taps (a square opened the chapter after it, Micah 6 → 7).
                                // The map takes the tap once and works the square out (`square(at:)`).
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(cell.level == 0 ? Color.secondary.opacity(0.15) : Color(hex: shades[cell.level - 1]))
                                    .frame(width: Self.side, height: Self.side)
                                    .help(cell.title)
                                    // Which chapter each square is, for VoiceOver and the tests (the summary's words).
                                    .accessibilityElement()
                                    .accessibilityLabel(cell.title)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction { open(row.book, cell.chapter) }
                                    .accessibilityIdentifier("bibleMap.\(row.book).\(cell.chapter)")
                            }
                        }
                        // Where this book's squares stand in the map, kept off the view's state
                        // (nothing is drawn from it; only a tap reads it).
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { places.rows[row.book] = $0 }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                ForEach(0..<5) { level in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(level == 0 ? Color.secondary.opacity(0.15) : Color(hex: (shows == "notes" ? Self.noteShades : Self.readShades)[level - 1]))
                        .frame(width: 8, height: 8)
                    Text(["none", "once", "2–3", "4–6", "more"][level]).font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        }
        .coordinateSpace(.named(Self.space))
        .contentShape(Rectangle())
        // One tap for the whole map, placed by where it fell; the picker above keeps its own.
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(Self.space)).onEnded { tap in
            if let (book, chapter) = square(at: tap.location) { open(book, chapter) }
        })
        // On the main actor (the study's models stay on it), keyed on what the map shows.
        .frontTask(id: "\(model.revision)/\(shows)/\(model.today)/\(reads.count)") {
            let counts = shows == "notes" ? model.actions.chapterCounts() : [:]
            summary = Daily.mapSummary(books: model.books.map { ($0.name, $0.chapters) }, reads: reads, counts: counts,
                                       notes: shows == "notes", year: String(model.today.prefix(4)))
        }
    }

}

/// Due verses one at a time: type the first letter of each word, then grade the recall. In
/// "Practise and think" (TodayPage.swift): Practise at the head, the first verse due under it.
struct MemoryCard: View {
    @Environment(AppModel.self) private var model
    @State private var session: MemoryPractice.Session?
    @State private var showingAll = false

    var body: some View {
        let due = model.memoryDue
        // Due words from My words count here too, one practice (lane my-words).
        let dueCount = model.memoryDueCount
        let live = model.memoryVerses.filter { $0.retiredAt == nil }
        VStack(alignment: .leading, spacing: 10) {
            TodayCardHeader("Memory", kind: .memory, detail: live.isEmpty && dueCount == 0 ? "No verses yet" : "\(dueCount) due · \(live.count) learning") {
                if dueCount > 0 && session == nil {
                    Button("Practise", action: startPractice)
                        .buttonStyle(.prominentPill)
                        .accessibilityLabel("Practise \(dueCount)")
                        .accessibilityIdentifier("memory.today.practise")
                }
            }
            if let session, let uid = session.currentUID,
               let verse = model.memoryVerses.first(where: { $0.uid == uid }) {
                MemoryPracticeView(verse: verse, mode: .due, remaining: session.remaining, skipped: skip) { grade in
                    guard model.finishMemoryPractice(verse, mode: .due, grade: grade) else { return false }
                    advance()
                    return true
                }
                .id(session.currentID)
            } else if let session, let uid = session.currentUID, let word = model.studiedWords.first(where: { $0.uid == uid }) {
                MyWordPracticeCard(word: word, remaining: session.remaining, skipped: skip, graded: advance)
                    .id(session.currentID)
            } else if session != nil {
                Button("Skip for now", action: skip)
                    .buttonStyle(.pill).accessibilityIdentifier("memory.practice.skip")
            } else if let verse = due.first {
                // The first verse due, by its first words: a cue, not the verse to read off.
                Button(action: startPractice) { cue(verse) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("memory.today.cue")
            } else if dueCount > 0 {
                Button("A word from My words is due", action: startPractice).buttonStyle(.plain).font(.caption)
            } else {
                Text(live.isEmpty ? "Select verses in the reader and choose Memorize (↻) to start."
                     : "Nothing due today. Verses come back just before you’d forget them.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            if !model.memoryVerses.isEmpty {
                DisclosureGroup("All memory verses", isExpanded: $showingAll) {
                    ForEach(model.memoryVerses, id: \.uid) { v in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(v.reference).font(.caption.bold()).foregroundStyle(Theme.ink)
                                Text(v.retiredAt != nil ? "Retired" : v.dueOn <= model.today ? "Due now" : "Next \(Day.describe(v.dueOn, from: model.today))")
                                    .font(.caption2).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Button(v.retiredAt == nil ? "Retire" : "Restore") {
                                model.save { try model.actions.retireMemory(v, restore: v.retiredAt != nil) }
                            }
                            .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
                            .accessibilityIdentifier("memory.retire.\(v.uid)")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("memory.today.all")
            }
            Button("Open Memory") { model.showMemory() }
                .buttonStyle(.pill(.memory, compact: true))
                .accessibilityIdentifier("memory.today.open")
        }
        .studyCard(.memory, padding: 14)
    }

    private func startPractice() {
        let next = MemoryPractice.session(model.memoryVerses, words: model.studiedWords, today: model.today)
        session = next.currentUID == nil ? nil : next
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

    /// "ROMANS 8:28  And we know that…", on his writing's sheet: tap to practise.
    private func cue(_ verse: MemoryVerse) -> some View {
        let first = model.library.verseText(verse.book, verse.chapter, verse.start) ?? ""
        let words = first.split(separator: " ").prefix(4).joined(separator: " ")
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verse.reference.uppercased())
                .font(Theme.small.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(ContentKind.memory.color)
            if !words.isEmpty {
                Text(words + "…").font(.reading(15)).foregroundStyle(Theme.ink).lineLimit(1)
            }
        }
        .padding(.vertical, 8)
        .padding(.trailing, 10)
        .kindEdge(.memory, width: 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(iOS)
        .frame(minHeight: 44)
        #endif
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.sheet))
        .contentShape(Rectangle())
    }
}

/// Prayers (`Prayer:` / `Answered:` lines, and handwriting marked as a prayer) from your notes:
/// the list inside Today's Prayers card (TodayPage.swift's TodayPrayersCard draws the card;
/// QuestionViews.swift's TodayPrayers the list, and TodayQuestions the open questions' own card).
struct LinesCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TodayPrayers()
        }
    }
}

/// Links the selected verses to a passage typed as a reference, with why.
struct LinkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var note = ""

    var body: some View {
        // No verses selected (the selection went while the sheet opened): it says so and Save link
        // is off, instead of a Save that does nothing (AppModel.linkRefusal).
        let refusal = model.linkRefusal
        VStack(alignment: .leading, spacing: 12) {
            Text(model.selectedPassage.map { "Link \($0.label) to…" } ?? "Link to…").font(.headline)
            if let refusal { Text(refusal).font(.callout).foregroundStyle(.secondary) }
            TextField("A passage, such as Rom 8:28 or Jn 3:16–18", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            TextField("Why they belong together (optional)", text: $note, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...5)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save link", action: save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(refusal != nil)
            }
        }
        .padding(20)
        .sheetSize(minWidth: 380)
    }

    private func save() {
        guard model.linkRefusal == nil else { return }  // Return in the field, with nothing to link
        if model.link(to: text, note: note) { dismiss() }
    }
}

/// Links touching this chapter, each with the other passage's words.
struct ChapterLinksSection: View {
    @Environment(AppModel.self) private var model
    /// The linked passage seen in a peek (PassagePeek), without leaving the chapter.
    @State private var peeking: Daily.Passage?

    var body: some View {
        let _ = model.revision
        let links = model.historyLinks()
        // And the links notes make by naming other verses in their words (NoteMentions).
        let named = model.historyIsNow ? model.mentionLinks() : []
        if !links.isEmpty || !named.isEmpty {
            Section("Linked passages") {
                ForEach(Array(named.enumerated()), id: \.offset) { _, entry in
                    Button { peeking = entry.there } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(entry.here.label) → \(entry.there.label)").font(.caption.bold()).foregroundStyle(Theme.accent)
                            Text((entry.there.start...entry.there.end).compactMap { model.library.verseText(entry.there.book, entry.there.chapter, $0) }.joined(separator: " "))
                                .font(.reading(13)).lineLimit(3)
                            Label("From your note on \(model.heading(entry.note.anchor))", systemImage: "pencil.line").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: Binding(get: { peeking == entry.there }, set: { if !$0 { peeking = nil } })) {
                        PassagePeek(passage: entry.there)
                    }
                    .contextMenu {
                        Button("Open the note") { model.reveal(entry.note) }
                    }
                }
                ForEach(links, id: \.link.uid) { entry in
                    Button { peeking = entry.there } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(entry.here.label) → \(entry.there.label)").font(.caption.bold()).foregroundStyle(Theme.accent)
                            Text((entry.there.start...entry.there.end).compactMap { model.library.verseText(entry.there.book, entry.there.chapter, $0) }.joined(separator: " "))
                                .font(.reading(13)).lineLimit(3)
                            if !entry.link.note.isEmpty { Text(entry.link.note).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: Binding(get: { peeking == entry.there }, set: { if !$0 { peeking = nil } })) {
                        PassagePeek(passage: entry.there)
                    }
                    .contextMenu {
                        Button("Remove link", role: .destructive) { model.save { try model.actions.remove(entry.link) } }.disabled(!model.historyIsNow)
                    }
                }
            }
        }
    }
}
