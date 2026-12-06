import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A real hosting window registers its own model, rather than assuming the app's first
/// model still has a scene. This view measures nothing and changes no study or preferences.
struct PrayerReminderWindow: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var phase
    @State private var id = UUID()

    func body(content: Content) -> some View {
        let place = model.windowPlace
        content.background {
            if model.keepsArchive && AppModel.keepsViewSettings {
                PrayerReminderWindowHost(id: id, model: model, router: model.pulse.prayerReminders.windows,
                                         create: { openWindow(value: place) })
                    .frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onChange(of: phase) { _, phase in
            if phase == .active { model.pulse.prayerReminders.windows.active(id) }
        }
        .onDisappear { model.pulse.prayerReminders.windows.unregister(id) }
    }
}

#if os(macOS)
private struct PrayerReminderWindowHost: NSViewRepresentable {
    var id: UUID
    var model: AppModel
    var router: PrayerReminderWindowRouter<AppModel>
    var create: () -> Void
    func makeNSView(context: Context) -> Host { Host(id: id) }
    func updateNSView(_ view: Host, context: Context) {
        view.model = model; view.router = router; view.create = create; view.register()
    }
    static func dismantleNSView(_ view: Host, coordinator: ()) { view.unregister() }
    final class Host: NSView {
        let id: UUID
        weak var model: AppModel?
        weak var router: PrayerReminderWindowRouter<AppModel>?
        var create: (() -> Void)?
        private var observer: NSObjectProtocol?
        init(id: UUID) { self.id = id; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); register() }
        func register() {
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
            guard let window, let model, let router, let create else { self.router?.unregister(id); return }
            router.register(id: id, target: model, activate: { [weak window] in
                window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            }, create: create)
            if window.isKeyWindow { router.active(id) }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { self.router?.active(self.id) } }
            }
        }
        func unregister() {
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
            router?.unregister(id)
        }
    }
}
#else
private struct PrayerReminderWindowHost: UIViewRepresentable {
    var id: UUID
    var model: AppModel
    var router: PrayerReminderWindowRouter<AppModel>
    var create: () -> Void
    func makeUIView(context: Context) -> Host { Host(id: id) }
    func updateUIView(_ view: Host, context: Context) {
        view.model = model; view.router = router; view.create = create; view.register()
    }
    static func dismantleUIView(_ view: Host, coordinator: ()) { view.router?.unregister(view.id) }
    final class Host: UIView {
        let id: UUID
        weak var model: AppModel?
        weak var router: PrayerReminderWindowRouter<AppModel>?
        var create: (() -> Void)?
        init(id: UUID) { self.id = id; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func didMoveToWindow() { super.didMoveToWindow(); register() }
        func register() {
            guard let window, let model, let router, let create else { router?.unregister(id); return }
            router.register(id: id, target: model, activate: { [weak window] in
                guard let scene = window?.windowScene, scene.activationState != .foregroundActive else { return }
                UIApplication.shared.requestSceneSessionActivation(scene.session, userActivity: nil, options: nil, errorHandler: nil)
            }, create: create)
            if window.isKeyWindow { router.active(id) }
        }
    }
}
#endif
