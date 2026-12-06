import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One way every reference looks and acts (docs/lanes/passage-links.md), as Logos's do:
/// - blue (ReadingPalette's link colour), with the pointing hand on the Mac;
/// - a click (Mac, or the iPad's pointer) goes there in this window's reader, with Back; ⌘- or
///   ⇧-click opens a new window there;
/// - hovering shows its preview 250 ms after the pointer arrives, gone 300 ms after it leaves
///   unless it went into the preview (`PassageHoverMachine`);
/// - on touch the first tap previews (a long press too, on the chapter's text) and Open, the
///   preview's heading or, on the chapter's text, a second tap goes there.
///
/// `PassageText` is prose in SwiftUI; `PassagePopover` is the same for TextKit's text views (a
/// book's or commentary's page, ChapterText.swift). What going there and the preview are, the
/// window's root says (`PassageLinkActions`, set by PassageLinkRoot in PassagePreview.swift).
struct PassageLinkActions {
    /// Go to the passage in this window's reader (Back returns).
    var go: (PassageLinks.Target) -> Void = { _ in }
    /// Open it in a window of its own; nil where there are no other windows (iPhone).
    var newWindow: ((PassageLinks.Target) -> Void)? = nil
    /// The preview's content (PassagePreview).
    var preview: (PassageLinks.Target, PassagePreviewControls) -> AnyView = { _, _ in AnyView(EmptyView()) }
    /// Cross references (the Treasury's): a tap or click previews first, never goes or opens a tab
    /// at once, and the preview has Show in a Tab, which this does (lane xref-popup; the author,
    /// 2026-11-27: "just do a little window pop-up … if I want to open that in a new tab, I just
    /// simply show in tab"). Nil: as any reference.
    var tab: ((PassageLinks.Target) -> Void)? = nil
}

/// What a preview can ask of where it was opened.
struct PassagePreviewControls {
    var open: () -> Void
    var newWindow: (() -> Void)?
    var close: () -> Void
    /// The pointer went into the preview (true) or out of it: it stays while the pointer's in it.
    var hover: (Bool) -> Void
    /// A cross reference's Show in a Tab (lane xref-popup): a passage tab beside the Bible
    /// (`AppModel.showPassageInTab`). Nil where the preview offers none.
    var tab: (() -> Void)? = nil
}

extension EnvironmentValues {
    @Entry var passageLinks = PassageLinkActions()
}

extension View {
    /// Where a reference goes from here, instead of the window's reader alone (a book page moving
    /// the Bible beside it, a sheet that closes first).
    func passageGo(_ go: @escaping (PassageLinks.Target) -> Void) -> some View {
        transformEnvironment(\.passageLinks) { $0.go = go }
    }
}

// MARK: The hover's clock

/// `PassageHoverMachine` on the clock: wakes when the machine's next change is due and says what's
/// shown when it changes.
final class PassageHoverClock<Link: Hashable> {
    private(set) var machine = PassageHoverMachine<Link>()
    var onChange: (Link?) -> Void = { _ in }
    private var timer: DispatchWorkItem?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var shown: Link? { machine.shown }
    var pointer: Link? { machine.pointer }

    func pointer(over link: Link?) { change { $0.pointer(over: link, at: now) } }
    func pointer(inPreview inside: Bool) { change { $0.pointer(inPreview: inside, at: now) } }
    func show(_ link: Link?) { change { $0.show(link) } }

    private func change(_ body: (inout PassageHoverMachine<Link>) -> Void) {
        let before = machine.shown
        body(&machine)
        settle(from: before)
    }

    private func settle(from before: Link?) {
        machine.tick(at: now)
        timer?.cancel()
        timer = nil
        if let next = machine.nextChange {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.settle(from: self.machine.shown)
            }
            timer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, next - now) + 0.01, execute: work)
        }
        if machine.shown != before { onChange(machine.shown) }
    }

    deinit { timer?.cancel() }
}

// MARK: SwiftUI prose

/// ReadingPalette's link colour, light or dark with the view it's drawn in (for text built without
/// the colour scheme at hand: a lexicon's lines, the note editor's typed references).
enum PassageLinkColor {
    static let platform: PlatformColor = {
        #if os(macOS)
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return ReadingPalette.of(dark: dark).platform(ReadingPalette.of(dark: dark).link)
        }
        #else
        UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            return ReadingPalette.of(dark: dark).platform(ReadingPalette.of(dark: dark).link)
        }
        #endif
    }()
}

