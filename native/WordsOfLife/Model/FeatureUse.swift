import Foundation
import SwiftData

/// Fixed IDs only: no passage, note ID, words or other study content enters a count.
enum FeatureCatalog: String, CaseIterable, Sendable {
    case pageToday = "page.today"
    case pagePrayer = "page.prayer"
    case pageSearch = "page.search"
    case pageClippings = "page.clippings"
    case pageDrafts = "page.drafts"
    case pageSermons = "page.sermons"
    case pageReadiness = "page.readiness"
    case pageAskNotes = "page.askNotes"
    case pageLibrary = "page.library"
    case pageLessons = "page.lessons"  // Lane w1-lesson
    case phoneTabsReorder = "phone.tabs.reorder"  // Lane iphone-tabs-reorder: a drag on the iPhone's Tabs screen that left a new order
    case everyWorkEverything = "everywork.everything"  // Lane everything-beside: Everything turned on beside the text (a chip, the mode, All N)
    case everyWorkDrag = "everywork.drag"  // Lane commentary-templates: a work dragged to a new place in Every source
    case everyWorkTemplate = "everywork.template"  // Lane commentary-templates: a template made or switched to
    case everythingBlurbOpen = "everything.blurb.open"  // Lane everything-blurbs: a work opened from its few lines in Everything
    case noteSave = "note.save"
    case noteAttach = "note.attach"
    case noteDetach = "note.detach"
    case highlightSave = "highlight.save"
    case drawingSave = "drawing.save"
    case compareTranslations = "compare.translations"
    case searchBible = "search.bible"
    case searchNotes = "search.notes"
    case searchSermons = "search.sermons"
    case makeRoom = "makeRoom"
    case sidebarPage = "sidebar.page"
    case toolbarPage = "toolbar.page"
    case menuAction = "menu.action"
    case noPassage = "note.noPassage"
    // Lane trial-counters: the features on trial, one count per deliberate use.
    case ownBookAdd = "ownBook.add"  // decision 234: a book of his own added
    case readAloudStart = "readAloud.start"  // decision 235: a chapter or page read aloud from his Listen
    case boardZoneAdd = "board.zone.add"  // decision 237: a zone made on a study board
    case boardPinFromBar = "board.pin.fromBar"  // lane board-zones-pin: a passage pinned from the selection bar
    case boardZoneTap = "board.zone.tap"  // lane board-zones-pin: a zone made by a tap or a drag raised to the least
    case boardCardSized = "board.card.sized"  // lane board-card-grip: a card sized by its corner grip
    case boardTextCard = "board.textcard.made"  // lane board-text-boxes: a text card typed on the board
    case boardPinTyped = "board.pin.typed"  // lane board-add-verses: a Return of the board's Pin field that pinned cards
    case boardPlacedAtTap = "board.placed.atTap"  // lane board-add-verses: a card put at his landing point
    case boardCardMovedPenOn = "board.card.moved.pen"  // lane board-finger-cards: a card moved by a finger with the Pen on
    case planAllDays = "plan.allDays"  // decision 238: All days opened from a plan's row
    case bibleProjectListen = "bibleProject.listen"  // decision 239: a Listen link opened
    case sideMarginOpen = "margin.side.open"  // decision 241: the page moved sideways by hand to a margin
    case journalDayOpen = "journal.day.open"  // decision 247: a journal day's page opened
    case photoResize = "photo.resize"  // Lane photo-handles: a photo resized by a corner handle
    case photoCropEdge = "photo.cropEdge"  // Lane photo-handles: a photo's edge cropped by a side handle
    case photoRotate = "photo.rotate"  // Lane photo-handles: a photo turned by its Rotate handle
    case noteWay1 = "note.way.1"
    case noteWay2 = "note.way.2"
    case noteWay3 = "note.way.3"
    case noteWay4 = "note.way.4"
    case noteWay5 = "note.way.5"
    case noteWay6 = "note.way.6"
    case noteWay7 = "note.way.7"
    case noteWay8 = "note.way.8"
    case noteWay9 = "note.way.9"
    case noteWay10 = "note.way.10"
    case noteWay11 = "note.way.11"
    case noteWay12 = "note.way.12"
    case noteWay13 = "note.way.13"
    case noteWay14 = "note.way.14"
    case noteWay15 = "note.way.15"
    case noteWay16 = "note.way.16"
    case noteWay17 = "note.way.17"
    case noteWay18 = "note.way.18"
    case noteWay19 = "note.way.19"
    case noteWay20 = "note.way.20"
    case noteWay21 = "note.way.21"
    case noteWay22 = "note.way.22"
    case noteWay23 = "note.way.23"
    case noteWay24 = "note.way.24"
    case noteWay25 = "note.way.25"
    case noteWay26 = "note.way.26"
    case noteWay27 = "note.way.27"
    case noteWay28 = "note.way.28"
    case noteWay29 = "note.way.29"
    case noteWay30 = "note.way.30"
    case noteWay31 = "note.way.31"
    case noteWay32 = "note.way.32"
    case noteWay33 = "note.way.33"
    case noteWay34 = "note.way.34"
    case noteWay35 = "note.way.35"
    case noteWay36 = "note.way.36"
    case noteWay37 = "note.way.37"
    case noteWay38 = "note.way.38"
    case noteWay39 = "note.way.39"
    case noteWay40 = "note.way.40"
    case noteWay41 = "note.way.41"
    case noteWay42 = "note.way.42"
    case noteWay43 = "note.way.43"
    case noteWay44 = "note.way.44"
    case noteWay45 = "note.way.45"
    case noteWay46 = "note.way.46"
    case noteWay47 = "note.way.47"
    case noteWay48 = "note.way.48"
    case noteWay49 = "note.way.49"
    case noteWay50 = "note.way.50"
    case noteWay51 = "note.way.51"
    case noteWay52 = "note.way.52"
    case noteWay53 = "note.way.53"
    case noteWay54 = "note.way.54"
    case noteWay55 = "note.way.55"
    case noteWay56 = "note.way.56"
    case noteWay57 = "note.way.57"
    case noteWay58 = "note.way.58"
    case noteWay59 = "note.way.59"
    case noteWay60 = "note.way.60"
    case noteWay61 = "note.way.61"
    case noteWay62 = "note.way.62"
    case noteWay63 = "note.way.63"
    case noteWay64 = "note.way.64"
    case noteWay65 = "note.way.65"
    case noteWay66 = "note.way.66"
    case noteWay67 = "note.way.67"
    case noteWay68 = "note.way.68"
    case noteWay69 = "note.way.69"
    case noteWay70 = "note.way.70"
    case noteWay70b = "note.way.70b"
    case claudeAcceptDraft = "claude.acceptDraft"
    case claudeAcceptPrayerImport = "claude.acceptPrayerImport"
    case claudeAddNote = "claude.addNote"
    case claudeLesson = "claude.lesson"  // Lane w1-lesson
    case claudeLessonQuestion = "claude.lessonQuestion"
    case claudeAddToPage = "claude.addToPage"
    case claudeAnswerQuestion = "claude.answerQuestion"
    case claudeAppendNote = "claude.appendNote"
    case claudeArrangement = "claude.arrangement"
    case claudeAttach = "claude.attach"
    case claudeBeside = "claude.beside"
    case claudeBookmark = "claude.bookmark"
    case claudeChangePlan = "claude.changePlan"
    case claudeChangeQuestionKind = "claude.changeQuestionKind"
    case claudeCite = "claude.cite"
    case claudeConvertHandwriting = "claude.convertHandwriting"
    case claudeCorrectHandwriting = "claude.correctHandwriting"
    case claudeDetach = "claude.detach"
    case claudeDismissDraft = "claude.dismissDraft"
    case claudeEditNote = "claude.editNote"
    case claudeEraseInk = "claude.eraseInk"
    case claudeExportHandwriting = "claude.exportHandwriting"
    case claudeFile = "claude.file"
    case claudeFinishBook = "claude.finishBook"
    case claudeFlagQuestion = "claude.flagQuestion"
    case claudeHighlight = "claude.highlight"
    case claudeImportPrayer = "claude.importPrayer"
    case claudeImportPrayerEvent = "claude.importPrayerEvent"
    case claudeImportPrayerHand = "claude.importPrayerHand"
    case claudeImportPrayerUpdate = "claude.importPrayerUpdate"
    case claudeLabelQuestion = "claude.labelQuestion"
    case claudeLink = "claude.link"
    case claudeMarkCommentaryRead = "claude.markCommentaryRead"
    case claudeMarkRead = "claude.markRead"
    case claudeMemorize = "claude.memorize"
    case claudeMoveCitation = "claude.moveCitation"
    case claudeNote = "claude.note"
    case claudeNotebook = "claude.notebook"
    case claudeOpen = "claude.open"
    case claudeOutline = "claude.outline"
    case claudePenSet = "claude.penSet"
    case claudePrayed = "claude.prayed"
    case claudePrayer = "claude.prayer"
    case claudePrayerAnswer = "claude.prayerAnswer"
    case claudePrayerBoundary = "claude.prayerBoundary"
    case claudePrayerCapture = "claude.prayerCapture"
    case claudePrayerDevelopment = "claude.prayerDevelopment"
    case claudePrayerDraft = "claude.prayerDraft"
    case claudePrayerEnding = "claude.prayerEnding"
    case claudePrayerEvent = "claude.prayerEvent"
    case claudePrayerPassage = "claude.prayerPassage"
    case claudePrayerPerson = "claude.prayerPerson"
    case claudePrayerRoles = "claude.prayerRoles"
    case claudePrayerSchedule = "claude.prayerSchedule"
    case claudePrayerSession = "claude.prayerSession"
    case claudePrayerSettings = "claude.prayerSettings"
    case claudePrayerThanksgiving = "claude.prayerThanksgiving"
    case claudePrayerView = "claude.prayerView"
    case claudePutInSermon = "claude.putInSermon"
    case claudeQuote = "claude.quote"
    case claudeRecordImportItem = "claude.recordImportItem"
    case claudeRemoveBookmark = "claude.removeBookmark"
    case claudeRemoveFilter = "claude.removeFilter"
    case claudeRemoveHighlight = "claude.removeHighlight"
    case claudeReopenQuestion = "claude.reopenQuestion"
    case claudeRestoreAttachment = "claude.restoreAttachment"
    case claudeRestoreDraft = "claude.restoreDraft"
    case claudeRestoreHighlight = "claude.restoreHighlight"
    case claudeRestoreInk = "claude.restoreInk"
    case claudeRestoreLink = "claude.restoreLink"
    case claudeRestoreNote = "claude.restoreNote"
    case claudeRestoreQuestion = "claude.restoreQuestion"
    case claudeRestoreSermon = "claude.restoreSermon"
    case claudeRetryPrayerArchive = "claude.retryPrayerArchive"
    case claudeSaveFilter = "claude.saveFilter"
    case claudeSermon = "claude.sermon"
    case claudeSermonTemplate = "claude.sermonTemplate"
    case claudeSetCommentaryOrder = "claude.setCommentaryOrder"
    case claudeRenameCommentaryTemplate = "claude.renameCommentaryTemplate"
    case claudeRemoveCommentaryTemplate = "claude.removeCommentaryTemplate"
    case claudeRestoreCommentaryTemplate = "claude.restoreCommentaryTemplate"
    case claudeSharedReading = "claude.sharedReading"
    case claudeStartPlan = "claude.startPlan"
    case claudeStudy = "claude.study"
    case claudeTag = "claude.tag"
    case claudeTagEdit = "claude.tagEdit"
    case claudeTagInfo = "claude.tagInfo"
    case claudeTakeOutOfSermon = "claude.takeOutOfSermon"
    case claudeTrashNote = "claude.trashNote"
    case claudeTrashSermon = "claude.trashSermon"
    case claudeUncite = "claude.uncite"
    case claudeUnflagQuestion = "claude.unflagQuestion"
    case claudeUnlink = "claude.unlink"
    case claudeUnmarkCommentaryRead = "claude.unmarkCommentaryRead"
    case claudeUnmarkRead = "claude.unmarkRead"
    case claudeUntag = "claude.untag"
    case claudeUpNext = "claude.upNext"
}

