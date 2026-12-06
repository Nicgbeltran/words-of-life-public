import AVFoundation
import Foundation
import MediaPlayer
import Observation

/// The one player (decision 157): any Bible chapter or book page read aloud by the voice on the device
/// (lane read-aloud: `spoken`, Model/ReadAloud.swift, Model/ReadAloudVoice.swift), the World English
/// Bible recording a chapter at a time (Model/ChapterAudio.swift; docs/native-plan.md decision 69), or
/// a sermon recording: play and pause, back 15 seconds and on 30, the chapter (or page) before and
/// after, speed, on into the next when one ends, and the lock screen's and keyboard's media keys. On
/// iPhone and iPad it keeps playing with the screen off (the audio background mode and a playback
/// audio session). One player for the app: every window's bar shows the same.
@MainActor @Observable
final class AudioPlayer {
    static let shared = AudioPlayer()

    private(set) var recording: ChapterAudio
    private(set) var info: [String: String]
    /// Where this device keeps the chapters (the Mac: the downloads folder the build names).
    let folder: URL
    struct SermonSource {
        var sessionUID: String
        var recordingUID: String
        var title: String
        var choice: SermonRecordings.Choice
        var study: StudyContextAccess
        var didWriteSpan: () -> Void = {}

        /// Fetch and copy while the original study is alive. No model escapes this call.
        @MainActor func refreshed() -> SermonSource? {
            study.withActions { actions -> SermonSource? in
                guard let sermon = actions.sermon(sessionUID), sermon.deletedAt == nil,
                      let row = actions.recording(of: sermon), let choice = row.choice,
                      SermonRecordings.sourceUID(row) == recordingUID else { return nil }
                var copy = self; copy.choice = choice; copy.title = sermon.displayTitle
                return copy
            } ?? nil
        }
    }
    private(set) var sermonSource: SermonSource?
    private(set) var recentSermon: SermonSource?
    var hasSource: Bool { current != nil || sermonSource != nil || spoken != nil }
    var sourceTitle: String? { sermonSource?.title ?? spoken?.title ?? current?.label }

    // MARK: Read aloud (lane read-aloud)

    /// The text being read aloud by the voice on the device, and the sentence playing.
    private(set) var spoken: SpokenText?
    private(set) var spokenUnit = 0
    /// The voice is loading (the first time after an install it compiles for this device: seconds).
    private(set) var preparingVoice = false
    /// …and it's the first load since an install, which compiles the model (seconds, not instant).
    private(set) var preparingFirstTime = false
    /// Following paused by a scroll by hand (or the ink bar), until Go there or the next text.
    var followPaused = false
    /// The verse or paragraph following last brought into view (a scroll by hand away from it pauses following).
    @ObservationIgnored var followed: Int?

    /// Since when a Pencil touch pauses following: the text's start, or the last Go there.
    @ObservationIgnored var followSince = Date.distantPast
    /// Following has placed this text (turned to it, or found it on screen): from then on his opening
    /// another chapter or page pauses following rather than being undone.
    @ObservationIgnored var followPlaced = false
    /// Whether this build has the voice (the public editions don't).
    var canReadAloud: Bool { ReadAloudVoice.isAvailable }
    /// A book page is being read (its bar sits at the window's foot, as a sermon recording's).
    var readsPage: Bool { spoken.map { !$0.isBible } ?? false }
    /// The next (or previous) text when one ends or the bar's step asks: the window that started it.
    @ObservationIgnored var spokenNeighbour: ((SpokenText, Int) async -> SpokenText?)?
    /// The window whose reader follows the sentence being read (the last bar shown sets it).
    @ObservationIgnored var onSpoken: ((SpokenText, SpeechUnit) -> Void)?
    @ObservationIgnored private var timeline = SpokenTimeline()
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var spokenFiles: [Int: URL] = [:]
    @ObservationIgnored private var failedUnits = Set<Int>()
    @ObservationIgnored private var itemUnits: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private var queuedThrough = -1
    @ObservationIgnored private var pendingOffset: Double?
    @ObservationIgnored private var itemObserver: NSKeyValueObservation?
    @ObservationIgnored private var voiceIdle: Task<Void, Never>?
    /// A–B on a text read aloud holds to a sentence and the time into it: lengths change as sentences render.
    @ObservationIgnored private var spokenLoop: (a: (unit: Int, offset: Double)?, b: (unit: Int, offset: Double)?) = (nil, nil)
    @ObservationIgnored let voice: ReadAloudVoice
    var current: ChapterAudio.Chapter?
    private(set) var playing = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    /// Audio A-B passage repeat loop and chapter repeat loop for auditory memorization (Wave 5, Decision 213).
    var loopStart: Double? = nil
    var loopEnd: Double? = nil
    var loopChapter = false

