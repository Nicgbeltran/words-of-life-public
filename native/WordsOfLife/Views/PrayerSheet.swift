import SwiftUI

enum PrayerSheetTarget: Identifiable {
    case add, edit(PrayerItem), detail(PrayerItem), update(PrayerItem), answer(PrayerItem), settings
    case history, drafts, paste, bulk([PrayerItem]), session, forecast, guidance, retention, export([PrayerItem])
    case exportSession(Prayers.Hand)
    case permission(PrayerItem), merge(PrayerItem), alias(PrayerUI.HandSnapshot, Int)
    case resume(PrayerUIDraft), amend(PrayerItem, PrayerUI.TimelineEntry)
    case episodeAnswer(PrayerItem, String)
    case people, person(String, String), addSession, schedule(PrayerItem), restUntil(PrayerItem), ending(PrayerItem), thanksgiving(PrayerItem), importHelp
    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let i): return "edit/" + i.id
        case .detail(let i): return "detail/" + i.id
        case .update(let i): return "update/" + i.id
        case .answer(let i): return "answer/" + i.id
        case .settings: return "settings"
        case .history: return "history"
        case .drafts: return "drafts"
        case .paste: return "paste"
        case .bulk: return "bulk"
        case .session: return "session"
        case .forecast: return "forecast"
        case .guidance: return "guidance"
        case .retention: return "retention"
        case .export: return "export"
        case .exportSession: return "export-session"
        case .permission(let i): return "permission/" + i.id
        case .merge(let i): return "merge/" + i.id
        case .alias(let h, let i): return "alias/" + h.id + "/" + String(i)
        case .resume(let d): return d.id
        case .amend(_, let entry): return "amend/" + entry.id
        case .episodeAnswer(_, let uid): return "episode-answer/" + uid
        case .people: return "people"
        case .person(let uid, _): return "person/" + uid
        case .addSession: return "add-session"
        case .schedule(let i): return "schedule/" + i.id
        case .restUntil(let i): return "rest-until/" + i.id
        case .ending(let i): return "ending/" + i.id
        case .thanksgiving(let i): return "thanksgiving/" + i.id
        case .importHelp: return "import-help"
        }
    }
}
struct PrayerSheet: View {
    @Environment(AppModel.self) private var model
    var target: PrayerSheetTarget
    var body: some View {
        switch target {
        case .permission(let i): AnyView(PrayerPermissionSheet(item: i))
        case .merge(let i): AnyView(PrayerMergeSheet(source: i))
        case .alias(let h, let i): AnyView(PrayerHandAliasSheet(hand: h, index: i))
        case .add: AnyView(PrayerRequestEditor())
        case .edit(let item): AnyView(PrayerRequestEditor(item: item))
        case .detail(let item): AnyView(PrayerRequestDetail(item: item))
        case .update(let item): AnyView(PrayerWritingSheet(item: item, answering: false))
        case .answer(let item): AnyView(PrayerWritingSheet(item: item, answering: true))
        case .settings: AnyView(PrayerSettingsSheet())
        case .history: AnyView(PrayerHistorySheet())
        case .drafts: AnyView(PrayerDraftsSheet())
        case .paste: AnyView(PrayerPasteSheet())
        case .bulk(let items): AnyView(PrayerBulkSheet(items: items))
        case .session: AnyView(PrayerSessionSheet())
        case .forecast: AnyView(PrayerForecastSheet())
        case .guidance: AnyView(PrayerGuidanceSheet())
        case .retention: AnyView(PrayerRetentionSheet())
        case .export(let items): AnyView(PrayerExportSheet(items: items))
        case .exportSession(let hand): AnyView(PrayerExportSheet(items: hand.rows.compactMap(\.item), session: hand))
        case .amend(let item, let entry): AnyView(PrayerAmendmentSheet(item: item, entry: entry))
        case .resume(let draft): AnyView(PrayerRecoveredDraftSheet(draft: draft))
        case .episodeAnswer(let item, let uid): AnyView(PrayerAnswerEpisodeSheet(item: item, episodeUID: uid))
        case .people: AnyView(PrayerPeopleSheet())
        case .person(let uid, let name): AnyView(PrayerPersonCardSheet(personUID: uid, personName: name))
        case .addSession: AnyView(PrayerSessionAdditionSheet())
        case .schedule(let item): AnyView(PrayerScheduleSheet(item: item))
        case .restUntil(let item): AnyView(PrayerDispositionSheet(item: item, resting: true))
        case .ending(let item): AnyView(PrayerDispositionSheet(item: item, resting: false))
        case .thanksgiving(let item): AnyView(PrayerRequestEditor(thanksgiving: item))
        case .importHelp: AnyView(PrayerIntroductionImportSheet())
        }
    }
}

