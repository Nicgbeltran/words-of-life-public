import Foundation
import Observation
import UserNotifications
import SwiftData

@MainActor protocol PrayerReminderNotificationClient: AnyObject {
    func authorized() async -> Bool
    func requestPermission() async throws -> Bool
    func pending() async -> [PrayerReminders.Delivery]
    func remove(_ ids: [String])
    func removeDelivered() async
    func add(_ delivery: PrayerReminders.Delivery) async throws
}

@MainActor final class PrayerReminderNotifications: NSObject, PrayerReminderNotificationClient, UNUserNotificationCenterDelegate {
    // StudyPulse also exists in scratch models and hostless XCTest processes. Construction
    // must not open UserNotifications, which requires an application bundle. The guarded
    // production watcher (or an explicit notification operation) opens it on first use.
    private lazy var center = UNUserNotificationCenter.current()
    var openPrayer: ((String) -> Void)?
    func installDelegate() { center.delegate = self }
    func authorized() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        #if os(iOS)
        if status == .ephemeral { return true }
        #endif
        return status == .authorized || status == .provisional
    }
    func requestPermission() async throws -> Bool { try await center.requestAuthorization(options: [.alert]) }
    func pending() async -> [PrayerReminders.Delivery] {
        await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(PrayerReminders.prefix) }.map { request in
            let trigger = request.trigger as? UNCalendarNotificationTrigger
            return PrayerReminders.Delivery(id: request.identifier, fireDate: trigger?.nextTriggerDate() ?? .distantPast,
                                           timeZoneID: trigger?.dateComponents.timeZone?.identifier ?? "")
        }
    }
    func remove(_ ids: [String]) { center.removePendingNotificationRequests(withIdentifiers: ids.filter { $0.hasPrefix(PrayerReminders.prefix) }) }
    func removeDelivered() async {
        let ids = await center.deliveredNotifications().map { $0.request.identifier }.filter { $0.hasPrefix(PrayerReminders.prefix) }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
    func add(_ delivery: PrayerReminders.Delivery) async throws {
        try await center.add(Self.request(delivery))
    }
    static func request(_ delivery: PrayerReminders.Delivery) throws -> UNNotificationRequest {
        guard let calendar = PrayerReminders.calendar(delivery.timeZoneID) else { throw StudyActions.Problem.message("Choose the shared prayer time zone") }
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: delivery.fireDate)
        components.calendar = calendar; components.timeZone = calendar.timeZone
        let content = UNMutableNotificationContent()
        content.title = PrayerReminders.notificationTitle; content.body = PrayerReminders.notificationBody
        content.interruptionLevel = .passive
        // No sound, badge, source UID, names, writing, counts or action claiming prayer.
        return UNNotificationRequest(identifier: delivery.id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.identifier.hasPrefix(PrayerReminders.prefix) ? [.banner, .list] : [])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.identifier.hasPrefix(PrayerReminders.prefix), response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let day = String(response.notification.request.identifier.dropFirst(PrayerReminders.prefix.count))
            if PrayerDealer.date(day) != nil { Task { @MainActor [weak self] in self?.openPrayer?(day) } }
        }
        completionHandler()
    }
}

/// Window membership is explicit: the app retains its first model even after its window
/// closes. Weak models alone cannot distinguish a live scene from that closed window.
@MainActor final class PrayerReminderWindowRouter<Target: AnyObject> {
    private struct Window {
        var id: UUID
        weak var target: Target?
        var activate: () -> Void
    }
    private var windows: [Window] = []
    private var createWindow: (() -> Void)?
    private var creatingWindow = false
    private var pendingDay: String?
    private let present: (Target, String) -> Void
    init(present: @escaping (Target, String) -> Void) { self.present = present }

    func register(id: UUID, target: Target, activate: @escaping () -> Void, create: @escaping () -> Void) {
        windows.removeAll { $0.target == nil }
        if let index = windows.firstIndex(where: { $0.id == id }) {
            windows[index] = Window(id: id, target: target, activate: activate)
        } else { windows.append(Window(id: id, target: target, activate: activate)) }
        createWindow = create; creatingWindow = false
        if pendingDay != nil {
            // A hosting view can register while SwiftUI is updating. Present the queued
            // digest on the next actor turn, after that update has finished.
            Task { [weak self] in
                guard let self, let day = self.pendingDay else { return }
                self.open(on: day)
            }
        }
    }
    func unregister(_ id: UUID) { windows.removeAll { $0.id == id || $0.target == nil } }
    func active(_ id: UUID) {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return }
        windows.append(windows.remove(at: index))
    }
    func open(on day: String) {
        guard PrayerDealer.date(day) != nil else { return }
        windows.removeAll { $0.target == nil }
        if let window = windows.last, let target = window.target {
            pendingDay = nil
            present(target, day); window.activate()
        } else {
            // Cold launch may deliver the response before a scene appears. Keep the route
            // until registration; when all windows have closed, ask WindowGroup for a new one.
            pendingDay = day
            if !creatingWindow, let createWindow { creatingWindow = true; createWindow() }
        }
    }
}