    func setLoopPointA() {
        loopStart = max(0, position)
        if let end = loopEnd, end <= (loopStart ?? 0) + 0.5 { loopEnd = nil; spokenLoop.b = nil }
        if spoken != nil { spokenLoop.a = timeline.place(at: loopStart ?? 0) }
    }

    func setLoopPointB() {
        let now = max(0, position)
        if loopStart == nil { loopStart = max(0, now - 10); if spoken != nil { spokenLoop.a = timeline.place(at: loopStart ?? 0) } }
        if let start = loopStart, now > start + 0.5 {
            loopEnd = now
            if spoken != nil { spokenLoop.b = timeline.place(at: now) }
            seek(to: start)
        }
    }

    func clearLoop() {
        loopStart = nil
        loopEnd = nil
        spokenLoop = (nil, nil)
    }

    /// The A–B points again from their sentences, as rendered lengths replace estimated ones.
    private func reanchorLoop() {
        if let a = spokenLoop.a { loopStart = timeline.start(of: a.unit) + a.offset }
        if let b = spokenLoop.b { loopEnd = timeline.start(of: b.unit) + b.offset }
    }

    var hasABLoop: Bool { loopStart != nil && loopEnd != nil }
    /// What's being fetched ("John: 3 of 21"), and what went wrong last.
    private(set) var fetching: String?
    var problem: String?
    /// Bumped when a chapter's file arrives or goes, so the bar redraws what's on the device.
    private(set) var filesChanged = 0

    /// This device's choices (view settings, not the study: the iPad can run faster than the Mac).
    var rate: Double = AppModel.viewDefaults.object(forKey: "audioRate") as? Double ?? 1 {
        didSet {
            guard rate.isFinite, rate > 0 else { rate = oldValue; return }
            AppModel.viewDefaults.set(rate, forKey: "audioRate")
            let seconds = exactPosition
            guard closeSpan(at: seconds) else { player?.pause(); playing = false; return }
            player?.defaultRate = Float(rate)
            if playing { player?.rate = Float(rate); beginSpanIfPlaying() }
            nowPlaying()
        }
    }
    /// On into the next chapter when one ends.
    var continues: Bool = AppModel.viewDefaults.object(forKey: "audioContinues") as? Bool ?? true {
        didSet { AppModel.viewDefaults.set(continues, forKey: "audioContinues") }
    }
    /// The reader turns to the chapter being read aloud.
    var follows: Bool = AppModel.viewDefaults.object(forKey: "audioFollows") as? Bool ?? true {
        didSet { AppModel.viewDefaults.set(follows, forKey: "audioFollows") }
    }
    /// The window whose reader follows (the last bar shown sets it).
    @ObservationIgnored var onChapter: ((ChapterAudio.Chapter) -> Void)?
    /// The sleep timer running, if any (Model/SleepTimer.swift): playback state, gone on quit.
    private(set) var sleep: SleepTimer?
    /// A chapter asked for from outside the app is on its way (`request`).
    private(set) var starting = false
    @ObservationIgnored private var sleepTask: Task<Void, Never>?

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var playback: ListeningPlayback?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var failedObserver: NSObjectProtocol?
    @ObservationIgnored private var intent = ListeningPlaybackIntent()
    @ObservationIgnored private var loadID = UUID()
    @ObservationIgnored private var sourceID = UUID()
    @ObservationIgnored private var seeks = ListeningSeekGeneration()
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var commandsReady = false
    @ObservationIgnored private let seekRecording: (AVPlayer, CMTime) async -> Bool
    @ObservationIgnored private let prepareAudioSession: @MainActor () -> Void

    init(facsimiles: Facsimiles = .shared, voice: ReadAloudVoice = .shared,
         seekRecording: @escaping (AVPlayer, CMTime) async -> Bool = { player, target in
             await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
         }, prepareAudioSession: @escaping @MainActor () -> Void = {
             #if os(iOS)
             try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
             try? AVAudioSession.sharedInstance().setActive(true)
             #endif
         }) {
        self.seekRecording = seekRecording
        self.prepareAudioSession = prepareAudioSession
        self.voice = voice
        let info = facsimiles.audioInfo()
        self.info = info
        recording = ChapterAudio(facsimiles.audioChapters())
        folder = ChapterAudio.folder(info: info)
    }

