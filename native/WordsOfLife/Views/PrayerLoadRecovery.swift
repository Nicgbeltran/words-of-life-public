import SwiftUI

/// A failed prerequisite read stays distinct from an empty saved hand, with a read-only retry.
struct PrayerLoadRecovery: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let error = model.pulse.prayerPresentation.loadError {
            VStack(alignment: .leading, spacing: 8) {
                Text(error).font(.study(14)).foregroundStyle(Theme.muted)
                Button("Retry") {
                    model.pulse.prayerPresentation.retry()
                    model.loadPrayerPresentation(at: .now)
                }.buttonStyle(.pill)
            }
        }
    }
}
