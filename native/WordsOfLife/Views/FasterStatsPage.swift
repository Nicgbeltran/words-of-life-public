import SwiftUI

/// FASTER Scale Statistics (lane faster-stats): what the behaviours on his journal days show over the last
/// 30, 90 or 180 days, as his Obsidian note had them: the period's figures, behaviours by stage, stage over
/// time, the most frequent behaviours and the recent check-ins. On his edition only, opened from its row on
/// the Journal page: a tab on the Mac and the iPad, pushed after the Journal page on the iPhone.
///
/// Nothing is read here: the page asks `FasterCheckIns` to bring the period up to date while it is in
/// front (after the launch hold) and draws what that holds. No figure is drawn from part of a period.
struct FasterStatsPage: View {
    @Environment(AppModel.self) private var model
    /// The period, in days: a view setting of this device, never study content.
    @AppStorage("fasterStatsPeriod") private var keptPeriod = FasterStats.periods[0]

    /// From this width the cards stand two abreast.
    static let wideFrom: CGFloat = 720

    static let counted = "Counts what you tapped or typed under a stage on a day’s page. A day with nothing under a stage isn’t counted. Handwriting isn’t read."
    static let noList = "The FASTER Scale’s behaviours aren’t on this device yet."
    static func none(_ period: Int) -> String {
        "No check-ins in the last \(period) days. On a journal day’s page, open a stage’s list and tap a behaviour."
    }

    private var period: Int { FasterStats.periods.contains(keptPeriod) ? keptPeriod : FasterStats.periods[0] }

    var body: some View {
        let today = model.journalToday
        let days = period
        // In front: the iPhone's pushed page always; a tab when it is its tile's front.
        let front = Device.isPhone || model.pageShows(.fasterStats)
        // The layout from the width the tile (or the iPhone's screen) offers, never one measured here.
        GeometryReader { room in
            page(width: room.size.width, today: today, period: days)
        }
        .background(Theme.page)
        // Each time it comes forward, and after every save while it is: two counts when nothing moved.
        .task(id: "\(front)/\(model.revision)/\(model.writingRevision)/\(today)/\(days)") {
            guard front, model.showsFasterStats else { return }
            await model.afterLaunchHold()
            guard !Task.isCancelled else { return }
            await model.refreshFasterStats(period: days, today: today)
        }
    }

    // MARK: The page (joined through AnyView: the 1 MB Release stack rule)

    private func page(width: CGFloat, today: String, period: Int) -> AnyView {
        let wide = width >= Self.wideFrom
        let side: CGFloat = wide ? 34 : (Device.isPhone ? 20 : 24)
        return AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    head
                    contents(wide: wide, today: today, period: period)
                }
                .padding(.horizontal, side)
                .padding(.top, wide ? 26 : (Device.isPhone ? 8 : 20))
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        )
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(FasterStats.title)
                .font(Theme.display(Device.isPhone ? 26 : 34))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("From the behaviours on your journal days.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
    }

    private func contents(wide: Bool, today: String, period: Int) -> AnyView {
        guard model.showsFasterStats else { return AnyView(line(Self.noList, id: "faster.stats.noList")) }
        let checkIns = model.fasterCheckIns
        let summary = checkIns.summary(period: period, today: today)
        return AnyView(
            VStack(alignment: .leading, spacing: 18) {
                periodPicker
                if let summary {
                    if summary.checkIns == 0 {
                        line(Self.none(period), id: "faster.stats.none")
                    } else {
                        FasterStatsFigures(summary: summary, period: period, today: today, wide: wide) { model.openJournalDay($0) }
                    }
                } else {
                    reading(checkIns.progress)
                }
                Text(Self.counted)
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("faster.stats.counted")
            }
        )
    }

    private var periodPicker: some View {
        Picker("Period", selection: Binding(get: { period }, set: { keptPeriod = $0 })) {
            ForEach(FasterStats.periods, id: \.self) { days in
                Text(FasterStats.periodName(days)).tag(days)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 420)
        .accessibilityIdentifier("faster.stats.period")
    }

    /// While the period's days are read for the first time: how far, and no figure.
    private func reading(_ progress: FasterCheckIns.Progress?) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(progress.map { "Reading \($0.done) of \($0.of) days…" } ?? "Reading your journal days…")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
                .monospacedDigit()
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("faster.stats.reading")
    }

    private func line(_ words: String, id: String) -> some View {
        Text(words)
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
            .accessibilityIdentifier(id)
    }
}

