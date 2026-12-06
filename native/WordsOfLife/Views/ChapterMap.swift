import SwiftUI

// The chapter map (docs/redesign.md › The reader page; decision 80): the whole chapter at a glance,
// as a strip across the page's head (the Annotated Study's) or a thread down its left side
// (Lectern's), which the author chooses (Reader options › Chapter map, and the buttons on each). Its
// sections, his notes and highlights, the verses on screen; a click or a drag goes there. The
// arithmetic is in Model/PageMargins.swift.

/// The verses on screen, as the text view last measured them a moment after scrolling settled:
/// the strip's outline and the thread's place. An object of its own, so reading on redraws the map
/// and not the page.
@MainActor
@Observable
final class ReaderVisible {
    var first = 0
    var last = 0
}

/// This device's choices for the page (Reader options; `@AppStorage` in the views), which a debug
/// run may set for itself: `WOL_CHAPTER_MAP=top|side|off`, `WOL_GLOSSES=0|1`, `WOL_KEYWORDS=0|1`
/// (DebugScene's renders, a simulator's screenshots), without touching what's kept.
enum PageChoices {
    #if DEBUG
    static let debugMap: ChapterMapMode? = ProcessInfo.processInfo.environment["WOL_CHAPTER_MAP"].flatMap(ChapterMapMode.init(rawValue:))
    static let debugGlosses: Bool? = ProcessInfo.processInfo.environment["WOL_GLOSSES"].map { $0 != "0" }
    static let debugKeyWords: Bool? = ProcessInfo.processInfo.environment["WOL_KEYWORDS"].map { $0 != "0" }
    #else
    static let debugMap: ChapterMapMode? = nil
    static let debugGlosses: Bool? = nil
    static let debugKeyWords: Bool? = nil
    #endif

    static func map(_ stored: String) -> ChapterMapMode { debugMap ?? ChapterMapMode(rawValue: stored) ?? .top }
    static func glosses(_ stored: Bool) -> Bool { debugGlosses ?? stored }
    /// The word each verse turns on among the glosses (Reader options › Key word of each verse).
    static func keyWords(_ stored: Bool) -> Bool { debugKeyWords ?? stored }
}

/// The map's data for the chapter showing, made again only when the chapter or the study changes
/// (not as the page redraws for a selection or a scroll).
@MainActor
final class ChapterMapCache {
    private var made: ChapterMapData?

    func data(_ model: AppModel) -> ChapterMapData {
        guard let chapter = model.chapter else { return ChapterMapData() }
        let key = "\(chapter.book) \(chapter.chapter)#\(model.revision)#\(chapter.sha256.prefix(12))"
        if let made, made.key == key { return made }
        var data = ChapterMapData(key: key, verses: chapter.verses.last?.number ?? 0)
        // NASB's sections (and Psalm 119's stanzas) where they begin, whatever Reader options show.
        if let nasb = model.reference.nasb(book: chapter.book, chapter: chapter.chapter, hash: chapter.sha256) {
            data.sections = nasb.headings.filter { $0.kind == .section || $0.kind == .stanza }.map { MapSection(verse: $0.verse, title: $0.text) }
        }
        var noteIDs: [Int: Set<String>] = [:]
        for note in model.notesInChapter() { noteIDs[max(1, note.chapter == chapter.chapter ? note.start : 1), default: []].insert(note.uid) }
        for pair in model.attachedNotes(book: model.location.book, chapter: model.location.chapter, deduplicating: false) { noteIDs[max(1, pair.attachment.chapter == chapter.chapter ? pair.attachment.start : 1), default: []].insert(pair.note.uid) }
        for (verse, ids) in noteIDs { data.notes[verse, default: 0] += ids.count }
        data.highlights = model.marksInChapter()
            .sorted { ($0.start, $0.startOffset) < ($1.start, $1.startOffset) }
            .map { MapHighlight(verse: $0.start, color: $0.color, words: $0.quote) }
        made = data
        return data
    }
}

extension AppModel {
    /// The chapter map's click: the verse brought near the top, without selecting it.
    func goToVerse(_ verse: Int) {
        bibleScrollVerse = verse
        bibleScrollToken += 1
    }
}

/// A highlight's colour as the map draws it: its stronger shade (ChapterLayout.inkColors), so a dot
/// reads on the page.
private func highlightDot(_ name: String, dark: Bool) -> Color {
    let shades = ChapterLayout.inkColors[name] ?? ChapterLayout.inkColors["gold"] ?? ("#b08800", "#e3c25a")
    return Color(hex: dark ? shades.dark : shades.light)
}

// MARK: The strip

