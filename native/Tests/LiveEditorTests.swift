import XCTest
import SwiftUI
import AppKit
import SwiftData

/// The Mac's note editor itself (Views/LiveNoteEditor.swift, decision 77), driven as the keyboard
/// drives it: the text view's own move commands, typing, Delete, ⌘B, undo and redo, Copy and
/// Paste, in a window that's never shown and with a pasteboard of the test's own.
@MainActor
final class LiveEditorTests: XCTestCase {
    private var window: NSWindow!
    private var view: LiveTextView!
    private var coordinator: LiveTextRepresentable.Coordinator!
    private var handle: LiveEditorHandle!
    private var saved = ""
    private lazy var board = NSPasteboard(name: .init("WordsOfLifeTests-\(UUID().uuidString)"))

    override func tearDown() async throws {
        board.releaseGlobally()
        window?.contentView = nil
        window = nil
        view = nil
    }

    /// The editor on `text`, its binding a string of the test's own, or `bound` (the app model's).
    private func make(_ text: String, bound: Binding<String>? = nil) {
        saved = text
        handle = LiveEditorHandle()
        let binding = bound ?? Binding(get: { self.saved }, set: { self.saved = $0 })
        coordinator = LiveTextRepresentable.Coordinator(LiveTextRepresentable(text: binding, handle: handle))
        view = LiveTextView.make(text: text, delegate: coordinator, handle: handle)
        view.frame = NSRect(x: 0, y: 0, width: 480, height: 300)
        // Never ordered in: nothing comes to the front. Its undo manager is the editor's.
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.pasteboard = board
    }

    private func put(_ location: Int, _ length: Int = 0) { view.setSelectedRange(NSRange(location: location, length: length)) }
    private func press(_ selector: Selector) { view.doCommand(by: selector) }
    private func type(_ s: String) { view.insertText(s, replacementRange: view.selectedRange()) }
    private var shown: LiveMarkup.Layout { LiveMarkup.Layout(view.string) }
    /// The text with the cursor drawn in (‸) or the selection (⟦ ⟧).
    private var drawn: String {
        let ns = view.string as NSString, s = view.selectedRange()
        if s.length == 0 { return ns.replacingCharacters(in: NSRange(location: s.location, length: 0), with: "‸") }
        return ns.substring(to: s.location) + "⟦" + ns.substring(with: s) + "⟧" + ns.substring(from: NSMaxRange(s))
    }

    /// Whether the glyph for each character in `range` is null (hidden): a marker takes no room.
    private func hidden(_ range: NSRange) -> [Bool] {
        let manager = view.layoutManager!
        manager.ensureLayout(for: view.textContainer!)
        return (range.location..<NSMaxRange(range)).map { i in
            manager.propertyForGlyph(at: manager.glyphIndexForCharacter(at: i)).contains(.null)
        }
    }

    /// How far the words after `range` sit from where it starts: the room it takes on the line.
    private func width(_ range: NSRange) -> CGFloat {
        let manager = view.layoutManager!
        manager.ensureLayout(for: view.textContainer!)
        func x(_ i: Int) -> CGFloat { manager.location(forGlyphAt: manager.glyphIndexForCharacter(at: i)).x }
        return x(NSMaxRange(range)) - x(range.location)
    }

    func testMarkersTakeNoRoomUntilTheCursorIsInTheirRun() {
        make("Grace **alone** saves")
        put(0)
        XCTAssertEqual(hidden(NSRange(location: 6, length: 2)), [true, true])
        XCTAssertEqual(hidden(NSRange(location: 13, length: 2)), [true, true])
        XCTAssertEqual(hidden(NSRange(location: 8, length: 5)), [false, false, false, false, false])
        XCTAssertLessThan(width(NSRange(location: 6, length: 2)), 0.5, "no room for hidden markers")
        // The cursor into the word: the markers show, faint and small, round it.
        put(10)
        XCTAssertEqual(hidden(NSRange(location: 6, length: 2)), [false, false])
        XCTAssertGreaterThan(width(NSRange(location: 6, length: 2)), 3)
        put(20)
        XCTAssertEqual(hidden(NSRange(location: 13, length: 2)), [true, true])
        XCTAssertEqual(view.string, "Grace **alone** saves", "only how it's drawn changed")
    }

