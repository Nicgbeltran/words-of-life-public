#if DEBUG
import CoreData
import Foundation
import SwiftData
#if os(macOS)
import AppKit
#endif

/// Writes the study's record types to the public container's Development environment, once before
/// TestFlight and again after a model change (docs/testflight.md, step 2), so the author can deploy them
/// to Production in the CloudKit Console. Apple's way for SwiftData (`initializeCloudKitSchema` on a
/// Core Data container made from the same models), on a throwaway store. It writes sample records
/// and removes them, so it refuses to run anywhere but the public edition: the author's container holds
/// his study, and its sample records would reach his devices.
///
///     open -n --env WOL_INIT_CLOUDKIT_SCHEMA=1 --env WOL_STORE_DIR=<scratch folder> "<Debug WordsOfLifePublicMac build>/Words of Life.app"
///
/// On the Mac it writes only once the app is in front. CloudKit holds a background app's requests
/// as discretionary, and an app isn't in front until it has finished launching, so a write from
/// `init` never sent its zone save before Core Data's fixed 30 s (about 55 runs on 2026-12-01).
/// The app's own startup runs meanwhile, so it takes a scratch store (`WOL_STORE_DIR`, sync off).
enum CloudKitSchema {
    @MainActor static func initializeIfAsked() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["WOL_INIT_CLOUDKIT_SCHEMA"] == "1" else { return }
        guard StudyBible.isPublicEdition, Store.containerID.hasSuffix(".Public") else {
            Store.log.error("WOL_INIT_CLOUDKIT_SCHEMA refused: only the public edition, never the author's container")
            exit(2)
        }
        #if os(macOS)
        guard environment["WOL_STORE_DIR"]?.isEmpty == false else {
            finish("CloudKit schema not written: give the run a scratch WOL_STORE_DIR (the app starts up while it waits to be in front)", code: 2)
        }
        Task { @MainActor in
            var waited = 0
            while !NSApplication.shared.isActive, waited < 240 {
                try? await Task.sleep(for: .milliseconds(500))
                waited += 1
            }
            guard NSApplication.shared.isActive else {
                finish("CloudKit schema not written: the app never came to the front (open it without -g or -j, on the unlocked Mac)", code: 1)
            }
            DispatchQueue.global(qos: .userInitiated).async { write() }
        }
        #else
        write()
        #endif
    }

    private static func finish(_ message: String, code: Int32) -> Never {
        if code == 0 { Store.log.notice("\(message, privacy: .public)") } else { Store.log.error("\(message, privacy: .public)") }
        print(message)
        try? message.write(to: Store.folder.appending(path: "cloudkit-schema.txt"), atomically: true, encoding: .utf8)
        exit(code)
    }

    private static func write() -> Never {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-schema-\(UUID().uuidString)", directoryHint: .isDirectory)
        let message: String
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try autoreleasepool {
                guard let model = NSManagedObjectModel.makeManagedObjectModel(for: StudySchema.models) else {
                    throw CocoaError(.featureUnsupported)
                }
                let description = NSPersistentStoreDescription(url: folder.appending(path: "Schema.store"))
                description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: Store.containerID)
                description.shouldAddStoreAsynchronously = false
                let container = NSPersistentCloudKitContainer(name: "Study", managedObjectModel: model)
                container.persistentStoreDescriptions = [description]
                var loadError: Error?
                container.loadPersistentStores { _, error in loadError = error }
                if let loadError { throw loadError }
                try container.initializeCloudKitSchema(options: [])
                for store in container.persistentStoreCoordinator.persistentStores {
                    try container.persistentStoreCoordinator.remove(store)
                }
            }
            message = "CloudKit schema written to \(Store.containerID) (Development): \(StudySchema.models.count) models"
        } catch {
            // The reason underneath ("a 30s wait failed", a CKError) is in the error's userInfo.
            try? FileManager.default.removeItem(at: folder)
            finish("CloudKit schema not written: \(error.localizedDescription) \((error as NSError).userInfo)", code: 1)
        }
        finish(message, code: 0)
    }
}
#endif
