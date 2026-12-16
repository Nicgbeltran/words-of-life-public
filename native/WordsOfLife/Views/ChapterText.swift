import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
typealias PlatformImage = UIImage
#endif

/// The iPad's chapter text view is inside its own update (lane S1): a selection it reports then is
/// set on the next turn (ReaderView's `onSelect`), never inside the update, where live views beside
/// the drawing box made an AttributeGraph cycle that hung the app (docs/reliability/).
@MainActor enum ChapterTextUpdate {
    static var depth = 0
    static var inside: Bool { depth > 0 }
    /// The latest selection reported; a report waiting a turn is dropped once a newer one comes.
    static var reports = 0
}

/// What the reader shows besides the verses: NASB's translators' notes, italics and headings
/// (NasbExtras.swift), and the Greek or Hebrew under each verse. AppModel.ReaderOptions decides.
struct ChapterExtras {
    var nasb: NasbChapter?
    /// Footnote letters and italics (a psalm's title always shows, only its letters follow this).
    var showNotes = true
    /// Section headings, Psalm 119's stanzas and the Psalter's books.
    var showHeadings = true
    /// The original words by verse (verse 0: a psalm's title); empty when the view is off.
    var words: [Int: [ReferenceData.Word]] = [:]
    var rows = InterlinearRows()
    /// Another translation, in small type under each verse it has (outside the verse's words).
    var beside: OpenLibrary.BesideText?
    /// The chapter's original words and NASB95's links to them (Model/Interlinear.swift), for
    /// English order and for lighting a word's partners; nil when nothing shows them.
    var originals: ChapterOriginals?
    /// English order's rows under each English word (ReverseInterlinear.swift); nil for none.
    var reverseRows: ReverseRows?
    /// Non-destructive inductive study lenses (Model/InductiveLenses.swift); never writes `Mark` rows.
    var lensOverlay: ChapterLensOverlay?
}

/// A column in the text view's right margin beside the verses (the glosses, MarginGlosses.swift;
/// docs/redesign.md). It stands inside the text view, as the ink does (decision 59), so it scrolls
/// with the words, and it's placed again from where the verses are whenever the text reflows.
struct ChapterMargin {
    /// The room kept at the text's right: the gap after the text, then the column.
    var gap: CGFloat
    var width: CGFloat
    /// What the column shows: it's made again when this changes.
    var key: String
    /// The room kept at the text's left for the left writing margin (its column and the gap), 0 for none
    /// (lane side-margins). With it the page is wider than the tile where it must be, and moves sideways.
    var leftWidth: CGFloat = 0
    /// Lock to the Text: the page stays with the text centred and doesn't move sideways.
    var lockedToText = false
    /// What the column is handed without being made again (the selected verses, whose gloss stands
    /// out): asked of the view it shows each time the key is unchanged. Making the column again for a
    /// selection placed every gloss again and hosted a new column at each click (lane speed-audit).
    var refresh: @MainActor (_ shown: InkBaseView) -> Void = { _ in }
    /// The column's view for where the verses are now (the text view's points; the column's own
    /// left is x 0) at this size, given the view it showed before, to reuse.
    var make: @MainActor (_ spans: [Int: VerseSpan], _ size: CGSize, _ reuse: InkBaseView?) -> InkBaseView
}

/// What shows under each Greek or Hebrew word, as on the web (the original always does).
struct InterlinearRows: Codable, Hashable {
    var translit = true
    var lemma = false
    var gloss = true
    var strong = false
    var parsing = false
    var key: String { [translit, lemma, gloss, strong, parsing].map { $0 ? "1" : "0" }.joined() }
}

/// The chapter as one attributed string. Each verse's text is there exactly, in one or more pieces
/// (a footnote letter or a heading NASB begins mid-verse sits between two), and the layout knows
/// where each piece is, so a selection maps to exact words (verse and UTF-16 offset) the same way
/// the web app's anchors do. Headings, footnote letters and the original words are outside them.
struct ChapterLayout {
    /// Two layout keys ("Book N#…|inputs") are the same chapter, so the text view keeps its place and
    /// selection: the whole name before "#", never a prefix of it ("Acts 10" isn't "Acts 1"; until the
    /// new-user walk of 2026-10-20 a jump between them kept the old selection and offset).
    static func sameChapter(_ shown: String?, _ key: String) -> Bool {
        guard let shown else { return false }
        return shown.components(separatedBy: "#").first == key.components(separatedBy: "#").first
    }

    struct Segment: Equatable {
        /// Where in the verse's text the piece starts, and where it is in the attributed string.
        var offset: Int
        var range: NSRange
    }
    /// What a click on a footnote letter or an original word opens.
    enum Target: Equatable {
        case note(NasbNote, reference: String)
        /// An original word under a verse: its Strong's number, the word, its verse and place there.
        case word(strong: String, original: String, verse: Int, position: Int)
        /// A verse number: a click selects the whole verse (Shift-click a range).
        case verse(Int)
        /// The pen after a verse's number: its notes.
        case notes(Int)
        /// A Scripture reference in a book's words (BookText.swift): it opens, or the Bible goes there.
        case passage(PassageRef)
        /// A link out of a book's words to a web page (a BibleProject episode's Listen link, lane
        /// listen-links): the book reader opens it in the browser.
        case web(URL)
        /// The mark before a verse the sermon you're in cites (SermonCitations.swift): it says so.
        case cited(Int)
    }
    static let targetKey = NSAttributedString.Key("WordsOfLifeTarget")

    /// A target as the text holds it (`targetKey`'s value): the target itself, not its place in
    /// `targets`, so text that didn't change compares equal from one build to the next and a block
    /// spliced into the text view (lane N1) leaves every other target's meaning as it was; until N1 an
    /// index into `targets`, which a new pen shifted for every later verse. `ordinal` counts earlier
    /// occurrences of the same target, so two links to one passage stay two runs.
    final class TargetRef: NSObject {
        let target: Target
        let ordinal: Int
        private let key: String

        init(_ target: Target, ordinal: Int, key: String) {
            self.target = target
            self.ordinal = ordinal
            self.key = key
        }

        /// Tells one link from another (a reference's preview, PassagePopover): the same for the same
        /// target and ordinal in every build.
        var id: Int { hash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? TargetRef else { return false }
            return other === self || (other.ordinal == ordinal && other.key == key && other.target == target)
        }

        override var hash: Int {
            var h = Hasher()
            h.combine(key)
            h.combine(ordinal)
            return h.finalize()
        }
    }

    /// A text attachment that compares by what it shows (an original word's chip, a cited verse's
    /// mark), not by identity: every build makes them afresh, and an unchanged paragraph must compare
    /// equal so the text view doesn't splice it again (lane N1).
    final class KeyedAttachment: NSTextAttachment {
        let key: String
        init(key: String) {
            self.key = key
            super.init(data: nil, ofType: nil)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? KeyedAttachment else { return false }
            return other === self || (other.key == key && other.bounds == bounds)
        }
        override var hash: Int { key.hashValue }
    }

    /// The target a text attribute holds (`targetKey`), whichever kind of text made it.
    static func target(_ value: Any?) -> Target? { (value as? TargetRef)?.target }

    var anchorChapter: Library.Chapter?
    var text = NSMutableAttributedString()
    var verseSegments: [Int: [Segment]] = [:]
    var verseLengths: [Int: Int] = [:]
    /// NASB95's verse texts and their italics (words the translators supplied), for its links to
    /// the Greek and Hebrew (ReverseInterlinear); empty on another Bible's page.
    var verseTexts: [Int: String] = [:]
    /// The page's own verse texts, whatever its Bible, for a tap on a word (the word card, WordCard.swift).
    var wordTexts: [Int: String] = [:]
    var verseItalics: [Int: [Range<Int>]] = [:]
    var targets: [Target] = []
    /// How many times each target has been made so far in this build (TargetRef's ordinal).
    private var targetOrdinals: [String: Int] = [:]

    /// A target for the text: kept in `targets` and returned as the attribute's value.
    mutating func ref(_ target: Target) -> TargetRef {
        targets.append(target)
        let key = String(describing: target)
        let ordinal = targetOrdinals[key, default: 0]
        targetOrdinals[key] = ordinal + 1
        return TargetRef(target, ordinal: ordinal, key: key)
    }
    /// Another Bible on the page (BibleSwitcher.swift): marks and notes, anchored to NASB95's words,
    /// cover their whole verses here.
    var wholeVerses = false
    /// The verses the sermon you're in cites, marked by their numbers (SermonCitations.swift).
    var cited: CitedVerses?
    /// Where room opens after a verse (lane 4, PageWriting.swift): the verse to the break ending its
    /// paragraph, whose spacing below is the room. The writing layer puts the room's ruled lines there.
    var roomBreaks: [Int: Int] = [:]
    /// The body text's size, when the first verse's isn't (a book's page may begin with a heading or a
    /// note: lane Pen on books; Codex's review of step 2): what the room opened and the writing layer's
    /// rules and strokes are measured in. nil: the first verse's (the Bible's).
    var bodyEm: CGFloat?
    /// English order's columns under the words, and what lights a word's partners
    /// (ReverseInterlinear.swift); nil when neither shows.
    var interlinear: InterlinearLayout?
    var sympathy: SympathyIndex?
    /// Where the words of each verse's line underneath (another translation) are in the text.
    var besideSpans: [Int: NSRange] = [:]

    static let highlightColors: [String: (light: String, dark: String)] = [
        "gold": ("#f5e8aa", "#655b2d"), "green": ("#dbeccf", "#3a5732"), "blue": ("#d6e9f8", "#315263"),
        "rose": ("#f4d8dc", "#694048"), "purple": ("#e5ddf5", "#514369"), "orange": ("#f8dcc0", "#6b4a2a"),
        "red": ("#f6cfc9", "#6e3530"), "gray": ("#e3e6e3", "#474d4a"), "brown": ("#e8d9c8", "#5a4733"),
    ]

