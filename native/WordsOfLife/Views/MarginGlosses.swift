import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Glosses beside the verse (docs/redesign.md › The reader page; decision 80), the Annotated Study's
// signature: a narrow column at the text's right, inside the page, each gloss starting on its
// verse's first line: his notes ("✎ 2 Your notes › Not all things are good · Barnes · 2 more"),
// a Greek or Hebrew word his notes or highlights pick out ("α προέγνω foreknew ✎ 1"), a line from
// the commentary beside the text (or the one he chose last) where it covers a passage, and the
// verse's key word only when Reader options asks for it. A verse's cross references were here from
// 2026-10-16 (decision 105) until lane Cross refs in the column took them to the commentary tab's
// band (Views/ColumnCrossRefs.swift): they filled the margin he writes in. One gloss a verse, the rest folded into
// it; never one over another (PageMargins.swift's rules). They're drawn inside the chapter's text
// view (ChapterMargin, MarginLayer), so they scroll with the words. A click opens the gloss in the
// study column.

// MARK: Gathering them (what they say: Model/GlossReading.swift)

/// The chapter's glosses, gathered once per chapter and change to the study: his notes from the
/// study on the main thread (where SwiftData is), the library's parts in a background task, so a
/// long chapter never holds up the page.
@MainActor
@Observable
final class GlossStore {
    private(set) var glosses: [VerseGloss] = []
    /// The chapter they're for ("Romans 8"), so another chapter never shows them while its own load.
    private(set) var chapter = ""
    /// Bumped each time they're gathered, so the text view's margin is drawn again.
    private(set) var version = 0
    @ObservationIgnored private var key = ""
    @ObservationIgnored private var library: (key: String, glosses: LibraryGlosses)?

    func glosses(for chapter: String) -> [VerseGloss] { chapter == self.chapter ? glosses : [] }

