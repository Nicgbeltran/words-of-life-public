import SwiftUI

/// Whether the links in this view push on the Mac Library tab's own stack (AppModel.libraryStack,
/// lane speed-audit-4) rather than on a SwiftUI navigation stack. The Mac's Library tab sets it; a
/// navigation stack of its own (a sheet's, a passage tab's) sets it back.
private struct LibraryPushesKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var libraryPushes: Bool {
        get { self[LibraryPushesKey.self] }
        set { self[LibraryPushesKey.self] = newValue }
    }
}

/// A link to a Library page: `PushLink(value:)` in a navigation stack (the iPad, the iPhone,
/// a sheet, a passage tab); in the Mac Library tab, a button that pushes on the tab's own stack,
/// looking the same. The Mac tab lost its navigation stack in lane speed-audit-4: its bookkeeping
/// was half of the tab's open.
struct PushLink<Value: Hashable, Label: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.libraryPushes) private var pushes
    let value: Value
    @ViewBuilder let label: () -> Label

    init(value: Value, @ViewBuilder label: @escaping () -> Label) {
        self.value = value
        self.label = label
    }

    var body: some View {
        #if os(macOS)
        if pushes {
            Button { model.pushLibrary(AnyHashable(value)) } label: { label() }
        } else {
            NavigationLink(value: value) { label() }
        }
        #else
        NavigationLink(value: value) { label() }
        #endif
    }
}