/// A stage's colour: his note's seven hues in his order, green at Restoration to red at the last stage, each
/// set for the paper it stands on so a bar or an arc is at least 3 to 1 against its card (his note's yellow was
/// 1.3 to 1 on the light card, its green 2.5 to 1 on the dark one: the branch review, 2026-12-05). Colour
/// never carries a figure alone: every bar, arc and dot has its stage's name, number or letter beside it.
enum FasterStageColor {
    private static let colors: [Color] = [
        Theme.adaptive("#008000", "#3aa63a"), Theme.adaptive("#4ca100", "#63b320"), Theme.adaptive("#729800", "#98c300"),
        Theme.adaptive("#a68c00", "#e5e500"), Theme.adaptive("#d27400", "#e59900"), Theme.adaptive("#e54b00", "#f0683a"),
        Theme.adaptive("#cc0000", "#e8574a"),
    ]
    static func of(_ stage: Int) -> Color { colors.indices.contains(stage) ? colors[stage] : Theme.faint }
}

/// The figures of a period with at least one check-in.
struct FasterStatsFigures: View {
    let summary: FasterStats.Summary
    let period: Int
    let today: String
    let wide: Bool
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            tiles
            if wide {
                HStack(alignment: .top, spacing: 18) {
                    byStage.frame(maxWidth: .infinity, alignment: .topLeading)
                    overTime.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                HStack(alignment: .top, spacing: 18) {
                    top.frame(maxWidth: .infinity, alignment: .topLeading)
                    recent.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                byStage
                overTime
                top
                recent
            }
        }
    }

    // MARK: In this period

