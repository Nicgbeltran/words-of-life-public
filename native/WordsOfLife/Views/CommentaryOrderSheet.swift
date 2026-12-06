import SwiftUI

/// Your works (lane Commentary order): the works he picked at the top, dragged into his order (the
/// iPad's list stays in edit mode for its handles) or moved to the top, and every other commentary
/// below in the library's order, a tick adding it. Each change is kept at once (CommentaryOrder,
/// synced), so a sheet swiped away loses nothing.
struct CommentaryOrderSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The stack shows Your order once he has changed his works.
    let reordered: () -> Void

    var body: some View {
        let works = model.commentaryWorks
        let byID = Dictionary(works.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let template = model.commentaryOrder
        let yours = template.works.filter { byID[$0] != nil }
        let others = works.filter { !template.works.contains($0.id) }
        NavigationStack {
            List {
                Section {
                    if yours.isEmpty {
                        Text("None yet: tick works below. They come first on every verse, in the order you drag them into here.")
                            .font(.callout).foregroundStyle(Theme.muted)
                    }
                    ForEach(yours, id: \.self) { id in
                        if let work = byID[id] { row(work, yours: true, first: id == yours.first) }
                    }
                    .onMove { from, to in
                        var moved = yours
                        moved.move(fromOffsets: from, toOffset: to)
                        // Ids the library no longer has keep their place at the end.
                        save(CommentaryOrder.Template(works: moved + template.works.filter { byID[$0] == nil }))
                    }
                } header: {
                    Text("Your works · \(yours.count)")
                }
                Section {
                    ForEach(others) { work in row(work, yours: false, first: false) }
                } header: {
                    Text("Other works, in the library's order")
                } footer: {
                    Text("Your works come first in Every source on this verse, At a glance and the commentary chips, Your works shows only them, and Verse by verse mixes them through the chapter. Kept on all your devices.")
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
            .navigationTitle("Your Works")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("commentary-order-done")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 520, idealHeight: 640)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commentary-order-sheet")
    }

    private func row(_ work: OpenLibrary.Source, yours: Bool, first: Bool) -> some View {
        HStack(spacing: 10) {
            Button { save(model.commentaryOrder.choosing(work.id, !yours)) } label: {
                Image(systemName: yours ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(yours ? ContentKind.commentary.color : Theme.faint)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(yours ? "\(work.short), in your works; take out" : "Add \(work.short) to your works")
            .accessibilityIdentifier("commentary-order-tick-\(work.id)")
            VStack(alignment: .leading, spacing: 1) {
                Text(work.short).font(Theme.label).foregroundStyle(Theme.ink).lineLimit(1)
                if work.name != work.short {
                    Text(work.name).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if yours && !first {
                Button { save(model.commentaryOrder.movingToTop(work.id)) } label: {
                    Image(systemName: "arrow.up.to.line").frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.muted)
                .help("Move \(work.short) to the top")
                .accessibilityLabel("Move \(work.short) to the top")
                .accessibilityIdentifier("commentary-order-top-\(work.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commentary-order-row-\(work.id)")
    }

    private func save(_ template: CommentaryOrder.Template) {
        model.setCommentaryOrder(template)
        reordered()
    }
}
