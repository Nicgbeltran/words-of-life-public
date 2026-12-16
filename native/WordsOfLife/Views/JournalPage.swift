import SwiftUI

// The Journal page (lane journal, docs/lanes/journal.md; the drawings Journal.dc.html and
// iPhone.dc.html): the list of journal days. Today on top, a calendar to find a day by (two months
// where the page is wide, the last seven days where it is narrow), then the days written, the newest
// first, and at the foot the days in Trash. A tap on any day opens that day's page in the drawing box
// (`openJournalDay`, App/JournalModel.swift): never a push, which on the Mac would take the whole
// tiles column (native/AGENTS.md › The Mac window).
//
// - It counts nothing: no number of days, no word about days in a row. A dot says a day has writing.
// - It reads no ink and no pieces: a row's little page is a fixed drawing, the same for every day.
// - What it shows is read once into `contents` when it comes forward and again when the study, the
//   journal's day or its Trash changes; no body here fetches.
// - This file is in the logic tests' target too (project.yml), for `JournalMonth`: so it leans only on
//   what that target holds (the app model, Theme, Model/), and keeps a hidden page from reading with
//   `FrontTaskKey` itself where the other pages use `frontTask` (Views/FrontTask.swift isn't there).

// MARK: The calendar's arithmetic

/// The month grid's and the week strip's days, worked out from day labels ("2026-12-02") alone: pure,
/// in the Gregorian calendar the labels are written in, whatever the device's calendar or time zone.
enum JournalMonth {
    /// One square of a month's grid or of the week strip.
    struct Cell: Identifiable, Equatable, Sendable {
        /// Its place in its grid or strip, the blanks before the 1st included.
        var id: Int
        /// The day's label; nil for a blank before the 1st.
        var day: String?
        /// The day of the month; 0 for a blank.
        var number: Int
        /// 0 for Sunday … 6 for Saturday: its column in the grid.
        var weekday: Int
        /// The day has writing: a dot.
        var written = false
        var isToday = false
        /// After today: shown, and not opened.
        var isFuture = false
    }

    /// A month shown: December 2026.
    struct Month: Identifiable, Equatable, Sendable {
        var year: Int
        var month: Int
        var id: Int { year * 100 + month }
        var name: String { JournalMonth.monthNames[(month - 1) % 12] }
    }

