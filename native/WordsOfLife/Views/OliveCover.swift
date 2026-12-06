import SwiftUI

// The cover's details under a binding with a cover (lane Olive, O3): drawn in code, no image.

/// The stitched edge of a leathersoft cover: a pale dashed line all round the sidebar's plate, a
/// little in from its edge. The thread is the cover's own green, lightened (his printed Bible's
/// cover is #455c41; the plate under the rows is deeper so their text reads).
struct CoverStitch: View {
    static let thread = Color(hex: "#7d9a72")

    var body: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(Self.thread, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6.5, 4.5]))
    }
}
