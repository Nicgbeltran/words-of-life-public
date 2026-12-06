import SwiftUI

/// "Try one verse" above the chapter (Model/Walkthrough.swift, idea 5): the step, what to do,
/// whether it writes to the study, Skip and End. It moves on by itself as each step is done.
struct WalkthroughCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let walk = model.walkthrough {
            #if os(macOS)
            let words = walk.words(mac: true)
            #else
            let words = walk.words(mac: false)
            #endif
            let number = walk.step.rawValue + 1, steps = Walkthrough.Step.allCases.count - 1
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(walk.step == .done ? "Try one verse" : "Try one verse · \(number) of \(steps)", systemImage: "graduationcap")
                        .font(.caption.bold()).foregroundStyle(Theme.accent)
                    if let writes = words.writes {
                        Text(writes ? "Saved in your study" : "Nothing is saved")
                            .font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
                            .background((writes ? Color.orange : Color.secondary).opacity(0.15), in: Capsule())
                    }
                    Spacer(minLength: 4)
                    if walk.step != .done {
                        Button("Skip") { model.skipWalkthroughStep() }.buttonStyle(.borderless)
                            .help("On to the next step without doing this one")
                    }
                    Button(walk.step == .done ? "Done" : "End") { model.endWalkthrough() }.buttonStyle(.borderless)
                        .help(walk.step == .done ? "Close Try one verse" : "Stop here; Help › Try One Verse begins again")
                }
                .font(.caption)
                Text(words.title).font(.headline)
                Text(words.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if walk.step == .respond || walk.step == .practice { StudyMethodControls(walkthroughStep: walk.step) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.09)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent.opacity(0.25)))
            .padding(.horizontal, 24).padding(.top, 8)
            .accessibilityElement(children: .contain)
            // On by itself as each step is done.
            .onChange(of: model.selection) { model.advanceWalkthrough() }
            .onChange(of: model.revision) { model.advanceWalkthrough() }
            .onChange(of: model.besideOpen) { model.advanceWalkthrough() }
        }
    }
}