extension Color {
    static let passageLink: Color = {
        #if os(macOS)
        Color(nsColor: PassageLinkColor.platform)
        #else
        Color(uiColor: PassageLinkColor.platform)
        #endif
    }()
}

/// A reference's words in a `Text`, marked so `PassageLinkRenderer` finds where they're drawn.
@available(macOS 15, iOS 18, *)
struct PassageLinkMark: TextAttribute {
    var url: URL
}

extension Text {
    /// Marks a reference's words (a link to `url`) for hover (`passageLinks()`); other links as they are.
    func passageMark(_ url: URL?) -> Text {
        guard let url, PassageLinks.target(of: url) != nil else { return self }
        if #available(macOS 15, iOS 18, *) { return customAttribute(PassageLinkMark(url: url)) }
        return self
    }
}

/// Where each reference's words were last drawn, in the Text's own space: for hover and a
/// popover's arrow only, never for layout (docs/ipad-reliability.md).
final class PassageLinkRects: @unchecked Sendable {
    struct Rect: Equatable { var url: URL; var rect: CGRect }
    private let lock = NSLock()
    private var stored: [Rect] = []
    var rects: [Rect] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    func link(at point: CGPoint) -> Rect? {
        rects.first { $0.rect.insetBy(dx: -1, dy: -2).contains(point) }
    }

    func first(_ url: URL) -> Rect? { rects.first { $0.url == url } }
}

/// Notes where the marked references fall, drawing nothing: it lays out an unseen copy of the Text
/// behind it (`passageLinks()`). Selectable text (`.textSelection(.enabled)`) is drawn by the Mac
/// without any TextRenderer (found 2026-10-16: the renderer on a selectable Text never ran), so the
/// copy, not selectable, is the one measured; it has the same words, environment and width.
@available(macOS 15, iOS 18, *)
struct PassageLinkRenderer: TextRenderer {
    let sink: PassageLinkRects

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var rects: [PassageLinkRects.Rect] = []
        for line in layout {
            for run in line {
                if let mark = run[PassageLinkMark.self] {
                    rects.append(.init(url: mark.url, rect: run.typographicBounds.rect))
                }
            }
        }
        sink.rects = rects
        #if DEBUG
        PassageLinkRects.debugDraws += 1
        PassageLinkRects.debugMarks += rects.count
        PassageLinkRects.debugTargetsSoon()
        #endif
    }
}

#if DEBUG
/// With `WOL_PASSAGE_TARGETS`: the Text's place in the window, for the targets file.
@available(macOS 15, iOS 18, *)
struct PassageTargetsReporter: ViewModifier {
    let hover: PassageHover
    static let on = ProcessInfo.processInfo.environment["WOL_PASSAGE_TARGETS"] != nil

    func body(content: Content) -> some View {
        if Self.on {
            content.onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .global).origin }) { origin in
                hover.debugOrigin = origin
                PassageLinkRects.debugTargetsSoon()
            }
        } else {
            content
        }
    }
}

extension PassageLinkRects {
    /// How many Texts PassageLinkRenderer drew, and the references it found in them (DebugScene).
    nonisolated(unsafe) static var debugDraws = 0
    nonisolated(unsafe) static var debugMarks = 0
    nonisolated(unsafe) private static var debugWriting = false

    /// `WOL_PASSAGE_TARGETS=<file>`: where each reference drawn now is in the window, as JSON
    /// {url: [[x, y], …]} at its words' first letters (PassageLinksUITests taps there: a link in
    /// selectable text has no frame for XCUITest).
    static func debugTargetsSoon() {
        guard let file = ProcessInfo.processInfo.environment["WOL_PASSAGE_TARGETS"], !debugWriting else { return }
        debugWriting = true
        DispatchQueue.main.async {
            debugWriting = false
            MainActor.assumeIsolated {
                var points: [String: [[Double]]] = [:]
                for hover in PassageHover.debugAll.allObjects {
                    guard let origin = hover.debugOrigin else { continue }
                    for r in hover.rects.rects {
                        points[r.url.absoluteString, default: []].append([origin.x + r.rect.minX + min(10, r.rect.width / 2), origin.y + r.rect.midY])
                    }
                }
                if let data = try? JSONEncoder().encode(points) { try? data.write(to: URL(fileURLWithPath: file)) }
            }
        }
    }
}
#endif

extension View {
    /// The references in this Text (wol-passage: links, marked with `passageMark`) act as everywhere:
    /// hover previews them (macOS 15 and iPadOS 18's pointer), a click goes there (⌘ or ⇧: a new
    /// window), a tap on touch previews first. Other links go on to the surroundings' `openURL`.
    /// On one Text: the hover reads where its words were drawn.
    func passageLinks() -> some View { modifier(PassageLinkSurface()) }
}

