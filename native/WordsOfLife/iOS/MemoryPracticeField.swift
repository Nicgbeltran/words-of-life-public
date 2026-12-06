#if os(iOS)
import SwiftUI
import UIKit

/// A native 44-point field. A frame around SwiftUI's rounded-border TextField leaves its
/// accessible UITextField at the style's intrinsic 34 points (MemoryPageUITests, iOS 26.5).
struct MemoryPracticeField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var placeholder = "Type the first letter of each word"
    var identifier = "memory.practice.field"
    var submitted: (() -> Void)? = nil

    final class Field: UITextField {
        override var intrinsicContentSize: CGSize {
            var size = super.intrinsicContentSize
            size.height = max(44, size.height)
            return size
        }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.borderStyle = .roundedRect
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.placeholder = placeholder
        field.accessibilityLabel = field.placeholder
        field.accessibilityIdentifier = identifier
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.autocapitalizationType = .none
        field.returnKeyType = .done
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        // The keyboard is taken or given up on the next main-queue turn, never inside the update:
        // its delegate sets `focused` as it happens, the change that hung the chapter in 0.77
        // (native/AGENTS.md, Threads and state; wol-1017-memory-field-first-responder). A resize
        // that redraws the field with nothing changed asks for nothing.
        if focused != field.isFirstResponder { context.coordinator.matchFocus(of: field) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Field, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.intrinsicContentSize.width
        return CGSize(width: max(0, width), height: max(44, uiView.intrinsicContentSize.height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: MemoryPracticeField
        init(_ parent: MemoryPracticeField) { self.parent = parent }
        private var focusAsked = false
        /// Takes or gives up the keyboard as `focused` says once the update is over, reading it
        /// then (the latest wish, not the one when asked); one request at a time.
        func matchFocus(of field: UITextField) {
            guard !focusAsked else { return }
            focusAsked = true
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self else { return }
                self.focusAsked = false
                guard let field else { return }
                if self.parent.focused && !field.isFirstResponder { field.becomeFirstResponder() }
                else if !self.parent.focused && field.isFirstResponder { field.resignFirstResponder() }
            }
        }
        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }
        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !parent.focused { parent.focused = true }
        }
        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.focused { parent.focused = false }
        }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.submitted?()
            textField.resignFirstResponder()
            return true
        }
    }
}
#endif
