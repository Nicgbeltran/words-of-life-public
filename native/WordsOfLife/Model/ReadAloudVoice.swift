import AVFoundation
import Foundation
#if canImport(PhononTTS)
import PhononTTS
#endif

/// The voice that reads aloud (lane read-aloud): Phonon 31m's voice Easton (Gradium, Apache-2.0),
/// which the author chose by ear in a blind bake-off of seven voices (2026-11-29), run on this device
/// through Phonon's Swift package (native/Packages/Phonon): the Neural Engine first, the CPU when
/// that fails (iOS may refuse the Neural Engine in the background). About 40× real time on his Mac,
/// 12× on an iPhone 16 Pro, so a chapter is ready in seconds.
///
/// Each sentence (`SpeechUnit`) is rendered once into a small AAC file in Caches/ReadAloud
/// (ReadAloudCache), its silences set so sentences run on as one reading, and checked by its
/// length: a take far longer or shorter than its letters predict (the voice can repeat a phrase, as
/// it did once in 12 minutes of Spurgeon in the bake-off) is rendered again with another seed, and
/// the take nearer the prediction kept.
///
/// The public editions don't link Phonon: there `isAvailable` is false and nothing here runs.
final class ReadAloudVoice: @unchecked Sendable {
    static let shared = ReadAloudVoice()

    /// The voice and the engine, part of each cached file's name.
    static let voice = "Easton"
    static let engine = "phonon-31m-en@v0.8.0"
    /// The silence kept before a sentence (Phonon leaves about 0.13 s) and after its last word,
    /// before the sentence's own pause (Phonon leaves about 0.62 s, which is too long between sentences).
    static let lead = 0.13
    static let tail = 0.12
    static let sampleRate = 24_000.0
    /// The seed each sentence is read with (the bake-off's), and the length check's bounds.
    static let seed: UInt64 = 7
    static let tooShort = 0.78
    static let tooLong = 1.15

    /// Whether this build has the voice: the package linked and the model in the app.
    static var isAvailable: Bool {
        #if canImport(PhononTTS)
        return bundledModels != nil
        #else
        return false
        #endif
    }

    /// The model folder in the app (or, in a debug copy or the tests, `WOL_PHONON_MODELS`).
    static var bundledModels: URL? {
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["WOL_PHONON_MODELS"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        #endif
        return Bundle.main.url(forResource: "PhononModels", withExtension: nil)
    }

    /// Where the model is copied out to, so Core ML can compile it beside itself (not backed up).
    static var installed: URL {
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["WOL_PHONON_INSTALL"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        #endif
        // A scratch or stray copy never writes beside the study: a folder of its own in temporary items.
        var apart = Store.startup.isStrayCopy || Store.startup.isScratch
        #if DEBUG
        apart = apart || !Store.startup.opensTheStudy  // a debug copy on any store but the study's
        #endif
        if apart {
            return URL.temporaryDirectory.appending(path: "WordsOfLife-scratch-voice/phonon-31m-en", directoryHint: .isDirectory)
        }
        #if os(macOS)
        return URL.applicationSupportDirectory.appending(path: "\(PublicEdition.supportFolder)/Voice/phonon-31m-en", directoryHint: .isDirectory)
        #else
        return URL.applicationSupportDirectory.appending(path: "Voice/phonon-31m-en", directoryHint: .isDirectory)
        #endif
    }

    enum Problem: LocalizedError {
        case unavailable
        case empty
        case notAModelFolder(String)
        var errorDescription: String? {
            switch self {
            case .unavailable: "Read aloud isn’t in this build."
            case .empty: "The voice gave no sound for that sentence."
            case .notAModelFolder(let path): "\(path) holds something else, so the voice wasn’t copied there."
            }
        }
    }

    /// A folder the model may be copied into, replacing it: missing, empty, a model already, or a copy
    /// of one cut short (every entry one the model has).
    static func safeToInstall(at dir: URL, bundled: URL? = nil) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return true }
        if fm.fileExists(atPath: dir.appending(path: "bundle.json").path) { return true }
        guard let entries = try? fm.contentsOfDirectory(atPath: dir.path) else { return false }
        if entries.isEmpty { return true }
        guard let bundled, let model = try? fm.contentsOfDirectory(atPath: bundled.path) else { return false }
        return Set(entries).isSubset(of: Set(model))
    }

    private let lock = NSLock()
    #if canImport(PhononTTS)
    private var tts: Phonon?
    private var onCPU = false
    #endif
    private var loading: Task<Void, Error>?
    let folder: URL

    init(folder: URL = ReadAloudCache.folder) {
        self.folder = folder
    }

    /// Whether the first load will compile the model for this device (seconds, not instant).
    var needsCompiling: Bool {
        #if canImport(PhononTTS)
        return !PhononModels.isInstalled(at: Self.installed) || Phonon.needsCompiling(Self.installed)
        #else
        return false
        #endif
    }

    var isLoaded: Bool {
        lock.lock(); defer { lock.unlock() }
        #if canImport(PhononTTS)
        return tts != nil
        #else
        return false
        #endif
    }

    /// Copies the model out (once per model version), loads it and chooses the voice. Waits for a
    /// load already under way rather than starting another.
    func prepare() async throws {
        #if canImport(PhononTTS)
        lock.lock()
        if tts != nil { lock.unlock(); return }
        let task: Task<Void, Error>
        if let loading { task = loading } else {
            // The Neural Engine first; the CPU when it won't load (iOS in the background, say).
            task = Task.detached(priority: .userInitiated) { [self] in
                do { try await self.load(cpu: false) } catch { try await self.load(cpu: true) }
            }
            loading = task
        }
        lock.unlock()
        do { try await task.value } catch {
            lock.lock(); loading = nil; lock.unlock()
            throw error
        }
        #else
        throw Problem.unavailable
        #endif
    }

