import SwiftUI

/// The chapter's reversible removals, alongside the same leaves on Bible and book pages.
struct RemovedLeaves: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tileFront) private var tileFront
    var resource = StudyBible.id
    var book: String
    var chapter: Int
    /// Nothing on a page hidden behind its tile's front: its fetch ran after each change for a menu
    /// nobody could see (lane speed-audit-12).
    var body: some View { if tileFront { removed } }

    @ViewBuilder private var removed: some View {
        // Observe even an empty fetch: the first removal and the last restoration change
        // whether this control exists. The shared pulse also covers other windows and sync.
        let _ = model.revision
        let leaves = model.actions.leaves(resource: resource, book: book, chapter: chapter, removed: true)
        if model.historyIsNow, !leaves.isEmpty {
            Menu("Removed (\(leaves.count))") {
                ForEach(leaves, id: \.uid) { leaf in
                    Button("Restore \(leaf.title.isEmpty ? "Leaf after \(leaf.afterVerse)" : leaf.title)") {
                        model.drainPageWriting()
                        _ = model.save { try model.actions.remove(leaf, restore: true) }
                    }
                }
            }
            .font(.caption).padding(6).contentShape(Rectangle())
            .accessibilityIdentifier("leaves.removed")
        }
    }
}

struct LeafRemovalDialog: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        content.confirmationDialog("Remove the handwriting from \(model.leafRemoval.flatMap(model.actions.leaf)?.anchor.reference ?? "this passage")?", isPresented: Binding(get: { model.leafRemoval != nil }, set: { if !$0 { model.leafRemoval = nil } })) {
            Button("Remove Leaf", role: .destructive) { model.confirmLeafRemoval() }
            Button("Cancel", role: .cancel) { model.leafRemoval = nil }
        } message: { Text("The note’s words stay. Restore the leaf from Removed in this chapter.") }
    }
}

struct LeafPagesMenu: View {
    @Environment(AppModel.self) private var model
    var leaf: String
    var body: some View {
        Menu(Self.title(model.actions.leaf(leaf))) {
            if let target = model.actions.leaf(leaf) {
                ForEach(Array(model.actions.leafPages(target).enumerated()), id: \.element.0) { item in
                    Button("Page \(item.offset + 1)") { model.switchLeafPage(target, page: item.element.0) }
                }
                Button("New Page") { model.switchLeafPage(target, page: UUID().uuidString.lowercased()) }
            }
        }.accessibilityIdentifier("leaf.pages")
    }

    /// Named for where the pages are: a study board's zone's ("Zone Pages") or Book notes' ("Book Notes
    /// Pages"), else a leaf's (lane study-board-zones).
    static func title(_ leaf: WritingLeaf?) -> String {
        switch leaf?.kind {
        case StudyBoards.zoneKind?: "Zone Pages"
        case StudyBoards.openAreaKind?: "Book Notes Pages"
        default: "Leaf pages"
        }
    }
}
