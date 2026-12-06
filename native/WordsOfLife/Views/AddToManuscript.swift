import SwiftUI

// Add to Manuscript (lane w1-writing): a menu naming every manuscript by title, the one showing
// first, and New Manuscript; hidden until a manuscript exists (integrator change 7). The words go in
// at the showing editor's cursor, else at the end, and the message says where, with Show.

struct AddToManuscriptMenu: View {
    @Environment(AppModel.self) private var model
    var label = "Add to Manuscript"
    /// The words and their footnote, worked out when chosen (Keep and Add keeps the clipping first).
    let insert: () -> ManuscriptInsert?

    var body: some View {
        let _ = model.revision
        let targets = model.manuscriptTargets()
        if !targets.isEmpty {
            Menu(label) {
                ForEach(targets, id: \.uid) { m in
                    Button(m.title) { if let i = insert() { model.addToManuscript(m.uid, i) } }
                }
                Divider()
                Button("New Manuscript") {
                    guard let i = insert() else { return }
                    var made: String?
                    if model.save({ made = try model.actions.makeManuscript(title: Manuscripts.untitled).uid }), let made {
                        model.addToManuscript(made, i)
                    }
                }
            }
            .accessibilityIdentifier("addToManuscript")
        }
    }
}
