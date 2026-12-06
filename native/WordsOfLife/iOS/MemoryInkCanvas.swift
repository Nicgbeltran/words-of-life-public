#if os(iOS)
import Observation
import PencilKit
import SwiftUI
import UIKit

@MainActor @Observable
final class MemoryInkPage {
    private(set) var revision = 0
    private(set) var drawing = PKDrawing()
    var height: Double
    var erasing = false
    var fingerInk = false
    @ObservationIgnored weak var canvas: PKCanvasView?
    init(words: Int) { height = min(6000, max(1000, Double((words + 9) / 10 + 4) * 60)) }
    func changed(_ drawing: PKDrawing) {
        // PencilKit can repeat this delegate callback during layout/rotation without any edit.
        guard drawing != self.drawing else { return }
        self.drawing = drawing; revision += 1
        if drawing.bounds.maxY > height - 160 { height = min(6000, height + 800) }
    }
    func clear() {
        let blank = PKDrawing()
        if let canvas { canvas.drawing = blank; canvas.undoManager?.removeAllActions() }
        erasing = false
        changed(blank)
    }
    func undo() { canvas?.undoManager?.undo() }
    /// The page as it is now, serialized by the worker that reads or saves it, never here.
    func snapshot() -> MemoryInkSnapshot.Pending { .init(drawing: drawing, width: 1000, height: height) }
}

/// A single canvas instance for the session. Only parent bounds change its viewport/fit scale.
struct MemoryInkCanvas: UIViewRepresentable {
    let page: MemoryInkPage
    var identifier = "memory.ink.canvas"

    final class Canvas: PKCanvasView {
        var pageHeight: CGFloat = 1000
        /// The page's own undo history: Undo and Clear act on its strokes alone. With the window's
        /// (the responder chain's), Calibrate handwriting's Undo undid another view's action, whose
        /// cast failed (a crash, the gap crawl's GAP-PAGES-1, 2026-10-20), and Clear wiped every
        /// other view's undo.
        private let ownUndo = UndoManager()
        override var undoManager: UndoManager? { ownUndo }
        private let rules = CAShapeLayer()
        private var lastWidth: CGFloat = 0
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .white; isOpaque = true
            layer.insertSublayer(rules, at: 0)
            rules.strokeColor = UIColor.systemGray3.cgColor
            rules.fillColor = UIColor.clear.cgColor
            rules.lineWidth = 0.5
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.width > 0, lastWidth != bounds.width {
                let top = contentOffset.y / max(zoomScale, 0.001)
                lastWidth = bounds.width
                let fit = bounds.width / 1000
                minimumZoomScale = fit; maximumZoomScale = fit; zoomScale = fit
                contentOffset = CGPoint(x: 0, y: top * fit)
            }
            let size = CGSize(width: 1000 * zoomScale, height: max(bounds.height, pageHeight * zoomScale))
            if contentSize != size { contentSize = size }
            let path = UIBezierPath()
            let gap = 60 * zoomScale
            if gap > 0 {
                var y = gap - contentOffset.y.truncatingRemainder(dividingBy: gap)
                while y < bounds.height {
                    path.move(to: CGPoint(x: 16, y: y)); path.addLine(to: CGPoint(x: bounds.width - 16, y: y)); y += gap
                }
            }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            rules.frame = bounds; rules.path = path.cgPath
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Canvas {
        let canvas = Canvas()
        canvas.drawing = page.drawing
        canvas.delegate = context.coordinator
        canvas.accessibilityIdentifier = identifier
        canvas.accessibilityLabel = "Lined handwriting page"
        canvas.alwaysBounceVertical = true
        canvas.contentInset = .zero
        page.canvas = canvas
        return canvas
    }
    func updateUIView(_ canvas: Canvas, context: Context) {
        context.coordinator.page = page
        canvas.pageHeight = page.height
        if context.coordinator.erasing != page.erasing {
            context.coordinator.erasing = page.erasing
            canvas.tool = page.erasing ? PKEraserTool(.bitmap) : PKInkingTool(.pen, color: .black, width: 3)
        }
        canvas.drawingPolicy = page.fingerInk ? .anyInput : .pencilOnly
        #if DEBUG
        if ProcessInfo.processInfo.environment["WOL_MEMORY_RECOGNIZER"] != nil,
           ProcessInfo.processInfo.environment["WOL_STORE_DIR"] != nil { canvas.drawingPolicy = .anyInput }
        #endif
        canvas.setNeedsLayout()
    }
    func makeCoordinator() -> Coordinator { Coordinator(page) }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var page: MemoryInkPage
        var erasing: Bool?
        init(_ page: MemoryInkPage) { self.page = page }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { page.changed(canvasView.drawing) }
    }
}

/// UITextView is a real multiline Scribble target. No automatic word correction during recall.
struct MemoryFullWordsField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let checkEnabled: Bool
    let check: () -> Void
    let reveal: () -> Void
    let retry: () -> Void
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .preferredFont(forTextStyle: .title3)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .secondarySystemBackground
        view.layer.cornerRadius = 8
        view.textContainerInset = UIEdgeInsets(top: 14, left: 12, bottom: 14, right: 12)
        view.autocorrectionType = .no; view.spellCheckingType = .no; view.autocapitalizationType = .none
        view.accessibilityIdentifier = "memory.words.field"
        view.accessibilityLabel = "Write or type the whole passage"
        view.delegate = context.coordinator
        // UIKit owns this accessory and its keyboard safe area. It stays reachable
        // even when the Memory page's scrolling content is taller than the offered window.
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        func button(_ title: String, _ identifier: String, _ action: Selector) -> UIButton {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal); button.titleLabel?.font = .preferredFont(forTextStyle: .body)
            button.accessibilityIdentifier = identifier
            button.addTarget(context.coordinator, action: action, for: .touchUpInside)
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            return button
        }
        let check = button("Check", "memory.writing.check", #selector(Coordinator.check))
        let reveal = button("Show answer", "memory.writing.show", #selector(Coordinator.reveal))
        let retry = button("Try again", "memory.writing.again", #selector(Coordinator.retry))
        toolbar.items = [UIBarButtonItem(customView: check), .flexibleSpace(), UIBarButtonItem(customView: reveal), .flexibleSpace(), UIBarButtonItem(customView: retry)]
        view.inputAccessoryView = toolbar
        context.coordinator.checkButton = check
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.checkButton?.isEnabled = checkEnabled
        if view.text != text { view.text = text }
        if !focused && view.isFirstResponder { view.resignFirstResponder() }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MemoryFullWordsField
        var checkButton: UIButton?
        init(_ parent: MemoryFullWordsField) { self.parent = parent }
        @objc func check() { parent.check() }
        @objc func reveal() { parent.reveal() }
        @objc func retry() { parent.retry() }
        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
        func textViewDidBeginEditing(_ textView: UITextView) { parent.focused = true }
        func textViewDidEndEditing(_ textView: UITextView) { parent.focused = false }
    }
}
#endif
