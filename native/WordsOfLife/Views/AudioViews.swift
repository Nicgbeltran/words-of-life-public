import SwiftUI

/// The reader's Listen button: the chapter on the page read aloud by the voice on the device (lane
/// read-aloud; the World English Bible recording where the voice isn't in the build), playing at
/// once, its bar under the chapter. Lit only while the player is on the Bible.
struct ListenButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.canListen {
            let lit = model.listeningToBible
            Button { model.toggleBibleListening() } label: {
                ToolbarFace(name: "Listen", icon: lit ? "headphones.circle.fill" : "headphones")
            }
            .accessibilityLabel(lit ? "Close the player" : "Listen to this chapter")
            .help(lit ? "Close the player" : "Listen: this chapter read aloud")
        }
    }
}

/// The player: under the chapter for the Bible, at the window's foot for a book page or a sermon
/// recording (it outlives its tab). What's read and from which Bible or book (the header: a menu of
/// sources only when there's a choice, the World English Bible recording while the page shows the
/// WEB, a sermon recording once heard), its time, play and pause, back 15 seconds and on 30, the
/// chapters (or pages) either side, speed, on into the next, whether the reader follows, a sleep
/// timer, and (iPhone and iPad) the WEB recording's books fetched for listening offline. Its ✕ turns
/// the player off, which pauses it (AppModel.listening).
struct ChapterAudioBar: View {
    @Environment(AppModel.self) private var model
    @State private var books = false
    /// Where the slider is being dragged to while reading aloud: the seek waits for the drag to end
    /// (each seek rebuilds the queue of sentences).
    @State private var scrub: Double?
    private var player: AudioPlayer { AudioPlayer.shared }

