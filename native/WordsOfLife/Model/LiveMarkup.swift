import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The note editor with its markers out of sight (docs/native-plan.md decision 77): bold reads
/// bold and nothing else shows, as in Notes or Pages, while the note keeps its portable
/// `**bold**`, `*italic*` and `==highlight==` text (NoteMarkup) for the web app, `wol`, Claude's
/// ops and the archive. Everything here works on that text as the editor shows it: the words
/// without their markers, each with its one format ("shown"), so the cursor, deleting, typing,
/// B, I and the highlighter, and Copy act as if the markers weren't there, and each change is
/// made in the text as the smallest edit that shows exactly the words and formats wanted.
/// Plain functions, so the logic tests drive them without a window.
enum LiveMarkup {
    typealias Kind = NoteMarkup.Kind

    /// The format the next typed words take at `location` when it isn't the one there (Notes'
    /// typing style): set by ⌘B, ⌘I or the highlighter with nothing selected, or by deleting a
    /// run's last letter (as Notes keeps a deleted word's style for what's typed next). Nil kind:
    /// plain words.
    struct Typing: Equatable {
        var location: Int
        var kind: Kind?
    }

    /// Each UTF-16 unit's part in the note's markup: a word outside any run, a run's opening or
    /// closing marker, or a word inside run `n` (NoteMarkup.spans' order).
    enum Role: Equatable { case plain, open(Int), close(Int), content(Int) }

    /// A note's text read for the editor: its runs, which units are markers, and the words as
    /// they're shown, with the place of each (UTF-16 throughout, as the text views count).
    struct Layout {
        let text: String
        let units: [UInt16]
        let spans: [NoteMarkup.Span]
        let roles: [Role]
        /// The shown words' units and the format of each, in order.
        let shownUnits: [UInt16]
        let shownKinds: [Kind?]
        /// Where each shown unit is in the text.
        let place: [Int]
        /// How many marker units come before each place in the text (0...length).
        private let markersBefore: [Int]

        init(_ text: String) {
            self.text = text
            let units = Array(text.utf16)
            let spans = NoteMarkup.spans(in: text)
            var roles = [Role](repeating: .plain, count: units.count)
            for (n, s) in spans.enumerated() {
                for i in s.open.location..<NSMaxRange(s.open) { roles[i] = .open(n) }
                for i in s.content.location..<NSMaxRange(s.content) { roles[i] = .content(n) }
                for i in s.close.location..<NSMaxRange(s.close) { roles[i] = .close(n) }
            }
            var before = [Int](repeating: 0, count: units.count + 1)
            var shownUnits: [UInt16] = [], shownKinds: [Kind?] = [], place: [Int] = []
            shownUnits.reserveCapacity(units.count); shownKinds.reserveCapacity(units.count); place.reserveCapacity(units.count)
            for i in units.indices {
                switch roles[i] {
                case .open, .close:
                    before[i + 1] = before[i] + 1
                case .plain:
                    before[i + 1] = before[i]
                    shownUnits.append(units[i]); shownKinds.append(nil); place.append(i)
                case .content(let n):
                    before[i + 1] = before[i]
                    shownUnits.append(units[i]); shownKinds.append(spans[n].kind); place.append(i)
                }
            }
            self.units = units
            self.spans = spans
            self.roles = roles
            self.shownUnits = shownUnits
            self.shownKinds = shownKinds
            self.place = place
            self.markersBefore = before
        }

        var length: Int { units.count }
        var shownLength: Int { shownUnits.count }

        func isMarker(_ i: Int) -> Bool {
            switch roles[i] { case .open, .close: return true; default: return false }
        }

        /// Where a place in the text is among the shown words (its markers left out).
        func shown(_ p: Int) -> Int { p - markersBefore[min(max(p, 0), length)] }
        func shown(_ r: NSRange) -> NSRange {
            let a = shown(r.location), b = shown(NSMaxRange(r))
            return NSRange(location: a, length: b - a)
        }

