import CoreGraphics
import CoreText
import Foundation

/// A passage put on a handwritten page (the author, 2026-10-17, with a picture of 1 Peter 1:13–18 as
/// he wants it: "multiple verses where you simply have the verse number on the side of each, and
/// then at the end, you summarize what the total verse you're talking about is"; the room between
/// the verses was "way too large", and the box shouldn't be "the entire width of the entire page").
/// Each verse is its own box, so the lasso still moves one on its own, with its number hung in the
/// box's left margin (`DrawingData.Text.verseNumber`); the box is about three fifths of the page
/// wide, the rest room to write beside it; a little room between one verse and the next; and the
/// passage's reference once, under the last verse's words, so the saved page links to the passage.
/// Write by hand on verses starts a page with them (`DrawingTexts.versePage`); Add to note on a
/// handwritten note and Claude's `addToPage` put them under everything on the page.
struct PagePassage: Equatable {
    struct Verse: Equatable {
        var number: Int
        var words: String
    }

    var book: String
    var chapter: Int
    var verses: [Verse]
    /// What the reference ends with: "(NASB95)", or another Bible's short name ("ESV"), as a
    /// quote from it has.
    var bible = "(\(StudyBible.id))"
    /// All the verses in one box (the author, 2026-10-28: Add to note's default in a sermon "is not
    /// separate text boxes but one"): the first verse's number hung in the margin, the others raised
    /// in the words as a Bible prints them, the reference under the last. Add to note's "Box per
    /// verse" button and Write by hand keep a box for each verse.
    var oneBox = false

    /// "1 Peter 1:13–18 (NASB95)": the first verse to the last, and the Bible.
    var reference: String { reference(through: verses.count) }

    /// The reference for the first `count` verses (those a full page holds).
    func reference(through count: Int) -> String {
        let shown = verses.prefix(max(1, count))
        let first = shown.first?.number ?? 0, last = shown.last?.number ?? first
        return "\(book) \(chapter):\(first)" + (last != first ? "–\(last)" : "") + " " + bible
    }

    /// A verse's box's words: its number, then its words, and on the last verse's box the
    /// reference on a line of its own.
    static func boxText(_ v: Verse, reference: String?) -> String {
        "\(v.number) " + v.words + (reference.map { "\n" + $0 } ?? "")
    }

    /// Whether a page that took `took` boxes of the passage left verses off (one box holds them all).
    func leftOff(took: Int) -> Bool { took < (oneBox ? 1 : verses.count) }

    /// The page a passage is being added to, by how he carries on from it when it's full.
    enum PageKind: Equatable, Sendable {
        /// A sermon's page: the box's Pages menu has New Page.
        case sermon
        /// A journal day's page (lane journal): the same Pages menu, and never called a sermon's.
        case journal
        /// A note's leaf page: the box's Leaf pages menu has New Page.
        case leaf
        /// A page with no Pages menu (a drawing that isn't a leaf yet).
        case plain
    }

    /// What to say when a page took none of a passage: it holds as many text boxes as a page can
    /// (`texts` of them), or, with boxes to spare, it is as long as a page gets and the passage has
    /// no room under what's on it (lane tall-pages: the height's own words, with the way on).
    static func refusal(texts: Int, on page: PageKind) -> String {
        if texts >= DrawingFormat.maxTexts { return fullOfBoxes }
        switch page {
        case .sermon: return "This page is as long as a page gets. Pages › New Page carries on."
        case .journal: return "This journal page is as long as a page gets. Pages › New Page carries on."
        case .leaf: return "This page is as long as a page gets. Leaf pages › New Page carries on."
        case .plain: return "This page is as long as it gets. Done, then start another page for the rest."
        }
    }

    /// The 200-box case's words (also what words, not a passage, are refused with).
    static var fullOfBoxes: String { "The page holds as many text boxes as a page can (\(DrawingFormat.maxTexts))" }

    /// The passage as one verse whose words hold them all: "13 Therefore … ¹⁴ As obedient …".
    var joined: Verse? {
        guard let first = verses.first else { return nil }
        let rest = verses.dropFirst().map { ScriptureCopy.superscript(String($0.number)) + " " + $0.words }
        return Verse(number: first.number, words: ([first.words] + rest).joined(separator: " "))
    }