@Model final class FeatureUse {
    var uid: String = ""
    var featureID: String = ""
    var deviceID: String = ""
    var deviceKind: String = ""
    var bucket: String = ""
    var count: Int = 0
    var updatedAt: Date = Date.now

    init(uid: String, featureID: String, deviceID: String, deviceKind: String, bucket: String, count: Int) {
        self.uid = uid; self.featureID = featureID; self.deviceID = deviceID
        self.deviceKind = deviceKind; self.bucket = bucket; self.count = count
    }

    static let countingStartID = "_counting.started"
    @TaskLocal static var isClaude = false
    @MainActor static var recorder: FeatureUseRecorder?

    @MainActor static func count(_ feature: FeatureCatalog) {
        guard !isClaude else { return }
        TimingLog.action(feature)
        recorder?.enqueue(feature, at: .now)
    }

    @MainActor static func countWritingWay(_ way: FeatureCatalog) { count(way) }

    @MainActor static func countPage(_ page: TabPage) {
        switch page {
        case .search: count(.pageSearch)
        case .clippings: count(.pageClippings)
        case .drafts: count(.pageDrafts)
        case .sermons: count(.pageSermons)
        case .readiness: count(.pageReadiness)
        case .askNotes: count(.pageAskNotes)
        case .lessons, .lesson: count(.pageLessons)  // Lane w1-lesson
        case .library, .about, .facsimile, .vault, .vaultDocument: count(.pageLibrary)
        default: count(.toolbarPage)
        }
    }

