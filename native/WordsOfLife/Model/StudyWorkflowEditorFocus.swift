import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A view-only request, never stored in the study or unfinished-work records: a workflow answer's
/// (its note's ID), or a new note's (its editor's ID, NewNoteFocus).
struct StudyWorkflowTypingRequest: Equatable {
    let noteUID: String
    var token: UUID? = nil
}

/// A new typed note's text takes the keyboard as its editor opens (lane ni-fixes, W1-03): the
/// first character typed is the note's first. Until then the editor opened without the keyboard
/// and the first keys went nowhere. Only a note started here to be typed (Note on the selection
/// bar, ⇧⌘N, Another note on these words, Add note on a highlight): never Write by hand (the drawing
/// box, or its note while the box is open), a note already saved (the note strip, the note's page,
/// a list), a workflow answer (its own request), a draft, a sermon's page, or work brought back with
/// words in it (recovered at launch or continued from another device). Once per editor in a run.
@MainActor
enum NewNoteFocus {
    static func wants(_ e: AppModel.Editing, drawingOpen: Bool, handwriting: String?) -> Bool {
        guard e.noteUID == nil, e.workflowRunUID == nil, e.draftUID == nil, e.sermonPart == nil,
              SermonRecord.sermonUID(of: e.anchor.resource) == nil, !drawingOpen,
              e.workLineage == nil || e.workLineage != handwriting,
              e.original.isEmpty, (e.title ?? "").isEmpty, DrawingFormat.references(in: e.body).isEmpty else { return false }
        // Empty, or only the words another Bible's page put in (AppModel.noteOnSelection: "words\n\n").
        return e.body.isEmpty || e.body.hasSuffix("\n\n")
    }

    /// The editors (by work lineage) that took the keyboard already this run.
    static var focused: Set<String> = []

    /// The request for `e` as its editor opens, once: nil when it isn't a new typed note.
    static func request(for e: AppModel.Editing, drawingOpen: Bool, handwriting: String?) -> StudyWorkflowTypingRequest? {
        guard let lineage = e.workLineage, !focused.contains(lineage),
              wants(e, drawingOpen: drawingOpen, handwriting: handwriting) else { return nil }
        focused.insert(lineage)
        return .init(noteUID: e.id, token: UUID())
    }
}

/// Each native editor owns one. Ordinary notes opt out, but for a new typed note's one request
/// (NewNoteFocus); a workflow answer gets one end placement when opened/focused, and another only
/// when Type is explicitly chosen.
@MainActor final class StudyWorkflowEditorFocus {
    private var answer: StudyWorkflowTypingRequest?
    private var nextFocusAtEnd = false
    private var editGeneration = 0

    static func endSelection(in text: String) -> NSRange {
        NSRange(location: (text as NSString).length, length: 0)
    }

    func didEdit() {
        editGeneration &+= 1
        nextFocusAtEnd = false
    }

    func update(_ request: StudyWorkflowTypingRequest?, in view: LiveTextView) {
        let changedAnswer = answer?.noteUID != request?.noteUID
        let wantsFocus = request?.token != nil && answer?.token != request?.token
        answer = request
        if changedAnswer || wantsFocus {
            nextFocusAtEnd = request != nil
            if request != nil, !view.isComposing { view.setLiveSelection(Self.endSelection(in: view.liveText)) }
        }
        guard wantsFocus else { return }
        let requestedText = view.liveText
        let requestedSelection = view.liveSelection
        let requestedGeneration = editGeneration
        // A representable's update is not a place to activate UIKit/AppKit editing. A new editor
        // may not be in its window on the next turn (the iPhone pushes the note's screen): a few
        // tries, a tenth of a second apart.
        focusSoon(request, in: view, text: requestedText, selection: requestedSelection, generation: requestedGeneration, tries: 10)
    }

    private func focusSoon(_ request: StudyWorkflowTypingRequest?, in view: LiveTextView, text requestedText: String,
                           selection requestedSelection: NSRange, generation requestedGeneration: Int, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (tries == 10 ? 0 : 0.1)) { [weak self, weak view] in
            guard let self, let view, self.answer == request, !view.isComposing else { return }
            guard view.window != nil else {
                if tries > 1 {
                    self.focusSoon(request, in: view, text: requestedText, selection: requestedSelection,
                                   generation: requestedGeneration, tries: tries - 1)
                }
                return
            }
            // Typing or moving the caret owns the selection from that point on. A
            // delayed Type request must not rearm an end placement after that edit.
            guard self.editGeneration == requestedGeneration,
                  LiveMarkup.same(view.liveText, requestedText), view.liveSelection == requestedSelection else {
                self.nextFocusAtEnd = false
                return
            }
            #if os(macOS)
            let accepted = view.window?.makeFirstResponder(view) ?? false
            #else
            let accepted = view.becomeFirstResponder()
            #endif
            if accepted { self.didFocus(view) } // also covers Type while this editor already has focus
        }
    }

    func didFocus(_ view: LiveTextView) {
        guard nextFocusAtEnd, answer != nil, !view.isComposing else { return }
        nextFocusAtEnd = false
        let requestedAnswer = answer
        let requestedText = view.liveText
        let requestedSelection = view.liveSelection
        let requestedGeneration = editGeneration
        // Let the tap finish placing its selection before applying the continuation caret.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.answer == requestedAnswer, !view.isComposing,
                  self.editGeneration == requestedGeneration,
                  LiveMarkup.same(view.liveText, requestedText), view.liveSelection == requestedSelection else { return }
            #if os(macOS)
            guard view.window?.firstResponder === view else { return }
            #else
            guard view.isFirstResponder else { return }
            #endif
            view.setLiveSelection(Self.endSelection(in: requestedText))
        }
    }
}