    /// Whether a line reads as a passage's reference the way `reference` writes one: "Romans 8:1–4
    /// (NASB95)", or another Bible's short name after it ("John 3:16 ESV").
    static func isReference(_ line: String) -> Bool {
        line.range(of: #"^([1-3] )?[A-Za-z][A-Za-z ]* [0-9]+:[0-9]+(–[0-9]+)? (\([^()]+\)|[^ ()]+)$"#, options: .regularExpression) != nil
    }
}

/// How a passage's verses look on a handwritten page, the verse box (the author, 2026-10-20: "right
/// now when adding verses to sermons, they are just undifferentiated black text"; of four looks on
/// the Design canvas "Sermon Verse Styles" he chose B, "build out B"): each verse's box on a verse
/// card's paper and edge (VerseCards' colours), its words in Classic, a serif, in ink; its number and
/// the passage's reference in the card's label brown, the reference in the card label's face. Still
/// a box of its own at 14 points that the lasso moves (decisions 82 and 109). Not a verse card
/// (`card`: live words, a fold), which a verse box doesn't become (VerseCards.cardable).
///
/// The paper and edge are stored as the box's Textbox Style, so a build without this draws them as
/// any styled box, the Object Menu shows them, and None there makes a plain box again. The number's
/// and reference's brown are drawn, for a box that still has the look.
///
/// A passage's verses put on pages before it (decision 109's numbered boxes, black, no Textbox
/// Style) are drawn the same way, never rewritten (lane verse-boxes-old, the author 2026-10-20: "go
/// M2"): only colours, so their lines and box stay where they were. `TextStyle(t)` reports one with
/// the look, so the Object Menu shows what's drawn, and None there makes a plain verse for good
/// (`plainMark`). Single verses from before verse numbers (decision 82) stay as they were: a box he
/// typed or pasted can look the same (Codex's plan review).
enum VerseBoxLook {
    static let radius = 10.0
    static let borderWidth = 1.5
    static let font = "classic"
    static let color = "ink"

    /// Gives a verse's box the look.
    static func apply(to t: inout DrawingData.Text) {
        t.font = font
        t.color = color
        t.fill = VerseCards.paper.light
        t.border = VerseCards.edge.light
        t.borderWidth = borderWidth
        t.radius = radius
        t.shadow = false
    }

    /// A passage's verse (its number in the margin) drawn as a verse box: with the look stored, or
    /// from before it (`isOld`). Not an opt-in verse card (`card`), which draws itself.
    static func isVerseBox(_ t: DrawingData.Text) -> Bool {
        guard t.verseNumber, !t.card, !t.shadow else { return false }
        return hasLook(t) || isOld(t)
    }

    /// The verse card's paper and edge, stored as the box's Textbox Style.
    static func hasLook(_ t: DrawingData.Text) -> Bool {
        t.fill == VerseCards.paper.light && t.border == VerseCards.edge.light && t.borderWidth > 0
    }

    /// A verse as Add to note put it before the look (`TextStyle.verse()`): black, no fill, no
    /// outline colour (one he recoloured or styled keeps his style; None leaves `plainMark`). In front
    /// or behind, as a new verse box is drawn either way (his study had none in front, 2026-10-20). The
    /// caller checks it's a numbered verse, not a card and has no shadow (`isVerseBox`).
    static func isOld(_ t: DrawingData.Text) -> Bool {
        t.fill == nil && t.border == nil && t.borderWidth == 0 && t.color == "#000000"
    }

    /// What the Object Menu leaves on a numbered verse it makes plain (None, or its fill and outline
    /// colour taken off): an outline colour with no width, drawn nowhere, so the verse stays plain even
    /// when its words are made black again (`isOld` needs no outline colour; both reviews of lane
    /// verse-boxes-old, and Codex's branch review: Border Color › None).
    static let plainMark = VerseCards.edge.light

    /// The look as `TextStyle` holds it: what the Object Menu shows for a verse box from before it.
    static func apply(to style: inout TextStyle) {
        style.color = color
        style.fill = VerseCards.paper.light
        style.border = VerseCards.edge.light
        style.borderWidth = borderWidth
        style.radius = radius
        style.shadow = false
    }

