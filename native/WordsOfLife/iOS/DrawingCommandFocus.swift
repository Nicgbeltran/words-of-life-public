import SwiftUI
import UIKit

/// The drawing's canvas and text fields use UIKit's responder chain. As on the Prayer
/// page, a scene shortcut alone does not reach them: install this command on their
/// hosting controller, without taking the keyboard from the page or its words.
struct DrawingCommandFocus: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.background {
            DrawingCommandFocusView(model: model, active: phase == .active)
                .accessibilityHidden(true)
        }
    }
}

private struct DrawingCommandFocusView: UIViewRepresentable {
    let model: AppModel
    let active: Bool

    func makeUIView(context: Context) -> CommandResponder { CommandResponder() }

    func updateUIView(_ view: CommandResponder, context: Context) {
        view.model = model
        view.active = active
        view.installCommand()
    }

    static func dismantleUIView(_ view: CommandResponder, coordinator: ()) {
        view.active = false
        view.model = nil
        view.uninstallCommand()
    }

    final class CommandResponder: UIView {
        weak var model: AppModel?
        var active = false
        let commandID = UUID().uuidString
        private weak var commandController: UIViewController?
        private lazy var newNoteCommand: UIKeyCommand = {
            let command = UIKeyCommand(title: "New Note With No Passage",
                                       action: #selector(UIViewController.wolNewNoteWithoutPassage(_:)), input: "n",
                                       modifierFlags: [.command, .alternate, .shift], propertyList: self.commandID)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }()

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            installCommand()
        }

        func installCommand() {
            // A background view is a sibling of the canvas and fields, not an ancestor.
            // Their shared controller receives the key from whichever holds focus.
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
            DrawingCommandRegistry.add(self)
            controller.addKeyCommand(newNoteCommand)
        }

        func uninstallCommand() {
            commandController?.removeKeyCommand(newNoteCommand)
            commandController = nil
            DrawingCommandRegistry.remove(commandID)
        }
    }
}

/// Each registration holds its own window's model weakly. A queued handoff still
/// goes through DrawingSheet.finishBox, so a failed save leaves the page open.
@MainActor private enum DrawingCommandRegistry {
    private final class Entry {
        weak var responder: DrawingCommandFocusView.CommandResponder?
        init(_ responder: DrawingCommandFocusView.CommandResponder) { self.responder = responder }
    }
    private static var entries: [String: Entry] = [:]

    static func add(_ responder: DrawingCommandFocusView.CommandResponder) {
        entries[responder.commandID] = Entry(responder)
    }
    static func remove(_ id: String) { entries.removeValue(forKey: id) }
    static func perform(_ command: UIKeyCommand) {
        guard let id = command.propertyList as? String,
              let responder = entries[id]?.responder, responder.active,
              let window = responder.window, window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive,
              let model = responder.model, model.drawing != nil else { return }
        FeatureUse.count(.noteWay51)
        model.newNoteWithoutPassage()
    }
}

extension UIViewController {
    @objc(wolNewNoteWithoutPassage:) fileprivate func wolNewNoteWithoutPassage(_ command: UIKeyCommand) {
        DrawingCommandRegistry.perform(command)
    }
}