    /// `keyWords`: the word each verse turns on as well (Reader options › Key word of each verse).
    func load(_ model: AppModel, key: String, keyWords: Bool = GlossLayout.keyWordsByDefault) async {
        // Off the launch's first frame: they come into the margin, moving nothing (LaunchHold.swift).
        await model.afterLaunchHold()
        guard !Task.isCancelled, key != self.key, let chapter = model.chapter else { return }
        let book = chapter.book, number = chapter.chapter
        let verses = chapter.verses.last?.number ?? 0
        let lengths = Dictionary(chapter.verses.map { ($0.number, ($0.text as NSString).length) }, uniquingKeysWith: { a, _ in a })
        // On exact words in one verse, not whole verses: what picks out a word.
        func exact(_ a: Anchor) -> Bool {
            a.start == a.end && !a.quote.isEmpty && (a.startOffset > 0 || a.endOffset < (lengths[a.end] ?? 0))
        }
        // His notes by their first verse, read now (before the wait: a note may be gone after it).
        let words = model.lookup().words
        // His Key word highlights (W2-09), the newest a verse: its word is the verse's, before any other.
        var keys: [Int: Mark] = [:]
        for mark in model.marksInChapter() where mark.style == HighlightStyle.keyWord && exact(mark.anchor) {
            if (keys[mark.start]?.updatedAt ?? .distantPast) < mark.updatedAt { keys[mark.start] = mark }
        }
        var byVerse: [Int: [Note]] = [:]
        for note in model.notesInChapter() { byVerse[min(max(note.chapter == number ? note.start : 1, 1), max(verses, 1)), default: []].append(note) }
        for pair in model.attachedNotes(book: book, chapter: number, deduplicating: false) {
            let verse = min(max(pair.attachment.chapter == number ? pair.attachment.start : 1, 1), max(verses, 1))
            if !(byVerse[verse] ?? []).contains(where: { $0.uid == pair.note.uid }) { byVerse[verse, default: []].append(pair.note) }
        }
        var notes: [GlossNoteLine] = []
        var asks = keys.values.sorted { $0.start < $1.start }.map { GlossWordAsk(verse: $0.start, quote: $0.quote, notes: 0, key: true) }
        for (verse, list) in byVerse.sorted(by: { $0.key < $1.key }) {
            guard let first = list.first else { continue }
            let body = model.historyNoteBody(first.uid) ?? words[first.uid]?.body ?? ""
            let line = first.title.isEmpty ? GlossLayout.firstLine(DrawingFormat.typedWords(of: body)) : first.title
            let attached = model.attachments(of: first.uid).contains { $0.overlaps(resource: StudyBible.id, book: book, chapter: number, start: verse, end: verse) }
            let summary = attached ? "Attached · " + (line ?? "By hand") + " · from " + model.noteOrigin(first) : (line ?? "By hand")
            notes.append(GlossNoteLine(verse: verse, count: list.count, uid: first.uid, line: summary))
            // Notes all on exact words: the word they're on may stand for them.
            if keys[verse] == nil, list.allSatisfy({ $0.resource == StudyBible.id && $0.book == book && $0.chapter == number && exact($0.anchor) }) { asks.append(GlossWordAsk(verse: verse, quote: first.quote, notes: list.count)) }
        }
        var asked = Set(asks.map(\.verse))
        for mark in model.marksInChapter() where asks.count < 24 && !asked.contains(mark.start) && exact(mark.anchor) {
            asks.append(GlossWordAsk(verse: mark.start, quote: mark.quote, notes: 0))
            asked.insert(mark.start)
        }
        let reference = model.reference, open = model.openLibrary
        let commentaries = model.besideColumns + [AppModel.viewDefaults.string(forKey: "nativeCommentary") ?? "", "matthew-henry"]
        let libraryKey = "\(book) \(number)|\(chapter.sha256.prefix(12))|" + commentaries.joined(separator: ",")
        let kept = library?.key == libraryKey ? library?.glosses : nil
        let (read, found) = await Task.detached(priority: .utility) {
            let read = kept ?? GlossReading.library(reference: reference, library: open, book: book, chapter: number, verses: verses,
                                                     commentaries: commentaries)
            return (read, GlossReading.words(reference: reference, library: open, book: book, chapter: number, asks: asks))
        }.value
        guard !Task.isCancelled else { return }
        library = (libraryKey, read)
        // Maps that quote verses here (VerseMaps): "↗ Map · <its title>" beside each, ranked after
        // his notes on the verse and folded in by the same rules.
        let maps = model.historyIsNow ? VerseMaps.glosses(model.verseMaps(), book: book, chapter: number, verses: verses) : []
        glosses = GlossLayout.fold(GlossReading.glosses(notes: notes, words: found, library: read, keyWords: keyWords) + maps)
        self.chapter = "\(book) \(number)"
        self.key = key
        version += 1
    }
}

// MARK: Opening a gloss

extension MarginGloss.Kind {
    /// Its colour and mark (Theme.swift's content grammar).
    var content: ContentKind {
        switch self {
        case .notes: .note
        case .map: .handwriting
        case .word, .keyWord: .original
        case .commentary: .commentary
        }
    }
}

// What a clicked gloss opens (`AppModel.openGloss`) is in Model/GlossOpening.swift, out of the views
// so it's tested (KeyWordGlossTests).

// MARK: The column

enum MarginGlosses {
    /// The margin for the reader's text view: the glosses placed from where their verses are, drawn
    /// in a column hosted in the text view. `selected`: the selected verses, whose gloss stands out.
    @MainActor
    static func margin(_ glosses: [VerseGloss], chapter: Int, selected: ClosedRange<Int>?, key: String,
                       open: @escaping (MarginGloss) -> Void) -> ChapterMargin {
        // The selection isn't in the key: the column is handed it (`refresh`), not made again for it.
        var margin = ChapterMargin(gap: PageRoom.glossGap, width: PageRoom.glossGutter, key: "\(key)|\(glosses.count)") { spans, size, reuse in
            let column = MarginGlossColumn(placed: GlossLayout.place(glosses, spans: spans),
                                           spans: spans, chapter: chapter,
                                           selected: selected, size: size, open: open)
            if let host = reuse as? GlossHost {
                host.show(column)
                return host
            }
            return GlossHost(column)
        }
        margin.refresh = { shown in (shown as? GlossHost)?.select(selected) }
        return margin
    }
}