    /// The paragraph holding the passage's reference: a verse's box's last, when it reads as one (a
    /// verse whose own words break onto a new line has no reference there).
    static func referenceParagraph(_ t: DrawingData.Text) -> Int? {
        guard t.verseNumber else { return nil }
        let paragraphs = t.text.components(separatedBy: "\n")
        guard paragraphs.count > 1, let last = paragraphs.last, PagePassage.isReference(last) else { return nil }
        return paragraphs.count - 1
    }

    /// The reference's face: the verse card label's, a little smaller than the words.
    static func referenceFont(_ t: DrawingData.Text) -> CTFont {
        CTFontCreateWithName("HelveticaNeue-Medium" as CFString, CGFloat(0.8 * t.size), nil)
    }
}

extension DrawingTexts {
    /// A verse's box's width, its number's margin included: about three fifths of the usual page
    /// (his picture had the words over a little more than half of the page that showed), so the
    /// rest is room to write beside the verses.
    static let verseWidth = 580.0
    /// Room between one verse's box and the next: his picture had about 90 units between one
    /// verse's words and the next's, which this and the boxes' padding make.
    static let verseRoom = 48.0

    /// Where a passage added at the end of a page starts: under everything on it, by the paste's
    /// gap (`placed`), or near the top of a blank page.
    static func verseTop(below lowest: Double?) -> Double { lowest.map { $0 + 24 } ?? 40 }

    /// The passage's boxes down the page's left margin from `top`, in `style`, `verseRoom` apart,
    /// at most `most` of them. A run too long for the tallest page gets less room between its
    /// verses (the paste's gap at the least), and verses that still don't fit are left off, the
    /// reference then naming those on the page.
    /// `bottom`: the foot of the tallest page the boxes may make: the tallest page there is when a
    /// passage is added to a page (it grows to take them), the old limit for a page being started
    /// (`versePage`; a page passes 6000 only when he grows it).
    static func verseBoxes(_ p: PagePassage, style: TextStyle, top: Double, pageWidth: Double,
                           most: Int = DrawingFormat.maxTexts, bottom: Double = Double(DrawingFormat.maxHeight)) -> [DrawingData.Text] {
        let verses = Array(p.verses.map { PagePassage.Verse(number: $0.number, words: cleaned($0.words)) }
            .filter { !$0.words.isEmpty }.prefix(max(0, most)))
        guard !verses.isEmpty else { return [] }
        let passage = PagePassage(book: p.book, chapter: p.chapter, verses: verses, bible: p.bible)
        if p.oneBox, verses.count > 1, let one = oneBox(passage, style: style, top: top, pageWidth: pageWidth, bottom: bottom) { return [one] }
        var base = DrawingData.Text(x: 0, y: 0, width: 0, size: style.size, color: style.color, text: "")
        style.apply(to: &base)
        base.list = ""
        base.verseNumber = true
        VerseBoxLook.apply(to: &base)
        let left = 24.0, pad = base.padding
        base.x = DrawingFormat.round1(left + pad)
        base.width = DrawingFormat.round1(max(DrawingFormat.leastTextWidth, min(verseWidth, pageWidth - left - 2 * pad)))
        func made(_ i: Int, ending: String?) -> DrawingData.Text {
            var t = base
            t.text = PagePassage.boxText(verses[i], reference: ending)
            return t
        }
        var boxes = verses.indices.map { made($0, ending: $0 == verses.count - 1 ? passage.reference : nil) }
        let tall = boxes.map { Double(box($0).height) }
        var room = verseRoom
        if boxes.count > 1, top + tall.reduce(0, +) + room * Double(boxes.count - 1) > bottom {
            room = max(24, (bottom - top - tall.reduce(0, +)) / Double(boxes.count - 1))
        }
        var tops: [Double] = [], y = top
        for height in tall {
            guard y + height <= bottom else { break }
            tops.append(y)
            y += height + room
        }
        var count = tops.count
        if count < boxes.count {
            // The reference goes under the last verse that fits (a line more), naming those on the page.
            while count > 0 {
                let ending = made(count - 1, ending: passage.reference(through: count))
                if tops[count - 1] + Double(box(ending).height) <= bottom {
                    boxes[count - 1] = ending
                    break
                }
                count -= 1
            }
        }
        return (0..<count).map { i in
            var t = boxes[i]
            t.y = DrawingFormat.round1(tops[i] + t.padding)
            return t
        }
    }