    /// `covered`: verses the commentary beside the text has a note starting on, whose numbers get a
    /// dotted underline in green (the web app's dot under the number). `mentioned`: verses notes on
    /// other verses name in their words (NoteMentions), with how many, which get the pen too.
    /// `look`: the typeface and line spacing chosen in Reader options (ReadingLook.swift).
    ///
    /// The page is set as a printed Bible's (decision 62): the chapter's number large at its
    /// first verse, small bold verse numbers, section headings in the text's bold, LORD and the
    /// Old Testament quoted in small capitals, and every line the same height whatever is in it.
    /// `byVerse`: the page is another Bible than the marks' (BibleSwitcher.swift), so each mark and note
    /// covers its whole verses; `studyChapter` is then NASB95's chapter, which says which notes are
    /// on the whole chapter. `cited`: the verses the sermon you're in cites, marked before their
    /// numbers (SermonCitations.swift).
    init(chapter: Library.Chapter, marks: [Mark], notes: [Note], fontSize: CGFloat, dark: Bool, covered: Set<Int> = [],
         mentioned: [Int: Int] = [:], extras: ChapterExtras = ChapterExtras(), look: ReadingStyle = .standard,
         byVerse: Bool = false, studyChapter: Library.Chapter? = nil, cited: CitedVerses? = nil, room: [Int: CGFloat] = [:]) {
        anchorChapter = chapter
        wholeVerses = byVerse
        self.cited = cited
        let palette = ReadingPalette.of(dark: dark)
        // A Greek Bible on the page (SBLGNT, the Statistical Restoration) is set in Palatino, which has
        // Greek; the reading faces don't.
        let greekPage = byVerse && OpenLibrary.isGreek(chapter.verses.first { !$0.text.isEmpty }?.text ?? "")
        let serif = greekPage ? PlatformFont(name: "Palatino", size: fontSize) ?? look.font(fontSize) : look.font(fontSize)
        let italic = greekPage ? PlatformFont(name: "Palatino-Italic", size: fontSize) ?? serif : look.font(fontSize, italic: true)
        let numberFont = look.font((fontSize * 0.56).rounded(), bold: true)
        let ink = palette.platform(palette.ink)
        let muted = palette.platform(palette.muted)
        let numberInk = palette.platform(palette.number)
        // The binding's accent, and its rubric for the chapter's numeral (lane Binding): dynamic,
        // so a new binding redraws the page without laying it out again.
        let green = Theme.platformAccent
        let rubric = Theme.platformRubric
        // One height for every line (a pen, a footnote letter or a symbol from another font would
        // otherwise make its line taller), the chosen spacing.
        let paragraph = NSMutableParagraphStyle()
        let lineHeight = (fontSize * look.spacing.lineHeight).rounded()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        // English order (ReverseInterlinear.swift): room under every line for the rows under its words.
        let reverse = extras.reverseRows.flatMap { rows in
            extras.originals.map { InterlinearStyle(rows: rows, originals: $0, fontSize: fontSize, look: look, dark: dark) }
        }
        if let reverse { paragraph.lineSpacing = reverse.blockHeight }
        // A line of poetry (lane Data honest): a paragraph of its own, its wrapped remainder hanging
        // indented, as NASB's e-book sets the Psalms.
        let poem = paragraph.mutableCopy() as! NSMutableParagraphStyle
        poem.headIndent = (fontSize * 1.5).rounded()
        let headingStyle = NSMutableParagraphStyle()
        headingStyle.paragraphSpacingBefore = fontSize * 1.05
        // Room under a heading for the chapter's numeral rising from the first line.
        headingStyle.paragraphSpacing = fontSize * 0.45
        headingStyle.lineSpacing = fontSize * 0.15
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacingBefore = fontSize * 0.35
        titleStyle.paragraphSpacing = fontSize * 0.4
        titleStyle.lineSpacing = fontSize * 0.15
        let style = Style(fontSize: fontSize, serif: serif, italic: italic, ink: ink, muted: muted, green: green, dark: dark, look: look)
        let shown = (extras.nasb?.headings ?? []).filter { $0.kind == .title || extras.showHeadings }
        let interlinear = !extras.words.isEmpty
        // Under-the-verse lines put each verse in a paragraph of its own.
        let ownLines = interlinear || extras.beside != nil
        let reference = "\(chapter.book) \(chapter.chapter)"

        func newParagraph() {
            if text.length > 0, !text.string.hasSuffix("\n") {
                text.append(NSAttributedString(string: "\n", attributes: [.font: serif, .paragraphStyle: paragraph]))
            }
        }
        func heading(_ h: NasbHeading) {
            newParagraph()
            let line = NSMutableAttributedString()
            // Where the heading's own words start in the line (after a section's rule).
            var lead = 0
            switch h.kind {
            case .section:
                // A short rule before it, in the page's muted ink (the redesign, decision 80): outside
                // every verse's words, as the heading is.
                let size = max(ReaderType.least(14, fontSize), (fontSize * 0.86).rounded())
                line.append(NSAttributedString(string: "—\u{2002}", attributes: [.font: look.font(size), .foregroundColor: muted]))
                lead = line.length
                // In the text's own bold, a little smaller, as the ESV prints them.
                line.append(NSAttributedString(string: h.text, attributes: [
                    .font: look.font(max(ReaderType.least(14, fontSize), (fontSize * 0.86).rounded()), bold: true), .foregroundColor: ink, .kern: 0.1]))
            case .stanza:
                line.append(NSAttributedString(string: h.text.uppercased(), attributes: [
                    .font: look.font(max(ReaderType.least(12, fontSize), (fontSize * 0.66).rounded()), bold: true), .foregroundColor: green, .kern: 1.6]))
            case .book:
                line.append(NSAttributedString(string: h.text.uppercased(), attributes: [
                    .font: look.font(max(ReaderType.least(11, fontSize), (fontSize * 0.6).rounded()), bold: true), .foregroundColor: green, .kern: 2.6]))
            case .title:
                let small = look.font(fontSize * 0.84)
                let smallItalic = look.font(fontSize * 0.84, italic: true)
                let titleNotes = extras.showNotes ? h.notes : []
                for piece in NasbPieces.pieces(length: (h.text as NSString).length, italics: h.italics, notes: titleNotes) {
                    switch piece {
                    case .text(let r, let isItalic):
                        line.append(NSAttributedString(string: (h.text as NSString).substring(with: NSRange(location: r.lowerBound, length: r.count)),
                                                       attributes: [.font: isItalic ? smallItalic : small, .foregroundColor: muted]))
                    case .note(let n):
                        line.append(letter(n, reference: reference + " title", style: style))
                    case .heading, .line: break
                    }
                }
            }
            if h.kind == .section {
                // "The LORD, the Psalmist's Shepherd": its LORD in small capitals too.
                for found in ReadingStyle.smallCapitalRanges(in: h.text) {
                    let r = NSRange(location: found.location + lead, length: found.length)
                    guard NSMaxRange(r) <= line.length else { continue }
                    line.enumerateAttribute(.font, in: r) { value, range, _ in
                        if let font = value as? PlatformFont { line.addAttribute(.font, value: look.smallCapitals(of: font), range: range) }
                    }
                }
            }
            // A psalm's title sits close under its heading and over its first verse.
            let spacing = h.kind == .title ? titleStyle : headingStyle
            line.addAttribute(.paragraphStyle, value: spacing, range: NSRange(location: 0, length: line.length))
            text.append(line)
            text.append(NSAttributedString(string: "\n", attributes: [.font: serif, .paragraphStyle: spacing]))
        }

        // How many notes take in each verse (or name it), for the pen in the margin. A note on the
        // whole chapter (Note on Romans 8) has its pen at its first verse only, and no line under
        // its words, which would be every word (newcomer walkthrough idea 3).
        let places = notes.compactMap { note -> (Note, Anchor)? in note.anchor.projected(in: studyChapter ?? chapter).map { (note, $0) } }
        let wholeChapter = Set(places.filter { StudyActions.coversWholeChapter($0.1, in: studyChapter ?? chapter) }.map { $0.0.uid })
        var notedVerses: [Int: Int] = mentioned
        for (note, anchor) in places where anchor.start <= anchor.end {
            if wholeChapter.contains(note.uid) {
                notedVerses[anchor.start, default: 0] += 1
                continue
            }
            for n in anchor.start...anchor.end { notedVerses[n, default: 0] += 1 }
        }
        var lastPoetic = false
        for verse in chapter.verses {
            for h in shown where h.verse == verse.number && h.at == 0 { heading(h) }
            // A verse of poetry begins its own line, its number first; so does the prose after it.
            let poetic = extras.nasb?.isPoetry(verse.number) ?? false
            if ownLines || poetic || lastPoetic { newParagraph() }
            lastPoetic = poetic
            let verseStart = text.length
            let verseTarget = ref(.verse(verse.number))
            // The chapter's first verse has the chapter's number, large, rising from the line
            // (a printed Bible's chapter numeral); it selects verse 1 as its number would.
            let numeral = verse.number == 1
            // Another Bible on the page with no heading above its first verse (the Septuagint's, the
            // Vulgate's): a short line first, room for the numeral rising from the first line, as a
            // heading's spacing gives it, or its top is cut off (TextKit draws nothing above the
            // text's first line). NASB95's page keeps its text as it was.
            if numeral && text.length == 0 && byVerse {
                let room = NSMutableParagraphStyle()
                room.minimumLineHeight = (fontSize * 0.5).rounded()
                room.maximumLineHeight = room.minimumLineHeight
                text.append(NSAttributedString(string: "\n", attributes: [.font: serif, .paragraphStyle: room]))
            }
            var number: [NSAttributedString.Key: Any] = [
                .font: numeral ? look.font((fontSize * 1.9).rounded(), bold: true) : numberFont,
                .foregroundColor: numeral ? rubric : numberInk, .baselineOffset: numeral ? 0 : fontSize * 0.36, .paragraphStyle: paragraph,
                Self.targetKey: verseTarget,
            ]
            if numeral { number[.kern] = fontSize * 0.08 }
            #if os(macOS)
            number[.cursor] = NSCursor.pointingHand
            #endif
            if covered.contains(verse.number) {
                number[.foregroundColor] = green
                number[.underlineStyle] = NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue
                number[.underlineColor] = green
            }
            if let cited, cited.verses.contains(verse.number) {
                let citedTarget = ref(.cited(verse.number))
                text.append(Self.citedMark(cited, fontSize: fontSize, font: numberFont, dark: dark, paragraph: paragraph, target: citedTarget))
            }
            text.append(NSAttributedString(string: numeral ? "\(chapter.chapter)" : "\(verse.number)", attributes: number))
            if let count = notedVerses[verse.number] {
                // A pen for the verse's notes (with how many, when there are several).
                var pen: [NSAttributedString.Key: Any] = [
                    .font: numberFont, .foregroundColor: green, .baselineOffset: fontSize * 0.36, .paragraphStyle: paragraph,
                    Self.targetKey: ref(.notes(verse.number)),
                ]
                #if os(macOS)
                pen[.cursor] = NSCursor.pointingHand
                #endif
                text.append(NSAttributedString(string: "\u{00a0}✎" + (count > 1 ? "\(count)" : ""), attributes: pen))
            }
            // After the chapter's numeral, a word space of the text's size.
            text.append(NSAttributedString(string: "\u{00a0}", attributes: numeral ? [.font: serif, .paragraphStyle: paragraph] : [
                .font: numberFont, .foregroundColor: muted, .baselineOffset: fontSize * 0.36, .paragraphStyle: paragraph,
            ]))
            if verse.missing {
                text.append(NSAttributedString(string: "[Missing in the imported source]", attributes: [
                    .font: PlatformFont.systemFont(ofSize: fontSize * 0.7), .foregroundColor: muted, .paragraphStyle: paragraph,
                ]))
            } else {
                let words = verse.text as NSString
                let own = extras.showNotes ? extras.nasb?.verses[verse.number] : nil
                let inside = shown.filter { $0.verse == verse.number && $0.at > 0 }
                var segments: [Segment] = []
                let lines = extras.nasb?.lines[verse.number] ?? []
                for piece in NasbPieces.pieces(length: words.length, italics: own?.italics ?? [], notes: own?.notes ?? [], headings: inside, lines: lines) {
                    switch piece {
                    case .text(let r, let isItalic):
                        let start = text.length
                        text.append(NSAttributedString(string: words.substring(with: NSRange(location: r.lowerBound, length: r.count)), attributes: [
                            .font: isItalic ? italic : serif, .foregroundColor: ink, .paragraphStyle: paragraph,
                        ]))
                        segments.append(Segment(offset: r.lowerBound, range: NSRange(location: start, length: r.count)))
                    case .note(let n):
                        let mark = NSMutableAttributedString(attributedString: letter(n, reference: "\(reference):\(verse.number)", style: style))
                        mark.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: mark.length))
                        text.append(mark)
                    case .heading(let h):
                        heading(h)
                    case .line:
                        // A heading just set there has begun the line already: no empty one.
                        if !text.string.hasSuffix("\n") {
                            text.append(NSAttributedString(string: "\n", attributes: [.font: serif, .paragraphStyle: poem]))
                        }
                    }
                }
                verseSegments[verse.number] = segments
                verseLengths[verse.number] = words.length
                wordTexts[verse.number] = verse.text
                if !byVerse {
                    verseTexts[verse.number] = verse.text
                    verseItalics[verse.number] = extras.nasb?.verses[verse.number]?.italics ?? []
                }
                // LORD, and the Old Testament quoted in the New, in small capitals.
                for r in ReadingStyle.smallCapitalRanges(in: verse.text) {
                    for piece in textRanges(verse: verse.number, from: r.location, to: NSMaxRange(r)) {
                        text.enumerateAttribute(.font, in: piece) { value, range, _ in
                            if let font = value as? PlatformFont { text.addAttribute(.font, value: look.smallCapitals(of: font), range: range) }
                        }
                        if !look.face.smallCaps { text.addAttribute(.kern, value: fontSize * 0.035, range: piece) }
                    }
                }
            }
            text.append(NSAttributedString(string: " ", attributes: [.font: serif, .paragraphStyle: paragraph]))
            if poetic {
                // The verse's lines hang their wrapped remainders (a heading inside keeps its own spacing).
                let range = NSRange(location: verseStart, length: text.length - verseStart)
                text.enumerateAttribute(.paragraphStyle, in: range) { value, run, _ in
                    if (value as? NSParagraphStyle) == paragraph { text.addAttribute(.paragraphStyle, value: poem, range: run) }
                }
            }
            if interlinear {
                if verse.number == 1, let title = extras.words[0], !title.isEmpty { originals(title, label: "Title", style: style, rows: extras.rows) }
                if let line = extras.words[verse.number], !line.isEmpty { originals(line, label: nil, style: style, rows: extras.rows) }
            } else if reverse != nil, let found = extras.originals {
                // English order: a psalm's title, and a verse NASB95's links weren't made for, keep their chips.
                if verse.number == 1, let title = found.words[0], !title.isEmpty { originals(title, label: "Title", style: style, rows: extras.rows) }
                if found.alignment?.verses[verse.number] == nil, let line = found.words[verse.number], !line.isEmpty {
                    originals(line, label: nil, style: style, rows: extras.rows)
                }
            }
            if let beside = extras.beside, let other = beside.verses[verse.number] {
                besideSpans[verse.number] = besideLine(other, label: beside.short + (beside.labels[verse.number].map { " " + $0 } ?? ""), style: style)
            }
            // Room under the verse (writing on the page, lane 4): its paragraph ends here, and the
            // room's saved height (data, never a measured view) is the spacing after it, set below.
            if let points = room[verse.number], points > 0 {
                if !text.string.hasSuffix("\n") {
                    roomBreaks[verse.number] = text.length
                    text.append(NSAttributedString(string: "\n", attributes: [.font: serif, .paragraphStyle: paragraph]))
                } else {
                    roomBreaks[verse.number] = text.length - 1
                }
                if verse.number == chapter.verses.last?.number {
                    // A line after the chapter's last verse, so the spacing below it is laid out.
                    text.append(NSAttributedString(string: "\u{200B}", attributes: [.font: serif, .paragraphStyle: paragraph]))
                }
            }
        }
        // Non-destructive inductive study lenses (Wave 2): painted strictly outside saved user `Mark`
        // ranges so saved highlights never inherit bold/tint/underline attributes from a lens.
        if let overlay = extras.lensOverlay, !overlay.spans.isEmpty {
            var markedRanges: [NSRange] = []
            markedRanges.reserveCapacity(marks.count)
            for mark in marks {
                markedRanges.append(contentsOf: ranges(mark.anchor))
            }
            for span in overlay.spans {
                for piece in textRanges(verse: span.verse, from: span.location, to: span.location + span.length) {
                    for visible in Self.subtracting(markedRanges, from: piece) {
                        Self.applyLens(span, to: text, range: visible, serif: serif, dark: dark)
                    }
                }
            }
        }
        for mark in marks {
            for range in ranges(mark.anchor) {
                Self.apply(mark, to: text, range: range, serif: serif, dark: dark)
            }
        }
        // On another Bible's page a note's verses have its pen, without a line under every word.
        for note in notes where !wholeChapter.contains(note.uid) && !byVerse {
            for range in ranges(note.anchor) {
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue, range: range)
                text.addAttribute(.underlineColor, value: palette.platform(palette.noteLine), range: range)
            }
        }
        // English order's columns and the words that light together, once every font is final.
        if extras.originals != nil { layInterlinear(chapter: chapter, extras: extras, style: reverse, byVerse: byVerse) }
        Self.openRoom(room, at: roomBreaks, in: text)
    }

    /// The room under each verse: the spacing after the paragraph its break ends (the larger, if the
    /// paragraph had some), in points.
    static func openRoom(_ room: [Int: CGFloat], at breaks: [Int: Int], in text: NSMutableAttributedString) {
        let string = text.string as NSString
        for (verse, index) in breaks where index < text.length {
            guard let points = room[verse], points > 0 else { continue }
            let paragraph = string.paragraphRange(for: NSRange(location: index, length: 0))
            text.enumerateAttribute(.paragraphStyle, in: paragraph) { value, range, _ in
                let style = ((value as? NSParagraphStyle) ?? NSParagraphStyle.default).mutableCopy() as! NSMutableParagraphStyle
                style.paragraphSpacing = max(style.paragraphSpacing, points.rounded())
                text.addAttribute(.paragraphStyle, value: style, range: range)
            }
        }
    }

    struct Style {
        var fontSize: CGFloat, serif: PlatformFont, italic: PlatformFont, ink: PlatformColor, muted: PlatformColor, green: PlatformColor
        var dark: Bool
        var look = ReadingStyle.standard
    }

    /// A footnote letter: small, raised, green, and a target to open its note.
    private mutating func letter(_ note: NasbNote, reference: String, style: Style) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: PlatformFont.systemFont(ofSize: max(ReaderType.least(9, style.fontSize), style.fontSize * 0.5), weight: .semibold),
            .foregroundColor: style.green, .baselineOffset: style.fontSize * 0.42, Self.targetKey: ref(.note(note, reference: reference)),
        ]
        #if os(macOS)
        attributes[.cursor] = NSCursor.pointingHand
        #endif
        return NSAttributedString(string: note.letter, attributes: attributes)
    }

    /// Another translation's verse, as the web app's line under the verse: its short name in
    /// green, then its words, smaller and muted, in a paragraph of its own. Returns where its words are.
    private mutating func besideLine(_ words: String, label: String, style: Style) -> NSRange {
        if text.length > 0, !text.string.hasSuffix("\n") {
            text.append(NSAttributedString(string: "\n", attributes: [.font: style.serif]))
        }
        let line = NSMutableParagraphStyle()
        line.lineSpacing = style.fontSize * 0.2
        line.paragraphSpacing = style.fontSize * 0.55
        line.firstLineHeadIndent = style.fontSize * 0.9
        line.headIndent = style.fontSize * 0.9
        let start = text.length
        text.append(NSAttributedString(string: label + "  ", attributes: [
            .font: PlatformFont.systemFont(ofSize: max(ReaderType.least(9, style.fontSize), style.fontSize * 0.5), weight: .semibold), .foregroundColor: style.green]))
        // Greek (the Septuagint's, the Statistical Restoration) keeps Palatino, which has it.
        let greek = OpenLibrary.isGreek(words) ? PlatformFont(name: "Palatino", size: style.fontSize * 0.8) : nil
        let at = text.length
        text.append(NSAttributedString(string: words, attributes: [
            .font: greek ?? style.look.font(style.fontSize * 0.8), .foregroundColor: style.muted]))
        text.append(NSAttributedString(string: "\n", attributes: [.font: style.serif]))
        text.addAttribute(.paragraphStyle, value: line, range: NSRange(location: start, length: text.length - start))
        return NSRange(location: at, length: (words as NSString).length)
    }

    /// A verse's Greek or Hebrew, word by word: each word drawn as a small block (the original over
    /// the chosen rows), in a paragraph of its own, right to left for Hebrew. A click opens its study.
    private mutating func originals(_ words: [ReferenceData.Word], label: String?, style: Style, rows: InterlinearRows) {
        let hebrew = words.first?.hebrew ?? false
        let line = NSMutableParagraphStyle()
        line.lineSpacing = 4
        line.paragraphSpacing = style.fontSize * 0.6
        line.baseWritingDirection = hebrew ? .rightToLeft : .leftToRight
        line.alignment = .natural
        if text.length > 0, !text.string.hasSuffix("\n") {
            text.append(NSAttributedString(string: "\n", attributes: [.font: style.serif]))
        }
        let start = text.length
        if let label {
            text.append(NSAttributedString(string: label.uppercased() + "  ", attributes: [
                .font: PlatformFont.systemFont(ofSize: max(ReaderType.least(9, style.fontSize), style.fontSize * 0.45), weight: .semibold), .foregroundColor: style.green, .kern: 1]))
        }
        let gap = NSAttributedString(string: " ", attributes: [.font: PlatformFont.systemFont(ofSize: style.fontSize * 0.5)])
        for (i, word) in words.enumerated() {
            if i > 0 { text.append(gap) }
            // Keyed by what it shows, so an unchanged chip compares equal from one build to the next.
            let attachment = KeyedAttachment(key: "chip|\(word.strong)|\(word.original)|\(word.lemma)|\(word.translit)|\(word.gloss)|\(word.grammar)|"
                                             + "\(rows.key)|\(style.fontSize)|\(style.dark)|\(style.look.key)")
            let (image, size) = Self.chip(word, rows: rows, style: style)
            // Read as the word it is, not "image" (W1-78).
            let spoken = [word.original, word.translit, word.gloss].filter { !$0.isEmpty }.joined(separator: ", ")
            #if os(macOS)
            image.accessibilityDescription = spoken
            #else
            image.accessibilityLabel = spoken
            #endif
            attachment.image = image
            attachment.bounds = CGRect(x: 0, y: -(size.height - style.fontSize * 0.8), width: size.width, height: size.height)
            let chip = NSMutableAttributedString(attachment: attachment)
            chip.addAttribute(Self.targetKey, value: ref(.word(strong: word.strong, original: word.original, verse: word.verse, position: word.position)),
                              range: NSRange(location: 0, length: chip.length))
            #if os(macOS)
            chip.addAttribute(.cursor, value: NSCursor.pointingHand, range: NSRange(location: 0, length: chip.length))
            #endif
            text.append(chip)
        }
        text.append(NSAttributedString(string: "\n", attributes: [.font: style.serif]))
        text.addAttribute(.paragraphStyle, value: line, range: NSRange(location: start, length: text.length - start))
    }

    /// One word's block: the original, then transliteration, dictionary form, gloss, Strong's number
    /// and parsing as chosen, centred, as the web app's chips are.
    static func chip(_ word: ReferenceData.Word, rows: InterlinearRows, style: Style) -> (PlatformImage, CGSize) {
        let size = style.fontSize
        let small = max(ReaderType.least(10, size), size * 0.5)
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        var lines: [NSAttributedString] = []
        let originalFont = PlatformFont(name: word.hebrew ? "Times New Roman" : "Palatino", size: word.hebrew ? size * 1.08 : size * 0.86)
            ?? .systemFont(ofSize: size)
        lines.append(NSAttributedString(string: word.original, attributes: [.font: originalFont, .foregroundColor: style.ink, .paragraphStyle: center]))
        func row(_ string: String, _ font: PlatformFont, _ color: PlatformColor) {
            guard !string.isEmpty else { return }
            lines.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: center]))
        }
        if rows.translit { row(word.translit, .systemFont(ofSize: small), style.muted) }
        if rows.lemma { row(word.lemma.isEmpty ? "–" : word.lemma, PlatformFont(name: word.hebrew ? "Times New Roman" : "Palatino", size: max(ReaderType.least(12, size), size * 0.62)) ?? .systemFont(ofSize: small), style.muted) }
        if rows.gloss { row(word.gloss, .systemFont(ofSize: small), style.ink) }
        if rows.strong { row(word.strong, .monospacedDigitSystemFont(ofSize: small, weight: .regular), style.green) }
        if rows.parsing {
            #if os(macOS)
            let italicSmall = NSFontManager.shared.convert(.systemFont(ofSize: small), toHaveTrait: .italicFontMask)
            #else
            let italicSmall = UIFont.italicSystemFont(ofSize: small)
            #endif
            row(Morphology.parsing(word.grammar, hebrew: word.hebrew).short, italicSmall, style.muted)
        }
        let maxWidth = size * 6
        let measured = lines.map { $0.boundingRect(with: CGSize(width: maxWidth, height: 400), options: [.usesLineFragmentOrigin], context: nil).size }
        let width = ceil(min(maxWidth, measured.map(\.width).max() ?? 0)) + 8
        let height = ceil(measured.map(\.height).reduce(0, +)) + 6
        let canvas = CGSize(width: width, height: height)
        func draw() {
            var y: CGFloat = 3
            for (string, box) in zip(lines, measured) {
                string.draw(with: CGRect(x: 4, y: y, width: width - 8, height: ceil(box.height)), options: [.usesLineFragmentOrigin], context: nil)
                y += ceil(box.height)
            }
        }
        #if os(macOS)
        let image = NSImage(size: canvas, flipped: true) { _ in draw(); return true }
        #else
        let image = UIGraphicsImageRenderer(size: canvas).image { _ in draw() }
        #endif
        return (image, canvas)
    }

    /// Stronger shades for coloured text, underlines and glows.
    static let inkColors: [String: (light: String, dark: String)] = [
        "gold": ("#b08800", "#e3c25a"), "green": ("#2f7d4f", "#82cf9d"), "blue": ("#2f6fb5", "#82b4ec"),
        "rose": ("#c2185b", "#f08fb3"), "purple": ("#7b4fb3", "#bb9de8"), "orange": ("#d9480f", "#f5a46b"),
        "red": ("#c0392b", "#f08b7f"), "gray": ("#6b7871", "#a9b5ae"), "brown": ("#8d5a2b", "#d2a679"),
    ]

    /// A highlight drawn with text attributes, which keep every offset exact. Underlines, emphasis,
    /// size, strikethrough, coloured text and glows are drawn as on the web; boxes, brackets and
    /// margin marks show as a tinted background, and study symbols as their effect in their colour.
    /// What each style shows as is HighlightStyle.Look (HighlightStyles.swift), which the Styles
    /// menu and the swatches read too, so a style is never offered as something it isn't (W1-16).
    static func apply(_ mark: Mark, to text: NSMutableAttributedString, range: NSRange, serif: PlatformFont, dark: Bool) {
        let fill = highlightColors[mark.color] ?? highlightColors["gold"]!
        let ink = inkColors[mark.color] ?? inkColors["gold"]!
        let fillColor = PlatformColor(hex: dark ? fill.dark : fill.light)
        let inkColor = PlatformColor(hex: dark ? ink.dark : ink.light)
        let looks = HighlightStyle.named(mark.style)?.looks ?? [.highlight]
        for look in looks {
            switch look {
            case .highlight:
                text.addAttribute(.backgroundColor, value: fillColor, range: range)
            case .solid:
                text.addAttribute(.backgroundColor, value: inkColor.withAlphaComponent(dark ? 0.55 : 0.45), range: range)
            case .coloredWords:
                text.addAttribute(.foregroundColor, value: inkColor, range: range)
            case .underline, .thinUnderline:
                text.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | (look == .thinUnderline ? 0 : NSUnderlineStyle.thick.rawValue),
                                    .underlineColor: inkColor], range: range)
            case .doubleUnderline, .thickDoubleUnderline:
                text.addAttributes([.underlineStyle: NSUnderlineStyle.double.rawValue | (look == .thickDoubleUnderline ? NSUnderlineStyle.thick.rawValue : 0),
                                    .underlineColor: inkColor], range: range)
            case .dashDotUnderline:
                text.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDashDot.rawValue | NSUnderlineStyle.thick.rawValue,
                                    .underlineColor: inkColor], range: range)
            case .dottedUnderline:
                text.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue | NSUnderlineStyle.thick.rawValue,
                                    .underlineColor: inkColor], range: range)
            case .strike:
                text.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: inkColor], range: range)
            case .bold, .italic, .larger, .smallCaps:
                let effect = look == .bold ? "bold" : look == .italic ? "italic" : look == .larger ? "large" : "small-caps"
                text.addAttribute(.font, value: Self.font(serif, effect), range: range)
                if look != .larger { text.addAttribute(.foregroundColor, value: inkColor, range: range) }
            case .shadow, .glow, .fire:
                let shadow = NSShadow()
                shadow.shadowColor = (look == .fire ? PlatformColor(hex: "#e8590c") : inkColor).withAlphaComponent(0.8)
                shadow.shadowBlurRadius = look == .shadow ? 1.5 : 6
                shadow.shadowOffset = look == .shadow ? CGSize(width: 1.5, height: -1.5) : .zero
                text.addAttribute(.shadow, value: shadow, range: range)
                if look == .fire { text.addAttribute(.foregroundColor, value: PlatformColor(hex: dark ? "#ffb070" : "#c2410c"), range: range) }
            }
        }
    }

    /// Subtracts `excluded` ranges from `target` so saved user marks completely override lens styling.
    static func subtracting(_ excluded: [NSRange], from target: NSRange) -> [NSRange] {
        guard target.length > 0 else { return [] }
        var remaining = [target]
        for cut in excluded where cut.length > 0 {
            let cutStart = cut.location
            let cutEnd = NSMaxRange(cut)
            var next: [NSRange] = []
            for r in remaining {
                let start = r.location
                let end = NSMaxRange(r)
                if cutEnd <= start || cutStart >= end {
                    next.append(r)
                } else {
                    if cutStart > start { next.append(NSRange(location: start, length: cutStart - start)) }
                    if cutEnd < end { next.append(NSRange(location: cutEnd, length: end - cutEnd)) }
                }
            }
            remaining = next
            if remaining.isEmpty { break }
        }
        return remaining
    }

    /// Paint a single non-destructive inductive lens span (gentle wash, colored underline, or bold tint).
    static func applyLens(_ span: LensSpan, to text: NSMutableAttributedString, range: NSRange, serif: PlatformFont, dark: Bool) {
        let fill = highlightColors[span.color] ?? highlightColors["gold"]!
        let ink = inkColors[span.color] ?? inkColors["gold"]!
        let fillColor = PlatformColor(hex: dark ? fill.dark : fill.light)
        let inkColor = PlatformColor(hex: dark ? ink.dark : ink.light)
        switch span.style {
        case .wash:
            text.addAttribute(.backgroundColor, value: fillColor.withAlphaComponent(dark ? 0.55 : 0.65), range: range)
        case .underline:
            text.addAttributes([
                .underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.thick.rawValue,
                .underlineColor: inkColor.withAlphaComponent(dark ? 0.85 : 0.78),
            ], range: range)
        case .boldTint:
            text.addAttribute(.font, value: Self.font(serif, "bold"), range: range)
            text.addAttribute(.foregroundColor, value: inkColor, range: range)
        }
    }

    static func font(_ serif: PlatformFont, _ effect: String) -> PlatformFont {
        let size = serif.pointSize
        switch effect {
        case "large": return PlatformFont(name: serif.fontName, size: size * 1.18) ?? serif
        // The text's own bold and italic, whichever typeface it's in.
        case "bold", "italic":
            #if os(macOS)
            return NSFontManager.shared.convert(serif, toHaveTrait: effect == "bold" ? .boldFontMask : .italicFontMask)
            #else
            return serif.fontDescriptor.withSymbolicTraits(effect == "bold" ? .traitBold : .traitItalic).map { UIFont(descriptor: $0, size: size) } ?? serif
            #endif
        default:
            // Small capitals by font feature: the letters (and so the offsets) stay as they are.
            #if os(macOS)
            let descriptor = serif.fontDescriptor.addingAttributes([.featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kLowerCaseType, NSFontDescriptor.FeatureKey.selectorIdentifier: kLowerCaseSmallCapsSelector]]])
            return NSFont(descriptor: descriptor, size: size) ?? serif
            #else
            let descriptor = serif.fontDescriptor.addingAttributes([.featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kLowerCaseType, UIFontDescriptor.FeatureKey.selector: kLowerCaseSmallCapsSelector]]])
            return UIFont(descriptor: descriptor, size: size)
            #endif
        }
    }

    /// The attributed-string ranges covering a verse's text from `from` to `to` (one per piece).
    func textRanges(verse n: Int, from: Int, to: Int) -> [NSRange] {
        (verseSegments[n] ?? []).compactMap { s in
            let a = max(from, s.offset), b = min(to, s.offset + s.range.length)
            return b > a ? NSRange(location: s.range.location + a - s.offset, length: b - a) : nil
        }
    }

    /// Where a verse offset falls in the attributed string. Between two pieces (a footnote letter
    /// between), a start goes after the letter and an end before it.
    func location(verse n: Int, offset: Int, end: Bool) -> Int? {
        guard let segments = verseSegments[n], let first = segments.first, let last = segments.last else { return nil }
        let pieces = end ? segments : segments.reversed()
        for s in pieces where offset >= s.offset && offset <= s.offset + s.range.length {
            return s.range.location + offset - s.offset
        }
        return offset <= first.offset ? first.range.location : NSMaxRange(last.range)
    }

    /// The ranges an anchor covers, one or more per verse.
    func ranges(_ raw: Anchor) -> [NSRange] {
        var a = raw
        if let page = anchorChapter {
            guard let part = raw.projected(in: page) else { return [] }
            a = part
        }
        // A reversed anchor (from an old or damaged import) draws nothing rather than trapping.
        guard a.start <= a.end else { return [] }
        return (a.start...a.end).flatMap { n -> [NSRange] in
            guard let length = verseLengths[n] else { return [] }
            // Another Bible's page: NASB95's offsets mean nothing in its words, so the whole verse.
            let from = n == a.start && !wholeVerses ? min(a.startOffset, length) : 0
            let to = n == a.end && !wholeVerses ? min(a.endOffset, length) : length
            return to > from ? textRanges(verse: n, from: from, to: to) : []
        }
    }

    /// The text range of a selection (for revealing it).
    func range(of s: AppModel.Selection) -> NSRange? {
        guard let firstLength = verseLengths[s.start], let lastLength = verseLengths[s.end],
              let from = location(verse: s.start, offset: min(s.startOffset ?? 0, firstLength), end: false),
              let to = location(verse: s.end, offset: min(s.endOffset ?? lastLength, lastLength), end: true) else { return nil }
        return to > from ? NSRange(location: from, length: to - from) : nil
    }

    /// Each verse's span, from its first piece to its last (a letter or a mid-verse heading inside).
    var verseRanges: [Int: NSRange] {
        verseSegments.compactMapValues { pieces in
            guard let first = pieces.first, let last = pieces.last else { return nil }
            return NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        }
    }

    /// The verse at a place in the text (the reader's top line, for the commentary that follows
    /// your reading): the verse whose words run past it, else the last verse.
    func verse(at index: Int) -> Int? {
        let ends = verseSegments.compactMap { n, segments in segments.last.map { (verse: n, end: NSMaxRange($0.range)) } }
            .sorted { $0.end < $1.end }
        return ends.first { $0.end > index }?.verse ?? ends.last?.verse
    }

    /// A place in the text as a verse and how far from its start (a heading or number just before
    /// it is a little before: negative), which another layout of the chapter finds again (Back's
    /// reading spot, idea 65).
    func spot(at index: Int) -> AppModel.ReadingSpot? {
        guard let verse = verse(at: index), let range = verseRanges[verse] else { return nil }
        return AppModel.ReadingSpot(verse: verse, offset: index - range.location)
    }

    /// Where a reading spot is in this layout's text: within its verse, or the verse's end if the
    /// verse is shorter here; nil for a verse this chapter doesn't have.
    func index(of spot: AppModel.ReadingSpot) -> Int? {
        guard let range = verseRanges[spot.verse], text.length > 0 else { return nil }
        return max(0, min(range.location + min(spot.offset, max(range.length - 1, 0)), text.length - 1))
    }

    // MARK: The verse at the top, held (lane ni-fixes, W1-77)

    /// What keeps the verse at the top in place while the text changes under it (Under each verse,
    /// an interlinear, room or a mark above, a pane closed and the lines rewrapped). Until this lane
    /// the reader kept its pixel offset, so text growing above moved the page (KJV under each verse
    /// jumped Romans 21:15 to 21:7). The place is a verse and how far into it (never a pixel), and
    /// how far that line's top was below the view's top edge; the ink re-lays out with the text, and
    /// nothing stored moves.
    struct TopHold: Equatable {
        var spot: AppModel.ReadingSpot
        /// The spot's line top below the view's top edge, in points (negative: partly above it).
        var below: CGFloat
    }

    /// The place at the view's top edge (`top`, in the text container's coordinates): the verse that
    /// begins on the top line (verses run on in a paragraph, so the line may open with the end of
    /// the one before: it's the verse beginning there that's read as the one at the top), else the
    /// words the top line begins with. Text before a verse (its number, a heading, the line under
    /// the verse before it) holds that verse's start. Nil at the chapter's very top.
    func topHold(top: CGFloat, manager: NSLayoutManager, container: NSTextContainer) -> TopHold? {
        guard top > 1, text.length > 0, manager.numberOfGlyphs > 0 else { return nil }
        let glyph = manager.glyphIndex(for: CGPoint(x: 20, y: top + 1), in: container)
        guard var spot = spot(at: manager.characterIndexForGlyph(at: glyph)) else { return nil }
        var lineGlyphs = NSRange()
        _ = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
        let lineChars = manager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
        if spot.offset > 0, let begins = verseRanges.filter({ NSLocationInRange($0.value.location, lineChars) }).min(by: { $0.value.location < $1.value.location }) {
            spot = AppModel.ReadingSpot(verse: begins.key, offset: 0)
        }
        guard let range = verseRanges[spot.verse] else { return nil }
        spot.offset = max(0, spot.offset)
        spot.lineFraction = 0
        let at = min(range.location + min(spot.offset, max(range.length - 1, 0)), text.length - 1)
        let line = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: at), effectiveRange: nil)
        return TopHold(spot: spot, below: line.minY - top)
    }

    /// Where the view's top edge goes (text container coordinates) to put a held place back.
    func top(for hold: TopHold, manager: NSLayoutManager, container: NSTextContainer) -> CGFloat? {
        guard let index = index(of: hold.spot) else { return nil }
        manager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(text.length, index + 1)))
        let line = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: index), effectiveRange: nil)
        return line.minY - hold.below
    }

    /// A selection as verses and offsets; nil when it holds only verse numbers, headings, letters
    /// and spaces.
    func selection(for range: NSRange) -> AppModel.Selection? {
        guard range.length > 0 else { return nil }
        let end = NSMaxRange(range)
        var touched: [(verse: Int, from: Int, to: Int)] = []
        for (n, segments) in verseSegments {
            let hits = segments.filter { NSIntersectionRange($0.range, range).length > 0 }
            guard let first = hits.first, let last = hits.last else { continue }
            touched.append((n, first.offset + max(0, range.location - first.range.location),
                            last.offset + min(last.range.length, end - last.range.location)))
        }
        touched.sort { $0.verse < $1.verse }
        guard let first = touched.first, let last = touched.last else { return nil }
        let whole = first.from == 0 && last.to == verseLengths[last.verse]
        return AppModel.Selection(start: first.verse, end: last.verse, startOffset: whole ? nil : first.from, endOffset: whole ? nil : last.to)
    }

    /// The target (footnote letter or original word) at a character, if any.
    func target(at index: Int) -> Target? {
        guard index >= 0, index < text.length else { return nil }
        return Self.target(text.attribute(Self.targetKey, at: index, effectiveRange: nil))
    }

    /// One NASB95 word on the page: its verse, its place among the verse's words (as
    /// nasb_align.sqlite3 counts them, NasbWords.words), where it is in the verse and in the text.
    struct WordSpot: Equatable {
        var verse: Int
        var word: Int
        var inVerse: NSRange
        var range: NSRange
        var text: String
        /// In italics: the translators supplied it.
        var supplied: Bool
    }

    /// The word at a character of the text (NASB95's, or another Bible's on the page), if it's on one (not a space, a verse number, a
    /// footnote letter or a heading).
    func word(at index: Int) -> WordSpot? {
        guard index >= 0, index < text.length, target(at: index) == nil else { return nil }
        for (n, segments) in verseSegments {
            guard let s = segments.first(where: { NSLocationInRange(index, $0.range) }) else { continue }
            let offset = s.offset + index - s.range.location
            guard let words = wordTexts[n].map(NasbWords.words(in:)),
                  let number = words.firstIndex(where: { NSLocationInRange(offset, $0) }) else { return nil }
            return word(verse: n, number: number)
        }
        return nil
    }

    /// A verse's word by its place; nil past its last word.
    func word(verse n: Int, number: Int) -> WordSpot? {
        guard let verseText = wordTexts[n] else { return nil }
        let words = NasbWords.words(in: verseText)
        guard words.indices.contains(number) else { return nil }
        let r = words[number]
        guard let from = location(verse: n, offset: r.location, end: false),
              let to = location(verse: n, offset: NSMaxRange(r), end: true), to > from else { return nil }
        let supplied = (verseItalics[n] ?? []).contains { $0.lowerBound <= r.location && NSMaxRange(r) <= $0.upperBound }
        return WordSpot(verse: n, word: number, inVerse: r, range: NSRange(location: from, length: to - from),
                        text: (verseText as NSString).substring(with: r), supplied: supplied)
    }

    /// The word under a point, or the nearest on its line within 22 points either side (so a word
    /// is a 44-point target), given how to find the character under a point (nil off the glyphs).
    func word(near point: CGPoint, index: (CGPoint) -> Int?) -> WordSpot? {
        for dx: CGFloat in [0, 4, -4, 8, -8, 12, -12, 16, -16, 22, -22] {
            if let i = index(CGPoint(x: point.x + dx, y: point.y)), let spot = word(at: i) { return spot }
        }
        return nil
    }

    /// The word before (-1) or after (+1) one, into the verse before or after at its ends.
    func word(from spot: WordSpot, step: Int) -> WordSpot? {
        if let next = word(verse: spot.verse, number: spot.word + step) { return next }
        let verses = wordTexts.keys.sorted()
        guard let i = verses.firstIndex(of: spot.verse) else { return nil }
        var j = i + step
        while verses.indices.contains(j) {
            let n = verses[j], count = NasbWords.words(in: wordTexts[n] ?? "").count
            if count > 0 { return word(verse: n, number: step > 0 ? 0 : count - 1) }
            j += step
        }
        return nil
    }
}

