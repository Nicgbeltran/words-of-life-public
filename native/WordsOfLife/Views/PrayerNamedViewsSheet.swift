import SwiftUI

struct PrayerNamedViewsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: PrayerUI.Filter
    @Binding var grouped: Bool
    @State private var views: [PrayerWU2.NamedChoice] = []
    @State private var name = ""
    @State private var problem: String?
    @State private var removing: PrayerWU2.NamedChoice?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Saved filters, sorting and grouping sync across your devices. Selecting a view changes only what is shown.").font(.callout)
                    ForEach(views) { view in
                        if view.heads.contains(where: { !$0.value.removed }) {
                            VStack(alignment: .leading, spacing: 8) {
                                if view.heads.count > 1 { Text("Conflicting named views — compare each saved choice").font(Theme.label) }
                                ForEach(view.heads) { head in
                                    if !head.value.removed {
                                        Button(head.value.name) {
                                            do { (filter, grouped) = try PrayerWU2.selection(head.value); dismiss() } catch { problem = error.localizedDescription }
                                        }
                                        Text(head.value.definition.keys.sorted().map { $0 + ": " + (head.value.definition[$0] ?? "") }.joined(separator: " · ")).font(.caption).textSelection(.enabled)
                                    } else { Text("A saved version removed this view") }
                                }
                                Button("Remove this named view…", role: .destructive) { removing = view }
                            }.studyCard(.prayer)
                        }
                    }
                    Text("Save current filters, sorting and grouping").font(Theme.label)
                    TextField("View name (up to 100 characters)", text: $name).textFieldStyle(.roundedBorder)
                    Text("Status: \(filter.status) · Category: \(filter.category) · Priority: \(filter.priority) · Sort: \(filter.sort.rawValue)")
                    Text("Search: " + filter.search).textSelection(.enabled)
                    Button("Save synced named view") {
                        do {
                            _ = try model.actions.savePrayerView(uid: UUID().uuidString.lowercased(), .init(name: name.trimmingCharacters(in: .whitespacesAndNewlines), definition: PrayerWU2.definition(filter, grouped: grouped)), from: nil)
                            model.changed(); dismiss()
                        } catch { problem = error.localizedDescription }
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 100)
                    if let problem { Text(problem); Button("Retry", action: load) }
                }.padding(20)
            }.navigationTitle("Named prayer views")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 420, minHeight: 480)
            .task(id: model.revision) { load() }
            .confirmationDialog("Remove this compared named view?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                if let view = removing { Button("Remove these compared versions", role: .destructive) {
                    do {
                        try model.actions.prayerTransaction {
                            try model.actions.prayerWU2Check(PrayerNamedView.self, target: view.id, observed: view.heads.map(\.id))
                            guard var value = view.heads.first?.value else { return }; value.removed = true
                            _ = try model.actions.savePrayerVersion(PrayerNamedView.self, targetUID: view.id, payload: value, from: view.heads.first?.id, resolving: view.heads.map(\.id))
                        }
                        model.changed(); removing = nil; load()
                    } catch { problem = error.localizedDescription }
                } }
            } message: { Text("The versions shown above remain in history. Requests and prayer records stay unchanged.") }
    }
    private func load() { do { views = try model.actions.prayerWU2Views(); problem = nil } catch { problem = error.localizedDescription } }
}
