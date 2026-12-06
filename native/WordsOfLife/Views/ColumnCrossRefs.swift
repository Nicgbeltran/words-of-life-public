import SwiftUI

// A verse's cross references in the commentary tab (lane Cross refs in the column; docs/lanes/
// xrefs-in-column.md). The author, 2026-11-01: "the cross references are blocking my ability to write
// and read, maybe make it a part of the commentary column, alongside the commentary notes". From
// decision 105 they stood beside every verse in the margin, over the room he writes in; now a band at
// the top of the linked commentary tab (and Every work's) holds them, on the verse the tab follows:
// folded, one line of the strongest as links ("Rom 6:14 · 2Cor 3:17 · +45 more"); open, every one
// with its words (CrossReferencesSection: By phrase, Strongest first, Select) and his own links in
// the chapter, at most half the tab. The Mac and the iPad only: the iPhone has no commentary tab,
// and its Notes › Cross refs stays the one list there. The doorway and the place it follows are in
// Model/ColumnCrossRefsPlace.swift (tested there).
//
// Lane used-in-the-nt (docs/lanes/used-in-the-nt.md): the band also says where the New Testament
// uses the verse ("Used in the New Testament: Matt 1:23 · Luke 1:27"), or on a New Testament verse
// which Old Testament texts it uses, from the library's `nt_uses` table (Model/NTUsesLine.swift).
// Folded it leads the one row, and the strongest line leaves out what it shows; open it's the first
// row, with Beale and Carson's discussion one click away.

/// A column tab with the band at its top and the tab's own view under it, given the rest. The band's
/// most is half of what the tab is given (read from the tab's frame, never from the band itself:
/// docs/ipad-reliability.md, the resize hang).
struct WithColumnCrossRefs<Content: View>: View {
    let place: VersePlace?
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                ColumnCrossRefs(place: place, width: geo.size.width, most: (geo.size.height / 2).rounded())
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
    }
}

