import SwiftUI

/// Your own writing in the Obsidian vault, into the study (VaultImport.swift; the web app's
/// src/VaultImport.tsx): each document with the passage it would go on (choose another where it
/// cites several), its notebook, and whether it's already in; then bring the chosen ones in.
struct VaultImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<Int>?
    @State private var passage: [Int: String] = [:]
    @State private var report: VaultImport.Report?

    var body: some View {
        let items = model.vault.importItems()
        let have = model.vaultBroughtIn()
        let ready = items.filter { have[$0.path] == nil && $0.passage != nil }
        let picked = ready.filter { (chosen ?? Set(ready.map(\.id))).contains($0.id) }
        VStack(spacing: 0) {
            HStack {
                Text("Your own writing, into your study").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
            List {
                Text("Each document becomes a note on one passage it cites, filed in a notebook and tagged #\(VaultImport.tag), so Daily Review, On this day and related notes can find it. Choose the passage where it cites several. The vault isn’t changed: edit the notes here from now on. Each ends with the file it came from, so bringing them in again skips those already in.")
                    .font(.callout).foregroundStyle(.secondary)
                if items.isEmpty {
                    Text("The Obsidian vault hasn’t been read with your own writing yet. Open the web app once (it reads the vault again when it starts), or run python3 -m server.vault.")
                        .font(.callout)
                }
                let kinds = items.map(\.card.kindName).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                ForEach(kinds, id: \.self) { kind in
                    Section(kind == "Verse note" ? "Verse notes" : kind == "Research" ? kind : kind + "s") {
                        ForEach(items.filter { $0.card.kindName == kind }) { item in
                            row(item, noteUID: have[item.path], picked: picked.contains { $0.id == item.id })
                        }
                    }
                }
                if let report {
                    Section {
                        Text("Brought in \(report.added)" + (report.already > 0 ? "; \(report.already) already in your study" : ""))
                        ForEach(report.problems, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
                    }
                }
            }
            HStack {
                Text("\(items.count - ready.count - items.filter { $0.passage == nil }.count) already in your study · \(ready.count) to bring in")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(ready.isEmpty ? "Everything is in your study" : "Bring \(picked.count) into my study") {
                    report = model.bringInVault(picked.map { ($0, passage[$0.id]) })
                    chosen = nil
                }
                .buttonStyle(.borderedProminent)
                .disabled(picked.isEmpty)
            }
            .padding()
        }
        .sheetSize(minWidth: 560, minHeight: 560)
    }

    @ViewBuilder
    private func row(_ item: VaultImport.Item, noteUID: String?, picked: Bool) -> some View {
        let ready = noteUID == nil && item.passage != nil
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { ready && picked }, set: { on in
                var set = chosen ?? Set(model.vault.importItems().filter { model.vaultBroughtIn()[$0.path] == nil && $0.passage != nil }.map(\.id))
                if on { set.insert(item.id) } else { set.remove(item.id) }
                chosen = set
            }))
            .labelsHidden()
            .disabled(!ready)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.card.title).font(.callout.weight(.semibold))
                Text("\(item.words) word\(item.words == 1 ? "" : "s") · notebook \(item.notebook)" + (item.card.date.map { " · \($0)" } ?? ""))
                    .font(.caption2).foregroundStyle(.secondary)
                if let noteUID {
                    Button {
                        if let note = model.actions.note(noteUID) {
                            dismiss()
                            model.reveal(note)
                        }
                    } label: { Label("In your study", systemImage: "checkmark") }
                    .font(.caption).buttonStyle(.borderless)
                } else if item.passages.count > 1 {
                    Picker("On", selection: Binding(get: { passage[item.id] ?? item.passage ?? "" }, set: { passage[item.id] = $0 })) {
                        ForEach(item.passages) { p in Text(p.label + (p.count > 1 ? " (cited \(p.count)×)" : "")).tag(p.key) }
                    }
                    .pickerStyle(.menu)
                    .font(.caption)
                    .fixedSize()
                } else if let only = item.passages.first {
                    Text("On \(only.label)").font(.caption).foregroundStyle(Theme.accent)
                } else {
                    Text(item.reason ?? "Names no passage to put it on").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .opacity(ready || noteUID != nil ? 1 : 0.6)
    }
}