    /// The grid's columns, Sunday first, as drawn.
    static let weekdayLetters = ["S", "M", "T", "W", "T", "F", "S"]
    static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                             "October", "November", "December"]

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()

    /// A day label's numbers; nil for anything that isn't one.
    static func parts(_ day: String) -> (year: Int, month: Int, day: Int)? {
        let pieces = day.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3, let year = Int(pieces[0]), let month = Int(pieces[1]), let number = Int(pieces[2]),
              (1...12).contains(month), number >= 1, number <= daysIn(year: year, month: month) else { return nil }
        return (year, month, number)
    }

    static func label(year: Int, month: Int, day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// How many days the month has: 28 to 31.
    static func daysIn(year: Int, month: Int) -> Int {
        guard (1...12).contains(month),
              let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first) else { return 30 }
        return days.count
    }

    /// The day of the week, 0 for Sunday … 6 for Saturday.
    static func weekday(year: Int, month: Int, day: Int) -> Int {
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return 0 }
        return calendar.component(.weekday, from: date) - 1
    }

    /// A month's squares in order: a blank for each column before the 1st, then every day, each with
    /// whether it has writing, whether it is today, and whether it is still to come. Empty for a month
    /// that isn't one.
    static func cells(year: Int, month: Int, written: Set<String>, today: String) -> [Cell] {
        guard (1...12).contains(month) else { return [] }
        let offset = weekday(year: year, month: month, day: 1)
        var cells = (0..<offset).map { Cell(id: $0, day: nil, number: 0, weekday: $0) }
        for number in 1...daysIn(year: year, month: month) {
            let day = label(year: year, month: month, day: number)
            let place = offset + number - 1
            cells.append(Cell(id: place, day: day, number: number, weekday: place % 7, written: written.contains(day),
                              isToday: day == today, isFuture: day > today))
        }
        return cells
    }

    /// The months the page shows: the one today is in, then the one before it.
    static func months(showing today: String) -> [Month] {
        guard let now = parts(today) else { return [] }
        let before = now.month == 1 ? Month(year: now.year - 1, month: 12) : Month(year: now.year, month: now.month - 1)
        return [Month(year: now.year, month: now.month), before]
    }

    /// The seven days that end today, the oldest first: the narrow page's strip.
    static func week(ending today: String, written: Set<String>) -> [Cell] {
        guard let now = parts(today),
              let end = calendar.date(from: DateComponents(year: now.year, month: now.month, day: now.day)) else { return [] }
        return (0..<7).compactMap { place -> Cell? in
            guard let date = calendar.date(byAdding: .day, value: place - 6, to: end) else { return nil }
            let c = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
            guard let year = c.year, let month = c.month, let number = c.day, let weekday = c.weekday else { return nil }
            let day = label(year: year, month: month, day: number)
            return Cell(id: place, day: day, number: number, weekday: weekday - 1, written: written.contains(day),
                        isToday: place == 6, isFuture: false)
        }
    }

    /// A square read aloud: "Wednesday 2 December, today". No count of anything.
    static func spoken(_ cell: Cell) -> String {
        guard let day = cell.day, let p = parts(day) else { return "" }
        let name = "\(weekdayNames[cell.weekday % 7]) \(p.day) \(monthNames[p.month - 1])"
        if cell.isToday { return name + (cell.written ? ", today, written" : ", today") }
        if cell.isFuture { return name + ", not yet" }
        return name + (cell.written ? ", written" : ", nothing written")
    }

    /// "Wed 2 Dec": the day at the end of the sidebar's Journal row, as the day's tab has it
    /// (`JournalDays.tabTitle`, "Journal, Wed 2 Dec"). The last one asked for is kept: the sidebar
    /// draws often and the day turns once.
    @MainActor static func shortDay(_ day: String) -> String {
        if let kept = keptShort, kept.day == day { return kept.words }
        let title = JournalDays.tabTitle(day), lead = "Journal, "
        let words = title.hasPrefix(lead) ? String(title.dropFirst(lead.count)) : ""
        keptShort = (day, words)
        return words
    }

    @MainActor private static var keptShort: (day: String, words: String)?
}

/// The journal's words that turn with today's page.
enum JournalWords {
    /// The Journal page's one main button.
    static func write(written: Bool) -> String { written ? "Keep writing" : "Write today’s page" }

    /// Today's line (JournalTodayLine), its arrow apart.
    static func todayLine(written: Bool, passage: String?) -> String {
        guard written else { return "Write in today’s journal" }
        if let passage, !passage.isEmpty { return "Journal · \(passage) · keep writing" }
        return "Journal · keep writing"
    }
}

// MARK: The page

struct JournalPage: View {
    @Environment(AppModel.self) private var model

    /// A day in a list: its label, its heading ("Wednesday, 2 December") and the passage cited first.
    struct Entry: Identifiable, Equatable {
        var day: String
        var heading: String
        var passage: String?
        var id: String { day }
    }

    /// What the page shows of the study, as last read.
    struct Contents: Equatable {
        /// The day it was read as.
        var today = ""
        var todayPassage: String?
        /// The days with writing: the calendar's dots.
        var written: Set<String> = []
        /// The days written before today, the newest first.
        var earlier: [Entry] = []
        var trash: [Entry] = []
    }

    @State private var contents = Contents()
    /// The key the read last ran with (`FrontTaskKey`): the key while the page is hidden.
    @State private var ran: String?
    /// Moved by this page's own Trash actions, so the lists are read again whatever else they bump.
    @State private var reloads = 0
    @State private var trashOpen = false
    /// How many of the earlier days the list holds; more as he scrolls to its end.
    @State private var earlierShown = Self.earlierStep
    /// A tile's height of rows and some: each row given is built as the page comes forward, on screen or not.
    static let earlierStep = 24

