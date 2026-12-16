import SwiftData
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct WordsOfLifeApp: App {
    private let container: ModelContainer
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // docs/testflight.md step 2: the public container's schema, then the app quits.
        CloudKitSchema.initializeIfAsked()
        SpeedMeter.startIfAsked()
        #endif
        #if !PUBLIC_EDITION
        TimingLog.start()
        #endif
        // Choose the folder and sync gate before opening anything; URL routing runs later.
        let startup = Store.startup
        #if PUBLIC_EDITION
        // The free library, put where the readers look before any opens (PublicEdition): the one
        // inside the app, or a newer one downloaded and checked earlier (LibraryPacks; off, and the
        // bundled folder, unless a manifest address is set).
        PublicEdition.seedLibrary(into: ReferenceData.folder, from: LibraryPacks.launchFolder())
        #endif
        #if os(iOS)
        // New versions of the library that came through iCloud Drive, put in place before
        // anything opens them (ReferenceSync.swift).
        if ReferenceSync.enabled { ReferenceSync.installStaged(in: ReferenceData.folder) }
        LaunchPhases.mark(.staged)
        #endif
        #if os(macOS) && CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)
        // A change goes to iCloud now, in the background too (SyncPriority.swift, SyncNudge.swift).
        if startup.syncEnabled {
            SyncPriority.installAtLaunch()
            SyncNudge.shared.watchOpening(of: startup.folder.appending(path: "Study.store"))
        }
        #endif
        let (container, syncProblem, storeProblem) = Store.makeContainer()
        #if os(macOS) && CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)
        SyncNudge.shared.opened(syncing: startup.syncEnabled && syncProblem == nil && storeProblem == nil)
        #endif
        LaunchPhases.mark(.store)
        self.container = container
        // Which drawings' and pieces' files are missing, found on a worker beside the model's making (DrawingFiles).
        DrawingFiles.begin(container)
        // Photos on handwritten pages are read from here when a page draws (PagePhotos.swift).
        PagePhotos.container = container
        // What this device reads in the handwriting, kept beside the store (HandwritingIndex.swift).
        HandwritingIndex.current = HandwritingIndex(folder: Store.folder)
        // The books a person added, as this device reads them, beside its store (OwnBooksIndex.swift).
        Books.ownIndex = OwnBooksIndex.url(store: Store.folder)
        #if DEBUG
        if let wait = ProcessInfo.processInfo.environment["WOL_HANDWRITING_DELAY"].flatMap(Double.init) {
            HandwritingIndex.current?.delay = .seconds(wait)
        }
        #endif
        // Where the launch's time goes (LaunchPhases.swift): the library opened, then the model made, as before.
        let library = Store.openLibrary()
        LaunchPhases.mark(.library)
        // The reference stores, opened here in the order the model's own defaults open them, to be timed.
        let stores = LaunchPhases.begin(.stores)
        let reference = ReferenceData(), vault = VaultData(), openLibrary = OpenLibrary(), sermons = Sermons()
        #if PUBLIC_EDITION
        ReferenceData.studyExtras = { [openLibrary] book, chapter in
            openLibrary.bibleChapter(book: book, chapter: chapter, source: StudyBible.id).map { AppModel.extras(of: $0, book: book) }
        }
        #endif
        let classicBooks = Books(), subjects = Subjects(), syntax = SyntaxData(), meaning = Meaning()
        LaunchPhases.end(stores)
        let model = AppModel(library: library, context: container.mainContext,
                             syncProblem: syncProblem ?? startup.notice, keepsArchive: !startup.isStrayCopy,
                             reference: reference, vault: vault, openLibrary: openLibrary, sermons: sermons,
                             classicBooks: classicBooks, subjects: subjects, syntax: syntax, meaning: meaning)
        LaunchPhases.mark(.model)
        // The books that are one book, for the sidebar's reading list, worked out beside the rest (LaunchHold.swift).
        model.warmAliases()
        model.problem = storeProblem
        // The one player, for the doorway links and Close (Model/StudyRoutes.swift).
        ListeningHooks.play = { AudioPlayer.shared.request(book: $0, chapter: $1) }
        ListeningHooks.closed = { AudioPlayer.shared.close() }
        if startup.isStrayCopy {
            model.problem = [storeProblem, startup.notice].compactMap { $0 }.joined(separator: "\n\n")
            _model = State(initialValue: model)
            return
        }
        // What the first frame doesn't need waits for it: the launch's first frame comes first (LaunchHold.swift).
        model.holdLaunch()
        model.warmWriting()
        LaunchPhases.mark(.warm)
        model.defersLeafStartup = true
        // The move starts with the first window (`finishLeafStartup`), or after a while with none:
        // a launch that opens no window must still move (LeafSession.swift).
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(AppModel.leafDeferralLimit))
            if model.defersLeafStartup { LaunchPhases.fact(.leafTimer) }
            model.endLeafDeferralIfDue()
        }
        // Feature usage counts flush to SwiftData on a 5-minute interval and on background/quit;
        // telemetry flushes no longer rewrite Native/Archive/study.json.
        FeatureUse.start(container)
        // Drawings whose picture file is missing beside the store read as not here (DrawingFiles).
        let lost = DrawingFiles.missing(in: container.mainContext)
        if !lost.isEmpty {
            Store.log.error("\(lost.count) drawing file(s) missing from the store's support folder")
            model.problem = [storeProblem, DrawingFiles.problem(lost.count)].compactMap { $0 }.joined(separator: "\n\n")
        }
        // Chapters that came from another device (or an earlier import) but aren't in this
        // device's library yet.
        // Waits for the first frame when there's a Bible to show (a hundred milliseconds of the launch reading every
        // chapter record; lane speed-audit-17). With none, the first frame needs it.
        let hasBible = !model.books.isEmpty
        if !hasBible { model.buildLibraryFromSync() }
        #if PUBLIC_EDITION
        // The study Bible inside the app (the BSB): read once, and again after an update changes it.
        model.importPublicBible()
        #endif
        model.watchSync()
        model.recoverUnsavedNote()
        model.recoverEndCard()  // w1-launch-sermon: an end card's main point not yet kept (SermonNotes.swift)
        model.recoverDrawing()  // and ink not yet inserted (DrawingRecovery.swift)
        // Unfinished work and reading places kept in the synced study for the other devices
        // (UnfinishedWork.swift, ReadingAcrossDevices.swift).
        model.startKeepingWork()
        model.startKeepingPlaces()
        #if os(macOS)
        // Drafts Claude proposed while the app was closed and changes it sent (ClaudeOps, docs/claude-ops.md), then any that
        // arrive while it's open. Always after the vault is read: one anchored on a chapter first would keep that chapter's
        // old text from a repair, for good (`ScriptureImport.take`; lane speed-audit-17's review).
        let takeFromClaude = {
            // The public edition has no Claude: no drafts or ops folder to watch.
            #if !PUBLIC_EDITION
            model.takeDrafts()
            model.watchDrafts()
            model.takeOps()
            model.watchOps()
            #endif
        }
        // First launch, or the vault's chapter files changed since (a repair): read them again.
        if !hasBible {
            if FileManager.default.fileExists(atPath: ScriptureImport.vault.path), model.books.isEmpty || model.vaultChanged { model.importVault() }
            takeFromClaude()
        } else {
            Task { @MainActor in
                await model.afterLaunchHold()
                model.buildLibraryFromSync()
                if FileManager.default.fileExists(atPath: ScriptureImport.vault.path), model.vaultChanged { model.importVault() }
                takeFromClaude()
            }
        }
        #else
        if hasBible { Task { @MainActor in await model.afterLaunchHold(); model.buildLibraryFromSync() } }
        // Chapter files in Documents/Import, only until there is Scripture (iCloud brings it from
        // the Mac): an old copy read again later would undo a repair that came through sync.
        if model.books.isEmpty, FileManager.default.fileExists(atPath: Documents.importFolder.path) {
            model.importFolder(Documents.importFolder)
        }
        #if !PUBLIC_EDITION
        Diagnostics.shared.start()
        #endif
        #endif
        #if os(macOS)
        // White or dark as chosen in Reader options, before the first window draws (decision 62).
        DispatchQueue.main.async { ReadingLook.shared.apply() }
        // Services › Words of Life: Copy Bible Verses, Replace with Passage, Open Passage (BibleServices.swift).
        DispatchQueue.main.async { BibleServices.register(model) }
        #endif
        #if DEBUG
        DebugScene.run(model)
        #endif
        // Handwriting not read on this device yet, in the background, a while after launch.
        model.readsHandwriting = true
        model.handwritingIndex?.catchUp(model)
        // The Mac sends the library to iCloud Drive; iPhone and iPad take new versions in,
        // deferred until after the launch hold so cold launch never competes with iCloud probes.
        Task { @MainActor in
            await model.afterLaunchHold()
            try? await Task.sleep(for: .seconds(2))
            ReferenceSync.start()
        }
        #if os(macOS)
        Task { @MainActor in
            await model.afterLaunchHold()
            NativeArchive.schedule(container.mainContext)
        }
        #endif
        LaunchPhases.mark(.ready)
        _model = State(initialValue: model)
    }

    var body: some Scene {
        // Each window has its own passage, note and panels (StudyWindows.swift); Open in New
        // Window passes it a passage.
        WindowGroup(for: WindowPlace.self) { $place in
            StudyWindow(first: model, place: place)
                // A debug copy on a scratch store keeps its windows' settings to itself (AppModel.viewDefaults).
                .defaultAppStorage(AppModel.viewDefaults)
                .task {
                    // Single app-wide maintenance loop across all open windows.
                    model.startLifecycleMaintenance()
                }
                // The move of handwriting into leaves, once the first window has appeared
                // (LeafSession.swift). A task of its own: awaited before the loop above, it held
                // the first maintenance (and the redraw it brings) until just after launch.
                .task { await model.finishLeafStartup() }
                #if os(macOS)
                // A Mac window's scene stays active when he switches apps, so coming back to the app
                // is its own signal: coalesced background sync imports, shared notes and the Today
                // widget catch up then (decision 176, Wave 1).
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    model.flushPendingSyncImportIfNeeded()
                    model.refreshSystemSurfaces()
                }
                #else
                // Short of memory: drop rebuildable stroke, photo, vector, and embedding caches.
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    model.releaseMemoryCaches()
                }
                #endif
                .onChange(of: scenePhase) { _, phase in
                    model.handwritingIndex?.foreground(phase != .background)
                    if phase == .active {  // the upkeep and surfaces named in the stalls they cause (w1-launch-sermon)
                        TimingLog.foreground()
                        TimingLog.ownWork(.upkeep)
                        model.lifecycleMaintenance(force: true)
                        TimingLog.ownWork(.surfaces)
                        model.refreshSystemSurfaces()
                    }
                    if phase == .background {
                        TimingLog.background()
                        AppModel.flushAllUnsaved()
                        AudioPlayer.shared.appDidEnterBackground()
                        Task { try? await FeatureUse.recorder?.flush() }
                        model.lifecycleMaintenance(force: true)
                        // Out of sight, the daily backup's pause is felt by nobody (LaunchHold.swift);
                        // and what the handwriting says, for the next launch's first chapter.
                        model.takeDueBackup()
                        model.keepMentionWords()
                        // The layout this device closed on (its newest five, synced; BesideTabs.swift):
                        // only here and on quitting, and only when it changed, so iCloud isn't sent one
                        // at every turn of a page.
                        model.keepClosedLayout()
                        #if os(iOS)
                        model.releaseMemoryCaches()
                        #endif
                    }
                }
                #if os(macOS)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    AppModel.flushAllUnsaved()
                    AudioPlayer.shared.pause()
                    Task { try? await FeatureUse.recorder?.flush() }
                    model.keepClosedLayout()
                    // A reading place or a sermon visit still waiting for a pause in his input (lane speed-audit-3),
                    // as the iPad writes them on going to the background.
                    model.flushPlace()
                    // The Mac's scene doesn't go to the background on quitting: today's copy, if it's still waiting,
                    // and the archive for Claude, if a change is still waiting for a pause (lane speed-audit).
                    model.flushPendingSyncImportIfNeeded()
                    model.takeDueBackupOnQuitting()
                    model.writeArchiveOnQuitting()
                    TimingLog.quitting()
                }
                #endif
        }
        .modelContainer(container)
        // Go, Study and View, from the menu bar (Mac and iPad) and the keyboard (StudyCommands.swift).
        .commands { StudyCommands(first: model) }
        #if os(macOS)
        .defaultSize(width: 1320, height: 860)
        // No title row: the tiles' strips are the window's top, beside the traffic lights (the author,
        // 2026-10-19: "the space on top that is for no purpose"; decision 118, amending 115).
        .windowStyle(.hiddenTitleBar)
        #if !PUBLIC_EDITION
        .commands {
            CommandGroup(after: .importExport) {
                Button("Import Scripture from Obsidian") { model.importVault() }
                Button("Import from Words of Life (web)") { model.importWeb() }
            }
        }
        #endif
        #endif
        #if os(macOS)
        // Words of Life › Settings… (⌘,): light or dark, as a Mac app has it (Views/AppSettings.swift).
        Settings { AppSettings() }
        #endif
    }
}
