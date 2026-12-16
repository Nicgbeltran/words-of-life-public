import SwiftUI

/// Voice-to-Verse Quick Capture page (Wave 5, Decision 213).
/// Dictate on-device (or type), auto-detect spoken Scripture references ("Romans chapter 8 verse 28",
/// "First John 4:8"), preview & edit the exact note text, and save directly onto that verse via `StudyActions`.
struct VoiceCapturePage: View {
    @Environment(AppModel.self) private var model
    let close: () -> Void

    @State private var savedMessage: String? = nil

    private var recorder: VoiceCaptureRecorder { model.voiceCapture }
    private var bookTuples: [(name: String, chapters: Int)] {
        model.books.map { (name: $0.name, chapters: $0.chapters) }
    }
    private var bookNames: [String] { model.books.map(\.name) }

    private var parsed: VoiceToVerse.ParsedCapture {
        VoiceToVerse.parse(recorder.transcript, books: bookTuples)
    }

    private func targetRef(from parsed: VoiceToVerse.ParsedCapture) -> PassageRef {
        if !recorder.overridePassage, let detected = parsed.reference {
            return detected
        }
        let b = recorder.selectedBook.isEmpty ? model.location.book : recorder.selectedBook
        return PassageRef(
            book: b,
            chapter: max(1, recorder.selectedChapter),
            verse: max(1, recorder.selectedStart),
            endVerse: recorder.selectedEnd > recorder.selectedStart ? recorder.selectedEnd : nil
        )
    }

    private func noteBodyToSave(from parsed: VoiceToVerse.ParsedCapture) -> String {
        if recorder.overridePassage {
            return recorder.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var targetRef: PassageRef { targetRef(from: parsed) }

    /// Exact note body that Save will write (verbatim original text when manually overriding, or
    /// the original text with only a leading spoken reference prefix trimmed).
    private var noteBodyToSave: String { noteBodyToSave(from: parsed) }

    var body: some View {
        @Bindable var draft = model.voiceCapture
        let parsedNow = parsed
        let targetNow = targetRef(from: parsedNow)
        let bodyNow = noteBodyToSave(from: parsedNow)
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Voice-to-Verse Quick Capture",
                subtitle: "Dictate strictly on-device (or type a thought). Mention any verse — like “Romans chapter 8 verse 28” — and Words of Life attaches your note straight to it."
            )

            HStack(spacing: 12) {
                Button {
                    draft.toggle()
                } label: {
                    Label(draft.isRecording ? "Stop Dictating" : (draft.transcript.isEmpty ? "Start Dictation" : "Continue Dictating"),
                          systemImage: draft.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(draft.isRecording ? .red : Theme.accent)
                .accessibilityIdentifier("voiceCapture.record")

                if !draft.transcript.isEmpty {
                    Button("Clear") {
                        draft.clearDraft()
                        savedMessage = nil
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
            }

            if let status = draft.statusMessage {
                Label(status, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("SPOKEN OR TYPED NOTE").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                TextEditor(text: Binding(
                    get: { draft.transcript },
                    set: { newValue in
                        if newValue != draft.transcript {
                            draft.userDidEditTranscript()
                            draft.transcript = newValue
                        }
                    }
                ))
                    .font(.reading(15))
                    .frame(minHeight: 130)
                    .padding(8)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.rule, lineWidth: 0.6))
                    .accessibilityIdentifier("voiceCapture.editor")
            }

            // Detected target verse card with exact Save preview and optional manual adjustment.
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: parsedNow.reference != nil && !draft.overridePassage ? "sparkles" : "book.closed")
                        .foregroundStyle(Theme.accent)
                    Text(parsedNow.reference != nil && !draft.overridePassage
                         ? "Detected verse: \(targetNow.formatted)"
                         : "Target verse: \(targetNow.formatted)")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Toggle("Adjust verse", isOn: $draft.overridePassage)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if !bodyNow.isEmpty, bodyNow != draft.transcript.trimmingCharacters(in: .whitespacesAndNewlines) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Note text that will be saved:")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(bodyNow)
                            .font(.caption)
                            .foregroundStyle(Theme.ink)
                    }
                    .padding(.top, 2)
                }

                if draft.overridePassage {
                    HStack(spacing: 8) {
                        Picker("Book", selection: $draft.selectedBook) {
                            ForEach(bookNames, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        Stepper("Ch \(draft.selectedChapter)", value: $draft.selectedChapter, in: 1...150)
                        Stepper("v\(draft.selectedStart)", value: $draft.selectedStart, in: 1...176)
                        Stepper("to v\(draft.selectedEnd)", value: $draft.selectedEnd, in: draft.selectedStart...176)
                    }
                    .font(.caption)
                }
            }
            .padding(12)
            .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.22), lineWidth: 0.7))

            HStack(spacing: 10) {
                Button {
                    saveNote()
                } label: {
                    Label("Save Note on \(targetNow.formatted)", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(bodyNow.isEmpty)
                .accessibilityIdentifier("voiceCapture.save")

                if let savedMessage {
                    Text(savedMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            if draft.selectedBook.isEmpty {
                draft.selectedBook = model.location.book
                draft.selectedChapter = model.location.chapter
                draft.selectedStart = model.selection?.start ?? 1
                draft.selectedEnd = model.selection?.end ?? draft.selectedStart
            }
        }
        .onDisappear { draft.stop() }
    }

    private func saveNote() {
        recorder.stop()
        let ref = targetRef
        let body = noteBodyToSave
        guard !body.isEmpty else { return }
        guard let chapter = model.library.chapter(ref.book, ref.chapter) else {
            savedMessage = "\(ref.book) \(ref.chapter) isn’t loaded on this device."
            return
        }
        let start = max(1, ref.verse ?? 1)
        let end = max(start, ref.endVerse ?? start)
        do {
            let anchor = try StudyActions.anchor(in: chapter, start: start, end: end)
            _ = try model.actions.newNote(anchor, body: body)
            model.changed()
            savedMessage = "Saved note on \(ref.formatted)."
            recorder.clearDraft()
            model.show(ref)
        } catch {
            savedMessage = error.localizedDescription
        }
    }
}
