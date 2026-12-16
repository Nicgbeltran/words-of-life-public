#if os(macOS) && (SYNC_NOW_TESTS || (CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)))
import CloudKit
import Foundation
import ObjectiveC

/// Makes this process's CloudKit requests "non-discretionary", so macOS
/// sends them now instead of when it judges the Mac idle enough.
///
/// Core Data's mirroring leaves each operation's network behaviour at
/// CloudKit's default, "discretionary when backgrounded" (logged as
/// `discretionary=Infers Disc`). While the app isn't in front,
/// nsurlsessiond then marks every request discretionary and dasd holds it
/// back while the Mac is busy: on 2026-12-13 one fetch here took 93 s in the
/// background and 0.3 s in front (the task tracker found it on 2026-12-01; this is its
/// file). SwiftData gives no way to reach Core Data's operation
/// configuration, so this sets CloudKit's own (private) setting on every
/// configuration made in the process: `discretionaryNetworkBehavior`, where
/// 0 is non-discretionary. If a macOS update renames or retypes it, nothing
/// is changed and sync behaves as before (`install` returns false).
///
/// A private setting, so it is compiled into the author's Mac edition only, and
/// into a Debug build of the public one to be timed there, away from his
/// study's container; never into a build sent to TestFlight (lane sync-now).
enum SyncPriority {
    private static let setterName = "setDiscretionaryNetworkBehavior:"
    private static let nonDiscretionary: UInt = 0
    nonisolated(unsafe) private(set) static var installed = false

    /// Before the store opens. A debug copy run with `WOL_SYNC_DISCRETIONARY=1` is left as macOS has it, to compare.
    static func installAtLaunch(environment: [String: String] = ProcessInfo.processInfo.environment) {
        #if DEBUG
        if environment["WOL_SYNC_DISCRETIONARY"] == "1" { return }
        #endif
        if !install() { Store.log.error("iCloud requests stay discretionary: CloudKit's setting wasn't found") }
    }

    /// Once per process.
    @discardableResult
    static func install() -> Bool {
        if installed { return true }
        // Loads CloudKit's classes; NSClassFromString alone finds nothing
        // until something has used the framework.
        _ = CKOperation.Configuration.self
        let initSelector = #selector(NSObject.init)
        let setterSelector = NSSelectorFromString(setterName)
        guard let cls = NSClassFromString("CKOperationConfiguration"),
              let setter = class_getInstanceMethod(cls, setterSelector),
              let setterTypes = method_getTypeEncoding(setter),
              String(cString: setterTypes).hasPrefix("v"), String(cString: setterTypes).contains("Q"),
              let initMethod = class_getInstanceMethod(cls, initSelector),
              let initTypes = method_getTypeEncoding(initMethod),
              let initIMP = class_getMethodImplementation(cls, initSelector),
              let setterIMP = class_getMethodImplementation(cls, setterSelector) else { return false }

        typealias Setter = @convention(c) (AnyObject, Selector, UInt) -> Void
        typealias Init = @convention(c) (AnyObject, Selector) -> AnyObject?
        let originalSetter = unsafeBitCast(setterIMP, to: Setter.self)
        let originalInit = unsafeBitCast(initIMP, to: Init.self)

        // Whatever is asked for, store non-discretionary.
        let newSetter: @convention(block) (AnyObject, UInt) -> Void = { object, _ in
            originalSetter(object, setterSelector, nonDiscretionary)
        }
        // A configuration nobody sets starts non-discretionary too.
        let newInit: @convention(block) (AnyObject) -> AnyObject? = { object in
            let made = originalInit(object, initSelector)
            if let made { originalSetter(made, setterSelector, nonDiscretionary) }
            return made
        }
        // Only on CKOperationConfiguration itself: when it inherits init,
        // add its own, never replace NSObject's.
        replace(cls, initSelector, imp_implementationWithBlock(newInit), initTypes)
        replace(cls, setterSelector, imp_implementationWithBlock(newSetter), setterTypes)
        installed = true
        return true
    }

    private static func replace(_ cls: AnyClass, _ selector: Selector, _ imp: IMP, _ types: UnsafePointer<CChar>) {
        if !class_addMethod(cls, selector, imp, types), let own = class_getInstanceMethod(cls, selector) {
            method_setImplementation(own, imp)
        }
    }

    /// What a configuration made now would ask for (0 non-discretionary,
    /// 1 discretionary when backgrounded, 2 discretionary), nil if unknown.
    static func currentBehavior() -> UInt? {
        let configuration = CKOperation.Configuration()
        return (configuration.value(forKey: "discretionaryNetworkBehavior") as? NSNumber)?.uintValue
    }
}
#endif