        /// The first and last places in the text at the shown place `v`: the markers between
        /// two shown words, which the cursor treats as one place.
        func lowest(_ v: Int) -> Int { v <= 0 ? 0 : place[min(v, shownLength) - 1] + 1 }
        func highest(_ v: Int) -> Int { v >= shownLength ? length : place[max(v, 0)] }
        func cluster(_ p: Int) -> ClosedRange<Int> {
            let v = shown(p)
            return lowest(v)...highest(v)
        }

        /// The format of the shown unit at text place `i` (nil: plain, or a marker).
        func kind(ofUnit i: Int) -> Kind? {
            guard i >= 0, i < length, case .content(let n) = roles[i] else { return nil }
            return spans[n].kind
        }

        /// The format typed words take at text place `p`: inside a run from just after its
        /// opening marker to just before its closing one.
        func insertionKind(at p: Int) -> Kind? {
            if p > 0, case .content(let n) = roles[p - 1] { return spans[n].kind }
            if p < length, case .content(let n) = roles[p] { return spans[n].kind }
            return nil
        }

        /// Whether `p` falls between the two characters of a `**` or `==`.
        func splitsMarker(_ p: Int) -> Bool {
            guard p > 0, p < length else { return false }
            switch (roles[p - 1], roles[p]) {
            case (.open(let a), .open(let b)), (.close(let a), .close(let b)): return a == b
            default: return false
            }
        }

        /// The place at shown place `v` where typing takes format `kind`; when there's none, the
        /// cursor's own place there (`caret`).
        func position(shown v: Int, kind: Kind?) -> Int {
            let lo = lowest(v), hi = highest(v)
            guard lo != hi else { return lo }
            for p in lo...hi where !splitsMarker(p) && insertionKind(at: p) == kind { return p }
            return caret(lo)
        }

        /// Where the cursor rests among markers it can't be seen to cross, as Notes decides the
        /// style of what's typed next: the style of the word before it, or at a line's start, of
        /// the word after it. So at the end of a bold word the cursor is inside the run (typing
        /// carries on bold) and at its start outside (typing is plain), and `**` between two
        /// words is never one more stop for the arrow keys.
        func caret(_ p: Int) -> Int {
            let p = min(max(p, 0), length)
            let lo = cluster(p).lowerBound, hi = cluster(p).upperBound
            guard lo != hi else { return p }
            let lineStart = lo == 0 || LiveMarkup.isLineBreak(units[lo - 1])
            let kind = lineStart ? kind(ofUnit: hi) : kind(ofUnit: lo - 1)
            for q in lo...hi where !splitsMarker(q) && insertionKind(at: q) == kind { return q }
            return lo
        }

        /// The runs whose markers show: the run the cursor is in (from just after its opening
        /// marker to just before its closing one), or every run the selection reaches into.
        func revealed(_ selection: NSRange) -> [Int] {
            spans.indices.filter { n in
                let s = spans[n]
                if selection.length == 0 {
                    return NSMaxRange(s.open) <= selection.location && selection.location <= s.close.location
                }
                let whole = NSRange(location: s.open.location, length: NSMaxRange(s.close) - s.open.location)
                return NSIntersectionRange(selection, whole).length > 0
            }
        }

        /// The marker units to hide for this selection: every run's but the revealed ones'.
        func hiddenMarkers(_ selection: NSRange) -> IndexSet {
            let shownRuns = Set(revealed(selection))
            var hidden = IndexSet()
            for (n, s) in spans.enumerated() where !shownRuns.contains(n) {
                hidden.insert(integersIn: s.open.location..<NSMaxRange(s.open))
                hidden.insert(integersIn: s.close.location..<NSMaxRange(s.close))
            }
            return hidden
        }

