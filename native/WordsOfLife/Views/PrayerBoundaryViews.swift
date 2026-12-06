import SwiftUI

/// Explicit review lives at the action destination. Action-time checks use these exact IDs
/// again, so a later syncing statement is never overridden by an earlier checkbox.
struct PrayerBoundaryReview: View {
    @Environment(AppModel.self) private var model
    var prayerUID: String? = nil
    var personUIDs: [String] = []
    let kind: String
    @Binding var overriding: Set<String>
    @State private var rows: [PrayerBoundarySnapshot] = []
    @State private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !rows.isEmpty {
                Label("A boundary applies", systemImage: "hand.raised").font(Theme.label)
                ForEach(rows) { row in
                    Text(row.value.statement).textSelection(.enabled)
                    Text("Stated " + row.value.on + (row.value.expiresOn.map { " · through " + $0 } ?? "") + (row.conflicted ? " · conflicting versions kept" : "")).font(.caption)
                }
                Toggle("I reviewed these statements and choose to continue this time", isOn: Binding(
                    get: { !rows.isEmpty && Set(rows.map(\.id)).isSubset(of: overriding) },
                    set: { overriding = $0 ? Set(rows.map(\.id)) : [] }
                )).accessibilityIdentifier("prayer-boundary-override")
            }
            Button("Refresh boundary statements") { load() }.font(.caption)
            if let problem { Text("Boundary check unavailable: " + problem).font(.caption); Button("Retry boundary check") { load() } }
        }.task(id: "\(model.revision)/\(prayerUID ?? "")/\(personUIDs.joined(separator: ","))/\(kind)") { load() }
    }
    private func load() {
        do {
            let day = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key
            rows = try model.actions.activePrayerBoundaries(prayerUID: prayerUID, personUIDs: personUIDs, kind: kind, on: day)
            overriding.formIntersection(Set(rows.map(\.id))); problem = nil
        } catch { rows = []; overriding = []; problem = error.localizedDescription }
    }
}

struct PrayerBoundaryPanel: View {
    @Environment(AppModel.self) private var model
    let item: PrayerItem
    @State private var rows: [PrayerBoundarySnapshot] = []
    @State private var presenting = false
    @State private var editing: PrayerBoundarySnapshot?
    /// The open statement's writing, here and not in the editor: the sheet's contents can be built
    /// again under it, and the editor's own state went with them (lane boundary-escape).
    @State private var draft = PrayerBoundaryDraft()
    @State private var expanded = false
    @State private var problem: String?
    var body: some View {
        DisclosureGroup("Contact and disclosure boundaries", isExpanded: $expanded) {
            Text("Record a dated statement selected here. These statements stay in Words of Life; People manages its own contact preferences.").font(.caption).foregroundStyle(Theme.muted)
            ForEach(rows) { row in
                Button { editing = row; draft = PrayerBoundaryDraft(); presenting = true } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.value.statement)
                        Text(scopeLabel(row)).font(.caption)
                        Text(statementSummary(row)).font(.caption)
                    }
                }.buttonStyle(.borderless)
            }
            Button("Add boundary statement…") { editing = nil; draft = PrayerBoundaryDraft(); presenting = true }
            if let problem { Text(problem).font(.caption); Button("Retry boundaries") { load() } }
        }.task(id: "\(model.revision)/\(expanded)") { if expanded { load() } }
            .sheet(isPresented: $presenting) { PrayerBoundaryEditor(item: item, existing: editing, versions: rows, draft: $draft) }
    }
    private func load() {
        do {
            rows = try model.actions.editablePrayerBoundaries(prayerUID: item.id); problem = nil
        } catch { rows = []; problem = error.localizedDescription }
    }
    private func scopeLabel(_ row: PrayerBoundarySnapshot) -> String {
        guard let uid = row.value.personUID.flatMap(PrayerRoute.personUID) else {
            return row.prayerUID == item.id ? "This request" : "Original merged request: " + (row.prayerUID ?? "Unavailable")
        }
        if uid == item.details?.personUID.flatMap(PrayerRoute.personUID) { return "Recipient: " + (item.details?.personName ?? "") }
        if uid == item.details?.requestedByUID.flatMap(PrayerRoute.personUID) { return "Requester: " + (item.details?.requestedByName ?? "") }
        return model.pulse.prayerPersonNames[uid].map { "Person: " + $0 } ?? "Saved person's prayers"
    }
    private func statementSummary(_ row: PrayerBoundarySnapshot) -> String {
        var text = row.value.on
        if let expiry = row.value.expiresOn { text += " · through " + expiry } else { text += " · no expiry" }
        text += " · " + row.value.kinds.joined(separator: ", ")
        if row.value.removed { text += " · removed" }
        if row.conflicted { text += " · compare versions" }
        return text
    }
}

