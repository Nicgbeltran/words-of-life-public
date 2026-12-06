import SwiftUI

extension View {
    /// A minimum finger target that can grow with wrapped words. Do not force an ideal
    /// vertical size: FlowLayout measures these labels inside the bounded workflow panel.
    @ViewBuilder func workflowTouchLabel(prominent: Bool = false) -> some View {
        #if os(iOS)
        self.padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(prominent ? Color.white : Theme.accent)
            .background(RoundedRectangle(cornerRadius: 8).fill(prominent ? Theme.accent : Theme.desk))
            .contentShape(Rectangle())
        #else
        self.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #endif
    }
}
