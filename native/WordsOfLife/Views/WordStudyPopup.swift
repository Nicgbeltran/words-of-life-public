import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Root-owned: above a covered app/drawing box, or confined to the app's side beside the box.
/// The window's size class selects the sheet; a narrow drawing-side column does not.
struct WordStudyPopupHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var compact: Bool {
        #if os(iOS)
        Device.isPhone || sizeClass == .compact
        #else
        false
        #endif
    }

    private func handOver() { model.setWordStudyCompact(compact) }

    func body(content: Content) -> some View {
        content
            .background(WordStudyReaderFocus(presented: model.wordStudyPopup != nil))
            .overlay {
                if !compact, let popup = model.wordStudyPopup {
                    let appRoom = model.wordStudyAppRoom
                    AnyView(GeometryReader { offered in
                        let room = appRoom ?? CGRect(origin: .zero, size: offered.size)
                        let margin = min(28.0, max(8.0, min(room.width, room.height) * 0.035))
                        ZStack {
                            Button(action: model.closeWordStudyPopup) { Color.black.opacity(0.32) }
                                .buttonStyle(.plain).contentShape(Rectangle())
                                .accessibilityLabel("Close word study")
                                .accessibilityIdentifier("wordStudyPopup.dim")
                            WordStudyPopupContent(state: popup, hidesNavigationBar: true)
                                .id(popup.id)
                                .frame(width: max(0, min(800, room.width - 2 * margin)),
                                       height: max(0, room.height - 2 * margin))
                                .background(Theme.desk)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                                        .stroke(Theme.rule, lineWidth: 1).allowsHitTesting(false)
                                }
                                .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
                        }
                        .frame(width: room.width, height: room.height)
                        .clipped() // Keep even the shadow inside the app side beside the box.
                        .offset(x: room.minX, y: room.minY)
                    })
                }
            }
            .onChange(of: compact, initial: true) { handOver() }
            .onChange(of: model.wordStudyPopup?.id) { handOver() }
            .onChange(of: model.drawing?.id) { _, drawing in
                if drawing == nil { model.wordStudyPopup?.ownsEscape = true }
            }
            .sheet(item: Binding(get: { model.wordStudySheetPresentation }, set: { _ in
                // A binding nil carries no originating identity. The disappearing sheet reports
                // its captured token instead, so an old dismissal cannot close a new presentation.
            })) { presentation in
                WordStudyCompactSheet(presentation: presentation).id(presentation.id)
            }
    }
}

private struct WordStudyCompactSheet: View {
    @Environment(AppModel.self) private var model
    let presentation: WordStudySheetPresentation
    var body: some View {
        ReferenceSheet(root: presentation.popup.item, popup: presentation.popup)
            .onDisappear { model.dismissWordStudySheet(presentation.id) }
    }
}

/// The sheet and popup share Back and ReferenceSheet's destinations. pagePush routes lexicon
/// links through this same stack instead of ReferencePage's local navigation state.
struct WordStudyPopupContent: View {
    @Environment(AppModel.self) private var model
    @Bindable var state: WordStudyPopupState
    /// Compact ReferenceSheet keeps its existing navigation title and toolbar behavior.
    let hidesNavigationBar: Bool