/// The band: folded, a line of the strongest cross references as links; open, every one.
struct ColumnCrossRefs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.passageLinks) private var passageLinks
    let place: VersePlace?
    /// The tab's width and the band's most height, as the tab is given them.
    let width: CGFloat
    let most: CGFloat
    /// Open or folded, kept on this device (with the windows' other view settings, so a scratch
    /// run's choice never reaches the real app's).
    @AppStorage(AppModel.crossRefsOpenKey, store: AppModel.viewDefaults) private var open = false
    /// A folded label's preview: every cross reference previews first, Show in a Tab in it (lane xref-popup).
    @State private var peeking: PassageLinks.Target?
    /// The verses' count and strongest references, as a worker read them (nil until it has).
    @State private var found: Found?

    /// The strongest labels read for the folded line (more than a wide tab's line holds; it chooses).
    static let labels = 8

    var body: some View {
        if let place, model.reference.hasCrossrefs, Self.shows {
            band(place)
        }
    }

    /// Never in the iPhone's column below the text: Notes › Cross refs is its one list.
    static var shows: Bool { AppModel.crossRefsInColumn }

    private func band(_ place: VersePlace) -> some View {
        // The count and the strongest references, read on a worker once per verses (lane
        // speed-audit, fix 14: three queries ran in the body at every redraw); the head shows the
        // verses alone until they're read.
        let here = found?.place == place ? found : nil
        let total = here?.total
        return VStack(alignment: .leading, spacing: 0) {
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    head(place, total: total, uses: here?.uses != nil)
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                Color.clear.frame(height: 0).id("column.crossrefs.top")
                                if let uses = here?.uses { NTUsesRow(found: uses) }
                                CrossReferencesSection(place: place, showsHeading: false)
                                // His own links touching the chapter (the Cross refs research tab had them).
                                ChapterLinksSection()
                            }
                            .padding(.bottom, 12)
                        }
                        // Another verse's list from its top, not where the last one was scrolled to.
                        .onChange(of: place) { proxy.scrollTo("column.crossrefs.top", anchor: .top) }
                    }
                    .frame(height: max(120, most - 40))
                    .accessibilityIdentifier("column.crossrefs.list")
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    head(place, total: total, uses: here?.uses != nil)
                    if let here, here.total > 0 || here.uses != nil {
                        folded(place, total: here.total, refs: here.refs, uses: here.uses)
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.desk)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("column.crossrefs")
        .task(id: place) {
            let (reference, library, place) = (model.reference, model.openLibrary, place)
            let read = await LatestSearch.onWorker { Found.read(place, reference: reference, library: library) }
            guard !Task.isCancelled else { return }
            found = read
        }
    }

    /// The verses' count and strongest references, as a worker read them.
    struct Found {
        var place: VersePlace
        var total: Int
        var refs: [ReferenceData.CrossRef]
        /// Where the New Testament uses these verses, or which texts they use (lane used-in-the-nt).
        var uses: OpenLibrary.NTUses? = nil

        static func read(_ place: VersePlace, reference: ReferenceData, library: OpenLibrary? = nil) -> Found {
            let total = reference.crossReferenceCount(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
            var refs = reference.crossReferences(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                 limit: ColumnCrossRefs.labels, strong: true)
            if refs.isEmpty {
                refs = reference.crossReferences(book: place.book, chapter: place.chapter, start: place.start, end: place.end,
                                                 limit: ColumnCrossRefs.labels)
            }
            let uses = library?.ntUses(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
            return Found(place: place, total: total, refs: refs, uses: uses)
        }
    }

    /// "⇆ Cross refs · 8:28 · 47" and its chevron: folds and opens the band.
    /// No "· none" beside a line of uses (the review, 2026-11-27): the band isn't empty then.
    private func head(_ place: VersePlace, total: Int?, uses: Bool = false) -> some View {
        Button { open.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.faint)
                KindIcon(kind: .crossReference, size: 10)
                Text("Cross refs").font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.crossReference.color)
                Text("\(place.verses)" + (total.map { $0 > 0 ? " · \($0)" : uses ? "" : " · none" } ?? ""))
                    .font(Theme.small.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(open ? "Fold the cross references to one line" : "Every passage that speaks to \(place.name), with its words")
        .accessibilityLabel(open ? "Fold cross references" : "Cross references, \(total ?? 0), for \(place.name)")
        .accessibilityIdentifier("column.crossrefs.toggle")
    }

    /// The strongest as links, as many as the line holds, then how many more (opening the band). With
    /// uses (lane used-in-the-nt) they lead the row under their label, and the strongest line, in what
    /// room is left, leaves them out: one row still, and no reference twice.
    private func folded(_ place: VersePlace, total: Int, refs: [ReferenceData.CrossRef], uses: OpenLibrary.NTUses?) -> some View {
        // The line's letters from the width the tab is given, less the head's (about 120 points).
        let letters = GlossLayout.referenceLetters(width: max(140, width - 130))
        var line = AttributedString()
        var rest = refs, restLetters = letters
        // Shorter lines to fall back on, each with what it says aloud (its heading, when it shows none).
        var shorter: [(text: AttributedString, spoken: String)] = []
        if let uses {
            var head = AttributedString(uses.heading + ": ")
            head.foregroundColor = Theme.muted
            head.font = Theme.small // regular: only the links are bold
            let links = NTUsesLine.links(uses.uses)
            let fit = NTUsesLine.folded(uses.uses, heading: uses.heading, letters: letters)
            let part = CrossReferencePreview.linked(fit.row, links: links, dots: Theme.faint)
            line += head + part
            rest = NTUsesLine.rest(refs, without: uses.uses)
            restLetters = fit.restLetters
            shorter.append((head + part, uses.heading + ": " + fit.row))
            shorter.append((part, uses.heading + ": " + fit.row))
            if uses.uses.count > 1, let first = uses.uses.first {
                let one = NTUsesLine.label(first) + " · +\(uses.uses.count - 1) more"
                shorter.append((CrossReferencePreview.linked(one, links: links, dots: Theme.faint), uses.heading + ": " + one))
            }
        }
        if restLetters > 0, !rest.isEmpty {
            let labels = rest.map { StudyColumn.short($0.book, $0.chapter, $0.start, $0.end) }
            let links = Dictionary(zip(labels, rest).map { label, r in
                (label, PassageLinks.url(PassageRef(book: r.book, chapter: r.chapter, verse: r.start,
                                                    endVerse: r.end != r.start ? r.end : nil)).absoluteString)
            }, uniquingKeysWith: { a, _ in a })
            let restTotal = max(rest.count, total - (refs.count - rest.count))
            let row = GlossLayout.referenceRows(labels, total: restTotal, letters: restLetters, rows: 1).first ?? ""
            if !line.characters.isEmpty {
                var gap = AttributedString("  ·  ")
                gap.foregroundColor = Theme.faint
                line += gap
            }
            line += CrossReferencePreview.linked(row, links: links, dots: Theme.faint)
        }
        // The fullest line that fits the row's real width (the letter count is a guess: in the iPad's
        // slim tile it left "Used in the New Testame…" and no reference, 2026-11-27), then the uses
        // under their heading, the uses alone, the first use and how many more.
        var lines = [(text: line, spoken: String(line.characters))]
        for s in shorter where !lines.contains(where: { $0.text.characters.elementsEqual(s.text.characters) }) { lines.append(s) }
        return ViewThatFits(in: .horizontal) {
            ForEach(lines.indices, id: \.self) { i in
                Text(lines[i].text)
                    .font(Theme.small.weight(.semibold))
                    .tint(ContentKind.crossReference.color)
                    .lineLimit(1).minimumScaleFactor(i == lines.count - 1 ? 0.8 : 1)
                    .accessibilityLabel(Text(lines[i].spoken))
                    .accessibilityIdentifier("column.crossrefs.line")
            }
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                if url == CrossReferencePreview.moreURL {
                    open = true
                } else if let target = PassageLinks.target(of: url) {
                    peeking = target
                }
                return .handled
            })
            .popover(isPresented: Binding(get: { peeking != nil }, set: { if !$0 { peeking = nil } })) {
                if let target = peeking {
                    PassagePreview(target: target, controls: PassagePreviewControls(
                        open: { peeking = nil; model.goToPassage(target.passage) },
                        newWindow: passageLinks.newWindow.map { open in { peeking = nil; open(target) } },
                        close: { peeking = nil },
                        hover: { _ in },
                        tab: AppModel.showsPassageTabs ? { peeking = nil; model.showPassageInTab(target) } : nil), section: true)
                }
            }
    }
}

