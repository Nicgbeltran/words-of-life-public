import AVFoundation
import Foundation
import Observation
#if canImport(Speech)
import Speech
#endif

/// Voice-to-Verse Quick Capture (Wave 5, Decision 213):
/// parses natural spoken Scripture references ("Romans chapter 8 verse 28", "First John 4:8",
/// "Psalm 23 verses 1 to 3") and provides strictly on-device speech dictation (`requiresOnDeviceRecognition = true`).
enum VoiceToVerse {
    struct ParsedCapture: Equatable, Sendable {
        var reference: PassageRef?
        var body: String
    }

    private static let numberedBook = "(?:Samuel|Kings|Chronicles|Corinthians|Thessalonians|Timothy|Peter|John)"

    private static let spokenOrdinals: [(pattern: String, replacement: String)] = [
        ("(?i)\\b(?:first|1st)\\s+(?=\(numberedBook)\\b)", "1 "),
        ("(?i)\\b(?:second|2nd)\\s+(?=\(numberedBook)\\b)", "2 "),
        ("(?i)\\b(?:third|3rd)\\s+(?=John\\b)", "3 "),
        ("(?i)\\bpsalm\\s+(?=\\d)", "Psalms "),
    ]

    /// Normalizes natural spoken Bible phrasing into standard reference notation ("Romans 8:28-30")
    /// solely for reference scanning; never used to rewrite the user's saved reflection text.
    nonisolated static func normalizeSpokenReferences(_ raw: String) -> String {
        var text = raw
        for (pat, rep) in spokenOrdinals {
            if let re = try? NSRegularExpression(pattern: pat) {
                text = re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rep)
            }
        }
        // "chapter 8 verses 28 through 30" / "chapter 8 verse 28 to 30" -> "8:28-30"
        let rangePatterns: [(String, String)] = [
            ("(?i)\\bchapter\\s+(\\d+)\\s*,?\\s*verses?\\s+(\\d+)\\s*(?:to|through|thru|-)\\s*(\\d+)\\b", "$1:$2-$3"),
            ("(?i)\\bchapter\\s+(\\d+)\\s*,?\\s*verse\\s+(\\d+)\\b", "$1:$2"),
            ("(?i)\\b(\\d+)\\s+verses?\\s+(\\d+)\\s*(?:to|through|thru|-)\\s*(\\d+)\\b", "$1:$2-$3"),
            ("(?i)\\b(\\d+)\\s+verse\\s+(\\d+)\\b", "$1:$2"),
            ("(?i)\\bchapter\\s+(\\d+)\\b", "$1:1"),
        ]
        for (pat, rep) in rangePatterns {
            if let re = try? NSRegularExpression(pattern: pat) {
                text = re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rep)
            }
        }
        return text
    }

    /// Extracts the first spoken Scripture reference (if any) while preserving the user's original
    /// reflection wording verbatim (never applying reference normalization to the saved body).
    nonisolated static func parse(_ transcript: String, books: [(name: String, chapters: Int)]) -> ParsedCapture {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ParsedCapture(reference: nil, body: "") }
        let normalized = normalizeSpokenReferences(trimmed)
        let matches = References.scan(normalized, books: books)
        guard let first = matches.first else {
            return ParsedCapture(reference: nil, body: trimmed)
        }
        var body = trimmed
        if first.range.location <= 4 {
            if let stripped = stripLeadingSpokenReference(from: trimmed, matching: first.passage, books: books),
               !stripped.isEmpty {
                body = stripped
            }
        }
        return ParsedCapture(reference: first.passage, body: body)
    }

    /// Strips ONLY a leading spoken reference phrase from the original transcript, verifying that the
    /// removed prefix normalizes to `matching` while leaving every word after it untouched.
    private nonisolated static func stripLeadingSpokenReference(
        from original: String,
        matching ref: PassageRef,
        books: [(name: String, chapters: Int)]
    ) -> String? {
        let pattern = #"^\s*(?:(?:first|second|third|1st|2nd|3rd|[1-3])\s+)?[A-Za-z]+(?:\s+of\s+[A-Za-z]+)?\s+(?:chapter\s+)?\d+(?:\s*(?:,|and)?\s*(?:verses?\s+|:\s*)\d+(?:\s*(?:to|through|thru|[-–—])\s*\d+)?)?\s*[:—–\-,.]?\s*"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = re.firstMatch(in: original, range: NSRange(original.startIndex..., in: original)),
              let range = Range(match.range, in: original) else {
            return nil
        }
        let prefix = String(original[range])
        let prefixFound = References.scan(normalizeSpokenReferences(prefix), books: books).first?.passage
        guard prefixFound == ref else { return nil }
        return String(original[range.upperBound...])
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
    }
}

