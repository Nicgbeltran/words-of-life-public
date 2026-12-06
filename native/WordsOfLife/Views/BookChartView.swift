import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Book Chart (lane w1-bookpage; newcomer audit § 5.5): his outline paragraphs as columns, left to
/// right, wrapping into rows; divisions as bands over their columns; the purpose and key verses above.
/// Grouping is select-and-group, never a drag (a drag in a tile competes with the tab drag and the
/// iPad's hold-to-lift): Select, click or tap columns (Shift-click a run on the Mac), Group as
/// Division; Done or Escape leaves Select. On the iPhone the chart is a list to read.
struct BookChartPage: View {
    @Environment(AppModel.self) private var model
    let book: String
    @State private var outline: BookOutline.Built?
    @State private var selecting = false
    @State private var selected = Set<Int>()
    @State private var anchor: Int?
    @State private var exporting = false

    static let columnWidth: CGFloat = 132
    static let columnHeight: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            head
            if let outline {
                if Device.isPhone { AnyView(BookChartList(book: book, outline: outline)) } else { AnyView(chart(outline)) }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .frontTask(id: "\(book)|\(model.revision)") {
            outline = model.bookOutline(book)
            // A selection made before a change keeps only columns that still exist.
            selected = selected.filter { $0 < (outline?.paragraphs.count ?? 0) }
        }
        .sheet(isPresented: $exporting) { if let outline { BookChartExportSheet(outline: outline) } }
        // Its own id would replace every column's and button's (an id on a container does), so it contains them.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bookchart.page")
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(book).font(.reading(26))
                Spacer()
                Button { exporting = true } label: { Label("Print or Export PDF", systemImage: "square.and.arrow.up").lineLimit(1) }
                    .buttonStyle(.borderless)
                    .disabled(outline == nil)
                    .accessibilityIdentifier("bookchart.export")
            }
            // Select and its controls on their own row: beside the title, a tile beside the Bible
            // squeezed "Group as Division" into four lines (seen on the iPad simulator).
            if !Device.isPhone, outline != nil { AnyView(selectControls) }
            if let outline {
                if !outline.purpose.isEmpty { Text(outline.purpose).font(.study(15)).italic() }
                else { Text("Write the book's purpose on Book Overview.").font(.caption).foregroundStyle(Theme.muted) }
                if !outline.keyVerses.isEmpty {
                    FlowLayout {
                        Text("Key verses:").font(.caption).foregroundStyle(Theme.muted)
                        ForEach(outline.keyVerses) { k in
                            Button(k.reference(book)) { model.leaveBookPage { model.goTo(k.reference(book)) } }.buttonStyle(.borderless).font(.caption)
                        }
                    }
                }
            }
        }
    }

    private var selectControls: some View {
        HStack(spacing: 10) {
            if selecting {
                Button("Group as Division", action: group)
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("bookchart.group")
                Button("Done") { leaveSelect() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("bookchart.done")
                Text("\(selected.count) selected").font(.caption).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("bookchart.count")
            } else {
                Button("Select") { selecting = true }
                    .accessibilityIdentifier("bookchart.select")
            }
        }
        .buttonStyle(.bordered)
    }

    private func chart(_ outline: BookOutline.Built) -> some View {
        ChartRows { width in
            let perRow = max(1, Int(width / Self.columnWidth))
            VStack(alignment: .leading, spacing: 14) {
                ForEach(BookOutline.rows(columns: outline.paragraphs.count, perRow: perRow), id: \.lowerBound) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        bands(row, outline)
                        HStack(spacing: 0) {
                            ForEach(Array(row), id: \.self) { i in column(i, outline.paragraphs[i]) }
                        }
                    }
                }
            }
        }
    }

    /// The division bands over one row, and a gap where a column is in none.
    private func bands(_ row: Range<Int>, _ outline: BookOutline.Built) -> some View {
        let parts = BookOutline.bands(in: row, divisions: outline.divisions)
        var pieces: [(id: String, width: CGFloat, band: (division: BookOutline.Division, columns: Range<Int>, continued: Bool)?)] = []
        var i = row.lowerBound
        while i < row.upperBound {
            if let b = parts.first(where: { $0.columns.lowerBound == i }) {
                pieces.append(("d\(i)", CGFloat(b.columns.count) * Self.columnWidth, b))
                i = b.columns.upperBound
            } else {
                pieces.append(("g\(i)", Self.columnWidth, nil))
                i += 1
            }
        }
        return HStack(spacing: 0) {
            ForEach(pieces, id: \.id) { piece in
                if let band = piece.band {
                    Menu {
                        Button("Rename…") { rename(band.division) }
                        Button("Ungroup") {
                            do { try model.actions.ungroupDivision(book: book, entryID: band.division.entryID); model.changed() } catch { model.report(error) }
                        }
                    } label: {
                        Text((band.division.title.isEmpty ? "Division" : band.division.title) + (band.continued ? " (continued)" : ""))
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.onAccent).lineLimit(1)
                            .padding(.horizontal, 6).frame(width: piece.width - 4, height: 22, alignment: .leading)
                            .background(Rectangle().fill(Theme.accent))
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .frame(width: piece.width)
                    .accessibilityIdentifier("bookchart.division.\(band.division.start.label)")
                } else {
                    Color.clear.frame(width: piece.width, height: 22)
                }
            }
        }
    }

    private func column(_ i: Int, _ p: BookOutline.Paragraph) -> some View {
        let isSelected = selected.contains(i)
        return Button { tap(i, p) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(p.range).font(.caption2.monospacedDigit()).foregroundStyle(Theme.muted)
                Text(p.shown.isEmpty ? "—" : p.shown).font(.callout).italic(!p.isHis)
                    .foregroundStyle(p.isHis ? Theme.ink : Theme.muted)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: Self.columnWidth - 4, height: Self.columnHeight, alignment: .topLeading)
            .background(Rectangle().fill(isSelected ? Theme.accentWash : Theme.card))
            .overlay(Rectangle().strokeBorder(isSelected ? Theme.accent : Theme.rule, lineWidth: isSelected ? 2 : 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: Self.columnWidth)
        .contextMenu {
            Button("Open in the Bible") { model.goTo("\(book) \(p.start.label)") }
            Button("Rename on Book Overview") { model.openBookOverview(book, part: .overview) }
        }
        .accessibilityIdentifier("bookchart.column.\(p.start.label)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tap(_ i: Int, _ p: BookOutline.Paragraph) {
        guard selecting else { model.goTo("\(book) \(p.start.label)"); return }
        #if os(macOS)
        let shift = NSEvent.modifierFlags.contains(.shift)
        #else
        let shift = false
        #endif
        if shift, let anchor {
            selected = Set(min(anchor, i)...max(anchor, i))
        } else if selected.contains(i) {
            selected.remove(i)
        } else {
            selected.insert(i)
            anchor = i
        }
    }

    private func group() {
        guard let outline, let lo = selected.min(), let hi = selected.max() else { return }
        do {
            try model.actions.groupDivision(book: book, outline: outline, from: lo, through: hi)
            model.changed()
            leaveSelect()
        } catch { model.report(error) }
    }

    private func leaveSelect() {
        selecting = false
        selected = []
        anchor = nil
    }

    private func rename(_ d: BookOutline.Division) {
        model.naming = NamingRequest(title: "Rename Division", detail: "\(book) \(d.start.label)–\(d.end.label)", initial: d.title) { name in
            do { try model.actions.renameDivision(book: book, entryID: d.entryID, title: name, basedOn: d.version); model.changed() }
            catch { model.report(error) }
        }
    }
}

/// Lays its content out at the width the page offers (a flexible frame read before use, so what the
/// rows show never feeds back into the width: native/AGENTS.md › Layout).
private struct ChartRows<Content: View>: View {
    @ViewBuilder let content: (CGFloat) -> Content
    @State private var width: CGFloat = 700

    var body: some View {
        content(width)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(BookChartPage.columnWidth, $0) }
    }
}