    #if canImport(PhononTTS)
    private func load(cpu: Bool) async throws {
        guard let bundled = Self.bundledModels else { throw Problem.unavailable }
        let target = Self.installed
        // PhononModels.install replaces its folder whole: only ever one that holds a model, or none.
        guard Self.safeToInstall(at: target, bundled: bundled) else { throw Problem.notAModelFolder(target.path) }
        let dir = try PhononModels.install(bundled: bundled, to: target)
        let phonon = try await Phonon.load(models: dir, language: .english, computeUnit: cpu ? .cpu : .neuralEngine)
        try await phonon.setVoice(Self.voice)
        lock.lock(); tts = phonon; onCPU = cpu; loading = nil; lock.unlock()
    }

    private func current() throws -> Phonon {
        lock.lock(); defer { lock.unlock() }
        guard let tts else { throw Problem.unavailable }
        return tts
    }
    #endif

    /// Lets the model go (about 95 MB); the next `prepare` loads it again in under a second.
    func release() {
        lock.lock(); defer { lock.unlock() }
        #if canImport(PhononTTS)
        tts = nil
        #endif
        loading = nil
    }

    /// A sentence's file and its length if it's in the cache (no voice needed).
    func cached(_ unit: SpeechUnit) -> (url: URL, seconds: Double)? {
        let file = ReadAloudCache.file(unit, voice: Self.voice, engine: Self.engine, in: folder)
        guard let seconds = Self.length(of: file) else { return nil }
        try? (file as NSURL).setResourceValue(Date(), forKey: .contentAccessDateKey)
        return (file, seconds)
    }

    /// A sentence's file and its length: from the cache, or rendered now.
    func render(_ unit: SpeechUnit) async throws -> (url: URL, seconds: Double) {
        if let kept = cached(unit) { return kept }
        let file = ReadAloudCache.file(unit, voice: Self.voice, engine: Self.engine, in: folder)
        let samples = try await take(unit)
        let finished = Self.finish(samples, pause: unit.pause)
        guard !finished.isEmpty else { throw Problem.empty }
        try Self.write(finished, to: file)
        return (file, Double(finished.count) / Self.sampleRate)
    }

    /// The voice's take of a sentence, with the length check (one more take with another seed when
    /// it's out of bounds; the nearer of the two kept).
    func take(_ unit: SpeechUnit) async throws -> [Float] {
        #if canImport(PhononTTS)
        try await prepare()
        let first = try await synthesize(unit.text, seed: Self.seed)
        let ratio = Self.ratio(first.count, unit.text)
        guard ratio > Self.tooLong || ratio < Self.tooShort else { return first }
        let second = try await synthesize(unit.text, seed: Self.seed + 1)
        return Self.nearer(first, second, unit.text)
        #else
        throw Problem.unavailable
        #endif
    }

    #if canImport(PhononTTS)
    private func synthesize(_ text: String, seed: UInt64) async throws -> [Float] {
        try await prepare()  // loaded again if it was let go
        let tts = try current()
        do {
            await tts.setSeed(seed)
            return try await tts.synthesize(text)
        } catch {
            // The Neural Engine refused mid-reading (iOS in the background, say): the CPU from now on.
            // Already on the CPU: this sentence fails alone, and the model stays.
            lock.lock(); let wasCPU = onCPU; lock.unlock()
            guard !wasCPU, !Task.isCancelled else { throw error }
            try await load(cpu: true)
            let cpu = try current()
            await cpu.setSeed(seed)
            return try await cpu.synthesize(text)
        }
    }
    #endif

    // MARK: The length check

    /// A take's length over what its letters predict (as Phonon gives it: ~0.75 s of silence around
    /// a sentence and ~20.5 letters a second, measured on 83 sentences of Spurgeon, 0.80–1.17).
    static func ratio(_ samples: Int, _ text: String) -> Double {
        let expected = 0.75 + Double(SpokenTimeline.spokenLetters(text)) / 20.5
        return (Double(samples) / sampleRate) / expected
    }

    /// The take whose length is nearer the prediction.
    static func nearer(_ a: [Float], _ b: [Float], _ text: String) -> [Float] {
        abs(log(ratio(a.count, text))) <= abs(log(ratio(b.count, text))) ? a : b
    }

    // MARK: Silences and files

    /// The take with its leading silence cut to `lead`, its trailing silence to `tail`, then the
    /// sentence's own pause.
    static func finish(_ samples: [Float], pause: Double, threshold: Float = 0.01) -> [Float] {
        guard let first = samples.firstIndex(where: { abs($0) > threshold }),
              let last = samples.lastIndex(where: { abs($0) > threshold }) else { return [] }
        let start = max(0, first - Int(lead * sampleRate))
        let end = min(samples.count, last + 1 + Int(tail * sampleRate))
        return Array(samples[start..<end]) + [Float](repeating: 0, count: Int(max(0, pause) * sampleRate))
    }

    /// Writes mono AAC (48 kbps) through a temporary file, so a half-written file is never played.
    static func write(_ samples: [Float], to file: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = file.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).m4a")
        defer { try? fm.removeItem(at: temp) }
        try encode(samples, to: temp)
        try? fm.removeItem(at: file)
        try fm.moveItem(at: temp, to: file)
    }

    private static func encode(_ samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48_000,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { throw Problem.empty }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
    }

    /// A cached file's length, or nil when it isn't there whole.
    static func length(of file: URL) -> Double? {
        guard FileManager.default.fileExists(atPath: file.path),
              let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { return nil }
        return Double(audio.length) / audio.processingFormat.sampleRate
    }
}
