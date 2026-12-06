import AVFoundation
import CoreGraphics
import Foundation
import Observation
import SwiftData
#if canImport(Speech)
import Speech
#endif

/// Pure geometry and progressive-dimming math for Tap-Your-Handwriting Sermon Audio Replay
/// (Wave 6 Design 1, Decision 214). Separated from `AVAudioRecorder`/`AVAudioPlayer` so every rule
/// is unit-tested deterministically.
enum StrokeReplayMath {
    /// Shortest Euclidean distance from point `p` to line segment `a -> b`.
    nonisolated static func distanceToSegment(px: Double, py: Double, ax: Double, ay: Double, bx: Double, by: Double) -> Double {
        let abx = bx - ax
        let aby = by - ay
        let lenSq = abx * abx + aby * aby
        if lenSq <= 1e-12 {
            let dx = px - ax, dy = py - ay
            return sqrt(dx * dx + dy * dy)
        }
        let t = max(0.0, min(1.0, ((px - ax) * abx + (py - ay) * aby) / lenSq))
        let projX = ax + t * abx
        let projY = ay + t * aby
        let dx = px - projX, dy = py - projY
        return sqrt(dx * dx + dy * dy)
    }

    /// Finds the nearest stroke with a non-nil `recordedAtOffset` within `maxDistance` drawing units of `point`,
    /// measuring exact polyline segment distances minus half the stroke width so tapping anywhere on a long
    /// visible stroke hits accurately.
    nonisolated static func nearestTimestampedStroke(
        at point: CGPoint,
        in strokes: [DrawingData.Stroke],
        maxDistance: Double = 36.0
    ) -> (index: Int, offset: Double, distance: Double)? {
        var best: (index: Int, offset: Double, distance: Double)? = nil
        let px = Double(point.x)
        let py = Double(point.y)
        for (idx, stroke) in strokes.enumerated() {
            guard let offset = stroke.recordedAtOffset, offset.isFinite, offset >= 0 else { continue }
            let pts = stroke.points.filter { $0.count >= 2 }
            guard !pts.isEmpty else { continue }
            var minDist = Double.infinity
            if pts.count == 1 {
                let dx = pts[0][0] - px, dy = pts[0][1] - py
                minDist = sqrt(dx * dx + dy * dy)
            } else {
                for i in 0..<(pts.count - 1) {
                    let d = distanceToSegment(px: px, py: py, ax: pts[i][0], ay: pts[i][1], bx: pts[i + 1][0], by: pts[i + 1][1])
                    if d < minDist { minDist = d }
                }
            }
            let effectiveDist = max(0.0, minDist - max(0.0, stroke.size) * 0.5)
            if effectiveDist <= maxDistance, best == nil || effectiveDist < best!.distance {
                best = (idx, offset, effectiveDist)
            }
        }
        return best
    }

    /// Progressive ink opacity during audio playback:
    /// - Strokes without a timestamp stay at `1.0`.
    /// - Strokes written at or before `playhead` illuminate at `1.0`.
    /// - Strokes written shortly after `playhead` gently dim to `0.22` until audio reaches them.
    nonisolated static func opacity(for stroke: DrawingData.Stroke, playhead: Double?, isReplaying: Bool) -> Double {
        guard isReplaying, let playhead, let offset = stroke.recordedAtOffset else { return 1.0 }
        if offset <= playhead + 0.15 { return 1.0 }
        return 0.22
    }

    /// Formats seconds as `m:ss` or `h:mm:ss`.
    nonisolated static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

/// Synced persistence helper for Sermon Audio Replay handwriting & recording association
/// (Wave 6 Design 1, Decision 214). Stores timestamped strokes via canonical CloudKit-synced
/// `Drawing` + `Note` rows (`StudyActions.saveDrawing` + `newNote`/`edit`) so closing and reopening
/// the replay tab — or opening it on another synced device — restores both strokes and recording link.
enum SermonReplayStore {
    struct LoadedSession {
        var noteUID: String
        var drawingUID: String?
        var recordingFileName: String?
        var strokes: [DrawingData.Stroke]
    }

    static func sessionMarker(for key: String) -> String {
        "[sermon-replay:\(key)]"
    }

    static func recordingMarker(for fileName: String) -> String {
        "[recording:\(fileName)]"
    }

