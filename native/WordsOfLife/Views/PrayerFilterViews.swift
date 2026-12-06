import SwiftUI

extension ToggleStyle where Self == SwitchToggleStyle {
    static var checkboxCompat: SwitchToggleStyle { SwitchToggleStyle() }
}
struct PrayerFilterControls: View {
    @Environment(AppModel.self) private var model
    @State private var savedViews: [PrayerWU2.NamedChoice] = []
    @State private var viewProblem: String?
    @Binding var filter: PrayerUI.Filter
    var people: [Prayers.Person]
    @Binding var groupPeople: Bool
    @State private var namedViews = false
    @Binding var focusSearch: Bool
    @FocusState private var searching: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search titles, people, requests, developments and answers", text: $filter.search).textFieldStyle(.roundedBorder).accessibilityIdentifier("prayer-search").focused($searching)
            FlowLayout(spacing: 10) {
                Picker("Status", selection: $filter.status) { ForEach(["all", "active", "resting", "answered", "situation-changed", "no-longer-current", "removed"], id: \.self) { Text($0 == "removed" ? "Prayer Trash" : PrayerWU2.stateLabel($0)).tag($0) } }
                Picker("Category", selection: $filter.category) { Text("All categories").tag("all"); ForEach(Prayers.categories, id: \.self) { Text($0.capitalized).tag($0) } }
                Picker("Priority", selection: $filter.priority) { Text("All priorities").tag("all"); ForEach(Prayers.priorities, id: \.self) { Text($0.capitalized).tag($0) } }
                Picker("Person", selection: $filter.person) { Text("Everyone").tag("all"); ForEach(people) { Text($0.name).tag($0.uid ?? "name/" + $0.name) } }
                Picker("Pin", selection: $filter.schedule) { Text("Any schedule").tag("all"); Text("No fixed day").tag("none"); Text("Weekday pin").tag("weekday"); Text("Date pin").tag("date"); Text("Richer schedule").tag("richer") }
                Picker("Source", selection: $filter.source) { Text("All sources").tag("all"); Text("Standalone").tag("request"); Text("Typed note").tag("typed"); Text("Handwriting").tag("ink") }
                Picker("Sort", selection: $filter.sort) { ForEach(PrayerUI.Sort.allCases, id: \.self) { Text(label($0)).tag($0) } }
                Toggle("Group by person or subject", isOn: $groupPeople)
                Button("Clear filters") { filter = .init() }
            }
            Menu("Choose a saved prayer view") {
                ForEach(savedViews) { choice in
                    if choice.heads.count == 1, let head = choice.heads.first, !head.value.removed {
                        Button(head.value.name) { do { (filter, groupPeople) = try PrayerWU2.selection(head.value) } catch { viewProblem = error.localizedDescription } }
                    }
                }
            }
            if let viewProblem { Text(viewProblem).font(.caption) }
            Button("Named prayer views…") { namedViews = true }
        }.frontTask(id: "\(model.revision)") { do { savedViews = try model.actions.prayerWU2Views(); viewProblem = nil } catch { viewProblem = error.localizedDescription } }.onChange(of: focusSearch) { searching = focusSearch }.onChange(of: searching) { focusSearch = searching }.sheet(isPresented: $namedViews) { PrayerNamedViewsSheet(filter: $filter, grouped: $groupPeople) }
    }
    private func label(_ sort: PrayerUI.Sort) -> String {
        switch sort { case .title: return "Title"; case .person: return "Person / subject"; case .created: return "Created day"; case .lastPrayed: return "Longest since prayer recorded"; case .priority: return "Priority" }
    }
}