/// Strictly on-device speech recognizer and unsaved draft holder for Voice-to-Verse Quick Capture.
/// Never sends audio off-device (`requiresOnDeviceRecognition = true`), preserves existing text when
/// resuming dictation, and survives tab switches in `TilesView` without creating a premature note.
@MainActor
@Observable
final class VoiceCaptureRecorder {
    var transcript = ""
    var isRecording = false
    var statusMessage: String? = nil

    // Unsaved passage override draft state (preserved across tab switches).
    var selectedBook = ""
    var selectedChapter = 1
    var selectedStart = 1
    var selectedEnd = 1
    var overridePassage = false

    /// Text already in the draft before the current dictation session began.
    @ObservationIgnored private var sessionPrefix = ""
    /// Monotonic generation counter invalidated on stop, clear, restart, or manual edit so
    /// delayed recognition callbacks from a prior session can never overwrite or stop newer text.
    @ObservationIgnored private(set) var sessionGeneration: Int = 0
    /// True while updating `transcript` programmatically from a live recognition callback.
    @ObservationIgnored private var applyingRecognition = false

    #if canImport(Speech)
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    #endif

    func toggle() {
        if isRecording {
            stop()
        } else {
            start()
        }
    }

    /// Captures the existing draft as the prefix for a new dictation segment and advances generation.
    @discardableResult
    func beginSession() -> Int {
        sessionGeneration += 1
        sessionPrefix = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        return sessionGeneration
    }

    /// Called whenever the user manually edits the transcript text while dictation is active:
    /// stops live recognition and invalidates the current generation so subsequent partial results
    /// can never erase manual corrections.
    func userDidEditTranscript() {
        guard !applyingRecognition else { return }
        if isRecording {
            stop()
        } else {
            sessionGeneration += 1
            sessionPrefix = ""
        }
    }

    /// Applies an incremental recognition string ONLY if `generation` still matches the active
    /// recording session; stale callbacks queued before stop/clear/restart/edit are dropped cleanly.
    func applyRecognitionSegment(_ segment: String, generation: Int) {
        guard generation == sessionGeneration, isRecording else { return }
        let trimmedSegment = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        applyingRecognition = true
        defer { applyingRecognition = false }
        guard !trimmedSegment.isEmpty else {
            if !sessionPrefix.isEmpty { transcript = sessionPrefix }
            return
        }
        if sessionPrefix.isEmpty {
            transcript = trimmedSegment
        } else {
            transcript = sessionPrefix + " " + trimmedSegment
        }
    }

    func clearDraft() {
        stop()
        sessionGeneration += 1
        applyingRecognition = true
        transcript = ""
        applyingRecognition = false
        sessionPrefix = ""
        statusMessage = nil
    }

    func start() {
        #if canImport(Speech)
        statusMessage = nil
        let speech = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let speech, speech.isAvailable else {
            statusMessage = "On-device speech recognition isn’t available right now — you can type or paste your thought below."
            return
        }
        guard speech.supportsOnDeviceRecognition else {
            statusMessage = "On-device dictation isn’t installed for this language — type your note below instead."
            return
        }
        SFSpeechRecognizer.requestAuthorization { [weak self] auth in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard auth == .authorized else {
                    self.statusMessage = "Enable Speech Recognition in Settings to dictate on-device, or type your thought below."
                    return
                }
                self.beginEngine(with: speech)
            }
        }
        #else
        statusMessage = "Dictation isn’t supported on this platform — type your thought below."
        #endif
    }

    #if canImport(Speech)
    private func beginEngine(with speech: SFSpeechRecognizer) {
        stop()
        let generation = beginSession()
        let engine = AVAudioEngine()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true

        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            statusMessage = "Microphone session couldn’t start: \(error.localizedDescription)"
            return
        }
        #endif

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            statusMessage = "No microphone input available — type your thought below."
            return
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            statusMessage = "Audio engine failed to start: \(error.localizedDescription)"
            return
        }

        self.recognizer = speech
        self.audioEngine = engine
        self.request = req
        self.isRecording = true

        self.task = speech.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.sessionGeneration == generation, self.isRecording else { return }
                if let result {
                    self.applyRecognitionSegment(result.bestTranscription.formattedString, generation: generation)
                    if result.isFinal { self.stop() }
                }
                if let error, self.sessionGeneration == generation, self.isRecording {
                    self.statusMessage = error.localizedDescription
                    self.stop()
                }
            }
        }
    }
    #endif

    func stop() {
        sessionGeneration += 1
        #if canImport(Speech)
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        audioEngine = nil
        request = nil
        task = nil
        recognizer = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        #endif
        sessionPrefix = ""
        isRecording = false
    }
}
