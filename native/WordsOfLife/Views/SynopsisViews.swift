import SwiftUI

/// Side-by-Side Parallel & OT-in-NT Synopsis view (Wave 3, Decision 211):
/// compares the source passage (NASB95) beside every parallel or OT passage (NASB95) and
/// Brenton's Septuagint (English + Greek) with interactive word-diff highlighting.
struct SynopsisPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    let book: String
    let chapter: Int
    let start: Int
    let end: Int
    let close: () -> Void

    @State private var report: OTInNTSynopsis.Report?
    @State private var loading = true
    @State private var highlightDiff = true
    @State private var showGreek = true

    private var wide: Bool {
        #if os(iOS)
        sizeClass != .compact
        #else
        true
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Side-by-Side Synopsis",
                subtitle: "\(start == end ? "\(book) \(chapter):\(start)" : "\(book) \(chapter):\(start)–\(end)") — parallel passages and Old Testament quotations alongside Brenton’s Septuagint."
            )

            controlsBar

            if loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading parallels & Septuagint…").font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            } else if let report {
                if !report.harmonySections.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("IN ROBERTSON’S HARMONY").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(report.harmonySections.prefix(4)) { section in
                                    PushLink(value: OpenLibrary.Page.harmony(section.id)) {
                                        Label("§ \(section.label) \(section.title)", systemImage: "rectangle.split.3x1")
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                            .background(Theme.accent.opacity(0.12), in: Capsule())
                                            .foregroundStyle(Theme.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                if report.rows.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("No parallel passages or OT-in-NT quotations listed for \(report.sourceLabel).", systemImage: "rectangle.split.3x1")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("Parallels are indexed for the Gospels, Samuel–Kings–Chronicles, and Old Testament quotations in the New Testament.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                } else {
                    ForEach(report.rows) { row in
                        synopsisCard(report: report, row: row)
                    }
                }

                if !report.licence.isEmpty {
                    Attribution(report.licence)
                }
            }
        }
        .task(id: "\(book)|\(chapter)|\(start)|\(end)") {
            loading = true
            let lib = model.openLibrary
            let bible = model.library
            let b = book, c = chapter, s = start, e = end
            let loaded = await Task.detached(priority: .userInitiated) {
                OTInNTSynopsis.load(book: b, chapter: c, start: s, end: e, openLibrary: lib, library: bible)
            }.value
            guard !Task.isCancelled else { return }
            report = loaded
            loading = false
        }
    }

    private var controlsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Toggle("Highlight word differences", isOn: $highlightDiff)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityIdentifier("synopsis.diffToggle")
                Toggle("LXX Greek", isOn: $showGreek)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityIdentifier("synopsis.greekToggle")
                Spacer(minLength: 0)
            }
            if highlightDiff {
                HStack(spacing: 12) {
                    legendSwatch(label: "Shared wording", color: diffColor(.shared))
                    legendSwatch(label: "Matches Septuagint (LXX)", color: diffColor(.matchesLXX))
                    legendSwatch(label: "Unique wording", color: diffColor(.unique))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func legendSwatch(label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 12, height: 10)
            Text(label)
        }
    }

    private func synopsisCard(report: OTInNTSynopsis.Report, row: OTInNTSynopsis.ParallelRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(row.setLabel)  ∥  \(row.ref.label)")
                    .font(.callout.weight(.semibold))
                Spacer()
                if highlightDiff {
                    Text("\(row.diff.sharedCount) shared" + (row.diff.lxxOnlyCount > 0 ? " · \(row.diff.lxxOnlyCount) LXX" : ""))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if wide {
                HStack(alignment: .top, spacing: 14) {
                    columnBox(
                        title: "\(report.sourceLabel) (\(StudyBible.id))",
                        onOpen: {
                            close()
                            model.show(PassageRef(book: report.book, chapter: report.chapter, verse: report.start, endVerse: report.end == report.start ? nil : report.end))
                        },
                        tokens: highlightDiff ? row.diff.sourceTokens : [SynopsisDiff.Token(text: report.sourceVerses.map(\.text).joined(separator: " "), highlight: .neutral)]
                    )
                    Divider()
                    columnBox(
                        title: "\(row.ref.label) (\(StudyBible.id))",
                        onOpen: {
                            close()
                            model.show(row.ref.opening)
                        },
                        tokens: highlightDiff ? row.diff.parallelTokens : [SynopsisDiff.Token(text: row.parallelVerses.map(\.2).joined(separator: " "), highlight: .neutral)]
                    )
                    if row.hasLXX {
                        Divider()
                        lxxColumnBox(row: row)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    columnBox(
                        title: "\(report.sourceLabel) (\(StudyBible.id))",
                        onOpen: {
                            close()
                            model.show(PassageRef(book: report.book, chapter: report.chapter, verse: report.start, endVerse: report.end == report.start ? nil : report.end))
                        },
                        tokens: highlightDiff ? row.diff.sourceTokens : [SynopsisDiff.Token(text: report.sourceVerses.map(\.text).joined(separator: " "), highlight: .neutral)]
                    )
                    Divider()
                    columnBox(
                        title: "\(row.ref.label) (\(StudyBible.id))",
                        onOpen: {
                            close()
                            model.show(row.ref.opening)
                        },
                        tokens: highlightDiff ? row.diff.parallelTokens : [SynopsisDiff.Token(text: row.parallelVerses.map(\.2).joined(separator: " "), highlight: .neutral)]
                    )
                    if row.hasLXX {
                        Divider()
                        lxxColumnBox(row: row)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.rule, lineWidth: 0.5))
    }

    private func columnBox(title: String, onOpen: @escaping () -> Void, tokens: [SynopsisDiff.Token]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onOpen) {
                Text(title).font(.caption.bold()).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            DiffTokensText(tokens: tokens, scheme: scheme)
                .font(.reading(15))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lxxColumnBox(row: OTInNTSynopsis.ParallelRow) -> some View {
        let label = row.lxxVerses.first?.lxx ?? row.ref.label
        return VStack(alignment: .leading, spacing: 6) {
            Text("Brenton LXX (\(label))")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            if !row.lxxEnglishJoined.isEmpty {
                DiffTokensText(
                    tokens: highlightDiff ? row.diff.lxxTokens : [SynopsisDiff.Token(text: row.lxxEnglishJoined, highlight: .neutral)],
                    scheme: scheme
                )
                .font(.reading(14))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
            if showGreek, !row.lxxGreekJoined.isEmpty {
                Text(row.lxxGreekJoined)
                    .font(.reading(13))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func diffColor(_ kind: SynopsisDiff.Highlight) -> Color {
        DiffTokensText.backgroundColor(for: kind, scheme: scheme)
    }
}

/// Renders `[SynopsisDiff.Token]` cleanly as an `AttributedString` with gentle, readable diff washes.
struct DiffTokensText: View {
    let tokens: [SynopsisDiff.Token]
    let scheme: ColorScheme

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        for token in tokens {
            var part = AttributedString(token.text)
            if token.highlight != .neutral {
                part.backgroundColor = Self.backgroundColor(for: token.highlight, scheme: scheme)
            }
            out += part
        }
        return out
    }

    static func backgroundColor(for kind: SynopsisDiff.Highlight, scheme: ColorScheme) -> Color {
        switch kind {
        case .neutral: return .clear
        case .shared:
            let pair = ChapterLayout.highlightColors["green"]!
            return Color(hex: scheme == .dark ? pair.dark : pair.light).opacity(scheme == .dark ? 0.65 : 0.72)
        case .matchesLXX:
            let pair = ChapterLayout.highlightColors["blue"]!
            return Color(hex: scheme == .dark ? pair.dark : pair.light).opacity(scheme == .dark ? 0.75 : 0.85)
        case .unique:
            let pair = ChapterLayout.highlightColors["gold"]!
            return Color(hex: scheme == .dark ? pair.dark : pair.light).opacity(scheme == .dark ? 0.55 : 0.65)
        }
    }
}