/// One worker per study shared by all windows. A later disable/owner change always wins
/// over an add already awaiting the system. Only this app's reminder namespace is removed.
@MainActor @Observable final class PrayerReminderScheduler {
    private(set) var problem: String?
    private(set) var scheduled = 0
    private(set) var preview: [PrayerReminders.Digest] = []
    @ObservationIgnored let client: PrayerReminderNotificationClient
    @ObservationIgnored private var desired: [PrayerReminders.Delivery] = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored let plans = PrayerReminderPlanCache()
    @ObservationIgnored let windows = PrayerReminderWindowRouter<AppModel> { model, day in
        model.showPrayer(); model.prayerReminderDigest = PrayerReminderDigestRoute(on: day)
    }
    private(set) var inputGeneration = 0
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshRequest: (() -> Void)?
    init(client: PrayerReminderNotificationClient? = nil) { self.client = client ?? PrayerReminderNotifications() }

    func watch(model: AppModel) {
        guard timer == nil else { return }
        if let system = client as? PrayerReminderNotifications {
            system.openPrayer = { [weak self] day in self?.windows.open(on: day) }
            system.installDelegate()
        }
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self, weak model] note in
            MainActor.assumeIsolated {
                guard let self, let model, let context = note.object as? ModelContext,
                      context.container === model.context.container,
                      self.saved(entities: PrayerInvalidation.entities(in: note)) else { return }
                model.refreshPrayerReminders()
            }
        }
        let scheduled = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak model] _ in
            Task { @MainActor [weak model] in model?.refreshPrayerReminders() }
        }
        scheduled.tolerance = 15
        timer = scheduled
        model.refreshPrayerReminders()
    }
    deinit { timer?.invalidate(); if let observer { NotificationCenter.default.removeObserver(observer) } }

    /// Save metadata covers every context in the study. An unrelated history/bookmark save
    /// reuses inputs; absent metadata conservatively invalidates them. Sync uses prayerRevision.
    @discardableResult func saved(entities: Set<String>?) -> Bool {
        guard PrayerInvalidation.affectsPrayer(entities) else { return false }
        inputGeneration += 1
        return true
    }
    func inputRevision(_ prayerRevision: Int) -> String { String(prayerRevision) + "/" + String(inputGeneration) }
    func requestRefresh(revision: Int, deviceID: String, now: Date, read: @escaping () throws -> PrayerReminders.Input) {
        let key = inputRevision(revision)
        refreshRequest = { [weak self] in
            guard let self else { return }
            do {
                try self.plans.load(revision: key, read: read)
                self.apply(self.plans.plan(deviceID: deviceID, now: now))
            } catch { self.apply([], failure: error.localizedDescription) }
        }
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            // Coalesce a transaction's save notice, changed() and all window refreshes.
            try? await Task.sleep(for: .milliseconds(25))
            guard !Task.isCancelled, let self else { return }
            let refresh = self.refreshRequest
            self.refreshRequest = nil; self.refreshTask = nil
            refresh?()
        }
    }
    func refresh(input: PrayerReminders.Input?, deviceID: String, now: Date, failure: String? = nil) {
        // Explicit supplied inputs supersede any deferred lifecycle request.
        refreshTask?.cancel(); refreshTask = nil; refreshRequest = nil
        apply(input.map { PrayerReminders.plan($0, deviceID: deviceID, now: now) } ?? [], failure: failure)
    }
    private func apply(_ digests: [PrayerReminders.Digest], failure: String? = nil) {
        problem = failure
        if preview != digests { preview = digests }
        desired = digests.map(\.delivery); generation += 1
        if worker == nil { worker = Task { await reconcile() } }
    }
    func waitForReconciliation() async {
        while refreshTask != nil || worker != nil {
            await refreshTask?.value
            await worker?.value
        }
    }
    private func reconcile() async {
        defer { worker = nil }
        while true {
            let stamp = generation, wanted = desired
            let allowed = await client.authorized()
            if stamp != generation { continue }
            let have = await client.pending()
            if stamp != generation { continue }
            let next = allowed ? wanted : []
            let ids = Set(next.map(\.id))
            client.remove(have.map(\.id).filter { !ids.contains($0) })
            if next.isEmpty { await client.removeDelivered() }
            if stamp != generation { continue }
            scheduled = 0
            do {
                for delivery in next {
                    if !have.contains(delivery) { try await client.add(delivery) }
                    if stamp != generation { break }
                    scheduled += 1
                }
                if stamp != generation { continue }
                if !allowed && !wanted.isEmpty { problem = "Notifications are off for Words of Life in this device’s system settings. Allow them there, then Retry." }
            } catch {
                if stamp != generation { continue }
                // A partial digest queue is not a successful installation. Retry is explicit
                // in settings and automatic on the next lifecycle refresh.
                client.remove(next.map(\.id)); scheduled = 0
                problem = "Couldn’t schedule quiet reminders. Retry. " + error.localizedDescription
            }
            return
        }
    }
}

extension AppModel {
    func watchPrayerReminders() {
        guard keepsArchive && Self.keepsViewSettings else { return }
        pulse.prayerReminders.watch(model: self)
    }
    func refreshPrayerReminders(at now: Date = .now) {
        guard keepsArchive && Self.keepsViewSettings else { return }
        let container = context.container
        pulse.prayerReminders.requestRefresh(revision: pulse.prayerRevision, deviceID: Device.id, now: now) {
            // Never let a notification refresh save or read another window's unsaved draft.
            try StudyActions(context: ModelContext(container)).prayerReminderInput()
        }
    }
}