    private var tiles: some View {
        let furthest = summary.furthestStage.map { FasterStats.stageName($0) } ?? "–"
        let items: [(String, String, String)] = [
            ("Check-ins", "\(summary.checkIns)", "faster.stats.checkIns"),
            ("Restoration days", "\(summary.restorationDays) of \(summary.checkIns)", "faster.stats.restoration"),
            ("Average stage, 1 to \(summary.byStage.count)", FasterStats.average(summary.averageStage), "faster.stats.average"),
            ("Furthest stage", furthest, "faster.stats.furthest"),
        ]
        return VStack(alignment: .leading, spacing: 8) {
            heading("In this period")
            if wide {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items.indices, id: \.self) { index in tile(items[index].0, items[index].1, id: items[index].2) }
                }
            } else {
                VStack(spacing: 10) {
                    HStack(alignment: .top, spacing: 10) { tile(items[0].0, items[0].1, id: items[0].2); tile(items[1].0, items[1].1, id: items[1].2) }
                    HStack(alignment: .top, spacing: 10) { tile(items[2].0, items[2].1, id: items[2].2); tile(items[3].0, items[3].1, id: items[3].2) }
                }
            }
        }
    }

    private func tile(_ label: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(Theme.display(value.count > 12 ? 17 : 26))
                .foregroundStyle(Theme.ink)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            Text(label)
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
        .studyCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityIdentifier(id)
    }

    // MARK: Behaviours by stage

    private var byStage: some View {
        let stages = Array(summary.byStage.enumerated())
        // One stage alone is a whole ring: the gap between arcs would leave a notch in it.
        let arcs = WordConcordance.arcs(summary.byStage, gap: summary.byStage.filter { $0 > 0 }.count > 1 ? 0.012 : 0)
        return VStack(alignment: .leading, spacing: 10) {
            heading("Behaviours by stage")
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 22) {
                    ring(arcs)
                    legend(stages).frame(minWidth: 220, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 14) {
                    ring(arcs)
                    legend(stages)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("faster.stats.byStage")
    }

    private func ring(_ arcs: [WordConcordance.Arc]) -> some View {
        ZStack {
            Circle().stroke(Theme.rule.opacity(0.5), lineWidth: 16)
            ForEach(Array(arcs.enumerated()), id: \.offset) { stage, arc in
                if arc.end > arc.start {
                    Circle()
                        .trim(from: arc.start, to: arc.end)
                        .stroke(FasterStageColor.of(stage), style: StrokeStyle(lineWidth: 16, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
            }
            VStack(spacing: 0) {
                Text("\(summary.behaviours)").font(Theme.display(24)).foregroundStyle(Theme.ink).monospacedDigit()
                Text(summary.behaviours == 1 ? "behaviour" : "behaviours").font(.caption2).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: 124, height: 124)
        .padding(8)
        .accessibilityHidden(true)
    }

    private func legend(_ stages: [(offset: Int, element: Int)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(stages, id: \.offset) { stage, count in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(FasterStageColor.of(stage)).frame(width: 10, height: 10)
                    // The stage's number, the key to Average stage and to the bars' scale.
                    Text("\(stage + 1)").font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                    Text(FasterStats.stageName(stage)).font(.subheadline).foregroundStyle(count > 0 ? Theme.ink : Theme.muted)
                    Spacer(minLength: 8)
                    Text("\(count)").font(.subheadline).foregroundStyle(count > 0 ? Theme.ink : Theme.faint).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Stage \(stage + 1), \(FasterStats.stageName(stage))")
                .accessibilityValue("\(count)")
                .accessibilityIdentifier("faster.stats.stage.\(stage)")
            }
        }
    }

    // MARK: Stage over time

    private var overTime: some View {
        let first = FasterStats.firstDay(of: period, through: today)
        let stages = summary.byStage.count
        let bars = summary.bars
        return VStack(alignment: .leading, spacing: 10) {
            heading("Stage over time")
            HStack(alignment: .top, spacing: 8) {
                // The scale: the last stage's number and letter on top; Restoration's 1 where its bar ends, a
                // seventh of the way up, not on the line.
                VStack(alignment: .trailing) {
                    Text("\(stages) \(FasterStats.shortName(stages - 1))")
                    Spacer(minLength: 0)
                    Text("1").padding(.bottom, 132 / CGFloat(max(1, stages)) - 6)
                }
                .font(.caption2)
                .foregroundStyle(Theme.muted)
                .frame(height: 132)
                // One canvas, a slot a day: a day without a check-in leaves its slot empty.
                Canvas { context, size in
                    let slot = size.width / CGFloat(max(1, period))
                    let width = max(1, min(slot - (slot > 4 ? 2 : 0.5), 16))
                    context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(Theme.rule))
                    for bar in bars {
                        guard let at = FasterStats.days(from: first, to: bar.day), at >= 0, at < period else { continue }
                        let height = (size.height - 2) * CGFloat(bar.stage + 1) / CGFloat(max(1, stages))
                        let rect = CGRect(x: CGFloat(at) * slot + (slot - width) / 2, y: size.height - 1 - height, width: width, height: height)
                        context.fill(Path(roundedRect: rect, cornerRadius: min(2, width / 2)), with: .color(FasterStageColor.of(bar.stage)))
                    }
                }
                .frame(height: 132)
                .frame(maxWidth: .infinity)
            }
            HStack {
                Text(FasterStats.shortDay(first))
                Spacer()
                Text("Today")
            }
            .font(.caption2)
            .foregroundStyle(Theme.muted)
            .padding(.leading, 34)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stage over time")
        .accessibilityValue("\(bars.count == 1 ? "1 check-in" : "\(bars.count) check-ins") in the last \(period) days")
        .accessibilityIdentifier("faster.stats.overTime")
    }

    // MARK: Most frequent behaviours

    static func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }

    private var top: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Most frequent behaviours")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(summary.top.enumerated()), id: \.element.id) { index, row in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(row.words)
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        // On how many days: at the row's end and named, where a bare number in front read as a rank.
                        Text(Self.days(row.count))
                            .font(Theme.small)
                            .foregroundStyle(Theme.muted)
                            .monospacedDigit()
                        stageMark(row.stage)
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.words)
                    .accessibilityValue("\(Self.days(row.count)), \(FasterStats.stageName(row.stage))")
                    .accessibilityIdentifier("faster.stats.top.\(index)")
                    if index < summary.top.count - 1 { Divider().overlay(Theme.rule.opacity(0.6)) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard()
    }

    // MARK: Recent check-ins

    private var recent: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Recent check-ins")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(summary.recent.enumerated()), id: \.element.id) { index, row in
                    Button { open(row.day) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(JournalDays.heading(row.day, today: today))
                                .font(.subheadline)
                                .foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            Text(row.behaviours == 1 ? "1 behaviour" : "\(row.behaviours) behaviours")
                                .font(Theme.small)
                                .foregroundStyle(Theme.muted)
                                .monospacedDigit()
                            stageMark(row.stage)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Theme.faint)
                        }
                        .padding(.vertical, 8)
                        .frame(minHeight: Device.isPhone ? 44 : 0)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(JournalDays.heading(row.day, today: today))
                    .accessibilityValue("\(FasterStats.stageName(row.stage)), \(row.behaviours == 1 ? "1 behaviour" : "\(row.behaviours) behaviours")")
                    .accessibilityHint("Opens that day’s page")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("faster.stats.recent.\(row.day)")
                    if index < summary.recent.count - 1 { Divider().overlay(Theme.rule.opacity(0.6)) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard()
    }

    // MARK: Parts

    private func heading(_ words: String) -> some View {
        Text(words)
            .font(.caption2.weight(.semibold))
            .tracking(1.8)
            .textCase(.uppercase)
            .foregroundStyle(Theme.muted)
            .accessibilityAddTraits(.isHeader)
    }

    /// A stage at a row's end: its colour and its short name (its letter; Restoration in full).
    private func stageMark(_ stage: Int) -> some View {
        HStack(spacing: 5) {
            Circle().fill(FasterStageColor.of(stage)).frame(width: 8, height: 8)
            Text(FasterStats.shortName(stage)).font(Theme.small).foregroundStyle(Theme.muted)
        }
        .fixedSize()
    }
}
