import SwiftUI

/// Robertson's Harmony of the Gospels (Model/Harmony.swift): its parts and sections in his order,
/// and a section with the Gospels side by side in your NASB95 (on the Mac and a full-width iPad
/// one column each; on a narrow iPad or iPhone one Gospel at a time, or all of them one under
/// another). Opened from the sidebar, Study › Harmony of the Gospels… (⇧⌘J), and from a Gospel
/// passage's Parallels tab. The order and dates are Robertson's reconstruction, and it says so.

/// The harmony's parts and sections, with a filter by words, number or passage.
struct HarmonyPage: View {
    @Environment(AppModel.self) private var model
    @State private var filter = ""

    var body: some View {
        let lib = model.openLibrary
        let parts = lib.harmonyParts()
        let wanted = filter.trimmingCharacters(in: .whitespaces).lowercased()
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Harmony of the Gospels",
                       subtitle: "A. T. Robertson (1922), on John A. Broadus’s harmony: the Gospels’ accounts in 184 sections, each opening "
                       + "the Gospels side by side in your \(StudyBible.id). The order and the dates are Robertson’s reconstruction, not established fact.")
            TextField("Find a section: words, a number or a passage (feeding, 72, John 6)", text: $filter)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            if parts.isEmpty {
                Text("Robertson’s Harmony isn’t in the open library on this device yet.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(parts) { part in
                let sections = part.sections.filter { s in
                    wanted.isEmpty || s.label.lowercased() == wanted || s.title.lowercased().contains(wanted)
                        || s.refs.contains { $0.label.lowercased().hasPrefix(wanted) }
                }
                if !sections.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(part.label). \(part.title)").font(.reading(18))
                        if !part.period.isEmpty { Text(part.period).font(.caption).foregroundStyle(.secondary) }
                        ForEach(sections) { s in
                            PushLink(value: OpenLibrary.Page.harmony(s.id)) { HarmonyRowLabel(section: s) }
                                .buttonStyle(.plain)
                                .padding(.leading, s.parent == nil ? 0 : 22)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            if let source = lib.sources(kind: "harmony").first { Attribution(OpenLibrary.credit(source)) }
        }
    }
}

struct HarmonyRowLabel: View {
    let section: OpenLibrary.HarmonySection

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("§ \(section.label)").font(.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(minWidth: 44, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(section.title).font(.reading(15)).multilineTextAlignment(.leading)
                if !section.refs.isEmpty {
                    Text(section.refs.map(\.label).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// One section: the Gospels' accounts side by side in your NASB95, Robertson's notes on it, its
/// own parts (§ 54's and § 64's), and the sections before and after.
struct HarmonySectionPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    let id: String
    let close: () -> Void
    /// On a narrow screen, the Gospel shown ("" for all of them, one under another).
    @State private var gospel = ""
    /// Highlight shared vs. distinctive wording across parallel Gospel columns (Wave 3, Decision 211).
    @State private var compareWording = false

    struct Column: Identifiable {
        var book: String
        var refs: [OpenLibrary.Ref]
        var id: String { book }
    }

    /// Each book's passages, in Robertson's order of the columns (Mark, Matthew, Luke, John).
    private func columns(_ refs: [OpenLibrary.Ref]) -> [Column] {
        var found: [Column] = []
        for ref in refs {
            if let i = found.firstIndex(where: { $0.book == ref.book }) { found[i].refs.append(ref) } else { found.append(Column(book: ref.book, refs: [ref])) }
        }
        return found
    }

    private func columnDiffFrequencies(_ cols: [Column]) -> [String: Int] {
        guard compareWording, cols.count >= 2 else { return [:] }
        let texts: [String] = cols.map { col in
            col.refs.flatMap { ref in
                OpenLibrary.verses(of: ref) { model.library.verses($0, $1, $2, $3, $4) }.map(\.verse.text)
            }.joined(separator: " ")
        }
        return SynopsisDiff.columnFrequencies(for: texts)
    }

    var body: some View {
        if let detail = model.openLibrary.harmonySection(id) {
            let cols = columns(detail.section.refs)
            let freqs = columnDiffFrequencies(cols)
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "§ \(detail.section.label). \(detail.section.title)",
                           subtitle: detail.part.map { "\($0.label). \($0.title)" + ($0.period.isEmpty ? "" : " · \($0.period)") } ?? "")
                HStack(spacing: 12) {
                    Label("Robertson’s order and dates are his reconstruction, not established fact. The text is your \(StudyBible.id).",
                          systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if cols.count >= 2 {
                        Toggle("Compare wording", isOn: $compareWording)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .accessibilityIdentifier("harmony.compareWording")
                    }
                }
                if compareWording, cols.count >= 2 {
                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(DiffTokensText.backgroundColor(for: .shared, scheme: scheme))
                                .frame(width: 12, height: 10)
                            Text("Shared across Gospels")
                        }
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(DiffTokensText.backgroundColor(for: .unique, scheme: scheme))
                                .frame(width: 12, height: 10)
                            Text("Unique to this Gospel")
                        }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
                if !cols.isEmpty {
                    if wide || cols.count == 1 {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(cols) { col in
                                GospelColumn(refs: col.refs, frequencies: freqs, totalColumns: cols.count, close: close)
                                if col.book != cols.last?.book { Divider() }
                            }
                        }
                    } else {
                        Picker("Gospel", selection: $gospel) {
                            Text("All").tag("")
                            ForEach(cols) { Text($0.book).tag($0.book) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        ForEach(cols.filter { gospel.isEmpty || $0.book == gospel }) { col in
                            GospelColumn(refs: col.refs, frequencies: freqs, totalColumns: cols.count, close: close)
                        }
                    }
                }
                if !detail.children.isEmpty {
                    PageSection(title: "Its parts") {
                        ForEach(detail.children) { s in
                            PushLink(value: OpenLibrary.Page.harmony(s.id)) { HarmonyRowLabel(section: s) }.buttonStyle(.plain)
                        }
                    }
                }
                if let parent = detail.section.parent {
                    PushLink(value: OpenLibrary.Page.harmony(parent)) { Label("§ \(parent), the whole section", systemImage: "arrow.up") }
                        .buttonStyle(.borderless)
                }
                if !detail.notes.isEmpty {
                    PageSection(title: "Robertson’s notes") {
                        ForEach(Array(detail.notes.enumerated()), id: \.offset) { _, note in
                            Text(note).font(.study(14)).textSelection(.enabled).frame(maxWidth: 760, alignment: .leading)
                        }
                    }
                }
                HStack {
                    if let previous = detail.previous {
                        PushLink(value: OpenLibrary.Page.harmony(previous)) { Label("§ \(previous)", systemImage: "chevron.left") }
                    }
                    Spacer()
                    PushLink(value: OpenLibrary.Page.harmony(nil)) { Label("All sections", systemImage: "list.bullet") }
                    Spacer()
                    if let next = detail.next {
                        PushLink(value: OpenLibrary.Page.harmony(next)) { Label("§ \(next)", systemImage: "chevron.right") }
                    }
                }
                .buttonStyle(.borderless)
                if let source = detail.source { Attribution(OpenLibrary.credit(source) + " Robertson printed the Revised Version; it is in his book under Classic books.") }
            }
        } else {
            Text("That section isn’t in the open library.").foregroundStyle(.secondary)
        }
    }

    private var wide: Bool {
        #if os(iOS)
        sizeClass != .compact
        #else
        true
        #endif
    }
}

/// Verses as running text with small grey numbers, as the reader sets them (a chapter's number
/// where a passage runs on into the next): the Harmony's columns and Day by Day's reading.
struct NumberedVerses: View {
    let verses: [(chapter: Int, verse: OpenLibrary.Verse)]
    let firstChapter: Int
    var size: CGFloat = 15

    var body: some View {
        verses.reduce(Text("")) { text, v in
            let number = v.verse.verse == 1 && v.chapter != firstChapter ? "\(v.chapter):1" : "\(v.verse.verse)"
            return text + Text(number + "\u{2009}").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                + Text(v.verse.text + " ").font(.reading(size))
        }
    }
}

/// One Gospel's passages in a section, in your NASB95, each opening in the reader.
struct GospelColumn: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let refs: [OpenLibrary.Ref]
    var frequencies: [String: Int] = [:]
    var totalColumns: Int = 1
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(refs) { ref in
                let verses = OpenLibrary.verses(of: ref) { model.library.verses($0, $1, $2, $3, $4) }
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        close()
                        model.show(ref.opening)
                    } label: {
                        Text(ref.label).font(.callout.bold()).foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .help("Open \(ref.label) in the reader")
                    if verses.isEmpty {
                        Text("Not in your library on this device.").font(.caption).foregroundStyle(.secondary)
                    } else if !frequencies.isEmpty, totalColumns >= 2 {
                        DiffNumberedVerses(verses: verses, firstChapter: ref.chapter, frequencies: frequencies, totalColumns: totalColumns, scheme: scheme)
                    } else {
                        NumberedVerses(verses: verses, firstChapter: ref.chapter)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Renders numbered verses with shared/unique wording highlighted across Gospel columns.
private struct DiffNumberedVerses: View {
    let verses: [(chapter: Int, verse: OpenLibrary.Verse)]
    let firstChapter: Int
    let frequencies: [String: Int]
    let totalColumns: Int
    let scheme: ColorScheme
    var size: CGFloat = 15

    var body: some View {
        Text(attributed)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        for v in verses {
            let number = v.verse.verse == 1 && v.chapter != firstChapter ? "\(v.chapter):1" : "\(v.verse.verse)"
            var numAttr = AttributedString(number + "\u{2009}")
            numAttr.font = .caption2.weight(.semibold)
            numAttr.foregroundColor = .secondary
            out += numAttr

            for token in SynopsisDiff.highlightColumnText(v.verse.text, frequencies: frequencies, totalColumns: totalColumns) {
                var part = AttributedString(token.text)
                part.font = .reading(size)
                if token.highlight != .neutral {
                    part.backgroundColor = DiffTokensText.backgroundColor(for: token.highlight, scheme: scheme)
                }
                out += part
            }
            var space = AttributedString(" ")
            space.font = .reading(size)
            out += space
        }
        return out
    }
}