extension ChapterTextView {
    /// Words that start in the upper three-fifths of the view and fit (or run past its foot from
    /// there) are left where they are when gone to; elsewhere they're brought near the top.
    static func settled(_ rect: CGRect, in visible: CGRect) -> Bool {
        rect.minY >= visible.minY && rect.minY <= visible.minY + visible.height * 0.6
            && (rect.maxY <= visible.maxY || rect.height > visible.height * 0.4)
    }
}

extension PlatformColor {
    convenience init(hex: String) {
        let value = UInt64(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: String) { self.init(PlatformColor(hex: hex)) }
}

#if os(macOS)
/// A menu item that runs a closure (a word study in the chapter's right-click menu).
final class ActionMenuItem: NSMenuItem {
    private let run: () -> Void
    init(_ item: WordMenuItem) {
        run = item.action
        super.init(title: item.title, action: item.children.isEmpty ? #selector(fire) : nil, keyEquivalent: "")
        target = self
        if !item.children.isEmpty {
            let sub = NSMenu(title: item.title)
            for child in item.children { sub.addItem(ActionMenuItem(child)) }
            submenu = sub
        }
    }
    /// Never made from a nib; if it were, it would do nothing rather than stop the app
    /// (tests/test_native_source.py allows no fatalError outside failable initializers).
    required init(coder: NSCoder) {
        run = {}
        super.init(coder: coder)
    }
    @objc private func fire() { run() }
}

struct ChapterTextView: NSViewRepresentable {
    let layout: ChapterLayout
    let key: String
    var reveal: NSRange? = nil
    var revealToken = 0
    /// The words' selection is taken off the text view each time this changes (Make room clears
    /// the selection: the model's alone isn't enough, the text view's own selection would come back
    /// with the next layout).
    var deselectToken = 0
    /// Words to bring near the top without selecting them (a book opened at its place, the Bible
    /// following a book), each time the token changes.
    var scrollTo: NSRange? = nil
    var scrollToken = 0
    /// The first and last verses on screen, after scrolling settles (only while something follows it).
    var onVisible: ((Int, Int) -> Void)? = nil
    /// The line at the top (nil at the chapter's top), after scrolling settles: kept for Back (idea 65).
    var onSpot: ((AppModel.ReadingSpot?) -> Void)? = nil
    /// A top line to scroll back to, each time the token changes (Back).
    var spot: AppModel.ReadingSpot? = nil
    var spotToken = 0
    /// The chapter before (-1) or after (1), from ← and → in the scrolling reader (decision 4a): the
    /// Bible's reader in front only; nil on a book's page or a passage beside it.
    var turnChapter: ((Int) -> Void)? = nil
    /// The reader's keys stand down (the drawing box open beside it, the word study popup).
    var keysRest = false
    /// Whether this reader owns the front page in its tile/stack (false when retained opacity-hidden behind another tab).
    var isFront = true
    /// Room kept under the last line for the card at a chapter's end (ChapterEndCard; scrolling
    /// only: the paged reader's turns read the bottom inset). Never the text container's inset,
    /// whose origin the ink and the writing are placed from.
    var endRoom: CGFloat = 0
    /// Whether the chapter's last line is in view, when that changes (the card at its end).
    var onEnd: ((Bool) -> Void)? = nil
    var onSelect: (AppModel.Selection?) -> Void
    /// A click on a footnote letter or an original word.
    var onTarget: (ChapterLayout.Target) -> Void = { _ in }
    /// A click on a verse number (and whether Shift was down).
    var onVerse: (Int, Bool) -> Void = { _, _ in }
    /// A key the reader handles itself ("h", "undo").
    var onKey: (String) -> Void = { _ in }
    /// Copy (⌘C): the words with their reference, when the selection can be quoted (true).
    var onCopy: () -> Bool = { false }
    /// For the iPad's ⌘Z; the Mac's key monitor sends ⌘Z to `onKey` whenever the text has the keyboard.
    var undoesHighlights = false
    /// What selected words carry when dragged out (or copied from the Edit menu): their quote.
    var onDrag: (AppModel.Selection) -> CopiedText? = { _ in nil }
    /// Word studies to offer first when selected words are right-clicked (WordStudyModel.swift).
    var wordMenu: (AppModel.Selection) -> [WordMenuItem] = { _ in [] }
    /// Paged reading (a book's Paged view): a page at a time, each turn starting at the line the
    /// foot of the last one cut, so nothing is skipped or read twice.
    var paged = false
    /// Bumped to turn a page, `turnDirection` +1 on or -1 back.
    var turnToken = 0
    var turnDirection = 1
    /// The page showing and how many there are (paged only), after each turn or scroll.
    var onPage: ((Int, Int) -> Void)? = nil
    /// A turn past the last page (+1) or before the first (-1): the next or previous part.
    var onPageEnd: (Int) -> Void = { _ in }
    /// Ink on the words (ScriptureInkView.swift): the chapter's marks and the ink mode; nil for none
    /// (a book's text). What the ink layer asks for (a mark to keep, one to erase) goes to `onInk`.
    var ink: ChapterInk? = nil
    var onInk: (InkEvent) -> Void = { _ in }
    var onKeepInk: ((InkEvent) -> [InkStroke]?)?
    /// The longest a line may be, centred in a wider view (Reader options › Line length); nil for
    /// the view's width.
    var measure: CGFloat? = nil
    /// The selection's colour (the page's accent).
    var tint: PlatformColor? = nil
    /// A column at the text's right beside the verses (the glosses, MarginGlosses.swift); nil for none.
    var margin: ChapterMargin? = nil
    /// The bracket over the note being written into (NoteBracketLayer.swift); nil for none.
    var bracket: NoteBracket? = nil
    /// Writing on the page: the margin lane's sections and room under verses (PageWritingLayer.swift).
    var writing: PageWritingSpec? = nil
    /// A click on a NASB95 word: the card it opens beside the word (WordCard.swift), or the word at
    /// the top of the column beside the text; nil for none.
    var wordCard: ((ChapterLayout.WordSpot, WordCardControls) -> WordCardShow?)? = nil
    /// A reference's preview (PassageLinks.swift) on hover, nil for none (a click still goes there).
    var passagePreview: ((PassageLinks.Target, PassagePreviewControls) -> AnyView)? = nil
    /// ⌘- or ⇧-click on a reference: a new window there.
    var onPassageWindow: ((PassageRef) -> Void)? = nil
    /// A click on a reference shows its preview first instead of going there (a book alone in the
    /// reader: going there would leave it).
    var clickPreviews = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// A layout key's page (AppModel.layout: what the text is laid out for), before what it's made of.
    static func page(of key: String) -> Substring { key.split(separator: "|", maxSplits: 1).first ?? Substring(key) }

    /// The chapter's text view, whose selection goes out (dragged to another app, or Edit › Copy)
    /// as its words and their reference, as the iPad's does.
    final class QuotingTextView: NSTextView {
        /// The pointer over the text, nil when it leaves (a reference's preview, PassagePopover).
        var onPointer: ((NSPoint?) -> Void)?
        private var pointerArea: NSTrackingArea?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let pointerArea { removeTrackingArea(pointerArea) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            pointerArea = area
        }
        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            onPointer?(convert(event.locationInWindow, from: nil))
        }
        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            onPointer?(nil)
        }

        /// The selection's quote, or nil (or no `quote`) to send the words as they are. Optional,
        /// as the iPad's is, though `init(frame:)` here does set initial values (2026-10-12).
        var quote: ((NSRange) -> CopiedText?)?
        override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
            guard let copied = quote?(selectedRange()) else { return super.writeSelection(to: pboard, types: types) }
            return copied.write(to: pboard)
        }

        /// English order's rows under the words and a word's lit partners, under the text
        /// (ReverseInterlinear.swift): drawn here, so only what's on screen is drawn.
        override func draw(_ dirtyRect: NSRect) {
            InterlinearOverlay.draw(in: self, dirtyRect)
            super.draw(dirtyRect)
        }

        /// The longest line, centred (`measure`) with the margin's column beside it (`gutter`); the
        /// margins never less than 28 points.
        var measure: CGFloat? {
            didSet { if measure != oldValue { refit() } }
        }
        /// Room kept at the text's right for the glosses (ChapterMargin: `gutterGap` then the
        /// column), 0 for none.
        var gutter: CGFloat = 0 {
            didSet { if gutter != oldValue { refit() } }
        }
        /// The text's width changed in place (another line length, the glosses' room): the ink and
        /// the glosses go where their words went.
        private func refit() {
            // With the margins on the page may be wider than the tile (lane side-margins): the document
            // takes its width first, which fits the text again.
            (enclosingScrollView as? ChapterScrollView)?.fitDocument()
            fitMeasure(width: frame.width)
            placeMargin()
            inkLayer.relayout()
            marginLayer.relayoutSoon()
            writingLayer.relayoutSoon()
        }
        var gutterGap: CGFloat = 0
        /// The room kept at the text's left for the left writing margin, 0 for none (lane side-margins).
        var leftGutter: CGFloat = 0 {
            didSet { if leftGutter != oldValue { refit(); (enclosingScrollView as? ChapterScrollView)?.goHome() } }
        }
        /// Lock to the Text: the clip keeps the page at home sideways (ChapterScrollView.LockingClip).
        var lockedToText = false {
            didSet { if lockedToText != oldValue, lockedToText { (enclosingScrollView as? ChapterScrollView)?.goHome() } }
        }
        /// What the tile shows of the page: the clip's width.
        var shownWidth: CGFloat { enclosingScrollView?.contentSize.width ?? frame.width }
        /// The text's least margin each side for a shown width: centred with both margins where they fit.
        func side(shown width: CGFloat) -> CGFloat {
            max(28, measure.map { ((width - gutter - leftGutter - $0) / 2).rounded() } ?? 28)
        }
        /// The page's width for a shown width: a margin, the text at its measure and a margin, or the
        /// shown width where that fits (lane side-margins).
        func pageWidth(shown width: CGFloat) -> CGFloat {
            guard leftGutter > 0, let measure else { return width }
            return max(width, 2 * side(shown: width) + leftGutter + measure + gutter)
        }
        /// Where the page sits sideways with the text centred in the tile ("home").
        var homeX: CGFloat {
            guard leftGutter > 0, let measure else { return 0 }
            let shown = shownWidth
            let x = (side(shown: shown) + leftGutter + measure / 2 - shown / 2).rounded()
            return min(max(0, x), max(0, pageWidth(shown: shown) - shown))
        }
        // AppKit offsets native mouse selection when the two horizontal insets together
        // exceed the fixed text column's width. Keep the normal inset and position the
        // column with its origin, shared by drawing, selection, word cards and ink.
        private var columnX: CGFloat = 28
        override var textContainerOrigin: NSPoint {
            NSPoint(x: columnX, y: super.textContainerOrigin.y)
        }

