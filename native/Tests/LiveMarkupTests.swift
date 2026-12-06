import XCTest

/// True WYSIWYG in the note editor (docs/native-plan.md decision 77): the markers out of sight
/// where the cursor isn't, and the cursor, deleting, typing, B, I and the highlighter, and Copy
/// acting as if they weren't there, the stored text the portable `**`/`*`/`==` markup throughout.
/// Texts are drawn with the selection in them: ‸ a cursor, ⟦ ⟧ a selection.
final class LiveMarkupTests: XCTestCase {
    typealias L = LiveMarkup

    // MARK: Drawing a text and its selection

    func at(_ drawn: String) -> (text: String, selection: NSRange) {
        let ns = drawn as NSString
        let caret = ns.range(of: "‸")
        if caret.location != NSNotFound {
            return (ns.replacingCharacters(in: caret, with: ""), NSRange(location: caret.location, length: 0))
        }
        let a = ns.range(of: "⟦"), b = ns.range(of: "⟧")
        precondition(a.location != NSNotFound && b.location != NSNotFound, "no selection drawn in \(drawn)")
        let text = (ns.replacingCharacters(in: b, with: "") as NSString).replacingCharacters(in: a, with: "")
        return (text, NSRange(location: a.location, length: b.location - a.location - a.length))
    }

    func drawn(_ text: String, _ s: NSRange) -> String {
        let ns = text as NSString
        if s.length == 0 { return ns.replacingCharacters(in: NSRange(location: s.location, length: 0), with: "‸") }
        return ns.substring(to: s.location) + "⟦" + ns.substring(with: s) + "⟧" + ns.substring(from: NSMaxRange(s))
    }

    /// What the editor leaves after an outcome (`asked`: as the text view makes it).
    func after(_ outcome: L.Outcome, _ text: String, range: NSRange, replacement: String) -> String {
        switch outcome {
        case .asked:
            let t = (text as NSString).replacingCharacters(in: range, with: replacement)
            return drawn(t, NSRange(location: range.location + (replacement as NSString).length, length: 0))
        case .instead(let r, let s, let selection, _):
            return drawn((text as NSString).replacingCharacters(in: r, with: s), selection)
        case .select(let r):
            return drawn(text, r)
        case .nothing:
            return "nothing"
        }
    }

    func typed(_ drawnText: String, _ s: String, typing: L.Typing? = nil) -> String {
        let (text, selection) = at(drawnText)
        return after(L.change(L.Layout(text), selection: selection, range: selection, with: s, typing: typing), text, range: selection, replacement: s)
    }

    func deleted(_ drawnText: String, forward: Bool = false) -> String {
        let (text, selection) = at(drawnText)
        if selection.length > 0 { return typed(drawnText, "") }
        return after(L.delete(L.Layout(text), caret: selection.location, forward: forward), text, range: selection, replacement: "")
    }

    func toggled(_ drawnText: String, _ kind: L.Kind) -> String {
        let (text, selection) = at(drawnText)
        switch L.toggle(kind, in: L.Layout(text), selection: selection) {
        case .changed(let r, let s, let sel): return drawn((text as NSString).replacingCharacters(in: r, with: s), sel)
        case .typing(let t): return "typing \(String(describing: t))"
        case .nothing: return "nothing"
        }
    }

    func caret(_ drawnText: String) -> String {
        let (text, selection) = at(drawnText)
        return drawn(text, NSRange(location: L.Layout(text).caret(selection.location), length: 0))
    }

    // MARK: What shows

    func testTheWordsShowWithoutTheirMarkers() {
        let layout = L.Layout("A **bold** and *it* and ==hi== 🙂 [✎ drawing 1]")
        XCTAssertEqual(layout.shownString(NSRange(location: 0, length: layout.shownLength)), "A bold and it and hi 🙂 [✎ drawing 1]")
        let kinds = layout.shownKinds
        XCTAssertEqual(kinds[2], .bold)
        XCTAssertEqual(kinds[11], .italic)
        XCTAssertEqual(kinds[18], .highlight)
        XCTAssertNil(kinds[0])
        XCTAssertEqual((0..<layout.length).filter(layout.isMarker).count, 10)
    }