struct PassageLinkSurface: ViewModifier {
    @Environment(\.passageLinks) private var actions
    @Environment(\.openURL) private var outer
    @State private var hover = PassageHover()

    func body(content: Content) -> some View {
        Group {
            if #available(macOS 15, iOS 18, *) {
                content
                    // The unseen copy whose layout says where the references are (PassageLinkRenderer).
                    .background {
                        content
                            .textSelection(.disabled)
                            .textRenderer(PassageLinkRenderer(sink: hover.rects))
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                    .onContinuousHover(coordinateSpace: .local) { phase in
                        switch phase {
                        case .active(let point): hover.pointer(at: point)
                        case .ended: hover.pointer(at: nil)
                        }
                    }
                    #if DEBUG
                    .modifier(PassageTargetsReporter(hover: hover))
                    #endif
            } else {
                content
            }
        }
        .popover(item: Binding(get: { hover.presented }, set: { if $0 == nil { hover.close() } }),
                 attachmentAnchor: hover.presented.map { $0.anchor.isEmpty ? .rect(.bounds) : .rect(.rect($0.anchor)) } ?? .rect(.bounds)) { shown in
            actions.preview(shown.target, controls(shown.target))
        }
        .environment(\.openURL, OpenURLAction { url in handle(url) })
        .onDisappear { hover.pointer(at: nil) }
    }

    private func controls(_ target: PassageLinks.Target) -> PassagePreviewControls {
        let actions = actions, hover = hover
        return PassagePreviewControls(
            open: { hover.close(); actions.go(target) },
            newWindow: actions.newWindow.map { open in { hover.close(); open(target) } },
            close: { hover.close() },
            hover: { hover.clock.pointer(inPreview: $0) },
            tab: actions.tab.map { tab in { hover.close(); tab(target) } })
    }

    private func handle(_ url: URL) -> OpenURLAction.Result {
        guard let target = PassageLinks.target(of: url) else {
            outer(url)
            return .handled
        }
        #if os(macOS)
        let flags = NSEvent.modifierFlags.intersection([.command, .shift])
        if !flags.isEmpty, let open = actions.newWindow { hover.close(); open(target) }
        // A cross reference: its preview first, held there, with Show in a Tab (lane xref-popup).
        else if actions.tab != nil { hover.tap(url, target: target) }
        else { hover.close(); actions.go(target) }
        #else
        if actions.tab != nil {
            // A cross reference, by finger or pointer: its preview first, with Show in a Tab (lane xref-popup).
            hover.tap(url, target: target)
        } else if hover.clock.pointer != nil {
            // A click with the iPad's pointer, over a reference it was hovering: go there.
            hover.close()
            actions.go(target)
        } else {
            // A finger's tap: its preview first; Open (or its heading) goes there.
            hover.tap(url, target: target)
        }
        #endif
        return .handled
    }
}

/// Prose whose references (wol-passage: links, from `PassageLinks.linking`) are blue, previewed
/// and followed as Logos's are (`passageLinks()`). Font, line limit, spacing and selection come
/// from its surroundings, as a `Text`'s do.
struct PassageText: View {
    let content: AttributedString
    @Environment(\.colorScheme) private var scheme

    init(_ content: AttributedString) {
        self.content = content
    }

    var body: some View {
        let link = ReadingPalette.of(scheme).color(ReadingPalette.of(scheme).link)
        let pieces = Self.pieces(content)
        if pieces.contains(where: { $0.url != nil }) {
            Self.text(pieces, link: link).passageLinks()
        } else {
            Text(content)
        }
    }

    struct Piece {
        var text: AttributedString
        var url: URL?
    }

    /// The content in pieces: each reference's words alone, the words between kept whole.
    static func pieces(_ content: AttributedString) -> [Piece] {
        var pieces: [Piece] = []
        var plain = AttributedString()
        for run in content.runs {
            let words = AttributedString(content[run.range])
            if let url = run.link, PassageLinks.target(of: url) != nil {
                if !plain.characters.isEmpty { pieces.append(Piece(text: plain)); plain = AttributedString() }
                if let last = pieces.indices.last, pieces[last].url == url {
                    pieces[last].text += words  // one link over bold and plain runs
                } else {
                    pieces.append(Piece(text: words, url: url))
                }
            } else {
                plain += words
            }
        }
        if !plain.characters.isEmpty { pieces.append(Piece(text: plain)) }
        return pieces
    }

