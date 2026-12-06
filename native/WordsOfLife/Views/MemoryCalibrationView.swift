#if os(iOS)
import SwiftUI

/// Explicit calibration only. Ordinary practice never writes these local captures.
struct MemoryCalibrationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var prompts: [MemoryHandwritingCalibration.Prompt] = []
    @State private var index = 0
    @State private var page = MemoryInkPage(words: 100)
    @State private var verified = false
    @State private var busy = false
    @State private var count = 0
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Copy exactly what is shown, including deliberate mistakes. Write at your usual speed.")
                        .font(Theme.small)
                    Text("These private samples stay on this device, outside study sync, backups and exports.")
                        .font(Theme.small).foregroundStyle(Theme.muted)
                    if prompts.indices.contains(index) {
                        let prompt = prompts[index]
                        Text("Page \(index + 1) of \(prompts.count) · \(prompt.reference)").font(Theme.cardTitle)
                        Text(prompt.shown).font(.reading(20)).accessibilityIdentifier("memory.calibration.prompt")
                    } else {
                        Text(prompts.isEmpty ? "Add at least four individual verses to Memory first. A memory passage can supply more than one." : "All ten pages captured.")
                            .font(Theme.cardTitle)
                    }
                    MemoryInkCanvas(page: page, identifier: "memory.calibration.canvas").frame(height: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .allowsHitTesting(!busy)
                    FlowLayout(spacing: 8) {
                        Button("Undo") { page.undo() }.buttonStyle(.pill)
                        Button(page.erasing ? "Pen" : "Eraser") { page.erasing.toggle() }.buttonStyle(.pill)
                        Button("Rewrite") { page.clear(); verified = false }.buttonStyle(.pill)
                        Button("More room") { page.height = min(6000, page.height + 800) }.buttonStyle(.pill)
                            .disabled(page.height >= 6000)
                    }.disabled(busy)
                    Toggle("I copied the shown text exactly", isOn: $verified).frame(minHeight: 44)
                        .accessibilityIdentifier("memory.calibration.verified")
                    Button(busy ? "Saving…" : "Save page and continue", action: save)
                        .buttonStyle(.prominentPill)
                        .disabled(busy || !verified || page.drawing.strokes.isEmpty || !prompts.indices.contains(index))
                        .accessibilityIdentifier("memory.calibration.save")
                    Text("\(count) saved pages").font(Theme.small).accessibilityIdentifier("memory.calibration.count")
                    if let message { Text(message).font(Theme.small).accessibilityIdentifier("memory.calibration.message") }
                    FlowLayout(spacing: 8) {
                        Button("Remove saved pages") { manage(restore: false) }.buttonStyle(.pill)
                            .accessibilityIdentifier("memory.calibration.remove")
                        Button("Restore removed pages") { manage(restore: true) }.buttonStyle(.pill)
                            .accessibilityIdentifier("memory.calibration.restore")
                        Button("Start another set") { index = 0; page.clear(); verified = false }.buttonStyle(.pill)
                    }.disabled(busy)
                }
                .padding(20).frame(minWidth: 0, maxWidth: 760, alignment: .leading)
                .frame(minWidth: 0, maxWidth: .infinity)
            }
            .navigationTitle("Calibrate handwriting")
            .toolbar { ToolbarItem { Button("Done") { dismiss() }.disabled(busy) } }
        }
        .interactiveDismissDisabled(busy)
        .task { prepare(); await refreshCount() }
        .onChange(of: page.revision) { _, _ in verified = false }
    }

    private func prepare() {
        var passages: [MemoryHandwritingCalibration.Passage] = []
        var seen: Set<String> = []
        for verse in model.memoryVerses where verse.retiredAt == nil {
            guard (try? MemoryPractice.text(verse, library: model.library)) != nil,
                  let chapter = model.library.chapter(verse.book, verse.chapter, resource: StudyBible.id) else { continue }
            for number in verse.start...verse.end {
                let reference = "\(verse.book) \(verse.chapter):\(number)"
                guard seen.insert(reference).inserted,
                      let source = chapter.verses.first(where: { $0.number == number }), !source.missing,
                      MemoryTextComparison.words(source.text).count >= 2 else { continue }
                passages.append(.init(text: source.text, reference: reference, sourceHash: chapter.sha256))
            }
        }
        prompts = MemoryHandwritingCalibration.prompts(passages)
    }
    private func refreshCount() async {
        let folder = MemoryHandwritingCalibration.folder
        do { count = try await Task.detached { try MemoryHandwritingCalibration.load(from: folder).count }.value }
        catch { message = error.localizedDescription }
    }
    private func save() {
        guard prompts.indices.contains(index), verified, !busy else { return }
        let prompt = prompts[index], snapshot = page.snapshot(), folder = MemoryHandwritingCalibration.folder
        busy = true
        Task {
            do {
                _ = try await Task.detached { try MemoryHandwritingCalibration.save(snapshot.serialized(), prompt: prompt, to: folder) }.value
                index += 1; page.clear(); verified = false
                message = "Saved locally. You can remove or restore these pages below."
                await refreshCount()
            } catch { message = "Page not saved: " + error.localizedDescription }
            busy = false
        }
    }
    private func manage(restore: Bool) {
        guard !busy else { return }; busy = true
        let folder = MemoryHandwritingCalibration.folder
        Task {
            do {
                try await Task.detached {
                    if restore { try MemoryHandwritingCalibration.restorePages(in: folder) }
                    else { try MemoryHandwritingCalibration.removePages(in: folder) }
                }.value
                message = restore ? "Removed pages restored." : "Pages removed from calibration. Restore removed pages brings them back."
                await refreshCount()
            } catch { message = error.localizedDescription }
            busy = false
        }
    }
}
#endif
