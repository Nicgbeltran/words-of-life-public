import CoreGraphics
import CryptoKit
import Foundation
import SwiftData

// Questions the author flags to come back to, prayers, and actions (what he'll do about a sermon)
// (docs/newcomer-walkthrough.md ideas 22, 34 and 60; docs/native-plan.md decisions 59 and 81;
// docs/redesign.md "Questions and prayers, on any note"). During a sermon he writes by hand, so a
// question, a prayer or an action there is a place on the page, marked with one tap and a mark (the
// drawing box's Question, Prayer and Action buttons: a tap, or a free-form loop drawn round the
// writing) or with the lasso round the writing (its words then read from the ink, as Convert to
// Text reads them), never typed. Studying later, on the Mac, they list beside the typed ones ("?" lines, the Today page's
// old rule, Daily.questions; "Prayer:" and "Answered:" lines, Daily.prayers), each with Open,
// Answer and Mark answered, under every note he opens, on a sermon's page and on Today.
//
// - A `QuestionFlag` is synced study data (CloudKit's rules, decision 5: uid references, every
//   attribute defaulted, typed words encrypted, nothing deleted for good). An "ink" flag is a
//   region of a note's drawing in the drawing's own units; each Save of a drawing makes a new
//   Drawing (they're immutable), and the flags on the page move on to it (`recordQuestions`).
//   Its `purpose` says whether it's a question, a prayer or an action; one from before prayers is a
//   question. Its `outline` is the loop drawn round it (decision 81), when it was marked with one;
//   its region is then the loop's box. Moving the writing with the lasso moves it too.
// - A "typed" record exists only once a "?", "Prayer:" or "Action:" line is answered (an action:
//   done): its uid is the note and
//   the line's words (`Questions.typedID`), so answering it on two devices makes one record. The
//   line stays in the note as he wrote it; changing its "?" still closes it, as before, and a
//   prayer's line changed to "Answered:" is answered without one.
// - While the drawing box is open its flags are the box's own (`QuestionMark`s in the
//   DrawingController and the recovery copy), saved with the drawing, like the ink.

/// What a flag (or a typed line) is: a question to come back to, a prayer, or an action (something
/// to do about what was heard). Stored as its raw value in `QuestionFlag.purpose` and the archive's
/// `question_study` ("purpose").
enum QuestionPurpose: String, CaseIterable, Codable, Sendable {
    case question, prayer, action

    /// The purpose a stored value names: "prayer" or "action", or else a question (a record from
    /// before prayers has none).
    static func from(_ raw: String?) -> QuestionPurpose { raw.flatMap(QuestionPurpose.init(rawValue:)) ?? .question }

    /// "Question", "Prayer", "Action".
    var name: String {
        switch self {
        case .question: "Question"
        case .prayer: "Prayer"
        case .action: "Action"
        }
    }
    /// "question", "prayer", "action".
    var noun: String { rawValue }
    /// "Questions", "Prayers", "Actions".
    var plural: String { name + "s" }
    /// What a flag with no words yet says in a list.
    var unlabelled: String { (self == .action ? "An " : "A ") + "\(noun) marked on the page" }
    /// What being answered is, for it: an action is done.
    var answeredWord: String { self == .action ? "Done" : "Answered" }
    /// The button that marks it answered (an action: done).
    var markAnswered: String {
        switch self {
        case .question: "Mark Answered"
        case .prayer: "Answered"
        case .action: "Mark Done"
        }
    }
    /// What its answer's words are called.
    var answerHeading: String {
        switch self {
        case .question: "Answer"
        case .prayer: "How it was answered"
        case .action: "What you did"
        }
    }

    /// What a typed line of it starts with ("?", "Prayer:", "Action:"; Questions.marking).
    var marker: String {
        switch self {
        case .question: "?"
        case .prayer: "Prayer:"
        case .action: "Action:"
        }
    }

    /// The other two kinds, in the usual order: what a mark of this kind can be changed to.
    var others: [QuestionPurpose] { Self.allCases.filter { $0 != self } }

    /// "Change to Prayer": the menus' item that switches a mark to this kind.
    var changeTitle: String { "Change to \(name)" }

    /// Why a typed one can't be switched by the menus or `changeQuestionKind`: its line says what it
    /// is, so the line is what changes (the note editor's Mark as Question, Prayer or Action does it).
    func typedRule(to purpose: QuestionPurpose? = nil) -> String {
        guard let purpose else {
            return "A typed \(noun) is its line in the note: change the line there to change what it is (Mark as Question, Prayer or Action in the editor)"
        }
        return "A typed \(noun) is its line in the note: to make it \(purpose == .action ? "an" : "a") \(purpose.noun), start the line with “\(purpose.marker)” instead (Mark as \(purpose.name) in the editor)"
    }
}

/// A question or a prayer marked on a handwritten page, or a typed one once answered.
@Model
final class QuestionFlag {
    #Index<QuestionFlag>([\.uid], [\.kind], [\.drawingUID], [\.leafUID, \.pageUID])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    /// "ink", "typed", or "request" (a standalone prayer without a note or drawing).
    var kind: String = "ink"
    /// "question", "prayer" or "action" (QuestionPurpose). A flag from before prayers is a question.
    var purpose: String = "question"
    @Attribute(.allowsCloudEncryption) var prayerState: String = ""
    @Attribute(.allowsCloudEncryption) var prayerAnsweredOn: String?
    /// The note it belongs to ("" while that note was waiting to be saved: found by its drawing).
    var noteUID: String = ""
    /// The drawing it marks, as last saved with it (ink only).
    var drawingUID: String = ""
    var leafUID: String?
    var pageUID: String?
    var elementIDsJSON: String?
    /// Where on the page, in the drawing's units (ink only): a spot is a small square around it.
    var x: Double = 0
    var y: Double = 0
    var width: Double = 0
    var height: Double = 0
    /// The loop drawn round it, in the drawing's units ("x,y x,y …", Questions.outlineText), when
    /// it was marked with one; "" for a spot, a box, or a flag from before loops (ink only).
    var outline: String = ""
    /// Words for an ink question or prayer (read from the ink, or written later; optional); a
    /// typed one's own words.
    @Attribute(.allowsCloudEncryption) var label: String = ""
    /// Empty means legacy/unknown: never assume an old nonempty label was machine-written.
    var labelOrigin: String = ""
    var labelRevision: String = ""
    @Attribute(.allowsCloudEncryption) var rawLabel: String = ""
    @Attribute(.allowsCloudEncryption) var labelSuggestion: String = ""
    var readingVersion: Int = 0
    /// Recognition never writes these fields. A late machine result from another device can
    /// update its reading, but cannot clear an explicit (even empty) correction.
    @Attribute(.allowsCloudEncryption) var correctedLabel: String?
    var correctionRevision: String = ""
    var correctionUpdatedAt: Date?
    /// Read-time consensus across physical duplicates; source/tombstone resolution stays whole.
    @Transient var resolvedCorrection: MarkLabel.Correction? = nil
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// Answered (the question and its answer stay; reopening keeps the answer's words).
    var answeredAt: Date?
    @Attribute(.allowsCloudEncryption) var answer: String = ""
    /// A note that answers it, if any.
    var answerNoteUID: String?
    /// Unflagged (restorable).
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), kind: String = "ink", noteUID: String = "", purpose: QuestionPurpose = .question) {
        self.uid = uid
        self.kind = kind
        self.noteUID = noteUID
        self.purpose = purpose.rawValue
    }

    var region: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set { x = DrawingFormat.round1(newValue.minX); y = DrawingFormat.round1(newValue.minY)
              width = DrawingFormat.round1(newValue.width); height = DrawingFormat.round1(newValue.height) }
    }

    /// A question, a prayer or an action.
    var purposeKind: QuestionPurpose { QuestionPurpose.from(purpose) }

    /// The loop drawn round it, as x, y pairs (empty when it has none).
    var loop: [Double] { Questions.outline(from: outline) }
    var wordLabel: String { kind == "ink" ? resolvedCorrection?.label ?? correctedLabel ?? label : label }
    var wordOrigin: String { kind == "ink" && (resolvedCorrection != nil || correctedLabel != nil) ? "user" : labelOrigin }
    var wordRevision: String { kind == "ink" ? resolvedCorrection?.revision ?? (correctedLabel != nil ? correctionRevision : labelRevision) : labelRevision }
}

/// A question or prayer on the page while the drawing box is open: the box's own copy, saved with
/// the drawing (and kept in the recovery copy), so it never reaches the study before the ink does.
struct QuestionMark: Codable, Equatable, Hashable, Identifiable {
    var id: String = UUID().uuidString.lowercased()
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Its words: read from the ink it holds (Questions.words), when there were any.
    var label: String = ""
    var labelOrigin: String = ""
    var labelRevision: String = ""
    var rawLabel: String = ""
    var labelSuggestion: String = ""
    var readingVersion: Int = 0
    var purpose: QuestionPurpose = .question
    /// The free-form loop drawn round it, as x, y pairs in page units; empty for a tapped spot, a
    /// box, or a mark from before loops (they show their rectangle). `rect` is the loop's box.
    var outline: [Double] = []

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    init(id: String = UUID().uuidString.lowercased(), rect: CGRect, label: String = "", purpose: QuestionPurpose = .question,
         outline: [Double] = []) {
        self.id = id
        x = DrawingFormat.round1(rect.minX)
        y = DrawingFormat.round1(rect.minY)
        width = DrawingFormat.round1(rect.width)
        height = DrawingFormat.round1(rect.height)
        self.label = label
        self.purpose = purpose
        self.outline = outline.count >= 6 && outline.count.isMultiple(of: 2) ? outline.map(DrawingFormat.round1) : []
    }

    enum CodingKeys: String, CodingKey { case id, x, y, width, height, label, purpose, outline, labelOrigin, labelRevision, rawLabel, labelSuggestion, readingVersion }