/// Target resolution runs outside rendering. A missing edit never takes the Add route.
struct PrayerRecoveredDraftSheet: View {
    @Environment(AppModel.self) private var model
    let draft: PrayerUIDraft
    @State private var item: PrayerItem?
    @State private var ready = false
    @State private var problem: String?
    var body: some View {
        Group {
            if !ready { ProgressView("Finding the original request…") }
            else if draft.kind == "study-response", let response = try? PrayerPeopleWritingDrafts.response(draft) {
                AnyView(StudyResponseSheet(anchor: response.anchor, purpose: response.purpose, recovered: draft))
            }
            else if draft.kind == "shared-reading" { AnyView(SharedReadingEditor(recovered: draft)) }
            else if draft.kind == "permission", let item, !item.isRemoved { AnyView(PrayerPermissionSheet(item: item, recovered: draft)) }
            else if draft.kind == "alias", let kept = try? PrayerReviewDraftFields.read(PrayerReviewDraftFields.Alias.self, from: draft) {
                AnyView(PrayerHandAliasSheet(hand: kept.hand, index: kept.index, recovered: draft))
            }
            else if draft.kind == "link", let item, !item.isRemoved { AnyView(PrayerForSomeoneEditor(item: item, recovered: draft)) }
            else if draft.kind == "roles", let item, !item.isRemoved { AnyView(PrayerRolesEditor(item: item, recovered: draft)) }
            else if draft.kind == "amendment", let item, !item.isRemoved, let bytes = draft.fields["entry"]?.data(using: .utf8), let entry = try? JSONDecoder().decode(PrayerUI.TimelineEntry.self, from: bytes) {
                AnyView(PrayerAmendmentSheet(item: item, entry: entry, recovered: draft))
            } else if draft.kind == "passage", let book = draft.fields["passageBook"], let chapter = draft.fields["passageChapter"].flatMap(Int.init) {
                AnyView(PrayerPassageEditor(passage: PassageRef(book: book, chapter: chapter, verse: draft.fields["passageVerse"].flatMap(Int.init), endVerse: draft.fields["passageEndVerse"].flatMap(Int.init)), recovered: draft))
            } else if draft.kind == "capture", let id = UUID(uuidString: draft.id) {
                AnyView(PrayerCaptureReview(draft: .init(id: id, text: draft.request.body, sourceURL: draft.fields["sourceURL"].flatMap(URL.init(string:)), updating: draft.fields["updating"] == "true"), recovered: draft))
            }
            else if draft.kind == "paste" { AnyView(PrayerPasteSheet(recovered: draft)) }
            else if draft.kind == "sunday", draft.fields["plainWriting"] != "true" { AnyView(SundayPreparationSheet(recovered: draft)) }
            else if ["review", "request", "sunday"].contains(draft.kind) || draft.fields["plainWriting"] == "true" { AnyView(PrayerReviewDraftEditor(recovered: draft)) }
            else if draft.kind == "add" { AnyView(PrayerRequestEditor(recovered: draft)) }
            else if draft.kind == "edit", let item, !item.isRemoved, (try? draft.requestEditUID(fallback: item.id)) != nil {
                AnyView(PrayerRequestEditor(item: item, recovered: draft))
            } else if draft.kind == "ending", let item, !item.isRemoved { AnyView(PrayerDispositionSheet(item: item, resting: draft.fields["resting"] == "true", recovered: draft)) }
            else if draft.kind == "episode-answer", let item, let uid = draft.fields["episodeUID"], !item.isRemoved { AnyView(PrayerAnswerEpisodeSheet(item: item, episodeUID: uid, recovered: draft)) }
            else if ["update", "answer"].contains(draft.kind), let item, !item.isRemoved {
                AnyView(PrayerWritingSheet(item: item, answering: draft.kind == "answer", recovered: draft))
            } else { AnyView(PrayerOrphanDraftSheet(draft: draft, item: item, problem: problem, retry: resolve)) }
        }
        .task(id: model.revision) { if !ready || item == nil || item?.isRemoved == true { resolve() } }
    }
    private func resolve() {
        do {
            // Check the graph reads first; an unreadable store is not an absent original.
            _ = try PrayerUI.load(model.actions)
            item = draft.prayerUID.flatMap { model.actions.prayer($0, includeRemoved: true) }
            problem = nil
        } catch { item = nil; problem = error.localizedDescription }
        ready = true
    }
}