        func fitMeasure(width: CGFloat) {
            let wideOn = leftGutter > 0 && measure != nil
            let side = wideOn ? side(shown: shownWidth) : max(28, measure.map { ((width - gutter - $0) / 2).rounded() } ?? 28)
            let inset = wideOn ? side + leftGutter : side
            if abs(columnX - inset) > 0.5 {
                columnX = inset
                invalidateTextContainerOrigin()
                needsDisplay = true
            }
            let wide = wideOn ? max(1, measure ?? 1) : max(1, width - gutter - side * 2)
            if let container = textContainer, abs(container.containerSize.width - wide) > 0.5 {
                container.containerSize = NSSize(width: wide, height: CGFloat.greatestFiniteMagnitude)
            }
        }

        /// Ink on the words (ScriptureInkView.swift): as big as the text, placed again when it reflows.
        lazy var inkLayer = ScriptureInkLayer()
        /// The glosses' column at the text's right (ChapterMargin), as tall as the text.
        lazy var marginLayer = MarginLayer()
        /// Writing on the page (PageWritingLayer.swift), over the text, the ink and the glosses.
        lazy var writingLayer = PageWritingLayer()
        override func setFrameSize(_ newSize: NSSize) {
            let reflowed = newSize != frame.size
            let widened = newSize.width != frame.width
            // Before the frame changes, so the text container takes the new margins with it.
            fitMeasure(width: newSize.width)
            super.setFrameSize(newSize)
            if inkLayer.superview == nil { addSubview(inkLayer) }
            inkLayer.frame = CGRect(origin: .zero, size: newSize)
            if reflowed { inkLayer.relayout() }
            placeMargin()
            if widened { marginLayer.relayoutSoon() }
            writingLayer.fit(in: self, size: newSize, reflowed: reflowed)
        }

