import SwiftUI
import SwiftData

/// Handwriting found by a search, its words read on this device, and his corrections (idea 56 of
/// docs/newcomer-walkthrough.md; HandwritingReading.swift, HandwritingIndex.swift).

/// In All notes, a note found by words in its handwriting: the words as read (or as he corrected
/// them), said to be so, and the part of the page they're on.
struct HandwritingFound: View {
    @Environment(AppModel.self) private var model
    let note: Note
    let match: (drawingUID: String, line: HandwritingReading.Line?, text: String, corrected: Bool)
    @State private var correcting = false
    @State private var preview: HandwritingStrip?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label("In the handwriting: “\(match.text)”", systemImage: "scribble")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                Text(match.corrected ? "your words" : "recognized")
                    .font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                    .background((match.corrected ? Theme.accent : Color.blue).opacity(0.13), in: Capsule())
                    .help(match.corrected ? "Words you gave this handwriting" : "Read from the handwriting on this device: it may be wrong. Correct… puts it right.")
                Spacer(minLength: 0)
                Button("Correct…") { correcting = true }
                    .font(.caption2).buttonStyle(.borderless)
            }
            // The strip is cropped and rasterized on a worker.
            if let preview {
                HandwritingStripView(strip: preview).frame(maxHeight: 90, alignment: .leading)
                    .accessibilityLabel("The handwriting found: \(match.text)")
            }
        }
        .sheet(isPresented: $correcting) { HandwritingCorrectionSheet(drawingUID: match.drawingUID) }
        .task(id: "\(match.drawingUID)|\(match.line?.text ?? "")|\(match.line?.x ?? 0)|\(match.line?.y ?? 0)") {
            let uid = match.drawingUID, line = match.line
            let bytes = model.actions.fetch(Drawing.self, #Predicate { $0.uid == uid }).first.flatMap(model.actions.drawingBytes)
            let prepared = await LatestSearch.onWorker { () -> HandwritingStrip? in
                guard let bytes, let data = try? DrawingFormat.decode(bytes), let line else { return nil }
                return HandwritingStrip.make(data, around: line.box)
            }
            guard !Task.isCancelled else { return }; preview = prepared
        }
    }


}

/// Under a drawing in the note being written: what its handwriting reads as, and Correct….
struct HandwritingRow: View {
    @Environment(AppModel.self) private var model
    let drawingUID: String
    @State private var correcting = false

    var body: some View {
        let _ = model.handwritingIndex?.version
        let words = model.handwriting(drawingUID)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "text.viewfinder").foregroundStyle(.secondary)
            Group {
                if let words, !words.text.isEmpty {
                    Text((words.corrected ? "Searched as your words: " : "Searched as recognized: ")
                         + "“" + words.text.split(whereSeparator: \.isNewline).joined(separator: " / ") + "”")
                } else if words != nil {
                    Text("No handwriting recognized on this page")
                } else {
                    Text("The handwriting is read for search in the background, once you stop writing")
                }
            }
            .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
            if words != nil { Button("Correct…") { correcting = true }.font(.caption2).buttonStyle(.borderless) }
        }
        .sheet(isPresented: $correcting) { HandwritingCorrectionSheet(drawingUID: drawingUID) }
    }
}

/// His words for a page of handwriting: the page, what this device read, and a box to put it
/// right. Saved as a correction in the study (synced); the ink is never changed.
struct HandwritingCorrectionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let drawingUID: String
    @State private var text = ""
    @State private var started = false
    @State private var preview: HandwritingStrip?

    var body: some View {
        let recognized = model.handwritingIndex?.lines(drawingUID).map(HandwritingReading.text) ?? ""
        let fixed = model.handwritingCorrectionsLookup()[drawingUID] ?? ""
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Words for this handwriting").font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }
            }
            if let preview { HandwritingStripView(strip: preview).frame(maxHeight: 260) }
            Text("Recognized on this device").font(.caption.bold()).foregroundStyle(.secondary)
            Text(recognized.isEmpty ? "Nothing recognized" : recognized)
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .lineLimit(6)
            Text("Your words (what search finds; the handwriting stays as written)").font(.caption.bold()).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body)
                .frame(minHeight: 110)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
            HStack {
                if !fixed.isEmpty {
                    Button("Use the recognized words") { keep("", recognized) }
                        .help("Search the handwriting as recognized again (your words stay in its history)")
                }
                Spacer()
                Button("Save my words") { keep(text, recognized) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || text.trimmingCharacters(in: .whitespacesAndNewlines) == (fixed.isEmpty ? recognized : fixed))
            }
        }
        .padding()
        .sheetSize(minWidth: 520, minHeight: 520)
        .task(id: drawingUID) {
            let uid = drawingUID
            let bytes = model.actions.fetch(Drawing.self, #Predicate { $0.uid == uid }).first.flatMap(model.actions.drawingBytes)
            let prepared = await LatestSearch.onWorker { () -> HandwritingStrip? in
                guard let bytes, let data = try? DrawingFormat.decode(bytes) else { return nil }; return HandwritingStrip.make(data)
            }
            guard !Task.isCancelled else { return }; preview = prepared
        }
        .onAppear {
            guard !started else { return }
            started = true
            text = fixed.isEmpty ? recognized : fixed
        }
    }

    private func keep(_ words: String, _ recognized: String) {
        if model.save({ try model.actions.correctHandwriting(drawingUID, to: words, recognized: recognized) }) {
            model.message = words.isEmpty ? "The handwriting is searched as recognized again" : "Your words for the handwriting are kept"
            dismiss()
        }
    }
}