    static func parseRecordingFileName(from body: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"\[recording:([^\]]+)\]"#),
              let m = re.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let r = Range(m.range(at: 1), in: body) else { return nil }
        let name = String(body[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    static func parseDrawingUID(from body: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"!\[[^\]]*\]\(drawing:([0-9a-fA-F-]{36})\)"#),
              let m = re.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let r = Range(m.range(at: 1), in: body) else { return nil }
        return String(body[r]).lowercased()
    }

    /// Saves timestamped strokes as a CloudKit-synced `Drawing` and links it (plus the recording
    /// filename) inside a synced `Note` keyed by `sessionKey` (such as `sermonUID` or recording name).
    @MainActor
    @discardableResult
    static func save(
        sessionKey: String,
        recordingFileName: String?,
        strokes: [DrawingData.Stroke],
        existingNoteUID: String?,
        anchor: Anchor,
        actions: StudyActions
    ) throws -> (noteUID: String, drawingUID: String?) {
        var drawingUID: String? = nil
        if !strokes.isEmpty {
            let data = DrawingData(width: 1000, height: 620, paper: "lined", strokes: strokes)
            let savedDrawing = try actions.saveDrawing(data)
            drawingUID = savedDrawing.uid
        }

        var lines: [String] = [sessionMarker(for: sessionKey)]
        if let rec = recordingFileName, !rec.isEmpty {
            lines.append(recordingMarker(for: rec))
        }
        if let duid = drawingUID {
            lines.append("![Sermon replay](drawing:\(duid))")
        }
        let body = lines.joined(separator: "\n")

        if let noteUID = existingNoteUID, let note = actions.note(noteUID), note.deletedAt == nil {
            _ = try actions.edit(note, from: actions.current(note), body: body)
            return (note.uid, drawingUID)
        }
        if let found = findReplayNote(sessionKey: sessionKey, recordingFileName: recordingFileName, actions: actions) {
            let foundBody = actions.body(found)
            let existingRec = parseRecordingFileName(from: foundBody)
            let hasExistingDrawing = parseDrawingUID(from: foundBody) != nil
            let sameRecording = existingRec == nil || recordingFileName == nil || existingRec == recordingFileName
            if sameRecording && !(drawingUID == nil && hasExistingDrawing) {
                _ = try actions.edit(found, from: actions.current(found), body: body)
                return (found.uid, drawingUID)
            }
        }
        let created = try actions.newNote(anchor, body: body)
        return (created.uid, drawingUID)
    }

    /// Restores the synced replay `Note`, its `Drawing` strokes (preserving `recordedAtOffset`),
    /// and its linked `.m4a` recording filename.
    @MainActor
    static func load(sessionKey: String?, recordingFileName: String?, actions: StudyActions) -> LoadedSession? {
        guard let note = findReplayNote(sessionKey: sessionKey, recordingFileName: recordingFileName, actions: actions) else { return nil }
        let body = actions.body(note)
        let recName = parseRecordingFileName(from: body)
        let duid = parseDrawingUID(from: body)
        let strokes = duid.flatMap { actions.drawing($0)?.strokes } ?? []
        return LoadedSession(noteUID: note.uid, drawingUID: duid, recordingFileName: recName, strokes: strokes)
    }

    @MainActor
    private static func findReplayNote(sessionKey: String?, recordingFileName: String?, actions: StudyActions) -> Note? {
        let keyTag = sessionKey.flatMap { $0.isEmpty ? nil : sessionMarker(for: $0) }
        let recTag = recordingFileName.flatMap { $0.isEmpty ? nil : recordingMarker(for: $0) }
        guard keyTag != nil || recTag != nil else { return nil }
        let heads = actions.currentHeads()
        let notes = actions.fetch(Note.self)
            .filter { $0.deletedAt == nil }
            .sorted {
                let d1 = heads[$0.uid]?.written ?? $0.createdAt
                let d2 = heads[$1.uid]?.written ?? $1.createdAt
                return (d1, $0.uid) > (d2, $1.uid)
            }
        if let keyTag {
            if let matched = notes.first(where: { (heads[$0.uid]?.body ?? "").contains(keyTag) }) {
                return matched
            }
        }
        if let recTag {
            if let matched = notes.first(where: { (heads[$0.uid]?.body ?? "").contains(recTag) }) {
                return matched
            }
        }
        return nil
    }
}

/// Live spoken Scripture reference chip surfaced on-device during sermon recording.
struct SpokenReferenceChip: Identifiable, Hashable, Sendable {
    var id: String { "\(ref.formatted)@\(Int(offsetSeconds.rounded()))" }
    var ref: PassageRef
    var offsetSeconds: Double
}

/// Live `.m4a` Sermon Recorder + On-Device Spoken-Reference Detector + Tap-to-Play Replay Controller
/// (Wave 6 Design 1, Decision 214). Recordings live in iCloud Drive `Recordings/` (falling back to
/// `Store.folder/Recordings/` when iCloud Drive isn't available).
@MainActor
@Observable
final class SermonAudioReplay {
    var isRecording = false
    var isPaused = false
    var elapsedSeconds: Double = 0
    var isPlaying = false
    var playbackTime: Double = 0
    var duration: Double = 0
    var currentFileURL: URL? = nil
    var spokenChips: [SpokenReferenceChip] = []
    var statusMessage: String? = nil

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored private var recordingStartDate: Date?
    @ObservationIgnored private var accumulatedBeforePause: Double = 0
    @ObservationIgnored private var recordingGeneration: Int = 0
    @ObservationIgnored private var audioSessionOwned = false

    #if canImport(Speech)
    @ObservationIgnored private var speechRecognizer: SFSpeechRecognizer?
    @ObservationIgnored private var speechEngine: AVAudioEngine?
    @ObservationIgnored private var speechRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var speechTask: SFSpeechRecognitionTask?
    #endif

    /// Current live timestamp offset (seconds) to stamp onto strokes written while recording.
    var liveStrokeOffset: Double? {
        guard isRecording else { return nil }
        return max(0, elapsedSeconds)
    }

    /// Resolves the iCloud Drive `Recordings/` directory (creating it if needed) ONLY when iCloud sync
    /// is enabled and this is not a scratch (`WOL_STORE_DIR`) run; otherwise stays inside `Store.folder/Recordings/`.
    nonisolated static func recordingsFolder(base: URL? = nil) -> URL {
        let root: URL
        if let base {
            root = base
        } else if Store.syncEnabled, !Store.isScratch,
                  let icloud = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(path: "Documents", directoryHint: .isDirectory) {
            root = icloud
        } else {
            root = Store.folder
        }
        let dir = root.appending(path: "Recordings", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Lists saved `.m4a` sermon recordings newest-first.
    nonisolated static func listRecordings(in folder: URL = recordingsFolder()) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "m4a" }
            .sorted {
                let d1 = (try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date) ?? .distantPast
                let d2 = (try? FileManager.default.attributesOfItem(atPath: $1.path)[.modificationDate] as? Date) ?? .distantPast
                return d1 > d2
            }
    }

    /// Loads metadata for a saved `.m4a` file without starting playback.
    func selectRecording(_ url: URL) {
        if isRecording { stopRecording() }
        if isPlaying { stopPlayback() }
        currentFileURL = url
        playbackTime = 0
        if let p = try? AVAudioPlayer(contentsOf: url) {
            player = p
            duration = p.duration
        } else {
            player = nil
            duration = 0
        }
    }

    func startRecording(sessionTitle: String, books: [(name: String, chapters: Int)]) {
        stopPlayback()
        recordingGeneration += 1
        let gen = recordingGeneration
        statusMessage = nil
        spokenChips = []
        accumulatedBeforePause = 0
        elapsedSeconds = 0

        let slug = sessionTitle
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "-")
        let name = (slug.isEmpty ? "sermon" : String(slug.prefix(40))) + "-\(stamp).m4a"
        let url = Self.recordingsFolder().appending(path: name)

        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            audioSessionOwned = true
        } catch {
            statusMessage = "Audio session failed: \(error.localizedDescription)"
            deactivateAudioSessionIfIdle()
            return
        }
        #endif

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        do {
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.prepareToRecord()
            guard rec.record() else {
                statusMessage = "Could not start audio recording — check microphone permission."
                deactivateAudioSessionIfIdle()
                return
            }
            recorder = rec
            currentFileURL = url
            isRecording = true
            isPaused = false
            recordingStartDate = .now
            startTimer()
            startLiveReferenceDetection(books: books, generation: gen)
        } catch {
            statusMessage = "Recording failed: \(error.localizedDescription)"
            deactivateAudioSessionIfIdle()
        }
    }

    func togglePauseRecording() {
        guard isRecording, let rec = recorder else { return }
        if isPaused {
            rec.record()
            recordingStartDate = .now
            isPaused = false
        } else {
            if let start = recordingStartDate {
                accumulatedBeforePause += Date.now.timeIntervalSince(start)
            }
            rec.pause()
            recordingStartDate = nil
            isPaused = true
        }
    }

    func stopRecording() {
        recordingGeneration += 1
        stopLiveReferenceDetection()
        if let rec = recorder {
            rec.stop()
            duration = max(elapsedSeconds, rec.currentTime)
        }
        recorder = nil
        isRecording = false
        isPaused = false
        recordingStartDate = nil
        stopTimer()
        deactivateAudioSessionIfIdle()
    }

    /// Loads an `.m4a` file and starts playing from `offset` seconds (Tap-Your-Handwriting Replay!).
    func play(url: URL? = nil, from offset: Double = 0) {
        if isRecording { stopRecording() }
        let targetURL = url ?? currentFileURL
        guard let targetURL else {
            statusMessage = "No recording linked yet — record or pick a sermon recording first."
            return
        }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            audioSessionOwned = true
            #endif
            if player?.url != targetURL {
                let p = try AVAudioPlayer(contentsOf: targetURL)
                p.prepareToPlay()
                player = p
                currentFileURL = targetURL
                duration = p.duration
            }
            guard let player else {
                deactivateAudioSessionIfIdle()
                return
            }
            let clamped = max(0, min(offset, max(0, player.duration - 0.1)))
            player.currentTime = clamped
            playbackTime = clamped
            guard player.play() else {
                statusMessage = "Audio playback couldn’t start."
                isPlaying = false
                deactivateAudioSessionIfIdle()
                return
            }
            isPlaying = true
            startTimer()
        } catch {
            statusMessage = "Playback failed: \(error.localizedDescription)"
            isPlaying = false
            deactivateAudioSessionIfIdle()
        }
    }