    var isAvailable: Bool { !recording.isEmpty }
    var title: String { info["audio_title"] ?? "World English Bible" }
    var reader: String { info["audio_reader"] ?? "David Williams" }
    var licence: String { info["audio_licence"] ?? "" }
    var menuItems: [AudioMenu.Item] { AudioMenu.items(sermon: sermonSource != nil || spoken != nil) }

    func isHere(_ c: ChapterAudio.Chapter) -> Bool { _ = filesChanged; return ChapterAudio.file(c, in: folder) != nil }

    // MARK: Playing

    /// Loads a chapter (fetching it first where it isn't on this device), and plays it if asked.
    func load(_ c: ChapterAudio.Chapter, play: Bool) async {
        let request = UUID(); loadID = request
        problem = nil
        var url = ChapterAudio.file(c, in: folder)
        if url == nil {
            do { url = try await fetch(c) } catch {
                problem = error.localizedDescription
                return
            }
        }
        guard loadID == request, let url else { return }
        guard stopSource() else { return }
        sourceID = UUID()
        sermonSource = nil; playback = nil
        leaveSpokenNow()
        clearLoop()
        stopObserving()
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .timeDomain  // a voice at 1.5× keeps its pitch
        let player = plainPlayerNow()
        player.replaceCurrentItem(with: item)
        player.defaultRate = Float(rate)
        self.player = player
        current = c
        position = 0
        duration = c.seconds
        observe(player, item)
        setUpCommands()
        onChapter?(c)
        if play { self.play() } else { nowPlaying() }
    }

    /// The bar's fallback may have been queued before Listen selected a sermon. Recheck
    /// when that task actually runs; load's request ID also rejects an older fetch result.
    func preload(_ chapter: ChapterAudio.Chapter) async {
        guard !hasSource, !starting else { return }
        await load(chapter, play: false)
    }

    /// Select the sermon before the caller shows the audio bar. Only the seek is deferred.
    @discardableResult
    func listen(to requested: SermonSource, seconds: Double? = nil) -> Task<Void, Never>? {
        guard let load = prepareRecording(requested, seconds: seconds) else { return nil }
        return Task { await finishRecording(load) }
    }

    /// Streams the address directly. No download is copied into the study.
    func loadRecording(_ requested: SermonSource, seconds: Double? = nil) async {
        guard let load = prepareRecording(requested, seconds: seconds) else { return }
        await finishRecording(load)
    }

    private struct RecordingLoad {
        var source: SermonSource
        var player: AVPlayer
        var request: UUID
        var target: CMTime
        var playTicket: Int
        var seekTicket: UUID
    }

    private func prepareRecording(_ requested: SermonSource, seconds: Double?) -> RecordingLoad? {
        guard let source = requested.refreshed() else {
            problem = "That recording has changed or been removed"; return nil
        }
        loadID = UUID()
        guard let url = URL(string: source.choice.link), !SermonRecordings.youtube(url), stopSource() else { return nil }
        sourceID = UUID()
        leaveSpokenNow()
        clearLoop()
        loopChapter = false
        starting = true
        stopObserving()
        problem = nil
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .timeDomain
        let player = plainPlayerNow()
        player.replaceCurrentItem(with: item)
        player.defaultRate = Float(rate)
        self.player = player
        current = nil; sermonSource = source; recentSermon = source
        playback = ListeningPlayback(study: source.study, sessionUID: source.sessionUID, recordingUID: source.recordingUID)
        position = seconds ?? source.choice.startsAt; duration = 0
        observe(player, item); setUpCommands()
        let request = loadID
        let target = CMTime(seconds: position, preferredTimescale: 600)
        seeking = true; playing = true
        let playTicket = intent.beginSource(play: true)
        let seekTicket = seeks.begin()
        nowPlaying()
        return RecordingLoad(source: source, player: player, request: request, target: target, playTicket: playTicket, seekTicket: seekTicket)
    }

    private func finishRecording(_ load: RecordingLoad) async {
        guard loadID == load.request, seeks.isCurrent(load.seekTicket) else { return }
        defer { if loadID == load.request, seeks.isCurrent(load.seekTicket) { starting = false } }
        let success = await seekRecording(load.player, load.target)
        guard loadID == load.request, seeks.isCurrent(load.seekTicket) else { return }
        guard !Task.isCancelled, load.source.refreshed() != nil else { clearSource(); return }
        seeking = false
        if success && playing && intent.allowsPlay(after: load.playTicket) { play() }
        else {
            if !success && playing { problem = "The recording couldn't open at that time"; playing = false }
            nowPlaying()
        }
    }