        /// The margin's column: from the text's right edge and the gap, down the whole text.
        func placeMargin() {
            if marginLayer.superview == nil { addSubview(marginLayer) }
            let x = textContainerOrigin.x + (textContainer?.containerSize.width ?? 0) + gutterGap
            let placed = CGRect(x: x, y: 0, width: max(0, gutter - gutterGap), height: frame.height)
            if marginLayer.frame != placed { marginLayer.frame = placed }
        }
    }

    /// What NSTextView.scrollableTextView() makes, with the quoting text view in it (TextKit 1, so
    /// a click can be found on a letter or a word's block).
    final class ChapterScrollView: NSScrollView {
        /// The layout of the text shown, to hold the verse at the top when the width changes (a
        /// column closed or opened, the window resized, the lines wrapping again: W1-77).
        var shownLayout: ChapterLayout?

        override func setFrameSize(_ newSize: NSSize) {
            let view = documentView as? QuotingTextView
            let widened = newSize.width != frame.width && frame.width > 0
            let held = widened
                ? view.flatMap { v in shownLayout.flatMap { ChapterTextView.topHold(in: v, layout: $0) } } : nil
            super.setFrameSize(newSize)
            // TextKit's container has a manually reserved gloss gutter. After sizeToFit it no
            // longer resizes the document automatically, so keep it fitted to the clip on resize
            // (with the margins on, as wide as the page: lane side-margins).
            if let view {
                view.setFrameSize(NSSize(width: view.pageWidth(shown: contentSize.width), height: view.frame.height))
                if widened { goHome() }
                if let held, let shown = shownLayout {
                    // Once the resize is done, never inside it (see holdTop).
                    DispatchQueue.main.async { [weak view] in
                        if let view { ChapterTextView.putBack(held, in: view, layout: shown) }
                    }
                }
            }
        }

        /// The document as wide as the page (lane side-margins): a margin, the text and a margin, wider
        /// than the clip when it must be, so two fingers on the trackpad (or shift and the wheel, or the
        /// horizontal scroller) move it sideways.
        func fitDocument() {
            guard let view = documentView as? QuotingTextView else { return }
            let width = view.pageWidth(shown: contentSize.width)
            if abs(view.frame.width - width) > 0.5 {
                view.setFrameSize(NSSize(width: width, height: view.frame.height))
                goHome()
            }
        }

        /// The edge bars follow the page sideways (lane side-margins).
        override func reflectScrolledClipView(_ clip: NSClipView) {
            super.reflectScrolledClipView(clip)
            (documentView as? QuotingTextView)?.writingLayer.showEdgeBars()
        }

        /// The page was moved sideways by hand (two fingers on the trackpad, shift and the wheel, the
        /// scroller) since it last went home: until then it stays at home, whatever code scrolls it (a
        /// verse brought into view, a jump), so only he moves it to a margin.
        var sidewaysByHand = false
        /// A margin opened by a scroll by hand is counted once, where the scroll ends (lane trial-counters).
        var marginWatch: SideMarginWatch?
        override func scrollWheel(with event: NSEvent) {
            if event.scrollingDeltaX != 0, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { sidewaysByHand = true }
            super.scrollWheel(with: event)
        }
        /// The horizontal scroller marks a move by hand too.
        final class HandScroller: NSScroller {
            /// Said, or AppKit takes a scroller subclass for one that can't be drawn over the page and
            /// gives the whole scroll view the old bars, always drawn, on a Mac set to show them only
            /// while scrolling: a bar across every Bible and book page (lane scroll-bars, 2026-12-05).
            override class var isCompatibleWithOverlayScrollers: Bool { true }
            override func mouseDown(with event: NSEvent) {
                (superview as? ChapterScrollView)?.sidewaysByHand = true
                super.mouseDown(with: event)
            }
        }

        /// Room under the last line for the card at the chapter's end: the scroll view's inset, never the
        /// text view's (its origin places the ink and the writing). AppKit insets the scroll bars by it
        /// too, which left the sideways bar across the page, that far above the tile's bottom edge, and
        /// the other one ending short: they are put back at the tile's edges (lane scroll-bars).
        func setEndRoom(_ room: CGFloat) {
            guard contentInsets.bottom != room || scrollerInsets.bottom != -room else { return }
            automaticallyAdjustsContentInsets = false
            var insets = contentInsets
            insets.bottom = room
            contentInsets = insets
            scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: -room, right: 0)
        }

        /// Back to the text centred in the tile, where the page is now vertically.
        func goHome() {
            sidewaysByHand = false
            guard let view = documentView as? QuotingTextView else { return }
            let clip = contentView
            let x = view.homeX
            guard abs(clip.bounds.origin.x - x) > 0.5 else { return }
            clip.scroll(to: NSPoint(x: x, y: clip.bounds.origin.y))
            reflectScrolledClipView(clip)
        }

        /// The clip that keeps the page at home sideways while Lock to the Text is on, whatever moves it
        /// (the trackpad, its momentum, the scroller, a jump).
        final class LockingClip: NSClipView {
            override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
                var rect = super.constrainBoundsRect(proposedBounds)
                if let view = documentView as? QuotingTextView, view.leftGutter > 0,
                   view.lockedToText || (superview as? ChapterScrollView)?.sidewaysByHand != true {
                    rect.origin.x = view.homeX
                }
                return rect
            }
        }
    }

    static func scrollable() -> (NSScrollView, QuotingTextView) {
        let scroll = ChapterScrollView()
        scroll.contentView = ChapterScrollView.LockingClip()
        scroll.hasVerticalScroller = true
        // Shown only where the page is wider than the tile (the margins on, a narrow tile).
        scroll.horizontalScroller = ChapterScrollView.HandScroller()
        scroll.hasHorizontalScroller = true
        scroll.marginWatch = SideMarginWatch(scroll) { [weak scroll] in (scroll?.documentView as? QuotingTextView)?.homeX ?? 0 }
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let size = scroll.contentSize
        let view = QuotingTextView(frame: NSRect(origin: .zero, size: size))
        _ = view.layoutManager
        view.minSize = NSSize(width: 0, height: size.height)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.containerSize = NSSize(width: size.width, height: CGFloat.greatestFiniteMagnitude)
        // Its width follows the view's in QuotingTextView.fitMeasure, less the glosses' margin.
        view.textContainer?.widthTracksTextView = false
        scroll.documentView = view
        return (scroll, view)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let (scroll, view) = Self.scrollable()
        // Lines laid out, counted in debug builds (ReaderWork).
        view.layoutManager?.delegate = ReaderLineCounter.standing
        view.isEditable = false
        view.isSelectable = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = false
        scroll.drawsBackground = false
        view.textContainerInset = NSSize(width: 28, height: 18)
        view.textContainer?.lineFragmentPadding = PageRoom.lineFragmentPadding
        view.delegate = context.coordinator
        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.clicked(_:)))
        click.delaysPrimaryMouseButtonEvents = false
        click.delegate = context.coordinator
        view.addGestureRecognizer(click)
        context.coordinator.textView = view
        view.onPointer = { [weak coordinator = context.coordinator, weak view] point in
            guard let coordinator, let view else { return }
            coordinator.pointer(at: point, in: view)
        }
        context.coordinator.watchKeys()
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scrolled(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { update(scroll, coordinator: context.coordinator) }

    /// What updateNSView does, callable again when it waited for a stroke to lift.
    func update(_ scroll: NSScrollView, coordinator: Coordinator) {
        let view = scroll.documentView as! NSTextView
        // A stroke under way: everything placed from the layout waits until it's kept, and the
        // coordinator keeps the parent the text still shows (as on iOS).
        if coordinator.shownKey != key, let quoting = view as? QuotingTextView, quoting.inkLayer.strokeUnderWay {
            ReaderWork.count("updatesWaitingForAStroke")
            coordinator.waiting = self
            quoting.inkLayer.whenIdle = { [weak scroll, weak coordinator] in
                guard let scroll, let coordinator, let next = coordinator.waiting else { return }
                next.update(scroll, coordinator: coordinator)
            }
            return
        }
        coordinator.waiting = nil
        // The layout of the text the view shows now, for the verse at the top (W1-77).
        let shownLayout = coordinator.parent?.layout
        coordinator.parent = self
        let layout = layout, onDrag = onDrag
        (view as? QuotingTextView)?.quote = { range in layout.selection(for: range).flatMap(onDrag) }
        if coordinator.shownKey != key {
            let keepSelection = ChapterLayout.sameChapter(coordinator.shownKey, key)
            if let shown = coordinator.shownText, let was = coordinator.shownKey, Self.page(of: was) == Self.page(of: key),
               let storage = view.textStorage {
                // The same page with other marks, pens or room (lane N1): only the stretch that changed
                // goes into the text, so TextKit lays out again only what it reaches.
                let selected = view.selectedRange()
                let held = paged ? nil : shownLayout.flatMap { Self.topHold(in: view, layout: $0) }
                if let change = ReaderWork.time("textSplices", { ChapterSplice.apply(layout.text, shown: shown, to: storage) }) {
                    coordinator.closeCard()
                    if coordinator.deselected == deselectToken, let kept = reveal ?? ChapterSplice.moved(selected, by: change),
                       NSMaxRange(kept) <= layout.text.length, kept != view.selectedRange() {
                        view.setSelectedRange(kept)
                    }
                    // The verse at the top stays there, whatever grew above it (W1-77), not the clip's origin.
                    if let held { Self.holdTop(held, in: view, layout: layout, key: key, coordinator: coordinator) }
                    coordinator.measureSoon()
                    if let quoting = view as? QuotingTextView {
                        DispatchQueue.main.async {
                            quoting.inkLayer.relayout()
                            quoting.marginLayer.relayout()
                            quoting.writingLayer.relayout()
                        }
                    }
                }
            } else {
                // The same words stay selected, found afresh in the new text (`reveal`): a note's mark
                // added at a verse moves the words after it, and the old range then held others.
                let selected = reveal ?? view.selectedRange()
                // The same chapter laid out again (Under each verse, an interlinear, the text size):
                // the verse at the top stays there (W1-77).
                let held = keepSelection && !paged ? shownLayout.flatMap { Self.topHold(in: view, layout: $0) } : nil
                coordinator.closeCard()
                ReaderWork.time("textSets") { view.textStorage?.setAttributedString(layout.text) }
                if keepSelection {
                    // The same chapter: never back to its top (it's held below).
                    if coordinator.deselected == deselectToken, NSMaxRange(selected) <= layout.text.length { view.setSelectedRange(selected) }
                } else {
                    (scroll as? ChapterScrollView)?.sidewaysByHand = false
                    view.scroll(NSPoint(x: (view as? QuotingTextView)?.homeX ?? 0, y: 0))
                }
                if let held { Self.holdTop(held, in: view, layout: layout, key: key, coordinator: coordinator) }
                coordinator.measureSoon()
                #if DEBUG
                coordinator.debugWordCard(in: view)
                #endif
                if let quoting = view as? QuotingTextView {
                    DispatchQueue.main.async {
                        quoting.inkLayer.relayout()
                        quoting.marginLayer.relayout()
                        quoting.writingLayer.relayout()
                    }
                }
            }
            coordinator.shownKey = key
            coordinator.shownText = layout.text
            CitedRotor.attach(to: view, layout: layout)
            (scroll as? ChapterScrollView)?.shownLayout = layout
        }
        if let quoting = view as? QuotingTextView {
            quoting.measure = measure
            // The glosses' room at the text's right (the gap first, so the column is placed after it).
            quoting.gutterGap = margin?.gap ?? 0
            quoting.gutter = margin?.width ?? 0
            // The left writing margin's room and Lock to the Text (lane side-margins).
            quoting.leftGutter = margin?.leftWidth ?? 0
            quoting.lockedToText = margin?.lockedToText ?? false
            if let tint, (view.selectedTextAttributes[.backgroundColor] as? NSColor) != tint.withAlphaComponent(0.22) {
                view.selectedTextAttributes = [.backgroundColor: tint.withAlphaComponent(0.22)]
            }
            // Ink on the words, and the glosses beside them: placed from this layout; in ink mode
            // the ink layer takes the mouse.
            let geometry: () -> InkGeometry? = { [weak view] in
                guard let view, let manager = view.layoutManager, let container = view.textContainer else { return nil }
                return InkGeometry(layout: layout, manager: manager, container: container, origin: view.textContainerOrigin)
            }
            quoting.inkLayer.geometry = geometry
            quoting.marginLayer.geometry = geometry
            quoting.marginLayer.update(margin)
            quoting.inkLayer.onEvent = onInk
            quoting.inkLayer.onKeep = onKeepInk
            // With the Pen on the margin's glosses let the click through to the ink layer, which writes
            // in the margin (lane Write on the Bible).
            quoting.marginLayer.passesClicks = { [weak quoting] in quoting?.inkLayer.ink.active == true }
            let wasActive = quoting.inkLayer.ink.active
            quoting.inkLayer.update(ink ?? ChapterInk())
            // The pointer: the Pen's crosshair over the words and the margin, or the text's and the
            // margin's own again (the window's rects made again, the Pen being turned on or off).
            if wasActive != quoting.inkLayer.ink.active { view.window?.resetCursorRects() }
            NoteBracketLayer.show(bracket, layout: layout, key: key, in: quoting)
            quoting.writingLayer.geometry = geometry
            quoting.writingLayer.update(writing)
            quoting.inkLayer.writing = quoting.writingLayer
            InterlinearOverlay.show(layout, key: key, in: quoting)  // English order and lit partners
        }
        if onVisible != nil, !coordinator.following { coordinator.measureSoon() }
        coordinator.following = onVisible != nil
        if coordinator.deselected != deselectToken {
            coordinator.deselected = deselectToken
            DispatchQueue.main.async { view.setSelectedRange(NSRange(location: view.selectedRange().location, length: 0)) }
        }
        if coordinator.revealed != revealToken {
            coordinator.revealed = revealToken
            if let reveal, NSMaxRange(reveal) <= layout.text.length {
                DispatchQueue.main.async {
                    view.setSelectedRange(reveal)
                    Self.bringNearTop(reveal, in: view)
                }
            }
        }
        if coordinator.scrolledTo != scrollToken {
            coordinator.scrolledTo = scrollToken
            if let scrollTo, NSMaxRange(scrollTo) <= layout.text.length {
                DispatchQueue.main.async { Self.bringNearTop(scrollTo, in: view) }
            }
        }
        // After the selection above is shown, so the line that was at the top wins (Back).
        if coordinator.spotted != spotToken {
            coordinator.spotted = spotToken
            if let spot, let index = layout.index(of: spot) {
                DispatchQueue.main.async { Self.putAtTop(index, fraction: spot.lineFraction, in: view) }
            }
        }
        scroll.hasVerticalScroller = !paged
        // Room under the last line for the card at the chapter's end (scrolling only), with the
        // scroll bars kept at the tile's edges.
        (scroll as? ChapterScrollView)?.setEndRoom(paged ? 0 : endRoom)
        coordinator.reportEndSoon()
        if coordinator.turned != turnToken {
            coordinator.turned = turnToken
            let direction = turnDirection
            DispatchQueue.main.async { coordinator.turn(direction) }
        }
        if paged { coordinator.reportPageSoon() }
    }

    /// Words gone to come in near the top of the view (a fifth of the way down), where reading
    /// goes on from them, rather than at the bottom edge where scrollRangeToVisible leaves them;
    /// words already in view in its upper part stay where they are (`settled`).
    static func bringNearTop(_ range: NSRange, in view: NSTextView) {
        guard let layout = view.layoutManager, let container = view.textContainer, let clip = view.enclosingScrollView?.contentView else {
            view.scrollRangeToVisible(range)
            return
        }
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        rect.origin.y += view.textContainerOrigin.y
        let visible = clip.documentVisibleRect
        if Self.settled(rect, in: visible) { return }
        let top = max(0, min(rect.minY - visible.height / 5, view.frame.height - visible.height))
        clip.scroll(to: NSPoint(x: visible.minX, y: top))
        view.enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// The verse at the top of the view as the text it shows now lays it out (W1-77).
    static func topHold(in view: NSTextView, layout: ChapterLayout) -> ChapterLayout.TopHold? {
        guard let manager = view.layoutManager, let container = view.textContainer, let clip = view.enclosingScrollView?.contentView,
              view.textStorage?.length == layout.text.length else { return nil }
        return layout.topHold(top: clip.documentVisibleRect.minY - view.textContainerOrigin.y, manager: manager, container: container)
    }

    /// Puts a held verse back at the top once the update is done (unless another chapter or page is
    /// showing by then; a verse asked for is queued after this and wins). Never inside the update or a
    /// resize: laying the whole text out there would nest TextKit's layout in the ink layer's, which
    /// already overflows the stack on a seeded page's debug render, with or without this (2026-10-22).
    static func holdTop(_ hold: ChapterLayout.TopHold, in view: NSTextView, layout: ChapterLayout, key: String, coordinator: Coordinator) {
        DispatchQueue.main.async { [weak view, weak coordinator] in
            guard let view, coordinator?.shownKey == key else { return }
            putBack(hold, in: view, layout: layout)
        }
    }

    static func putBack(_ hold: ChapterLayout.TopHold, in view: NSTextView, layout: ChapterLayout) {
        guard let manager = view.layoutManager, let container = view.textContainer, let clip = view.enclosingScrollView?.contentView,
              view.textStorage?.length == layout.text.length,
              let top = layout.top(for: hold, manager: manager, container: container) else { return }
        manager.ensureLayout(for: container)
        let visible = clip.documentVisibleRect
        let y = max(0, min(top + view.textContainerOrigin.y, view.frame.height - visible.height))
        guard abs(visible.minY - y) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: visible.minX, y: y))
        view.enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// The line holding this character at the very top of the view, that much of it above the edge
    /// (Back's reading spot).
    static func putAtTop(_ index: Int, fraction: Double = 0, in view: NSTextView) {
        guard let manager = view.layoutManager, let container = view.textContainer, let clip = view.enclosingScrollView?.contentView else { return }
        manager.ensureLayout(for: container)
        let glyph = manager.glyphIndexForCharacter(at: index)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let visible = clip.documentVisibleRect
        let top = max(0, min(line.minY + line.height * fraction + view.textContainerOrigin.y, view.frame.height - visible.height))
        clip.scroll(to: NSPoint(x: visible.minX, y: top))
        view.enclosingScrollView?.reflectScrolledClipView(clip)
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSPopoverDelegate, NSGestureRecognizerDelegate {
        var parent: ChapterTextView?
        /// The update waiting for a stroke to lift (`update`).
        var waiting: ChapterTextView?
        var shownKey: String?
        /// The text the view was last given (ChapterSplice works out what changed from it).
        var shownText: NSAttributedString?
        var revealed = 0
        var deselected = 0
        var scrolledTo = 0
        var spotted = 0
        var turned = 0
        weak var textView: NSTextView?

        /// A page on (+1) or back (-1), to whole lines: on, the line cut at the foot (or the first
        /// below it) goes to the top; back, the page ends where this one began.
        func turn(_ direction: Int) {
            guard let view = textView, let clip = view.enclosingScrollView?.contentView, let manager = view.layoutManager,
                  let container = view.textContainer, let parent else { return }
            manager.ensureLayout(for: container)
            let visible = clip.documentVisibleRect, origin = view.textContainerOrigin, height = view.frame.height
            func line(at y: CGFloat) -> NSRect {
                let glyph = manager.glyphIndex(for: NSPoint(x: 0, y: max(0, y - origin.y)), in: container)
                return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).offsetBy(dx: 0, dy: origin.y)
            }
            var top: CGFloat
            if direction > 0 {
                guard visible.maxY < height - 2 else { parent.onPageEnd(1); return }
                let cut = line(at: visible.maxY - 1)
                top = cut.maxY > visible.maxY + 0.5 ? cut.minY : cut.maxY
                if top <= visible.minY + 1 { top = visible.maxY }  // a line taller than the page
            } else {
                guard visible.minY > 1 else { parent.onPageEnd(-1); return }
                let target = visible.minY - visible.height
                if target <= 1 {
                    top = 0
                } else {
                    let first = line(at: target + 1)
                    top = first.minY >= target - 0.5 ? first.minY : first.maxY
                }
            }
            top = max(0, min(top, height - visible.height))
            clip.scroll(to: NSPoint(x: visible.minX, y: top))
            view.enclosingScrollView?.reflectScrolledClipView(clip)
            reportPageSoon()
        }

        private var pageWork: DispatchWorkItem?

        func reportPageSoon() {
            guard parent?.onPage != nil else { return }
            pageWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.reportPage() }
            pageWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        }

        /// The page showing, of how many, by how far down the text the view is.
        private func reportPage() {
            guard let view = textView, let clip = view.enclosingScrollView?.contentView, let onPage = parent?.onPage else { return }
            let visible = clip.documentVisibleRect
            let h = max(1, visible.height), total = max(1, Int(ceil((view.frame.height - 2) / h)))
            let page = visible.maxY >= view.frame.height - 2 ? total : min(total, Int((visible.minY + h * 0.4) / h) + 1)
            onPage(page, total)
        }
        var following = false
        private var pending: DispatchWorkItem?

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, let parent else { return }
            let range = view.selectedRange()
            // A click that only clears a selection opens no card; selecting words closes it.
            if range.length > 0 {
                pendingCard?.cancel()
                closeCard()
            } else if let old = (notification.userInfo?["NSOldSelectedCharacterRange"] as? NSValue)?.rangeValue, old.length > 0 {
                pendingCard?.cancel()
                selectionCleared = Date()
            }
            parent.onSelect(parent.layout.selection(for: range))
        }

        // MARK: The word card (WordCard.swift)

        private var pendingCard: DispatchWorkItem?
        private var clickBeganWithSelection = false
        private var selectionCleared = Date.distantPast
        private var card: NSPopover?
        private var cardSpot: ChapterLayout.WordSpot?
        private var glowing: NSRange?

        /// A plain click on a word: its card, a moment later, unless it was the first of a
        /// double-click (which selects the word) or only cleared a selection.
        func clickedWord(at point: NSPoint, in view: NSTextView) {
            guard let parent, parent.wordCard != nil, !clickBeganWithSelection,
                  view.selectedRange().length == 0, Date().timeIntervalSince(selectionCleared) > 0.6,
                  let manager = view.layoutManager, let container = view.textContainer else { return }
            let origin = view.textContainerOrigin
            let spot = parent.layout.word(near: point) { p in
                let inContainer = NSPoint(x: p.x - origin.x, y: p.y - origin.y)
                let glyph = manager.glyphIndex(for: inContainer, in: container)
                guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                    .insetBy(dx: -1, dy: -2).contains(inContainer) else { return nil }
                return manager.characterIndexForGlyph(at: glyph)
            }
            guard let spot else { return }
            pendingCard?.cancel()
            let work = DispatchWorkItem { [weak self, weak view] in
                guard let self, let view, view.selectedRange().length == 0 else { return }
                self.showCard(spot, in: view)
            }
            pendingCard = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }

        private func rect(of spot: ChapterLayout.WordSpot, in view: NSTextView) -> NSRect? {
            guard let manager = view.layoutManager, let container = view.textContainer else { return nil }
            let glyphs = manager.glyphRange(forCharacterRange: spot.range, actualCharacterRange: nil)
            return manager.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
        }

        func showCard(_ spot: ChapterLayout.WordSpot, in view: NSTextView) {
            guard let parent, let make = parent.wordCard else { return }
            let go: (ChapterLayout.WordSpot?) -> Void = { [weak self, weak view] next in
                guard let self, let view, let next else { return }
                view.scrollRangeToVisible(next.range)
                self.showCard(next, in: view)
            }
            // Each card's (or column's) controls keep their own word, found afresh by its verse and
            // place as the text is laid out now: laying the text out again (a mark added, the column
            // opening from Show beside the text) closes the card and drops `cardSpot`.
            let here: () -> ChapterLayout.WordSpot? = { [weak self] in self?.parent?.layout.word(verse: spot.verse, number: spot.word) }
            let controls = WordCardControls(move: { [weak self] step in
                guard let self, let from = here() else { return }
                go(self.parent?.layout.word(from: from, step: step))
            }, close: { [weak self] in self?.closeCard() },
            jump: { [weak self] verse, word in go(self?.parent?.layout.word(verse: verse, number: word)) },
            again: { go(here()) })
            guard let shown = make(spot, controls), let rect = rect(of: spot, in: view) else { return }
            glow(spot.range, in: view)
            InterlinearOverlay.card(spot.range, in: view)  // its partners lit
            cardSpot = spot
            guard case .card(let content) = shown else {
                // At the top of the column beside the text (decision 108): no card over the text.
                let old = card
                card = nil
                old?.performClose(nil)
                return
            }
            if let card, card.isShown, let host = card.contentViewController as? NSHostingController<AnyView> {
                host.rootView = content
                card.positioningRect = rect
                return
            }
            let host = NSHostingController(rootView: content)
            host.sizingOptions = .preferredContentSize
            let popover = NSPopover()
            popover.behavior = .transient
            popover.contentViewController = host
            popover.delegate = self
            card = popover
            popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
        }

        #if DEBUG
        private var debuggedCard = false
        /// `WOL_WORD_CARD=1:lovingkindness`: the card for that word of that verse, opened a moment
        /// after the chapter shows, and with `WOL_SNAPSHOT=<dir>` drawn into word-card.png (and
        /// word-card-dark.png): the Mac's card checked with nobody at the Mac.
        func debugWordCard(in view: NSTextView) {
            guard !debuggedCard, let wanted = ProcessInfo.processInfo.environment["WOL_WORD_CARD"] else { return }
            let parts = wanted.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let verse = Int(parts[0]) else { return }
            debuggedCard = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak view] in
                guard let self, let view, let layout = self.parent?.layout, let range = layout.verseRanges[verse] else { return }
                let at = (layout.text.string as NSString).range(of: String(parts[1]), options: [], range: range)
                guard at.location != NSNotFound, let spot = layout.word(at: at.location) else { return }
                self.showCard(spot, in: view)
                // An off-screen window's popover may close at once; its content is drawn either way.
                let host = self.card?.contentViewController
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak view] in
                    guard let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"], let content = host?.view else { return }
                    if content.bounds.isEmpty { content.setFrameSize(content.fittingSize) }
                    content.layoutSubtreeIfNeeded()
                    guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
                    content.cacheDisplay(in: content.bounds, to: bitmap)
                    let dark = view?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    try? bitmap.representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: dir).appending(path: dark ? "word-card-dark.png" : "word-card.png"))
                }
            }
        }
        #endif

        func closeCard() {
            pendingCard?.cancel()
            if let card, card.isShown { card.performClose(nil) }
            if cardSpot != nil, let textView { InterlinearOverlay.card(nil, in: textView) }
            card = nil
            cardSpot = nil
            glow(nil, in: textView)
        }

        func popoverDidClose(_ notification: Notification) {
            if (notification.object as? NSPopover) === card {
                if let textView { InterlinearOverlay.card(nil, in: textView) }
                card = nil
                cardSpot = nil
                glow(nil, in: textView)
            }
        }

        /// The word the card is about, lit (a temporary attribute: the text isn't changed).
        private func glow(_ range: NSRange?, in view: NSTextView?) {
            guard let manager = view?.layoutManager else { return }
            if let old = glowing, NSMaxRange(old) <= (view?.textStorage?.length ?? 0) {
                manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: old)
            }
            glowing = range
            if let range { manager.addTemporaryAttribute(.backgroundColor, value: Theme.platformAccent.withAlphaComponent(0.25), forCharacterRange: range) }
        }

        /// A right-click on selected words: their word study first, then the usual items.
        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            // An interlinear word (an image chip): its word study, not the image's items (W1-78).
            if let parent, let target = parent.layout.target(at: charIndex), case .word = target,
               parent.layout.text.attribute(.attachment, at: charIndex, effectiveRange: nil) != nil {
                let words = NSMenu(title: "Word")
                words.addItem(ActionMenuItem(WordMenuItem(title: "Word study") { [weak self] in self?.parent?.onTarget(target) }))
                return words
            }
            let range = view.selectedRange()
            guard let parent, range.length > 0, let selection = parent.layout.selection(for: range) else { return menu }
            let items = parent.wordMenu(selection)
            guard !items.isEmpty else { return menu }
            for (i, item) in items.enumerated() { menu.insertItem(ActionMenuItem(item), at: i) }
            menu.insertItem(.separator(), at: items.count)
            return menu
        }

        @objc func scrolled(_ notification: Notification) {
            measureSoon()
            reportEndSoon()
            if parent?.paged == true { reportPageSoon() }
            if passages.shown != nil { passages.close() }
        }

        // MARK: References' previews (PassageLinks.swift)

        lazy var passages = PassagePopover()

        /// The reference link (a `.passage` target) at a point in the text view, with its words'
        /// rect on that line.
        func passageLink(at point: NSPoint, in view: NSTextView) -> PassagePopover.Link? {
            guard let parent, let manager = view.layoutManager, let container = view.textContainer else { return nil }
            let origin = view.textContainerOrigin
            let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
            let glyph = manager.glyphIndex(for: inContainer, in: container)
            guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -1, dy: -1).contains(inContainer) else { return nil }
            let index = manager.characterIndexForGlyph(at: glyph)
            guard index < parent.layout.text.length else { return nil }
            var range = NSRange()
            guard let id = (parent.layout.text.attribute(ChapterLayout.targetKey, at: index, effectiveRange: &range) as? ChapterLayout.TargetRef)?.id,
                  case .passage(let ref)? = parent.layout.target(at: index) else { return nil }
            var line = NSRange()
            manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
            let glyphs = NSIntersectionRange(manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), line)
            let rect = manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
            return PassagePopover.Link(id: id, target: PassageLinks.Target(passage: ref, version: nil), rect: rect)
        }

        /// Whether a reference here previews (a parent gave a preview) and the popover is set up for it.
        func previews(in view: NSTextView) -> Bool {
            guard let parent, let preview = parent.passagePreview, parent.ink?.active != true else { return false }
            passages.view = view
            passages.content = preview
            passages.go = { [weak self] target in self?.parent?.onTarget(.passage(target.passage)) }
            passages.newWindow = parent.onPassageWindow.map { open in { open($0.passage) } }
            return true
        }

        /// The pointer over the text: a reference's preview after a moment (PassagePopover).
        func pointer(at point: NSPoint?, in view: NSTextView) {
            guard previews(in: view) else { return }
            passages.pointer(over: point.flatMap { passageLink(at: $0, in: view) })
        }

        /// A moment after scrolling stops (it settles while you scroll).
        func measureSoon() {
            guard parent?.onVisible != nil || parent?.onSpot != nil else { return }
            pending?.cancel()
            // Measured in the chapter it was asked in: another shown meanwhile (a key, the card)
            // would read its text at the old offset and name a verse it never showed (W1-09). The
            // parent's key, not the shown one: asked from the update that shows a new chapter, it's
            // the new chapter's, which `shownKey` becomes by the time this runs.
            let key = parent?.key
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.shownKey == key else { return }
                self.measure()
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
        }

        private func measure() {
            guard let view = textView, let parent, let manager = view.layoutManager, let container = view.textContainer else { return }
            let rect = view.visibleRect, origin = view.textContainerOrigin
            func index(_ y: CGFloat) -> Int {
                manager.characterIndexForGlyph(at: manager.glyphIndex(for: NSPoint(x: rect.minX + 40 - origin.x, y: y - origin.y), in: container))
            }
            if let onSpot = parent.onSpot {
                // The line cut by the top edge and how much of it is above (none at the chapter's top).
                if rect.minY <= 1 {
                    onSpot(nil)
                } else {
                    let at = index(rect.minY + 1)
                    var spot = parent.layout.spot(at: at)
                    let line = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: at), effectiveRange: nil)
                    if line.height > 0 { spot?.lineFraction = min(max((rect.minY - line.minY - origin.y) / line.height, 0), 1) }
                    onSpot(spot)
                }
            }
            guard let onVisible = parent.onVisible else { return }
            func verse(_ y: CGFloat) -> Int? { parent.layout.verse(at: index(y)) }
            // The first verse with its words more than a line below the top.
            guard let first = verse(rect.minY + 28) else { return }
            onVisible(first, max(first, verse(rect.maxY - 12) ?? first))
        }

        // Clearing a selection can finish before or after the click action, especially when
        // AppKit waits to see whether the selected words are being dragged.
        func gestureRecognizer(_ gesture: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
            if event.type == .leftMouseDown {
                clickBeganWithSelection = (textView?.selectedRange().length ?? 0) > 0
            }
            return true
        }

        // NSTextView starts a press immediately to track selection. Without sharing that press
        // the Bible's click never fires. Selection still cancels the delayed word card.
        func gestureRecognizer(_ gesture: NSGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: NSGestureRecognizer) -> Bool {
            guard parent?.wordCard != nil, other.view === textView,
                  let press = other as? NSPressGestureRecognizer else { return false }
            return press.minimumPressDuration == 0
        }

        @objc func clicked(_ recognizer: NSClickGestureRecognizer) {
            guard let view = recognizer.view as? NSTextView, let parent, parent.ink?.active != true, let manager = view.layoutManager,
                  let container = view.textContainer else { return }
            let point = recognizer.location(in: view)
            // A column under the English (English order): its word's study.
            if let column = InterlinearOverlay.target(at: point, in: view) { return parent.onTarget(column) }
            let inContainer = NSPoint(x: point.x - view.textContainerOrigin.x, y: point.y - view.textContainerOrigin.y)
            let glyph = manager.glyphIndex(for: inContainer, in: container)
            guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(inContainer),
                  let target = parent.layout.target(at: manager.characterIndexForGlyph(at: glyph)) else {
                // Not a verse number, letter or original word: a NASB95 word opens its card.
                if NSEvent.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty { clickedWord(at: point, in: view) }
                return
            }
            if case .verse(let n) = target {
                parent.onVerse(n, NSEvent.modifierFlags.contains(.shift))
            } else if case .passage(let ref) = target {
                // A reference: there in this window (Back returns), ⌘- or ⇧-click a new window; a book
                // alone in the reader previews it first (going there would leave the book).
                if !NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty, let open = parent.onPassageWindow {
                    passages.close()
                    open(ref)
                } else if parent.clickPreviews, previews(in: view), let link = passageLink(at: point, in: view) {
                    passages.show(link)
                } else {
                    passages.close()
                    parent.onTarget(target)
                }
            } else {
                parent.onTarget(target)
            }
        }

        private static func isEditableOrOtherTextResponder(_ responder: NSResponder?, own view: NSTextView) -> Bool {
            if let text = responder as? NSText {
                if text === view { return false }
                // Yield to any editable text view or any other focused NSTextView (e.g., another reader/pane).
                return text.isEditable || text is NSTextView
            }
            if responder is NSTextField || responder is NSSearchField { return true }
            return false
        }

        static func isVisibleInWindow(_ view: NSTextView) -> Bool {
            guard view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return false }
            let rect = view.visibleRect
            guard rect.width > 0 && rect.height > 0 else { return false }
            var cursor: NSView? = view
            while let current = cursor {
                if current.alphaValue <= 0.01 { return false }
                if let layer = current.layer, layer.opacity <= 0.01 { return false }
                cursor = current.superview
            }
            return true
        }

        static func shouldHandleKeys(window: NSWindow?, eventWindow: NSWindow?, isFront: Bool, view: NSTextView) -> Bool {
            guard isFront, eventWindow === window, window?.isKeyWindow == true else { return false }
            return isVisibleInWindow(view)
        }

        /// H (the last style again), Command-Z (undo a highlight change) and Command-C (the words
        /// with their reference), while the reader has the keyboard, as the web app's shortcuts work
        /// outside text fields.
        var keys: Any?
        func watchKeys() {
            guard keys == nil else { return }
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let view = self.textView, let parent = self.parent else { return event }
                // Hidden, opacity-retained, or non-front tab readers must never consume shortcuts.
                guard Self.shouldHandleKeys(window: view.window, eventWindow: event.window, isFront: parent.isFront, view: view) else { return event }
                // ← → turn chapters and Space pages in the scrolling reader (decision 4a): this
                // window's keys only, with no editable text field or other text view holding the keyboard.
                if let action = self.readerKey(event, in: view) {
                    switch action {
                    case .chapter(let offset): parent.turnChapter?(offset)
                    case .page(let direction): self.page(direction, in: view)
                    }
                    return nil
                }
                let responder = view.window?.firstResponder
                let blocked = Self.isEditableOrOtherTextResponder(responder, own: view)
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let key = event.charactersIgnoringModifiers?.lowercased()
                if flags.isEmpty, key == "h", !blocked, !parent.keysRest,
                   responder === view || view.selectedRange().length > 0 {
                    parent.onKey("h")
                    return nil
                }
                // Paged: the arrows, space and the page keys turn pages.
                if parent.paged, !blocked, !parent.keysRest, flags.subtracting([.numericPad, .function]).isEmpty || flags == .shift {
                    switch event.keyCode {
                    case 124, 121: self.turn(1); return nil       // → and page down
                    case 123, 116: self.turn(-1); return nil      // ← and page up
                    case 49: self.turn(flags == .shift ? -1 : 1); return nil  // space, shift-space
                    default: break
                    }
                }
                if flags == .command, key == "z", !blocked, !parent.keysRest,
                   responder === view || parent.undoesHighlights {
                    parent.onKey("undo")
                    return nil
                }
                if responder === view, flags == .command, key == "c", parent.onCopy() { return nil }
                return event
            }
        }

        /// What a plain ←, → or Space means here (ReaderNavigation.keyAction), if anything.
        private func readerKey(_ event: NSEvent, in view: NSTextView) -> ReaderNavigation.KeyAction? {
            guard let parent, parent.turnChapter != nil, !parent.keysRest else { return nil }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
            let key: ReaderNavigation.Key
            switch (event.keyCode, flags) {
            case (123, []): key = .left
            case (124, []): key = .right
            case (49, []): key = .space
            case (49, .shift): key = .shiftSpace
            default: return nil
            }
            // Only yield to an editable text input (note editor, search field, Find bar) or another focused text view.
            let typing = Self.isEditableOrOtherTextResponder(view.window?.firstResponder, own: view)
            return ReaderNavigation.keyAction(key, paged: parent.paged, typing: typing, cardOpen: card != nil, turnsChapters: true)
        }

        /// A screen down (1) or up (-1), less a line so the eye keeps its place.
        private func page(_ direction: Int, in view: NSTextView) {
            guard let scroll = view.enclosingScrollView else { return }
            let clip = scroll.contentView
            let step = max(40, clip.bounds.height - 48) * CGFloat(direction)
            let lowest = max(0, view.frame.height + scroll.contentInsets.bottom - clip.bounds.height)
            var origin = clip.bounds.origin
            origin.y = min(max(-scroll.contentInsets.top, origin.y + step), lowest)
            clip.scroll(to: origin)
            scroll.reflectScrolledClipView(clip)
        }

        /// The card at the chapter's end: whether its last line is in view, told when that changes.
        private var atEnd: Bool?
        func reportEndSoon() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let view = self.textView, let onEnd = self.parent?.onEnd else { return }
                let rect = view.visibleRect
                let end = rect.maxY >= view.frame.height - view.textContainerInset.height - 4
                if end != self.atEnd {
                    self.atEnd = end
                    onEnd(end)
                }
            }
        }

        deinit { if let keys { NSEvent.removeMonitor(keys) } }
    }
}
#else
extension UIResponder {
    private nonisolated(unsafe) static weak var found: UIResponder?

    /// What has the keyboard now, if anything.
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.reportCurrent), to: nil, from: nil, for: nil)
        return found
    }

    @objc private func reportCurrent() { UIResponder.found = self }
}