    func testMarkersHideWhereTheCursorIsntAndShowRoundItsRun() {
        func hidden(_ drawnText: String) -> [Int] {
            let (text, selection) = at(drawnText)
            return Array(L.Layout(text).hiddenMarkers(selection))
        }
        XCTAssertEqual(hidden("word ‸**bold** more"), [5, 6, 11, 12], "the cursor before the word, outside its run")
        XCTAssertEqual(hidden("word **bo‸ld** more"), [])
        XCTAssertEqual(hidden("word **bold‸** more"), [], "at its end, inside: typing carries on bold")
        XCTAssertEqual(hidden("word **bold**‸ more"), [5, 6, 11, 12], "after its closing marker (typed by hand), outside")
        XCTAssertEqual(hidden("⟦word **bo⟧ld** *it*"), [14, 17], "a selection reaching into the run shows its markers")
        XCTAssertEqual(hidden("⟦word ⟧**bold**"), [5, 6, 11, 12])
        XCTAssertEqual(hidden("**a** ‸**b**"), [0, 1, 3, 4, 6, 7, 9, 10])
    }

    // MARK: The cursor

    func testTheCursorRestsWhereNotesWould() {
        XCTAssertEqual(caret("word *‸*bold**"), "word ‸**bold**", "mid-line, before a word: outside its run")
        XCTAssertEqual(caret("word **‸bold**"), "word ‸**bold**")
        XCTAssertEqual(caret("**bold*‸*"), "**bold‸**", "after a word: inside its run")
        XCTAssertEqual(caret("**bold**‸"), "**bold‸**")
        XCTAssertEqual(caret("‸**Title**\nwords"), "**‸Title**\nwords", "at a line's start: the style of the word after")
        XCTAssertEqual(caret("a\n‸**b**"), "a\n**‸b**")
        XCTAssertEqual(caret("**a****‸b**"), "**a‸****b**", "between two runs: the one before")
        XCTAssertEqual(caret("*a*=‸=b=="), "*a‸*==b==")
        XCTAssertEqual(caret("plain‸ words"), "plain‸ words")
    }

    /// Every press of ← or → moves one shown character, across every kind of run, emoji and a
    /// drawing's placeholder, and ⇧ grows the selection by one shown character at a time.
    func testArrowKeysNeverStick() {
        let text = "Go **bold** and *it* ==hi== 🙂 [✎ drawing 1] **end**"
        let layout = L.Layout(text)
        let ns = text as NSString
        var selection = NSRange(location: 0, length: 0)
        var visited = [0]
        while layout.shown(selection.location) < layout.shownLength {
            let before = layout.shown(selection.location)
            selection = L.moved(layout, selection: selection, anchor: nil, by: 1, extending: false).selection
            let now = layout.shown(selection.location)
            let width = ns.rangeOfComposedCharacterSequence(at: layout.place[before]).length
            XCTAssertEqual(now - before, width, "→ at shown \(before) in \(drawn(text, selection))")
            XCTAssertEqual(layout.caret(selection.location), selection.location, "rests where Notes would")
            visited.append(selection.location)
        }
        XCTAssertEqual(L.moved(layout, selection: selection, anchor: nil, by: 1, extending: false).selection, selection, "→ at the end stays")
        XCTAssertEqual(selection.location, (text as NSString).length - 2, "at the end, inside the last bold run")
        // ← back to the start stops at the same places, one shown character at a time.
        var back = [selection.location]
        while layout.shown(selection.location) > 0 {
            let before = layout.shown(selection.location)
            selection = L.moved(layout, selection: selection, anchor: nil, by: -1, extending: false).selection
            let width = ns.rangeOfComposedCharacterSequence(at: layout.place[before - 1]).length
            XCTAssertEqual(before - layout.shown(selection.location), width, "← at shown \(before)")
            back.append(selection.location)
        }
        XCTAssertEqual(Array(back.reversed()), visited)
        XCTAssertEqual(selection.location, 0)

        // ⇧→ grows the selection one shown character at a time, ⇧← takes it back.
        var grow = NSRange(location: 0, length: 0), anchor: Int? = nil
        for n in 1...6 {
            (grow, anchor) = L.moved(layout, selection: grow, anchor: anchor, by: 1, extending: true)
            XCTAssertEqual(layout.shown(grow).length, n)
        }
        XCTAssertEqual(layout.shownString(layout.shown(grow)), "Go bol")
        (grow, anchor) = L.moved(layout, selection: grow, anchor: anchor, by: -1, extending: true)
        XCTAssertEqual(layout.shownString(layout.shown(grow)), "Go bo")
        // A selection and ← or →: the cursor at its start or end, resting where Notes would.
        XCTAssertEqual(L.moved(layout, selection: at("Go ⟦**bold**⟧ and").selection, anchor: nil, by: 1, extending: false).selection,
                       NSRange(location: 9, length: 0), "inside the run, after its last letter")
    }