    var body: some View {
        VStack(spacing: 0) {
            head
            Rectangle().fill(Theme.rule).frame(height: 1)
            NavigationStack(path: $state.path) {
                ReferencePage(item: state.item, at: state.at, close: model.closeWordStudyPopup)
                    .modifier(WordStudyPopupNavigationBar(hidden: hidesNavigationBar))
                    .onAppear { state.shown = state.item; state.shownAt = state.at }
                    .referenceDestinations(close: model.closeWordStudyPopup, hidingNavigationBar: hidesNavigationBar) { item, at in
                        state.shown = item
                        state.shownAt = item?.kind == .word ? (at ?? state.at) : nil
                    }
            }
            .environment(\.libraryPushes, false) // Its own stack, even when shown over the Library tab.
            .environment(\.inTab, true) // The popup's head owns Close; no second Done.
            .environment(\.pagePush, PagePush(page: { state.path.append($0) }, word: { item, at in
                if let at { state.path.append(WordPlace(strong: item.id, original: item.name, at: at)) }
                else { state.path.append(item) }
            }))
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
        }
        .background(Theme.desk)
        .background(WordStudyEscape(model: model, popupID: state.id, active: state.ownsEscape))
        .passageGo { target in
            model.closeWordStudyPopup()
            model.show(target.passage)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wordStudyPopup")
    }

    private var head: some View {
        HStack(spacing: 12) {
            if !state.path.isEmpty {
                Button { state.path.removeLast() } label: { Label("Back", systemImage: "chevron.left") }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    .accessibilityIdentifier("wordStudyPopup.back")
            }
            Text(state.shown.map { $0.kind == .word ? "Word study" : $0.name } ?? "Word study")
                .font(.study(18)).foregroundStyle(Theme.ink).lineLimit(1)
                .accessibilityIdentifier("wordStudyPopup.title")
            Spacer(minLength: 0)
            Button("Open in New Tab", action: model.openWordStudyInNewTab)
                .font(.reading(14)).frame(minHeight: 44).contentShape(Rectangle())
                .disabled(state.shown == nil)
                .accessibilityIdentifier("wordStudyPopup.openInNewTab")
            Button(action: model.closeWordStudyPopup) {
                Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
                .accessibilityLabel("Close word study")
                .accessibilityIdentifier("wordStudyPopup.close")
        }
        .buttonStyle(.borderless).foregroundStyle(Theme.accent)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .frame(minHeight: 48)
    }
}

/// Kept built through popup/sheet transitions. Restore asynchronously, after the popup leaves
/// the responder chain. Scope the search to this anchor's window.
private struct WordStudyReaderFocus: View {
    let presented: Bool
    var body: some View { Anchor(presented: presented).allowsHitTesting(false).accessibilityHidden(true) }

    #if os(macOS)
    private struct Anchor: NSViewRepresentable {
        let presented: Bool
        func makeNSView(context: Context) -> NSView { NSView() }
        func makeCoordinator() -> Coordinator { Coordinator() }
        func updateNSView(_ view: NSView, context: Context) {
            let was = context.coordinator.presented
            context.coordinator.presented = presented
            if presented && !was { context.coordinator.previous = view.window?.firstResponder }
            if was && !presented {
                let previous = context.coordinator.previous
                DispatchQueue.main.async { [weak view] in
                    guard let window = view?.window else { return }
                    func reader(_ v: NSView) -> NSView? {
                        if v is ChapterTextView.QuotingTextView, !v.isHiddenOrHasHiddenAncestor { return v }
                        return v.subviews.lazy.compactMap(reader).first
                    }
                    let target = (previous as? ChapterTextView.QuotingTextView) ?? window.contentView.flatMap(reader)
                    if let target { window.makeFirstResponder(target) }
                }
            }
        }
        final class Coordinator {
            var presented = false
            weak var previous: NSResponder?
        }
    }
    #else
    private struct Anchor: UIViewRepresentable {
        let presented: Bool
        func makeUIView(context: Context) -> UIView { UIView() }
        func makeCoordinator() -> Coordinator { Coordinator() }
        func updateUIView(_ view: UIView, context: Context) {
            let was = context.coordinator.presented
            context.coordinator.presented = presented
            if was && !presented {
                DispatchQueue.main.async { [weak view] in
                    guard let window = view?.window else { return }
                    func reader(_ v: UIView) -> UIView? {
                        if v is ChapterTextView.QuotingTextView, !v.isHidden { return v }
                        return v.subviews.lazy.compactMap(reader).first
                    }
                    // Selectable, not editable: returning focus never opens a keyboard.
                    reader(window)?.becomeFirstResponder()
                }
            }
        }
        final class Coordinator { var presented = false }
    }
    #endif
}

#if os(macOS)
/// A local monitor is scoped to this window. An attached sheet or a popover's separate window
/// gets Escape first; no global SwiftUI cancel shortcut competes with the reader's tools.
private struct WordStudyEscape: NSViewRepresentable {
    let model: AppModel
    let popupID: UUID
    let active: Bool
    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.model = model; view.install() }
    static func dismantleNSView(_ view: Watcher, coordinator: ()) { view.stop() }

    final class Watcher: NSView {
        weak var model: AppModel?
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, window.isKeyWindow,
                      event.window === window, window.attachedSheet == nil,
                      event.keyCode == 53,
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                      self.model?.wordStudyPopup?.ownsEscape == true else { return event }
                self.model?.closeWordStudyPopup()
                return nil
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
#else
/// The overlay is not a modal: the chapter/box can still hold the keyboard underneath it. Give
/// the popup an actual responder, plus a controller command for fields within it. The window
/// observer only tracks ownership; it never cancels, delays or wins a Pencil gesture on the box.
private struct WordStudyEscape: UIViewRepresentable {
    let model: AppModel
    let popupID: UUID
    let active: Bool
    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ view: Watcher, context: Context) { view.model = model; view.popupID = popupID; view.install() }
    static func dismantleUIView(_ view: Watcher, coordinator: ()) { view.stop() }

    final class Watcher: UIView {
        weak var model: AppModel?
        var popupID: UUID?
        private weak var controller: UIViewController?
        private weak var observedWindow: UIWindow?
        private var observer: TouchObserver?
        private var focusQueued = false
        private var stopped = false
        private var keyboardOwnership: Bool?
        private weak var touchedPopupInput: UIView?
        private weak var outsideResponder: UIView?
        let token = UUID().uuidString
        private lazy var escape: UIKeyCommand = {
            let command = UIKeyCommand(title: "Close word study", action: #selector(wolWordStudyEscape(_:)),
                                       input: UIKeyCommand.inputEscape, modifierFlags: [], propertyList: token)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }()
        private var ownsEscape: Bool {
            !stopped && model?.wordStudyPopup?.id == popupID && model?.wordStudyPopup?.ownsEscape == true
        }
        override var canBecomeFirstResponder: Bool { ownsEscape }
        override var keyCommands: [UIKeyCommand]? {
            (super.keyCommands ?? []) + (ownsEscape && !hasPresentedChild ? [escape] : [])
        }
        @objc func wolWordStudyEscape(_ command: UIKeyCommand) { perform() }
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
        override func didMoveToWindow() { super.didMoveToWindow(); install() }

        func install() {
            if observedWindow !== window {
                keyboardOwnership = nil
                if let observer { observedWindow?.removeGestureRecognizer(observer) }
                observedWindow = window
                let observer = TouchObserver { [weak self] touch in
                    guard let self, let popup = self.model?.wordStudyPopup, popup.id == self.popupID else { return }
                    guard !self.hasPresentedChild else { self.trace("touch-child"); return }
                    popup.ownsEscape = popup.usesSheet || self.bounds.contains(touch.location(in: self))
                    self.touchedPopupInput = popup.ownsEscape ? Self.ancestor(of: touch.view) { $0 is UITextInput } : nil
                    self.outsideResponder = popup.ownsEscape ? nil : Self.ancestor(of: touch.view) { $0.canBecomeFirstResponder }
                    self.trace(popup.ownsEscape ? "touch-popup" : "touch-outside")
                    self.install()
                }
                observer.cancelsTouchesInView = false
                observer.delaysTouchesBegan = false
                observer.delaysTouchesEnded = false
                window?.addGestureRecognizer(observer)
                self.observer = observer
            }
            var responder: UIResponder? = window == nil ? nil : next
            var host: UIViewController?
            while let current = responder {
                if let found = current as? UIViewController { host = found; break }
                responder = current.next
            }
            if controller !== host || ownsEscape != (WordStudyEscapeRegistry.owner(token) != nil) {
                uninstallCommand()
                if ownsEscape, let host {
                    // Handover may briefly keep both hosting views alive. One command per controller.
                    WordStudyEscapeRegistry.replace(on: host, with: self)
                    controller = host
                    host.addKeyCommand(escape)
                    trace("command-installed")
                }
            }
            // Once ownership is established, ordinary SwiftUI updates must not take focus back
            // from a field the user reached inside the popup (including with the keyboard).
            if keyboardOwnership != ownsEscape {
                keyboardOwnership = ownsEscape
                updateKeyboardFocus()
            }
        }

        /// Never change responders inside updateUIView. Recheck ownership and the window when
        /// the queued work runs: a box touch, sheet, handover or replacement may have intervened.
        func updateKeyboardFocus() {
            guard !focusQueued else { return }
            focusQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.focusQueued = false
                guard !self.stopped, let window = self.window, window.isKeyWindow,
                      window.windowScene?.activationState == .foregroundActive else {
                    self.keyboardOwnership = nil
                    return
                }
                guard !self.hasPresentedChild else {
                    self.keyboardOwnership = nil
                    self.trace("defer-child")
                    return
                }
                guard self.ownsEscape else {
                    // PencilKit/its field normally takes focus itself. If it hasn't yet, hand
                    // our keyboard to the touched responder; never replace a new editor's focus.
                    if self.isFirstResponder {
                        if let target = self.outsideResponder, target.window === window, target.canBecomeFirstResponder {
                            target.becomeFirstResponder()
                        } else { self.resignFirstResponder() }
                    }
                    self.trace("yield-keyboard")
                    return
                }
                if self.isFirstResponder || self.keepsPopupInput(UIResponder.current) { return }
                self.trace("take-keyboard-before")
                let became = self.becomeFirstResponder()
                self.trace("take-keyboard-result=\(became)")
            }
        }

        private func keepsPopupInput(_ responder: UIResponder?) -> Bool {
            guard let input = responder as? UIView, input.window === window,
                  input is UITextInput else { return false }
            // Only an actual foreground touch establishes this identity. A covered drawing or
            // note editor can fit inside the popup's bounds too; geometry cannot identify it.
            return touchedPopupInput === input
        }

        private static func ancestor(of touched: UIView?, matching matches: (UIView) -> Bool) -> UIView? {
            var view = touched
            while let current = view {
                if matches(current) { return current }
                view = current.superview
            }
            return nil
        }

        private var hasPresentedChild: Bool {
            var responder: UIResponder? = self
            while let current = responder {
                if let host = current as? UIViewController, host.isBeingDismissed || host.isMovingFromParent { return true }
                if let host = current as? UIViewController, let child = host.presentedViewController,
                   // The compact popup can itself be in this presented controller. Only a
                   // presentation above it, rather than its own sheet, takes Escape away.
                   !(child.viewIfLoaded.map { isDescendant(of: $0) } ?? false) { return true }
                responder = current.next
            }
            return false
        }

        func uninstallCommand() {
            controller?.removeKeyCommand(escape)
            controller = nil
            WordStudyEscapeRegistry.remove(token)
        }
        func stop() {
            stopped = true
            uninstallCommand()
            if let observer { observedWindow?.removeGestureRecognizer(observer) }
            observer = nil
        }
        func perform() {
            trace("escape-handler")
            guard ownsEscape, let window, window.isKeyWindow,
                  window.windowScene?.activationState == .foregroundActive,
                  !hasPresentedChild else { trace("escape-deferred"); return }
            model?.closeWordStudyPopup()
        }

        private func trace(_ event: String) {
            #if DEBUG
            guard ProcessInfo.processInfo.environment["WOL_WORD_POPUP_ESCAPE_TRACE"] == "1",
                  let scratch = ProcessInfo.processInfo.environment["WOL_STORE_DIR"],
                  !scratch.isEmpty, !Store.syncEnabled else { return }
            // Class names and ephemeral ownership only: no words, references, notes or record IDs.
            var chain: [String] = []
            var inChain = false
            var responder = UIResponder.current
            while let current = responder {
                if current === controller { inChain = true }
                chain.append(String(describing: type(of: current)))
                responder = current.next
            }
            let file = URL(fileURLWithPath: scratch).appendingPathComponent("word-popup-escape.txt")
            let prior = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").suffix(120)
            let line = "\(event) owns=\(ownsEscape) first=\(isFirstResponder) host-in-chain=\(inChain) chain=" + chain.joined(separator: " → ")
            try? (prior.joined(separator: "\n") + "\n" + line + "\n").write(to: file, atomically: true, encoding: .utf8)
            #endif
        }
    }

    final class TouchObserver: UIGestureRecognizer {
        let observed: (UITouch) -> Void
        init(observed: @escaping (UITouch) -> Void) { self.observed = observed; super.init(target: nil, action: nil) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if let touch = touches.first { observed(touch) }
            state = .failed
        }
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    }
}

@MainActor private enum WordStudyEscapeRegistry {
    private final class Entry {
        weak var watcher: WordStudyEscape.Watcher?
        weak var controller: UIViewController?
        init(_ watcher: WordStudyEscape.Watcher, on controller: UIViewController) {
            self.watcher = watcher; self.controller = controller
        }
    }
    private static var entries: [String: Entry] = [:]
    static func owner(_ token: String) -> WordStudyEscape.Watcher? { entries[token]?.watcher }
    static func remove(_ token: String) { entries.removeValue(forKey: token) }
    static func replace(on controller: UIViewController, with watcher: WordStudyEscape.Watcher) {
        let old = entries.values.filter { $0.controller === controller }.compactMap(\.watcher)
        for item in old { item.uninstallCommand() }
        entries[watcher.token] = Entry(watcher, on: controller)
    }
    static func perform(_ command: UIKeyCommand) {
        guard let token = command.propertyList as? String else { return }
        entries[token]?.watcher?.perform()
    }
}

extension UIViewController {
    @objc fileprivate func wolWordStudyEscape(_ command: UIKeyCommand) { WordStudyEscapeRegistry.perform(command) }
}
#endif
