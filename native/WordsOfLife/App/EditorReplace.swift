import SwiftUI

// When the open note can't save itself before something else takes the editor (a draft from
// Claude, versions to choose between, an empty new note, a save that failed), the switch asks
// with real choices instead of an OK-only alert (W1-36 and W1-44, lane ni-editor): Save note (or
// Accept) and continue, Discard changes (or the new note) and continue, Keep editing. "Continue"
// runs what was asked, when the caller handed it over (`canReplaceEditor(then:)`); it goes back
// through `canReplaceEditor`, never around it. A discard only touches the editor the question was
// about, with the words it had then: anything else changed meanwhile (Claude opened another note,
// another version arrived) and the question lapses. The drawing box open is no question: its Done
// is the way on (canReplaceEditor says so).

/// The question asked, and what to do after it.
struct EditorBlock: Identifiable {
    let id = UUID()
    /// The editor and the words it held when asked.
    let editorID: String
    let body: String
    let title: String?
    let newNote: Bool
    let draft: Bool
    let versions: Bool
    /// Its words can be saved as they are (not empty, no versions waiting).
    let canSave: Bool
    /// Discarding would leave a handwritten page saved but no longer named in the note's words (a
    /// page added by Save and close while the note waited for its own save): not offered then.
    let canDiscard: Bool
    let reason: String
    let then: (@MainActor () -> Void)?
    /// "and continue" only when there's something to continue (a caller that handed it over).
    var continues: Bool { then != nil }
}

/// The window's question, kept beside the model (as PageWritingSession is) and observed by the
/// dialogs (RootView, and the iPhone's study-step sheet, which RootView's can't show over).
@MainActor @Observable
final class EditorReplaceState {
    var block: EditorBlock?
    private static var states: [ObjectIdentifier: EditorReplaceState] = [:]
    static func of(_ model: AppModel) -> EditorReplaceState {
        let id = ObjectIdentifier(model)
        if let found = states[id] { return found }
        let made = EditorReplaceState()
        states[id] = made
        return made
    }
}

extension AppModel {
    var editorReplace: EditorReplaceState { EditorReplaceState.of(self) }

    /// The open note couldn't save itself: ask what to do (the dialog), keeping `then` to run after.
    func askToReplaceEditor(_ e: Editing, then: (@MainActor () -> Void)?) {
        let empty = e.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let versions = !e.otherHeads.isEmpty
        let pages = Set(DrawingFormat.references(in: e.body)).subtracting(DrawingFormat.references(in: e.original))
        let reason = e.draftUID != nil ? "This draft from Claude has changes that aren't accepted yet."
            : versions ? "This note has versions to choose between, so it can't save by itself."
            : empty ? (e.noteUID == nil ? "This new note has no words yet." : "The note's words are empty, so it can't save by itself.")
            : noteSaveProblem.map { "The note couldn't be saved: \($0)" } ?? "The note has changes that aren't saved yet."
        editorReplace.block = EditorBlock(editorID: e.id, body: e.body, title: e.title, newNote: e.noteUID == nil,
                                          draft: e.draftUID != nil, versions: versions,
                                          canSave: !empty && !versions, canDiscard: pages.isEmpty, reason: reason, then: then)
    }

    /// The editor still holds what the question was about.
    private func stillAsked(_ block: EditorBlock) -> Bool {
        guard let e = editing else { return false }
        return e.id == block.editorID && e.body == block.body && e.title == block.title
    }

    /// Save note (or Accept) and continue.
    func replaceEditorSaving() {
        guard let block = editorReplace.block else { return }
        editorReplace.block = nil
        guard stillAsked(block) else { return }
        save()
        guard editing.map({ !$0.isUnsaved }) ?? true else { return }
        block.then?()
    }

    /// Discard changes (or the new note) and continue.
    func replaceEditorDiscarding() {
        guard let block = editorReplace.block else { return }
        editorReplace.block = nil
        guard block.canDiscard, stillAsked(block) else { return }
        discardChanges()
        block.then?()
    }

    /// Keep editing: nothing changes, and what was asked doesn't happen.
    func keepEditing() {
        editorReplace.block = nil
        column = .detail
    }
}

/// The dialog, shown where the window can show it (RootView; the iPhone's study-step sheet).
struct EditorReplaceDialog: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let state = model.editorReplace
        content.confirmationDialog(state.block?.draft == true ? "Accept the draft first?" : "Save the open note first?",
                                   isPresented: Binding(get: { state.block != nil }, set: { if !$0, state.block != nil { model.keepEditing() } }),
                                   titleVisibility: .visible) {
            if let block = state.block {
                let and = block.continues ? " and continue" : ""
                if block.canSave {
                    Button((block.draft ? "Accept" : "Save note") + and) { model.replaceEditorSaving() }
                }
                if block.canDiscard {
                    Button((block.newNote ? "Discard note" : "Discard changes") + and, role: .destructive) {
                        model.replaceEditorDiscarding()
                    }
                }
                Button("Keep editing", role: .cancel) { model.keepEditing() }
            }
        } message: {
            Text(state.block.map { $0.reason + ($0.canDiscard ? "" : " Its handwritten page is only kept once the note is saved.") } ?? "")
        }
    }
}
