import SwiftUI

/// Side by side (lane renderings-side-by-side): up to three Bibles' renderings of the word studied,
/// opened from the line under the ring ("ESV here: steadfast love · NIV here: love"). The Bible the
/// study was opened from is always one; the others are this device's choice (`viewDefaults`).
enum SideBySide {
    /// Whether Side by side is open, and the Bibles chosen besides the study's own
    /// (`Renderings.comparedSetting`), this device's view settings.
    static let openKey = "wordStudy.sideBySide"
    static let biblesKey = "wordStudy.sideBySideBibles"
}

/// The chips choosing the Bibles: each Bible that renders the word, the study's own always on, a
/// fourth refused while three are.
struct SideBySideChooser: View {
    let available: [Renderings.Bible]
    let counted: Renderings.Bible
    @Binding var setting: String

    private var shown: [Renderings.Bible] {
        Renderings.compared(counted, chosen: Renderings.comparedFromSetting(setting), available: available)
    }


    var body: some View {
        let shown = shown
        let full = Renderings.compareIsFull(shown, available: available)
        VStack(alignment: .leading, spacing: 4) {
            FlowLayout(spacing: 6) {
                ForEach(available) { bible in
                    let on = shown.contains(bible)
                    let cannotAdd = !on && full
                    Button {
                        var next = shown
                        if on { next.removeAll { $0 == bible } } else { next.append(bible) }
                        setting = Renderings.comparedSetting(next, counted: counted)
                    } label: {
                        Label(bible.rawValue, systemImage: on ? "checkmark" : "plus")
                            .font(Theme.small)
                    }
                    .buttonStyle(on ? PillButtonStyle.pill(.original, compact: true) : PillButtonStyle(look: .quiet, compact: true))
                    .disabled(bible == counted || cannotAdd)
                    // A pill that can't be added looks it (PillButtonStyle has no look of its own for that).
                    .opacity(cannotAdd ? 0.45 : 1)
                    .accessibilityIdentifier("sideBySide.\(bible.rawValue)")
                    .accessibilityValue(on ? "on" : "off")
                    .accessibilityHint(bible == counted ? "The Bible this study was opened from" : cannotAdd ? Renderings.compareFullReason : "")
                }
            }
            if full {
                Text(Renderings.compareFullReason).font(Theme.small).foregroundStyle(Theme.muted).accessibilityIdentifier("sideBySide.full")
            }
        }
    }
}

/// How each chosen Bible renders the word: a column each, its most used renderings with counts and
/// the one in this verse marked Here; side by side when the space offered allows, stacked when not.
struct SideBySideColumns: View {
    let bibles: [Renderings.Bible]
    let breakdowns: [Renderings.Bible: Renderings.Breakdown]
    /// Each Bible's rendering in the verse the study was opened from.
    let here: [Renderings.Bible: String]
    static let shown = 5

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) {
                ForEach(bibles) { column($0).fixedSize(horizontal: true, vertical: false) }
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(bibles) { column($0) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sideBySide.columns")
    }

    private func column(_ bible: Renderings.Bible) -> some View {
        let words = breakdowns[bible]?.renderings.filter { !$0.unrendered } ?? []
        return VStack(alignment: .leading, spacing: 5) {
            Text(bible.rawValue).font(Theme.label).foregroundStyle(ContentKind.original.color)
            if words.isEmpty {
                Text("Not linked").font(Theme.small).foregroundStyle(Theme.muted)
            }
            ForEach(words.prefix(Self.shown)) { r in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(r.label).font(.study(14)).foregroundStyle(Theme.ink)
                    if here[bible] == r.label { HereBadge() }
                    Spacer(minLength: 4)
                    Text(r.count.formatted()).font(Theme.small).monospacedDigit().foregroundStyle(Theme.muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(bible.rawValue): \(r.label), \(r.count) times" + (here[bible] == r.label ? ", here" : ""))
            }
            if words.count > Self.shown {
                Text("and \(words.count - Self.shown) more").font(Theme.small).foregroundStyle(Theme.muted)
            }
        }
        .frame(minWidth: 110, alignment: .leading)
    }
}

/// An Every use row's words in the chosen Bibles (its verse's uses of the word, in order), a plum dot
/// where their English differs.
struct SideBySideWords: View {
    let bibles: [Renderings.Bible]
    let rows: [Renderings.SideBySide.Row]
    let differs: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(differs ? ContentKind.original.color : .clear).frame(width: 6, height: 6)
                .accessibilityHidden(true)
            FlowLayout(spacing: 10) {
                ForEach(bibles) { bible in
                    (Text("\(bible.rawValue) ").foregroundStyle(Theme.muted) + Text(Renderings.SideBySide.words(bible, rows))
                        .foregroundStyle(Theme.ink))
                        .font(Theme.small)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(differs ? "differs" : "")
        .accessibilityIdentifier("sideBySide.words")
    }
}

/// What Side by side shows, for the rows under it (Where else it's used, Every use): their words in
/// the chosen Bibles, and only the verses whose English differs when that's asked.
struct SideBySideShown: Equatable {
    var compared: Renderings.SideBySide
    var byPlace: [String: [Renderings.SideBySide.Row]]
    var onlyDiffering: Bool

    init(_ compared: Renderings.SideBySide, onlyDiffering: Bool) {
        self.compared = compared
        byPlace = compared.byPlace
        self.onlyDiffering = onlyDiffering
    }

    func differs(_ place: ReferenceData.Place) -> Bool {
        byPlace[place.id]?.contains { compared.differs($0) } ?? false
    }

    /// Whether a verse stays in the lists: all of them, or with "Only where the English differs" those that do.
    func keeps(_ place: ReferenceData.Place) -> Bool { !onlyDiffering || differs(place) }
}

private struct SideBySideKey: EnvironmentKey {
    static let defaultValue: SideBySideShown? = nil
}

extension EnvironmentValues {
    /// Side by side, while it's open on the word study.
    var sideBySide: SideBySideShown? {
        get { self[SideBySideKey.self] }
        set { self[SideBySideKey.self] = newValue }
    }
}

/// A verse row's words in the chosen Bibles while Side by side is open; nothing otherwise.
struct SideBySideRowWords: View {
    @Environment(\.sideBySide) private var shown
    let place: ReferenceData.Place

    var body: some View {
        if let shown {
            SideBySideWords(bibles: shown.compared.bibles, rows: shown.byPlace[place.id] ?? [], differs: shown.differs(place))
        }
    }
}