    /// From this width the months stand beside the days; narrower, the week's strip above them.
    static let wideFrom: CGFloat = 720
    static let monthsWidth: CGFloat = 372

    var body: some View {
        let today = model.journalToday
        // In front: the iPhone's pushed page always; a tab when it is its tile's front.
        let front = Device.isPhone || model.pageShows(.journal)
        let key = FrontTaskKey.key(front: front, id: "\(model.revision)/\(today)/\(reloads)", ran: ran)
        // The layout from the width the tile (or the iPhone's screen) offers, never one measured here.
        GeometryReader { room in
            layout(width: room.size.width, today: today)
        }
        .background(Theme.page)
        // A day in Trash was asked for: its way back is shown, not left folded at the foot.
        .onChange(of: model.journalState.trashAskedAt, initial: true) { _, asked in
            if let asked, Date.now.timeIntervalSince(asked) < 10 { trashOpen = true }
        }
        .task(id: key) {
            ran = key
            await model.afterLaunchHold()
            await MainSteps.begin()
            guard !Task.isCancelled else { return }
            load()
            MainSteps.ended()
        }
    }

    /// The lists, read once: the days written (two fetches, no ink), the calendar's days, the Trash.
    private func load() {
        let today = model.journalToday
        let rows = model.journalRows()
        var next = Contents()
        next.today = today
        next.written = model.journalWrittenDays()
        next.todayPassage = rows.first { $0.day == today }?.passage
        next.earlier = rows.filter { $0.day != today }.map { Entry(day: $0.day, heading: $0.heading, passage: $0.passage) }
        next.trash = model.journalTrash().map { Entry(day: $0.day, heading: $0.heading, passage: $0.passage) }
        if next != contents { contents = next }
    }

    private func isWritten(_ day: String) -> Bool { contents.written.contains(day) }

    private func moveToTrash(_ day: String) {
        model.trashJournalDay(day)
        reloads += 1
    }

    private func restore(_ day: String) {
        model.restoreJournalDay(day)
        reloads += 1
    }

    // MARK: Layouts (joined through AnyView: the 1 MB Release stack rule)

    private func layout(width: CGFloat, today: String) -> AnyView {
        width >= Self.wideFrom ? AnyView(wide(today: today)) : AnyView(narrow(today: today))
    }