struct ChapterTextView: UIViewRepresentable {
    let layout: ChapterLayout
    let key: String
    var reveal: NSRange? = nil
    var revealToken = 0
    /// The words' selection is taken off the text view each time this changes (Make room clears
    /// the selection: the model's alone isn't enough, the text view's own selection would come back
    /// with the next layout).
    var deselectToken = 0
    /// Words to bring near the top without selecting them (a book opened at its place, the Bible
    /// following a book), each time the token changes.
    var scrollTo: NSRange? = nil
    var scrollToken = 0
    /// The first and last verses on screen, after scrolling settles (only while something follows it).
    var onVisible: ((Int, Int) -> Void)? = nil
    /// The line at the top (nil at the chapter's top), after scrolling settles: kept for Back (idea 65).
    var onSpot: ((AppModel.ReadingSpot?) -> Void)? = nil
    /// A top line to scroll back to, each time the token changes (Back).
    var spot: AppModel.ReadingSpot? = nil
    var spotToken = 0
    /// The chapter before (-1) or after (1), from ← and → in the scrolling reader (decision 4a): the
    /// Bible's reader in front only; nil on a book's page or a passage beside it.
    var turnChapter: ((Int) -> Void)? = nil
    /// The reader's keys stand down (the drawing box open beside it, the word study popup).
    var keysRest = false
    /// Whether this reader owns the front page in its tile/stack (false when retained opacity-hidden behind another tab).
    var isFront = true
    /// Room kept under the last line for the card at a chapter's end (ChapterEndCard; scrolling
    /// only: the paged reader's turns read the bottom inset). Never the text container's inset,
    /// whose origin the ink and the writing are placed from.
    var endRoom: CGFloat = 0
    /// Whether the chapter's last line is in view, when that changes (the card at its end).
    var onEnd: ((Bool) -> Void)? = nil
    var onSelect: (AppModel.Selection?) -> Void
    /// A tap on a footnote letter or an original word.
    var onTarget: (ChapterLayout.Target) -> Void = { _ in }
    /// A tap on a verse number (a range from the selection with `extend`).
    var onVerse: (Int, Bool) -> Void = { _, _ in }
    var onKey: (String) -> Void = { _ in }
    /// Copy (the edit menu's, or ⌘C): the words with their reference, when the selection can be
    /// quoted (true).
    var onCopy: () -> Bool = { false }
    /// ⌘Z goes to `onKey("undo")`: there's a highlight change to undo and no drawing box beside.
    var undoesHighlights = false
    /// What selected words carry when dragged out (to GoodNotes in Split View, a note): their quote.
    var onDrag: (AppModel.Selection) -> CopiedText? = { _ in nil }
    /// Word studies to offer first in the edit menu on selected words (WordStudyModel.swift): it's
    /// where a finger already is, so the Greek or Hebrew is a tap away, as a right-click is on the Mac.
    var wordMenu: (AppModel.Selection) -> [WordMenuItem] = { _ in [] }
    /// Paged reading (a book's Paged view): a page at a time, each turn starting at the line the
    /// foot of the last one cut, so nothing is skipped or read twice.
    var paged = false
    /// Bumped to turn a page, `turnDirection` +1 on or -1 back.
    var turnToken = 0
    var turnDirection = 1
    /// The page showing and how many there are (paged only), after each turn or scroll.
    var onPage: ((Int, Int) -> Void)? = nil
    /// A turn past the last page (+1) or before the first (-1): the next or previous part.
    var onPageEnd: (Int) -> Void = { _ in }
    /// Ink on the words (ScriptureInkView.swift): the chapter's marks and the ink mode; nil for none
    /// (a book's text). What the ink layer asks for (a mark to keep, one to erase) goes to `onInk`.
    var ink: ChapterInk? = nil
    var onInk: (InkEvent) -> Void = { _ in }
    var onKeepInk: ((InkEvent) -> [InkStroke]?)?
    /// The longest a line may be, centred in a wider view (Reader options › Line length); nil for
    /// the view's width.
    var measure: CGFloat? = nil
    /// The selection's colour (the page's accent).
    var tint: PlatformColor? = nil
    /// A column at the text's right beside the verses (the glosses, MarginGlosses.swift); nil for none.
    var margin: ChapterMargin? = nil
    /// The bracket over the note being written into (NoteBracketLayer.swift); nil for none.
    var bracket: NoteBracket? = nil
    /// Writing on the page: the margin lane's sections and room under verses (PageWritingLayer.swift).
    var writing: PageWritingSpec? = nil
    /// A tap on a NASB95 word: the card it opens beside the word (WordCard.swift), or the word at
    /// the top of the column beside the text; nil for none.
    var wordCard: ((ChapterLayout.WordSpot, WordCardControls) -> WordCardShow?)? = nil
    /// A reference's preview (PassageLinks.swift): the pointer's hover, a first tap or a long press
    /// on touch (a second tap goes there); nil for none (a tap goes there at once).
    var passagePreview: ((PassageLinks.Target, PassagePreviewControls) -> AnyView)? = nil
    /// ⌘-tap with a keyboard on a reference: a new window there.
    var onPassageWindow: ((PassageRef) -> Void)? = nil
    /// A pointer's click on a reference shows its preview first, as a tap does (a book alone in the reader).
    var clickPreviews = false

    /// The chapter's text view, whose Copy gives the words with their reference (as Copy with reference
    /// does), so verses pasted into a note name, and link, their verses. iOS's own Copy gave the
    /// words alone (2026-10-05).
    ///
    /// Made with `init(usingTextLayoutManager:)`, which on iOS makes the view without running
    /// Swift's property initial values (see `inkLayer`): each stored value starts as zero bytes. So
    /// its closures are Optional (zero bytes are nil; a closure with a plain default would be no
    /// function at all, a crash when called), and `startClean()` sets every stored value by hand
    /// right after makeUIView makes the view, before anything reads one (2026-10-12).
    final class QuotingTextView: UITextView {
        /// Copy: true when the words went out with their reference; false or nil copies as iOS does.
        var quote: (() -> Bool)?
        var onKey: ((String) -> Void)?
        var undoesHighlights = false
        /// Paged: the arrows and space turn pages.
        var paged = false
        var turn: ((Int) -> Void)?
        /// The scrolling reader's ← → and Space (decision 4a): what a key does now, nil while they
        /// stand down (a book's page, a word card open, the drawing box beside the reader).
        var readerKey: ((ReaderNavigation.Key) -> ReaderNavigation.KeyAction?)?
        var readerAct: ((ReaderNavigation.KeyAction) -> Void)?
        override func copy(_ sender: Any?) {
            if quote?() != true { super.copy(sender) }
        }
        /// No system undo over the page (decision 242): the text holds the keyboard from the moment it shows
        /// (for ⌘K and the menu's keys), so iPadOS put its undo pop-up over the page at a three-finger
        /// touch (a hand resting while the Pencil writes), as the writing canvases had already turned off.
        override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

        /// Every stored value as it should start (a value added to this class goes here too; the
        /// lazy layers needn't, as their zero bytes are nil and they're made at first use). Zero
        /// bytes are right for most, but not `measure`: an Optional number's zero bytes read as 0,
        /// not nil (checked 2026-10-12), and a line length of 0 would put each margin at half the width.
        func startClean() {
            #if DEBUG
            targetsPending = false
            targetsRelayout = false
            #endif
            quote = nil
            onKey = nil
            undoesHighlights = false
            paged = false
            turn = nil
            readerKey = nil
            readerAct = nil
            measure = nil
            gutter = 0
            gutterGap = 0
            leftGutter = 0
            lockedToText = false
            inkLaidOut = .zero
            shownLayout = nil
            #if DEBUG
            debugTargets = nil
            debugTargetsOfBook = false
            #endif
        }

        /// The layout of the text shown (a class, so its zero bytes read as nil, as startClean needs),
        /// to hold the verse at the top when the width changes: a pane closed or opened, the iPad
        /// turned or its window resized, and the lines wrap again (W1-77).
        final class ShownLayout {
            let layout: ChapterLayout
            init(_ layout: ChapterLayout) { self.layout = layout }
        }
        var shownLayout: ShownLayout?

        override var frame: CGRect {
            get { super.frame }
            set {
                let held = heldForWidth(newValue.width)
                super.frame = newValue
                if let held { holdAfterWidth(held) }
            }
        }

        override var bounds: CGRect {
            get { super.bounds }
            set {
                let held = heldForWidth(newValue.width)
                super.bounds = newValue
                if let held { holdAfterWidth(held) }
            }
        }

        /// Before the width changes: the verse at the top as the lines wrap now.
        private func heldForWidth(_ width: CGFloat) -> ChapterLayout.TopHold? {
            guard window != nil, !paged, super.bounds.width > 0, abs(width - super.bounds.width) > 0.5,
                  let shown = shownLayout?.layout else { return nil }
            return ChapterTextView.topHold(in: self, layout: shown)
        }

        /// Once the lines wrap at the new width: the verse back at the top.
        private func holdAfterWidth(_ hold: ChapterLayout.TopHold) {
            DispatchQueue.main.async { [weak self] in
                guard let self, let shown = self.shownLayout?.layout else { return }
                self.layoutIfNeeded()
                ChapterTextView.putBack(hold, in: self, layout: shown, settled: true)
            }
        }

