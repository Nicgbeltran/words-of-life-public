import SwiftUI

/// Layouts (decision 118, docs/lanes/tiles.md): the sidebar's Layouts row and View › Layouts. Starting
/// points set the tiles in one click; his own layouts (Save Layout…, on every device: the study
/// arrangements, renamed) and As It Was Last Closed (each device's newest five) open their tabs into
/// their tiles. One name for one thing: "Study Arrangements" is retired for "Layouts".
struct LayoutsMenuItems: View {
    /// Given, not read from the environment: the menu bar's commands don't have the window's.
    let model: AppModel

    var body: some View {
        let layouts = model.actions.arrangements()
        let current = model.currentSetup
        // The layout each device last closed on (its newest five): this one's, then the newest of
        // each other device's.
        let closed = model.actions.closedLayouts()
        let mine = closed.filter { $0.setup.closed?.deviceID == Device.id }
        var seen = Set<String>()
        let others = closed.filter { a in a.setup.closed.map { $0.deviceID != Device.id && seen.insert($0.deviceID).inserted } ?? false }
        Section("Starting Points") {
            ForEach(StartingPoint.allCases) { point in
                Button(point.name) { model.start(point) }
            }
        }
        if !layouts.isEmpty {
            Section("Your Layouts") {
                ForEach(layouts, id: \.uid) { a in
                    Button { model.use(a) } label: {
                        // The same study, whatever a line was dragged to since.
                        if a.setup.sameStudy(as: current) { Label(a.name, systemImage: "checkmark") } else { Text(a.name) }
                    }
                }
            }
        }
        if !mine.isEmpty || !others.isEmpty {
            Section("As It Was Last Closed") {
                ForEach(mine + others, id: \.uid) { a in
                    Button { model.use(a) } label: { Text(a.setup.closed?.label ?? a.name) }
                        .help(a.setup.summary(name: model.besideName))
                }
            }
        }
        Divider()
        Button("Save Layout…") { model.saveArrangement() }
        Button("Manage Layouts…") { ManageLayouts.open(model) }
    }
}

/// The sidebar's Layouts row: a menu, not a tab.
struct LayoutsMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu { LayoutsMenuItems(model: model) } label: {
            // Drawn as the rail's rows are (RailRow), not as a button.
            HStack(spacing: 8) {
                Image(systemName: "rectangle.3.group").imageScale(.medium).foregroundStyle(Theme.muted).frame(width: 20)
                    .accessibilityHidden(true)
                Text("Layouts").foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 6)
            }
            .font(.body)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .railRow()
        .accessibilityLabel("Layouts")
        .accessibilityIdentifier("layouts.menu")
    }
}
