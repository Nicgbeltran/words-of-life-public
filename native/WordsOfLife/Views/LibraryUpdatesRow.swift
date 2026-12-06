#if PUBLIC_EDITION
import SwiftUI

/// Check for a Newer Library, inside Ready for Sunday's library item, under its detail (lane
/// library-packs, Model/LibraryPacks.swift): the library's date, then what a check found and its
/// one button. The public edition only, and there only while the app was built with a manifest
/// address: otherwise this draws nothing at all. Nothing is checked or fetched until its button is
/// pressed.
struct LibraryUpdatesRow: View {
    var body: some View {
        if let updates = LibraryUpdates.shared { Lines(updates: updates) }
    }

    private struct Lines: View {
        let updates: LibraryUpdates

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(updates.dateLine).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("library-updates-date")
                if let status = updates.statusLine {
                    Text(status).font(.caption).foregroundStyle(isProblem ? AnyShapeStyle(Color.red) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("library-updates-status")
                }
                if let fraction = updates.fraction {
                    ProgressView(value: fraction).frame(maxWidth: 320)
                } else if updates.isBusy {
                    ProgressView().controlSize(.small)
                }
                buttons
            }
        }

        @ViewBuilder private var buttons: some View {
            switch updates.state {
            case .idle, .upToDate, .failed:
                Button("Check for a Newer Library") { updates.start { await $0.check() } }
                    .buttonStyle(.bordered).font(.caption)
                    .accessibilityIdentifier("library-updates-check")
            case .available:
                Button("Download") { updates.start { await $0.download() } }
                    .buttonStyle(.borderedProminent).font(.caption)
                    .accessibilityIdentifier("library-updates-download")
            case .downloading:
                Button("Stop") { updates.stop() }
                    .buttonStyle(.bordered).font(.caption)
                    .accessibilityIdentifier("library-updates-stop")
            case .checking, .finishing, .ready:
                EmptyView()
            }
        }

        private var isProblem: Bool {
            if case .failed = updates.state { return true }
            return false
        }
    }
}
#endif
