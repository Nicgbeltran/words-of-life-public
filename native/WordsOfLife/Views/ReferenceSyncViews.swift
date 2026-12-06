import SwiftUI

/// The library's sync through iCloud Drive (ReferenceSync.swift), on the Open library page: on the
/// Mac what it has sent, on iPhone and iPad what's coming and whether a reopen will use it.
struct ReferenceSyncLine: View {
    @State private var status = ReferenceSyncStatus.shared

    var body: some View {
        if !status.state.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Label(status.state, systemImage: "icloud").font(.caption.weight(.semibold))
                if !status.detail.isEmpty { Text(status.detail).font(.caption2).foregroundStyle(.secondary) }
                if let checked = status.checked {
                    Text("Checked \(checked.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.secondary)
                }
                #if os(iOS)
                // Search by meaning arrives with the library: the Mac's vectors and the model to search them.
                Label(Meaning.available && Meaning.hasVectors
                      ? "Search by meaning is ready on this \(Device.name)"
                      : (Meaning.available
                         ? "Search by meaning is ready for your notes on this \(Device.name) (Bible and library vectors are coming from the Mac)"
                         : "Search by meaning comes with the library (the meaning vectors and model from the Mac)"),
                      systemImage: "sparkles")
                    .font(.caption2).foregroundStyle(.secondary)
                #endif
            }
        }
    }
}

/// The library's sync in one line under the study's in the sidebar, so it's in reach before the
/// library is: an iPad still waiting for its first download has no Open library page to show it.
/// Tap it for the details.
struct ReferenceSyncSidebarLine: View {
    @State private var status = ReferenceSyncStatus.shared
    @State private var showing = false

    var body: some View {
        if !status.state.isEmpty {
            Button { showing = true } label: {
                Label(status.state, systemImage: status.trouble ? "exclamationmark.icloud" : "books.vertical")
                    .font(.caption)
                    .foregroundStyle(status.trouble ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows what the library's sync through iCloud Drive is doing")
            .popover(isPresented: $showing) {
                ReferenceSyncLine().padding().frame(idealWidth: 340, alignment: .leading).windowScheme()
            }
        }
    }
}
