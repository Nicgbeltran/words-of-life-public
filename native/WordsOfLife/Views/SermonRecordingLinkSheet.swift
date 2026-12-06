import SwiftUI

/// A fresh request gives each opening its own stable text-field state.
struct SermonRecordingLinkRequest: Identifiable {
    let id = UUID()
    var initial = ""
}

struct SermonRecordingLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    let save: (String) -> Bool

    init(initial: String = "", save: @escaping (String) -> Bool) {
        _text = State(initialValue: initial)
        self.save = save
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Paste link").font(.headline)
            TextField("Recording link", text: $text, prompt: Text("Recording link"))
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("sermonRecordingLink")
                .onSubmit(finish)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("sermonRecordingCancel")
                Button("Set Recording", action: finish)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("sermonRecordingSet")
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .modifier(SheetSize(minWidth: 340, minHeight: nil))
    }
    private func finish() {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty, save(link) else { return }
        dismiss()
    }
}