/// Where the New Testament uses a verse, or which texts a New Testament verse uses (lane
/// used-in-the-nt), every use a link that opens as the band's references do (decision 211: its
/// preview first, Show in a Tab in it); on an Old Testament verse, "Beale–Carson" opens the book at the
/// section discussing the use (a menu when there are several), never changing the commentary tab.
/// In the open band, and at the top of the iPhone's Cross refs.
struct NTUsesRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.passageLinks) private var passageLinks
    let found: OpenLibrary.NTUses
    @State private var peeking: PassageLinks.Target?

    var body: some View {
        let discussions = NTUsesLine.discussions(found)
        let linked = !discussions.isEmpty && model.classicBooks.isAvailable
        // The Beale–Carson link at the line's end when the line fits one row (ux-integrator,
        // 2026-11-27); under it when the line wraps (in the iPad's slim tile it sat between the
        // heading and the references).
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                text.lineLimit(1)
                if linked { discussionLink(discussions) }
            }
            VStack(alignment: .leading, spacing: 4) {
                text.fixedSize(horizontal: false, vertical: true)
                if linked { discussionLink(discussions) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            if let target = PassageLinks.target(of: url) { peeking = target } // the preview first (decision 211)
            return .handled
        })
        .popover(isPresented: Binding(get: { peeking != nil }, set: { if !$0 { peeking = nil } })) {
            if let target = peeking {
                PassagePreview(target: target, controls: PassagePreviewControls(
                    open: { peeking = nil; model.goToPassage(target.passage) },
                    newWindow: passageLinks.newWindow.map { open in { peeking = nil; open(target) } },
                    close: { peeking = nil },
                    hover: { _ in },
                    tab: AppModel.showsPassageTabs ? { peeking = nil; model.showPassageInTab(target) } : nil), section: true)
            }
        }
    }

    private var text: some View {
        Text(line)
            .font(Theme.small.weight(.semibold))
            .tint(ContentKind.crossReference.color)
            .accessibilityIdentifier("column.crossrefs.uses")
    }

    private var line: AttributedString {
        var head = AttributedString(found.heading + ": ")
        head.foregroundColor = Theme.muted
        head.font = Theme.small // regular: only the links are bold
        // Each reference kept whole where the line wraps ("Luke 1:27", never "Luke" then "1:27").
        let whole = { (label: String) in label.replacingOccurrences(of: " ", with: "\u{00A0}") }
        let links = Dictionary(NTUsesLine.links(found.uses).map { (whole($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        return head + CrossReferencePreview.linked(found.uses.map { whole(NTUsesLine.label($0)) }.joined(separator: " · "),
                                                    links: links, dots: Theme.faint)
    }

    @ViewBuilder private func discussionLink(_ discussions: [(title: String, section: Int)]) -> some View {
        let label = Label("Beale–Carson", systemImage: "book").font(Theme.small).foregroundStyle(ContentKind.crossReference.color)
        if discussions.count == 1, let only = discussions.first {
            Button { model.openClassic(OpenLibrary.ntUsesBook, ord: only.section, block: nil) } label: { label }
                .buttonStyle(.plain)
                .help(only.title)
                .accessibilityIdentifier("column.crossrefs.discussion")
        } else {
            Menu {
                ForEach(discussions, id: \.section) { d in
                    Button(d.title) { model.openClassic(OpenLibrary.ntUsesBook, ord: d.section, block: nil) }
                }
            } label: { label }
            .menuStyle(.button)
            .buttonStyle(.plain) // a link like the one-use button, not a grey pill
            .fixedSize()
            .help("Where Beale and Carson discuss each use")
            .accessibilityIdentifier("column.crossrefs.discussion")
        }
    }
}