struct PrayerDayPicker: View {
    var title: String
    @Binding var day: String
    var zone: String
    var body: some View {
        DatePicker(title, selection: Binding(get: { PrayerUI.date(day, zone: zone) ?? .now }, set: {
            day = PrayerDealer.day(for: $0, timeZoneID: zone)?.key ?? day
        }), displayedComponents: .date)
        .environment(\.timeZone, TimeZone(identifier: zone) ?? .current)
        .environment(\.calendar, Calendar(identifier: .gregorian))
    }
}

/// Toolbar controls stay outside scrolling writing and above the keyboard.
struct PrayerEditorFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let title: String
    var dirty: Bool
    var problem: String?
    var saveTitle: String
    var canSave = true
    var save: () -> Void
    var discard: () throws -> Void
    var keepDraft: (() -> Bool)? = nil
    var continuation: Binding<PrayerUIDraft>? = nil
    /// A failed recovery has no editable writing to keep or discard in this window.
    var retryRecovery: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content
    @State private var closing = false
    @State private var closeProblem: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let retryRecovery {
                        Button("Retry recovery", action: retryRecovery).accessibilityIdentifier("prayer-editor-retry-recovery")
                        Text("Close leaves the saved recovery unchanged. Retry after the other editor closes or the recovery problem is repaired.")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                    content().disabled(retryRecovery != nil)
                    if continuation != nil {
                        Button("Keep for continuation on my devices") { _ = publish() }
                        Text("Typing keeps crash recovery here. This button explicitly saves an encrypted, versioned draft for your other devices; it applies no writing and records no prayer.").font(.caption).foregroundStyle(Theme.muted)
                    }
                    if let problem { Text(problem).foregroundStyle(Theme.muted).accessibilityIdentifier("prayer-editor-error") }
                    if let closeProblem { Text(closeProblem).foregroundStyle(Theme.muted) }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(retryRecovery == nil ? "Close" : "Close without changing recovery") {
                        if retryRecovery == nil && dirty { closing = true } else { dismiss() }
                    }.keyboardShortcut(.cancelAction).accessibilityIdentifier("prayer-editor-close")
                }
                ToolbarItem(placement: .confirmationAction) { Button(saveTitle, action: save).accessibilityIdentifier("prayer-editor-save").disabled(!canSave || retryRecovery != nil).keyboardShortcut(.defaultAction) }
            }
        }
        .background(Theme.sheet).sheetSize(minWidth: 400, minHeight: 500)
        .interactiveDismissDisabled(dirty && retryRecovery == nil)
        .confirmationDialog("Keep unfinished writing?", isPresented: $closing, titleVisibility: .visible) {
            if keepDraft != nil {
                Button(continuation == nil ? "Keep draft and close" : "Keep draft on my devices and close") {
                    if continuation != nil { if publish() { dismiss() } }
                    else if PrayerReviewDraftFields.keepForClose(keepDraft) { dismiss() }
                    else { closeProblem = "The recovery draft couldn’t be kept. Continue writing or copy your words before closing." }
                }
            }
            Button(keepDraft == nil ? "Discard changes" : "Discard this draft", role: .destructive) { do { try discard(); dismiss() } catch { closeProblem = error.localizedDescription } }
            Button("Continue writing", role: .cancel) { }
        } message: { Text("Saved requests stay unchanged. Drafts stay unapplied. A recovery copy is kept here; supported editors also save encrypted, versioned drafts for iCloud sync. Conflicting versions need comparison before applying.") }
    }
    @discardableResult private func publish() -> Bool {
        guard let continuation, keepDraft?() == true else { closeProblem = "The local recovery draft could not be kept. Continue writing or copy your words."; return false }
        do {
            let next = try model.actions.publishPrayerUIDraft(continuation.wrappedValue)
            continuation.wrappedValue = next
            try PrayerUIDraftStore(folder: Store.folder).save(next)
            model.changed(); closeProblem = "Draft kept for your devices. Sync delivery is shown separately."
            return true
        } catch { closeProblem = error.localizedDescription; return false }
    }
}

struct PrayerDraftLifecycle: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    var flush: () -> Void
    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { if scenePhase != .active { flush() } }
    }
}
