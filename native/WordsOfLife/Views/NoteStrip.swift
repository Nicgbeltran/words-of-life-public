import SwiftUI

// N4: the strip and its persistent destination are retired. Title stays in selection More.
struct TitleFromWordsMenuItem: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button("Title from these words") { FeatureUse.count(.noteWay11); model.titleFromSelection() }
            .disabled(!(model.selectedAnchor()?.isScripture ?? false))
            .accessibilityIdentifier("selection.title.menu")
    }
}
