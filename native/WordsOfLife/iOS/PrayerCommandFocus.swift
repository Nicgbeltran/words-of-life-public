import SwiftUI
import UIKit

/// A Prayer page can have no chapter or text field. Its spare responder needs an
/// explicit UIKit key command: becoming first responder alone did not deliver the
/// SwiftUI scene shortcut. The capture sheet installs the same command in its own
/// hosting controller's chain, without taking the keyboard from its writing.
struct PrayerCommandFocus: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    var takesUnusedKeyboard = true

    func body(content: Content) -> some View {
        content.background {
            PrayerCommandFocusView(model: model, active: phase == .active,
                                   takesUnusedKeyboard: takesUnusedKeyboard)
                .accessibilityHidden(true)
        }
    }

    #if DEBUG
    /// Opt-in synthetic UI evidence only; never logs prayer words or record IDs.
    @MainActor static func trace(_ event: String) {
        guard ProcessInfo.processInfo.environment["WOL_PRAYER_COMMAND_TRACE"] == "1",
              let scratch = ProcessInfo.processInfo.environment["WOL_STORE_DIR"],
              !scratch.isEmpty, !Store.syncEnabled else { return }
        let file = URL(fileURLWithPath: scratch).appendingPathComponent("prayer-command-trace.txt")
        let prior = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let responder = UIResponder.current.map { String(describing: type(of: $0)) } ?? "none"
        try? (prior + event + " · responder=" + responder + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
    #endif
}

private struct PrayerCommandFocusView: UIViewRepresentable {
    let model: AppModel
    let active: Bool
    let takesUnusedKeyboard: Bool

    func makeUIView(context: Context) -> CommandResponder { CommandResponder() }

    func updateUIView(_ view: CommandResponder, context: Context) {
        view.model = model
        view.active = active
        view.takesUnusedKeyboard = takesUnusedKeyboard
        view.installCommand()
        view.takeUnusedKeyboard()
    }

    static func dismantleUIView(_ view: CommandResponder, coordinator: ()) {
        view.active = false
        view.model = nil
        view.uninstallCommand()
        if view.isFirstResponder { view.resignFirstResponder() }
    }

    final class CommandResponder: UIView {
        weak var model: AppModel?
        var active = false
        var takesUnusedKeyboard = false
        let commandID = UUID().uuidString
        private weak var commandController: UIViewController?
        private lazy var newRequestCommand: UIKeyCommand = {
            let command = UIKeyCommand(title: "New Prayer Request…",
                                       action: #selector(CommandResponder.newPrayerRequest(_:)), input: "n",
                                       modifierFlags: [.command, .control], propertyList: self.commandID)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }()

        override var canBecomeFirstResponder: Bool { takesUnusedKeyboard }
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
        override var keyCommands: [UIKeyCommand]? {
            (super.keyCommands ?? []) + (active ? [newRequestCommand] : [])
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            installCommand()
            takeUnusedKeyboard()
        }

        func installCommand() {
            // Register with the ancestor that also receives commands from its text
            // fields. A background UIView is a sibling of those fields, not an ancestor.
            var next: UIResponder? = window == nil ? nil : self.next
            var controller: UIViewController?
            while let responder = next {
                if let found = responder as? UIViewController { controller = found; break }
                next = responder.next
            }
            guard controller !== commandController else { return }
            uninstallCommand()
            guard let controller else { return }
            commandController = controller
            PrayerCommandRegistry.add(self)
            controller.addKeyCommand(newRequestCommand)
            #if DEBUG
            PrayerCommandFocus.trace("command-installed=" + String(describing: type(of: controller)))
            #endif
        }

        func uninstallCommand() {
            commandController?.removeKeyCommand(newRequestCommand)
            commandController = nil
            PrayerCommandRegistry.remove(commandID)
        }

        @objc(wolNewPrayerRequest:) private func newPrayerRequest(_ command: UIKeyCommand) {
            PrayerCommandRegistry.perform(command)
        }

        func takeUnusedKeyboard() {
            // As in ChapterText, wait until this view belongs to the window.
            // Check at execution time: a field may have taken focus meanwhile.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active, self.takesUnusedKeyboard, let window = self.window,
                      window.isKeyWindow,
                      window.windowScene?.activationState == .foregroundActive else { return }
                #if DEBUG
                PrayerCommandFocus.trace("focus-check")
                #endif
                guard UIResponder.current == nil else { return }
                // A sheet has its own responder chain; never take focus behind it.
                var next: UIResponder? = self
                while let responder = next {
                    if let controller = responder as? UIViewController,
                       controller.presentedViewController != nil { return }
                    next = responder.next
                }
                let became = self.becomeFirstResponder()
                #if DEBUG
                PrayerCommandFocus.trace("focus-result=" + String(became))
                #endif
            }
        }
    }
}

/// The command carries only an ephemeral registration token. Each registration
/// holds its own window's model weakly; it never falls back to the first window.
@MainActor private enum PrayerCommandRegistry {
    private final class Entry {
        weak var responder: PrayerCommandFocusView.CommandResponder?
        init(_ responder: PrayerCommandFocusView.CommandResponder) { self.responder = responder }
    }
    private static var entries: [String: Entry] = [:]

    static func add(_ responder: PrayerCommandFocusView.CommandResponder) {
        entries[responder.commandID] = Entry(responder)
    }
    static func remove(_ id: String) { entries.removeValue(forKey: id) }
    static func perform(_ command: UIKeyCommand) {
        guard let id = command.propertyList as? String,
              let responder = entries[id]?.responder, responder.active,
              let window = responder.window, window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive,
              let model = responder.model else { return }
        #if DEBUG
        PrayerCommandFocus.trace("new-request-uikit-command")
        #endif
        // The scene menu uses this exact action too: another Add queues without
        // replacing the active sheet's identity or its edited request.
        model.beginPrayerCapture()
    }
}

extension UIViewController {
    /// addKeyCommand uses the normal responder chain. This distinct selector does
    /// not override UIKit behavior or intercept any other keyboard/editing action.
    @objc(wolNewPrayerRequest:) fileprivate func wolNewPrayerRequest(_ command: UIKeyCommand) {
        PrayerCommandRegistry.perform(command)
    }
}
