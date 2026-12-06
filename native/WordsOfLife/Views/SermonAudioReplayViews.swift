import SwiftUI

/// Tap-Your-Handwriting Sermon Audio Replay page (Wave 6 Design 1, Decision 214):
/// - Record live `.m4a` sermon audio directly into iCloud Drive `Recordings/` (with pause/resume).
/// - Write strokes onto the replay canvas during recording so every stroke captures `recordedAtOffset`
///   and auto-saves via CloudKit-synced `Drawing` + `Note` rows (`SermonReplayStore`).
/// - Live on-device spoken Scripture reference chips appear as the preacher cites verses (1-tap jump!).
/// - Switch to **Tap-to-Play Replay** mode: strokes written after the playhead dim smoothly and illuminate
///   in real time as playback progresses; tap ANY stroke to jump audio straight to when you wrote it!
struct SermonReplayPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let sermonUID: String?
    let close: () -> Void

    @State private var replay = SermonAudioReplay()
    @State private var strokes: [DrawingData.Stroke] = []
    @State private var activeStrokePoints: [[Double]] = []
    @State private var activeStrokeStartOffset: Double? = nil
    @State private var replayTapMode = false
    @State private var savedRecordings: [URL] = []
    @State private var syncedNoteUID: String? = nil
    @State private var explicitSessionKey: String? = nil
    /// Frozen session key & anchor captured when a session opens/starts/switches so delayed debounced
    /// saves and `.onDisappear` ALWAYS land where the strokes were actually drawn.
    @State private var capturedSessionKey: String = ""
    @State private var capturedAnchor: Anchor? = nil
    @State private var dirtyStrokes = false
    @State private var pendingSaveTask: Task<Void, Never>? = nil
    @State private var saveError: String? = nil

    private let canvasWidth: CGFloat = 1000
    private let canvasHeight: CGFloat = 620

    private var bookTuples: [(name: String, chapters: Int)] {
        model.books.map { (name: $0.name, chapters: $0.chapters) }
    }

    private func computeSessionKey() -> String {
        if let explicit = explicitSessionKey, !explicit.isEmpty { return explicit }
        if let uid = sermonUID, !uid.isEmpty { return "sermon:\(uid)" }
        if let uid = model.sermonToWriteIn?.uid, !uid.isEmpty { return "sermon:\(uid)" }
        return "passage:\(model.location.book)-\(model.location.chapter)"
    }

    private func captureCurrentAnchor() -> Anchor {
        if let ch = model.library.chapter(model.location.book, model.location.chapter),
           let built = try? StudyActions.anchor(in: ch, start: model.selection?.start ?? 1, end: model.selection?.end ?? (model.selection?.start ?? 1)) {
            return built
        }
        return Anchor.noPassage()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Sermon Audio Replay",
                subtitle: "Record live sermon audio to iCloud Drive, write synced timestamped notes, see live spoken Scripture chips, and tap any stroke to jump straight to that moment."
            )

            transportBar

            if let msg = saveError ?? replay.statusMessage {
                Label(msg, systemImage: saveError != nil ? "exclamationmark.triangle" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(saveError != nil ? .red : .secondary)
            }

            // Live on-device spoken Scripture reference chips.
            if !replay.spokenChips.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SPOKEN SCRIPTURE REFERENCES").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(replay.spokenChips) { chip in
                                Button {
                                    if dirtyStrokes { persistSyncedSession() }
                                    close()
                                    model.show(chip.ref)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(chip.ref.formatted).font(.caption.weight(.semibold))
                                        Text(StrokeReplayMath.formatTime(chip.offsetSeconds))
                                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Theme.accent.opacity(0.14), in: Capsule())
                                    .foregroundStyle(Theme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("sermonReplay.spokenChips")
            }

            // Interactive timestamped handwriting & tap-to-play replay canvas.
            replayCanvas

            // Saved .m4a recordings picker.
            if !savedRecordings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SAVED RECORDINGS").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(savedRecordings.prefix(10), id: \.self) { file in
                                let chosen = replay.currentFileURL == file
                                Button {
                                    loadRecordingAndWriting(file)
                                    replay.play(url: file, from: 0)
                                    replayTapMode = true
                                } label: {
                                    Label(file.deletingPathExtension().lastPathComponent, systemImage: "waveform")
                                        .font(.caption.weight(chosen ? .semibold : .regular))
                                        .lineLimit(1)
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(chosen ? Theme.accent.opacity(0.16) : Color.secondary.opacity(0.08), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            savedRecordings = SermonAudioReplay.listRecordings()
            capturedSessionKey = computeSessionKey()
            capturedAnchor = captureCurrentAnchor()
            restoreSyncedSession()
        }
        .onDisappear {
            pendingSaveTask?.cancel()
            pendingSaveTask = nil
            if replay.isRecording { replay.stopRecording() }
            if replay.isPlaying { replay.stopPlayback() }
            if dirtyStrokes {
                persistSyncedSession()
            }
        }
    }

    private var transportBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if !replay.isRecording {
                    Button {
                        // Flush any prior session first; only reset canvas/note identity if a prior recording
                        // existed AND the new recording actually starts (preserving pre-recording strokes).
                        if dirtyStrokes { persistSyncedSession() }
                        let hadPriorRecording = replay.currentFileURL != nil || explicitSessionKey != nil
                        let title = model.sermonToWriteIn?.displayTitle ?? "\(model.location.book)-\(model.location.chapter)"
                        replay.startRecording(sessionTitle: title, books: bookTuples)
                        guard replay.isRecording else { return }
                        if hadPriorRecording {
                            explicitSessionKey = nil
                            syncedNoteUID = nil
                            strokes = []
                        }
                        saveError = nil
                        capturedSessionKey = computeSessionKey()
                        capturedAnchor = captureCurrentAnchor()
                        replayTapMode = false
                        persistSyncedSession()
                    } label: {
                        Label("Record Sermon", systemImage: "record.circle")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .accessibilityIdentifier("sermonReplay.record")
                } else {
                    Button { replay.togglePauseRecording() } label: {
                        Label(replay.isPaused ? "Resume" : "Pause", systemImage: replay.isPaused ? "play.fill" : "pause.fill")
                    }
                    .buttonStyle(.bordered)
                    Button {
                        replay.stopRecording()
                        savedRecordings = SermonAudioReplay.listRecordings()
                        persistSyncedSession()
                        replayTapMode = true
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    Text(StrokeReplayMath.formatTime(replay.elapsedSeconds))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.red)
                }

                Divider().frame(height: 18)

                Button {
                    replay.togglePlayback()
                    if replay.isPlaying { replayTapMode = true }
                } label: {
                    Label(replay.isPlaying ? "Pause Audio" : "Play Audio", systemImage: replay.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                }
                .buttonStyle(.bordered)
                .disabled(replay.currentFileURL == nil && !replay.isPlaying)
                .accessibilityIdentifier("sermonReplay.play")

                Toggle("Tap Stroke to Jump", isOn: $replayTapMode)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityIdentifier("sermonReplay.tapMode")

                Spacer()
            }

            if replay.duration > 0 {
                HStack(spacing: 8) {
                    Text(StrokeReplayMath.formatTime(replay.playbackTime))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { replay.playbackTime },
                            set: { replay.seek(to: $0) }
                        ),
                        in: 0...max(1, replay.duration)
                    )
                    Text(StrokeReplayMath.formatTime(replay.duration))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    private var replayCanvas: some View {
        let isDimming = replay.isPlaying || (replayTapMode && replay.currentFileURL != nil)
        let inkColor: Color = scheme == .dark ? .white : .black

        return GeometryReader { geo in
            let scaleX = geo.size.width / canvasWidth
            let scaleY = geo.size.height / canvasHeight
            ZStack {
                Canvas { context, size in
                    var y: CGFloat = 34
                    while y < size.height {
                        var line = Path()
                        line.move(to: CGPoint(x: 16, y: y))
                        line.addLine(to: CGPoint(x: size.width - 16, y: y))
                        context.stroke(line, with: .color(.secondary.opacity(0.14)), lineWidth: 0.5)
                        y += 34
                    }
                    for stroke in strokes where stroke.points.count >= 2 {
                        let alpha = StrokeReplayMath.opacity(for: stroke, playhead: replay.playbackTime, isReplaying: isDimming)
                        var path = Path()
                        let first = stroke.points[0]
                        path.move(to: CGPoint(x: first[0] * scaleX, y: first[1] * scaleY))
                        for pt in stroke.points.dropFirst() {
                            path.addLine(to: CGPoint(x: pt[0] * scaleX, y: pt[1] * scaleY))
                        }
                        context.stroke(path, with: .color(inkColor.opacity(alpha)),
                                       style: StrokeStyle(lineWidth: max(1.5, stroke.size * min(scaleX, scaleY)), lineCap: .round, lineJoin: .round))
                    }
                    if activeStrokePoints.count >= 2 {
                        var path = Path()
                        path.move(to: CGPoint(x: activeStrokePoints[0][0] * scaleX, y: activeStrokePoints[0][1] * scaleY))
                        for pt in activeStrokePoints.dropFirst() {
                            path.addLine(to: CGPoint(x: pt[0] * scaleX, y: pt[1] * scaleY))
                        }
                        context.stroke(path, with: .color(Theme.accent),
                                       style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard !replayTapMode else { return }
                            let x = min(Double(canvasWidth), max(0, Double(value.location.x / max(0.01, scaleX))))
                            let y = min(Double(canvasHeight), max(0, Double(value.location.y / max(0.01, scaleY))))
                            let pt = [x, y, 0.5]
                            if activeStrokePoints.isEmpty {
                                activeStrokeStartOffset = replay.liveStrokeOffset
                            }
                            activeStrokePoints.append(pt)
                        }
                        .onEnded { value in
                            let boardPoint = CGPoint(
                                x: value.location.x / max(0.01, scaleX),
                                y: value.location.y / max(0.01, scaleY)
                            )
                            if replayTapMode {
                                if let hit = StrokeReplayMath.nearestTimestampedStroke(at: boardPoint, in: strokes) {
                                    replay.play(from: hit.offset)
                                }
                            } else if activeStrokePoints.count >= 2 {
                                let stroke = DrawingData.Stroke(
                                    tool: "pen",
                                    color: "ink",
                                    size: 3.0,
                                    points: activeStrokePoints,
                                    dash: nil,
                                    recordedAtOffset: activeStrokeStartOffset
                                )
                                strokes.append(stroke)
                                activeStrokePoints = []
                                activeStrokeStartOffset = nil
                                scheduleDebouncedSave()
                            } else {
                                activeStrokePoints = []
                                activeStrokeStartOffset = nil
                            }
                        }
                )

                if strokes.isEmpty && activeStrokePoints.isEmpty {
                    Text(replayTapMode
                         ? "Tap any handwritten stroke to hear the exact sermon audio recorded when you wrote it."
                         : "Start Recording and write notes here — every stroke stamps its audio timestamp and saves to your synced study.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(24)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(minHeight: 420)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.rule, lineWidth: 0.6))
        .accessibilityIdentifier("sermonReplay.canvas")
    }

    // MARK: - Synced Persistence

    private func restoreSyncedSession() {
        let key = capturedSessionKey.isEmpty ? computeSessionKey() : capturedSessionKey
        let loaded = SermonReplayStore.load(
            sessionKey: key,
            recordingFileName: replay.currentFileURL?.lastPathComponent,
            actions: model.actions
        )
        guard let loaded else { return }
        syncedNoteUID = loaded.noteUID
        strokes = loaded.strokes
        if let recName = loaded.recordingFileName {
            let file = SermonAudioReplay.recordingsFolder().appending(path: recName)
            if FileManager.default.fileExists(atPath: file.path) {
                replay.selectRecording(file)
            }
        }
    }

    private func loadRecordingAndWriting(_ file: URL) {
        if dirtyStrokes { persistSyncedSession() }
        // Select the file first so replay.currentFileURL always matches explicitSessionKey even if playback fails.
        replay.selectRecording(file)
        explicitSessionKey = "rec:\(file.lastPathComponent)"
        capturedSessionKey = "rec:\(file.lastPathComponent)"
        capturedAnchor = captureCurrentAnchor()
        saveError = nil
        if let loaded = SermonReplayStore.load(sessionKey: capturedSessionKey, recordingFileName: file.lastPathComponent, actions: model.actions) {
            syncedNoteUID = loaded.noteUID
            strokes = loaded.strokes
        } else {
            // Reset state cleanly so an unlinked recording never inherits or overwrites a prior note.
            syncedNoteUID = nil
            strokes = []
        }
        dirtyStrokes = false
    }

    private func scheduleDebouncedSave() {
        dirtyStrokes = true
        let frozenKey = capturedSessionKey.isEmpty ? computeSessionKey() : capturedSessionKey
        let frozenAnchor = capturedAnchor ?? captureCurrentAnchor()
        let frozenFileName = replay.currentFileURL?.lastPathComponent
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            persistSyncedSession(sessionKey: frozenKey, anchor: frozenAnchor, recordingFileName: frozenFileName)
        }
    }

    private func persistSyncedSession(sessionKey: String? = nil, anchor: Anchor? = nil, recordingFileName: String? = nil) {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        let targetFileName = recordingFileName ?? replay.currentFileURL?.lastPathComponent
        guard !strokes.isEmpty || targetFileName != nil else { return }
        let targetKey = sessionKey ?? (capturedSessionKey.isEmpty ? computeSessionKey() : capturedSessionKey)
        let targetAnchor = anchor ?? capturedAnchor ?? captureCurrentAnchor()
        do {
            let saved = try SermonReplayStore.save(
                sessionKey: targetKey,
                recordingFileName: targetFileName,
                strokes: strokes,
                existingNoteUID: syncedNoteUID,
                anchor: targetAnchor,
                actions: model.actions
            )
            syncedNoteUID = saved.noteUID
            dirtyStrokes = false
            saveError = nil
            model.changed()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