    func togglePlayback() {
        if isPlaying {
            player?.pause()
            isPlaying = false
            stopTimer()
            deactivateAudioSessionIfIdle()
        } else {
            play(from: playbackTime)
        }
    }

    func seek(to offset: Double) {
        let clamped = max(0, min(offset, max(0, duration)))
        playbackTime = clamped
        if let player {
            player.currentTime = clamped
        }
    }

    func stopPlayback() {
        player?.stop()
        isPlaying = false
        stopTimer()
        deactivateAudioSessionIfIdle()
    }

    private func deactivateAudioSessionIfIdle() {
        guard !isRecording, !isPlaying, audioSessionOwned else { return }
        audioSessionOwned = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// Scans a live transcript snippet and appends any newly detected Scripture references as chips.
    func ingestSpokenTranscript(_ text: String, books: [(name: String, chapters: Int)], at offset: Double) {
        let normalized = VoiceToVerse.normalizeSpokenReferences(text)
        let matches = References.scan(normalized, books: books)
        for m in matches {
            if !spokenChips.contains(where: { $0.ref == m.passage }) {
                spokenChips.append(SpokenReferenceChip(ref: m.passage, offsetSeconds: offset))
            }
        }
    }

    private func startTimer() {
        stopTimer()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isRecording, !self.isPaused, let start = self.recordingStartDate {
                    self.elapsedSeconds = self.accumulatedBeforePause + Date.now.timeIntervalSince(start)
                } else if self.isPlaying, let p = self.player {
                    self.playbackTime = p.currentTime
                    if !p.isPlaying {
                        self.isPlaying = false
                        self.stopTimer()
                        self.deactivateAudioSessionIfIdle()
                    }
                }
            }
        }
    }