    /// A recovery copy written before prayers has no purpose: its marks are questions. Read as a
    /// word, so a purpose this build doesn't know never loses the copy; one from before loops has
    /// no outline.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        labelOrigin = try c.decodeIfPresent(String.self, forKey: .labelOrigin) ?? ""
        labelRevision = try c.decodeIfPresent(String.self, forKey: .labelRevision) ?? ""
        rawLabel = try c.decodeIfPresent(String.self, forKey: .rawLabel) ?? ""
        labelSuggestion = try c.decodeIfPresent(String.self, forKey: .labelSuggestion) ?? ""
        readingVersion = try c.decodeIfPresent(Int.self, forKey: .readingVersion) ?? 0
        purpose = QuestionPurpose.from(try c.decodeIfPresent(String.self, forKey: .purpose))
        let loop = (try? c.decodeIfPresent([Double].self, forKey: .outline)) ?? []
        outline = loop.count >= 6 && loop.count.isMultiple(of: 2) ? loop : []
    }

    /// Its loop's points (empty when it has none).
    var loop: [CGPoint] { Questions.points(outline) }

    /// Its shape on the page: its loop, or its rectangle's corners, clockwise from the top left.
    var shape: [CGPoint] {
        if !loop.isEmpty { return loop }
        let r = rect
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    /// A tapped spot (a place, not a region drawn round writing).
    var isSpot: Bool { outline.isEmpty && width <= Questions.spotSize + 1 && height <= Questions.spotSize + 1 }

    /// Where its badge goes: a spot's where it was tapped; a box's top right corner, clear of the
    /// writing in it; a loop's point nearest that corner, so the badge sits on the line drawn.
    var badgePoint: CGPoint {
        let r = rect
        if isSpot { return CGPoint(x: r.midX, y: r.midY) }
        let corner = CGPoint(x: r.maxX, y: r.minY)
        return loop.min { hypot($0.x - corner.x, $0.y - corner.y) < hypot($1.x - corner.x, $1.y - corner.y) } ?? corner
    }

    /// A tap's question (or prayer): a square around the point.
    static func spot(at p: CGPoint, page: CGSize, purpose: QuestionPurpose = .question) -> QuestionMark {
        let s = Questions.spotSize
        return QuestionMark(rect: Questions.clamped(CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s), page: page), purpose: purpose)
    }

    func shifted(dx: Double, dy: Double) -> QuestionMark {
        var m = self
        m.x = DrawingFormat.round1(x + dx)
        m.y = DrawingFormat.round1(y + dy)
        m.outline = outline.enumerated().map { DrawingFormat.round1($0.element + ($0.offset.isMultiple(of: 2) ? dx : dy)) }
        return m
    }

    /// Moved, resized or turned with the writing the lasso moved (DrawingSelection's change), kept
    /// on the page: a spot moves and keeps its size; a box stays a box unless it's turned, when it
    /// becomes the loop of its corners.
    func applying(_ t: CGAffineTransform, page: CGSize) -> QuestionMark {
        var moved = transformed(t, page: page)
        moved.labelOrigin = labelOrigin
        moved.labelRevision = labelRevision
        moved.rawLabel = rawLabel
        moved.labelSuggestion = labelSuggestion
        moved.readingVersion = readingVersion
        return moved
    }

    private func transformed(_ t: CGAffineTransform, page: CGSize) -> QuestionMark {
        let r = rect
        if isSpot {
            let c = CGPoint(x: r.midX, y: r.midY).applying(t)
            var m = QuestionMark.spot(at: c, page: page, purpose: purpose)
            m.id = id
            m.label = label
            return m
        }
        if outline.isEmpty, t.b == 0, t.c == 0 {
            return QuestionMark(id: id, rect: Questions.clamped(r.applying(t), page: page), label: label, purpose: purpose)
        }
        let moved = Questions.keptOnPage(shape.map { $0.applying(t) }, page: page)
        return QuestionMark(id: id, rect: Questions.clamped(Questions.bounds(moved), page: page), label: label, purpose: purpose,
                            outline: Questions.flat(moved))
    }
}

enum Questions {
    static let kinds = ["ink", "typed", "request"]
    /// A tapped question's square, in page units (about a word's height of handwriting).
    static let spotSize = 64.0
    /// A dragged region smaller than this is taken as a tap.
    static let leastDrag = 24.0
    /// The most points a loop keeps, and how far apart (in units) the points it keeps are at least.
    static let loopPoints = 120, loopStep = 4.0
    /// A drawn path enclosing less than this share of its box is a stroke across, not a loop: it
    /// marks its box, as a drag did before loops.
    static let leastLoopShare = 0.2
    static let labelLimit = 300, answerLimit = 5000
    static let mostPerDrawing = 200