    @MainActor static func countClaudeOperation(_ op: String) {
        guard let feature = FeatureCatalog(rawValue: "claude." + (op == "note" ? "addNote" : op)), let recorder else { return }
        recorder.enqueue(feature, at: .now)
    }

    @MainActor static func start(_ container: ModelContainer, didFlush: (@Sendable () -> Void)? = nil) {
        let kind = Device.isPhone ? "iphone" : (Device.kind == "Mac" ? "mac" : "ipad")
        let writer = FeatureUseRecorder(container: container, deviceID: Device.id, deviceKind: kind, timeZone: .autoupdatingCurrent, didFlush: didFlush)
        recorder = writer
        Task { await writer.start(at: .now) }
    }

    @MainActor static func resolved(_ rows: [FeatureUse]) -> [FeatureUse] {
        var best: [String: FeatureUse] = [:]
        for row in rows {
            if let old = best[row.uid], (old.count, old.updatedAt) >= (row.count, row.updatedAt) { continue }
            best[row.uid] = row
        }
        return best.values.sorted { $0.uid < $1.uid }
    }
}

/// Only this install writes its counters. Models never cross out of this actor's context.
actor FeatureUseRecorder {
    private let container: ModelContainer
    private let deviceID: String
    private let deviceKind: String
    private let timeZone: TimeZone
    private let save: (() throws -> Void)?
    private let didFlush: (@Sendable () -> Void)?
    private nonisolated let inbox = FeatureUseInbox()
    private var context: ModelContext?
    private var pending: [String: (feature: FeatureCatalog, bucket: String, count: Int, at: Date)] = [:]
    private var startedAt: Date?
    private var timer: Task<Void, Never>?

    init(container: ModelContainer, deviceID: String, deviceKind: String, timeZone: TimeZone, save: (() throws -> Void)? = nil, didFlush: (@Sendable () -> Void)? = nil) {
        self.container = container; self.deviceID = deviceID; self.deviceKind = deviceKind; self.timeZone = timeZone; self.save = save; self.didFlush = didFlush
    }

    nonisolated func enqueue(_ feature: FeatureCatalog, at date: Date) {
        if inbox.append(feature, at: date) {
            Task { await self.schedule() }
        }
    }

    func start(at date: Date) {
        if startedAt == nil { startedAt = date }
        schedule()
    }

    func record(_ feature: FeatureCatalog, at date: Date) {
        var calendar = Calendar(identifier: .iso8601); calendar.timeZone = timeZone
        let bucket = String(format: "%04d-W%02d", calendar.component(.yearForWeekOfYear, from: date), calendar.component(.weekOfYear, from: date))
        let uid = "\(feature.rawValue)|\(deviceID)|\(bucket)"
        var value = pending[uid] ?? (feature, bucket, 0, date)
        if value.count < Int.max { value.count += 1 }
        value.at = max(value.at, date); pending[uid] = value
        start(at: date)
    }

    private func schedule() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled else { return }
            await self?.scheduledFlush()
        }
    }

    private func scheduledFlush() {
        timer = nil
        inbox.clearScheduled()
        do { try flush() } catch { schedule() }
    }

    func flush() throws {
        for (feature, date) in inbox.take() { record(feature, at: date) }
        guard !pending.isEmpty || startedAt != nil else { return }
        let context = self.context ?? ModelContext(container)
        context.autosaveEnabled = false; self.context = context
        do {
            let device = deviceID
            let rows = try context.fetch(FetchDescriptor<FeatureUse>(predicate: #Predicate { $0.deviceID == device }))
            for (uid, value) in pending {
                let copies = rows.filter { $0.uid == uid }
                let largest = copies.map(\.count).max() ?? 0
                let row = copies.max { $0.count < $1.count } ?? FeatureUse(uid: uid, featureID: value.feature.rawValue, deviceID: deviceID, deviceKind: deviceKind, bucket: value.bucket, count: 0)
                if copies.isEmpty { context.insert(row) }
                row.count = largest > Int.max - value.count ? Int.max : largest + value.count
                row.updatedAt = value.at
            }
            if let date = startedAt, !rows.contains(where: { $0.featureID == FeatureUse.countingStartID }) {
                let marker = FeatureUse(uid: "\(FeatureUse.countingStartID)|\(deviceID)", featureID: FeatureUse.countingStartID, deviceID: deviceID, deviceKind: deviceKind, bucket: "", count: 0)
                marker.updatedAt = date; context.insert(marker)
            }
            try save?()
            try context.save()
            pending.removeAll(); startedAt = nil
            didFlush?()
            timer?.cancel(); timer = nil
            inbox.clearScheduled()
        } catch {
            context.rollback()
            throw error
        }
    }
}

private final class FeatureUseInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(FeatureCatalog, Date)] = []
    private var scheduled = false
    /// Returns true only on the first enqueue of a batch so clicks don't spawn a Task every time.
    func append(_ feature: FeatureCatalog, at date: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        values.append((feature, date))
        guard !scheduled else { return false }
        scheduled = true
        return true
    }
    func clearScheduled() {
        lock.lock(); defer { lock.unlock() }
        scheduled = false
    }
    func take() -> [(FeatureCatalog, Date)] {
        lock.lock(); defer { lock.unlock() }
        let result = values; values.removeAll(); return result
    }
}