/// The glosses where they go: each at its place, its height fixed by its rows (GlossLayout), so
/// nothing in it moves what's below. `spans`: where their verses are, for the row pinned at the
/// margin's top as the text scrolls (GlossHost).
struct MarginGlossColumn: View {
    let placed: [PlacedGloss]
    var spans: [Int: VerseSpan] = [:]
    let chapter: Int
    var selected: ClosedRange<Int>?
    let size: CGSize
    let open: (MarginGloss) -> Void

    /// From a line's top to where its words sit, so a gloss's first line meets its verse's.
    static let lead: CGFloat = 4

    /// What a tap at a point of the column opens (the pinned row first, drawn over the rest), from
    /// where the glosses are placed: the writing lane over the column asks (PageWritingLayer).
    func opener(at point: CGPoint, width: CGFloat, pinned: (id: String, frame: CGRect)?) -> (() -> Void)? {
        let open = self.open
        if let pinned, pinned.frame.contains(point), let p = placed.first(where: { $0.gloss.id == pinned.id }) {
            let main = p.gloss.main
            return { open(main) }
        }
        guard point.x >= 0, point.x <= width,
              let p = placed.first(where: { point.y >= $0.y + Self.lead && point.y < $0.y + Self.lead + $0.height }) else { return nil }
        let main = p.gloss.main
        return { open(main) }
    }

    var body: some View {
        let bottom = (placed.last.map { $0.y + $0.height } ?? 0) + Self.lead
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: size.width, height: max(size.height, bottom))
            ForEach(placed) { p in
                Group {
                    if p.compact {
                        CompactGloss(gloss: p.gloss, chapter: chapter) { open(p.gloss.main) }
                    } else {
                        GlossCard(gloss: p.gloss, chosen: selected?.contains(p.gloss.verse) ?? false, open: open)
                    }
                }
                .frame(width: size.width, height: p.height, alignment: .topLeading)
                .offset(y: p.y + Self.lead)
            }
        }
        .frame(width: size.width, height: max(size.height, bottom), alignment: .topLeading)
    }
}

/// One verse's gloss: its kind's thin bar, its title, its rows in small type, and the rest folded
/// into one line ("Barnes · 2 more").
struct GlossCard: View {
    let gloss: VerseGloss
    var chosen = false
    let open: (MarginGloss) -> Void