    /// The pieces as one Text, the references blue and marked, joined two by two so the
    /// concatenation stays shallow (a chain nests as deep as it is long: the iPad's 1 MB stack,
    /// docs/ipad-reliability.md).
    static func text(_ pieces: [Piece], link: Color) -> Text {
        joined(pieces.map { piece in
            guard let url = piece.url else { return Text(piece.text) }
            var words = piece.text
            words.foregroundColor = link
            return Text(words).passageMark(url)
        })
    }

    static func joined(_ pieces: [Text]) -> Text {
        var texts = pieces
        guard !texts.isEmpty else { return Text("") }
        while texts.count > 1 {
            var next: [Text] = []
            next.reserveCapacity(texts.count / 2 + 1)
            var i = 0
            while i < texts.count {
                next.append(i + 1 < texts.count ? texts[i] + texts[i + 1] : texts[i])
                i += 2
            }
            texts = next
        }
        return texts[0]
    }
}

/// A Text's hover and preview: the reference under the pointer, the preview showing and where its
/// arrow points (the words under the pointer, or the first words of a tapped reference).
@MainActor
@Observable
final class PassageHover {
    struct Presented: Identifiable, Equatable {
        var target: PassageLinks.Target
        var url: URL
        var anchor: CGRect
        var id: URL { url }
    }
    var presented: Presented?
    @ObservationIgnored let rects = PassageLinkRects()
    @ObservationIgnored let clock = PassageHoverClock<URL>()
    /// Where the pointer last was on each reference (a reference over two lines has two rects).
    @ObservationIgnored private var pointed: [URL: CGRect] = [:]
    #if os(macOS)
    @ObservationIgnored private var handPushed = false
    #endif

    init() {
        clock.onChange = { [weak self] url in self?.present(url) }
        #if DEBUG
        Self.debugAll.add(self)
        #endif
    }

    #if DEBUG
    /// Every Text's hover, for DebugScene's `WOL_PASSAGE_HOVER` (a preview opened as hovering would).
    nonisolated(unsafe) static let debugAll = NSHashTable<PassageHover>.weakObjects()

    /// The first reference drawn, its preview shown as the pointer's hover shows it (at its words).
    func debugShowFirst() -> Bool {
        guard let first = rects.rects.first, let target = PassageLinks.target(of: first.url) else { return false }
        pointed[first.url] = first.rect
        presented = Presented(target: target, url: first.url, anchor: first.rect)
        clock.show(first.url)
        return true
    }

    var debugRectCount: Int { rects.rects.count }
    /// Where the Text is in the window (with `WOL_PASSAGE_TARGETS` only).
    @ObservationIgnored var debugOrigin: CGPoint?
    #endif

    func pointer(at point: CGPoint?) {
        let over = point.flatMap { rects.link(at: $0) }
        if let over { pointed[over.url] = over.rect }
        #if os(macOS)
        // The pointing hand over a reference (pushed once, popped once).
        if (over != nil) != handPushed {
            if over != nil { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            handPushed = over != nil
        }
        #endif
        clock.pointer(over: over?.url)
    }

    /// A tap: this reference's preview at once, at its words.
    func tap(_ url: URL, target: PassageLinks.Target) {
        presented = Presented(target: target, url: url, anchor: rects.first(url)?.rect ?? .zero)
        clock.show(url)
    }

    func close() {
        clock.show(nil)
        if presented != nil { presented = nil }
    }

    private func present(_ url: URL?) {
        guard let url, let target = PassageLinks.target(of: url) else {
            if presented != nil { presented = nil }
            return
        }
        guard presented?.url != url else { return }
        presented = Presented(target: target, url: url, anchor: pointed[url] ?? rects.first(url)?.rect ?? .zero)
    }
}

// MARK: TextKit's text views

/// A reference's preview from a TextKit text view (the reader's ChapterTextView showing a book or
/// a commentary): hover with the Mac's mouse or the iPad's pointer, a first tap on touch, a
/// second tap (or Open) to go there. The coordinator finds the link under a point and its rect;
/// this shows and hides the preview as `PassageText` does.
final class PassagePopover: NSObject {
    struct Link: Equatable {
        /// The link's target index in the text (ChapterLayout.targetKey): one per reference written.
        var id: Int
        var target: PassageLinks.Target
        /// Its words' first line, in the text view's coordinates.
        var rect: CGRect
    }