/// Across the page's head: a tick for each verse, longer where NASB's sections start, his
/// highlights as dots in their colours on the line and his notes as green dots under it, the
/// verses on screen outlined in the accent. Under it, the section being read named at its tick,
/// the other sections where there's room, and the last verse's number (ChapterMapLayout's
/// `stripLabels`); a click on a name goes to its section. A click or a drag along the line goes to
/// a verse.
struct ChapterStrip: View {
    let data: ChapterMapData
    let visible: ReaderVisible
    var selected: ClosedRange<Int>? = nil
    let go: (Int) -> Void
    /// Show the thread down the side instead: offered while the page has room for it.
    var toSide: (() -> Void)? = nil
    /// A thin line under the page's head and no names under it (a narrow page, decision 93): the
    /// section heading in the text says where you are.
    var compact = false
    /// How far past the track a finger still takes it (a slim head's row, where the track is 12 tall).
    var reach: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    @State private var dragged: Int?

    static let inset: CGFloat = 6
    /// The row of names and numbers under the line: one line of the small type, as the numbers
    /// alone had, so the page's head is no taller.
    static let labelsHeight: CGFloat = 14

    var body: some View {
        HStack(spacing: 6) {
            VStack(spacing: 0) {
                track.frame(height: compact ? 12 : 20)
                if !compact { labels.frame(height: Self.labelsHeight) }
            }
            if let toSide {
                Button { toSide() } label: { Image(systemName: "sidebar.left").font(.system(size: 12, weight: .medium)) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.muted)
                    .help("Show the chapter down the side of the page")
                    .accessibilityLabel("Show the chapter map down the side")
            }
        }
    }