        /// With a keyboard on the iPad, as on the Mac: H puts the last style on the selected words,
        /// ⌘Z undoes the last highlight change. Only while the chapter has the keyboard, so the
        /// drawing box's ⌘Z, the note editor's and a text field's stay theirs; and ⌘Z only while
        /// there's a highlight change to undo and no drawing box is open beside the chapter.
        override var keyCommands: [UIKeyCommand]? {
            var commands = [UIKeyCommand(title: "Highlight with the Last Style", action: #selector(lastStyle), input: "h")]
            if undoesHighlights {
                let undo = UIKeyCommand(title: "Undo Highlight Change", action: #selector(undoHighlight), input: "z", modifierFlags: .command)
                undo.wantsPriorityOverSystemBehavior = true
                commands.append(undo)
            }
            if paged {
                for (input, direction) in [(UIKeyCommand.inputRightArrow, 1), (UIKeyCommand.inputLeftArrow, -1), (" ", 1)] {
                    let command = UIKeyCommand(input: input, modifierFlags: [], action: direction > 0 ? #selector(nextPage) : #selector(previousPage))
                    command.wantsPriorityOverSystemBehavior = true
                    commands.append(command)
                }
            } else if readerKey?(.right) != nil {
                // The scrolling reader (decision 4a): ← → the chapter before and after, Space a screen
                // down, ⇧Space up. Only while the chapter has the keyboard, so a text field's stay its own.
                let keys: [(String, UIKeyModifierFlags, Selector, String)] = [
                    (UIKeyCommand.inputLeftArrow, [], #selector(chapterBack), "Previous Chapter"),
                    (UIKeyCommand.inputRightArrow, [], #selector(chapterOn), "Next Chapter"),
                    (" ", [], #selector(screenDown), "Page Down"),
                    (" ", .shift, #selector(screenUp), "Page Up")]
                for (input, flags, action, title) in keys {
                    let command = UIKeyCommand(title: title, action: action, input: input, modifierFlags: flags)
                    command.wantsPriorityOverSystemBehavior = true
                    commands.append(command)
                }
            }
            return (super.keyCommands ?? []) + commands
        }

        private func readerPress(_ key: ReaderNavigation.Key) {
            if let action = readerKey?(key) { readerAct?(action) }
        }
        @objc private func chapterBack() { readerPress(.left) }
        @objc private func chapterOn() { readerPress(.right) }
        @objc private func screenDown() { readerPress(.space) }
        @objc private func screenUp() { readerPress(.shiftSpace) }

        @objc private func nextPage() { turn?(1) }
        @objc private func previousPage() { turn?(-1) }

        @objc private func lastStyle() { onKey?("h") }
        @objc private func undoHighlight() { onKey?("undo") }

        /// Ink on the words (ScriptureInkView.swift): as big as the text, placed again when it
        /// reflows (a scroll alone moves it with the words). Lazy: UITextView's
        /// `init(usingTextLayoutManager:)` makes the view without running Swift's property
        /// initial values, so a plain `let` was never set (a crash on first use, 2026-10-06).
        lazy var inkLayer = ScriptureInkLayer()
        /// The glosses' column at the text's right (ChapterMargin), as tall as the text. Lazy, as
        /// the ink layer is.
        lazy var marginLayer = MarginLayer()
        /// Writing on the page (PageWritingLayer.swift), over the text, the ink and the glosses.
        /// Lazy, as the ink layer is.
        lazy var writingLayer = PageWritingLayer()
        private var inkLaidOut = CGSize.zero
        /// The longest line, centred (`measure`) with the margin's column beside it (`gutter`); the
        /// margins never less than 22 points.
        var measure: CGFloat? {
            didSet { if measure != oldValue { setNeedsLayout(); superview?.setNeedsLayout() } }
        }
        /// Room kept at the text's right for the glosses (`gutterGap` then the column), 0 for none.
        var gutter: CGFloat = 0 {
            didSet { if gutter != oldValue { setNeedsLayout(); superview?.setNeedsLayout() } }
        }
        var gutterGap: CGFloat = 0
        /// The room kept at the text's left for the left writing margin, 0 for none (lane side-margins):
        /// with it the page is a margin, the text and a margin. The text view is as wide as the page
        /// (UITextView lays its text out at its own width less its insets, so the page's width is its
        /// own), inside a `PageScroller` that moves it sideways under a finger.
        var leftGutter: CGFloat = 0 {
            didSet { if leftGutter != oldValue { setNeedsLayout(); superview?.setNeedsLayout(); (superview as? PageScroller)?.goHomeSoon() } }
        }
        /// Lock to the Text: the page scroller holds the page at home.
        var lockedToText = false {
            didSet { if lockedToText != oldValue { superview?.setNeedsLayout(); if lockedToText { (superview as? PageScroller)?.goHomeSoon() } } }
        }
        private var wideOn: Bool { leftGutter > 0 && measure != nil }
        /// The text's least margin each side for a width the tile shows: centred with both margins where they fit.
        func side(shown width: CGFloat) -> CGFloat {
            max(22, measure.map { ((width - gutter - leftGutter - $0) / 2).rounded() } ?? 22)
        }
        /// The page's width for a width the tile shows: a margin, the text at its measure and a margin,
        /// or the tile's where that fits (lane side-margins).
        func pageWidth(shown width: CGFloat) -> CGFloat {
            guard wideOn, let measure else { return width }
            return max(width, 2 * side(shown: width) + leftGutter + measure + gutter)
        }
        /// Where the page sits sideways with the text centred in the tile ("home").
        func homeX(shown width: CGFloat) -> CGFloat {
            guard wideOn, let measure else { return 0 }
            let x = (side(shown: width) + leftGutter + measure / 2 - width / 2).rounded()
            return min(max(0, x), max(0, pageWidth(shown: width) - width))
        }
        /// What the tile shows of the page, in this view's points (the edge bars' reach).
        var shownRect: CGRect {
            guard let scroller = superview as? PageScroller else { return bounds }
            return CGRect(x: scroller.contentOffset.x, y: bounds.minY, width: scroller.bounds.width, height: bounds.height)
        }
        #if DEBUG
        // Opt-in touch-test geometry, measured from the real text layout after every reflow.
        var debugTargets: (() -> [String: NSRange])?
        /// A book page's text view writes its own file (WOL_READER_TARGETS with "-book" before the
        /// extension; lane Pen on books), so the Bible's, kept built behind its tab, doesn't overwrite it.
        var debugTargetsOfBook = false
        /// One more layout once things settle, so the word places are written again inside the text's own
        /// layout pass: a page that slid in, or moved sideways, did so without laying its text out again.
        /// Never measured from outside that pass: measuring the text from elsewhere put its scroll back (the
        /// trap in UITextView's non-contiguous layout), and GreekSentenceUITests' slow drags never brought a
        /// word into view (release gate, 2026-12-02).
        var targetsPending = false
        var targetsRelayout = false
        func targetsAgainSoon() {
            guard ProcessInfo.processInfo.environment["WOL_READER_TARGETS"] != nil, !targetsPending else { return }
            targetsPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                self.targetsPending = false
                self.targetsRelayout = true
                self.setNeedsLayout()
            }
        }
        func writeTouchTargets() {
            guard var path = ProcessInfo.processInfo.environment["WOL_READER_TARGETS"], window != nil else { return }
            // A page kept built behind its tile's front doesn't write: its layout isn't what shows, and
            // with the margins on its writes overwrote the shown page's (the narrow box test tapped
            // nothing, every word "off screen"; release gate, 2026-12-01).
            if (superview as? ChapterTextView.PageScroller)?.behind == true { return }
            if debugTargetsOfBook { path = (path as NSString).deletingPathExtension + "-book." + (path as NSString).pathExtension }
            var points: [String: [CGFloat]] = [:]
            for (name, range) in debugTargets?() ?? [:] where NSMaxRange(range) <= textStorage.length {
                let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
                    .offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
                let onScreen = convert(rect, to: window)
                points[name] = [onScreen.midX, onScreen.midY]
            }
            if let data = try? JSONSerialization.data(withJSONObject: points) { try? data.write(to: URL(fileURLWithPath: path), options: .atomic) }
        }
        #endif
        override func layoutSubviews() {
            // With the margins on the view is as wide as the page (PageScroller): the text keeps its
            // measure in the middle, the left margin's room before it and the right's after.
            let wide = wideOn
            let side = wide ? side(shown: (superview as? PageScroller)?.bounds.width ?? bounds.width)
                : max(22, measure.map { ((bounds.width - gutter - $0) / 2).rounded() } ?? 22)
            let left = wide ? side + leftGutter : side
            let right = wide ? max(side + gutter, bounds.width - left - (measure ?? 0)) : side + gutter
            if abs(textContainerInset.left - left) > 0.5 || abs(textContainerInset.right - right) > 0.5 {
                textContainerInset = UIEdgeInsets(top: textContainerInset.top, left: left, bottom: textContainerInset.bottom, right: right)
            }
            let began = CFAbsoluteTimeGetCurrent()
            super.layoutSubviews()
            ReaderWork.add("textViewLayout", since: began)
            #if DEBUG
            writeTouchTargets()
            if targetsRelayout { targetsRelayout = false } else { targetsAgainSoon() }
            #endif
            if inkLayer.superview !== self { addSubview(inkLayer) }
            let pageWide = bounds.width
            let size = CGSize(width: pageWide, height: max(contentSize.height, bounds.height))
            if inkLayer.frame.size != size { inkLayer.frame = CGRect(origin: .zero, size: size) }
            // The page's PencilKit canvas over what shows (PageCanvas).
            inkLayer.placeCanvas(in: self)
            if marginLayer.superview !== self { addSubview(marginLayer) }
            let column = CGRect(x: pageWide - textContainerInset.right + gutterGap, y: 0,
                                width: max(0, gutter - gutterGap), height: size.height)
            if marginLayer.frame != column { marginLayer.frame = column }
            NoteBracketLayer.follow(in: self)
            InterlinearOverlay.follow(in: self)  // English order's rows, under the text
            writingLayer.fit(in: self, size: size, reflowed: CGSize(width: pageWide, height: contentSize.height) != inkLaidOut)
            let laid = CGSize(width: pageWide, height: contentSize.height)
            if laid != inkLaidOut {
                inkLaidOut = laid
                inkLayer.relayout()
                marginLayer.relayoutSoon()
            }
            writingLayer.showEdgeBars(shown: shownRect)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// A layout key's page (AppModel.layout: what the text is laid out for), before what it's made of.
    static func page(of key: String) -> Substring { key.split(separator: "|", maxSplits: 1).first ?? Substring(key) }

    func makeUIView(context: Context) -> PageScroller {
        let view = QuotingTextView(usingTextLayoutManager: false)  // TextKit 1, so a tap can be found on a letter or a word
        // That initializer skips Swift's property initial values, so the view's own stored values
        // are set here, before anything reads them (QuotingTextView); updateUIView sets them again.
        view.startClean()
        // Lines laid out, counted in debug builds (ReaderWork).
        view.layoutManager.delegate = ReaderLineCounter.standing
        view.isEditable = false
        view.isSelectable = true
        view.isFindInteractionEnabled = true
        // Nothing in iPadOS's shortcuts bar (decision 242): with the text holding the keyboard, a Pencil
        // stroke brought up its floating ↺ ↻ bar over the page. The text can't be edited; undo for ink
        // and marks is the pen bar's and ⌘Z.
        view.inputAssistantItem.leadingBarButtonGroups = []
        view.inputAssistantItem.trailingBarButtonGroups = []
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 18, left: 22, bottom: 40, right: 22)
        view.textContainer.lineFragmentPadding = PageRoom.lineFragmentPadding
        view.delegate = context.coordinator
        view.textDragDelegate = context.coordinator
        view.alwaysBounceVertical = true
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        // Touch and hold a verse number: the selection runs to that verse (the Mac's Shift-click).
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.35
        hold.delegate = context.coordinator
        view.addGestureRecognizer(hold)
        context.coordinator.hold = hold
        // The pointer (trackpad, mouse) over a reference: its preview (PassageLinks.swift).
        view.addGestureRecognizer(UIHoverGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hovered(_:))))
        // Paged: a swipe turns the page.
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swiped(_:)))
            swipe.direction = direction
            swipe.isEnabled = false
            view.addGestureRecognizer(swipe)
            context.coordinator.swipes.append(swipe)
        }
        // The chapter takes the keyboard when it comes on screen, unless something else (a note,
        // a search field) has it: with nothing holding it, an iPad keyboard's shortcuts (⌘K, ⌘],
        // the menu bar's) did nothing until the chapter was touched. The text can't be edited,
        // so no on-screen keyboard comes up.
        DispatchQueue.main.async { [weak view] in
            guard let view, view.window != nil, UIResponder.current == nil else { return }
            view.becomeFirstResponder()
        }
        return PageScroller(text: view)
    }

    func updateUIView(_ scroller: PageScroller, context: Context) {
        scroller.behind = !isFront
        update(scroller.text, coordinator: context.coordinator)
    }

    /// The page's sideways scroller (lane side-margins): the chapter's text view inside it as wide as the
    /// page (a margin, the text and a margin), moved sideways under a finger, never the Pencil (its pan
    /// takes the text view's touch types: a finger, two while a finger draws); up and down is the text
    /// view's own scrolling, as before. It opens with the text centred ("home"), and goes home on another
    /// chapter, another width or the margins coming on; Lock to the Text holds it there.
    final class PageScroller: UIScrollView {
        let text: UITextView
        private var homeWidth: CGFloat = 0
        private var homeAsked = true
        /// A margin opened by a drag is counted once, where the drag comes to rest (lane trial-counters).
        private lazy var marginWatch = SideMarginWatch(home: { [weak self] in
            guard let self else { return 0 }
            return self.quoting?.homeX(shown: self.bounds.width) ?? 0
        })
        init(text: UITextView) {
            self.text = text
            super.init(frame: .zero)
            delegate = marginWatch
            addSubview(text)
            showsVerticalScrollIndicator = false
            alwaysBounceVertical = false
            alwaysBounceHorizontal = false
            scrollsToTop = false
            delaysContentTouches = false
            panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                                      NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
            // Named, so it isn't taken for a page of its own: UI tests find the sermon's page as the scroll
            // view without an identifier, and this one, the Bible's built behind the sermon's tab, was
            // found first (SermonCaptureUITests in the release gate, 2026-12-01).
            accessibilityIdentifier = "biblePageScroller"
        }
        required init?(coder: NSCoder) { fatalError() }
        private var quoting: QuotingTextView? { text as? QuotingTextView }
        /// The page is kept built behind its tile's front (Tiles' `tileFront`): its debug word places
        /// (`WOL_READER_TARGETS`) aren't written, so the page showing has the file to itself.
        var behind = false
        /// Back to the text centred at the next layout (another chapter, the margins on, the lock).
        func goHomeSoon() {
            homeAsked = true
            setNeedsLayout()
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            let shown = bounds.width
            let page = quoting?.pageWidth(shown: shown) ?? shown
            let frame = CGRect(x: 0, y: 0, width: page, height: bounds.height)
            if text.frame != frame { text.frame = frame }
            if contentSize != frame.size { contentSize = frame.size }
            let locked = quoting?.lockedToText == true
            let moves = page > shown + 0.5 && !locked
            if isScrollEnabled != moves { isScrollEnabled = moves }
            if homeAsked || locked || abs(homeWidth - shown) > 0.5 {
                homeAsked = false
                homeWidth = shown
                let x = quoting?.homeX(shown: shown) ?? 0
                if abs(contentOffset.x - x) > 0.5 { contentOffset = CGPoint(x: x, y: 0) }
            }
            if contentOffset.y != 0 { contentOffset.y = 0 }
            quoting?.writingLayer.showEdgeBars(shown: quoting?.shownRect ?? bounds)
            #if DEBUG
            // The words' places on screen move with the page sideways, after the text view laid out
            // (which wrote them at the page's last place): written again in its next layout.
            if lastWrittenX != contentOffset.x { lastWrittenX = contentOffset.x; quoting?.targetsAgainSoon() }
            #endif
        }
        #if DEBUG
        private var lastWrittenX: CGFloat = -1
        #endif
    }

    /// What updateUIView does, callable again when it waited for a stroke to lift.
    func update(_ view: UITextView, coordinator: Coordinator) {
        // A stroke under way (the Pencil down, or lifted and not yet handed off by PencilKit): the
        // text and everything placed from its layout (the ink, the glosses, the writing and its
        // targets) keep still under it until it's kept, then this runs again with what the reader
        // shows then (lane N1). Codex's review of the branch: only the splice waited, so a stroke
        // was routed through the new layout's verses against the old text; and a page turned in
        // the moment between lift and hand-off sent the stroke to the new page.
        // The coordinator keeps the parent the text still shows (its selection, taps and reading
        // place read that layout) until then.
        if coordinator.shownKey != key, let quoting = view as? QuotingTextView, quoting.inkLayer.strokeUnderWay {
            ReaderWork.count("updatesWaitingForAStroke")
            coordinator.waiting = self
            quoting.inkLayer.whenIdle = { [weak view, weak coordinator] in
                guard let view, let coordinator, let next = coordinator.waiting else { return }
                next.update(view, coordinator: coordinator)
            }
            return
        }
        coordinator.waiting = nil
        // The layout of the text the view shows now, for the verse at the top (W1-77).
        let shownLayout = coordinator.parent?.layout
        coordinator.parent = self
        ChapterTextUpdate.depth += 1
        defer { ChapterTextUpdate.depth -= 1 }
        if let quoting = view as? QuotingTextView {
            quoting.measure = measure
            #if DEBUG
            quoting.debugTargetsOfBook = ink?.chapter.contains("|") == true
            quoting.debugTargets = {
                var targets: [String: NSRange] = [:]
                layout.text.enumerateAttribute(ChapterLayout.targetKey, in: NSRange(location: 0, length: layout.text.length)) { value, range, _ in
                    if case .verse(let verse)? = ChapterLayout.target(value) {
                        targets["verse-\(verse)"] = range
                    }
                }
                if let range = layout.verseRanges[1] {
                    let word = (layout.text.string as NSString).range(of: "condemnation", options: [], range: range)
                    if word.location != NSNotFound { targets["word-1"] = word }
                }
                // Words a test names ("1:lovingkindness,1:good"): the word, and the space after it.
                for item in (ProcessInfo.processInfo.environment["WOL_READER_WORDS"] ?? "").split(separator: ",") {
                    let parts = item.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2, let verse = Int(parts[0]), let range = layout.verseRanges[verse] else { continue }
                    let word = (layout.text.string as NSString).range(of: String(parts[1]), options: [], range: range)
                    guard word.location != NSNotFound else { continue }
                    targets["word-\(verse)-\(parts[1])"] = word
                    targets["after-\(verse)-\(parts[1])"] = NSRange(location: NSMaxRange(word), length: 1)
                }
                return targets
            }
            #endif
            // The glosses' room at the text's right, and the column in it (MarginGlosses.swift).
            quoting.gutterGap = margin?.gap ?? 0
            quoting.gutter = margin?.width ?? 0
            // The left writing margin's room and Lock to the Text (lane side-margins).
            quoting.leftGutter = margin?.leftWidth ?? 0
            quoting.lockedToText = margin?.lockedToText ?? false
            quoting.marginLayer.geometry = { [weak quoting] in
                guard let quoting else { return nil }
                return InkGeometry(layout: layout, manager: quoting.layoutManager, container: quoting.textContainer,
                                   origin: CGPoint(x: quoting.textContainerInset.left, y: quoting.textContainerInset.top))
            }
            quoting.marginLayer.update(margin)
            NoteBracketLayer.show(bracket, layout: layout, key: key, in: quoting)
            if let tint, view.tintColor != tint { view.tintColor = tint }
            quoting.quote = onCopy
            quoting.onKey = onKey
            quoting.undoesHighlights = undoesHighlights
            quoting.paged = paged
            quoting.turn = { [weak view, coordinator = coordinator] direction in
                if let view { coordinator.turn(direction, in: view) }
            }
            let turnChapter = turnChapter, keysRest = keysRest
            quoting.readerKey = turnChapter == nil ? nil : { [weak coordinator] key in
                ReaderNavigation.keyAction(key, paged: false, typing: false, cardOpen: coordinator?.cardOpen ?? false,
                                           turnsChapters: !keysRest)
            }
            quoting.readerAct = { [weak view] action in
                switch action {
                case .chapter(let offset): turnChapter?(offset)
                case .page(let direction): if let view { Self.screen(direction, in: view) }
                }
            }
        }
        // Room under the last line for the card at the chapter's end (scrolling only).
        let room = paged ? 0 : endRoom
        if view.contentInset.bottom != room { view.contentInset.bottom = room }
        view.showsVerticalScrollIndicator = !paged
        for swipe in coordinator.swipes { swipe.isEnabled = paged }
        if coordinator.shownKey != key {
            let keepSelection = ChapterLayout.sameChapter(coordinator.shownKey, key)
            if let shown = coordinator.shownText, let was = coordinator.shownKey, Self.page(of: was) == Self.page(of: key) {
                // The same page with other marks, pens or room (lane N1): only the stretch that changed
                // goes into the text, so TextKit lays out again only what it reaches.
                let selected = view.selectedRange, offset = view.contentOffset
                let held = paged ? nil : shownLayout.flatMap { Self.topHold(in: view, layout: $0) }
                if let change = ReaderWork.time("textSplices", { ChapterSplice.apply(layout.text, shown: shown, to: view.textStorage) }) {
                    coordinator.closeCard()
                    // The same words stay selected: found afresh (`reveal`), or moved with the text.
                    if coordinator.deselected == deselectToken, let kept = reveal ?? ChapterSplice.moved(selected, by: change),
                       NSMaxRange(kept) <= layout.text.length, kept != view.selectedRange {
                        view.selectedRange = kept
                    }
                    if view.contentOffset != offset { view.setContentOffset(offset, animated: false) }
                    // The verse at the top stays there, whatever grew above it (W1-77), not the pixel offset.
                    if let held { Self.holdTop(held, in: view, layout: layout, key: key, coordinator: coordinator) }
                    coordinator.measureSoon(view)
                    if let quoting = view as? QuotingTextView {
                        DispatchQueue.main.async {
                            quoting.inkLayer.relayout()
                            quoting.marginLayer.relayout()
                            quoting.writingLayer.relayout()
                        }
                    }
                }
            } else {
                // The same words stay selected, found afresh in the new text (`reveal`): a note's mark
                // added at a verse moved the words after it, so Add to note's selection became "aw co"
                // (2026-10-05).
                let selected = reveal ?? view.selectedRange
                // The same chapter laid out again (Under each verse, an interlinear, the text size):
                // the verse at the top stays there (W1-77).
                let held = keepSelection && !paged ? shownLayout.flatMap { Self.topHold(in: view, layout: $0) } : nil
                coordinator.closeCard()
                ReaderWork.time("textSets") { view.attributedText = layout.text }
                if let held { Self.holdTop(held, in: view, layout: layout, key: key, coordinator: coordinator) }
                if keepSelection {
                    // The same chapter: never back to its top (it's held above).
                    if coordinator.deselected == deselectToken, NSMaxRange(selected) <= layout.text.length { view.selectedRange = selected }
                } else {
                    // A new chapter opens with the text centred sideways (lane side-margins).
                    (view.superview as? PageScroller)?.goHomeSoon()
                    view.setContentOffset(CGPoint(x: view.contentOffset.x, y: 0), animated: false)
                    // Again once the new text is laid out: set before layout, the reset didn't hold and
                    // the next chapter opened at the old one's offset (the new-user walk, READING-1,
                    // 2026-10-20: Acts 2 at v10, Acts 3 at v18). Queued before a verse asked for
                    // (reveal, scrollTo, a spot), which run after it and win.
                    DispatchQueue.main.async { [weak view, weak coordinator] in
                        guard let view, coordinator?.shownKey == key else { return }
                        view.layoutIfNeeded()
                        view.setContentOffset(CGPoint(x: view.contentOffset.x, y: -view.adjustedContentInset.top), animated: false)
                    }
                }
                coordinator.measureSoon(view)
                if let quoting = view as? QuotingTextView {
                    DispatchQueue.main.async {
                        quoting.inkLayer.relayout()
                        quoting.marginLayer.relayout()
                        quoting.writingLayer.relayout()
                    }
                }
            }
            coordinator.shownKey = key
            coordinator.shownText = layout.text
            CitedRotor.attach(to: view, layout: layout)
            (view as? QuotingTextView)?.shownLayout = .init(layout)
        }
        if let quoting = view as? QuotingTextView { coordinator.showInk(ink, onInk: onInk, onKeepInk: onKeepInk, layout: layout, in: quoting) }
        InterlinearOverlay.show(layout, key: key, in: view)  // English order and lit partners (ReverseInterlinear.swift)
        if let quoting = view as? QuotingTextView {
            // Writing on the page, placed from this layout (after the ink, which sets the pan's touches).
            quoting.writingLayer.geometry = { [weak quoting] in
                guard let quoting else { return nil }
                return InkGeometry(layout: layout, manager: quoting.layoutManager, container: quoting.textContainer,
                                   origin: CGPoint(x: quoting.textContainerInset.left, y: quoting.textContainerInset.top))
            }
            quoting.writingLayer.update(writing)
            quoting.writingLayer.keepPencilForWriting(in: quoting)
            // Strokes that begin on the page's writing are kept there (lane N1).
            quoting.inkLayer.writing = quoting.writingLayer
            // While the ink layer takes a finger, the margin lets touches through to it.
            quoting.marginLayer.keepsTouch = { [weak ink = quoting.inkLayer] _ in ink?.isUserInteractionEnabled != true }
        }
        if onVisible != nil, !coordinator.following { coordinator.measureSoon(view) }
        coordinator.following = onVisible != nil
        if coordinator.deselected != deselectToken {
            coordinator.deselected = deselectToken
            DispatchQueue.main.async { view.selectedRange = NSRange(location: view.selectedRange.location, length: 0) }
        }
        if coordinator.revealed != revealToken {
            coordinator.revealed = revealToken
            if let reveal, NSMaxRange(reveal) <= layout.text.length {
                DispatchQueue.main.async {
                    view.selectedRange = reveal
                    Self.bringNearTop(reveal, in: view)
                }
            }
        }
        if coordinator.scrolledTo != scrollToken {
            coordinator.scrolledTo = scrollToken
            if let scrollTo, NSMaxRange(scrollTo) <= layout.text.length {
                DispatchQueue.main.async { Self.bringNearTop(scrollTo, in: view, glow: false) }
            }
        }
        // After the selection above is shown, so the line that was at the top wins (Back).
        if coordinator.spotted != spotToken {
            coordinator.spotted = spotToken
            if let spot, let index = layout.index(of: spot) {
                DispatchQueue.main.async { Self.putAtTop(index, fraction: spot.lineFraction, in: view) }
            }
        }
        if coordinator.turned != turnToken {
            coordinator.turned = turnToken
            let direction = turnDirection
            DispatchQueue.main.async { coordinator.turn(direction, in: view) }
        }
        if paged { coordinator.reportPage(view) }
        coordinator.reportEndSoon(view)
    }

    /// A screen down (1) or up (-1), less a line so the eye keeps its place (Space, decision 4a).
    static func screen(_ direction: Int, in view: UITextView) {
        let inset = view.adjustedContentInset
        let step = max(40, view.bounds.height - inset.top - inset.bottom - 48) * CGFloat(direction)
        let lowest = max(-inset.top, view.contentSize.height - view.bounds.height + inset.bottom)
        let y = min(max(-inset.top, view.contentOffset.y + step), lowest)
        view.setContentOffset(CGPoint(x: view.contentOffset.x, y: y), animated: true)
    }

    /// Words gone to come in near the top of the view (a fifth of the way down), as on the Mac,
    /// and glow for a moment.
    static func bringNearTop(_ range: NSRange, in view: UITextView, glow: Bool = true) {
        view.layoutIfNeeded()
        let layout = view.layoutManager
        layout.ensureLayout(for: view.textContainer)
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
        rect.origin.y += view.textContainerInset.top
        let inset = view.adjustedContentInset
        let visible = CGRect(x: 0, y: view.contentOffset.y + inset.top, width: view.bounds.width,
                             height: view.bounds.height - inset.top - inset.bottom)
        if !Self.settled(rect, in: visible) {
            let lowest = max(-inset.top, view.contentSize.height - view.bounds.height + inset.bottom)
            let y = min(max(-inset.top, rect.minY - visible.height / 5 - inset.top), lowest)
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: y), animated: false)
        }
        // iOS draws a selection only for the text view in use, so words gone to from elsewhere
        // (the passage picker, a search, a note) would be found by eye: they glow for a moment.
        if glow, !view.isFirstResponder { flash(glyphs, in: view) }
    }

    /// The verse at the top of the view as the text it shows now lays it out (W1-77).
    static func topHold(in view: UITextView, layout: ChapterLayout) -> ChapterLayout.TopHold? {
        guard view.textStorage.length == layout.text.length else { return nil }
        let top = view.contentOffset.y + view.adjustedContentInset.top - view.textContainerInset.top
        return layout.topHold(top: top, manager: view.layoutManager, container: view.textContainer)
    }

    /// Puts a held verse back at the top once the update is done and the new text laid out (unless
    /// another chapter or page is showing by then; a verse asked for, Back's spot or a reveal, is
    /// queued after this and wins). Never inside updateUIView: laying the text out there nests
    /// TextKit's layout in the ink layer's, as on the Mac (the branch review, 2026-10-22).
    static func holdTop(_ hold: ChapterLayout.TopHold, in view: UITextView, layout: ChapterLayout, key: String, coordinator: Coordinator) {
        DispatchQueue.main.async { [weak view, weak coordinator] in
            guard let view, coordinator?.shownKey == key else { return }
            view.layoutIfNeeded()
            putBack(hold, in: view, layout: layout, settled: true)
        }
    }

    /// `settled`: the content size is the new text's, so the bottom limit holds too.
    static func putBack(_ hold: ChapterLayout.TopHold, in view: UITextView, layout: ChapterLayout, settled: Bool) {
        // The whole text laid out first, as putAtTop and bringNearTop do: with TextKit's
        // non-contiguous layout, a jump far down lays out new lines, the container grows, and
        // UITextView puts back the offset it had (after a Go to, KJV under each verse sent John 3:14
        // at the top back to 3:6; the iPhone re-tour, 2026-10-28).
        if settled, view.textStorage.length == layout.text.length { view.layoutManager.ensureLayout(for: view.textContainer) }
        guard view.textStorage.length == layout.text.length,
              let top = layout.top(for: hold, manager: view.layoutManager, container: view.textContainer) else { return }
        let inset = view.adjustedContentInset
        var y = max(-inset.top, top + view.textContainerInset.top - inset.top)
        if settled { y = min(y, max(-inset.top, view.contentSize.height - view.bounds.height + inset.bottom)) }
        if abs(view.contentOffset.y - y) > 0.5 { view.setContentOffset(CGPoint(x: view.contentOffset.x, y: y), animated: false) }
    }

    /// The line holding this character at the very top of the view, that much of it above the edge
    /// (Back's reading spot).
    static func putAtTop(_ index: Int, fraction: Double = 0, in view: UITextView) {
        view.layoutIfNeeded()
        let manager = view.layoutManager
        manager.ensureLayout(for: view.textContainer)
        let line = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: index), effectiveRange: nil)
        let inset = view.adjustedContentInset
        let lowest = max(-inset.top, view.contentSize.height - view.bounds.height + inset.bottom)
        let y = min(max(-inset.top, line.minY + line.height * fraction + view.textContainerInset.top - inset.top), lowest)
        view.setContentOffset(CGPoint(x: view.contentOffset.x, y: y), animated: false)
    }

