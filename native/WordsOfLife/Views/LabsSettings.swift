import SwiftUI

/// Settings › Labs (Model/AskMyNotes.swift's Labs): early features, each off until turned on,
/// for this device only. On the Mac it's a tab of Words of Life › Settings… (AppSettings); on the
/// iPad, Labs in the reader's More.
struct LabsSettings: View {
    @AppStorage(Labs.askMyNotesKey, store: AppModel.viewDefaults) private var askMyNotes = false
    @AppStorage(Labs.askModelKey, store: AppModel.viewDefaults) private var askModel = LocalModels.Choice.automatic.rawValue
    /// What the chosen model says about itself here, worked out off the body (it reads Ollama's folder).
    @State private var status: (name: String, availability: ModelAvailability)?

    var body: some View {
        Section {
            Toggle("Ask my notes", isOn: $askMyNotes)
                .accessibilityIdentifier("labs.askMyNotes")
            Text(about)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if askMyNotes {
                Picker("Model", selection: $askModel) {
                    ForEach(LocalModels.Choice.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .accessibilityIdentifier("labs.askModel")
                if let status {
                    Label(status.availability.reason ?? "Answers come from \(status.name).",
                          systemImage: status.availability.isAvailable ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text("Labs")
        } footer: {
            Text("Early features to try. They may change or go, and nothing in your study changes when you turn one on or off.")
                .font(.caption2)
        }
        .task(id: askModel) {
            let chosen = LocalModels.model(for: LocalModels.Choice(rawValue: askModel) ?? .automatic)
            status = (chosen.name, chosen.availability)
        }
    }

    private var about: String {
        #if os(macOS)
        let opens = "Study › Ask My Notes… (⇧⌘A)"
        #else
        let opens = "More › Ask My Notes in the reader"
        #endif
        return "Ask a question and get an answer from your own notes, highlights and prayers only, each one cited so you can open it. The model runs on this \(Device.kind); nothing leaves it. Once it’s on: \(opens)."
    }
}

/// Labs on the iPad, from the reader's More.
struct LabsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { LabsSettings() }
                .navigationTitle("Labs")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("labs.done") } }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 320)
        #endif
    }
}