    // MARK: Typing

    func testTypingCarriesOnTheStyleOfTheWordBefore() {
        XCTAssertEqual(typed("**bold‸**", " more"), "**bold more‸**", "at a bold word's end, typing is bold (as Notes)")
        XCTAssertEqual(typed("word ‸**bold**", "x"), "word x‸**bold**", "before it, plain")
        XCTAssertEqual(typed("**bold**‸ more", "x"), "**bold**x‸ more", "after a closing marker typed by hand, plain")
        XCTAssertEqual(typed("**‸Title**", "A "), "**A ‸Title**", "at a line's start, the style of the word after")
        XCTAssertEqual(typed("⟦**bold**⟧", "new"), "**new‸**", "typing over a word takes its style")
        XCTAssertEqual(typed("plain ⟦words⟧ here", "w"), "plain w‸ here")
    }

    func testReturnStartsAPlainLineAndARunNeverCrossesOne() {
        XCTAssertEqual(typed("**bold‸**", "\n"), "**bold**\n‸")
        XCTAssertEqual(typed("**bo‸ld**", "\n"), "**bo**\n**‸ld**", "the rest stays bold on its own line")
        XCTAssertEqual(typed("x‸", "\n"), "x\n‸")
        XCTAssertEqual(typed("**‸bold**", "\n"), "\n**‸bold**")
    }

    func testTheTypingStyleFromBWithNothingSelected() {
        // Plain words, ⌘B, typing: bold.
        guard case .typing(let bold?) = L.toggle(.bold, in: L.Layout("word "), selection: NSRange(location: 5, length: 0)) else { return XCTFail() }
        XCTAssertEqual(bold, L.Typing(location: 5, kind: .bold))
        XCTAssertEqual(typed("word ‸", "G", typing: bold), "word **G‸**")
        // ⌘B again before typing: back to plain.
        XCTAssertEqual(L.toggle(.bold, in: L.Layout("word "), selection: NSRange(location: 5, length: 0), typing: bold), .typing(nil))
        // At a bold word's end, ⌘B: what's typed next is plain.
        guard case .typing(let plain?) = L.toggle(.bold, in: L.Layout("**bold**"), selection: NSRange(location: 6, length: 0)) else { return XCTFail() }
        XCTAssertEqual(typed("**bold‸**", " x", typing: plain), "**bold** x‸")
        // In the middle of one: the run splits round the plain words.
        XCTAssertEqual(typed("**bo‸ld**", "x", typing: L.Typing(location: 4, kind: nil)), "**bo**x‸**ld**")
        // Italic inside bold isn't something the markup keeps: the typed words are italic.
        XCTAssertEqual(typed("**bold‸**", "x", typing: L.Typing(location: 6, kind: .italic)), "**bold***x‸*")
        // Elsewhere, the style there.
        XCTAssertEqual(typed("**bold‸**", "x", typing: L.Typing(location: 3, kind: nil)), "**boldx‸**")
    }

    func testAStarTypedInsideBoldIsLeftAsTyped() {
        // NoteBody's pattern can't keep a `*` inside bold: the change is made as asked, as the
        // plain editor would make it.
        let (text, selection) = at("**bo‸ld**")
        XCTAssertEqual(L.change(L.Layout(text), selection: selection, range: selection, with: "*"), .asked)
        // Typing markers by hand still formats as it always did.
        XCTAssertEqual(typed("say *word‸", "*"), "say *word*‸")
        XCTAssertEqual(L.Layout("say *word*").shownKinds.last, .italic)
    }

    // MARK: Deleting