    private var track: some View {
        // Plain values for the drawing (it runs outside the view's update).
        let verses = data.verses, first = visible.first, last = visible.last
        let sections = Set(data.sections.map(\.verse))
        let colors = data.colors.map { (verse: $0.key, color: highlightDot($0.value, dark: scheme == .dark)) }
        let noted = Array(data.notes.keys)
        let chosen = selected
        let spoken: String = first > 0 ? "Verses \(first) to \(max(first, last)) of \(verses) on screen" : "\(verses) verses"
        return GeometryReader { geo in
            let length = max(1, geo.size.width - Self.inset * 2)
            Canvas { context, size in
                func x(_ verse: Int) -> CGFloat { Self.inset + ChapterMapLayout.position(of: verse, verses: verses, length: length) }
                let mid = size.height / 2
                // The verses on screen, outlined.
                if first > 0, verses > 0 {
                    let from = x(first) - 4, to = x(max(first, last)) + 4
                    let box = Path(roundedRect: CGRect(x: from, y: 1, width: max(8, to - from), height: size.height - 2), cornerRadius: 5)
                    context.fill(box, with: .color(Theme.accentWash))
                    context.stroke(box, with: .color(Theme.accent), lineWidth: 1.5)
                }
                if let chosen {
                    let from = x(chosen.lowerBound) - 2, to = x(chosen.upperBound) + 2
                    context.fill(Path(CGRect(x: from, y: mid - 1, width: max(4, to - from), height: 2)), with: .color(Theme.accent))
                }
                guard verses > 0 else { return }
                for verse in 1...verses {
                    let tall = sections.contains(verse) || verse == 1
                    let height: CGFloat = min(tall ? 12 : 6, size.height - 2)
                    context.fill(Path(CGRect(x: x(verse) - 0.5, y: mid - height / 2, width: 1, height: height)),
                                 with: .color(tall ? Theme.muted : Theme.faint))
                }
                for verse in noted {
                    context.fill(Path(ellipseIn: CGRect(x: x(verse) - 2, y: min(mid + 5, size.height - 4), width: 4, height: 4)), with: .color(ContentKind.note.color))
                }
                for dot in colors {
                    context.fill(Path(ellipseIn: CGRect(x: x(dot.verse) - 3, y: mid - 3, width: 6, height: 6)), with: .color(dot.color))
                }
            }
            .contentShape(Rectangle().inset(by: -reach))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let verse = ChapterMapLayout.verse(at: drag.location.x - Self.inset, verses: verses, length: length)
                    if verse != dragged {
                        dragged = verse
                        go(verse)
                    }
                }
                .onEnded { _ in dragged = nil })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chapter map")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { direction in
            let here = max(first, 1)
            switch direction {
            case .increment: go(min(verses, here + 1))
            case .decrement: go(max(1, here - 1))
            @unknown default: break
            }
        }
        .help("The chapter: its sections, your notes and highlights, and the verses on screen. Click or drag to go to a verse.")
    }

    /// Under the line: the section being read (the selection's, else the verses at the top of the
    /// screen), the other sections where they fit, the numbers.
    private var labels: some View {
        let verses = data.verses, sections = data.sections
        let place = selected?.lowerBound ?? (visible.first > 0 ? visible.first : 1)
        return GeometryReader { geo in
            let placed = ChapterMapLayout.stripLabels(sections: sections, verses: verses, width: geo.size.width, inset: Self.inset,
                                                      place: place, measure: Self.measure)
            ZStack(alignment: .topLeading) {
                ForEach(placed) { label in
                    word(label).offset(x: label.x)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func word(_ label: StripLabel) -> some View {
        if label.look == .number {
            Text(verbatim: label.text)
                .font(Theme.small.monospacedDigit())
                .foregroundStyle(Theme.faint)
                .frame(width: label.width, height: Self.labelsHeight, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            let here = label.look == .current
            Button { go(label.verse) } label: {
                Text(verbatim: label.text)
                    .font(here ? Theme.small.weight(.medium) : Theme.small)
                    .foregroundStyle(here ? Theme.muted : Theme.faint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: label.width, height: Self.labelsHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Go to \(label.verse): \(label.text)")
            .accessibilityLabel("\(label.text), from verse \(label.verse)")
            .accessibilityValue(here ? "The section you're reading" : "")
            .accessibilityHint("Goes to the section")
        }
    }

    /// A word's width as the row sets it (Theme.small: the system face at 11.5 points), with a
    /// point to spare so SwiftUI never cuts a name that was given its room.
    static func measure(_ text: String, _ look: StripLabel.Look) -> CGFloat {
        let font: PlatformFont = switch look {
        case .number: .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        case .section: .systemFont(ofSize: 11.5)
        case .current: .systemFont(ofSize: 11.5, weight: .medium)
        }
        return ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2
    }
}

// MARK: The thread

/// Down the page's left (Lectern's chapter thread): a line with each section's first verse and
/// heading, the words of his highlights (a square of the highlight's colour, the words in italic),
/// a capsule with the count of his notes on a verse, and where he is (the verses on screen as a
/// capsule on the line, a ringed dot at his place). A click goes there.
struct ChapterThread: View {
    let data: ChapterMapData
    let visible: ReaderVisible
    /// The selection's first verse, if any: his place on the thread.
    var current: Int? = nil
    let go: (Int) -> Void
    let toTop: () -> Void
    @Environment(\.colorScheme) private var scheme

    /// Where the line runs: from the top, its length the height less room for the last stop.
    static let top: CGFloat = 14, spineX: CGFloat = 12, textX: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let length = max(80, geo.size.height - 70)
            let entries = ChapterMapLayout.entries(data)
            let wanted = entries.map { Self.top + ChapterMapLayout.position(of: $0.section.verse, verses: data.verses, length: length) - 4 }
            let ys = ChapterMapLayout.stack(wanted, heights: entries.map(\.height), gap: ChapterMapLayout.gap)
            let foot = (ys.last ?? 0) + (entries.last?.height ?? 0) + 40
            // The section he's in: the last to start at or before his place.
            let place = current ?? visible.first
            let inside = entries.last { $0.section.verse <= place }?.section.verse
            ScrollView(.vertical, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    spine(length: length)
                    ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                        stop(entry, here: entry.section.verse == inside)
                            .frame(width: PageRoom.threadWidth - Self.textX - 44, alignment: .leading)
                            .offset(x: Self.textX, y: ys[i])
                    }
                    noteCapsules(length: length)
                }
                .frame(width: PageRoom.threadWidth, height: max(geo.size.height, foot), alignment: .topLeading)
            }
        }
        .frame(width: PageRoom.threadWidth)
        .overlay(alignment: .bottomLeading) {
            // The arrow where it was (8 points in from the corner), in a target a finger finds: it was
            // 11 by 13 points, the padding outside the button (lane old-findings, R3). 44 tall, and
            // only as wide as the spine's own column, so a stop's verse number beside it keeps its tap.
            Button { toTop() } label: {
                Image(systemName: "arrow.up.to.line").font(.system(size: 11, weight: .medium))
                    .padding(8)
                    .frame(minWidth: Self.textX, minHeight: 44, alignment: .bottomLeading)
                    .contentShape(Rectangle())
            }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.muted)
                .help("Put the chapter map back on top of the page")
                .accessibilityLabel("Put the chapter map back on top")
                .accessibilityIdentifier("chapterMap.toTop")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chapter thread")
    }

    private func y(_ verse: Int, length: CGFloat) -> CGFloat {
        Self.top + ChapterMapLayout.position(of: verse, verses: data.verses, length: length)
    }

    /// The line, a tick for each verse (longer at a section), his highlights as dots on it, and
    /// where he is.
    private func spine(length: CGFloat) -> some View {
        let verses = data.verses, first = visible.first, last = visible.last
        let sections = Set(data.sections.map(\.verse))
        let colors = data.colors.map { (verse: $0.key, color: highlightDot($0.value, dark: scheme == .dark)) }
        let place = current ?? (first > 0 ? first : nil)
        return Canvas { context, _ in
            let x = Self.spineX
            func at(_ verse: Int) -> CGFloat { Self.top + ChapterMapLayout.position(of: verse, verses: verses, length: length) }
            context.fill(Path(CGRect(x: x - 0.5, y: Self.top, width: 1, height: length)), with: .color(Theme.rule))
            guard verses > 0 else { return }
            for verse in 1...verses {
                let tall = sections.contains(verse) || verse == 1
                let width: CGFloat = tall ? 10 : 4
                context.fill(Path(CGRect(x: x - width / 2, y: at(verse) - 0.5, width: width, height: 1)),
                             with: .color(tall ? Theme.muted : Theme.faint))
            }
            for dot in colors {
                context.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: at(dot.verse) - 3.5, width: 7, height: 7)), with: .color(dot.color))
            }
            if first > 0 {
                let from = at(first) - 6, to = at(max(first, last)) + 6
                context.stroke(Path(roundedRect: CGRect(x: x - 7, y: from, width: 14, height: max(12, to - from)), cornerRadius: 7),
                               with: .color(Theme.accent), lineWidth: 1.5)
            }
            if let place {
                let ring = CGRect(x: x - 6, y: at(place) - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: ring), with: .color(Theme.page))
                context.stroke(Path(ellipseIn: ring), with: .color(Theme.accent), lineWidth: 1.5)
                context.fill(Path(ellipseIn: ring.insetBy(dx: 3, dy: 3)), with: .color(ContentKind.crossReference.color))
            }
        }
        .frame(width: PageRoom.threadWidth, height: Self.top + length + 8)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { tap in
            go(ChapterMapLayout.verse(at: tap.location.y - Self.top, verses: verses, length: length))
        })
        .accessibilityHidden(true)
    }

    /// A section's first verse and heading, then his highlights' words in it.
    private func stop(_ entry: ThreadEntry, here: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { go(entry.section.verse) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(entry.section.verse)").font(Theme.small.monospacedDigit()).foregroundStyle(Theme.muted)
                    if !entry.section.title.isEmpty {
                        Text(entry.section.title).font(Theme.small.weight(here ? .semibold : .regular)).foregroundStyle(Theme.ink)
                    }
                }
                .lineLimit(1)
                .frame(height: ChapterMapLayout.headHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Go to \(entry.section.verse)" + (entry.section.title.isEmpty ? "" : ": \(entry.section.title)"))
            ForEach(Array(entry.highlights.enumerated()), id: \.offset) { _, h in
                Button { go(h.verse) } label: {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1.5).fill(highlightDot(h.color, dark: scheme == .dark)).frame(width: 7, height: 7)
                        Text("“\(ChapterMapLayout.trimmed(h.words))”").font(.reading(12.5).italic()).foregroundStyle(Theme.muted)
                    }
                    .lineLimit(1)
                    .padding(.leading, 6)
                    .frame(height: ChapterMapLayout.lineHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Your highlight at verse \(h.verse)")
            }
        }
    }

    /// His notes: a capsule with their count at each verse that has some, at the thread's right.
    private func noteCapsules(length: CGFloat) -> some View {
        let noted = data.notes.keys.sorted()
        let ys = ChapterMapLayout.stack(noted.map { y($0, length: length) - 9 }, heights: noted.map { _ in CGFloat(18) }, gap: 3)
        return ForEach(Array(noted.enumerated()), id: \.element) { i, verse in
            Button { go(verse) } label: {
                HStack(spacing: 2) {
                    Image(systemName: ContentKind.note.symbol).font(.system(size: 9, weight: .semibold))
                    Text("\(data.notes[verse] ?? 0)").font(Theme.small.weight(.semibold).monospacedDigit())
                }
                .foregroundStyle(ContentKind.note.color)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(Capsule().fill(ContentKind.note.wash))
            }
            .buttonStyle(.plain)
            .help("Your notes at verse \(verse)")
            .accessibilityLabel("\(data.notes[verse] ?? 0) notes at verse \(verse)")
            .offset(x: PageRoom.threadWidth - 40, y: ys[i])
        }
    }
}
