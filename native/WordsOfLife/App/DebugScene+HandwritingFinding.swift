#if DEBUG
import Foundation

extension DebugScene {
    @MainActor static func handwritingFindingStep(_ step: String, _ model: AppModel) async -> Bool {
        guard step == "handwritingFinding" else { return false }
        guard Store.isScratch, let chapter = model.library.chapter("Romans", 8),
              let anchor = try? StudyActions.anchor(in: chapter, start: 28, end: 28) else { return true }
        do {
            let drawing = try await Task.detached(priority: .utility) {
                try SyntheticHandwriting.findingPage()
            }.value
            let leaf = try model.actions.addLeaf(anchor, title: "Synthetic finding leaf")
            let page = "synthetic-n6-page-" + leaf.uid
            // Each lift is its own piece: the test really depends on reading the visible page together.
            for (n, stroke) in drawing.strokes.enumerated() {
                let piece = WritingPiece(uid: "synthetic-n6-\(leaf.uid)-\(n)", placeKind: "leaf", placeUID: leaf.uid, anchor: anchor, space: "drawing-1000",
                    elements: [WritingElement.make(stroke, kind: "stroke", id: "synthetic-n6-element-\(leaf.uid)-\(n)")], createdAt: .now, device: "Synthetic")
                piece.pageUID = page
                if n == 0 { piece.pageGeometryJSON = WritingLeaves.Geometry(drawing).json }
                model.context.insert(piece)
            }
            try model.context.save()
            model.handwritingIndex?.delay = .zero
            model.changed(); model.handwritingIndex?.catchUp(model)
            model.searchQuery = "lantern"; model.searchSheet = true
        } catch { model.report(error) }
        return true
    }
}
#endif
