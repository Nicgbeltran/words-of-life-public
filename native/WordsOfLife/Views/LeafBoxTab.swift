import SwiftUI

/// A leaf's tab (lane leaf-tabs): the drawing box while the tab is in front of its tile and its page is the
/// one being written (Model/BoxTabs.swift), and a plain page while it's behind or another page is open. One
/// view however the tab is dragged between tiles (TilesView's flat ForEach), so its canvas and Undo move
/// with it, as a sermon's do (SermonBoxTab).
struct LeafBoxTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileFront) private var front
    let leafUID: String
    /// Whether the leaf was in the study at the last change seen: its arrival is what opens a waiting tab.
    @State private var leafHere = true

    private var tab: String { TabPage.leaf(leafUID).id }

    /// The request this tab hosts. Asked first, before whether the leaf is here: a new note's first page
    /// has no leaf in the study until it's written on.
    private var mine: AppModel.DrawingRequest? {
        model.drawing.flatMap { $0.leafTab == tab ? $0 : nil }
    }

    var body: some View {
        Group {
            if let request = mine {
                DrawingSheet(request: request)
                    .id(request.id)
            } else {
                waiting
            }
        }
        .onChange(of: front, initial: true) { old, now in
            // Built in front: its window is on screen (a window that closed and came back builds its tabs again).
            if now, old == now { model.windowShownForBoxes() }
            if now { openIfFree() } else { parkSoon() }
        }
        .onChange(of: model.drawing == nil) { _, free in
            if free, front { openIfFree() }
        }
        // A leaf that wasn't on this device yet opens here when it arrives, as its waiting line says. Only on
        // its arrival: asked again at every change, a refusal's alert (written in another window, a page still
        // arriving) would come back each time.
        .onChange(of: model.revision, initial: true) { _, _ in
            let here = model.actions.leaf(leafUID) != nil
            defer { leafHere = here }
            if here, !leafHere, front, mine == nil, model.drawing == nil { openIfFree() }
        }
    }

    /// Through the model's one way in: during a launch the box waits for the first frame and the study's
    /// reading, and with another box's tab in front too the model picks which opens.
    private func openIfFree() {
        model.openLeafTabWhenFree(leafUID)
    }

    /// On the next turn: a tab dragged to another tile comes to its front there at once, and isn't behind.
    private func parkSoon() {
        DispatchQueue.main.async {
            guard model.drawing?.leafTab == tab, model.tiles.contains(tab), !model.tiles.fronts.contains(tab) else { return }
            model.parkLeafBox()
        }
    }

    /// While the box is on another page, or this leaf isn't here. Its writing isn't touched.
    @ViewBuilder private var waiting: some View {
        let leaf = model.actions.leaf(leafUID)
        if model.leafTabWaitsForLaunch(leafUID), leaf != nil, leaf?.removedAt == nil {
            // During the launch the whole waiting page is one button, as a sermon's is: a tap or a Pencil
            // stroke anywhere opens the page now. There's no canvas yet, so nothing is written or half-saved.
            Button { model.openLeafTabWhenFree(leafUID, now: true) } label: {
                face {
                    Text(model.leafTabTitle(leafUID))
                    Text("Opening the page…").foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Opening the page…")
            .accessibilityHint("Opens the page now")
            .accessibilityIdentifier("leafTab.openingPage")
        } else if leaf == nil {
            face { Text("This handwritten page isn’t on this device yet. It opens here when it arrives.") }
        } else if leaf?.removedAt != nil {
            face { Text("This leaf was removed. Restore it to write on it.") }
        } else if let name = model.boxElsewhereName {
            // The board's line and button, for the same thing (StudyBoardWriting's BoardBoxElsewhere).
            face {
                Text("Writing in \(name)")
                Button("Write Here Instead") { model.writeInLeafTabInstead(leafUID) }
                    .accessibilityIdentifier("leafTab.writeHere")
            }
        } else {
            Button { model.openLeafTabWhenFree(leafUID, now: true) } label: {
                face { Text(model.leafTabTitle(leafUID)) }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafTab.open")
        }
    }

    private func face<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 12) { content() }
            .font(Theme.label)
            .foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.page)
    }
}