    /// The passage in one box (`PagePassage.oneBox`) at `top`, or nil when it's longer than a box
    /// holds or than the page has room for: then a box for each verse, as many as fit.
    private static func oneBox(_ p: PagePassage, style: TextStyle, top: Double, pageWidth: Double, bottom: Double) -> DrawingData.Text? {
        guard let joined = p.joined else { return nil }
        let text = PagePassage.boxText(joined, reference: p.reference)
        guard text.unicodeScalars.count <= DrawingFormat.maxTextLength else { return nil }
        var single = p
        single.verses = [joined]
        single.oneBox = false
        guard var box = verseBoxes(single, style: style, top: top, pageWidth: pageWidth, most: 1, bottom: bottom).first else { return nil }
        box.text = text  // the reference names every verse, not the one joined verse's number
        guard top + Double(self.box(box).height) <= bottom else { return nil }
        return box
    }

    /// A new handwritten note's page on verses (Write by hand, the author 2026-10-15: "add that verse
    /// font 14 black", "a space in between each of them so I have more room to write"; and
    /// 2026-10-17, above): the passage's boxes from near the top, with eight ruled lines of room
    /// under the last. The boxes aren't locked: the lasso moves them.
    static func versePage(_ p: PagePassage, paper: String, width: Int = 1000, style: TextStyle) -> DrawingData {
        // A page starts within the old limit (lane tall-pages): verses that don't fit it are left off.
        let texts = verseBoxes(p, style: style, top: 40, pageWidth: Double(width), bottom: Double(DrawingFormat.oldMaxHeight))
        let lowest = texts.map { Double(box($0).maxY) }.max() ?? 0
        let under = lowest + Double(DrawingFormat.lineGap * 8)
        let height = min(DrawingFormat.oldMaxHeight, max(700, Int((under / 100).rounded(.up)) * 100))
        return DrawingData(width: width, height: height, paper: paper, strokes: [], texts: texts)
    }

    /// The passage under everything on a saved page (Claude's `addToPage`), as Add to note puts it there.
    static func addedVerses(_ p: PagePassage, to d: DrawingData, style: TextStyle) -> [DrawingData.Text] {
        verseBoxes(p, style: style, top: verseTop(below: lowest(d)), pageWidth: Double(d.width), most: DrawingFormat.maxTexts - d.texts.count)
    }

    // MARK: A journal day's page (lane journal): a verse lands under Scripture

    /// The boxes a passage added from the Bible becomes on the open page (Add to note, on both
    /// canvases). `page` is the page as it is now, `lowest` how far down anything on it reaches as the
    /// canvas measures it.
    ///
    /// On a journal day's page (`journal`) whose Scripture spot is still empty
    /// (`JournalDays.scriptureSpotIsEmpty`: the heading where it was printed, nothing written, typed or
    /// placed between it and the next), the passage lands there, under the heading at its left edge,
    /// as a folded verse card: the reference alone, the verses a tap on its fold away, so the section
    /// keeps its room. Otherwise, and on every sermon's and note's page, under everything on the page
    /// from the left margin, as before.
    static func addedPassage(_ p: PagePassage, to page: DrawingData, journal: Bool, style: TextStyle, lowest: Double?) -> [DrawingData.Text] {
        let most = DrawingFormat.maxTexts - page.texts.count
        if journal, most > 0, JournalDays.scriptureSpotIsEmpty(page), let placed = inScriptureSpot(p, style: style, pageWidth: Double(page.width), most: most) {
            return placed
        }
        // On a journal day's page "everything on the page" would be its printed lines, down to the foot of the
        // FASTER Scale check-in: the passage goes under what he has written himself, where he is working.
        let under = journal ? journalLowest(page) ?? lowest : lowest
        return verseBoxes(p, style: style, top: verseTop(below: under), pageWidth: Double(page.width), most: most)
    }