    func testArrowKeysCrossOneShownCharacterEachPress() {
        make("Go **bold** and *it*.")
        put(0)
        var last = 0
        for _ in 0..<14 {
            press(#selector(NSResponder.moveRight(_:)))
            let now = shown.shown(view.selectedRange().location)
            XCTAssertEqual(now, last + 1, "→ in \(drawn)")
            last = now
        }
        XCTAssertEqual(drawn, "Go **bold** and *it‸*.", "at the end of an italic word: inside its run")
        for _ in 0..<14 { press(#selector(NSResponder.moveLeft(_:))) }
        XCTAssertEqual(drawn, "‸Go **bold** and *it*.")
        // ⌥→ by words, resting as Notes would.
        press(#selector(NSResponder.moveWordRight(_:)))
        press(#selector(NSResponder.moveWordRight(_:)))
        XCTAssertEqual(drawn, "Go **bold‸** and *it*.")
        // ⇧→ grows the selection one shown character a press.
        put(2)
        for _ in 0..<3 { press(#selector(NSResponder.moveRightAndModifySelection(_:))) }
        XCTAssertEqual(shown.shownString(shown.shown(view.selectedRange())), " bo")
        // ⌘→ and ⌘← (line ends): the cursor where Notes would rest it.
        press(#selector(NSResponder.moveToEndOfLine(_:)))
        XCTAssertEqual(drawn, "Go **bold** and *it*.‸")
        make("**Title** and more")
        put(12)
        press(#selector(NSResponder.moveToBeginningOfLine(_:)))
        XCTAssertEqual(drawn, "**‸Title** and more", "a line starting bold: typing there is bold")
    }

    func testTypingAtTheEndOfABoldWordCarriesOnBoldAndReturnEndsIt() {
        make("**Grace**")
        put(9)
        press(#selector(NSResponder.moveToEndOfDocument(_:)))
        XCTAssertEqual(drawn, "**Grace‸**")
        type(" alone")
        XCTAssertEqual(view.string, "**Grace alone**")
        view.insertNewline(nil)
        type("next")
        XCTAssertEqual(view.string, "**Grace alone**\nnext", "a new line is plain")
        XCTAssertEqual(saved, view.string, "the note's binding has every change")
    }

    func testCommandBWithNothingSelectedSetsWhatIsTypedNext() {
        make("Notes ")
        put(6)
        handle.wrap("**")
        type("grace")
        XCTAssertEqual(view.string, "Notes **grace**")
        handle.wrap("**")
        type(" alone")
        XCTAssertEqual(view.string, "Notes **grace** alone")
        // With words selected: on, then off, the same words selected.
        put(16, 5)
        handle.wrap("==")
        XCTAssertEqual(drawn, "Notes **grace** ==⟦alone⟧==")
        handle.wrap("==")
        XCTAssertEqual(drawn, "Notes **grace** ⟦alone⟧")
    }

    func testDeleteAndBackspaceBesideHiddenMarkers() {
        make("Grace **alone** saves")
        put(15)
        view.deleteBackward(nil)
        XCTAssertEqual(drawn, "Grace **alon‸** saves", "the letter before the hidden marker")
        put(6)
        view.deleteForward(nil)
        XCTAssertEqual(drawn, "Grace **‸lon** saves")
        make("a **b** c")
        put(5)
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, "a  c", "a word's last letter takes its markers with it")
        type("B")
        XCTAssertEqual(view.string, "a **B** c", "and its style stays for what's typed next")
    }

    func testUndoAndRedoPutTheTextBackExactly() throws {
        make("Grace alone")
        let undo = try XCTUnwrap(view.undoManager)
        undo.groupsByEvent = false
        let start = view.string
        undo.beginUndoGrouping()
        put(6, 5)
        handle.wrap("**")
        undo.endUndoGrouping()
        XCTAssertEqual(view.string, "Grace **alone**")
        undo.beginUndoGrouping()
        put(15)
        view.insertNewline(nil)
        undo.endUndoGrouping()
        XCTAssertEqual(view.string, "Grace **alone**\n")
        undo.beginUndoGrouping()
        put(13)
        view.insertText("\n", replacementRange: NSRange(location: 10, length: 0))
        undo.endUndoGrouping()
        XCTAssertEqual(view.string, "Grace **al**\n**one**\n", "Return mid-word splits the run")
        undo.undo()
        XCTAssertEqual(view.string, "Grace **alone**\n")
        undo.undo()
        XCTAssertEqual(view.string, "Grace **alone**")
        undo.undo()
        XCTAssertEqual(view.string, start)
        undo.redo()
        XCTAssertEqual(view.string, "Grace **alone**")
        XCTAssertEqual(saved, view.string)
    }

    func testCopyAndPasteKeepTheFormattingInANoteAndLeaveTheMarkersOutForOtherApps() {
        make("x **bold** and *it* y")
        put(5, 13)   // "old** and *it"
        view.copy(nil)
        XCTAssertEqual(board.string(forType: .string), "old and it")
        XCTAssertEqual(CopiedText.markup(on: board), "**old** and *it*")
        XCTAssertNotNil(board.data(forType: .rtf))
        XCTAssertEqual(view.string, "x **bold** and *it* y", "Copy changes nothing")
        let copiedFrom = view.string
        make("Notes: ")
        view.pasteboard = board
        put(7)
        view.paste(nil)
        XCTAssertEqual(view.string, "Notes: **old** and *it*")
        // Cut: the words go as if the markers weren't there.
        make(copiedFrom)
        view.pasteboard = board
        put(5, 13)
        view.cut(nil)
        XCTAssertEqual(view.string, "x **b** y")
        XCTAssertEqual(board.string(forType: .string), "old and it")
    }

    func testAComposedWordIsLeftToTheInputMethod() {
        make("**bold**")
        put(6)
        view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: view.selectedRange())
        XCTAssertTrue(view.hasMarkedText())
        view.insertText("é", replacementRange: view.markedRange())
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertEqual(view.string, "**boldé**")
    }

    // MARK: Found in review (gpt-6.1-sol, 2026-10-09)

    /// A key typed with the cursor inside a drawing's `[✎ drawing 1]` once went straight in (the
    /// plain-keys shortcut skipped the placeholder's protection), breaking the chip, and the app
    /// model's binding dropped the drawing for good: Undo brought the characters back, not the
    /// drawing. Now the chip is selected instead and the note keeps its drawing throughout.
    func testTypingInsideADrawingsChipNeverLosesTheDrawing() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        let id = "11111111-2222-4333-8444-555555555555"
        var e = try XCTUnwrap(model.editing)
        e.body = "Before " + DrawingFormat.reference(id) + " after"
        model.editing = e
        @Bindable var bindable = model
        make(model.editorText, bound: $bindable.editorText)
        let undo = try XCTUnwrap(view.undoManager)
        undo.groupsByEvent = false
        let chip = NSRange(location: 7, length: 13)
        XCTAssertEqual((view.string as NSString).substring(with: chip), "[✎ drawing 1]")

        // → into the chip, then a letter: the chip is selected, nothing typed.
        put(7)
        for _ in 0..<3 { press(#selector(NSResponder.moveRight(_:))) }
        XCTAssertEqual(view.selectedRange().location, 10, "inside the chip")
        undo.beginUndoGrouping()
        type("x")
        undo.endUndoGrouping()
        XCTAssertEqual(view.string, "Before [✎ drawing 1] after")
        XCTAssertEqual(view.selectedRange(), chip)
        XCTAssertEqual(model.editing?.body, "Before " + DrawingFormat.reference(id) + " after")
        XCTAssertEqual(DrawingFormat.references(in: model.editing?.body ?? ""), [id])
        undo.undo()
        XCTAssertEqual(model.editing?.body, "Before " + DrawingFormat.reference(id) + " after", "Undo has nothing to take back")

        // Typed just after the chip: in, and undone, the drawing kept both times.
        put(20)
        undo.beginUndoGrouping()
        type("!")
        undo.endUndoGrouping()
        XCTAssertEqual(model.editing?.body, "Before " + DrawingFormat.reference(id) + "! after")
        undo.undo()
        XCTAssertEqual(view.string, "Before [✎ drawing 1] after")
        XCTAssertEqual(model.editing?.body, "Before " + DrawingFormat.reference(id) + " after")
    }

    /// é and e + U+0301 are equal to Swift's == though one is a UTF-16 unit longer: the editor
    /// once kept the old text's layout after one replaced the other, so the markers were hidden
    /// at the old places and Select All, Bold read past the words.
    func testEquivalentWordsAreReadAgainByTheirOwnUnits() {
        func units(_ s: String) -> [UInt16] { Array(s.utf16) }
        make("café **noir**")
        put(3, 1)
        type("e\u{301}")
        XCTAssertEqual(units(view.string), units("cafe\u{301} **noir**"))
        XCTAssertEqual(hidden(NSRange(location: 6, length: 2)), [true, true], "the markers hidden where they are now")
        XCTAssertEqual(hidden(NSRange(location: 8, length: 1)), [false], "and the word after them shown")
        view.selectAll(nil)
        handle.wrap("**")
        XCTAssertEqual(units(view.string), units("**cafe\u{301} noir**"))
        press(#selector(NSResponder.moveToEndOfDocument(_:)))
        XCTAssertEqual(view.selectedRange().location, 12)
        for _ in 0..<5 { press(#selector(NSResponder.moveLeft(_:))) }
        XCTAssertEqual(view.selectedRange().location, 7, "after é")
        press(#selector(NSResponder.moveLeft(_:)))
        XCTAssertEqual(view.selectedRange().location, 5, "é crossed in one press")
        view.deleteBackward(nil)
        XCTAssertEqual(units(view.string), units("**cae\u{301} noir**"))
        // And back, one unit shorter.
        put(4, 2)
        type("é")
        XCTAssertEqual(units(view.string), units("**caé noir**"))
        view.selectAll(nil)
        handle.wrap("**")
        XCTAssertEqual(units(view.string), units("caé noir"))
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 8))
    }

    /// Copy everything and paste it over itself, or Cut everything and paste it back: the note
    /// is exactly as it was (plain words once took the first word's bold).
    func testCopyAndCutPastedBackAreExact() {
        let text = "**one** two *three* ==four== five"
        make(text)
        view.selectAll(nil)
        view.copy(nil)
        view.paste(nil)
        XCTAssertEqual(view.string, text)
        view.selectAll(nil)
        view.cut(nil)
        XCTAssertEqual(view.string, "")
        view.paste(nil)
        XCTAssertEqual(view.string, text)
        XCTAssertEqual(saved, text)
    }
}
