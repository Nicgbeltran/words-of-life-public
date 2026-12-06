import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// The bracket over the note being written into (docs/written-on-the-page.md, step 2): a thin blue
// line in the text's right gutter from the first of the note's verses on the chapter to the last,
// with short ticks at its ends and the note's title in small type running down from its top. A
// layer inside the chapter's text view, as the ink and the glosses are, so it scrolls with the
// words; placed from where the verses are now (InkGeometry.verseSpans) whenever the text reflows
// or what it shows changes. It never takes a click or a touch.

@MainActor
final class NoteBracketLayer: InkBaseView {
    var geometry: () -> InkGeometry? = { nil }
    private(set) var bracket: NoteBracket?
    private var dark = false
    /// The chapter's text as laid out (ChapterTextView's key): a new one places the bracket again.
    private var layoutKey = ""
    private let line = CAShapeLayer()
    private let label = CATextLayer()
    private var pending = false
    private var laidOutSize = CGSize.zero

    #if os(macOS)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setUp()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        if bounds.size != laidOutSize { relayoutSoon() }
    }
    #else
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        setUp()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != laidOutSize { relayoutSoon() }
    }
    #endif
    required init?(coder: NSCoder) { fatalError() }

    private func setUp() {
        #if os(macOS)
        let host = layer ?? CALayer()
        if layer == nil { layer = host }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        #else
        let host = layer
        let scale = UIScreen.main.scale
        #endif
        line.fillColor = nil
        line.lineWidth = 1.5
        line.lineCap = .round
        line.lineJoin = .round
        host.addSublayer(line)
        label.contentsScale = scale
        label.fontSize = 10
        label.alignmentMode = .left
        label.truncationMode = .end
        host.addSublayer(label)
    }

    /// What to show now (nil: nothing); drawn again when it changes.
    func update(_ new: NoteBracket?, dark: Bool, layoutKey: String = "") {
        let changed = new != bracket || dark != self.dark || layoutKey != self.layoutKey
        bracket = new
        self.dark = dark
        self.layoutKey = layoutKey
        isHidden = new == nil
        if changed { relayoutSoon() }
    }

    /// Once the text has settled (a reflow or a new chapter runs several layout passes).
    func relayoutSoon() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            self.relayout()
        }
    }

    func relayout() {
        laidOutSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let bracket, let g = geometry(), bounds.width > 0 else {
            line.path = nil
            label.string = nil
            return
        }
        let spans = g.verseSpans()
        let tops = (bracket.start...max(bracket.start, bracket.end)).compactMap { spans[$0] }
        guard let top = tops.map(\.top).min(), let bottom = tops.map(\.bottom).max() else {
            line.path = nil
            label.string = nil
            return
        }
        guard let place = Self.place(textRight: g.origin.x + g.container.size.width, top: top, bottom: bottom, width: bounds.width) else {
            line.path = nil
            label.string = nil
            return
        }
        let color = ScriptureInkLayer.color("blue", dark: dark)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: place.x - place.tick, y: place.top))
        path.addLine(to: CGPoint(x: place.x, y: place.top))
        path.addLine(to: CGPoint(x: place.x, y: place.bottom))
        path.addLine(to: CGPoint(x: place.x - place.tick, y: place.bottom))
        line.path = path
        line.strokeColor = color
        line.frame = bounds
        // The title runs down beside the line from its top, as long as the bracket is.
        label.string = bracket.title
        label.foregroundColor = color
        let length = max(0, place.bottom - place.top)
        label.isHidden = length < 24
        label.transform = CATransform3DIdentity
        label.bounds = CGRect(x: 0, y: 0, width: length, height: 13)
        label.position = CGPoint(x: place.x + 8, y: place.top + length / 2)
        label.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1)
    }

    /// Where the bracket goes: just right of the text's right edge, its ends at the verses' first
    /// line's top and last line's foot. Nil when the gutter has no room for it.
    nonisolated static func place(textRight: CGFloat, top: CGFloat, bottom: CGFloat, width: CGFloat)
        -> (x: CGFloat, top: CGFloat, bottom: CGFloat, tick: CGFloat)? {
        let x = textRight + 6
        guard x + 14 <= width, bottom > top else { return nil }
        return (x, top + 2, bottom - 2, 4)
    }

    // MARK: In the chapter's text view

    /// Shows `bracket` in the chapter's text view (one call in each platform's update), making
    /// the layer the first time; it's as big as the text and placed from `layout`.
    #if os(macOS)
    static func show(_ bracket: NoteBracket?, layout: ChapterLayout, key: String, in view: NSTextView) {
        if bracket == nil, !view.subviews.contains(where: { $0 is NoteBracketLayer }) { return }
        let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let layer = view.subviews.compactMap { $0 as? NoteBracketLayer }.first ?? {
            let made = NoteBracketLayer(frame: view.bounds)
            made.autoresizingMask = [.width, .height]
            view.addSubview(made)
            return made
        }()
        if layer.frame != view.bounds { layer.frame = view.bounds }
        layer.geometry = { [weak view] in
            guard let view, let manager = view.layoutManager, let container = view.textContainer else { return nil }
            return InkGeometry(layout: layout, manager: manager, container: container, origin: view.textContainerOrigin)
        }
        layer.update(bracket, dark: dark, layoutKey: key)
    }
    #else
    static func show(_ bracket: NoteBracket?, layout: ChapterLayout, key: String, in view: UITextView) {
        if bracket == nil, !view.subviews.contains(where: { $0 is NoteBracketLayer }) { return }
        let dark = view.traitCollection.userInterfaceStyle == .dark
        let layer = view.subviews.compactMap { $0 as? NoteBracketLayer }.first ?? {
            let made = NoteBracketLayer(frame: .zero)
            view.addSubview(made)
            return made
        }()
        follow(in: view)
        layer.geometry = { [weak view] in
            guard let view else { return nil }
            return InkGeometry(layout: layout, manager: view.layoutManager, container: view.textContainer,
                               origin: CGPoint(x: view.textContainerInset.left, y: view.textContainerInset.top))
        }
        layer.update(bracket, dark: dark, layoutKey: key)
    }

    /// From the text view's layoutSubviews: as big as the text (a scroll view's content), so it
    /// scrolls with the words.
    static func follow(in view: UITextView) {
        guard let layer = view.subviews.compactMap({ $0 as? NoteBracketLayer }).first else { return }
        let size = CGSize(width: view.bounds.width, height: max(view.contentSize.height, view.bounds.height))
        if layer.frame.size != size { layer.frame = CGRect(origin: .zero, size: size) }
    }
    #endif
}