    func testBackspaceAndDeleteAsIfTheMarkersWerentThere() {
        XCTAssertEqual(deleted("**bold**‸ x"), "**bol‸** x", "the letter before the hidden marker goes, the run kept")
        XCTAssertEqual(deleted("word ‸**bold**", forward: true), "word **‸old**", "forward: the first letter")
        XCTAssertEqual(deleted("**b**‸ x"), "‸ x", "a run's last letter takes its markers with it")
        XCTAssertEqual(deleted("‸**b** x", forward: true), "‸ x")
        XCTAssertEqual(deleted("‸text"), "nothing")
        XCTAssertEqual(deleted("text‸", forward: true), "nothing")
        XCTAssertEqual(deleted("a **b‸**"), "a ‸", "native-side delete emptying a run")
        // The style of the deleted run stays for what's typed next.
        let (text, place) = at("x **b‸**")
        guard case .instead(_, _, let selection, let typing?) = L.delete(L.Layout(text), caret: place.location, forward: false) else { return XCTFail() }
        XCTAssertEqual(typing, L.Typing(location: selection.location, kind: .bold))
        XCTAssertEqual(typed("x ‸", "y", typing: typing), "x **y‸**")
        // A drawing's placeholder: selected first, as before.
        XCTAssertEqual(deleted("see [✎ drawing 1]‸ x"), "see ⟦[✎ drawing 1]⟧ x")
        XCTAssertEqual(deleted("see ⟦[✎ drawing 1]⟧ x"), "see ‸ x")
    }

    /// The iPad's forward delete arrives as a change of the hidden marker beside the cursor.
    func testADeleteOfOnlyAHiddenMarkerTakesTheLetterBeyondIt() {
        let (text, selection) = at("word ‸**bold**")
        let outcome = L.change(L.Layout(text), selection: selection, range: NSRange(location: 5, length: 1), with: "")
        XCTAssertEqual(after(outcome, text, range: NSRange(location: 5, length: 1), replacement: ""), "word **‸old**")
        // A selection of nothing but markers: their run loses its format.
        let (t2, s2) = at("word ⟦**⟧bold**")
        XCTAssertEqual(after(L.change(L.Layout(t2), selection: s2, range: s2, with: ""), t2, range: s2, replacement: ""), "word ‸bold")
    }

    func testDeletingASelectionKeepsRunsWhole() {
        XCTAssertEqual(deleted("wo⟦rd **bo⟧ld** more"), "wo‸**ld** more")
        XCTAssertEqual(deleted("**a⟦b** **c⟧d**"), "**a‸d**", "two runs meeting become one")
        XCTAssertEqual(deleted("x ⟦**bold**⟧ y"), "x ‸ y")
        XCTAssertEqual(deleted("x **⟦bold⟧** y"), "x ‸ y", "the words of a run, double-clicked: the markers go too")
    }

    // MARK: B, I and the highlighter

    func testBoldItalicAndHighlightAsNotesDoes() {
        XCTAssertEqual(toggled("Grace 🙂 ⟦alone⟧", .bold), "Grace 🙂 **⟦alone⟧**")
        XCTAssertEqual(toggled("Grace 🙂 **⟦alone⟧**", .bold), "Grace 🙂 ⟦alone⟧")
        XCTAssertEqual(toggled("⟦**one** two⟧", .bold), "**⟦one two⟧**", "mixed words all take it")
        XCTAssertEqual(toggled("**⟦one two⟧**", .bold), "⟦one two⟧")
        XCTAssertEqual(toggled("**one ⟦two⟧**", .bold), "**one **⟦two⟧", "off part of a run")
        XCTAssertEqual(toggled("⟦**a** **b**⟧", .bold), "⟦a b⟧", "both words bold: off (the space between doesn't count)")
        XCTAssertEqual(toggled("⟦*it* and⟧", .bold), "**⟦it and⟧**", "one format at a time")
        XCTAssertEqual(toggled("⟦ word ⟧", .italic), "⟦ *word* ⟧", "spaces at the ends stay outside")
        XCTAssertEqual(toggled("⟦a\nb⟧", .highlight), "==⟦a==\n==b⟧==", "a run never crosses a line")
        XCTAssertEqual(toggled("⟦   ⟧", .bold), "nothing")
        XCTAssertEqual(toggled("See [✎ dr⟦awing⟧ 1] here", .highlight), "See ==⟦[✎ drawing 1]⟧== here", "a placeholder is never split")
        // A `*` among words made bold stays plain beside them, and shows so.
        let (text, selection) = at("⟦5 * 3⟧")
        guard case .changed(let r, let s, _) = L.toggle(.bold, in: L.Layout(text), selection: selection) else { return XCTFail() }
        let made = L.Layout((text as NSString).replacingCharacters(in: r, with: s))
        XCTAssertEqual(made.shownString(NSRange(location: 0, length: made.shownLength)), "5 * 3")
        XCTAssertEqual(made.shownKinds, [.bold, .bold, nil, .bold, .bold])
    }