    private func stopTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func startLiveReferenceDetection(books: [(name: String, chapters: Int)], generation: Int) {
        #if canImport(Speech)
        guard let speech = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              speech.isAvailable,
              speech.supportsOnDeviceRecognition else {
            statusMessage = "Recording audio (on-device spoken reference chips unavailable for this locale)."
            return
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            beginSpeechEngine(speech: speech, books: books, generation: generation)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] auth in
                Task { @MainActor [weak self] in
                    guard let self, self.isRecording, self.recordingGeneration == generation else { return }
                    if auth == .authorized {
                        self.beginSpeechEngine(speech: speech, books: books, generation: generation)
                    } else {
                        self.statusMessage = "Recording audio (enable Speech Recognition in Settings for live verse chips)."
                    }
                }
            }
        case .denied, .restricted:
            statusMessage = "Recording audio (enable Speech Recognition in Settings for live verse chips)."
        @unknown default:
            break
        }
        #endif
    }

    #if canImport(Speech)
    private func beginSpeechEngine(speech: SFSpeechRecognizer, books: [(name: String, chapters: Int)], generation: Int) {
        stopLiveReferenceDetection()
        guard isRecording, recordingGeneration == generation else { return }
        let engine = AVAudioEngine()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
        engine.prepare()
        guard (try? engine.start()) != nil else {
            input.removeTap(onBus: 0)
            return
        }
        speechRecognizer = speech
        speechEngine = engine
        speechRequest = req
        speechTask = speech.recognitionTask(with: req) { [weak self] result, _ in
            guard let text = result?.bestTranscription.formattedString else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isRecording, self.recordingGeneration == generation else { return }
                self.ingestSpokenTranscript(text, books: books, at: self.elapsedSeconds)
            }
        }
    }
    #endif

    private func stopLiveReferenceDetection() {
        #if canImport(Speech)
        speechEngine?.stop()
        speechEngine?.inputNode.removeTap(onBus: 0)
        speechRequest?.endAudio()
        speechTask?.cancel()
        speechEngine = nil
        speechRequest = nil
        speechTask = nil
        speechRecognizer = nil
        #endif
    }
}
