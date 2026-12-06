import SwiftUI
import Speech
import AVFoundation
import Observation

/// Explicit local speech only. Never starts while opening a sheet, and never records prayer.
@MainActor @Observable
final class PrayerDictation {
    var text = ""
    var listening = false
    var problem: String?
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var generation = UUID()
    var availability: String? {
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else {
            return "On-device dictation is unavailable in this build. Type your recollection instead."
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            return "On-device speech recognition is unavailable for this device or language. Type your recollection instead."
        }
        return nil
    }
    func start() {
        guard !listening else { return }
        guard availability == nil else { problem = availability; return }
        problem = nil; text = ""
        let token = UUID(); generation = token
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard self.generation == token else { return }
                guard status == .authorized else { self.problem = "Speech permission was not granted. Your typed draft stays available."; return }
                AVCaptureDevice.requestAccess(for: .audio) { allowed in
                    Task { @MainActor in
                        guard self.generation == token else { return }
                        guard allowed else { self.problem = "Microphone permission was not granted. Type your recollection instead."; return }
                        self.begin(token)
                    }
                }
            }
        }
    }
    private func begin(_ token: UUID) {
        do {
            guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else { return }
            #if os(iOS)
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            #endif
            let audio = AVAudioEngine(); let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = true
            let input = audio.inputNode; let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw StudyActions.Problem.message("The microphone is unavailable.") }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
            engine = audio; self.request = request
            task = recognizer.recognitionTask(with: request) { result, error in
                Task { @MainActor in
                    guard self.generation == token else { return }
                    if let result { self.text = result.bestTranscription.formattedString }
                    if let error { self.problem = error.localizedDescription; self.stop() }
                    else if result?.isFinal == true { self.stop() }
                }
            }
            audio.prepare(); try audio.start(); listening = true
        } catch { problem = error.localizedDescription; stop() }
    }
    func stop() {
        generation = UUID(); listening = false
        engine?.stop(); engine?.inputNode.removeTap(onBus: 0); engine = nil
        request?.endAudio(); request = nil; task?.cancel(); task = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
struct PrayerDictationControl: View {
    @Binding var words: String
    @State private var speech = PrayerDictation()
    var body: some View {
        DisclosureGroup("Dictate my recollection") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Speak your own recollection. Transcription stays on this device and is reviewed before it enters the draft. This is not a call recorder.").font(.caption).foregroundStyle(Theme.muted)
                if let unavailable = speech.availability { Text(unavailable).font(.caption) }
                else {
                    Button(speech.listening ? "Stop listening" : "Start on-device dictation") { if speech.listening { speech.stop() } else { speech.start() } }
                    if !speech.text.isEmpty {
                        Text(speech.text).textSelection(.enabled)
                        Button("Use reviewed transcription in draft") { speech.stop(); words += (words.isEmpty ? "" : "\n") + speech.text; speech.text = "" }
                        Button("Discard transcription") { speech.stop(); speech.text = "" }
                    }
                }
                if let problem = speech.problem { Text(problem).font(.caption) }
            }
        }.onDisappear { speech.stop() }
    }
}
