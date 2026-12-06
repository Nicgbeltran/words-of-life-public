import SwiftUI

/// A sermon's tab: the drawing box while the tab is in front of its tile (Model/SermonBox.swift), and a
/// plain page while it's behind or another box is open. One view however the tab is dragged between
/// tiles (TilesView's flat ForEach), so its canvas and Undo move with it.
struct SermonBoxTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileFront) private var front
    let sermonUID: String
    @State private var olderItems: [SermonItem] = []
    @State private var sermonDisplayTitle: String = ""

    private var mine: AppModel.DrawingRequest? {
        model.drawing.flatMap { $0.sermonUID == sermonUID ? $0 : nil }
    }

    var body: some View {
        Group {
            if let request = mine {
                DrawingSheet(request: request)
                    .id(request.id)
                    .safeAreaInset(edge: .top, spacing: 0) { olderDevice }
            } else {
                waiting
            }
        }
        .onChange(of: front, initial: true) { _, now in
            if now { openIfFree() } else { parkSoon() }
        }
        .onChange(of: model.drawing == nil) { _, free in
            if free, front { openIfFree() }
        }
        .task(id: "\(sermonUID)|\(model.revision)") {
            guard let sermon = model.actions.sermon(sermonUID) else { olderItems = []; sermonDisplayTitle = ""; return }
            sermonDisplayTitle = sermon.displayTitle
            olderItems = model.actions.items(in: sermon).filter { model.actions.editedOnOlderDevice($0.note.uid) }
        }
    }

    /// Through the model's one way in (LaunchBox.swift): during a launch the box waits for the first frame and the
    /// study's reading, and the waiting page says so.
    private func openIfFree() {
        model.openSermonTabWhenFree(sermonUID)
    }

    /// On the next turn: a tab dragged to another tile comes to its front there at once, and isn't behind.
    private func parkSoon() {
        DispatchQueue.main.async {
            let id = TabPage.sermonScroll(sermonUID).id
            guard model.tiles.contains(id), !model.tiles.fronts.contains(id) else { return }
            model.parkSermonBox(sermonUID)
        }
    }

    /// While the box is on another page or this sermon is gone. Its writing isn't touched.
    ///
    /// During the launch (w1-launch-sermon) the whole waiting page is one button: a tap, a Pencil stroke anywhere on it,
    /// VoiceOver or the Mac's keyboard opens the page now. A stroke there only opens it: there's no canvas yet, so
    /// nothing is written or half-saved. The page holds no UIKit view, so a button over all of it is allowed.
    @ViewBuilder private var waiting: some View {
        if model.sermonTabWaitsForLaunch(sermonUID), model.actions.sermon(sermonUID)?.deletedAt == nil {
            Button { model.openSermonTabWhenFree(sermonUID, now: true) } label: {
                waitingFace {
                    Text(model.actions.sermon(sermonUID)?.displayTitle ?? JournalBox(sermonUID: sermonUID).map { JournalDays.title($0.day) } ?? "Sermon")
                    Text("Opening the page…").foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Opening the page…")
            .accessibilityHint("Opens the page now")
            .accessibilityIdentifier("sermon.openingPage")
        } else {
            waitingFace {
                let sermon = model.actions.sermon(sermonUID)
                // A journal day's tab never calls it a sermon (lane journal, `JournalBox`).
                let journal = JournalBox(sermonUID: sermonUID)
                if sermon?.deletedAt != nil {
                    Text(journal == nil ? "This sermon is in the Trash. Restore it from Sermons I Heard to write in it." : JournalBox.inTrash)
                } else if let name = model.boxElsewhereName {
                    // The board's and a leaf's tab's line and button, for the same thing (lane leaf-tabs): the
                    // open page goes behind, saved, and this sermon's (or this journal day's) opens here.
                    Text("Writing in \(name)")
                    Button("Write Here Instead") { model.writeInSermonTabInstead(sermonUID) }
                        .accessibilityIdentifier("sermon.writeHere")
                } else {
                    Text(sermon?.displayTitle ?? journal.map { JournalDays.title($0.day) } ?? "Sermon")
                }
            }
        }
    }

    private func waitingFace<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 12) { content() }
            .font(Theme.label)
            .foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.page)
    }

    /// A page edited on a device from before the leaves (its older revision has a drawing link).
    @ViewBuilder private var olderDevice: some View {
        if !olderItems.isEmpty {
            ForEach(olderItems, id: \.note.uid) { item in
                Button("Edited on an older device") {
                    guard let old = model.actions.legacyNoteDrawings(item.note).first else {
                        model.message = "That older revision has no drawing link. Earlier Versions keeps its history."; return
                    }
                    model.openNoteLeaf(item.note, drawingUID: old)
                }
                .font(.caption)
                .padding(.vertical, 4)
                .accessibilityIdentifier("leaf.olderDevice")
                .accessibilityLabel("Edited on an older device. Open handwritten page for " + (item.note.title.isEmpty ? sermonDisplayTitle : item.note.title))
            }
        }
    }
}

/// The pages of a sermon's writing, across its leaves: Page 1, Page 2, and a new one.
struct SermonPagesMenu: View {
    @Environment(AppModel.self) private var model
    let sermonUID: String

    var body: some View {
        Menu {
            if let sermon = model.actions.sermon(sermonUID) {
                ForEach(Array(model.actions.sermonPageList(sermonUID).enumerated()), id: \.offset) { item in
                    Button("Page \(item.offset + 1)") { model.openSermonBox(sermon, leaf: item.element.leaf, page: item.element.page) }
                }
                Button("New Page") { model.openSermonBox(sermon, newPage: true) }
                // The scroll's ▶︎ beside each stretch (decision 175), for the page open.
                if model.actions.recording(of: sermon)?.choice != nil {
                    Divider()
                    Button("Listen from This Page") { model.listenFromSermonPage(sermon) }
                        .accessibilityIdentifier("sermon.listenFromPage")
                }
            }
        } label: {
            Label("Pages", systemImage: "doc.on.doc").labelStyle(.titleAndIcon).font(Theme.small)
        }
        .fixedSize()
        .accessibilityIdentifier("sermon.pages")
    }
}
