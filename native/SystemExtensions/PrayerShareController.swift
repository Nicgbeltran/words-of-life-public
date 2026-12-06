import Foundation
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// No address-book/message-history access. The host supplies the explicit share selection.
#if os(iOS)
typealias PrayerShareBaseController = UIViewController
#else
typealias PrayerShareBaseController = NSViewController
#endif

final class PrayerShareController: PrayerShareBaseController {
    #if os(iOS)
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); capture() }
    #else
    override func viewDidAppear() { super.viewDidAppear(); capture() }
    #endif
    #if os(macOS)
    override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 200)) }
    #endif
    private var capturing = false
    private func capture() {
        guard !capturing else { return }; capturing = true
        Task { @MainActor in
            do {
                var selection = SharedPrayerSelection()
                let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
                for item in items {
                    selection.addText(item.attributedContentText?.string)
                    for provider in item.attachments ?? [] {
                        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                            if let value = try? await load(provider, type: UTType.url.identifier) { selection.addURLItem(value) }
                        }
                        // A provider may offer both: collect each selected representation.
                        // A failed URL representation cannot erase valid content text.
                        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                            if let value = try? await load(provider, type: UTType.plainText.identifier) { selection.addTextItem(value) }
                        }
                    }
                }
                // Nothing is written until he chooses (lane system-extensions, decision 176): Note
                // hands the words to the app as a note with No Passage Yet; Prayer Request keeps the
                // draft to review, as before.
                pending = try selection.intake()
                #if os(iOS)
                let ask = UIAlertController(title: "Save in Words of Life", message: "As a note, or as a prayer request to review?", preferredStyle: .alert)
                ask.addAction(UIAlertAction(title: "Note", style: .default) { _ in self.choose(.note) })
                ask.addAction(UIAlertAction(title: "Prayer Request", style: .default) { _ in self.choose(.prayer) })
                ask.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in self.cancel() })
                present(ask, animated: true)
                #else
                show("Save in Words of Life: as a note, or as a prayer request to review?",
                     buttons: [("Note", #selector(chooseNote)), ("Prayer Request", #selector(choosePrayer)), ("Cancel", #selector(cancelShare))])
                #endif
            } catch { refuse(error) }
        }
    }
    private enum Choice { case note, prayer }
    private var pending: SharedPrayerIntake?

    /// Writes only the chosen kind's file, then says the exact next step (share extensions can't
    /// reliably open their app; it picks the file up when it next comes forward).
    private func choose(_ choice: Choice) {
        guard let draft = pending else { return }  // already chosen: a second click does nothing
        pending = nil
        do {
            guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppIdentity.appGroup) else { throw NSError(domain: "PrayerShare", code: 2) }
            let title: String, words: String
            switch choice {
            case .note:
                try SharedNoteIntake(draft).write(in: root.appending(path: SharedNoteIntake.folderName, directoryHint: .isDirectory))
                title = "Ready for Words of Life"
                words = "It becomes a note (No passage yet) when Words of Life next opens."
            case .prayer:
                try draft.write(in: root.appending(path: "PrayerCapture", directoryHint: .isDirectory))
                title = "Draft ready for review"
                words = "Open Words of Life to review the subject and words. No prayer request has been saved."
            }
            #if os(iOS)
            let done = UIAlertController(title: title, message: words, preferredStyle: .alert)
            done.addAction(UIAlertAction(title: "Done", style: .default) { _ in self.extensionContext?.completeRequest(returningItems: nil) })
            present(done, animated: true)
            #else
            show(title + ". " + words, buttons: [("Done", #selector(finish))])
            #endif
        } catch { refuse(error) }
    }

    /// Says why it can't be shared, then closes the sheet (never silently).
    private func refuse(_ error: Error) {
        pending = nil
        let why = (error as NSError).localizedDescription
        #if os(iOS)
        let alert = UIAlertController(title: "Not saved", message: why, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Close", style: .cancel) { _ in self.extensionContext?.cancelRequest(withError: error) })
        if let shown = presentedViewController { shown.dismiss(animated: false) { self.present(alert, animated: true) } }
        else { present(alert, animated: true) }
        #else
        refusal = error
        show("Not saved: " + why, buttons: [("Close", #selector(closeRefused))])
        #endif
    }

    private func cancel() {
        pending = nil
        extensionContext?.cancelRequest(withError: NSError(domain: "PrayerShare", code: NSUserCancelledError))
    }

    #if os(macOS)
    private var refusal: Error?
    @objc private func closeRefused() { extensionContext?.cancelRequest(withError: refusal ?? NSError(domain: "PrayerShare", code: 2)) }
    @objc private func chooseNote() { choose(.note) }
    @objc private func choosePrayer() { choose(.prayer) }
    @objc private func cancelShare() { cancel() }
    @objc private func finish() { extensionContext?.completeRequest(returningItems: nil) }

    /// Fills the view already in the sheet (a new `view` assigned once it shows never appears).
    private func show(_ words: String, buttons: [(String, Selector)]) {
        let label = NSTextField(wrappingLabelWithString: words)
        let row = NSStackView(views: buttons.map { NSButton(title: $0.0, target: self, action: $0.1) })
        row.orientation = .horizontal
        let stack = NSStackView(views: [label, row]); stack.orientation = .vertical
        stack.frame = NSRect(x: 20, y: 20, width: 320, height: 160)
        view.subviews.forEach { $0.removeFromSuperview() }
        view.addSubview(stack)
    }
    #endif
    private func load(_ provider: NSItemProvider, type: String) async throws -> NSSecureCoding? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { value, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: value) }
            }
        }
    }
}
