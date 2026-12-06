import SwiftUI

// Manuscripts and sermon preparations in the app's one Trash page (lane w1-writing, integrator
// change 4), restored there; and their pages as sheets on the iPhone.

struct WritingTrashSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.revision
        let preps = model.actions.sermonPreps(trash: true).filter { $0.deletedAt != nil }
        // A preparation's manuscript goes to Trash and back with it, so it's listed under it only.
        let manuscripts = model.actions.manuscripts(trash: true).filter { m in
            m.deletedAt != nil && (m.prepUID.isEmpty || !preps.contains { $0.uid == m.prepUID })
        }
        if !preps.isEmpty {
            Section("Sermon preparations") {
                ForEach(preps, id: \.uid) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.displayTitle).font(Theme.cardTitle)
                            Text("Moved to Trash " + (p.deletedAt ?? .now).formatted(date: .abbreviated, time: .shortened)).font(Theme.small).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Restore") { model.save { try model.actions.trashSermonPrep(p.uid, restore: true) } }
                            .accessibilityIdentifier("trash.restorePrep." + p.uid)
                    }
                }
            }
        }
        if !manuscripts.isEmpty {
            Section("Manuscripts") {
                ForEach(manuscripts, id: \.uid) { m in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(m.title).font(Theme.cardTitle)
                            Text("Moved to Trash " + (m.deletedAt ?? .now).formatted(date: .abbreviated, time: .shortened)).font(Theme.small).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Restore") { model.save { try model.actions.trashManuscript(m.uid, restore: true) } }
                            .accessibilityIdentifier("trash.restoreManuscript." + m.uid)
                    }
                }
            }
        }
    }
}

extension View {
    /// The iPhone's sheet for a manuscript or preparation page (Mac and iPad open tabs).
    func writingSheet() -> some View { modifier(WritingSheetModifier()) }
}

private struct WritingSheetModifier: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var writing = model.writing
        content.sheet(item: $writing.sheet) { sheet in
            Group {
                switch sheet.page {
                case .manuscripts: ManuscriptsList()
                case .manuscript(let uid): ManuscriptPage(uid: uid)
                case .sermonPreps: SermonPrepShelf()
                case .sermonPrep(let uid): SermonPrepPage(uid: uid)
                default: EmptyView()
                }
            }
            .background(Theme.page)
        }
    }
}