    var body: some View {
        @Bindable var player = player
        let here = model.location
        let chapter = player.recording.chapter(book: here.book, chapter: here.chapter)
        let readsWEB = player.current != nil && player.sermonSource == nil && player.spoken == nil
        let page = player.readsPage
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label {
                    Text(headerTitle).accessibilityIdentifier("audioSourceTitle")
                } icon: { Image(systemName: "headphones") }
                    .font(.caption.weight(.semibold))
                // The header's Source menu, beside what's heard, only when there's a choice.
                if sourceChoices {
                    Menu { sourceItems(here) } label: {
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Audio source")
                    .accessibilityIdentifier("audio.source")
                    .help("Audio source")
                }
                if readsWEB || (!player.hasSource && !player.canReadAloud) {
                    Text("Not \(StudyBible.id)").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .help("The recording reads the World English Bible (an older printing of it), not the \(StudyBible.id) you study.")
                }
                Spacer()
                Button { if player.sermonSource != nil { player.pause() }; model.listening = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Close the player")
            }
            if let sourceTitle = player.sourceTitle {
                HStack(spacing: 8) {
                    Text(sourceTitle).font(.study(15).weight(.semibold))
                        .accessibilityIdentifier("audio.title")
                    if let current = player.current, current.book != here.book || current.chapter != here.chapter {
                        Button("Go there") { model.jump(to: .init(book: current.book, chapter: current.chapter)) }
                            .font(.caption).buttonStyle(.borderless)
                    } else if spokenElsewhere(here) {
                        Button("Go there") { model.goToSpoken() }
                            .font(.caption).buttonStyle(.borderless)
                            .accessibilityIdentifier("audio.goThere")
                    }
                    Spacer()
                    Text("\(ChapterAudio.time(player.position)) / \(ChapterAudio.time(player.duration))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("audio.time")
                }
                Slider(value: Binding(get: { scrub ?? min(player.position, max(player.duration, player.position, 1)) },
                                      set: { value in if player.spoken != nil { scrub = value } else { player.seek(to: value) } }),
                       in: 0...max(player.duration, player.position, 1),
                       onEditingChanged: { editing in
                           guard !editing, let value = scrub else { return }
                           scrub = nil
                           player.seek(to: value)
                       })
                    .accessibilityLabel("Place in \(sourceTitle)")
            }
            HStack(spacing: 14) {
                if player.sermonSource == nil { Button { Task { await player.step(-1) } } label: { Image(systemName: "backward.end.fill") }
                    .accessibilityLabel(page ? "The page before" : "The chapter before").help(page ? "The page before" : "The chapter before")
                }
                Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }
                    .accessibilityLabel("Back 15 seconds").help("Back 15 seconds")
                Button {
                    if player.readsPage || player.sermonSource != nil {
                        player.toggle()
                    } else if player.canReadAloud && !readsWEB {
                        // Read aloud: a paused text of another chapter gives way to the page's.
                        if let spoken = player.spoken, case .bible(let bible, let book, let number) = spoken.place,
                           player.playing || (book == here.book && number == here.chapter && bible == model.pageBibleName(here.book, here.chapter)) {
                            player.toggle()
                        } else {
                            model.listenToChapter()
                        }
                    } else if !player.hasSource || (player.sermonSource == nil && chapter != nil && player.current != chapter && !player.playing) {
                        Task { await player.open(book: here.book, chapter: here.chapter, play: true) }
                    } else {
                        player.toggle()
                    }
                } label: {
                    Image(systemName: player.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 30))
                }
                .accessibilityLabel(player.playing ? "Pause" : "Play")
                .keyboardShortcut(.space, modifiers: [.option])
                .help(player.playing ? "Pause (⌥Space)" : "Play (⌥Space)")
                Button { player.skip(30) } label: { Image(systemName: "goforward.30") }
                    .accessibilityLabel("On 30 seconds").help("On 30 seconds")
                if player.sermonSource == nil { Button { Task { await player.step(1) } } label: { Image(systemName: "forward.end.fill") }
                    .accessibilityLabel(page ? "The next page" : "The chapter after").help(page ? "The next page" : "The chapter after")
                }
                Menu {
                    Picker("Speed", selection: $player.rate) {
                        ForEach(ChapterAudio.speeds, id: \.self) { s in Text(speed(s)).tag(s) }
                    }
                } label: { Text(speed(player.rate)).font(.callout.monospacedDigit()) }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Speed \(speed(player.rate))")
                    .help("Speed")
                Spacer(minLength: 0)
                if player.sermonSource == nil {
                if !page {
                Toggle(isOn: $player.loopChapter) { Image(systemName: "repeat") }
                    .toggleStyle(.button)
                    .accessibilityLabel("Repeat chapter")
                    .help("Repeat this chapter continuously for memorization")
                Menu {
                    Button("Set Loop Start (A)") { player.setLoopPointA() }
                    Button("Set Loop End (B)") { player.setLoopPointB() }
                        .disabled(player.position <= (player.loopStart ?? 0) + 0.5)
                    if player.loopStart != nil || player.loopEnd != nil {
                        Divider()
                        Button("Clear A–B Loop") { player.clearLoop() }
                    }
                } label: {
                    Text(player.hasABLoop ? "A–B" : (player.loopStart != nil ? "A…" : "A–B"))
                        .font(.caption.monospacedDigit().weight(player.hasABLoop || player.loopStart != nil ? .bold : .regular))
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("A–B passage audio repeat loop")
                .accessibilityIdentifier("audio.abLoop")
                }
                Toggle(isOn: $player.continues) { Image(systemName: "text.line.first.and.arrowtriangle.forward") }
                    .toggleStyle(.button)
                    .accessibilityLabel(page ? "On into the next page" : "On into the next chapter")
                    .help(page ? "On into the next page when this one ends" : "On into the next chapter when this one ends")
                Toggle(isOn: $player.follows) { Image(systemName: "book.pages") }
                    .toggleStyle(.button)
                    .accessibilityLabel(page ? "The book turns to the page being read" : "The reader follows the chapter being read")
                    .help(page ? "The book turns to the page being read" : "The reader turns to the chapter being read")
                }
                Menu {
                    ForEach(player.menuItems) { item in
                        switch item {
                        case .sleepTimer: sleepItems
                        case .chapterDownloads: fetchItems(chapter)
                        case .downloadedAudio: Button("Audio on this device…") { books = true }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("More")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            if let sleep = player.sleep {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz").foregroundStyle(.secondary)
                    if let deadline = sleep.deadline {
                        Text("Stops in \(Text(timerInterval: Date.now...max(deadline, .now), countsDown: true))")
                    } else {
                        Text(AudioMenu.endMessage(title: player.sourceTitle))
                    }
                    Button("Cancel") { player.setSleep(nil) }.buttonStyle(.borderless)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
            if player.preparingVoice {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(player.preparingFirstTime ? "Getting the voice ready (the first time takes a few seconds)…" : "Getting the voice ready…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("audio.preparingVoice")
            } else if let fetching = player.fetching {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Fetching \(fetching)…").font(.caption).foregroundStyle(.secondary)
                }
            } else if let problem = player.problem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            } else if player.sermonSource == nil, player.spoken == nil, readsWEB || !player.canReadAloud, let chapter, !player.isHere(chapter), player.current != chapter {
                Text("\(chapter.label) isn’t on this device yet: Play fetches it (\(megabytes(chapter.bytes))), or fetch all of \(chapter.book) to listen offline.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .onAppear {
            // This window's reader follows what's read aloud.
            player.onChapter = { c in
                guard player.follows, model.tab == nil, !model.showingToday else { return }
                let place = AppModel.Location(book: c.book, chapter: c.chapter)
                if model.location != place { model.location = place }
            }
            // This window gives a text read aloud its next and follows it (Model/ReadAloudListening.swift).
            if player.spoken != nil { model.readAloudHere() }
            if !player.hasSource, !player.starting, !player.canReadAloud, let chapter { Task { await player.preload(chapter) } }
        }
        .sheet(isPresented: $books) { AudioBooksSheet() }
    }

    /// The sleep timer: so many minutes, or the chapter's end (Model/SleepTimer.swift).
    private var sleepItems: some View {
        Menu {
            Button { player.setSleep(nil) } label: {
                if player.sleep == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
            }
            ForEach(SleepTimer.choices) { choice in
                // A book page read aloud ends at its page's end.
                let title = player.readsPage && choice == .endOfChapter ? "End of Page" : choice.title
                Button { player.setSleep(choice) } label: {
                    if player.sleep?.choice == choice { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
            }
        } label: {
            Label("Sleep Timer", systemImage: "moon.zzz")
        }
    }

    @ViewBuilder private func fetchItems(_ chapter: ChapterAudio.Chapter?) -> some View {
        if let chapter, !player.keepsOwnCopy {
            let book = player.recording.book(chapter.book)
            let missing = player.recording.missing(book, in: player.folder)
            if !missing.isEmpty {
                Button("Fetch all of \(chapter.book) (\(megabytes(missing.reduce(0) { $0 + $1.bytes })))") {
                    Task { await player.fetch(book: chapter.book) }
                }
            }
            if missing.count < book.count {
                Button("Remove \(chapter.book) from this device", role: .destructive) { player.remove(book: chapter.book) }
            }
        }
    }

    /// The header: what's heard, and from what ("NASB95, read aloud", "World English Bible, read by
    /// David Williams", a sermon's title).
    private var headerTitle: String {
        if let sermon = player.sermonSource { return sermon.title }
        if let spoken = player.spoken { return "\(spoken.from), read aloud" }
        if player.current != nil || !player.canReadAloud { return "\(player.title), read by \(player.reader)" }
        return "\(model.chosenBible.map { $0.short.isEmpty ? $0.name : $0.short } ?? StudyBible.id), read aloud"
    }

    /// A choice of sources: the WEB recording while the page shows the WEB (the page decides,
    /// the author 2026-11-29), or a sermon recording once heard, beside read aloud.
    private var sourceChoices: Bool {
        guard !player.readsPage else { return false }
        let web = player.isAvailable && (model.readerOptions.bible == "WEB" || player.current != nil)
        return (player.canReadAloud && web) || player.recentSermon != nil
    }

    @ViewBuilder private func sourceItems(_ here: AppModel.Location) -> some View {
        if player.canReadAloud {
            Button("\(model.chosenBible.map { $0.short.isEmpty ? $0.name : $0.short } ?? StudyBible.id), Read Aloud") {
                model.showBible()
                if Device.isPhone { model.phoneTab = .bible }
                model.listenToChapter()
            }
        }
        if player.isAvailable, model.readerOptions.bible == "WEB" || player.current != nil {
            Button("World English Bible, Read by \(player.reader)") {
                model.showBible()
                if Device.isPhone { model.phoneTab = .bible }
                Task { await player.open(book: here.book, chapter: here.chapter, play: true) }
            }
        }
        if let recent = player.recentSermon {
            Button(recent.title) { _ = player.listen(to: recent) }
        }
    }

    /// What's read aloud isn't on screen (another chapter, a page not open), or following paused.
    private func spokenElsewhere(_ here: AppModel.Location) -> Bool {
        guard let spoken = player.spoken else { return false }
        if player.followPaused { return true }
        switch spoken.place {
        case .bible(_, let book, let number): return book != here.book || number != here.chapter
        case .page(let id): return !model.openBooks.contains { $0.pageID == id }
        }
    }

    private func speed(_ s: Double) -> String {
        (s == s.rounded() ? String(Int(s)) : String(format: "%g", s)) + "×"
    }
}

func megabytes(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

/// What of the recording is on this device, book by book, with Remove; and the licence.
struct AudioBooksSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var player: AudioPlayer { AudioPlayer.shared }

    var body: some View {
        let _ = player.filesChanged
        let here = player.recording.downloaded(in: player.folder)
        NavigationStack {
            List {
                Section {
                    if player.keepsOwnCopy {
                        Text("This Mac plays the whole recording from \(player.folder.path) (\(megabytes(here.reduce(0) { $0 + $1.bytes }))).")
                            .font(.callout)
                    } else if here.isEmpty {
                        Text("No chapters on this device yet. Play fetches a chapter; the player’s ⋯ menu fetches a whole book to listen to offline.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                if !player.keepsOwnCopy, !here.isEmpty {
                    Section("On this device: \(megabytes(here.reduce(0) { $0 + $1.bytes }))") {
                        ForEach(here, id: \.book) { b in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(b.book)
                                    Text(b.have == b.of ? "All \(b.of) chapters, \(megabytes(b.bytes))" : "\(b.have) of \(b.of) chapters, \(megabytes(b.bytes))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Remove", role: .destructive) { player.remove(book: b.book) }
                            }
                        }
                    }
                }
                Section("The recording") {
                    Text(player.licence).font(.caption)
                    if let source = player.info["audio_source"], let url = URL(string: source) {
                        Link("AudioTreasure: World English Bible", destination: url).font(.caption)
                    }
                }
            }
            .navigationTitle("World English Bible audio")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .sheetSize(minWidth: 460, minHeight: 420)
    }
}