        /// The shown words in `r` (shown places) as a string.
        func shownString(_ r: NSRange) -> String {
            let slice = Array(shownUnits[r.location..<NSMaxRange(r)])
            return String(utf16CodeUnits: slice, count: slice.count)
        }
    }

    /// What the editor reads aloud (W1-38, lane ni-editor): its words as shown, every marker left
    /// out, so VoiceOver says "Grace and peace" rather than the stars and equals signs around them.
    /// The text it keeps is unchanged.
    static func spoken(_ text: String) -> String {
        let layout = Layout(text)
        let shown = layout.shownString(NSRange(location: 0, length: layout.shownLength))
        // A handwritten page's placeholder is said by its name (the glossary's), not "drawing".
        return shown.replacingOccurrences(of: #"\[✎ drawing (\d+)\]"#, with: "handwritten page $1", options: .regularExpression)
    }

    /// Whether the editor's accessibility value is the shown words: only while VoiceOver runs.
    /// Other assistive tools (Voice Control, dictation, Wispr Flow, grammar checkers) read and edit
    /// by ranges of the kept text, which the shown words would shift (the data-safety review of
    /// lane ni-editor), so they keep the kept text. Tests set it.
    @MainActor static var speaksShownWords: () -> Bool = {
        #if os(macOS)
        NSWorkspace.shared.isVoiceOverEnabled
        #else
        UIAccessibility.isVoiceOverRunning
        #endif
    }

    /// The same text unit for unit. Swift's == compares canonically (é and e + U+0301 are equal)
    /// though their UTF-16 lengths differ, and every place here is a UTF-16 offset.
    static func same(_ a: String, _ b: String) -> Bool {
        a.utf16.count == b.utf16.count && a.utf16.elementsEqual(b.utf16)
    }

    static func isLineBreak(_ u: UInt16) -> Bool { u == 10 || u == 13 || u == 0x2028 || u == 0x2029 }
    static func isSpace(_ u: UInt16) -> Bool { u == 32 || u == 9 || u == 0xA0 || isLineBreak(u) }

    /// Whether the line (paragraph) round `range` has right-to-left words (Hebrew, Arabic), where
    /// the arrow keys move by sight, not one character on.
    static func hasRightToLeft(_ text: String, around range: NSRange) -> Bool {
        let ns = text as NSString
        guard range.location <= ns.length else { return false }
        let line = ns.paragraphRange(for: NSRange(location: range.location, length: min(range.length, ns.length - range.location)))
        return ns.substring(with: line).unicodeScalars.contains { s in
            (0x0590...0x08FF).contains(s.value) || (0xFB1D...0xFDFF).contains(s.value) || (0xFE70...0xFEFF).contains(s.value)
        }
    }

    // MARK: Writing runs as markup

    static func marker(_ kind: Kind?) -> [UInt16] {
        switch kind {
        case .bold?: return [42, 42]
        case .italic?: return [42]
        case .highlight?: return [61, 61]
        case nil: return []
        }
    }

    /// Words and their formats as the note's markup: each stretch of one format in its markers.
    static func markup(_ units: [UInt16], _ kinds: [Kind?]) -> [UInt16] {
        var out: [UInt16] = []
        out.reserveCapacity(units.count + 8)
        var i = 0
        while i < units.count {
            let kind = kinds[i]
            var j = i
            while j < units.count && kinds[j] == kind { j += 1 }
            let m = marker(kind)
            out += m
            out += units[i..<j]
            out += m
            i = j
        }
        return out
    }

    static func string(_ units: [UInt16]) -> String { String(utf16CodeUnits: units, count: units.count) }

    /// The text showing `old`'s words with the shown range `range` replaced by `units` in `kinds`,
    /// changed as little as it can be: only the runs the change touches are written again, the
    /// rest stays unit for unit. Nil when no text shows exactly that (a `*` inside bold, say, which
    /// NoteBody's pattern can't keep), and the caller falls back to the change as asked.
    static func realize(_ old: Layout, replacing range: NSRange, with units: [UInt16], kinds: [Kind?]) -> (text: String, layout: Layout)? {
        let va = range.location, vb = NSMaxRange(range)
        guard va >= 0, vb <= old.shownLength, va <= vb, units.count == kinds.count else { return nil }
        var a = old.lowest(va), b = old.highest(vb)
        // Whole runs, and the markers round them, so a run is never cut.
        var grew = true
        while grew {
            grew = false
            let na = old.lowest(old.shown(a)), nb = old.highest(old.shown(b))
            if na < a || nb > b { a = min(a, na); b = max(b, nb); grew = true }
            for s in old.spans where s.open.location < b && NSMaxRange(s.close) > a {
                if s.open.location < a || NSMaxRange(s.close) > b {
                    a = min(a, s.open.location); b = max(b, NSMaxRange(s.close)); grew = true
                }
            }
        }
        let ra = old.shown(a), rb = old.shown(b)
        let middleUnits = Array(old.shownUnits[ra..<va]) + units + Array(old.shownUnits[vb..<rb])
        let middleKinds = Array(old.shownKinds[ra..<va]) + kinds + Array(old.shownKinds[vb..<rb])
        let all = Array(old.units[0..<a]) + markup(middleUnits, middleKinds) + Array(old.units[b...])
        let text = string(all)
        let check = Layout(text)
        let wantUnits = Array(old.shownUnits[..<va]) + units + Array(old.shownUnits[vb...])
        let wantKinds = Array(old.shownKinds[..<va]) + kinds + Array(old.shownKinds[vb...])
        guard check.shownUnits == wantUnits, check.shownKinds == wantKinds else { return nil }
        return (text, check)
    }

    // MARK: Changes

    /// What the editor does with a change asked of it (typing, a paste, a delete, Return).
    enum Outcome: Equatable {
        /// Let the text view make it as asked: it comes out the same.
        case asked
        /// Make this one change instead (so one undo takes it back), then put the selection here.
        case instead(range: NSRange, with: String, selection: NSRange, typing: Typing?)
        /// Change nothing; select this instead (a drawing's placeholder, so a second delete takes it whole).
        case select(NSRange)
        /// Nothing to change (a delete at the very start or end).
        case nothing
    }

    /// The change that replacing text range `range` with `replacement` makes to the words shown:
    /// new words take the style there (Notes' rules: the first replaced word's, the typing style
    /// set at the cursor, else the cursor's place's), a new line is always plain (a run never
    /// carries on to the next line), a run whose last letter goes takes its markers with it, and
    /// a drawing's placeholder is never cut. `markup`: the replacement is note markup (a paste
    /// from a note or the reader), whose words each keep the format they had there, plain words
    /// plain (as Notes pastes rich text), so a copy pasted back is exactly what it was.
    static func change(_ old: Layout, selection: NSRange, range: NSRange, with replacement: String,
                       typing: Typing? = nil, markup pasted: Bool = false, mayAsk: Bool = true) -> Outcome {
        if let cover = NoteMarkup.protectedEdit(range, in: old.text) { return .select(cover) }
        let shown = old.shown(range)
        if shown.length == 0, range.length > 0, replacement.isEmpty {
            // Only markers would go. With nothing selected it's a delete beside a run (the
            // iPad's forward delete): the word beyond the markers goes instead. A selection of
            // nothing but markers takes the format off its runs.
            if selection.length == 0 {
                return delete(old, caret: selection.location, forward: range.location >= selection.location, typing: typing)
            }
            let runs = old.spans.filter { NSIntersectionRange($0.open, range).length > 0 || NSIntersectionRange($0.close, range).length > 0 }
            guard let first = runs.first, let last = runs.last else { return .asked }
            let va = old.shown(first.content.location), vb = old.shown(NSMaxRange(last.content))
            let words = NSRange(location: va, length: vb - va)
            guard let made = realize(old, replacing: words, with: Array(old.shownUnits[va..<vb]), kinds: Array(repeating: nil, count: vb - va)) else { return .asked }
            return instead(old, made, selection: NSRange(location: made.layout.position(shown: va, kind: nil), length: 0), typing: nil)
        }
        let kind: Kind?
        if let typing, range.length == 0, typing.location == range.location {
            kind = typing.kind
        } else if shown.length > 0 {
            kind = old.shownKinds[shown.location]
        } else {
            kind = old.insertionKind(at: range.location)
        }
        var units: [UInt16], kinds: [Kind?]
        if pasted {
            let p = Layout(replacement)
            units = p.shownUnits
            kinds = p.shownKinds
        } else {
            units = Array(replacement.utf16)
            kinds = Array(repeating: kind, count: units.count)
        }
        for i in units.indices where isLineBreak(units[i]) { kinds[i] = nil }
        guard let made = realize(old, replacing: shown, with: units, kinds: kinds) else {
            // Not something the markup can show (a `*` typed inside bold): as asked, as the
            // plain editor would make it.
            return pasted || !mayAsk ? instead(old, raw: range, replacement) : .asked
        }
        let raw = (old.text as NSString).replacingCharacters(in: range, with: replacement)
        if same(made.text, raw) && !pasted && mayAsk { return .asked }
        let after = shown.location + units.count
        if let last = units.last, isLineBreak(last) {
            // After a new line, where the cursor rests at a line's start (inside a run the line
            // starts with, as Return in the middle of a bold word leaves the rest bold).
            return instead(old, made, selection: NSRange(location: made.layout.caret(made.layout.lowest(after)), length: 0), typing: nil)
        }
        // The cursor after the new words, inside their run; after a delete, where the first
        // deleted word's style still applies (a typing style when its run is gone, as Notes
        // keeps a deleted word's style for what's typed next).
        let style: Kind? = units.isEmpty ? (shown.length > 0 ? old.shownKinds[shown.location] : kind) : kinds[kinds.count - 1]
        let caret = made.layout.position(shown: after, kind: style)
        let next: Typing? = made.layout.insertionKind(at: caret) == style ? nil : Typing(location: caret, kind: style)
        return instead(old, made, selection: NSRange(location: caret, length: 0), typing: next)
    }

    private static func instead(_ old: Layout, _ made: (text: String, layout: Layout), selection: NSRange, typing: Typing?) -> Outcome {
        let d = NoteMarkup.difference(old.text, made.text)
        return .instead(range: d.range, with: d.replacement, selection: selection, typing: typing)
    }

    /// A paste that can't be shown as asked: the markup goes in as it is.
    private static func instead(_ old: Layout, raw range: NSRange, _ replacement: String) -> Outcome {
        let caret = range.location + (replacement as NSString).length
        return .instead(range: range, with: replacement, selection: NSRange(location: caret, length: 0), typing: nil)
    }

    /// Delete or Backspace with nothing selected, as if the markers weren't there: the shown
    /// character beside the cursor goes (a run with nothing left loses its markers too).
    static func delete(_ old: Layout, caret p: Int, forward: Bool, typing: Typing? = nil) -> Outcome {
        let ns = old.text as NSString
        let c = old.cluster(min(max(p, 0), old.length))
        let caret = NSRange(location: p, length: 0)
        if forward {
            guard c.upperBound < old.length else { return .nothing }
            return change(old, selection: caret, range: ns.rangeOfComposedCharacterSequence(at: c.upperBound), with: "", typing: typing, mayAsk: false)
        }
        guard c.lowerBound > 0 else { return .nothing }
        return change(old, selection: caret, range: ns.rangeOfComposedCharacterSequence(at: c.lowerBound - 1), with: "", typing: typing, mayAsk: false)
    }

    /// Whether a delete from the cursor would meet markers first (so the editor makes it itself).
    static func deleteMeetsMarkers(_ old: Layout, caret p: Int, forward: Bool) -> Bool {
        let c = old.cluster(min(max(p, 0), old.length))
        return forward ? c.upperBound != p : c.lowerBound != p
    }

    // MARK: Moving

    /// The arrow keys (`step` −1 or 1) as if the markers weren't there: one shown character, the
    /// cursor resting where Notes would (`caret`). Extending, the selection's moving end goes and
    /// `anchor` (its fixed end) stays; it's returned for the next press.
    static func moved(_ old: Layout, selection: NSRange, anchor: Int?, by step: Int, extending: Bool) -> (selection: NSRange, anchor: Int?) {
        let ns = old.text as NSString
        func forward(_ p: Int) -> Int {
            let c = old.cluster(p)
            guard c.upperBound < old.length else { return p }
            return NSMaxRange(ns.rangeOfComposedCharacterSequence(at: c.upperBound))
        }
        func backward(_ p: Int) -> Int {
            let c = old.cluster(p)
            guard c.lowerBound > 0 else { return p }
            return ns.rangeOfComposedCharacterSequence(at: c.lowerBound - 1).location
        }
        if !extending {
            if selection.length > 0 {
                return (NSRange(location: old.caret(step > 0 ? NSMaxRange(selection) : selection.location), length: 0), nil)
            }
            let p = step > 0 ? forward(selection.location) : backward(selection.location)
            return (NSRange(location: old.caret(p), length: 0), nil)
        }
        let fixed: Int
        if let anchor, anchor == selection.location || anchor == NSMaxRange(selection) {
            fixed = anchor
        } else {
            fixed = step > 0 ? selection.location : NSMaxRange(selection)
        }
        let moving = fixed == selection.location ? NSMaxRange(selection) : selection.location
        let end = step > 0 ? forward(moving) : backward(moving)
        return (NSRange(location: min(fixed, end), length: abs(end - fixed)), fixed)
    }

    // MARK: Bold, italic and highlight

    /// What B, I or the highlighter do.
    enum Toggle: Equatable {
        /// The text changed (one change), the same words selected.
        case changed(range: NSRange, with: String, selection: NSRange)
        /// Nothing selected: what's typed next takes this style (Notes' ⌘B with no selection).
        case typing(Typing?)
        /// Nothing to do (only spaces selected, or a format the note can't keep there).
        case nothing
    }

    /// `kind` on the selected words, or off them when they all have it already, as Notes does:
    /// mixed words all take it; a word has one format at a time (the note's markup doesn't nest
    /// them), so italic words made bold are bold. Spaces at either end of the selection and new
    /// lines inside it stay plain (`**word **` isn't bold in Markdown, and a run never crosses a
    /// line). A drawing's placeholder is never split. With nothing selected it sets the typing style.
    static func toggle(_ kind: Kind, in old: Layout, selection: NSRange, typing: Typing? = nil) -> Toggle {
        if selection.length == 0 {
            let p = selection.location
            let natural = old.insertionKind(at: p)
            let current = typing?.location == p ? typing!.kind : natural
            let wanted: Kind? = current == kind ? nil : kind
            return .typing(wanted == natural ? nil : Typing(location: p, kind: wanted))
        }
        let whole = NoteMarkup.widened(selection, in: old.text)
        let shown = old.shown(whole)
        var a = shown.location, b = NSMaxRange(shown)
        while a < b && isSpace(old.shownUnits[a]) { a += 1 }
        while b > a && isSpace(old.shownUnits[b - 1]) { b -= 1 }
        guard a < b else { return .nothing }
        let units = Array(old.shownUnits[a..<b])
        // The marker's own character can't sit inside its run (NoteBody's pattern ends the run
        // there), so a `*` among words made bold stays plain beside them.
        let own: UInt16 = kind == .highlight ? 61 : 42
        let has = (a..<b).allSatisfy { i in
            let u = old.shownUnits[i]
            return isSpace(u) || u == own || old.shownKinds[i] == kind
        }
        let kinds: [Kind?] = units.map { u in has || isLineBreak(u) || u == own ? nil : kind }
        guard let made = realize(old, replacing: NSRange(location: a, length: b - a), with: units, kinds: kinds) else { return .nothing }
        // The same shown words selected, inside their markers.
        let va = shown.location, vb = NSMaxRange(shown)
        let firstKind = va < made.layout.shownLength ? made.layout.shownKinds[va] : nil
        let lastKind = vb > 0 ? made.layout.shownKinds[vb - 1] : nil
        let start = made.layout.position(shown: va, kind: firstKind)
        let end = max(start, made.layout.position(shown: vb, kind: lastKind))
        let d = NoteMarkup.difference(old.text, made.text)
        return .changed(range: d.range, with: d.replacement, selection: NSRange(location: start, length: end - start))
    }

    // MARK: Copy

    /// Copy and Cut from a note: the selected words without markers for any app; rich text and
    /// HTML with their bold, italic and highlight for Notes, Pages, Mail and Google Docs (and
    /// Obsidian, which turns HTML into Markdown); and the note markup, every run closed, in the
    /// app's own type, which a note takes when it's pasted in (LiveTextView.paste).
    static func copied(_ old: Layout, _ range: NSRange) -> CopiedText? {
        let shown = old.shown(NoteMarkup.widened(range, in: old.text))
        guard shown.length > 0 else { return nil }
        let units = Array(old.shownUnits[shown.location..<NSMaxRange(shown)])
        let kinds = Array(old.shownKinds[shown.location..<NSMaxRange(shown)])
        let pieces = runs(units, kinds)
        let rich = attributed(pieces)
        let rtf = try? rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        return CopiedText(plain: string(units), markup: string(markup(units, kinds)), rtf: rtf, html: html(pieces))
    }

    static func runs(_ units: [UInt16], _ kinds: [Kind?]) -> [(words: String, kind: Kind?)] {
        var out: [(String, Kind?)] = []
        var i = 0
        while i < units.count {
            var j = i
            while j < units.count && kinds[j] == kinds[i] { j += 1 }
            out.append((string(Array(units[i..<j])), kinds[i]))
            i = j
        }
        return out
    }

    static func attributed(_ pieces: [(words: String, kind: Kind?)], size: CGFloat = 13) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let regular = PlatformFont.systemFont(ofSize: size)
        for (words, kind) in pieces {
            var attributes: [NSAttributedString.Key: Any] = [.font: regular]
            switch kind {
            case .bold?: attributes[.font] = PlatformFont.boldSystemFont(ofSize: size)
            case .italic?: attributes[.font] = italic(size)
            case .highlight?: attributes[.backgroundColor] = PlatformColor(red: 0.96, green: 0.91, blue: 0.67, alpha: 1)
            case nil: break
            }
            out.append(NSAttributedString(string: words, attributes: attributes))
        }
        return out
    }

    private static func italic(_ size: CGFloat) -> PlatformFont {
        #if os(macOS)
        return NSFontManager.shared.convert(.systemFont(ofSize: size), toHaveTrait: .italicFontMask)
        #else
        return .italicSystemFont(ofSize: size)
        #endif
    }

    static func html(_ pieces: [(words: String, kind: Kind?)]) -> String {
        let body = pieces.map { words, kind -> String in
            let text = ScriptureCopy.escaped(words).replacingOccurrences(of: "\n", with: "<br>")
            switch kind {
            case .bold?: return "<b>\(text)</b>"
            case .italic?: return "<i>\(text)</i>"
            case .highlight?: return "<mark>\(text)</mark>"
            case nil: return text
            }
        }.joined()
        return "<meta charset=\"utf-8\"><div>" + body + "</div>"
    }
}