    private var exactPosition: Double {
        let time = player?.currentTime().seconds ?? position
        guard time.isFinite, time >= 0 else { return position }
        // Read aloud: the player's time is the sentence's; the text's time adds the sentences before it.
        if spoken != nil { return player?.currentItem == nil ? position : timeline.start(of: spokenUnit) + time }
        return time
    }
    @discardableResult private func closeSpan(at seconds: Double? = nil) -> Bool {
        do {
            if try playback?.stop(seconds: seconds ?? exactPosition) == true { sermonSource?.didWriteSpan() }
            return true
        }
        catch { problem = "Couldn't keep the listening span: " + error.localizedDescription; return false }
    }
    private func beginSpanIfPlaying() {
        guard playing, !seeking, player?.timeControlStatus == .playing else { return }
        if let source = sermonSource, source.refreshed() == nil { clearSource(); return }
        do {
            if try playback?.play(seconds: exactPosition, rate: rate) == true { sermonSource?.didWriteSpan() }
        }
        catch { problem = error.localizedDescription; player?.pause(); playing = false }
    }
    @discardableResult private func stopSource() -> Bool {
        pause()
        seeks.invalidate(); seeking = false
        return closeSpan()
    }
    /// A changed or removed setting stops the old source, including changes arriving by sync/ops.
    func refreshRecordingSource() {
        guard let source = sermonSource else { return }
        if source.refreshed() == nil { clearSource() }
    }
    func appDidEnterBackground() { if sermonSource != nil { pause() } }

    func play() {
        guard let player else { return }
        voiceIdle?.cancel()
        // A text read to its end plays again from the start.
        if let text = spoken, (player as? AVQueuePlayer)?.items().isEmpty == true, queuedThrough >= text.units.count - 1, !failedUnits.isEmpty || spokenFiles.count > 0 {
            intent.request(play: true); prepareAudioSession(); playing = true
            _ = seekSpoken(0)
            return
        }
        // A text whose rendering stopped (the voice failed to load, say) starts it again on Play.
        if let text = spoken, renderTask == nil,
           text.units.indices.contains(where: { spokenFiles[$0] == nil && !failedUnits.contains($0) }) {
            problem = nil
            startRenderingNow(from: spokenUnit)
        }
        intent.request(play: true)
        prepareAudioSession()
        playing = true
        if !seeking { player.playImmediately(atRate: Float(rate)); beginSpanIfPlaying() }
        nowPlaying()
    }
    func pause() {
        intent.request(play: false)
        player?.pause()
        position = exactPosition
        playing = false
        _ = closeSpan()
        nowPlaying()
    }
    func toggle() { playing ? pause() : play() }

    /// The player turned off: Close pauses (the author's pick D7) and ends a sleep timer.
    func close() {
        pause()
        setSleep(nil)
        letVoiceGoLaterNow()
    }

    /// Retires a source and all its pending completions. Close still just pauses; this is for
    /// an unavailable study/source, and for callers releasing a scratch study.
    func clearSource() {
        close()
        loadID = UUID(); seeks.invalidate(); sourceID = UUID()
        _ = intent.beginSource(play: false)
        stopObserving()
        leaveSpokenNow()
        player?.replaceCurrentItem(with: nil)
        playback = nil; sermonSource = nil; recentSermon = nil; current = nil
        clearLoop()
        loopChapter = false
        seeking = false; starting = false; position = 0; duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Stop after so many minutes, or when the chapter ends; nil turns the timer off.
    func setSleep(_ choice: SleepTimer.Choice?) {
        sleepTask?.cancel()
        sleepTask = nil
        guard let choice else { sleep = nil; return }
        let timer = SleepTimer(choice)
        sleep = timer
        guard let deadline = timer.deadline else { return }
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self, self.sleep == timer else { return }
            self.sleep = nil
            self.pause()
        }
    }

    /// A chapter asked for from outside the app (wordsoflife://listen/…, the Listen to a Chapter
    /// action): started, or what's wrong.
    func request(book: String, chapter: Int) -> String? {
        guard isAvailable else { return "The World English Bible recording isn’t in your library yet." }
        guard recording.chapter(book: book, chapter: chapter) != nil else { return "The recording has no \(book) \(chapter)." }
        // Set before the bar appears, so its paused preload doesn't fetch the chapter a second time.
        starting = true
        Task {
            await open(book: book, chapter: chapter, play: true)
            starting = false
        }
        return nil
    }

