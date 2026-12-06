import SwiftUI
import UniformTypeIdentifiers

struct PrayerDraftsSheet: View {
    @Environment(AppModel.self) private var model
    @State private var versions: [PrayerSyncedDrafts.Version] = []
    @State private var comparison: PrayerUIDraft?
    @State private var reviewNew = false
    @Environment(\.dismiss) private var dismiss
    @State private var read = PrayerUIDraftStore.Read()
    @State private var problem: String?
    @State private var sheet: PrayerSheetTarget?
    @State private var deleting: PrayerUIDraft?
    @State private var originalCopy: PrayerExportDocument?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Encrypted unfinished writing can continue across your devices through iCloud. Local recovery is kept too. Resume deliberately or start an independent new draft; nothing applies automatically.").font(.callout).foregroundStyle(Theme.muted)
                    Button("Start a new request") { sheet = .add }
                    Button("Start a review draft") { reviewNew = true }
                    if read.drafts.isEmpty && read.unreadable.isEmpty && problem == nil { Text("No unfinished prayer drafts.") }
                    ForEach(read.drafts) { draft in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(draft.kind.capitalized + " · " + (draft.fields["title"] ?? draft.prayerUID ?? "New request")).font(Theme.label)
                            Text(draft.at.formatted()).font(.caption)
                            Text(String((draft.fields["words"] ?? draft.fields["body"] ?? draft.fields["paste"] ?? "").prefix(250))).foregroundStyle(Theme.muted)
                            FlowLayout(spacing: 8) {
                                Button(needsComparison(draft) ? "Compare versions" : "Resume") {
                                    if needsComparison(draft) { comparison = draft } else { sheet = .resume(draft) }
                                }
                                Button("Review / copy draft") { comparison = draft }
                                Button("Discard draft…", role: .destructive) { deleting = draft }
                            }
                        }.studyCard(.prayer)
                    }
                    ForEach(read.unreadable, id: \.path) { file in
                        VStack(alignment: .leading) {
                            Text("Unreadable draft: " + file.lastPathComponent).font(Theme.label)
                            Text("The file is kept unchanged. Retry or deliberately export the original for recovery.").font(.caption)
                            Button("Save original recovery file…") {
                                do {
                                    guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
                                    originalCopy = PrayerExportDocument(data: try Data(contentsOf: file))
                                } catch { problem = error.localizedDescription }
                            }
                        }
                    }
                    if let problem { Text(problem) }
                    Button("Retry", action: load)
                }.padding(20)
            }
            .navigationTitle("Unfinished prayer writing")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close without changing drafts") { dismiss() } } }
        }.sheetSize(minWidth: 440, minHeight: 540)
        .sheet(item: $sheet, onDismiss: load) { PrayerSheet(target: $0) }
        .sheet(item: $comparison, onDismiss: load) { draft in PrayerDraftComparisonSheet(local: draft, versions: versions.filter { $0.draftID == draft.id }) }
        .sheet(isPresented: $reviewNew, onDismiss: load) { PrayerReviewDraftEditor() }
        .task(id: model.revision) { load() }
        .fileExporter(isPresented: Binding(get: { originalCopy != nil }, set: { if !$0 { originalCopy = nil } }), document: originalCopy, contentType: .json, defaultFilename: "Original prayer recovery file") { result in
            if case .failure(let error) = result { problem = error.localizedDescription }
        }
        .confirmationDialog("Discard this \(deleting?.kind ?? "") draft?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            if let draft = deleting { Button("Discard unfinished draft", role: .destructive) { do { let store = PrayerUIDraftStore(folder: Store.folder); let lease = try PrayerUIDraftLease(store: store, id: draft.id); try withExtendedLifetime(lease) { try PrayerSyncedDrafts.finish(draft, actions: model.actions, disposition: "dismissed"); try store.remove(draft.id, lease: lease) }; model.changed(); deleting = nil; load() } catch { problem = error.localizedDescription } } }
        } message: { Text("Saved requests and prayer history stay unchanged.") }
    }
    private func needsComparison(_ draft: PrayerUIDraft) -> Bool {
        let heads = versions.filter { $0.draftID == draft.id }
        return heads.count > 1 || heads.first.map { $0.id != draft.syncedHeadUID || $0.payload.disposition != "pending" } == true
    }
    private func load() {
        do {
            let local = try PrayerUIDraftStore(folder: Store.folder).read()
            read = local
            versions = try PrayerSyncedDrafts.versions(model.actions)
            var byID = Dictionary(local.drafts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for group in Dictionary(grouping: versions, by: \.draftID).values {
                guard let first = group.first, group.count > 1 || first.payload.disposition == "pending" else { continue }
                if byID[first.draftID] == nil { byID[first.draftID] = first.draft }
            }
            read = .init(drafts: byID.values.sorted { $0.at > $1.at }, unreadable: local.unreadable); problem = nil
        } catch { problem = error.localizedDescription }
    }
}
struct PrayerOrphanDraftSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let draft: PrayerUIDraft
    var item: PrayerItem? = nil
    var problem: String? = nil
    var retry: () -> Void = {}
    @State private var restoreProblem: String?
    @State private var restoring = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("The request is unavailable. This draft is kept unchanged; restore the request or copy these words before starting a new one.")
                    Text("Original request ID: " + (draft.prayerUID ?? "Unavailable")).font(.caption).textSelection(.enabled)
                    ForEach(draft.fields.keys.sorted(), id: \.self) { key in Text(key + ": " + (draft.fields[key] ?? "")).textSelection(.enabled) }
                    if let problem { Text(problem) }
                    if let restoreProblem { Text(restoreProblem) }
                    Button("Retry original request", action: retry)
                    if item?.isRemoved == true { Button("Restore original request…") { restoring = true } }
                }.padding(20)
            }.navigationTitle("Kept recovery draft")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 440, minHeight: 500)
        .confirmationDialog("Restore the original request?", isPresented: $restoring, titleVisibility: .visible) {
            Button("Restore original request") {
                do {
                    guard let uid = draft.prayerUID, let current = model.actions.prayer(uid, includeRemoved: true), current.isRemoved else {
                        retry(); return
                    }
                    try model.actions.removePrayer(current, restore: true); model.changed(); retry()
                } catch { restoreProblem = error.localizedDescription }
            }
        } message: { Text("The original ID and history return. Your correction stays an edit of that request.") }
    }
}