    /// The Mac and the iPad at a tile's width: the head, then the months beside the days, each column
    /// scrolling by itself so the calendar stays while the days go by.
    private func wide(today: String) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .bottom, spacing: 16) {
                title
                Spacer(minLength: 0)
                writeButton(today: today, fills: false)
            }
            HStack(alignment: .top, spacing: 34) {
                ScrollView {
                    months(today: today)
                        .padding(.horizontal, 1)
                        .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .frame(width: Self.monthsWidth)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        todayCard(today: today, compact: false)
                        statsRow.padding(.top, 10)
                        earlier(compact: false)
                        trashGroup
                    }
                    .padding(.horizontal, 1)
                    .padding(.top, 1)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.top, 26)
        .padding(.horizontal, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The iPhone, and a narrow tile: one column, with the last seven days in place of the months.
    private func narrow(today: String) -> some View {
        let side: CGFloat = Device.isPhone ? 20 : 24
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                title
                todayCard(today: today, compact: true).padding(.top, 16)
                writeButton(today: today, fills: true).padding(.top, 10)
                statsRow.padding(.top, 10)
                weekStrip(today: today).padding(.top, 22)
                earlier(compact: true)
                trashGroup
            }
            .padding(.horizontal, side)
            .padding(.top, Device.isPhone ? 8 : 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: The head

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Journal")
                .font(Theme.display(34))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text("A fresh page every day. Yesterday’s stays as you left it.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The page's one main action: today's page, in the drawing box.
    private func writeButton(today: String, fills: Bool) -> some View {
        Button { model.openJournalDay() } label: {
            Text(JournalWords.write(written: isWritten(today)))
                .frame(maxWidth: fills ? .infinity : nil)
        }
        .buttonStyle(.prominentPill)
        .accessibilityIdentifier("journal.writeToday")
    }

    // MARK: Today

    private func todayCard(today: String, compact: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let passage = contents.today == today ? contents.todayPassage : nil
        let written = isWritten(today)
        return Button { model.openJournalDay(today) } label: {
            HStack(alignment: .center, spacing: compact ? 14 : 18) {
                JournalPageGlyph(width: compact ? 52 : 66)
                VStack(alignment: .leading, spacing: 3) {
                    eyebrow("Today", color: Theme.accent)
                    Text(JournalDays.heading(today, today: today))
                        .font(Theme.display(compact ? 20 : 24))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let passage, !passage.isEmpty {
                        Text(passage).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                chevron
            }
            .padding(.vertical, compact ? 14 : 16)
            .padding(.horizontal, compact ? 14 : 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentWash, in: shape)
            .overlay(shape.strokeBorder(Theme.accent.opacity(0.22), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("journal.day." + today)
        .contextMenu {
            if written { Button("Move to Trash") { moveToTrash(today) } }
        }
    }

    // MARK: The calendar

    private static let weekColumns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: 7)

    private func months(today: String) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(JournalMonth.months(showing: today)) { month in
                monthGrid(month, today: today)
            }
        }
    }

    private func monthGrid(_ month: JournalMonth.Month, today: String) -> some View {
        let cells = JournalMonth.cells(year: month.year, month: month.month, written: contents.written, today: today)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(month.name).font(Theme.display(19)).foregroundStyle(Theme.ink)
                Text(String(month.year)).font(.caption).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Self.weekColumns, spacing: 4) {
                ForEach(0..<7, id: \.self) { column in
                    Text(JournalMonth.weekdayLetters[column])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: 16)
                        .accessibilityHidden(true)
                }
                ForEach(cells) { cell in
                    dayCell(cell, height: 44, head: false)
                }
            }
        }
    }

    private func weekStrip(today: String) -> some View {
        HStack(spacing: 4) {
            ForEach(JournalMonth.week(ending: today, written: contents.written)) { cell in
                dayCell(cell, height: 58, head: true)
            }
        }
    }

    /// One day's square: its number, a dot when it has writing, today filled in the accent. A tap
    /// opens that day's page (a day with nothing on it can still be written on); a day to come isn't
    /// opened. `head`: the strip's squares say their weekday too.
    private func dayCell(_ cell: JournalMonth.Cell, height: CGFloat, head: Bool) -> AnyView {
        guard let day = cell.day else {
            return AnyView(Color.clear.frame(maxWidth: .infinity, minHeight: height).accessibilityHidden(true))
        }
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let fill: Color = cell.isToday ? Theme.accent : cell.written ? Theme.accentWash : Color.clear
        let ink: Color = cell.isToday ? Theme.onAccent : cell.isFuture ? Theme.faint : Theme.ink
        let dot: Color = !cell.written ? Color.clear : cell.isToday ? Theme.onAccent : Theme.accent
        return AnyView(
            Button { model.openJournalDay(day) } label: {
                VStack(spacing: head ? 2 : 3) {
                    if head {
                        Text(JournalMonth.weekdayLetters[cell.weekday % 7]).font(.caption2.weight(.semibold))
                    }
                    Text(String(cell.number))
                        .font(head ? Font.callout : Font.footnote)
                        .fontWeight(cell.isToday ? .bold : .regular)
                        .monospacedDigit()
                    Circle().fill(dot).frame(width: 5, height: 5)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(fill, in: shape)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(cell.isFuture)
            .accessibilityLabel(JournalMonth.spoken(cell))
            .accessibilityIdentifier("journal.day." + day)
        )
    }

    // MARK: The days

    /// The days written before today, the newest first: built as they come into view.
    @ViewBuilder private func earlier(compact: Bool) -> some View {
        if !contents.earlier.isEmpty {
            eyebrow("Earlier", color: Theme.muted)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 20)
                .padding(.bottom, 4)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(contents.earlier.prefix(earlierShown)) { entry in
                    dayRow(entry, compact: compact)
                }
                // The next days as he scrolls near the end: a lazy stack still goes through every row it is
                // given (lane journal-speed: 1,824 rows were most of the Journal page's freeze on five years).
                if earlierShown < contents.earlier.count {
                    Color.clear.frame(height: 1)
                        .onAppear { earlierShown += Self.earlierStep }
                }
            }
        }
    }

    private func dayRow(_ entry: Entry, compact: Bool) -> some View {
        Button { model.openJournalDay(entry.day) } label: {
            HStack(spacing: compact ? 12 : 16) {
                JournalPageGlyph(width: compact ? 34 : 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.heading)
                        .font(Theme.display(compact ? 17 : 19))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if let passage = entry.passage, !passage.isEmpty {
                        Text(passage).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                chevron
            }
            .padding(.vertical, compact ? 10 : 11)
            .padding(.horizontal, compact ? 0 : 6)
            .frame(maxWidth: .infinity, minHeight: compact ? 48 : 44, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("journal.day." + entry.day)
        .contextMenu {
            Button("Move to Trash") { moveToTrash(entry.day) }
        }
    }

    // MARK: In Trash

    /// The days in Trash, folded at the foot, only while there are any: each comes back with Restore.
    @ViewBuilder private var trashGroup: some View {
        if !contents.trash.isEmpty {
            Button { trashOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(trashOpen ? 90 : 0))
                        .accessibilityHidden(true)
                    eyebrow("In Trash", color: Theme.muted)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(trashOpen ? "Showing" : "Folded")
            .accessibilityIdentifier("journal.trash")
            .padding(.top, 20)
            if trashOpen {
                ForEach(contents.trash) { entry in
                    trashRow(entry)
                }
            }
        }
    }

    private func trashRow(_ entry: Entry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.heading).font(Theme.display(17)).foregroundStyle(Theme.muted).lineLimit(1)
                if let passage = entry.passage, !passage.isEmpty {
                    Text(passage).font(.footnote).foregroundStyle(Theme.faint).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("Restore") { restore(entry.day) }
                .buttonStyle(.pill)
                .accessibilityIdentifier("journal.restore." + entry.day)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    // MARK: Small parts

    /// A small spaced label over a part of the page: "TODAY", "EARLIER".
    private func eyebrow(_ words: String, color: Color) -> some View {
        Text(words)
            .font(.caption2.weight(.semibold))
            .tracking(1.8)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }

    /// The way to FASTER Scale Statistics (lane faster-stats): a plain row, never a second main button,
    /// and no figure on it (this page counts nothing). Absent, not dimmed, on the public edition and
    /// without the behaviours' file.
    @ViewBuilder private var statsRow: some View {
        if model.showsFasterStats {
            Button { model.showFasterStats() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chart.bar")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                    Text(FasterStats.title)
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    chevron
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.rule, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("What the behaviours on your journal days show")
            .accessibilityIdentifier("journal.fasterStats")
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.faint)
            .accessibilityHidden(true)
    }
}

/// A row's little page: a fixed drawing, the same for every day (never the day's ink).
struct JournalPageGlyph: View {
    var width: CGFloat = 42

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        let mark = max(5, (width * 0.13).rounded())
        VStack(alignment: .leading, spacing: max(3, (width * 0.09).rounded())) {
            Rectangle().fill(Theme.accent).frame(width: mark, height: mark)
            Rectangle().fill(Theme.faint.opacity(0.55)).frame(width: width * 0.52, height: 2)
            Rectangle().fill(Theme.faint.opacity(0.55)).frame(width: width * 0.40, height: 2)
            Rectangle().fill(Theme.accent.opacity(0.45)).frame(width: mark, height: mark)
            Rectangle().fill(Theme.faint.opacity(0.55)).frame(width: width * 0.46, height: 2)
        }
        .padding(max(4, (width * 0.13).rounded()))
        .frame(width: width, height: (width * 1.3).rounded(), alignment: .topLeading)
        .background(Theme.card, in: shape)
        .overlay(shape.strokeBorder(Theme.rule, lineWidth: 0.75))
        .accessibilityHidden(true)
    }
}