/// What the statement editor holds while it's open, kept by the panel that opened it. On the iPad a
/// hardware key's Escape (the keyboard changing under the sheet) built the sheet's contents again: an
/// editor keeping its own state came back empty, the typed statement gone, and a further Escape then
/// closed it unasked, having nothing to lose (lane boundary-escape, 2026-11-12).
struct PrayerBoundaryDraft: Equatable {
    var value = PrayerSchema.Boundary(statement: "", on: "", kinds: ["sharing"])
    var original = PrayerSchema.Boundary(statement: "", on: "", kinds: ["sharing"])
    var targetUID = UUID().uuidString.lowercased()
    var resolving = false
    var ready = false
}

private struct PrayerBoundaryEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    let existing: PrayerBoundarySnapshot?
    let versions: [PrayerBoundarySnapshot]
    @Binding var draft: PrayerBoundaryDraft
    @State private var problem: String?
    private var value: PrayerSchema.Boundary { get { draft.value } nonmutating set { draft.value = newValue } }
    private var original: PrayerSchema.Boundary { get { draft.original } nonmutating set { draft.original = newValue } }
    private var targetUID: String { get { draft.targetUID } nonmutating set { draft.targetUID = newValue } }
    private var resolving: Bool { draft.resolving }
    private var ready: Bool { get { draft.ready } nonmutating set { draft.ready = newValue } }
    private var heads: [PrayerBoundarySnapshot] { versions.filter { $0.targetUID == existing?.targetUID } }
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    var body: some View {
        PrayerJoinEditorFrame(title: "Boundary statement", dirty: value != original, problem: problem,
                             canSave: ready && !value.statement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !value.kinds.isEmpty,
                             save: save) {
            Text("Write the person's expressed preference, rather than a classification of them.").font(.caption)
            TextEditor(text: $draft.value.statement).frame(minHeight: 110).accessibilityIdentifier("prayer-boundary-statement")
            PrayerDayPicker(title: "Statement day", day: $draft.value.on, zone: zone)
            Toggle("Has an expiry", isOn: Binding(get: { value.expiresOn != nil }, set: { value.expiresOn = $0 ? value.on : nil }))
            if value.expiresOn != nil {
                PrayerDayPicker(title: "Through day", day: Binding(get: { value.expiresOn ?? value.on }, set: { value.expiresOn = $0 }), zone: zone)
            }
            Picker("Applies to", selection: Binding(get: { value.personUID ?? "" }, set: { value.personUID = $0.isEmpty ? nil : $0 })) {
                Text(existing?.prayerUID.map { $0 == item.id ? "This request" : "Original merged request: " + $0 } ?? "This request").tag("")
                if let uid = item.details?.personUID { Text("Recipient's prayers here").tag(uid) }
                if let uid = item.details?.requestedByUID, uid != item.details?.personUID { Text("Requester's prayers here").tag(uid) }
                if let uid = value.personUID, uid != item.details?.personUID && uid != item.details?.requestedByUID { Text("Saved person ID").tag(uid) }
            }.disabled(existing != nil)
            ForEach([("sharing", "No sharing"), ("invitation", "No invitations"), ("text-discussion", "No text discussion"), ("contact", "No contact")], id: \.0) { kind, label in
                Toggle(label, isOn: Binding(get: { value.kinds.contains(kind) }, set: { on in
                    value.kinds.removeAll { $0 == kind }; if on { value.kinds.append(kind) }
                }))
            }
            if existing != nil { Toggle("Remove statement (keep earlier writing)", isOn: $draft.value.removed) }
            if heads.count > 1 {
                ForEach(heads) { row in Text(row.value.statement + " · " + row.value.on + (row.value.removed ? " · removed" : "")) }
                Toggle("Resolve these shown versions with this statement", isOn: $draft.resolving)
            }
            Text("Conflicting suggestions are suppressed. A manual contact or copy asks you to review the statement and choose an override for that action.").font(.caption).foregroundStyle(Theme.muted)
        }.onAppear {
            guard !ready else { return }
            if let existing { value = existing.value; targetUID = existing.targetUID }
            else {
                value.on = (try? model.actions.prayerDay(at: model.prayerClockDate(.now)).key) ?? ""
                // Each new statement has independent scope, expiry and immutable history.
            }
            original = value; ready = true
        }
    }
    private func save() {
        do {
            let target = existing?.targetUID ?? PrayerBoundaryTarget.make(prayerUID: value.personUID == nil ? item.id : nil, statementUID: targetUID)
            _ = try model.actions.saveReviewedPrayerBoundary(targetUID: target, value: value, observed: Set(heads.map(\.id)), baseUID: existing?.id, resolving: resolving, parentUID: item.id)
            model.changed(); dismiss()
        } catch { problem = error.localizedDescription }
    }
}

