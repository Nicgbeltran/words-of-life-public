import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
import PencilKit
#endif

/// Only boxes and identity reach the reader's overlay. Ink is never decoded here.
struct HandwritingDecoration: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        var place: String; var page: String?; var verse: Int; var offset: Int; var space: String; var box: CGRect
    }
    var id: String; var chapter: String; var parts: [Part]; var glow: Bool
    var resource: String = StudyBible.id
}
extension AppModel {
    func prepareHandwritingDecorations() async {
        // Not while he writes on the sermon scroll; they are prepared again when it closes.
        guard !sermonScrollInFront else { return }
        // A burst of changes (each save, the index's progress) reads once, after it; a result asked
        // for at once doesn't wait. The index's catch-up reads the same writing, so this waits for
        // its end, which says so (HandwritingIndex.version).
        if handwritingReveal == nil {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, handwritingIndex?.catchingUp != true else { return }
        }
        let stamp = "\(revision)|\(inkRevision)|\(writingRevision)|\(handwritingIndex?.version ?? 0)"
        // A stage at a time, the window answering between (lane ipad-freezes): built in one block here it held the
        // main thread after every change, with no name in the timing log, and the system once ended the app in it.
        guard let inventory = await handwritingInventoryPaced() else { return }
        let hits = await findHandwriting("", in: inventory)
        guard !Task.isCancelled else { return }
        let books = library.books().map { ($0.name, $0.chapters) }
        let reveal = handwritingReveal
        let prepared = await LatestSearch.onWorker { () -> ([HandwritingDecoration], [HandwritingReference]) in
            let sources = Dictionary(inventory.sources.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            let refs = hits.flatMap { PieceHandwritingStore.references($0, books: books, choices: inventory.choices) }
            func decoration(_ hit: HandwritingHit, id: String, glow: Bool) -> HandwritingDecoration {
                let parts = hit.line.elementIDs.sorted().compactMap { element -> HandwritingDecoration.Part? in
                    guard let owner = hit.place.owners[element], let source = sources[owner], let box = hit.place.localBoxes[element] else { return nil }
                    return .init(place: source.place, page: source.page, verse: source.verse, offset: source.offset, space: source.space, box: box)
                }
                let source = hit.place.source
                let chapter: String
                if let book = Reading.BookID(resource: source.resource) {
                    chapter = Reading.PageID(book: book, key: source.book, number: source.chapter).id
                } else { chapter = "\(source.book) \(source.chapter)" }
                return .init(id: id, chapter: chapter, parts: parts, glow: glow, resource: source.resource)
            }
            var decorations = refs.map { decoration($0.hit, id: $0.id, glow: false) }
            if let reveal, let hit = hits.first(where: { $0.id == reveal.hit.id }) { decorations.append(decoration(hit, id: reveal.id.uuidString, glow: true)) }
            return (decorations, refs)
        }
        guard !Task.isCancelled else { return }
        guard reveal?.id == handwritingReveal?.id, stamp == "\(revision)|\(inkRevision)|\(writingRevision)|\(handwritingIndex?.version ?? 0)" else { return }
        handwritingDecorations = prepared.0
        handwritingOffers = Dictionary(prepared.1.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
}

/// Native input: direct taps use the recognizer; Pencil stays with PageCanvas.
@MainActor
final class HandwritingReferenceArt: NSObject {
    let layer = CALayer()
    private var targets: [(String, CGRect)] = []
    private var tapped: ((String) -> Void)?
    private var lastGlow: String?
    #if os(iOS)
    private weak var recognizer: UITapGestureRecognizer?
    private weak var inkHost: UIView?
    #endif
    func show(_ decorations: [HandwritingDecoration], geometry: InkGeometry, writing: PageWritingTargets?, host: InkBaseView,
              penOn: Bool, tapped: @escaping (String) -> Void) {
        self.tapped = tapped
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }; targets = []
        #if os(macOS)
        if layer.superlayer == nil { host.wantsLayer = true; host.layer?.addSublayer(layer) }
        #else
        if layer.superlayer == nil { host.layer.addSublayer(layer) }
        inkHost = host
        if recognizer == nil, let parent = host.superview {
            let tap = UITapGestureRecognizer(target: self, action: #selector(didTap(_:)))
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            tap.cancelsTouchesInView = false; tap.delegate = self
            parent.addGestureRecognizer(tap); recognizer = tap
        }
        #endif
        layer.frame = host.bounds
        if !decorations.contains(where: { $0.glow }) { lastGlow = nil }
        for decoration in decorations {
            var boxes: [CGRect] = []
            for part in decoration.parts {
                let origin: CGPoint, scale: CGFloat
                if part.space == "word-em" {
                    guard let at = geometry.place(verse: part.verse, offset: part.offset) else { continue }
                    origin = at.origin; scale = at.em / 18
                } else {
                    guard let area = writing?.areas.first(where: { $0.leafUID == nil ? $0.uid == part.place : $0.leafUID == part.place && $0.pageUID == part.page }), !area.folded else { continue }
                    origin = area.inkOrigin; scale = part.page == nil ? geometry.em / 18 : area.frame.width / area.drawingWidth
                }
                boxes.append(CGRect(x: origin.x + part.box.minX * scale, y: origin.y + part.box.minY * scale,
                                    width: part.box.width * scale, height: part.box.height * scale))
            }
            guard let box = boxes.reduce(nil, { (r: CGRect?, b) in r.map { $0.union(b) } ?? b }) else { continue }
            let art = CAShapeLayer()
            if decoration.glow {
                if lastGlow != decoration.id {
                    lastGlow = decoration.id
                    let token = decoration.id
                    DispatchQueue.main.async { [weak self, weak host] in
                        guard self?.lastGlow == token, let id = UUID(uuidString: token), HandwritingReveals.live.contains(id), let host else { return }
                        #if os(macOS)
                        if let scroll = host.enclosingScrollView, let document = scroll.documentView {
                            let y = max(0, min(box.minY - 40, document.bounds.height - scroll.contentView.bounds.height))
                            scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
                        }
                        #else
                        if let text = host.superview as? UITextView {
                            text.layoutManager.ensureLayout(for: text.textContainer)
                            let y = max(-text.adjustedContentInset.top, min(box.minY - 40, text.contentSize.height - text.bounds.height + text.adjustedContentInset.bottom))
                            text.setContentOffset(CGPoint(x: text.contentOffset.x, y: y), animated: false)
                        }
                        #endif
                    }
                }
                art.path = CGPath(rect: box.insetBy(dx: -3, dy: -3), transform: nil)
                art.fillColor = PlatformColor.systemYellow.withAlphaComponent(0.25).cgColor
                let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0; fade.duration = 0.6; fade.beginTime = CACurrentMediaTime() + 1.4
                fade.fillMode = .forwards; fade.isRemovedOnCompletion = false; art.add(fade, forKey: "glow")
            } else {
                let path = CGMutablePath(); path.move(to: CGPoint(x: box.minX, y: box.maxY + 2)); path.addLine(to: CGPoint(x: box.maxX, y: box.maxY + 2))
                art.path = path; art.fillColor = nil; art.strokeColor = PlatformColor.systemGray.withAlphaComponent(0.6).cgColor
                art.lineWidth = 1; art.lineDashPattern = [1, 3]
                #if os(macOS)
                if !penOn { targets.append((decoration.id, box.insetBy(dx: -6, dy: -8))) }
                #else
                targets.append((decoration.id, box.insetBy(dx: -6, dy: -8)))
                #endif
            }
            layer.addSublayer(art)
        }
    }
    func contains(_ point: CGPoint) -> Bool { targets.contains { $0.1.contains(point) } }
    @discardableResult func tap(_ point: CGPoint) -> Bool {
        guard let target = targets.first(where: { $0.1.contains(point) }) else { return false }
        tapped?(target.0); return true
    }
    #if os(iOS)
    @objc private func didTap(_ tap: UITapGestureRecognizer) {
        guard tap.state == .ended, let host = inkHost else { return }
        _ = self.tap(tap.location(in: host))
    }
    #endif
}
#if os(iOS)
extension HandwritingReferenceArt: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard touch.type == .direct, !ScriptureInks.fingerIsPencil, let host = inkHost else { return false }
        return contains(touch.location(in: host))
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}
#endif

/// The leaf editor uses its published viewport for references and glow; it never measures itself.
struct HandwritingLeafGlow: View {
    @Environment(AppModel.self) private var model
    var controller: DrawingController
    var leaf: String?
    var page: String?
    var penOn: Bool
    @State private var pending: HandwritingReference?
    private var placed: [(decoration: HandwritingDecoration, box: CGRect)] {
        guard !controller.writing, controller.saving.inStudy else { return [] }
        return model.handwritingDecorations.compactMap { decoration in
            let boxes = decoration.parts.filter { $0.place == leaf && $0.page == page }.map { part in
                CGRect(x: controller.pageOrigin.x + part.box.minX * controller.pageScale,
                       y: controller.pageOrigin.y + part.box.minY * controller.pageScale,
                       width: part.box.width * controller.pageScale, height: part.box.height * controller.pageScale)
            }
            guard let box = boxes.reduce(nil, { (r: CGRect?, b) in r.map { $0.union(b) } ?? b }) else { return nil }
            return (decoration, box)
        }
    }
    var body: some View {
        let placed = placed
        ZStack {
            Canvas { context, _ in
                for item in placed {
                    if item.decoration.glow {
                        context.fill(Path(item.box.insetBy(dx: -2, dy: -2)), with: .color(.yellow.opacity(0.25)))
                    } else {
                        var line = Path(); line.move(to: CGPoint(x: item.box.minX, y: item.box.maxY + 2))
                        line.addLine(to: CGPoint(x: item.box.maxX, y: item.box.maxY + 2))
                        context.stroke(line, with: .color(.secondary.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [1, 3]))
                    }
                }
            }.allowsHitTesting(false).accessibilityIdentifier("handwriting.glow")
            HandwritingTapRegions(regions: placed.filter { !$0.decoration.glow }.map { ($0.decoration.id, $0.box.insetBy(dx: -6, dy: -8)) },
                canvas: controller.surface?.handwritingTapView, penOn: penOn) { id in pending = model.handwritingOffers[id] }
        }
        .sheet(item: $pending) { HandwritingReferenceConfirmation(reference: $0) }
    }
}

#if os(macOS)
private struct HandwritingTapRegions: NSViewRepresentable {
    var regions: [(String, CGRect)]; var canvas: InkBaseView?; var penOn: Bool; var picked: (String) -> Void
    func makeNSView(context: Context) -> HandwritingTapView { HandwritingTapView() }
    func updateNSView(_ view: HandwritingTapView, context: Context) { view.regions = penOn ? [] : regions; view.picked = picked }
}
@MainActor private final class HandwritingTapView: NSView {
    var regions: [(String, CGRect)] = []; var picked: ((String) -> Void)?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { regions.contains { $0.1.contains(convert(point, from: superview)) } ? self : nil }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let region = regions.first(where: { $0.1.contains(point) }) { picked?(region.0) }
    }
}
#else
private struct HandwritingTapRegions: UIViewRepresentable {
    var regions: [(String, CGRect)]; var canvas: InkBaseView?; var penOn: Bool; var picked: (String) -> Void
    func makeUIView(context: Context) -> HandwritingTapView { HandwritingTapView() }
    static func dismantleUIView(_ view: HandwritingTapView, coordinator: ()) { view.clear() }
    func updateUIView(_ view: HandwritingTapView, context: Context) {
        view.regions = regions; view.picked = picked; view.install(on: canvas); view.updateAccessibility()
    }
}
@MainActor private final class HandwritingTapView: UIView, UIGestureRecognizerDelegate {
    var regions: [(String, CGRect)] = []; var picked: ((String) -> Void)?
    private weak var canvas: UIView?
    private weak var accessibilityHost: UIView?
    private var originalAccessibilityElements: [Any]?
    private weak var tap: UITapGestureRecognizer?
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isOpaque = false }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func clear() {
        if let tap { canvas?.removeGestureRecognizer(tap) }
        accessibilityHost?.accessibilityElements = originalAccessibilityElements
        originalAccessibilityElements = nil; accessibilityHost = nil
        tap = nil; canvas = nil
    }
    func install(on canvas: UIView?) {
        guard self.canvas !== canvas else { return }
        clear()
        self.canvas = canvas
        guard let canvas else { return }
        accessibilityHost = canvas.superview
        originalAccessibilityElements = accessibilityHost?.accessibilityElements
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        tap.cancelsTouchesInView = false; tap.delegate = self
        canvas.addGestureRecognizer(tap)
        if let drawing = canvas as? PKCanvasView { drawing.drawingGestureRecognizer.require(toFail: tap) }
        self.tap = tap
    }
    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        if tap.state == .ended, let region = regions.first(where: { $0.1.contains(tap.location(in: self)) }) { picked?(region.0) }
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.type == .direct && !ScriptureInks.fingerIsPencil && regions.contains { $0.1.contains(touch.location(in: self)) }
    }
    func updateAccessibility() {
        isAccessibilityElement = false
        // The representable's native wrapper owns these buttons. PencilKit owns the canvas's
        // stroke accessibility container; leave it intact and include its view alongside ours.
        // A hitless SwiftUI overlay alone is not a reliable accessibility host.
        guard let host = accessibilityHost else { return }
        let existing: [Any] = originalAccessibilityElements ?? host.subviews
        let buttons = regions.map { region in
            let element = HandwritingTapElement(accessibilityContainer: host)
            element.accessibilityLabel = "Written reference"; element.accessibilityIdentifier = "handwriting.dotted." + region.0
            element.accessibilityTraits = .button; element.accessibilityFrameInContainerSpace = convert(region.1, to: host)
            element.screenFrame = { [weak self] in self.map { UIAccessibility.convertToScreenCoordinates(region.1, in: $0) } ?? .zero }
            element.activate = { [weak self] in self?.picked?(region.0) }
            return element
        }
        host.accessibilityElements = buttons.isEmpty ? originalAccessibilityElements : buttons + existing
    }
}
@MainActor private final class HandwritingTapElement: UIAccessibilityElement {
    var activate: (() -> Void)?
    var screenFrame: (() -> CGRect)?
    override var accessibilityFrame: CGRect {
        get { screenFrame?() ?? super.accessibilityFrame }
        set { super.accessibilityFrame = newValue }
    }
    override func accessibilityActivate() -> Bool { activate?(); return true }
}
#endif