    /// One button that opens it.
    var body: some View {
        let main = gloss.main, kind = main.kind.content
        return Button { open(main) } label: {
            VStack(alignment: .leading, spacing: 0) {
                title(main, kind: kind).frame(height: GlossLayout.titleHeight, alignment: .leading)
                ForEach(Array(main.lines.enumerated()), id: \.offset) { _, line in
                    row(line, main: main, kind: kind)
                }
                if let fold = gloss.foldLine, let first = gloss.folded.first {
                    HStack(spacing: 4) {
                        KindIcon(kind: first.kind.content, size: 9)
                        Text(fold).font(Theme.small).foregroundStyle(first.kind.content.color)
                    }
                    .lineLimit(1)
                    .frame(height: GlossLayout.rowHeight, alignment: .leading)
                }
            }
            .padding(.vertical, GlossLayout.padding)
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .kindEdge(kind)
            .background(chosen ? Theme.card : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip(main))
        .accessibilityLabel(gloss.spoken)
        .accessibilityHint("Opens it in the study column")
    }

    private func title(_ main: MarginGloss, kind: ContentKind) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            switch main.kind {
            case .word:
                KindIcon(kind: kind, size: 11)
                Text(main.title).font(Theme.original(14, hebrew: main.hebrew)).foregroundStyle(kind.color)
                // His key word (W2-09): a key beside it; its tip and VoiceOver say "Your key word".
                if main.chosen { Image(systemName: "key.fill").font(.system(size: 8)).foregroundStyle(kind.color).accessibilityHidden(true) }
            case .keyWord:
                // The verse's own word, with no count of notes (his words have one).
                KindIcon(kind: kind, size: 11)
                Text(main.title).font(Theme.original(14, hebrew: main.hebrew)).foregroundStyle(kind.color)
            case .notes:
                count(main.count, kind: kind)
                Text(main.title).font(Theme.small.weight(.semibold)).foregroundStyle(kind.color)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.faint)
            default:
                KindIcon(kind: kind, size: 10)
                Text(main.title).font(Theme.small.weight(.semibold)).foregroundStyle(kind.color)
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func row(_ line: String, main: MarginGloss, kind: ContentKind) -> some View {
        switch main.kind {
        case .notes, .map:
            Text(line).font(Theme.small.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(1).frame(height: GlossLayout.rowHeight, alignment: .leading)
        case .word:
            HStack(spacing: 5) {
                Text(line).font(Theme.small).foregroundStyle(Theme.muted)
                if main.count > 0 { count(main.count, kind: .note) }
            }
            .lineLimit(1).frame(height: GlossLayout.rowHeight, alignment: .leading)
        case .keyWord:
            Text(line).font(Theme.small.italic()).foregroundStyle(Theme.muted)
                .lineLimit(1).frame(height: GlossLayout.rowHeight, alignment: .leading)
        case .commentary:
            Text(line).font(Theme.small).foregroundStyle(Theme.muted)
                .lineLimit(2).frame(height: GlossLayout.rowHeight * 2, alignment: .topLeading)
        }
    }

    /// "✎ 2": his notes it stands for.
    private func count(_ n: Int, kind: ContentKind) -> some View {
        HStack(spacing: 2) {
            Image(systemName: ContentKind.note.symbol).font(.system(size: 8, weight: .semibold))
            Text("\(n)").font(Theme.small.weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(ContentKind.note.color)
        .padding(.horizontal, 4)
        .background(Capsule().fill(ContentKind.note.wash))
    }

    private func tip(_ main: MarginGloss) -> String {
        switch main.kind {
        case .notes: main.count == 1 ? "Your note on this verse" : "Your \(main.count) notes on this verse"
        case .map: "A map of yours quotes this verse: “\(main.lines.first ?? "")”. A click opens it."
        case .word where main.chosen: "Your key word: \(main.title) (“\(main.lines.first ?? "")”). A click opens its word study."
        case .word: "Word study of \(main.title) (“\(main.lines.first ?? "")”), which your words here may render"
        case .keyWord: main.why + ". A click opens its word study."
        case .commentary: "\(main.why.isEmpty ? main.title : main.why) on this verse (a commentary, not your writing), in full in the study column"
        }
    }
}

/// A gloss pushed past its verse: one quiet row ("8:24 · 2 sources"). Pinned at the margin's top
/// (its gloss scrolled above the edge while the verse still shows), it has a chevron up at its end.
struct CompactGloss: View {
    let gloss: VerseGloss
    let chapter: Int
    var pinned = false
    let open: () -> Void

    var body: some View {
        let words = gloss.sources > 1 ? "\(gloss.sources) sources" : gloss.main.short
        Button(action: open) {
            HStack(spacing: 5) {
                Image(systemName: "square.stack").font(.system(size: 9, weight: .medium)).foregroundStyle(gloss.main.kind.content.color)
                Text("\(chapter):\(gloss.verse) · \(words)").font(Theme.small).foregroundStyle(Theme.muted)
                if pinned {
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.faint)
                }
            }
            .lineLimit(1)
            .padding(.leading, 4)
            .padding(.trailing, pinned ? 6 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help((pinned ? "Beside verse \(gloss.verse), above: " : "Beside verse \(gloss.verse): ")
              + ([gloss.main] + gloss.folded).map(\.short).joined(separator: ", "))
        .accessibilityLabel("\(chapter):\(gloss.verse), \(words)" + (pinned ? ", above the top of the page" : ""))
        .accessibilityHint("Opens it in the study column")
    }
}

/// The compact row pinned at the top of the margin (GlossLayout.pinned), on the page's colour with
/// a hairline under it; the page's colour runs on over the rest of the gloss it stands for (its
/// host is as tall as `PinnedGloss.cover`), so that doesn't show under it.
struct PinnedGlossRow: View {
    let gloss: VerseGloss?
    let chapter: Int
    let open: (MarginGloss) -> Void

    var body: some View {
        if let gloss {
            VStack(spacing: 0) {
                CompactGloss(gloss: gloss, chapter: chapter, pinned: true) { open(gloss.main) }
                    .frame(height: GlossLayout.compactHeight)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
                Spacer(minLength: 0)
            }
            .background(Theme.page)
        }
    }
}

// MARK: The column in the text view

#if os(macOS)
/// The glosses' SwiftUI column in the chapter's text view (MarginLayer holds it), and the compact
/// row pinned at the margin's top, placed again each time the text scrolls (only its place moves;
/// it's drawn again only when another gloss is pinned).
final class GlossHost: NSView {
    private let host: NSHostingView<MarginGlossColumn>
    private let pin: NSHostingView<PinnedGlossRow>
    private var column: MarginGlossColumn
    /// The gloss the pinned row shows now.
    private var pinned: String?
    private weak var clip: NSClipView?


    init(_ column: MarginGlossColumn) {
        self.column = column
        host = NSHostingView(rootView: column)
        pin = NSHostingView(rootView: PinnedGlossRow(gloss: nil, chapter: column.chapter, open: column.open))
        super.init(frame: .zero)
        // Its size is the margin's, not the glosses' own.
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        pin.sizingOptions = []
        pin.isHidden = true
        addSubview(pin)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        host.frame = bounds
        repin()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watchScrolling()
    }

    func show(_ column: MarginGlossColumn) {
        self.column = column
        host.rootView = column
        host.frame = bounds
        pinned = nil
        repin()
    }

    /// The selected verses, whose gloss stands out: the column it shows told, not a new column placed.
    func select(_ verses: ClosedRange<Int>?) {
        guard column.selected != verses else { return }
        column.selected = verses
        host.rootView = column
    }
    /// Tests: the verses the column stands out.
    var selectedVerses: ClosedRange<Int>? { column.selected }

    /// The text view's scrolling, followed from its clip view.
    private func watchScrolling() {
        let now = enclosingScrollView?.contentView
        guard now !== clip else { return }
        if let clip { NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip) }
        clip = now
        if let now {
            now.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: now)
        }
        repin()
    }

    @objc private func scrolled(_ notification: Notification) { repin() }

    /// The pinned row where the text's top edge is now, or none.
    private func repin() {
        guard let clip, bounds.width > 0,
              let found = GlossLayout.pinned(column.placed, spans: column.spans, top: convert(clip.bounds, from: clip).minY) else {
            if !pin.isHidden { pin.isHidden = true }
            return
        }
        if pinned != found.gloss.id {
            pinned = found.gloss.id
            pin.rootView = PinnedGlossRow(gloss: found.gloss, chapter: column.chapter, open: column.open)
        }
        // Down over the rest of its own gloss, drawn `lead` below its place (and a point or two for
        // its edge's antialiasing; the next gloss is further down than that).
        let frame = CGRect(x: 0, y: found.y, width: bounds.width, height: found.cover + MarginGlossColumn.lead + 2)
        if pin.frame != frame { pin.frame = frame }
        if pin.isHidden { pin.isHidden = false }
    }
}

extension GlossHost: MarginTapTarget {
    func opener(at point: CGPoint) -> (() -> Void)? {
        column.opener(at: point, width: bounds.width, pinned: pin.isHidden ? nil : pinned.map { ($0, pin.frame) })
    }
}
#else
/// The glosses' SwiftUI column in the chapter's text view (MarginLayer holds it), its hosting
/// controller kept with it; and the compact row pinned at the margin's top, placed again each time
/// the text scrolls.
final class GlossHost: UIView {
    private let host: UIHostingController<MarginGlossColumn>
    private let pin: UIHostingController<PinnedGlossRow>
    private var column: MarginGlossColumn
    private var pinned: String?
    private weak var scroll: UIScrollView?
    private var watch: NSKeyValueObservation?


    init(_ column: MarginGlossColumn) {
        self.column = column
        host = UIHostingController(rootView: column)
        pin = UIHostingController(rootView: PinnedGlossRow(gloss: nil, chapter: column.chapter, open: column.open))
        super.init(frame: .zero)
        backgroundColor = .clear
        host.view.backgroundColor = .clear
        pin.view.backgroundColor = .clear
        // Inside the text view's content: no safe area of its own to inset the glosses by.
        host.safeAreaRegions = []
        pin.safeAreaRegions = []
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
        pin.view.isHidden = true
        addSubview(pin.view)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        host.view.frame = bounds
        repin()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        watchScrolling()
    }

    func show(_ column: MarginGlossColumn) {
        self.column = column
        host.rootView = column
        host.view.frame = bounds
        pinned = nil
        repin()
    }

    /// The selected verses, whose gloss stands out: the column it shows told, not a new column placed.
    func select(_ verses: ClosedRange<Int>?) {
        guard column.selected != verses else { return }
        column.selected = verses
        host.rootView = column
    }
    var selectedVerses: ClosedRange<Int>? { column.selected }

    /// The text view's scrolling (it's the scroll view the margin is in), followed by its offset.
    private func watchScrolling() {
        var view = superview
        while let v = view, !(v is UIScrollView) { view = v.superview }
        let now = view as? UIScrollView
        guard now !== scroll || (now != nil && watch == nil) else { return }
        scroll = now
        watch = now?.observe(\.contentOffset, options: []) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.repin() }
        }
        repin()
    }

    /// The pinned row where the text's top edge is now (below any inset), or none.
    private func repin() {
        guard let scroll, bounds.width > 0 else {
            if !pin.view.isHidden { pin.view.isHidden = true }
            return
        }
        let top = convert(CGPoint(x: 0, y: scroll.contentOffset.y + scroll.adjustedContentInset.top), from: scroll).y
        guard let found = GlossLayout.pinned(column.placed, spans: column.spans, top: top) else {
            if !pin.view.isHidden { pin.view.isHidden = true }
            return
        }
        if pinned != found.gloss.id {
            pinned = found.gloss.id
            pin.rootView = PinnedGlossRow(gloss: found.gloss, chapter: column.chapter, open: column.open)
        }
        // Down over the rest of its own gloss, drawn `lead` below its place (and a point or two for
        // its edge's antialiasing; the next gloss is further down than that).
        let frame = CGRect(x: 0, y: found.y, width: bounds.width, height: found.cover + MarginGlossColumn.lead + 2)
        if pin.view.frame != frame { pin.view.frame = frame }
        if pin.view.isHidden { pin.view.isHidden = false }
    }
}

extension GlossHost: MarginTapTarget {
    func opener(at point: CGPoint) -> (() -> Void)? {
        column.opener(at: point, width: bounds.width, pinned: pin.view.isHidden ? nil : pinned.map { ($0, pin.view.frame) })
    }
}
#endif

