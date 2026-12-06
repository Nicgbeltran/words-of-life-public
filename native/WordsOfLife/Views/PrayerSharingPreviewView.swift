import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Local selected-word copy only. No whole-page default, hosted link, model call or send.
struct PrayerSharingPreviewView: View {
    let observed: PrayerOutwardSnapshot
    @State private var reviewed: PrayerOutwardSnapshot?
    private var current: PrayerOutwardSnapshot { reviewed ?? observed }
    private var source: String { current.words }
    private var personName: String { current.recipientName }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected = ""
    @State private var audience = ""
    @State private var redactions = ""
    @State private var preview: PrayerSharingPreview?
    @State private var approved = false
    @State private var problem: String?
    @State private var copied = false
    @State private var permissionAvailable = false
    @State private var permissionItem: PrayerItem?
    @State private var overriding = Set<String>()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Select the words in this request, copy them, then paste only those words below. Nothing is shared until you review and copy the preview.")
                    Text(source).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    Text("Selected words").font(.headline)
                    TextEditor(text: $selected).frame(minHeight: 110).accessibilityIdentifier("prayer-share-selected")
                    TextField("Intended audience", text: $audience).accessibilityIdentifier("prayer-share-audience")
                    Text("Names or context to redact (one exact phrase per line)")
                    TextEditor(text: $redactions).frame(minHeight: 80)
                    if !personName.isEmpty {
                        Button("Redact linked name") { redactions += (redactions.isEmpty ? "" : "\n") + personName }
                    }
                    Button("Preview selected words", action: makePreview).accessibilityIdentifier("prayer-share-preview")
                    Button("Review request permission…") { permissionItem = model.actions.prayer(observed.id) }
                    if let preview {
                        PrayerBoundaryReview(prayerUID: observed.id, personUIDs: current.personUIDs, kind: "sharing", overriding: $overriding)
                        Text("For: " + preview.audience).font(.headline)
                        Text(preview.words).textSelection(.enabled).accessibilityIdentifier("prayer-share-words")
                        Toggle("I checked these words, redactions and audience", isOn: $approved)
                        Button("Copy approved words", action: copyApproved).disabled(!approved || !permissionAvailable).accessibilityIdentifier("prayer-share-copy")
                    }
                    if copied { Text("Copied locally. Choose where to paste it yourself.") }
                    Text("Request permission is checked again when you copy. Missing, expired, revoked or conflicting permission, keeps copying unavailable. A sharing boundary requires a deliberate override for these exact statements.").font(.caption)
                    if let problem { Text(problem).foregroundStyle(.secondary); Button("Retry permission check", action: checkPermission) }
                    Button("Review current request", action: reviewCurrent)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Selected words preview")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .sheet(item: $permissionItem, onDismiss: checkPermission) { PrayerPermissionSheet(item: $0) }
        .onChange(of: model.revision) { checkPermission() }
        .onChange(of: overriding) { checkPermission() }
        .onChange(of: selected) { _, _ in invalidate() }
        .onChange(of: audience) { _, _ in invalidate() }
        .onChange(of: redactions) { _, _ in invalidate() }
        #if os(macOS)
        .frame(minWidth: 500, idealWidth: 650, minHeight: 550, idealHeight: 700)
        #endif
    }

    private func makePreview() {
        do {
            try model.actions.checkPrayerOutwardReview(current)
            overriding = []
            preview = try PrayerSharingPreview.make(source: source, selected: selected, audience: audience,
                                                     redactions: redactions.components(separatedBy: .newlines))
            approved = false; copied = false; checkPermission()
        } catch { preview = nil; permissionAvailable = false; problem = error.localizedDescription }
    }
    private func checkPermission() {
        permissionAvailable = false
        do {
            try model.actions.checkPrayerOutwardReview(current)
        } catch { invalidate(); problem = error.localizedDescription; return }
        guard let preview else { return }
        do {
            let day = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key
            _ = try PrayerReviewWorkflows.permissionForCopy(model.actions, prayerUID: observed.id, preview: preview, selected: selected, day: day, reviewed: current, overriding: overriding)
            permissionAvailable = true; problem = nil
        } catch { approved = false; problem = error.localizedDescription }
    }
    private func copyApproved() {
        guard approved, let preview else { return }
        checkPermission()
        guard permissionAvailable else { return }
        #if os(macOS)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(preview.words, forType: .string)
        #else
        UIPasteboard.general.string = preview.words
        #endif
        copied = true
    }
    private func reviewCurrent() {
        do {
            reviewed = try model.actions.prayerOutwardSnapshot(observed.id)
            invalidate(); selected = ""; redactions = ""; problem = nil
        } catch { invalidate(); problem = error.localizedDescription }
    }
    private func invalidate() { preview = nil; approved = false; copied = false; permissionAvailable = false; overriding = [] }
}
