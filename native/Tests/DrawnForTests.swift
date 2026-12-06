import Foundation
import SwiftData

// Lane N2: writing is kept as pieces, and the legacy blobs (`PageWriting.drawing`,
// `ScriptureInk.strokes`) are no longer written. Tests read what a place shows, as the app does.
extension PageWriting {
    @MainActor var drawn: Data { modelContext.map { StudyActions(context: $0).drawnDrawing(self) } ?? drawing }
}

extension ScriptureInk {
    @MainActor var drawnInk: [InkStroke] { modelContext.map { StudyActions(context: $0).drawnStrokes(self) } ?? inkStrokes }
}