    private static func flash(_ glyphs: NSRange, in view: UITextView) {
        var lines: [CGRect] = []
        view.layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                                   in: view.textContainer) { rect, _ in lines.append(rect) }
        for line in lines.prefix(40) {
            let glow = UIView(frame: line.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top).insetBy(dx: -3, dy: 0))
            glow.backgroundColor = Theme.platformAccent.withAlphaComponent(0.28)
            glow.layer.cornerRadius = 4
            glow.isUserInteractionEnabled = false
            view.addSubview(glow)
            UIView.animate(withDuration: 0.6, delay: 1.4, options: [.curveEaseOut], animations: { glow.alpha = 0 }) { _ in glow.removeFromSuperview() }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate, UITextDragDelegate,
                             UIPopoverPresentationControllerDelegate {
        var parent: ChapterTextView?
        /// The update waiting for a stroke to lift (`update`).
        var waiting: ChapterTextView?

        /// Words dragged out of the chapter go as their quote and reference, as Copy gives them, so
        /// dropped beside GoodNotes or into a note they name their verses.
        func textDraggableView(_ view: UIView & UITextDraggable, itemsForDrag request: UITextDragRequest) -> [UIDragItem] {
            guard let text = view as? UITextView, let parent else { return request.suggestedItems }
            let start = text.offset(from: text.beginningOfDocument, to: request.dragRange.start)
            let end = text.offset(from: text.beginningOfDocument, to: request.dragRange.end)
            guard end > start, let selection = parent.layout.selection(for: NSRange(location: start, length: end - start)),
                  let quote = parent.onDrag(selection) else { return request.suggestedItems }
            let item = UIDragItem(itemProvider: quote.itemProvider())
            item.localObject = quote.plain
            return [item]
        }
        var shownKey: String?
        /// The text the view was last given (ChapterSplice works out what changed from it).
        var shownText: NSAttributedString?
        var revealed = 0
        var deselected = 0
        var scrolledTo = 0
        var spotted = 0
        var turned = 0
        var swipes: [UISwipeGestureRecognizer] = []
        var following = false
        private var pending: DispatchWorkItem?

        @objc func swiped(_ recognizer: UISwipeGestureRecognizer) {
            guard let view = recognizer.view as? UITextView else { return }
            TimingLog.action("reader.page turn")  // a book's Paged view; a chapter's turn is chapter.turn // w1-launch-sermon
            turn(recognizer.direction == .left ? 1 : -1, in: view)
        }

        /// A page on or back, to whole lines, as on the Mac.
        func turn(_ direction: Int, in view: UITextView) {
            guard let parent else { return }
            let manager = view.layoutManager, container = view.textContainer
            manager.ensureLayout(for: container)
            let inset = view.adjustedContentInset, pad = view.textContainerInset.top
            let pageHeight = view.bounds.height - inset.top - inset.bottom
            let top0 = view.contentOffset.y + inset.top, bottom0 = top0 + pageHeight
            let height = view.contentSize.height
            func line(at y: CGFloat) -> CGRect {
                let glyph = manager.glyphIndex(for: CGPoint(x: 0, y: max(0, y - pad)), in: container)
                return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).offsetBy(dx: 0, dy: pad)
            }
            var top: CGFloat
            if direction > 0 {
                guard bottom0 < height - 2 else { parent.onPageEnd(1); return }
                let cut = line(at: bottom0 - 1)
                top = cut.maxY > bottom0 + 0.5 ? cut.minY : cut.maxY
                if top <= top0 + 1 { top = bottom0 }
            } else {
                guard top0 > 1 else { parent.onPageEnd(-1); return }
                let target = top0 - pageHeight
                if target <= 1 {
                    top = 0
                } else {
                    let first = line(at: target + 1)
                    top = first.minY >= target - 0.5 ? first.minY : first.maxY
                }
            }
            top = max(0, min(top, height - pageHeight))
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: top - inset.top), animated: false)
            reportPage(view)
        }

        func reportPage(_ view: UITextView) {
            guard let onPage = parent?.onPage else { return }
            let inset = view.adjustedContentInset
            let h = max(1, view.bounds.height - inset.top - inset.bottom), y = view.contentOffset.y + inset.top
            let total = max(1, Int(ceil((view.contentSize.height - 2) / h)))
            let page = y + h >= view.contentSize.height - 2 ? total : min(total, Int((y + h * 0.4) / h) + 1)
            DispatchQueue.main.async { onPage(page, total) }
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard let parent else { return }
            // Words he selected, named for the stalls after it; a selection set by the app isn't his. // w1-launch-sermon
            if view.selectedRange.length > 0, !hadSelection, view.isFirstResponder { TimingLog.action("text.select") }
            // A tap that only clears a selection opens no card; selecting words closes it.
            if view.selectedRange.length > 0 {
                pendingCard?.cancel()
                closeCard()
            } else if hadSelection {
                selectionCleared = Date()
            }
            hadSelection = view.selectedRange.length > 0
            parent.onSelect(parent.layout.selection(for: view.selectedRange))
        }

        // MARK: The word card (WordCard.swift)

        private var pendingCard: DispatchWorkItem?
        private var hadSelection = false
        private var selectionCleared = Date.distantPast
        private weak var card: UIHostingController<AnyView>?
        /// A word's card is open beside its word (its ← → step words; the reader's keys stand down).
        var cardOpen: Bool { card != nil }
        private var cardSpot: ChapterLayout.WordSpot?
        private var glows: [UIView] = []

        /// A tap on a word: its card, a moment later, unless it was the first of a double-tap
        /// (which selects the word) or only cleared a selection.
        private func tappedWord(at point: CGPoint, in view: UITextView) {
            guard let parent, parent.wordCard != nil, !hadSelection, Date().timeIntervalSince(selectionCleared) > 0.6 else { return }
            let manager = view.layoutManager, container = view.textContainer, inset = view.textContainerInset
            let spot = parent.layout.word(near: point) { p in
                let inContainer = CGPoint(x: p.x - inset.left, y: p.y - inset.top)
                let glyph = manager.glyphIndex(for: inContainer, in: container)
                guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                    .insetBy(dx: -1, dy: -3).contains(inContainer) else { return nil }
                return manager.characterIndexForGlyph(at: glyph)
            }
            guard let spot else { return }
            pendingCard?.cancel()
            let work = DispatchWorkItem { [weak self, weak view] in
                guard let self, let view, view.selectedRange.length == 0 else { return }
                self.showCard(spot, in: view)
            }
            pendingCard = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }

        private func rects(of spot: ChapterLayout.WordSpot, in view: UITextView) -> [CGRect] {
            let glyphs = view.layoutManager.glyphRange(forCharacterRange: spot.range, actualCharacterRange: nil)
            var lines: [CGRect] = []
            view.layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                                       in: view.textContainer) { rect, _ in lines.append(rect) }
            return lines.prefix(4).map { $0.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top) }
        }

        func showCard(_ spot: ChapterLayout.WordSpot, in view: UITextView) {
            guard let parent, let make = parent.wordCard else { return }
            let go: (ChapterLayout.WordSpot?) -> Void = { [weak self, weak view] next in
                guard let self, let view, let next else { return }
                view.scrollRangeToVisible(next.range)
                self.showCard(next, in: view)
            }
            // Each card's (or column's) controls keep their own word, found afresh by its verse and
            // place as the text is laid out now: laying the text out again (a mark added, the column
            // opening from Show beside the text) closes the card and drops `cardSpot`.
            let here: () -> ChapterLayout.WordSpot? = { [weak self] in self?.parent?.layout.word(verse: spot.verse, number: spot.word) }
            let controls = WordCardControls(move: { [weak self] step in
                guard let self, let from = here() else { return }
                go(self.parent?.layout.word(from: from, step: step))
            }, close: { [weak self] in self?.closeCard() },
            jump: { [weak self] verse, word in go(self?.parent?.layout.word(verse: verse, number: word)) },
            again: { go(here()) })
            guard let shown = make(spot, controls), let rect = rects(of: spot, in: view).first else { return }
            glow(spot, in: view)
            InterlinearOverlay.card(spot.range, in: view)  // its partners lit
            cardSpot = spot
            UISelectionFeedbackGenerator().selectionChanged()
            guard case .card(let content) = shown else {
                // At the top of the column beside the text (decision 108): no card over the text.
                if let card, card.presentingViewController != nil { card.dismiss(animated: true) }
                card = nil
                return
            }
            // The card's width from this window (W1-13): 330, or the window less a margin where narrower.
            let width = min(330, max(240, (view.window?.bounds.width ?? 362) - 32))
            let sized = AnyView(content.environment(\.wordCardWidth, width))
            if let card, card.presentingViewController != nil, let pop = card.popoverPresentationController {
                card.rootView = sized
                pop.sourceRect = rect
                pop.containerView?.setNeedsLayout()
                pop.containerView?.layoutIfNeeded()
                return
            }
            let host = UIHostingController(rootView: sized)
            host.sizingOptions = .preferredContentSize
            host.modalPresentationStyle = .popover
            if let pop = host.popoverPresentationController {
                pop.sourceView = view
                pop.sourceRect = rect
                pop.permittedArrowDirections = [.up, .down]
                pop.delegate = self
            }
            var presenter = view.window?.rootViewController
            while let next = presenter?.presentedViewController, !next.isBeingDismissed { presenter = next }
            guard let presenter else { return }
            card = host
            presenter.present(host, animated: true)
        }

        func closeCard() {
            pendingCard?.cancel()
            if let card, card.presentingViewController != nil { card.dismiss(animated: true) }
            if cardSpot != nil, let view = glows.first?.superview as? UITextView { InterlinearOverlay.card(nil, in: view) }
            card = nil
            cardSpot = nil
            unglow()
        }

        /// A popover on the iPhone too (not a sheet over the chapter).
        func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

        func presentationControllerDidDismiss(_ controller: UIPresentationController) {
            if let view = glows.first?.superview as? UITextView { InterlinearOverlay.card(nil, in: view) }
            card = nil
            cardSpot = nil
            unglow()
        }

        /// The word the card is about, lit (as words gone to glow, `flash`).
        private func glow(_ spot: ChapterLayout.WordSpot, in view: UITextView) {
            unglow()
            for rect in rects(of: spot, in: view) {
                let glow = UIView(frame: rect.insetBy(dx: -3, dy: 0))
                glow.backgroundColor = Theme.platformAccent.withAlphaComponent(0.25)
                glow.layer.cornerRadius = 4
                glow.isUserInteractionEnabled = false
                glow.accessibilityIdentifier = "wordCard.glow"
                view.addSubview(glow)
                glows.append(glow)
            }
        }

        private func unglow() {
            glows.forEach { $0.removeFromSuperview() }
            glows = []
        }

        /// An interlinear word (an image chip, ChapterLayout.chip) held: its word study, never iOS's Copy
        /// Image and Save to Camera Roll (W1-78). Other attachments keep their menu.
        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            guard case .textAttachment = textItem.content else { return .init(menu: defaultMenu) }
            guard let target = chipWord(textItem) else { return .init(menu: defaultMenu) }
            return .init(menu: UIMenu(children: [UIAction(title: "Word study", image: UIImage(systemName: "character.book.closed")) { [weak self] _ in
                self?.parent?.onTarget(target)
            }]))
        }

        /// A chip's tap stays the text view's own (it opens the study, as before); never the image's action.
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .textAttachment = textItem.content, chipWord(textItem) != nil else { return defaultAction }
            return nil
        }

        private func chipWord(_ item: UITextItem) -> ChapterLayout.Target? {
            guard let target = parent?.layout.target(at: item.range.location), case .word = target else { return nil }
            return target
        }

        /// The edit menu on selected words: their word study first, then iOS's own items.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let parent, range.length > 0, let selection = parent.layout.selection(for: range) else { return nil }
            let items = parent.wordMenu(selection)
            guard !items.isEmpty else { return nil }
            let studies = items.map { item -> UIMenuElement in
                if !item.children.isEmpty {
                    // Make Room and its amounts (PageWritingSession.roomMenu).
                    return UIMenu(title: item.title, image: UIImage(systemName: "text.append"),
                                  children: item.children.map { child in UIAction(title: child.title) { _ in child.action() } })
                }
                return UIAction(title: item.title, image: UIImage(systemName: "character.book.closed")) { _ in item.action() }
            }
            return UIMenu(children: studies + suggestedActions)
        }

        /// His finger on the page, named for the stalls after it. // w1-launch-sermon
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { TimingLog.action("reader.scroll") }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if let view = scrollView as? UITextView {
                measureSoon(view)
                reportEndSoon(view)
                if parent?.paged == true { reportPage(view) }
            }
            if scrollView.isDragging || scrollView.isDecelerating, passages.shown != nil { passages.close() }
        }

        // MARK: References' previews (PassageLinks.swift)

        lazy var passages = PassagePopover()

        /// The reference link (a `.passage` target) at a point, with its words' rect on that line.
        func passageLink(at point: CGPoint, in view: UITextView) -> PassagePopover.Link? {
            guard let parent else { return nil }
            let inset = view.textContainerInset
            let inContainer = CGPoint(x: point.x - inset.left, y: point.y - inset.top)
            let manager = view.layoutManager, container = view.textContainer
            let glyph = manager.glyphIndex(for: inContainer, in: container)
            guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -1, dy: -2).contains(inContainer) else { return nil }
            let index = manager.characterIndexForGlyph(at: glyph)
            guard index < parent.layout.text.length else { return nil }
            var range = NSRange()
            guard let id = (parent.layout.text.attribute(ChapterLayout.targetKey, at: index, effectiveRange: &range) as? ChapterLayout.TargetRef)?.id,
                  case .passage(let ref)? = parent.layout.target(at: index) else { return nil }
            var line = NSRange()
            manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
            let glyphs = NSIntersectionRange(manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), line)
            let rect = manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: inset.left, dy: inset.top)
            return PassagePopover.Link(id: id, target: PassageLinks.Target(passage: ref, version: nil), rect: rect)
        }

        /// Whether a reference here previews (a parent gave a preview) and the popover is set up for it.
        private func previews(in view: UITextView) -> Bool {
            guard let parent, let preview = parent.passagePreview, parent.ink?.active != true else { return false }
            passages.view = view
            passages.content = preview
            passages.go = { [weak self] target in self?.parent?.onTarget(.passage(target.passage)) }
            passages.newWindow = parent.onPassageWindow.map { open in { open($0.passage) } }
            return true
        }

        @objc func hovered(_ recognizer: UIHoverGestureRecognizer) {
            guard let view = recognizer.view as? UITextView, previews(in: view) else { return }
            switch recognizer.state {
            case .began, .changed: passages.pointer(over: passageLink(at: recognizer.location(in: view), in: view))
            default: passages.pointer(over: nil)
            }
        }

        /// A moment after scrolling stops (it settles while you scroll).
        func measureSoon(_ view: UITextView) {
            guard parent?.onVisible != nil || parent?.onSpot != nil else { return }
            pending?.cancel()
            // Measured in the chapter it was asked in (W1-09; as on the Mac, by the parent's key).
            let key = parent?.key
            let work = DispatchWorkItem { [weak self, weak view] in
                guard let self, let view, self.shownKey == key else { return }
                self.measure(view)
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
        }

        private func measure(_ view: UITextView) {
            guard let parent else { return }
            func index(_ y: CGFloat) -> Int? {
                guard let position = view.closestPosition(to: CGPoint(x: view.textContainerInset.left + 20, y: y)) else { return nil }
                return view.offset(from: view.beginningOfDocument, to: position)
            }
            func verse(_ y: CGFloat) -> Int? { index(y).flatMap { parent.layout.verse(at: $0) } }
            let top = view.contentOffset.y + view.adjustedContentInset.top
            if let onSpot = parent.onSpot {
                // The line cut by the top edge and how much of it is above (none at the chapter's top).
                if top <= 1 {
                    onSpot(nil)
                } else if let at = index(top + 1) {
                    var spot = parent.layout.spot(at: at)
                    let manager = view.layoutManager
                    let line = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: at), effectiveRange: nil)
                    if line.height > 0 {
                        spot?.lineFraction = min(max((top - line.minY - view.textContainerInset.top) / line.height, 0), 1)
                    }
                    onSpot(spot)
                }
            }
            guard let onVisible = parent.onVisible else { return }
            guard let first = verse(top + 28) else { return }
            onVisible(first, max(first, verse(view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom - 12) ?? first))
        }

        /// The card at the chapter's end: whether its last line is in view (above the tab bar and the
        /// room kept for the card), told on the next turn when that changes.
        private var atEnd: Bool?
        func reportEndSoon(_ view: UITextView) {
            guard parent?.onEnd != nil else { return }
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, let onEnd = self.parent?.onEnd else { return }
                let inset = view.adjustedContentInset
                let bottom = view.contentOffset.y + view.bounds.height - (inset.bottom - view.contentInset.bottom)
                let end = bottom >= view.contentSize.height - view.textContainerInset.bottom - 4
                if end != self.atEnd {
                    self.atEnd = end
                    onEnd(end)
                }
            }
        }

        weak var hold: UILongPressGestureRecognizer?

        /// The hold only ever starts on a verse number, so holding words still selects them.
        /// Ink on the words (ScriptureInkView.swift). Apple Pencil draws on the text (always, with
        /// Reader options › "Apple Pencil writes on the Bible"; else while the ink bar shows) and
        /// the text's own gestures ignore it (`takeTouches`); a finger scrolls (two when a finger
        /// draws). While the ink bar shows, the app's own taps on the text (a word's card, a reference) rest
        /// until Done. The text view's own selection doesn't: a finger's hold or double-tap still selects words
        /// (the author, 2026-11-09), unless Draw with Finger has the finger writing, when selection rests too,
        /// or a hand is resting on the glass just after the Pencil (`ScriptureInkLayer.restHand`).
        func showInk(_ ink: ChapterInk?, onInk: @escaping (InkEvent) -> Void, onKeepInk: ((InkEvent) -> [InkStroke]?)?, layout: ChapterLayout, in view: QuotingTextView) {
            view.inkLayer.geometry = { [weak view] in
                guard let view else { return nil }
                return InkGeometry(layout: layout, manager: view.layoutManager, container: view.textContainer,
                                   origin: CGPoint(x: view.textContainerInset.left, y: view.textContainerInset.top))
            }
            view.inkLayer.onEvent = onInk
            view.inkLayer.onKeep = onKeepInk
            view.inkLayer.update(ink ?? ChapterInk())
            let active = ink?.active ?? false
            if view.delaysContentTouches == active { view.delaysContentTouches = !active }
            // Not inside SwiftUI's update: turning selection off makes the text view give up the
            // keyboard, which asked SwiftUI's graph for the next responder mid-update, a cycle that
            // hung the app when the toolbar's Ink was tapped with the chapter holding the keyboard
            // (2026-10-15, PencilOnBibleUITests; the sample's stack ran setSelectable → resignFirstResponder).
            let resting = ink?.fingerWrites ?? false
            if view.isSelectable == resting {
                DispatchQueue.main.async { [weak view] in
                    guard let view, view.inkLayer.ink.fingerWrites == resting, view.isSelectable == resting else { return }
                    view.isSelectable = !resting
                    view.inkLayer.takeTouches(in: view)
                }
            }
            view.inkLayer.takeTouches(in: view)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if parent?.ink?.active == true, g !== hold || parent?.ink?.fingerWrites == true || touch.type != .direct { return false }
            guard g === hold else { return true }
            // A verse number (the selection runs to it), or a cited verse's mark (it says so), or a
            // reference (its preview, as a first tap).
            switch (g.view as? UITextView).flatMap({ target(at: touch.location(in: $0), in: $0) }) {
            case .verse?, .cited?: return true
            // Never under the Pen: its preview rests, and the hold would stop the text's own press selecting.
            case .passage?: return parent?.passagePreview != nil && parent?.ink?.active != true
            default: return false
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            g !== hold && other !== hold
        }

        /// What's under a point in the text view: a verse number, a footnote letter, an original word.
        /// An exact hit first; then (W1-79) a verse number or footnote letter whose 44-point square
        /// holds the point, before a tap falls to the word card. References and original words keep
        /// their exact rects (their own previews and columns).
        private func target(at point: CGPoint, in view: UITextView) -> ChapterLayout.Target? {
            guard let parent else { return nil }
            let inContainer = CGPoint(x: point.x - view.textContainerInset.left, y: point.y - view.textContainerInset.top)
            let manager = view.layoutManager, container = view.textContainer
            let glyph = manager.glyphIndex(for: inContainer, in: container)
            if manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(inContainer),
               let exact = parent.layout.target(at: manager.characterIndexForGlyph(at: glyph)) {
                return exact
            }
            return fingerTarget(near: inContainer, glyph: glyph, in: view)
        }

        /// The verse numbers, footnote letters and the small marks after a number (a verse's notes, a
        /// cited verse) on the lines within half a finger of the point.
        private func fingerTarget(near point: CGPoint, glyph: Int, in view: UITextView) -> ChapterLayout.Target? {
            guard let parent else { return nil }
            let manager = view.layoutManager, container = view.textContainer
            let reach = ReaderNavigation.fingerSide / 2
            let band = CGRect(x: 0, y: point.y - reach, width: container.size.width, height: 2 * reach)
            let glyphs = manager.glyphRange(forBoundingRect: band, in: container)
            guard glyphs.length > 0, glyphs.length < 4000 else { return nil }
            var candidates: [(rect: CGRect, target: ChapterLayout.Target)] = []
            let chars = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            parent.layout.text.enumerateAttribute(ChapterLayout.targetKey, in: chars) { value, range, _ in
                guard value != nil, let target = parent.layout.target(at: range.location) else { return }
                switch target {
                case .verse, .note, .notes, .cited: break
                default: return
                }
                let rect = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
                candidates.append((rect, target))
            }
            return ReaderNavigation.nearTarget(point, among: candidates)
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? UITextView, let parent else { return }
            let point = recognizer.location(in: view)
            // A column under the English (English order): its word's study.
            if let column = InterlinearOverlay.target(at: point, in: view) { return parent.onTarget(column) }
            // A reference: ⌘-tap a new window; a first tap its preview, a second (or the pointer's
            // click) goes there. Anywhere else closes a preview showing.
            if previews(in: view), let link = passageLink(at: point, in: view) {
                if recognizer.modifierFlags.contains(.command), let open = parent.onPassageWindow {
                    passages.close()
                    open(link.target.passage)
                } else if parent.clickPreviews, passages.shown?.id != link.id {
                    passages.show(link)
                    UISelectionFeedbackGenerator().selectionChanged()
                } else if !passages.tapped(link) {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                return
            }
            if passages.shown != nil { passages.close() }
            guard let target = target(at: point, in: view) else {
                // Not a verse number, letter or original word: a NASB95 word opens its card.
                if recognizer.modifierFlags.isEmpty { tappedWord(at: recognizer.location(in: view), in: view) }
                return
            }
            // Shift with a keyboard extends, as Shift-click does on the Mac.
            if case .verse(let n) = target { parent.onVerse(n, recognizer.modifierFlags.contains(.shift)) } else { parent.onTarget(target) }
        }

        @objc func held(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let view = recognizer.view as? UITextView, let parent,
                  let target = target(at: recognizer.location(in: view), in: view) else { return }
            if case .cited = target { return parent.onTarget(target) }
            // A long press on a reference previews it (never goes there).
            if case .passage = target {
                if previews(in: view), let link = passageLink(at: recognizer.location(in: view), in: view), passages.shown?.id != link.id {
                    UISelectionFeedbackGenerator().selectionChanged()
                    _ = passages.tapped(link)
                }
                return
            }
            guard case .verse(let n) = target else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            parent.onVerse(n, true)
        }
    }
}
#endif
