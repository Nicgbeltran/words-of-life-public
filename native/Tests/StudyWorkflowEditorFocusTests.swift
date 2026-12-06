import AppKit
import SwiftUI
import XCTest

@MainActor final class StudyWorkflowEditorFocusTests: XCTestCase {
    private var window: NSWindow!
    private var view: LiveTextView!
    private var coordinator: LiveTextRepresentable.Coordinator!
    private var words = ""

    override func tearDown() async throws {
        window?.contentView = nil
        window = nil; view = nil; coordinator = nil
    }

    private func make(_ text: String) {
        words = text
        let binding = Binding(get: { self.words }, set: { self.words = $0 })
        let representable = LiveTextRepresentable(text: binding, handle: LiveEditorHandle())
        coordinator = representable.makeCoordinator()
        view = LiveTextView.make(text: text, delegate: coordinator, handle: nil)
        view.frame = NSRect(x: 0, y: 0, width: 480, height: 300)
        // Never shown, with no real store or system pasteboard access.
        window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.contentView = view
    }

    private func drainFocus() async {
        for _ in 0..<2 {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    func testFirstFocusOnSavedWorkflowAnswerAppendsAfterExistingWords() async {
        make("Existing synthetic answer 🐟")
        view.workflowFocus.update(.init(noteUID: "answer"), in: view)
        // A first mouse/touch selection must not leave the continuation at the front.
        view.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertTrue(window.makeFirstResponder(view))
        await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: (words as NSString).length, length: 0))
        view.insertText("\nFirst new line.\nSecond new line.", replacementRange: view.selectedRange())
        XCTAssertEqual(words, "Existing synthetic answer 🐟\nFirst new line.\nSecond new line.")
    }

    func testExplicitTypeRequestReturnsAlreadyFocusedAnswerToItsEnd() async {
        make("Synthetic answer")
        view.workflowFocus.update(.init(noteUID: "answer"), in: view)
        XCTAssertTrue(window.makeFirstResponder(view)); await drainFocus()
        view.setSelectedRange(NSRange(location: 2, length: 0))
        view.workflowFocus.update(.init(noteUID: "answer", token: UUID()), in: view)
        await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: (words as NSString).length, length: 0))
    }

    func testLaterSelectionAndSameRequestKeepTheUsersCaret() async {
        make("Synthetic answer")
        let request = StudyWorkflowTypingRequest(noteUID: "answer", token: UUID())
        view.workflowFocus.update(request, in: view); await drainFocus()
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.workflowFocus.update(request, in: view)
        view.workflowFocus.didFocus(view); await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 3, length: 0))
    }

    func testTypingBeforeDeferredFirstFocusKeepsTheInsertionPoint() async {
        make("First\nScond")
        view.workflowFocus.update(.init(noteUID: "answer"), in: view)
        view.setSelectedRange(NSRange(location: 7, length: 0))
        XCTAssertTrue(window.makeFirstResponder(view))
        // The focus callback is queued, but the user's correction arrives first.
        view.insertText("e", replacementRange: view.selectedRange())
        await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 8, length: 0))
        view.insertText("!", replacementRange: view.selectedRange())
        XCTAssertEqual(words, "First\nSe!cond")
    }

    func testTypingBeforeDeferredTypeFocusKeepsTheInsertionPoint() async {
        make("First\nScond")
        view.workflowFocus.update(.init(noteUID: "answer"), in: view)
        XCTAssertTrue(window.makeFirstResponder(view)); await drainFocus()
        view.workflowFocus.update(.init(noteUID: "answer", token: UUID()), in: view)
        view.setSelectedRange(NSRange(location: 7, length: 0))
        view.insertText("e", replacementRange: view.selectedRange())
        await drainFocus()
        // A cancelled Type request must not rearm the next focus callback either.
        view.workflowFocus.didFocus(view); await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 8, length: 0))
        view.insertText("!", replacementRange: view.selectedRange())
        XCTAssertEqual(words, "First\nSe!cond")
    }

    func testChangedTextCancelsDeferredFocusEvenWhenSelectionMatchesAgain() async {
        make("Synthetic answer")
        view.workflowFocus.update(.init(noteUID: "answer"), in: view)
        XCTAssertTrue(window.makeFirstResponder(view))
        let requestedSelection = view.selectedRange()
        view.insertText("e", replacementRange: requestedSelection)
        // Native selection updates can briefly retain the old insertion point. The
        // changed words must cancel placement even if that point matches again.
        view.setSelectedRange(requestedSelection)
        await drainFocus()
        XCTAssertEqual(view.selectedRange(), requestedSelection)
        view.insertText("cond", replacementRange: view.selectedRange())
        XCTAssertEqual(words, "Synthetic answerconde")
    }

    func testMovingCaretBeforeDeferredTypeFocusKeepsTheUsersSelection() async {
        make("Synthetic answer")
        view.workflowFocus.update(.init(noteUID: "answer"), in: view)
        XCTAssertTrue(window.makeFirstResponder(view)); await drainFocus()
        view.workflowFocus.update(.init(noteUID: "answer", token: UUID()), in: view)
        view.setSelectedRange(NSRange(location: 3, length: 0))
        await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 3, length: 0))
    }

    func testTypingAndUndoingBeforeDeferredFocusStillCancelPlacement() async {
        make("First\nScond")
        view.workflowFocus.update(.init(noteUID: "answer"), in: view)
        view.setSelectedRange(NSRange(location: 7, length: 0))
        XCTAssertTrue(window.makeFirstResponder(view))
        view.insertText("e", replacementRange: view.selectedRange())
        // Delete that edit before the queued placement: identical text/selection
        // again must not let an old focus request regain control of the caret.
        view.insertText("", replacementRange: NSRange(location: 7, length: 1))
        XCTAssertEqual(words, "First\nScond")
        await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 7, length: 0))
        view.insertText("e!", replacementRange: view.selectedRange())
        XCTAssertEqual(words, "First\nSe!cond")
    }

    func testOrdinaryNoteKeepsItsFirstFocusSelection() async {
        make("Ordinary synthetic note")
        view.setSelectedRange(NSRange(location: 2, length: 0))
        view.workflowFocus.update(nil, in: view)
        XCTAssertTrue(window.makeFirstResponder(view)); await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0))
    }

    func testAnotherAnswerRearmsFirstFocusAndUsesUTF16End() async {
        make("First answer")
        view.workflowFocus.update(.init(noteUID: "first"), in: view)
        XCTAssertTrue(window.makeFirstResponder(view)); await drainFocus()
        window.makeFirstResponder(nil)
        let second = "Second synthetic answer 🐟"
        view.string = second
        view.workflowFocus.update(.init(noteUID: "second"), in: view)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertTrue(window.makeFirstResponder(view)); await drainFocus()
        XCTAssertEqual(view.selectedRange(), NSRange(location: (second as NSString).length, length: 0))
        XCTAssertNotEqual(view.selectedRange().location, second.count)
    }
}
