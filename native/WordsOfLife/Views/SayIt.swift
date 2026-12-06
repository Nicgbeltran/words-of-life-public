import AVFoundation
import SwiftUI

/// A Greek or Hebrew word said aloud by the system's voice for the language (lane
/// word-study-learner): modern Greek or modern Hebrew pronunciation, which is what a voice has.
/// Shown only when this device has such a voice, and it speaks only when tapped (the iPad is in
/// church on Sundays).
@MainActor
enum SayIt {
    private static let synthesizer = AVSpeechSynthesizer()

    static func voice(hebrew: Bool) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(hebrew ? "he" : "el") }
    }

    /// The word without Hebrew's cantillation marks (U+0591–U+05AF), which a voice reads badly.
    static func spoken(_ word: String) -> String {
        String(String.UnicodeScalarView(word.unicodeScalars.filter { !(0x0591...0x05AF).contains($0.value) }))
    }

    static func say(_ word: String, hebrew: Bool) {
        guard let voice = voice(hebrew: hebrew) else { return }
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: spoken(word))
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.8
        synthesizer.speak(utterance)
    }
}

/// "Say it", beside a word's dictionary form.
struct SayItButton: View {
    let word: String
    let hebrew: Bool
    @State private var available: Bool?

    var body: some View {
        Group {
            if available == true {
                Button { SayIt.say(word, hebrew: hebrew) } label: { Label("Say it", systemImage: "speaker.wave.2") }
                    .buttonStyle(.pill)
                    .help(hebrew ? "Say it (modern Hebrew pronunciation)" : "Say it (modern Greek pronunciation)")
                    .accessibilityIdentifier("wordStudy.sayIt")
            }
        }
        .task { available = SayIt.voice(hebrew: hebrew) != nil }
    }
}