    @discardableResult func skip(_ seconds: Double) -> Task<Void, Never>? {
        let target = max(0, position + seconds)
        return seek(to: duration > 0 ? min(duration, target) : target)
    }
    @discardableResult func seek(to seconds: Double) -> Task<Void, Never>? {
        if spoken != nil { return seekSpoken(seconds) }
        guard seconds.isFinite, seconds >= 0, let player, closeSpan() else { return nil }
        player.pause()
        let request = seeks.begin()
        let sourceRequest = sourceID
        seeking = true; position = seconds
        return Task {
            let success = await seekRecording(player, CMTime(seconds: seconds, preferredTimescale: 600))
            guard !Task.isCancelled, seeks.isCurrent(request), sourceID == sourceRequest else { return }
            if let source = sermonSource, source.refreshed() == nil { clearSource(); return }
            seeking = false; starting = false
            if success && playing { play() }
            nowPlaying()
        }
    }

    /// The chapter before or after, playing if this one was.
    func step(_ offset: Int) async {
        if let text = spoken {
            let source = sourceID
            if let neighbour = spokenNeighbour, let next = await neighbour(text, offset), sourceID == source { readAloud(next, play: playing) }
            return
        }
        guard let current, let next = recording.neighbour(of: current, offset) else { return }
        await load(next, play: playing)
    }

    /// A chapter by its place (the reader's chapter, a Claude op…).
    func open(book: String, chapter: Int, play: Bool) async {
        guard let c = recording.chapter(book: book, chapter: chapter) else {
            problem = "The recording has no \(book) \(chapter)."
            return
        }
        if current == c, player != nil {
            if play { self.play() }
            return
        }
        await load(c, play: play)
    }

    private func observe(_ player: AVPlayer, _ item: AVPlayerItem) {
        let request = sourceID
        statusObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.sourceID == request, self.player?.currentItem === item else { return }
                if self.player?.timeControlStatus == .playing { self.beginSpanIfPlaying() } else { _ = self.closeSpan() }
            }
        }
        failedObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.sourceID == request, self.player?.currentItem === item else { return }
                self.pause(); self.problem = "The recording couldn't keep playing"
            }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self, weak player] time in
            MainActor.assumeIsolated {
                guard let self, self.sourceID == request, self.player?.currentItem === item else { return }
                self.position = time.seconds.isFinite ? time.seconds : 0
                if let d = player?.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                if self.playing, self.sermonSource == nil, let a = self.loopStart, let b = self.loopEnd, b > a + 0.5, self.position >= b {
                    self.seek(to: a)
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.sourceID == request, self.player?.currentItem === item else { return }
                // A sleep timer set for the chapter's end always stops here, even if chapter repeat is on.
                if self.sleep?.endsWithChapter == true {
                    _ = self.closeSpan()
                    self.playing = false
                    self.sleep = nil
                    self.nowPlaying()
                    return
                }
                if self.sermonSource == nil, self.loopChapter || self.hasABLoop {
                    let target = self.loopStart ?? 0
                    self.seek(to: target)
                    self.play()
                    return
                }
                _ = self.closeSpan()
                self.playing = false
                guard self.sermonSource == nil, self.continues, let current = self.current, let next = self.recording.neighbour(of: current, 1) else {
                    self.nowPlaying()
                    return
                }
                Task { await self.load(next, play: true) }
            }
        }
    }

    private func stopObserving() {
        statusObserver = nil
        itemObserver = nil
        if let failedObserver { NotificationCenter.default.removeObserver(failedObserver) }; failedObserver = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
    }

    // MARK: The lock screen, Control Center and media keys

    private func nowPlaying() {
        guard let sourceTitle else { return }
        let artist = spoken.map { "\($0.from), read aloud" } ?? (sermonSource == nil ? "\(title) · read by \(reader)" : "Sermon recording")
        let album = spoken != nil ? "Words of Life" : sermonSource == nil ? "World English Bible (not \(StudyBible.id))" : "Sermons I heard"
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: sourceTitle,
            MPMediaItemPropertyArtist: artist,
            MPMediaItemPropertyAlbumTitle: album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
        ]
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
        #endif
    }

    private func setUpCommands() {
        guard !commandsReady else { return }
        commandsReady = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.play() }; return .success }
        center.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.pause() }; return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.toggle() }; return .success }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipBackwardCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.skip(-15) }; return .success }
        center.skipForwardCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.skip(30) }; return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { if let self { Task { await self.step(1) } } }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { if let self { Task { await self.step(-1) } } }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.seek(to: event.positionTime) }
            return .success
        }
        center.changePlaybackRateCommand.supportedPlaybackRates = ChapterAudio.speeds.map { NSNumber(value: $0) }
        center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.rate = Double(event.playbackRate) }
            return .success
        }
    }

    // MARK: Fetching (iPhone and iPad; the Mac too, if its downloads folder is gone)

    private var base: String { info["audio_base"] ?? "https://audiotreasure.com/content/WEBD_AT/" }

    /// One chapter from the source, checked against the Mac's SHA-256.
    @discardableResult
    func fetch(_ c: ChapterAudio.Chapter) async throws -> URL {
        guard let url = ChapterAudio.source(c, base: base) else { throw ChapterAudio.Problem.damaged(c.label) }
        fetching = fetching ?? c.label
        defer { if fetching == c.label { fetching = nil } }
        let (temp, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: temp)
            throw URLError(.badServerResponse)
        }
        let kept = try ChapterAudio.keep(temp, as: c, in: folder)
        filesChanged += 1
        return kept
    }

    /// A whole book onto this device, a chapter at a time, so it plays without the internet.
    func fetch(book: String) async {
        let missing = recording.missing(recording.book(book), in: folder)
        problem = nil
        for (n, c) in missing.enumerated() {
            fetching = "\(book): \(n + 1) of \(missing.count)"
            do { try await fetch(c) } catch {
                problem = error.localizedDescription
                break
            }
        }
        fetching = nil
    }

    /// The Mac playing the recording from the downloads folder: its own copy, never removed from here.
    var keepsOwnCopy: Bool { folder.path == info["audio_folder"] }

    /// Takes a book's chapters off this device (not the one playing).
    func remove(book: String) {
        guard !keepsOwnCopy else { return }
        if current?.book == book {
            pause()
            player?.replaceCurrentItem(with: nil)
            current = nil
        }
        recording.remove(book: book, from: folder)
        filesChanged += 1
    }
}