    let clock = PassageHoverClock<Int>()
    /// The links the pointer or a tap brought, by id, until shown.
    private var known: [Int: Link] = [:]
    private(set) var shown: Link?
    /// The preview's content, and going there (the view's `onTarget`), from the view's parent.
    var content: ((PassageLinks.Target, PassagePreviewControls) -> AnyView)?
    var go: (PassageLinks.Target) -> Void = { _ in }
    var newWindow: ((PassageLinks.Target) -> Void)?
    #if os(macOS)
    weak var view: NSView?
    private var popover: NSPopover?
    #else
    weak var view: UIView?
    private var host: UIViewController?
    #endif

    override init() {
        super.init()
        clock.onChange = { [weak self] id in self?.showing(id) }
    }

    /// The pointer moved over the text: onto a reference's link, or off them (nil).
    func pointer(over link: Link?) {
        if let link { known[link.id] = link }
        clock.pointer(over: link?.id)
    }

    /// A tap (touch) on a reference: true when it went there (a pointer's click, or the second tap
    /// on a reference already previewed), false when it shows its preview.
    func tapped(_ link: Link) -> Bool {
        if clock.pointer == link.id || shown?.id == link.id {
            close()
            go(link.target)
            return true
        }
        known[link.id] = link
        clock.show(link.id)
        return false
    }

    /// Its preview at once (a click that previews first).
    func show(_ link: Link) {
        known[link.id] = link
        clock.show(link.id)
    }

    func close() {
        clock.show(nil)
        dismiss()
    }

    private func controls(_ target: PassageLinks.Target) -> PassagePreviewControls {
        PassagePreviewControls(
            open: { [weak self] in self?.close(); self?.go(target) },
            newWindow: newWindow.map { open in { [weak self] in self?.close(); open(target) } },
            close: { [weak self] in self?.close() },
            hover: { [weak self] in self?.clock.pointer(inPreview: $0) })
    }

    private func showing(_ id: Int?) {
        guard let id, let link = known[id] else { return dismiss() }
        guard shown?.id != id || !isShowing else { return }
        guard let view, let content, view.window != nil else { return }
        dismiss()
        shown = link
        let body = content(link.target, controls(link.target))
        #if os(macOS)
        let host = NSHostingController(rootView: body)
        host.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = host
        popover.delegate = self
        self.popover = popover
        popover.show(relativeTo: link.rect, of: view, preferredEdge: .maxY)
        #else
        let host = UIHostingController(rootView: body)
        host.sizingOptions = .preferredContentSize
        host.view.backgroundColor = UIColor(Theme.page)  // solid paper, not iOS 26's glass
        host.modalPresentationStyle = .popover
        if let pop = host.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = link.rect
            pop.permittedArrowDirections = [.up, .down]
            // A second tap on the reference reaches the text (it goes there), as Logos's do.
            pop.passthroughViews = [view]
            pop.delegate = self
        }
        var presenter = view.window?.rootViewController
        while let next = presenter?.presentedViewController, !next.isBeingDismissed { presenter = next }
        guard let presenter else { shown = nil; return }
        self.host = host
        presenter.present(host, animated: true)
        #endif
    }

    #if DEBUG && os(macOS)
    /// The preview's content as shown (DebugScene draws it: an off-screen window's popover may not stay open).
    var debugContent: NSView? { popover?.contentViewController?.view }
    /// What SwiftUI asks for now (an off-screen popover's preferredContentSize may lag behind).
    var debugPreferredSize: CGSize? {
        (popover?.contentViewController as? NSHostingController<AnyView>)?.sizeThatFits(in: CGSize(width: 400, height: 2000))
    }
    #endif

    private var isShowing: Bool {
        #if os(macOS)
        popover?.isShown == true
        #else
        host?.presentingViewController != nil
        #endif
    }

    private func dismiss() {
        shown = nil
        #if os(macOS)
        if let popover, popover.isShown { popover.performClose(nil) }
        popover = nil
        #else
        if let host, host.presentingViewController != nil, !host.isBeingDismissed { host.dismiss(animated: true) }
        host = nil
        #endif
    }
}

#if os(macOS)
extension PassagePopover: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === popover else { return }
        popover = nil
        shown = nil
        clock.show(nil)
    }
}
#else
extension PassagePopover: UIPopoverPresentationControllerDelegate {
    /// A popover on the iPhone too (not a sheet over the text).
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

    func presentationControllerDidDismiss(_ controller: UIPresentationController) {
        host = nil
        shown = nil
        clock.show(nil)
    }
}
#endif
