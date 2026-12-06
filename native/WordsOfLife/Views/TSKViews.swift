import SwiftUI

/// The Cross refs tab by phrase (decision 110): each chosen verse's Treasury of Scripture Knowledge,
/// Enhanced as the book sets it. The words of the verse each group explains, in bold (the KJV's, which
/// the TSK keys to), then its references a line a group ("Rom 8:35–39; 5:3–4" / "Gen 50:20"), each a
/// link previewed and followed as everywhere (PassageLinks); its notes in the book's italics; and the
/// verses whose own entries point here, each with the words it points from, a few until Show all.
struct TSKEntriesView: View {
    @Environment(AppModel.self) private var model
    let place: VersePlace
    let entries: [(verse: Int, groups: [TSK.Group])]
    /// The verses whose "pointing here" list is open in full.
    @State private var allPointing: Set<Int> = []

    /// Reciprocal rows shown before Show all.
    static let pointingFirst = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(entries, id: \.verse) { entry in
                VStack(alignment: .leading, spacing: 10) {
                    if entries.count > 1 {
                        Text("Verse \(entry.verse)").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                    ForEach(Array(entry.groups.enumerated()), id: \.offset) { n, group in
                        groupView(group, verse: entry.verse, n: n)
                    }
                }
            }
        }
        .onChange(of: place) { allPointing = [] }
    }

    private func groupView(_ group: TSK.Group, verse: Int, n: Int) -> AnyView {
        switch group.kind {
        case .reciprocal: AnyView(pointingHere(group, verse: verse))
        case .note: AnyView(note(group))
        default: AnyView(phrase(group, n: n))
        }
    }

    /// The words of the verse in bold, then its references run on as the Treasury prints them
    /// ("we know  Rom 8:35–39; 5:3–4; Gen 50:20; Deut 8:2–3, 16; …").
    private func phrase(_ group: TSK.Group, n: Int) -> some View {
        PassageText(TSKText.paragraph(group))
            .font(.study(14))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kindEdge(.crossReference)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tsk.phrase.\(n)")
    }

    /// A note the TSK prints with a verse (a date, a psalm's title, a table), in its italics.
    private func note(_ group: TSK.Group) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if !group.heading.isEmpty {
                Text(group.heading).font(.reading(14).weight(.semibold)).foregroundStyle(Theme.ink)
            }
            ForEach(Array(group.lines.enumerated()), id: \.offset) { _, line in
                PassageText(TSKText.line(line)).font(.study(13)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The verses whose own entries point here (Morton's reciprocals), run on, each with the words
    /// it points from in italic ("Gen 42:36 all these things are against me; Exod 1:12 But the more; …"),
    /// or "the verse as a whole" for the TSK's italic General; a few until Show all.
    private func pointingHere(_ group: TSK.Group, verse: Int) -> some View {
        let all = allPointing.contains(verse)
        let lines = all ? group.lines : Array(group.lines.prefix(Self.pointingFirst))
        return VStack(alignment: .leading, spacing: 4) {
            Text("Pointing here · \(group.lines.count)").font(.caption.weight(.semibold)).foregroundStyle(ContentKind.crossReference.color)
                .help("Verses whose own entries in the Treasury point to this one, with the words they point from")
            PassageText(TSKText.pointing(lines, more: group.lines.count > lines.count))
                .font(.study(13.5)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if group.lines.count > lines.count {
                Button("Show all \(group.lines.count)") { allPointing.insert(verse) }
                    .font(.caption).buttonStyle(.borderless)
                    .accessibilityIdentifier("tsk.pointing.showAll")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tsk.pointing")
    }
}

/// A chapter's outline as the TSK opens it ("Rom 8:1, They that are in Christ, are free from
/// condemnation;"), folded under the verses' entries.
struct TSKOutline: View {
    let groups: [TSK.Group]

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(groups.flatMap(\.lines).enumerated()), id: \.offset) { _, line in
                    PassageText(TSKText.line(line)).font(.study(13)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 4)
        } label: {
            Text("The chapter in outline").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .accessibilityIdentifier("tsk.outline")
    }
}

extension View {
    /// The Treasury's references preview as Strongest first's rows do (decision 107): the verse in its
    /// NASB section, the section named, with the colours to highlight it, not the plain preview other
    /// references get.
    func crossReferencePreviews(_ model: AppModel) -> some View {
        transformEnvironment(\.passageLinks) { links in
            links.preview = { target, controls in
                AnyView(PassagePreview(target: target, controls: controls, section: true).environment(model))
            }
            links.tab = AppModel.showsPassageTabs ? { _ = model.showPassageInTab($0) } : nil
        }
    }
}