    /// How far down a journal day's page his own writing reaches: its strokes and the boxes that aren't
    /// printed lines (`JournalDays.isPrinted`). Nil when he has written nothing.
    static func journalLowest(_ page: DrawingData) -> Double? {
        var lowest: Double?
        for stroke in page.strokes { for point in stroke.points where point.count > 1 { lowest = max(lowest ?? point[1], point[1]) } }
        for text in page.texts where !JournalDays.isPrinted(text) { let foot = Double(box(text).maxY); lowest = max(lowest ?? foot, foot) }
        return lowest
    }

    /// A passage in a journal day's Scripture spot: one folded verse card where the passage can be one
    /// (`scriptureCard`); else its verse boxes there, when they end above the next heading; else nil
    /// (the page's usual place, under everything on it). `most`: the boxes the page still has room for.
    static func inScriptureSpot(_ p: PagePassage, style: TextStyle, pageWidth: Double, most: Int = DrawingFormat.maxTexts) -> [DrawingData.Text]? {
        guard most > 0 else { return nil }
        if let card = scriptureCard(p, style: style, pageWidth: pageWidth) { return [card] }
        var one = p
        one.oneBox = p.verses.count > 1
        let boxes = verseBoxes(one, style: style, top: 0, pageWidth: pageWidth, most: most)
        guard let first = boxes.first, boxes.count == (one.oneBox ? 1 : p.verses.count) else { return nil }
        let dx = JournalDays.headingLeft - first.x, dy = JournalDays.scriptureSpotTop - first.y
        let moved = boxes.map { box -> DrawingData.Text in
            var t = box
            t.x = DrawingFormat.round1(box.x + dx)
            t.y = DrawingFormat.round1(box.y + dy)
            return t
        }
        guard let foot = moved.map({ Double(self.box($0).maxY) }).max(), foot <= JournalDays.bandTop(1) - 8,
              moved.allSatisfy({ Double(self.box($0).maxX) <= pageWidth }) else { return nil }
        return moved
    }

    /// A passage as one folded verse card at a journal day's Scripture spot: its words as a Bible
    /// prints them (the later verses' numbers raised) over its reference, which is all a folded card
    /// shows; opened, it shows the library's words now with his highlights (VerseCards). Its x and y
    /// are the spot's (`JournalDays.headingLeft`, `scriptureSpotTop`), so its words stand under the
    /// heading's. Nil when the passage can't be a card: another Bible's words (a card shows the study
    /// Bible's), verses that don't run on from one to the next, or more words than a box holds.
    static func scriptureCard(_ p: PagePassage, style: TextStyle, pageWidth: Double) -> DrawingData.Text? {
        let verses = p.verses.map { PagePassage.Verse(number: $0.number, words: cleaned($0.words)) }.filter { !$0.words.isEmpty }
        guard let first = verses.first, let last = verses.last, verses.count == p.verses.count,
              last.number - first.number == verses.count - 1 else { return nil }
        let words = ([first.words] + verses.dropFirst().map { ScriptureCopy.superscript(String($0.number)) + " " + $0.words })
            .joined(separator: " ")
        let passage = PagePassage(book: p.book, chapter: p.chapter, verses: verses, bible: p.bible)
        var t = DrawingData.Text(x: 0, y: 0, width: 0, size: style.size, color: style.color, text: words + "\n" + passage.reference)
        style.apply(to: &t)
        t.list = ""
        t.card = true
        t.folded = true
        guard t.text.unicodeScalars.count <= DrawingFormat.maxTextLength, VerseCards.isCard(t),
              VerseCards.quote(t)?.passage == Daily.Passage(book: p.book, chapter: p.chapter, start: first.number, end: last.number) else { return nil }
        t.x = DrawingFormat.round1(JournalDays.headingLeft)
        t.y = DrawingFormat.round1(JournalDays.scriptureSpotTop)
        t.width = DrawingFormat.round1(max(DrawingFormat.leastTextWidth, min(verseWidth, pageWidth - t.x - t.padding)))
        return t
    }
}