/// The iPhone's chart: divisions as sections, paragraphs as rows (editing is on Book Overview).
struct BookChartList: View {
    @Environment(AppModel.self) private var model
    let book: String
    let outline: BookOutline.Built

    var body: some View {
        let groups = Self.groups(outline)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(groups, id: \.id) { g in
                VStack(alignment: .leading, spacing: 6) {
                    if let title = g.title { Text(title.isEmpty ? "Division" : title).font(.headline).foregroundStyle(Theme.accent) }
                    ForEach(g.paragraphs, id: \.self) { i in
                        let p = outline.paragraphs[i]
                        Button { model.leaveBookPage { model.goTo("\(book) \(p.start.label)") } } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Text(p.range).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted).frame(width: 64, alignment: .leading)
                                Text(p.shown.isEmpty ? "—" : p.shown).italic(!p.isHis).foregroundStyle(p.isHis ? Theme.ink : Theme.muted)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Runs of paragraphs: each division's, and those between divisions (no title).
    static func groups(_ o: BookOutline.Built) -> [(id: Int, title: String?, paragraphs: [Int])] {
        var out: [(id: Int, title: String?, paragraphs: [Int])] = []
        var i = 0
        while i < o.paragraphs.count {
            if let d = o.divisions.first(where: { $0.paragraphs.lowerBound == i }) {
                out.append((i, d.title, Array(d.paragraphs)))
                i = d.paragraphs.upperBound
            } else {
                let next = o.divisions.first { $0.paragraphs.lowerBound > i }?.paragraphs.lowerBound ?? o.paragraphs.count
                out.append((i, nil, Array(i..<next)))
                i = next
            }
        }
        return out
    }
}