    /// A region kept on the page and at least a few units each way.
    static func clamped(_ r: CGRect, page: CGSize) -> CGRect {
        let w = max(8, min(r.width, page.width)), h = max(8, min(r.height, Double(DrawingFormat.maxHeight)))
        let x = min(max(0, r.minX), max(0, page.width - w)), y = min(max(0, r.minY), max(0, Double(DrawingFormat.maxHeight) - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// A drag that moved far enough to mark a region, not a spot.
    static func dragged(from a: CGPoint, to b: CGPoint) -> Bool {
        abs(a.x - b.x) >= leastDrag || abs(a.y - b.y) >= leastDrag
    }

    /// A drag's rectangle, or a spot when it hardly moved.
    static func mark(from a: CGPoint, to b: CGPoint, page: CGSize, purpose: QuestionPurpose = .question) -> QuestionMark {
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        if !dragged(from: a, to: b) { return .spot(at: a, page: page, purpose: purpose) }
        return QuestionMark(rect: clamped(r, page: page), purpose: purpose)
    }

    /// The mark a path drawn after Question, Prayer or Action makes (decision 81): a free-form loop
    /// round the writing, as the lasso draws one; a spot when it hardly moved; and its box when it
    /// encloses next to nothing (a stroke across, as a drag made before loops).
    static func mark(path: [CGPoint], page: CGSize, purpose: QuestionPurpose = .question) -> QuestionMark {
        guard let first = path.first else { return .spot(at: .zero, page: page, purpose: purpose) }
        let box = bounds(path)
        if box.width < leastDrag && box.height < leastDrag { return .spot(at: first, page: page, purpose: purpose) }
        let kept = keptOnPage(thinned(path), page: page)
        guard kept.count >= 3, area(kept) >= leastLoopShare * Double(box.width * box.height) else {
            return QuestionMark(rect: clamped(box, page: page), purpose: purpose)
        }
        return QuestionMark(rect: clamped(bounds(kept), page: page), purpose: purpose, outline: flat(kept))
    }

    /// A loop's points at least `loopStep` apart, and no more than `loopPoints` of them.
    static func thinned(_ path: [CGPoint]) -> [CGPoint] {
        var kept: [CGPoint] = []
        for p in path where kept.last.map({ hypot(p.x - $0.x, p.y - $0.y) >= loopStep }) ?? true { kept.append(p) }
        guard kept.count > loopPoints else { return kept }
        let every = Double(kept.count) / Double(loopPoints)
        return (0..<loopPoints).map { kept[min(kept.count - 1, Int(Double($0) * every))] }
    }

    /// The box round some points.
    static func bounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// The area a closed loop encloses (the shoelace formula).
    static func area(_ loop: [CGPoint]) -> Double {
        guard loop.count >= 3 else { return 0 }
        var sum = 0.0
        for i in loop.indices {
            let a = loop[i], b = loop[(i + 1) % loop.count]
            sum += Double(a.x * b.y - b.x * a.y)
        }
        return abs(sum) / 2
    }

    /// Points kept on the page (and above its tallest foot).
    static func keptOnPage(_ points: [CGPoint], page: CGSize) -> [CGPoint] {
        points.map { CGPoint(x: min(max(0, $0.x), page.width), y: min(max(0, $0.y), Double(DrawingFormat.maxHeight))) }
    }

    /// Points as x, y pairs, rounded as the format rounds.
    static func flat(_ points: [CGPoint]) -> [Double] { points.flatMap { [DrawingFormat.round1($0.x), DrawingFormat.round1($0.y)] } }

    /// x, y pairs as points.
    static func points(_ pairs: [Double]) -> [CGPoint] {
        guard pairs.count >= 6, pairs.count.isMultiple(of: 2) else { return [] }
        return stride(from: 0, to: pairs.count, by: 2).map { CGPoint(x: pairs[$0], y: pairs[$0 + 1]) }
    }

    /// A loop as the study keeps it (`QuestionFlag.outline`, the archive's "outline"): "x,y x,y …".
    static func outlineText(_ pairs: [Double]) -> String {
        points(pairs).map { "\(number($0.x)),\(number($0.y))" }.joined(separator: " ")
    }

    /// The loop a stored outline names: x, y pairs, or none when it's empty or not a loop.
    static func outline(from text: String) -> [Double] {
        guard !text.isEmpty else { return [] }
        var pairs: [Double] = []
        for point in text.split(separator: " ").prefix(loopPoints * 2) {
            let xy = point.split(separator: ",")
            guard xy.count == 2, let x = Double(xy[0]), let y = Double(xy[1]), x.isFinite, y.isFinite else { return [] }
            pairs += [x, y]
        }
        return pairs.count >= 6 ? pairs : []
    }

    /// 12, 12.5: as short as the number allows.
    private static func number(_ v: Double) -> String {
        let r = DrawingFormat.round1(v)
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    /// The words of a typed question as compared: case, curly quotes and spacing aside.
    static func fold(_ text: String) -> String {
        NoteFilter.fold(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A typed question's (or prayer's, or action's) record id: its note and its words. A prayer's
    /// has "prayer-" before its digest and an action's "action-", so a "?" line and a "Prayer:" line
    /// with the same words are two.
    static func typedID(note: String, text: String, purpose: QuestionPurpose = .question) -> String {
        let digest = SHA256.hash(data: Data(fold(text).utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return "typed/\(note)/" + (purpose == .question ? "" : purpose.rawValue + "-") + digest
    }

    // MARK: Typed lines (Daily's rules)

    /// A line of a note that is a question ("?"), a prayer ("Prayer:"), an answered prayer
    /// ("Answered:"), as Today has always read them (Daily.questions, Daily.prayers), or an action
    /// ("Action:").
    struct TypedLine: Equatable {
        var purpose: QuestionPurpose
        var text: String
        /// An "Answered:" line: answered as written, with or without a record.
        var answered = false
    }

    static func typedLine(_ line: Substring) -> TypedLine? {
        if let q = Daily.question(inLine: line) { return TypedLine(purpose: .question, text: q) }
        if let p = Daily.prayer(inLine: line) { return TypedLine(purpose: .prayer, text: p.text, answered: p.answered) }
        if let a = action(inLine: line) { return TypedLine(purpose: .action, text: a) }
        return nil
    }

    /// Built once (Daily.questionLine says why).
    private static let actionLine = #/\s*(?:[-*]\s+)?\**(?i:action)\s*:\**\s*(.+)/#

    /// A line starting "Action:", bold or not, after a list bullet if any: its words.
    static func action(inLine line: Substring) -> String? {
        guard let m = line.wholeMatch(of: actionLine) else { return nil }
        let text = String(m.1).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    // MARK: Mark as Question, Mark as Prayer (the note editor)

    /// One change to the note's words: replace `range` (UTF-16) with `replacement`, then select
    /// `selection`.
    struct LineMark: Equatable {
        var range: NSRange
        var replacement: String
        var selection: NSRange
    }

    /// What a line begins with: its indent and list bullet (UTF-16 units), then a question's "?",
    /// a prayer's "Prayer:" / "Answered:" (bold or not) as Daily's rules read them, or an action's
    /// "Action:", and how long that marker is.
    static func lineHead(_ line: String) -> (indent: Int, marker: Int, purpose: QuestionPurpose?) {
        let indentEnd = line.prefixMatch(of: #/\s*(?:[-*]\s+)?/#)?.range.upperBound ?? line.startIndex
        let indent = line[..<indentEnd].utf16.count
        let rest = line[indentEnd...]
        if let q = rest.prefixMatch(of: #/\?\s*/#) { return (indent, rest[q.range].utf16.count, .question) }
        if let p = rest.prefixMatch(of: #/\**(?i:prayer|answered)\s*:\**\s*/#) { return (indent, rest[p.range].utf16.count, .prayer) }
        if let a = rest.prefixMatch(of: #/\**(?i:action)\s*:\**\s*/#) { return (indent, rest[a.range].utf16.count, .action) }
        return (indent, 0, nil)
    }

    /// Mark as Question, Prayer or Action for the line the cursor (the selection's start) is in:
    /// "? ", "Prayer: " or "Action: " at its start, after any indent or list bullet, so it lists with the
    /// note's questions or prayers; a line marked as the other has its marker changed, and its
    /// words stay as they are. Nil when it's that already (an "Answered:" line is a prayer), or
    /// when the line holds a drawing (its placeholder stands for the drawing). The cursor stays on
    /// the same words (on an empty line, after the marker, to type).
    static func marking(_ text: String, selection: NSRange, as purpose: QuestionPurpose) -> LineMark? {
        let ns = text as NSString
        let at = min(max(0, selection.location), ns.length)
        // The line, from the "\n" before the cursor to the one after it, as Daily splits a note.
        var start = at, end = at
        while start > 0, ns.character(at: start - 1) != 10 { start -= 1 }
        while end < ns.length, ns.character(at: end) != 10 { end += 1 }
        let line = ns.substring(with: NSRange(location: start, length: end - start))
        guard NoteMarkup.placeholders(in: line).isEmpty, DrawingFormat.references(in: line).isEmpty else { return nil }
        let head = lineHead(line)
        if head.purpose == purpose { return nil }
        let words = switch purpose {
        case .question: "? "
        case .prayer: "Prayer: "
        case .action: "Action: "
        }
        let range = NSRange(location: start + head.indent, length: head.marker)
        let delta = (words as NSString).length - range.length
        func moved(_ p: Int) -> Int {
            if p >= NSMaxRange(range) { return p + delta }
            if p >= range.location { return range.location + (words as NSString).length }  // in the old marker: after the new one
            return p  // in the indent
        }
        let from = moved(min(max(0, selection.location), ns.length))
        let to = moved(min(max(0, NSMaxRange(selection)), ns.length))
        return LineMark(range: range, replacement: words, selection: NSRange(location: from, length: max(0, to - from)))
    }

    // MARK: The words of the ink (Convert to Text's recognition)

    /// The words of a selection's handwriting as one line, for a flag's label: read by the
    /// device's own recognition as Convert to Text reads them (HandwritingConversion: Vision,
    /// offline), then the words of any text boxes it holds, which are words already. Synchronous
    /// and slow (a second or two): call it off the main thread. "" when nothing could be read (the
    /// highlighter is never read).
    static func words(in selection: DrawingData) -> String {
        let read = HandwritingConversion.read(selection)
        let typed = selection.texts.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map(\.text)
        let words = HandwritingConversion.joined(([read.words] + typed).joined(separator: "\n"))
        return String(words.prefix(labelLimit))
    }

    /// The pen strokes mostly inside a region (the lasso's rule, as Convert to Text's op takes
    /// them): what a region drawn round writing with Question or Prayer holds.
    static func handwriting(_ strokes: [DrawingData.Stroke], in region: CGRect, page: CGSize) -> DrawingData {
        let all = DrawingData(width: Int(page.width), height: Int(page.height), paper: "plain", strokes: strokes)
        let inside = HandwritingConversion.handwriting(in: all, region: region)
        return DrawingData(width: all.width, height: all.height, paper: "plain", strokes: inside.map { strokes[$0] })
    }

    /// The pen strokes mostly inside a mark: inside its loop, as the lasso's loop takes them, or
    /// its box when it has none.
    static func handwriting(_ strokes: [DrawingData.Stroke], in mark: QuestionMark, page: CGSize) -> DrawingData {
        let loop = mark.loop.map { DrawingSelection.V($0.x, $0.y) }
        guard loop.count >= 3 else { return handwriting(strokes, in: mark.rect, page: page) }
        let inside = DrawingSelection.selected(strokes, loop: loop).filter { strokes[$0].tool != "marker" }
        return DrawingData(width: Int(page.width), height: Int(page.height), paper: "plain", strokes: inside.map { strokes[$0] })
    }

    // MARK: The archive (`question_study`, StudyExport)

    @MainActor
    private static func exportRow(_ flag: QuestionFlag, resolvingWords: Bool = true) -> [String: Any] {
        let iso = StudyExport.iso
        let correction = resolvingWords ? flag.resolvedCorrection : nil
        return ["id": flag.uid, "kind": flag.kind, "purpose": flag.purposeKind.rawValue, "note_id": flag.noteUID, "drawing_id": flag.drawingUID,
                "leaf_id": flag.leafUID ?? NSNull(), "page_id": flag.pageUID ?? NSNull(), "element_ids_json": flag.elementIDsJSON ?? NSNull(),
                "x": flag.x, "y": flag.y, "width": flag.width, "height": flag.height, "outline": flag.outline,
                "label": resolvingWords ? flag.wordLabel : flag.label,
                "label_origin": resolvingWords ? flag.wordOrigin : flag.labelOrigin,
                "label_revision": resolvingWords ? flag.wordRevision : flag.labelRevision, "raw_label": flag.rawLabel,
                "corrected_label": correction?.label ?? flag.correctedLabel ?? NSNull(),
                "correction_revision": correction?.revision ?? flag.correctionRevision,
                "correction_updated_at": iso(correction?.at ?? flag.correctionUpdatedAt),
                "label_suggestion": flag.labelSuggestion, "reading_version": flag.readingVersion,
                "created_at": iso(flag.createdAt), "updated_at": iso(flag.updatedAt), "answered_at": iso(flag.answeredAt),
                "answer": flag.answer, "answer_note_id": flag.answerNoteUID ?? NSNull(), "removed_at": iso(flag.removedAt),
                "prayer_state": flag.prayerState, "prayer_answered_on": flag.prayerAnsweredOn ?? NSNull()]
    }

    /// The same logical flag for lists, lookup and backups. Resolve before filtering removal or
    /// source location: a newer tombstone or moved source must hide an older physical copy.
    @MainActor
    static func preferredFlag(_ a: QuestionFlag, _ b: QuestionFlag) -> QuestionFlag {
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt ? a : b }
        if (a.removedAt == nil) != (b.removedAt == nil) { return a.removedAt != nil ? a : b }
        func tie(_ flag: QuestionFlag) -> String {
            let data = (try? JSONSerialization.data(withJSONObject: exportRow(flag, resolvingWords: false), options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
        return tie(a) >= tie(b) ? a : b
    }

    @MainActor
    static func resolvedFlags(_ flags: [QuestionFlag]) -> [QuestionFlag] {
        // Source tie-breaking ignores transient consensus. A resolved subset can still carry a
        // correction from another physical row, so repeated resolution/export must keep it.
        return Dictionary(grouping: flags, by: \.uid).values.compactMap { copies -> QuestionFlag? in
            guard let first = copies.first else { return nil }
            let winner = copies.dropFirst().reduce(first, preferredFlag)
            winner.resolvedCorrection = MarkLabel.correction(in: copies)
            return winner
        }.sorted { (a: QuestionFlag, b: QuestionFlag) in a.uid < b.uid }
    }

    @MainActor
    static func exportRows(_ flags: [QuestionFlag]) -> [String: Any] {
        // Import retains the archive's millisecond timestamps. Sorting by the more precise
        // in-memory dates can reverse rows after that precision is lost; order serialized
        // values instead, with the unique logical ID as the final tie-break.
        let rows = resolvedFlags(flags).map { exportRow($0) }.sorted {
            ($0["created_at"] as? String ?? "", $0["id"] as? String ?? "") < ($1["created_at"] as? String ?? "", $1["id"] as? String ?? "")
        }
        return [
            "version": 1,
            "questions": rows,
        ]
    }

    /// The questions, prayers and actions of an archive's `question_study`, by ID; those here
    /// already are left alone. A row without a purpose (an archive from before prayers) is a
    /// question; one without an outline (from before loops) shows its box.
    @MainActor
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        let have = Set(try context.fetch(FetchDescriptor<QuestionFlag>()).map(\.uid))
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
        var candidates: [QuestionFlag] = []
        let fallbackDate = Date.now
        for r in section["questions"] as? [[String: Any]] ?? [] {
            guard let uid = r["id"] as? String, !uid.isEmpty, !have.contains(uid) else { continue }
            let kind = r["kind"] as? String ?? "ink"
            let f = QuestionFlag(uid: uid, kind: kinds.contains(kind) ? kind : "ink", noteUID: r["note_id"] as? String ?? "",
                                 purpose: QuestionPurpose.from(r["purpose"] as? String))
            f.drawingUID = r["drawing_id"] as? String ?? ""
            f.leafUID = r["leaf_id"] as? String; f.pageUID = r["page_id"] as? String
            f.elementIDsJSON = r["element_ids_json"] as? String
            f.x = number(r["x"]); f.y = number(r["y"]); f.width = number(r["width"]); f.height = number(r["height"])
            f.outline = outlineText(outline(from: r["outline"] as? String ?? ""))
            f.label = r["label"] as? String ?? ""
            f.labelOrigin = r["label_origin"] as? String ?? ""
            f.labelRevision = r["label_revision"] as? String ?? ""
            f.rawLabel = r["raw_label"] as? String ?? ""
            f.labelSuggestion = r["label_suggestion"] as? String ?? ""
            f.readingVersion = (r["reading_version"] as? NSNumber)?.intValue ?? 0
            f.correctedLabel = r["corrected_label"] as? String
            f.correctionRevision = r["correction_revision"] as? String ?? ""
            f.correctionUpdatedAt = WebImport.date(r["correction_updated_at"])
            if f.kind == "ink", f.labelOrigin == "user", f.correctedLabel == nil {
                f.correctedLabel = f.label; f.correctionRevision = f.labelRevision
            }
            f.createdAt = WebImport.date(r["created_at"]) ?? fallbackDate
            f.updatedAt = WebImport.date(r["updated_at"]) ?? f.createdAt
            f.answeredAt = WebImport.date(r["answered_at"])
            f.prayerState = r["prayer_state"] as? String ?? ""
            f.prayerAnsweredOn = r["prayer_answered_on"] as? String
            f.answer = r["answer"] as? String ?? ""
            f.answerNoteUID = r["answer_note_id"] as? String
            f.removedAt = WebImport.date(r["removed_at"])
            candidates.append(f)
        }
        let resolved = resolvedFlags(candidates)
        for flag in resolved {
            // Materialize the independently resolved correction before dropping duplicate rows.
            if let correction = flag.resolvedCorrection {
                flag.correctedLabel = correction.label; flag.correctionRevision = correction.revision; flag.correctionUpdatedAt = correction.at
            }
            context.insert(flag)
        }
        return resolved.count
    }
}

/// A question or prayer as the lists show it: a place marked on a handwritten page, or a "?",
/// "Prayer:" or "Answered:" line.
struct QuestionItem: Identifiable {
    enum Kind: String { case ink, typed }
    /// The flag's uid, or a typed one's (`Questions.typedID`), recorded or not.
    var id: String
    var kind: Kind
    var purpose: QuestionPurpose = .question
    var note: Note
    /// The label, or the typed line; "" for an ink question or prayer with no words yet.
    var text: String
    /// Its record: always for ink; for a typed one only once answered from a list.
    var flag: QuestionFlag?
    /// An "Answered:" line: a prayer answered as he wrote it, with or without a record.
    var answeredLine = false
    /// Ink: the drawing and which of the note's drawings it is (from 0), and where on it (its box,
    /// and the loop drawn round it when there is one, as x, y pairs).
    var drawingUID: String?
    var drawingIndex: Int?
    var region: CGRect?
    var outline: [Double] = []
    /// Where it comes in the note's words (its line, or its drawing's place), for the note's order.
    var place: Int
    var answeredAt: Date? { flag?.answeredAt }
    var answer: String { flag?.answer ?? "" }
    var answerNoteUID: String? { flag?.answerNoteUID }
    var isAnswered: Bool { Prayers.isAnswered(flag, answeredLine: answeredLine) }
    /// When it was answered, for the order of answered ones: its record's day, or for an
    /// "Answered:" line with none, when the note's words were written.
    var answeredOn: Date? { answeredAt ?? (answeredLine ? since : nil) }
    /// When it was flagged (a typed one: when its note's words were written).
    var since: Date
    /// A joined typed prayer keeps its saved words until an explicit relink or separation.
    var sourceChanged = false
    /// What it says in a list: its words, or "A question marked on the page" for unlabelled ink.
    /// An action's answer is what was done about it.
    var title: String { text.isEmpty ? purpose.unlabelled : text }
}

extension StudyActions {
    // MARK: Reading

    func questionFlag(_ uid: String) -> QuestionFlag? {
        Questions.resolvedFlags(fetch(QuestionFlag.self, #Predicate { $0.uid == uid })).first
    }

    /// Flag duplicates resolve as whole records, even after changing purpose. Advancing an old copy while changing just
    /// one field would bring its obsolete source, answer or tombstone back into control.
    func flagForChange(_ flag: QuestionFlag) -> QuestionFlag {
        questionFlag(flag.uid) ?? flag
    }

    func advanceFlag(_ flag: QuestionFlag, at: Date = .now) {
        flag.updatedAt = max(at, flag.updatedAt.addingTimeInterval(0.001))
    }

    /// The flags on a drawing (what the drawing box opens with), in page order.
    func questionMarks(onDrawing uid: String?) -> [QuestionMark] {
        guard let uid, !uid.isEmpty else { return [] }
        return Questions.resolvedFlags(fetch(QuestionFlag.self, #Predicate { $0.kind == "ink" }))
            .filter { $0.drawingUID == uid && $0.removedAt == nil }
            .sorted { ($0.y, $0.x, $0.uid) < ($1.y, $1.x, $1.uid) }
            .map { MarkLabel.mark($0) }
    }

    /// The questions and prayers in `notes` (every live note when nil), typed and ink, each note's
    /// in the order they come in its words and pages. `answered`: only answered (true), only open
    /// (false), or both. `purpose`: only questions, only prayers, or both (nil).
    func questions(in notes: [Note]? = nil, answered: Bool? = nil, purpose: QuestionPurpose? = nil,
                   flags suppliedFlags: [QuestionFlag]? = nil,
                   words suppliedWords: [String: (body: String, written: Date, heads: Int)]? = nil) -> [QuestionItem] {
        let all = notes ?? fetch(Note.self, #Predicate { $0.deletedAt == nil })
        let live = all.filter { $0.deletedAt == nil }
        let words = suppliedWords ?? (notes == nil || live.count > 8 ? currentWords() : [:])
        func body(_ n: Note) -> String { words[n.uid]?.body ?? self.body(n) }
        func written(_ n: Note) -> Date { words[n.uid]?.written ?? current(n)?.createdAt ?? n.createdAt }
        let everyFlag = suppliedFlags ?? Questions.resolvedFlags(fetch(QuestionFlag.self))
        let flags = everyFlag.filter { $0.removedAt == nil }
        let byUID = Dictionary(everyFlag.filter { $0.removedAt == nil || $0.purposeKind == .prayer }.map { ($0.uid, $0) }, uniquingKeysWith: Questions.preferredFlag)
        // An explicit relink can change a typed prayer's note/label while keeping its canonical
        // uid. Ordinary note edits never change these saved source words, so history cannot drift.
        let typedPrayers = Dictionary(byUID.values.filter { $0.kind == "typed" && $0.purposeKind == .prayer }.map {
            (Questions.typedID(note: $0.noteUID, text: $0.label, purpose: .prayer), $0)
        }, uniquingKeysWith: Questions.preferredFlag)
        var inkByNote: [String: [QuestionFlag]] = [:]
        var unplaced: [QuestionFlag] = []
        for f in flags where f.kind == "ink" && (purpose == nil || f.purposeKind == purpose) {
            if f.noteUID.isEmpty { unplaced.append(f) } else { inkByNote[f.noteUID, default: []].append(f) }
        }
        var items: [QuestionItem] = []
        // Page order only — never decode every PencilKit stroke on the leaf just for `firstIndex`!
        var pageUIDsByLeaf: [String: [String]] = [:]
        func pageUIDs(_ leaf: WritingLeaf) -> [String] {
            if let known = pageUIDsByLeaf[leaf.uid] { return known }
            let read = leafPageUIDs(leaf, pieces: piecesFor(leaf.uid)); pageUIDsByLeaf[leaf.uid] = read; return read
        }
        // A leaf and its pieces fetched once per call too, not once per ink flag on it (lane
        // speed-audit-3: a fetch per flag was most of Today's scan).
        var leafByUID: [String: WritingLeaf?] = [:], piecesByPlace: [String: [WritingPiece]] = [:]
        func leafFor(_ uid: String) -> WritingLeaf? {
            if let known = leafByUID[uid] { return known }
            let found = leaf(uid); leafByUID[uid] = found; return found
        }
        func piecesFor(_ uid: String) -> [WritingPiece] {
            if let known = piecesByPlace[uid] { return known }
            let found = writingPieces(place: uid); piecesByPlace[uid] = found; return found
        }
        for n in live {
            let text = body(n)
            let ns = text as NSString
            // Typed: each "?", "Prayer:" or "Answered:" line, at its place in the words.
            var offset = 0
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                if let typed = Questions.typedLine(line), purpose == nil || typed.purpose == purpose {
                    let sourceID = Questions.typedID(note: n.uid, text: typed.text, purpose: typed.purpose)
                    let flag = typed.purpose == .prayer ? typedPrayers[sourceID] : byUID[sourceID]
                    // A former source still containing the old line doesn't make a second prayer
                    // under the relocated canonical uid. Its writing stays in the note/history.
                    let relocated = typed.purpose == .prayer && byUID[sourceID].map {
                        $0.noteUID != n.uid || Questions.fold($0.label) != Questions.fold(typed.text)
                    } == true
                    if typed.purpose == .prayer, flag?.removedAt != nil || relocated { offset += (String(line) as NSString).length + 1; continue }
                    let id = flag?.uid ?? sourceID
                    items.append(QuestionItem(id: id, kind: .typed, purpose: typed.purpose, note: n, text: typed.text, flag: flag,
                                              answeredLine: typed.answered, place: offset, since: written(n)))
                }
                offset += (String(line) as NSString).length + 1
            }
            // Ink: flags on a drawing the note's words hold now, at that drawing's place.
            let drawings = DrawingFormat.references(in: text)
            let mine = (inkByNote[n.uid] ?? []) + unplaced.filter { drawings.contains($0.drawingUID) }
            for f in mine.sorted(by: { ($0.y, $0.x, $0.uid) < ($1.y, $1.x, $1.uid) }) {
                if let uid = f.leafUID, let leaf = leafFor(uid), f.removedAt == nil, noteHandwritingMoved(n) {
                    guard leaf.removedAt == nil else { continue }
                    let index = pageUIDs(leaf).firstIndex(of: f.pageUID ?? "") ?? 0
                    items.append(QuestionItem(id: f.uid, kind: .ink, purpose: f.purposeKind, note: n, text: f.wordLabel, flag: f,
                        drawingUID: f.drawingUID, drawingIndex: index, region: leafFlagRegion(f, leaf: leaf, pieces: piecesFor(uid)), outline: [],
                        place: offset + index, since: f.createdAt))
                    continue
                }
                guard let index = drawings.firstIndex(of: f.drawingUID) else { continue }
                let at = ns.range(of: "drawing:" + f.drawingUID).location
                items.append(QuestionItem(id: f.uid, kind: .ink, purpose: f.purposeKind, note: n, text: f.wordLabel, flag: f,
                                          drawingUID: f.drawingUID, drawingIndex: index, region: f.region, outline: f.loop,
                                          place: at == NSNotFound ? offset : at, since: f.createdAt))
            }
        }
        if notes == nil {
            for f in unplaced where f.leafUID != nil {
                guard let uid = f.leafUID, let leaf = leafFor(uid), leaf.noteUID == nil, leaf.removedAt == nil else { continue }
                // An unsaved display value supplies Today its existing anchor interface; no Note
                // is inserted, copied or synced for a standalone leaf.
                let display = Note(uid: "", anchor: leaf.anchor); display.title = leaf.title
                items.append(QuestionItem(id: f.uid, kind: .ink, purpose: f.purposeKind, note: display, text: f.wordLabel, flag: f,
                    drawingUID: nil, drawingIndex: 0, region: leafFlagRegion(f, leaf: leaf, pieces: piecesFor(uid)), place: 0, since: f.createdAt))
            }
        }
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
            .filter { answered == nil || $0.isAnswered == answered }
    }

    /// One note's questions and prayers (or one of them), in the order they come in it.
    func questions(of note: Note, answered: Bool? = nil, purpose: QuestionPurpose? = nil) -> [QuestionItem] {
        questions(in: [note], answered: answered, purpose: purpose)
            .sorted { ($0.place, $0.region?.minY ?? 0, $0.region?.minX ?? 0) < ($1.place, $1.region?.minY ?? 0, $1.region?.minX ?? 0) }
    }

    /// A sermon's questions and prayers (idea 34; or one of them): its notes' in the sermon's
    /// order, part by part, each note's in its own order.
    func questions(of sermon: SermonSession, answered: Bool? = nil, purpose: QuestionPurpose? = nil) -> [QuestionItem] {
        let notes = items(in: sermon).map(\.note)
        guard !notes.isEmpty else { return [] }
        let flags = Questions.resolvedFlags(fetch(QuestionFlag.self))
        let words = notes.count > 8 ? currentWords() : nil
        return notes.flatMap { note in
            questions(in: [note], answered: answered, purpose: purpose, flags: flags, words: words)
                .sorted { ($0.place, $0.region?.minY ?? 0, $0.region?.minX ?? 0) < ($1.place, $1.region?.minY ?? 0, $1.region?.minX ?? 0) }
        }
    }

    /// Every question in the study (or every prayer), the open ones first (newest first), then the
    /// answered ones (latest answered first): Today's lists (idea 60).
    func allQuestions(purpose: QuestionPurpose = .question) -> [QuestionItem] {
        let all = questions(purpose: purpose)
        return all.filter { !$0.isAnswered }.sorted { ($0.since, $0.id) > ($1.since, $1.id) }
            + all.filter(\.isAnswered).sorted { ($0.answeredOn ?? .distantPast, $0.id) > ($1.answeredOn ?? .distantPast, $1.id) }
    }

    /// Every action, typed and marked by hand, the ones to do first, then the done ones.
    func allActions() -> [QuestionItem] { allQuestions(purpose: .action) }

    /// The question or prayer with this id (a flag's uid, or a typed one's id), if it's in a live note.
    func question(_ id: String) -> QuestionItem? {
        if let f = questionFlag(id), f.kind == "ink" || (f.kind == "typed" && f.purposeKind == .prayer) {
            let note = f.noteUID.isEmpty ? nil : self.note(f.noteUID)
            if let note { return questions(in: [note]).first { $0.id == id } }
            return questions().first { $0.id == id }
        }
        let parts = id.split(separator: "/", maxSplits: 2)
        guard parts.count == 3, parts[0] == "typed", let note = note(String(parts[1])) else { return nil }
        return questions(in: [note]).first { $0.id == id }
    }

    // MARK: Changes

    func checkedLabel(_ text: String, _ purpose: QuestionPurpose = .question) throws -> String {
        let t = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard t.count <= Questions.labelLimit else { throw Problem.message("Keep a \(purpose.noun)'s words to \(Questions.labelLimit) characters") }
        return t
    }

    /// Flags a question, a prayer or an action on a note's drawing (Claude's `flagQuestion`; the
    /// drawing box saves its own with `recordQuestions`): a region, or a loop drawn round the
    /// writing (`outline`, x, y pairs: its box is then the region).
    @discardableResult
    func flagQuestion(on note: Note, drawing: String, region: CGRect, label: String = "", purpose: QuestionPurpose = .question,
                      outline: [Double] = []) throws -> QuestionFlag {
        try requireHistoryNow()

        guard note.deletedAt == nil else { throw Problem.message("The note is in Trash. Restore it first.") }
        guard DrawingFormat.references(in: body(note)).contains(drawing), let data = self.drawing(drawing) else {
            throw Problem.message("That drawing isn't in the note")
        }
        guard questionMarks(onDrawing: drawing).count < Questions.mostPerDrawing else {
            throw Problem.message("A page holds up to \(Questions.mostPerDrawing) questions, prayers and actions")
        }
        let flag = QuestionFlag(noteUID: note.uid, purpose: purpose)
        flag.drawingUID = drawing
        let page = CGSize(width: data.width, height: data.height)
        let loop = Questions.keptOnPage(Questions.points(outline), page: page)
        flag.region = Questions.clamped(loop.isEmpty ? region : Questions.bounds(loop), page: page)
        flag.outline = Questions.outlineText(Questions.flat(loop))
        flag.label = try checkedLabel(label, purpose)
        if !flag.label.isEmpty {
            flag.labelOrigin = "user"; flag.labelRevision = UUID().uuidString
            flag.correctedLabel = flag.label; flag.correctionRevision = flag.labelRevision
            flag.correctionUpdatedAt = flag.updatedAt
        }
        context.insert(flag)
        log("\(purpose.noun)-flagged", flag.uid, note.anchor.reference)
        try context.save()
        return flag
    }

    /// The ops route for moved and leaf-only notes. The pointers refer to live writing;
    /// held/unmoved notes continue through flagQuestion(on:drawing:...).
    @discardableResult
    func flagQuestion(on note: Note, leaf: WritingLeaf, page: String, region: CGRect, label: String = "",
                      purpose: QuestionPurpose = .question, outline: [Double] = []) throws -> QuestionFlag {
        guard note.deletedAt == nil else { throw Problem.message("The note is in Trash. Restore it first.") }
        guard leaf.noteUID == note.uid, leaf.removedAt == nil, noteHandwritingMoved(note),
              let data = notePages(note).first(where: { $0.0 == page })?.1 else {
            throw Problem.message("That leaf page isn't in the note")
        }
        let marks = leafQuestionMarks(leaf, page: page)
        guard marks.count < Questions.mostPerDrawing else {
            throw Problem.message("A page holds up to \(Questions.mostPerDrawing) questions, prayers and actions")
        }
        let flag = QuestionFlag(noteUID: note.uid, purpose: purpose)
        flag.leafUID = leaf.uid; flag.pageUID = page
        let size = CGSize(width: data.width, height: data.height)
        let loop = Questions.keptOnPage(Questions.points(outline), page: size)
        flag.region = Questions.clamped(loop.isEmpty ? region : Questions.bounds(loop), page: size)
        flag.outline = Questions.outlineText(Questions.flat(loop))
        flag.elementIDsJSON = WritingRule.json(leafElements(leaf, page: page).filter { WritingLeaves.bounds($0)?.intersects(flag.region) == true }.map(\.id))
        flag.label = try checkedLabel(label, purpose)
        if !flag.label.isEmpty {
            flag.labelOrigin = "user"; flag.labelRevision = UUID().uuidString
            flag.correctedLabel = flag.label; flag.correctionRevision = flag.labelRevision
            flag.correctionUpdatedAt = flag.updatedAt
        }
        context.insert(flag)
        log("\(purpose.noun)-flagged", flag.uid, note.anchor.reference)
        try context.save()
        return flag
    }

    /// Words for an ink question or prayer ("" takes them off).
    func label(_ flag: QuestionFlag, _ text: String, at: Date = .now, saving: Bool = true) throws {
        try requireHistoryNow()

        let flag = flagForChange(flag)
        let purpose = flag.purposeKind
        guard flag.kind == "ink" || (flag.kind == "request" && purpose == .prayer) else { throw Problem.message("A typed \(purpose.noun)'s words are its line in the note: change them there") }
        let label = try checkedLabel(text, purpose)
        flag.label = label
        flag.labelOrigin = "user"
        flag.labelRevision = UUID().uuidString
        if flag.kind == "ink" {
            let previous = flag.resolvedCorrection?.at ?? flag.correctionUpdatedAt ?? .distantPast
            let when = max(at, previous.addingTimeInterval(0.001))
            flag.correctedLabel = label; flag.correctionRevision = flag.labelRevision; flag.correctionUpdatedAt = when
            flag.resolvedCorrection = .init(label: label, revision: flag.labelRevision, at: when)
        }
        flag.labelSuggestion = ""
        advanceFlag(flag, at: at)
        log("\(purpose.noun)-labelled", flag.uid, flag.label)
        if saving { try context.save() }
    }

    /// Answers a question or a prayer (and marks it answered), keeping it: `text` is the answer's
    /// words (nil leaves them as they are), `noteUID` a note that answers it (.some(nil) clears).
    /// A typed one gets its record here, the first time; its line stays as he wrote it.
    @discardableResult
    func answer(_ item: QuestionItem, text: String? = nil, noteUID: String?? = nil) throws -> QuestionFlag {
        try requireHistoryNow()

        if item.purpose == .prayer { return try answer(PrayerItem(item), text: text, noteUID: noteUID) }
        try checkAnswer(text: text, noteUID: noteUID)
        let flag = item.flag ?? questionFlag(item.id) ?? {
            let f = QuestionFlag(uid: item.id, kind: "typed", noteUID: item.note.uid, purpose: item.purpose)
            f.label = item.text
            context.insert(f)
            return f
        }()
        return try answer(flag, text: text, noteUID: noteUID, title: item.title)
    }

    /// Validation happens before materializing a typed flag, so a refused answer leaves no row.
    func checkAnswer(text: String?, noteUID: String??) throws {
        if let text, text.trimmingCharacters(in: .whitespacesAndNewlines).count > Questions.answerLimit {
            throw Problem.message("Keep an answer to \(Questions.answerLimit) characters")
        }
        if let noteUID, let uid = noteUID, note(uid) == nil { throw Problem.message("No note with the ID “\(uid)”") }
    }

    /// Shared flag mutation for questions, actions, and every source of prayer. Date-only imports
    /// can pass `at: nil` with `on`; undated monuments pass neither, without inventing a date.
    @discardableResult
    func answer(_ flag: QuestionFlag, text: String? = nil, noteUID: String?? = nil, title: String? = nil,
                on: String?? = nil, at: Date? = .now) throws -> QuestionFlag {
        try requireHistoryNow()

        if try flag.purposeKind == .prayer || carriesPrayerHistory(flag.uid) {
            return try recordPrayerAnswer(flag, text: text, noteUID: noteUID, on: on, at: at)
        }
        let flag = flagForChange(flag)
        try checkAnswer(text: text, noteUID: noteUID)
        if flag.purposeKind == .prayer, flag.removedAt != nil || prayerDetails(flag.uid)?.removedAt != nil {
            throw Problem.message("Restore the prayer before answering it")
        }
        if let on, let day = on { try Self.checkPrayerDay(day) }
        if let text { flag.answer = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let noteUID { flag.answerNoteUID = noteUID }
        flag.removedAt = nil
        if flag.purposeKind == .prayer {
            flag.prayerState = "answered"
            if let on { flag.prayerAnsweredOn = on }
        }
        if flag.answeredAt == nil { flag.answeredAt = at }
        advanceFlag(flag)
        log("\(flag.purposeKind.noun)-answered", flag.uid, String((flag.answer.isEmpty ? title ?? flag.label : flag.answer).prefix(80)))
        try context.save()
        return flag
    }

    /// Open again; the answer's words stay with it. Clear both prayer answer markers.
    func reopen(_ flag: QuestionFlag) throws {
        try requireHistoryNow()

        if try flag.purposeKind == .prayer || carriesPrayerHistory(flag.uid) { try reopenPrayerFlag(flag); return }
        let flag = flagForChange(flag)
        flag.answeredAt = nil
        flag.prayerState = "active"
        flag.prayerAnsweredOn = nil
        advanceFlag(flag)
        log("\(flag.purposeKind.noun)-reopened", flag.uid, flag.label)
        try context.save()
    }

    /// Switches a mark on handwriting between question, prayer and action (picked wrong, or
    /// thought better of): the same flag, so its uid, its words, its answer or answered state and
    /// its place on the page stay; only what it is changes, and the history says what it was.
    /// Reversible the same way (changing it back is another entry). A typed one's line says what it
    /// is, so its line is what changes (`typedRule`). False when it's that kind already.
    @discardableResult
    func changeKind(_ flag: QuestionFlag, to purpose: QuestionPurpose, saving: Bool = true) throws -> Bool {
        try requireHistoryNow()
        let flag = flagForChange(flag)
        let was = flag.purposeKind
        guard flag.kind == "ink" else { throw Problem.message(was.typedRule(to: purpose)) }
        guard flag.removedAt == nil else { throw Problem.message("The \(was.noun) is off the page: put it back first") }
        guard was != purpose else { return false }
        flag.purpose = purpose.rawValue
        advanceFlag(flag)
        log("\(was.noun)-changed-to-\(purpose.noun)", flag.uid, flag.label)
        if saving { try context.save() }
        return true
    }

    /// Takes an ink flag off the page (restorable), or puts it back.
    func unflag(_ flag: QuestionFlag, restore: Bool = false, saving: Bool = true) throws {
        try requireHistoryNow()
        let flag = flagForChange(flag)
        let noun = flag.purposeKind.noun
        if flag.purposeKind == .prayer {
            try removePrayer(PrayerItem(flag: flag, details: prayerDetails(flag.uid)), restore: restore)
            return
        }
        guard flag.kind == "ink" else { throw Problem.message("A typed \(noun) is a line in the note: change or remove the line there") }
        flag.removedAt = restore ? nil : .now
        advanceFlag(flag)
        log(restore ? "\(noun)-restored" : "\(noun)-unflagged", flag.uid, flag.label)
        if saving { try context.save() }
    }

    /// After the drawing box saved a drawing (Save, or Save and close): the page's questions and
    /// prayers now mark the new drawing. New ones are made and moved ones changed; those the box
    /// opened with (`baseline`) and took off the page are unflagged, restorably; flags made on the
    /// old drawing elsewhere meanwhile (another device, Claude) carry over to the new one as they
    /// are. Words and answers are never changed here: they may have been written elsewhere since
    /// the box opened (words read from the ink after a Save go in by AppModel.questionWordsRead).
    /// What each is changes only where the box changed it (its kind differs from the `baseline`'s:
    /// Change to Prayer on its badge), so a change made elsewhere meanwhile stays. `marks` nil (no
    /// box: a drawing saved by code) carries every flag over unchanged.
    /// Validate every pending correction before any drawing, note, flag or recovery mutation.
    func checkQuestionSave(_ marks: [QuestionMark]?, baseline: [QuestionMark]?, requiringComparison: Set<String> = []) throws {
        let opened = Dictionary((baseline ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for mark in marks ?? [] {
            guard !requiringComparison.contains(mark.id) else {
                throw Problem.message("This recovery copy predates word protection. Compare this mark’s saved words in Correct words before saving; your draft is kept.")
            }
            guard mark.labelOrigin == "user", let before = opened[mark.id], mark.labelRevision != before.labelRevision else { continue }
            guard let flag = questionFlag(mark.id), flag.kind == "ink", flag.removedAt == nil else {
                throw Problem.message("The corrected mark is no longer on the saved page. Your words and recovery copy are kept.")
            }
            if flag.wordLabel == mark.label, flag.wordOrigin == "user" { continue }
            guard flag.wordLabel == before.label, flag.wordOrigin == before.labelOrigin, flag.wordRevision == before.labelRevision else {
                throw Problem.message("The mark's words changed elsewhere. Your correction and recovery copy are kept; compare the newer words before saving.")
            }
            _ = try checkedLabel(mark.label, mark.purpose)
        }
    }

    /// The ink flags on a page that moved to another note (the drawing box's Save as a New Note,
    /// lane S2 step 2) name that note, so its lists show them (`recordQuestions` names a note only
    /// for a flag that had none).
    func moveInkFlags(onDrawing drawing: String, toNote noteUID: String) throws {
        try requireHistoryNow()

        var moved = false
        for f in Questions.resolvedFlags(fetch(QuestionFlag.self, #Predicate { $0.kind == "ink" })) where f.drawingUID == drawing && f.noteUID != noteUID {
            f.noteUID = noteUID
            advanceFlag(f)
            moved = true
        }
        if moved { try context.save() }
    }

    func recordQuestions(_ marks: [QuestionMark]?, baseline: [QuestionMark]? = nil, noteUID: String?, drawing: String,
                         replacing: String?) throws {
        try requireHistoryNow()

        try checkQuestionSave(marks, baseline: baseline)
        let resolved = Questions.resolvedFlags(fetch(QuestionFlag.self))
        let old = replacing.map { uid in resolved.filter { $0.drawingUID == uid && $0.kind == "ink" } } ?? []
        guard !(marks ?? []).isEmpty || !old.isEmpty else { return }
        let kept = Set((marks ?? []).map(\.id)), opened = Set((baseline ?? []).map(\.id))
        let openedAs = Dictionary((baseline ?? []).map { ($0.id, $0.purpose) }, uniquingKeysWith: { a, _ in a })
        let openedMarks = Dictionary((baseline ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let note = noteUID.flatMap { $0.isEmpty ? nil : $0 }
        func move(_ f: QuestionFlag, to mark: QuestionMark?) {
            f.drawingUID = drawing
            if let mark {
                f.region = mark.rect
                let loop = Questions.outlineText(mark.outline)
                if f.outline != loop { f.outline = loop }
            }
            if let note, f.noteUID.isEmpty { f.noteUID = note }
            advanceFlag(f)
        }
        for f in old where f.removedAt == nil && !kept.contains(f.uid) {
            if marks != nil && opened.contains(f.uid) {
                if f.purposeKind != .prayer || prayerDetails(f.uid) == nil { f.removedAt = .now }
                advanceFlag(f)
                log("\(f.purposeKind.noun)-unflagged", f.uid, f.label)
            } else {
                move(f, to: nil)
            }
        }
        for m in (marks ?? []).prefix(Questions.mostPerDrawing) {
            if let f = questionFlag(m.id) {
                if m.labelOrigin == "user", let before = openedMarks[m.id], m.labelRevision != before.labelRevision,
                   f.wordLabel != m.label || f.wordOrigin != "user" {
                    try label(f, m.label, saving: false)
                }
                f.removedAt = nil
                move(f, to: m)
                // Changed in the box since it opened (or since its last Save): what it is now.
                if let was = openedAs[m.id], was != m.purpose, f.purposeKind != m.purpose {
                    let before = f.purposeKind
                    f.purpose = m.purpose.rawValue
                    log("\(before.noun)-changed-to-\(m.purpose.noun)", f.uid, f.label)
                }
            } else {
                let made = QuestionFlag(uid: m.id, noteUID: note ?? "", purpose: m.purpose)
                made.drawingUID = drawing
                made.region = m.rect
                made.outline = Questions.outlineText(m.outline)
                made.label = (try? checkedLabel(m.label, m.purpose)) ?? ""
                made.labelOrigin = m.labelOrigin
                made.labelRevision = m.labelRevision
                made.rawLabel = m.rawLabel
                made.labelSuggestion = m.labelSuggestion
                made.readingVersion = m.readingVersion
                if m.labelOrigin == "user" {
                    made.correctedLabel = m.label; made.correctionRevision = m.labelRevision; made.correctionUpdatedAt = made.updatedAt
                }
                context.insert(made)
                log("\(m.purpose.noun)-flagged", made.uid, note.flatMap { self.note($0)?.anchor.reference } ?? "")
            }
        }
        try context.save()
    }
}

// MARK: The window's side

extension AppModel {
    /// After the drawing box saved its drawing (Save, or Save and close): the page's questions and
    /// prayers go into the study with it, on the note (once saved) and the new drawing.
    func questionsSaved(_ drawing: String, replacing: String?, marks: [QuestionMark]?, baseline: [QuestionMark]?) throws {
        try actions.recordQuestions(marks, baseline: baseline, noteUID: editing?.noteUID, drawing: drawing, replacing: replacing)
    }

    /// The words read from the ink a flag marks (DrawingController.readWords) came after it was
    /// saved, or after the box closed: they become its words, unless it has some by now.
    func questionWordsRead(_ id: String, _ words: String) {
        guard let flag = actions.questionFlag(id), flag.kind == "ink", flag.label.isEmpty, !words.isEmpty else { return }
        _ = save { try actions.recordReading(.init(raw: words, text: words), for: id) }
    }

    /// Opens a question or prayer where it was written: its note, and for one marked on
    /// handwriting, the drawing box on that page with it in view.
    func openQuestion(_ item: QuestionItem) {
        if item.kind == .ink, !historyReturnToNow() { return }
        showingToday = false
        if let uid = item.flag?.leafUID, let leaf = actions.leaf(uid) {
            if let note = leaf.noteUID.flatMap(actions.note), !actions.noteHandwritingMoved(note) { openNoteLeaf(note, drawingUID: item.drawingUID); return }
            openLeaf(leaf, page: item.flag?.pageUID, focus: item.flag.flatMap(actions.leafFlagRegion))
            return
        }
        reveal(item.note)
        guard item.kind == .ink, let uid = item.drawingUID, editing?.noteUID == item.note.uid, drawing == nil else { return }
        drawing = DrawingRequest(replacing: uid, initial: actions.drawing(uid), focus: item.region)
    }

    /// Answers a question or prayer (and marks it answered); `text` nil marks it answered as it is.
    @discardableResult
    func answerQuestion(_ item: QuestionItem, text: String? = nil) -> Bool {
        save {
            try actions.answer(item, text: text)
            message = "\(item.purpose.answeredWord): the \(item.purpose.noun) stays, marked \(item.purpose.answeredWord.lowercased())"
        }
    }

    func reopenQuestion(_ item: QuestionItem) {
        guard let flag = item.flag else { return }
        _ = save { try actions.reopen(flag) }
    }

    /// Change to Prayer (or Question, or Action) from a list: the same mark, now that kind, in its
    /// list. A typed one says its line is what changes (`typedRule`).
    @discardableResult
    func changeQuestionKind(_ item: QuestionItem, to purpose: QuestionPurpose) -> Bool {
        guard item.kind == .ink, let flag = item.flag else {
            problem = item.purpose.typedRule(to: purpose)
            return false
        }
        let was = item.purpose
        let done = save {
            guard try actions.changeKind(flag, to: purpose) else { return }
            questionKindChanged(flag.uid, from: was, to: purpose)
            message = "Now \(purpose == .action ? "an" : "a") \(purpose.noun): \(was.changeTitle) puts it back"
        }
        return done
    }

    /// A mark's kind changed in the study (a list, Claude) while the drawing box may have its page
    /// open: the box's copy follows, and its baseline too, so the box doesn't count it a change of
    /// its own (or undo it at its next Save). A mark the box changed itself since is left as the box has it.
    func questionKindChanged(_ id: String, from was: QuestionPurpose, to purpose: QuestionPurpose) {
        guard let box = activeDrawing else { return }
        if let i = box.questions.firstIndex(where: { $0.id == id }), box.questions[i].purpose == was { box.questions[i].purpose = purpose }
        if let i = box.questionsBaseline.firstIndex(where: { $0.id == id }), box.questionsBaseline[i].purpose == was {
            box.questionsBaseline[i].purpose = purpose
        }
    }
}

// MARK: Flags on leaf pages (N3)
extension StudyActions {
    func moveLeafFlags(_ note: Note, replay: LeafMigration.Replay, leaf: WritingLeaf, saving: Bool = true) throws {
        let drawings = Dictionary(replay.pagesByRevision.values.flatMap { $0 }.map { ($0.drawingUID, $0) }, uniquingKeysWith: { a, _ in a })
        for flag in Questions.resolvedFlags(fetch(QuestionFlag.self)) where flag.kind == "ink" && !flag.drawingUID.isEmpty {
            guard flag.noteUID == note.uid || flag.noteUID.isEmpty, let page = drawings[flag.drawingUID] else { continue }
            let ids = LeafMigration.elements(page.drawing, note: note.uid, root: page.root)
                .filter { WritingLeaves.bounds($0)?.intersects(flag.region) == true }.map(\.id)
            // The legacy region stays in legacy coordinates. N3 moves follow these ids at read time;
            // only a changed legacy region/drawing recomputes them.
            if flag.leafUID != leaf.uid { flag.leafUID = leaf.uid }
            let pageUID = handwritingPageUID(note, root: page.root)
            if flag.pageUID != pageUID { flag.pageUID = pageUID }
            let encoded = WritingRule.json(ids)
            if flag.elementIDsJSON != encoded { flag.elementIDsJSON = encoded }
        }
        if saving, context.hasChanges { try context.save() }
    }

    func leafFlagRegion(_ flag: QuestionFlag) -> CGRect? {
        guard let uid = flag.leafUID, let leaf = leaf(uid) else { return flag.region }
        return leafFlagRegion(flag, leaf: leaf, pieces: writingPieces(place: uid))
    }

    /// With the page's reads shared by every mark on it (`questionLeases(onLeaf:page:)`).
    func leafFlagRegion(_ flag: QuestionFlag, _ reads: LeafPageReads) -> CGRect? {
        // The elements only when a region is worked out (not for one kept in the cache), as each mark read them.
        leafFlagRegion(flag, leaf: reads.leaf, pieces: reads.pieces, elements: flag.pageUID == reads.page ? reads.elements : nil,
                       bounds: reads.bounds)
    }

    /// With the leaf and its pieces fetched by the caller (once per leaf for a scan of every flag), and the
    /// flag's page's elements and a kept reading of each element's bounds when the caller has them.
    func leafFlagRegion(_ flag: QuestionFlag, leaf: WritingLeaf, pieces: [WritingPiece], elements: @autoclosure () -> [WritingElement]? = nil,
                        bounds: (WritingElement) -> CGRect? = WritingLeaves.bounds) -> CGRect? {
        guard let page = flag.pageUID else { return flag.region }
        // Kept with the leaf cache (dropped or patched with it at a save of the writing); unsaved
        // edits are read fresh (lane speed-audit-5).
        let cache = LeafMigrationCache.of(context), cacheable = !context.hasChanges
        let key = [flag.uid, page, flag.elementIDsJSON ?? "", leaf.uid].joined(separator: "|")
        if cacheable, let known = cache.flagRegions[key] { return known }
        ReaderWork.count("flagRegionsWorkedOut")
        let region = workedOutFlagRegion(flag, page: page, leaf: leaf, pieces: pieces, elements: elements, bounds: bounds)
        if cacheable { cache.flagRegions[key] = .some(region) }  // a nil region kept too, not the key removed
        return region
    }

    private func workedOutFlagRegion(_ flag: QuestionFlag, page: String, leaf: WritingLeaf, pieces: [WritingPiece], elements: () -> [WritingElement]?,
                                     bounds: (WritingElement) -> CGRect?) -> CGRect? {
        var ids = Set((flag.elementIDsJSON.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }) ?? [])
        var grew = true
        while grew {
            grew = false
            for piece in pieces { for (new, old) in piece.replaces where !ids.contains(new) && !ids.isDisjoint(with: old) {
                ids.insert(new); grew = true
            } }
        }
        return (elements() ?? leafElements(leaf, page: page, pieces: pieces)).filter { ids.contains($0.id) }.compactMap(bounds)
            .reduce(nil) { box, next in box.map { $0.union(next) } ?? next }
    }

    /// Keep the stored loop, but place it with the elements it originally surrounded. The
    /// original element bounds make an unmoved loop an identity transform (including padding).
    func resolvedMark(_ flag: QuestionFlag) -> QuestionMark {
        guard let uid = flag.leafUID, let region = leafFlagRegion(flag) else { return MarkLabel.mark(flag) }
        return placedMark(flag, region: region, pieces: writingPieces(place: uid))
    }

    /// With the page's reads shared by every mark on it; `reads` is the flag's own leaf and page.
    func resolvedMark(_ flag: QuestionFlag, _ reads: LeafPageReads) -> QuestionMark {
        guard flag.leafUID != nil, let region = leafFlagRegion(flag, reads) else { return MarkLabel.mark(flag) }
        return placedMark(flag, region: region, pieces: reads.pieces, bounds: reads.bounds)
    }

    private func placedMark(_ flag: QuestionFlag, region: CGRect, pieces: [WritingPiece],
                            bounds: (WritingElement) -> CGRect? = WritingLeaves.bounds) -> QuestionMark {
        var mark = MarkLabel.mark(flag)
        let originalIDs = Set((flag.elementIDsJSON.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }) ?? [])
        let original = pieces.flatMap(\.elementList).filter { originalIDs.contains($0.id) }
            .compactMap(bounds).reduce(nil as CGRect?) { box, next in box.map { $0.union(next) } ?? next }
        if let original, original.width > 0, original.height > 0 {
            mark.outline = Questions.flat(Questions.points(mark.outline).map { p in
                CGPoint(x: region.minX + (p.x - original.minX) * region.width / original.width,
                        y: region.minY + (p.y - original.minY) * region.height / original.height)
            })
        } else { mark.outline = [] }
        mark.x = region.minX; mark.y = region.minY; mark.width = region.width; mark.height = region.height
        return mark
    }
}

/// One leaf page's reads, shared by the leases of every mark on it: the note and its check at once, the
/// pieces and the page's elements when first asked for (lane leases-speed). The pieces are
/// `writingPieces(place:)`'s own (missing drawing files left out), and the elements `leafElements` given them.
@MainActor final class LeafPageReads {
    let leaf: WritingLeaf, page: String
    let note: Note?
    let moved: Bool  // the note's handwriting is in the writing pieces (a leaf with no note row yet, or none, counts)
    private let actions: StudyActions  // a value holding the context, so no cycle
    init(_ actions: StudyActions, leaf: WritingLeaf, page: String) {
        self.actions = actions; self.leaf = leaf; self.page = page
        note = leaf.noteUID.flatMap(actions.note)
        moved = note.map { actions.noteHandwritingMoved($0) } ?? true
    }
    lazy var pieces: [WritingPiece] = actions.writingPieces(place: leaf.uid)
    lazy var elements: [WritingElement] = actions.leafElements(leaf, page: page, pieces: pieces)

    /// `WritingLeaves.bounds`, kept for this call by the element's kind and body (what it is worked out from), so a
    /// mark's region and its placing decode each stroke once, not twice: 645 strokes under his sermon page's 4
    /// marks, 11 ms of a save's 25 for the marks (2026-12-07).
    func bounds(_ element: WritingElement) -> CGRect? {
        let key = BoundsKey(kind: element.kind, body: element.body)
        if let known = boundsKept[key] { return known }
        let found = WritingLeaves.bounds(element)
        boundsKept[key] = .some(found)
        return found
    }
    private struct BoundsKey: Hashable { let kind: String, body: String }
    private var boundsKept: [BoundsKey: CGRect?] = [:]
}

extension StudyActions {
    /// Start the prayer boundary BEFORE staging leaf writing when a saved prayer is taken off.
    /// Its pending-edit guard must never be bypassed or met halfway through the page save.
    /// Keeping the same marks needs no prayer metadata scan on each writing save.
    func withLeafQuestionSave<T>(marks: [QuestionMark], baseline: [QuestionMark], _ change: () throws -> T) throws -> T {
        let kept = Set(marks.map(\.id))
        let removesPrayer = baseline.contains { !kept.contains($0.id) && questionFlag($0.id)?.purposeKind == .prayer }
        if removesPrayer { return try prayerTransaction(change) }
        return try change()
    }

    func leafQuestionMarks(_ leaf: WritingLeaf, page: String) -> [QuestionMark] {
        Questions.resolvedFlags(fetch(QuestionFlag.self)).filter { $0.leafUID == leaf.uid && $0.pageUID == page && $0.removedAt == nil }
            .filter { leafFlagRegion($0) != nil }.map(resolvedMark)
    }
    /// The note a leaf page's marks belong to: the leaf's own, or, for a sermon page moved into its
    /// sermon's scroll (a leaf of the sermon, no note's), the note the page's moved writing came from.
    /// Without it a question flagged there was kept with no note, and its page never listed it.
    /// Only a note in the study (not in Trash), and a kept-aside or continuation page follows the
    /// page it came from (`SermonScrollKeep.writtenOn`, the geometry's `continuationOf`).
    func leafPageNoteUID(_ leaf: WritingLeaf, page: String) -> String? {
        if let note = leaf.noteUID, !note.isEmpty { return note }
        let place = leaf.uid
        let pieces = fetch(WritingPiece.self, #Predicate { $0.placeUID == place }).sorted { $0.createdAt < $1.createdAt }
        var next: String? = page, seen = Set<String>()
        while let here = next, seen.insert(here).inserted {
            let mine = pieces.filter { $0.pageUID == here }
            if let owner = mine.compactMap(\.noteUID).first(where: { self.note($0).map { $0.deletedAt == nil } ?? false }) { return owner }
            next = SermonScrollKeep.writtenOn(here)
                ?? mine.compactMap { WritingLeaves.Geometry.read($0.pageGeometryJSON)?.continuationOf }.first
        }
        return nil
    }

    func recordLeafQuestions(_ marks: [QuestionMark], baseline: [QuestionMark], leaf: WritingLeaf, page: String, requiringComparison: Set<String> = []) throws {
        try requireHistoryNow()
        try checkQuestionSave(marks, baseline: baseline, requiringComparison: requiringComparison)
        let present = Set(marks.map(\.id))
        for mark in baseline where !present.contains(mark.id) { if let flag = questionFlag(mark.id) { try unflag(flag, saving: !isInPrayerTransaction) } }
        // The page's writing is read only for a mark that has no flag yet (its elements are what the new flag
        // holds), once, at the first such mark, and kept for the others of this call. `keepLeafDrawing` has
        // the save's piece staged here, and with it staged no read of the writing is kept: read for every
        // save, a page with a mark on it built the study's index again three times and read every piece and
        // every change at each pause in the writing, for a result used only when a mark is new (0.5 s on the
        // Mac and 1.6 s on his iPad through a whole sermon, 2026-11-22; a page with no marks never read it).
        // Nothing the loop does before that read changes what it returns: `changeKind` and `label` write the
        // flag's own fields and a history line, and the page's elements are read from the pieces, the changes,
        // the leaf and its notes. The save below stays: `keepLeafDrawing` writes with `saving: false` and
        // relies on it.
        var elements: [WritingElement]?
        for mark in marks {
            if let flag = questionFlag(mark.id) {
                // Moves change piece geometry; the flag's original ids and legacy region stay.
                if let before = baseline.first(where: { $0.id == mark.id }), before.purpose != mark.purpose { try changeKind(flag, to: mark.purpose, saving: !isInPrayerTransaction) }
                if let before = baseline.first(where: { $0.id == mark.id }), mark.labelRevision != before.labelRevision,
                   mark.labelOrigin == "user", flag.wordLabel != mark.label || flag.wordOrigin != "user" {
                    try label(flag, mark.label, saving: !isInPrayerTransaction)
                }
                continue
            }
            // Before this call's first new flag is in the context.
            let onPage = elements ?? leafElements(leaf, page: page)
            elements = onPage
            let flag = QuestionFlag(uid: mark.id, noteUID: leafPageNoteUID(leaf, page: page) ?? "", purpose: mark.purpose)
            flag.leafUID = leaf.uid; flag.pageUID = page; flag.region = mark.rect
            flag.outline = Questions.outlineText(mark.outline)
            flag.elementIDsJSON = WritingRule.json(onPage.filter { WritingLeaves.bounds($0)?.intersects(mark.rect) == true }.map(\.id))
            flag.label = mark.label; flag.labelOrigin = mark.labelOrigin; flag.labelRevision = mark.labelRevision
            context.insert(flag)
        }
        if isInPrayerTransaction { try savePrayerChanges() }
        else { try context.save() }
    }
}
