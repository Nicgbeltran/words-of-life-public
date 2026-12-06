import SwiftUI
import WidgetKit

/// The Mac's widget extension holds Today only: Prayer's widgets need ActivityKit (lane
/// system-extensions, decision 176).
@main struct TodayWidgetsMac: WidgetBundle {
    var body: some Widget { TodayWidget() }
}
