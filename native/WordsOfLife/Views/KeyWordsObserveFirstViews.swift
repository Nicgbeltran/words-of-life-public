import SwiftUI

/// Observe first (lane w1-inductive): while a guided study's observing steps run, other writers'
/// commentary waits behind one line and Show anyway (KeyWordsObserveFirst.swift). The content
/// isn't built while it waits, so nothing is read; cross references stay outside the gate.
struct ObserveFirstGate<Content: View>: View {
    @Environment(AppModel.self) private var model
    /// False for a column that never waits (his vault, a book beside): the content as it is.
    var holds: Bool = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        if holds, let hold = model.observeFirstHold {
            return AnyView(ObserveFirstLine(hold: hold))
        }
        return AnyView(content())
    }
}

/// The line where the commentary would be, and Show anyway.
struct ObserveFirstLine: View {
    let hold: ObserveFirst.Hold

    var body: some View {
        ResearchPage {
            ResearchHint(kind: .commentary, text: hold.line)
            Text("They come back at \(hold.until).").font(.caption).foregroundStyle(Theme.muted)
            Button("Show anyway") { ObserveFirstMemory.shared.showAnyway(hold.runUID) }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityIdentifier("observe-first-show")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("observe-first")
    }
}