// MARK: Read aloud (lane read-aloud)

extension AudioPlayer {
    /// Reads a text aloud from a sentence: the voice renders the sentences ahead (cached, so a text
    /// heard again plays at once) and they play one after another in an AVQueuePlayer, so speed, the
    /// lock screen and playing with the screen off are the recording's own.
    func readAloud(_ text: SpokenText, from start: Int = 0, play: Bool) {
        guard canReadAloud else { problem = ReadAloudVoice.Problem.unavailable.localizedDescription; return }
        guard !text.units.isEmpty else { problem = "There’s nothing to read aloud on this page."; return }
        loadID = UUID()
        guard stopSource() else { return }
        sourceID = UUID()
        stopObserving()
        leaveSpokenNow()
        player?.replaceCurrentItem(with: nil)
        let queue = AVQueuePlayer()
        queue.actionAtItemEnd = .advance
        queue.defaultRate = Float(rate)
        player = queue
        current = nil; sermonSource = nil; playback = nil
        clearLoop()
        if !text.isBible { loopChapter = false }
        spoken = text
        timeline = SpokenTimeline(text.units)
        spokenUnit = min(max(0, start), text.units.count - 1)
        queuedThrough = spokenUnit - 1
        position = timeline.start(of: spokenUnit)
        duration = timeline.total
        problem = nil; followPaused = false; followed = nil; followPlaced = false; starting = false
        followSince = .now
        observeSpoken(queue)
        setUpCommands()
        onSpoken?(text, text.units[spokenUnit])
        if play { self.play() } else { playing = false; nowPlaying() }
        startRenderingNow(from: spokenUnit)
    }

    /// Whether this text (a chapter of a Bible, a page) is what's being read aloud.
    func isReading(_ place: SpokenText.Place) -> Bool { spoken?.place == place }

    /// Where a sentence of the text read aloud starts on its time line.
    func spokenTime(of unit: Int) -> Double { timeline.start(of: unit) }

    /// Ends reading aloud: its queue emptied, its rendering stopped (files already made stay cached).
    fileprivate func leaveSpokenNow() {
        renderTask?.cancel(); renderTask = nil
        guard spoken != nil else { return }
        (player as? AVQueuePlayer)?.removeAllItems()
        itemObserver = nil
        spoken = nil
        timeline = SpokenTimeline()
        spokenFiles = [:]; failedUnits = []; itemUnits = [:]
        queuedThrough = -1; pendingOffset = nil; spokenUnit = 0
        preparingVoice = false; followPaused = false
        spokenLoop = (nil, nil)
    }

    /// A plain player for a recording: a read-aloud queue is let go first.
    fileprivate func plainPlayerNow() -> AVPlayer {
        if let player, !(player is AVQueuePlayer) { return player }
        (player as? AVQueuePlayer)?.removeAllItems()
        return AVPlayer()
    }