    /// The old toggles' cases (decision 44's tests) hold with the new ones.
    func testTogglesInUTF16AsBefore() {
        let text = "Grace 🙂 alone"
        let words = (text as NSString).range(of: "alone")
        guard case .changed(let r, let s, let selection) = L.toggle(.bold, in: L.Layout(text), selection: words) else { return XCTFail() }
        let on = (text as NSString).replacingCharacters(in: r, with: s)
        XCTAssertEqual(on, "Grace 🙂 **alone**")
        XCTAssertEqual((on as NSString).substring(with: selection), "alone")
        XCTAssertEqual(NoteMarkup.difference(text, on).range, r, "one change, the markers either side")
    }

    // MARK: Copy

    func testCopyGivesTheWordsForOtherAppsAndTheirMarkupForANote() throws {
        let (text, selection) = at("x **bo⟦ld** and *it⟧* y")
        let copied = try XCTUnwrap(L.copied(L.Layout(text), selection))
        XCTAssertEqual(copied.plain, "ld and it", "no markers for other apps")
        XCTAssertEqual(copied.markup, "**ld** and *it*", "every run closed")
        XCTAssertEqual(copied.html, "<meta charset=\"utf-8\"><div><b>ld</b> and <i>it</i></div>")
        let rtf = try XCTUnwrap(copied.rtf)
        let rich = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        XCTAssertEqual(rich.string, "ld and it")
        let font = try XCTUnwrap(rich.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold))
        // Pasted into a note, each word keeps the format it had: the bold joins the bold run it
        // goes into, the plain words stay plain, the italic italic.
        let (into, place) = at("**Grace‸** alone")
        let outcome = L.change(L.Layout(into), selection: place, range: place, with: copied.markup!, markup: true)
        XCTAssertEqual(after(outcome, into, range: place, replacement: copied.markup!), "**Graceld** and *it‸* alone")
        XCTAssertNil(L.copied(L.Layout("a **b** c"), NSRange(location: 2, length: 2)), "only markers: nothing to copy")
    }

    /// A copy pasted back over what it was copied from, or cut and pasted back, is exactly what it
    /// was (found in review: plain words took the first word's bold, `**one** two` came back
    /// `**one two**`; and a cut's typing style did the same).
    func testCopiesPasteBackExactly() throws {
        for drawnText in ["⟦**one** two⟧", "⟦x **bold** and *it* ==hi== y⟧", "a⟦ **b** c⟧ d", "**o⟦ne** t⟧wo", "⟦plain words⟧"] {
            let (text, selection) = at(drawnText)
            let markup = try XCTUnwrap(L.copied(L.Layout(text), selection)?.markup)
            // Over the same selection.
            let over = L.change(L.Layout(text), selection: selection, range: selection, with: markup, markup: true)
            XCTAssertEqual(Array(apply(over, to: text, range: selection, replacement: markup).text.utf16), Array(text.utf16), drawnText)
            // Cut, then pasted where the cut left the cursor (with the typing style it left).
            let cut = L.change(L.Layout(text), selection: selection, range: selection, with: "")
            let gone = apply(cut, to: text, range: selection, replacement: "")
            var caret = NSRange(location: selection.location, length: 0)
            if case .instead(_, _, let s, _) = cut { caret = s }
            let back = L.change(L.Layout(gone.text), selection: caret, range: caret, with: markup, typing: gone.typing, markup: true)
            XCTAssertEqual(Array(apply(back, to: gone.text, range: caret, replacement: markup).text.utf16), Array(text.utf16), "cut and pasted back: " + drawnText)
        }
    }

    /// Unit for unit, not Swift's canonical ==: é and e + U+0301 differ in UTF-16 length.
    func testTextsAreComparedUnitForUnit() {
        XCTAssertTrue("é" == "e\u{301}", "Swift's == is canonical")
        XCTAssertFalse(L.same("é", "e\u{301}"))
        XCTAssertTrue(L.same("**é**", "**é**"))
        XCTAssertNotEqual(L.Layout("é **a**").length, L.Layout("e\u{301} **a**").length)
    }

    // MARK: Every change shows exactly what was asked

    /// Random notes and random keys: each change leaves the words exactly as asked (as if the
    /// markers weren't there), no marker left without its run (no `****` from an emptied word),
    /// and the text before and after the change untouched.
    func testEveryChangeShowsWhatWasAsked() {
        var rng = SeededGenerator(seed: 2026_10_09)
        let pieces = ["word", "grace", " ", " ", "\n", "🙂", "**bold**", "*it*", "==hi==", "**two words**", "[✎ drawing 1]", "é"]
        for round in 0..<400 {
            var text = (0..<Int.random(in: 3...10, using: &rng)).map { _ in pieces.randomElement(using: &rng)! }.joined()
            var typing: L.Typing? = nil
            var selection = NSRange(location: 0, length: 0)
            for step in 0..<12 {
                let layout = L.Layout(text)
                let length = layout.length
                // A cursor where Notes rests it, or a selection, never inside an emoji (as the
                // text views select).
                let ns = text as NSString
                func whole(_ i: Int) -> Int { i >= length ? length : ns.rangeOfComposedCharacterSequence(at: i).location }
                if Bool.random(using: &rng) || length == 0 {
                    selection = NSRange(location: layout.caret(whole(Int.random(in: 0...length, using: &rng))), length: 0)
                } else {
                    let a = whole(Int.random(in: 0..<length, using: &rng)), b = whole(Int.random(in: a...length, using: &rng))
                    selection = NSRange(location: a, length: max(0, b - a))
                }
                let shown = layout.shown(selection)
                let before = layout.shownString(NSRange(location: 0, length: layout.shownLength)) as NSString
                let where_ = "round \(round) step \(step): \(drawn(text, selection))"
                switch Int.random(in: 0..<6, using: &rng) {
                case 0, 1:
                    let s = ["x", " ", "\n", "ab"].randomElement(using: &rng)!
                    let outcome = L.change(layout, selection: selection, range: selection, with: s, typing: typing)
                    let made = apply(outcome, to: text, range: selection, replacement: s)
                    if case .select = outcome { continue }
                    let want = before.replacingCharacters(in: shown, with: s)
                    XCTAssertEqual(shownWords(made.text), want, where_)
                    text = made.text; typing = made.typing
                case 2, 3:
                    let forward = Bool.random(using: &rng)
                    let outcome = selection.length > 0 ? L.change(layout, selection: selection, range: selection, with: "", typing: typing)
                                                       : L.delete(layout, caret: selection.location, forward: forward, typing: typing)
                    if case .select = outcome { continue }
                    if case .nothing = outcome { continue }
                    let made = apply(outcome, to: text, range: selection, replacement: "")
                    var want = before
                    if selection.length > 0 {
                        want = before.replacingCharacters(in: shown, with: "") as NSString
                    } else if case .instead(let r, _, _, _) = outcome {
                        _ = r
                        let gone = forward ? before.rangeOfComposedCharacterSequence(at: shown.location)
                                           : before.rangeOfComposedCharacterSequence(at: shown.location - 1)
                        want = before.replacingCharacters(in: gone, with: "") as NSString
                    }
                    XCTAssertEqual(shownWords(made.text), want as String, where_)
                    text = made.text; typing = made.typing
                default:
                    let kind: L.Kind = [.bold, .italic, .highlight].randomElement(using: &rng)!
                    switch L.toggle(kind, in: layout, selection: selection, typing: typing) {
                    case .changed(let r, let s, let sel):
                        let updated = (text as NSString).replacingCharacters(in: r, with: s)
                        XCTAssertEqual(shownWords(updated), before as String, "a toggle keeps the words: " + where_)
                        XCTAssertEqual(L.Layout(updated).shown(sel), layout.shown(NoteMarkup.widened(selection, in: text)), "the same words selected: " + where_)
                        text = updated; typing = nil
                    case .typing(let t): typing = t
                    case .nothing: break
                    }
                }
                // No marker without its run: every `*` and `=` in the note belongs to a run,
                // or was in the words shown (none of the keys type one).
                let check = L.Layout(text)
                let stray = (0..<check.length).filter { !check.isMarker($0) && (check.units[$0] == 42 || check.units[$0] == 61) }
                XCTAssertTrue(stray.isEmpty, "stray markers in \(text): " + where_)
            }
        }
    }

    private func shownWords(_ text: String) -> String {
        let layout = L.Layout(text)
        return layout.shownString(NSRange(location: 0, length: layout.shownLength))
    }

    private func apply(_ outcome: L.Outcome, to text: String, range: NSRange, replacement: String) -> (text: String, typing: L.Typing?) {
        switch outcome {
        case .asked: return ((text as NSString).replacingCharacters(in: range, with: replacement), nil)
        case .instead(let r, let s, _, let typing): return ((text as NSString).replacingCharacters(in: r, with: s), typing)
        case .select, .nothing: return (text, nil)
        }
    }
}

/// A random number generator with a seed, so a failing round can be run again (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