    /// Renders from a sentence on (then the ones before it, for a seek back), queuing each as it's
    /// ready. Sentences already in the cache are queued first, without waiting for the voice to load;
    /// once every sentence is made, the next text's first ones are made too, so on into the next starts
    /// at once (on a locked iPhone too).
    fileprivate func startRenderingNow(from start: Int) {
        renderTask?.cancel()
        guard let text = spoken else { return }
        let source = sourceID
        let voice = self.voice
        let units = text.units
        let order = Array(start..<units.count) + Array(0..<start)
        renderTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.sourceID == source, !Task.isCancelled { self.renderTask = nil } }
            // The cache first: a text heard before plays at once.
            let missing = order.filter { self.spokenFiles[$0] == nil && !self.failedUnits.contains($0) }
            let found = await Task.detached(priority: .userInitiated) { () -> [(Int, URL, Double)] in
                missing.compactMap { i in voice.cached(units[i]).map { (i, $0.url, $0.seconds) } }
            }.value
            guard self.sourceID == source, !Task.isCancelled else { return }
            for (i, url, seconds) in found {
                self.spokenFiles[i] = url
                self.timeline.rendered(i, seconds: seconds)
            }
            if !found.isEmpty { self.duration = self.timeline.total; self.reanchorLoop(); self.enqueueReady() }
            let toMake = missing.filter { self.spokenFiles[$0] == nil }
            if !toMake.isEmpty {
                if !voice.isLoaded { self.preparingFirstTime = voice.needsCompiling; self.preparingVoice = true }
                do {
                    try await Task.detached(priority: .userInitiated) { try await voice.prepare() }.value
                } catch {
                    guard self.sourceID == source, !Task.isCancelled else { return }
                    self.preparingVoice = false
                    self.problem = "The voice couldn’t start: " + error.localizedDescription
                    // Sentences from the cache already playing go on; with none, Play waits for the voice.
                    if (self.player as? AVQueuePlayer)?.items().isEmpty ?? true { self.pause() }
                    return
                }
                guard self.sourceID == source, !Task.isCancelled else { return }
                self.preparingVoice = false
                for i in toMake {
                    guard self.sourceID == source, !Task.isCancelled else { return }
                    if self.spokenFiles[i] != nil || self.failedUnits.contains(i) { continue }
                    let unit = units[i]
                    do {
                        let made = try await Task.detached(priority: .userInitiated) { try await voice.render(unit) }.value
                        guard self.sourceID == source, !Task.isCancelled else { return }
                        self.spokenFiles[i] = made.url
                        self.timeline.rendered(i, seconds: made.seconds)
                    } catch {
                        guard self.sourceID == source, !Task.isCancelled else { return }
                        self.failedUnits.insert(i)
                        self.problem = "A sentence couldn’t be read aloud: " + error.localizedDescription
                    }
                    self.duration = self.timeline.total
                    self.reanchorLoop()
                    self.enqueueReady()
                }
            }
            // On into the next: its first sentences made now, while this one plays.
            if self.continues, let neighbour = self.spokenNeighbour, let next = await neighbour(text, 1) {
                for unit in next.units.prefix(3) {
                    guard self.sourceID == source, !Task.isCancelled else { return }
                    _ = try? await Task.detached(priority: .utility) { try await voice.render(unit) }.value
                }
            }
            Task.detached(priority: .utility) { ReadAloudCache.trim(voice.folder) }
        }
    }

    /// Sentences kept in the player ahead of the one playing (a seek rebuilds only these).
    private static let queueAhead = 6

    /// Puts the sentences that are ready, in order from the last queued and a few ahead of the one
    /// playing, into the player; starts it when it had run dry while playing.
    private func enqueueReady() {
        guard let queue = player as? AVQueuePlayer, let text = spoken else { return }
        let wasEmpty = queue.items().isEmpty
        var added = false
        var next = queuedThrough + 1
        while next < text.units.count, next <= spokenUnit + Self.queueAhead {
            if failedUnits.contains(next) { queuedThrough = next; next += 1; continue }
            guard let url = spokenFiles[next] else { break }
            let item = AVPlayerItem(url: url)
            item.audioTimePitchAlgorithm = .timeDomain
            itemUnits[ObjectIdentifier(item)] = next
            queue.insert(item, after: nil)
            queuedThrough = next
            added = true
            next += 1
        }
        // The last sentences failed with the queue already dry: the text has ended all the same.
        if !added, wasEmpty, playing, !seeking, queue.currentItem == nil, queuedThrough >= text.units.count - 1 {
            spokenEnded()
            return
        }
        guard added, wasEmpty else { return }
        if let offset = pendingOffset, let first = queue.currentItem, itemUnits[ObjectIdentifier(first)] == spokenUnit {
            pendingOffset = nil
            let source = sourceID
            let ticket = seeks.begin()
            seeking = true
            Task {
                _ = await seekRecording(queue, CMTime(seconds: offset, preferredTimescale: 600))
                guard sourceID == source, seeks.isCurrent(ticket) else { return }
                seeking = false
                if playing { queue.playImmediately(atRate: Float(rate)) }
                nowPlaying()
            }
        } else if playing, !seeking {
            queue.playImmediately(atRate: Float(rate))
        }
    }

    private func observeSpoken(_ queue: AVQueuePlayer) {
        let request = sourceID
        itemObserver = queue.observe(\.currentItem, options: [.new]) { [weak self] queue, _ in
            let item = queue.currentItem
            Task { @MainActor [weak self] in
                guard let self, self.sourceID == request, self.player === queue else { return }
                self.spokenItemChanged(item)
            }
        }
        timeObserver = queue.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self, weak queue] time in
            MainActor.assumeIsolated {
                guard let self, self.sourceID == request, let queue, self.player === queue, queue.currentItem != nil else { return }
                let into = time.seconds.isFinite ? max(0, time.seconds) : 0
                self.position = self.timeline.start(of: self.spokenUnit) + into
                if self.playing, let a = self.loopStart, let b = self.loopEnd, b > a + 0.5, self.position >= b {
                    self.seek(to: a)
                }
            }
        }
    }

    /// The queue moved on to another sentence, or ran out. Read from the queue as it is now: the notice
    /// can arrive after a seek emptied and refilled it, and that stale "nothing playing" mustn't end the text.
    private func spokenItemChanged(_ noticed: AVPlayerItem?) {
        guard let text = spoken, let queue = player as? AVQueuePlayer else { return }
        let item = queue.currentItem
        if let item, let unit = itemUnits[ObjectIdentifier(item)] {
            if unit != spokenUnit {
                spokenUnit = unit
                position = timeline.start(of: unit)
                onSpoken?(text, text.units[unit])
                nowPlaying()
                enqueueReady()
            }
            return
        }
        guard item == nil, queue.items().isEmpty, !seeking else { return }
        // Ran dry before the next sentence was ready: it starts when it's queued (enqueueReady), unless
        // nothing is rendering any more (the voice failed after the cached sentences): then it pauses.
        guard queuedThrough >= text.units.count - 1 else {
            if renderTask == nil, playing { pause() }
            return
        }
        spokenEnded()
    }

    /// The text's end: the sleep timer's end of chapter, repeat, or on into the next, as a recording's end.
    private func spokenEnded() {
        guard let text = spoken else { return }
        position = timeline.total
        if sleep?.endsWithChapter == true {
            playing = false; sleep = nil; nowPlaying(); letVoiceGoLaterNow()
            return
        }
        if text.isBible, loopChapter || hasABLoop {
            seek(to: loopStart ?? 0)
            return
        }
        playing = false
        guard continues, let neighbour = spokenNeighbour else { nowPlaying(); letVoiceGoLaterNow(); return }
        let source = sourceID
        Task {
            guard let next = await neighbour(text, 1), sourceID == source, !playing else { nowPlaying(); letVoiceGoLaterNow(); return }
            readAloud(next, play: true)
        }
    }

    /// A seek in a text read aloud: the sentence at that time and the time into it.
    private func seekSpoken(_ seconds: Double) -> Task<Void, Never>? {
        guard let queue = player as? AVQueuePlayer, let text = spoken, seconds.isFinite, seconds >= 0 else { return nil }
        let target = timeline.place(at: min(seconds, max(0, timeline.total - 0.05)))
        queue.pause()
        queue.removeAllItems()
        itemUnits = [:]
        spokenUnit = target.unit
        queuedThrough = target.unit - 1
        pendingOffset = target.offset > 0.15 ? target.offset : nil
        position = timeline.start(of: target.unit) + target.offset
        onSpoken?(text, text.units[target.unit])
        if spokenFiles[target.unit] == nil, !failedUnits.contains(target.unit) { startRenderingNow(from: target.unit) }
        enqueueReady()
        nowPlaying()
        return nil
    }

    /// The voice's model (about 95 MB) is let go five minutes after the player stops.
    fileprivate func letVoiceGoLaterNow() {
        voiceIdle?.cancel()
        let voice = self.voice
        voiceIdle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled, let self, !self.playing else { return }
            voice.release()
        }
    }
}
