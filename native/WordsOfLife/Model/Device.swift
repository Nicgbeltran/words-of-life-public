import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// This install: a readable name for the history log ("on iPad"), as in the task tracker.
enum Device {
    static let name: String = {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #else
        return MainActor.assumeIsolated { UIDevice.current.model }
        #endif
    }()

    /// "Mac", "iPad", "iPhone": for "this Mac" in words (a Mac's own name is for the history log).
    static let kind: String = {
        #if os(macOS)
        return "Mac"
        #else
        return MainActor.assumeIsolated { UIDevice.current.model }
        #endif
    }()

    /// An iPhone: the app's tabs (PhoneRoot) in place of the iPad's columns, and the reader's
    /// page edge to edge (docs/lanes/iphone-shell.md).
    static let isPhone: Bool = {
        #if os(iOS)
        return MainActor.assumeIsolated { UIDevice.current.userInterfaceIdiom == .phone }
        #else
        return false
        #endif
    }()

    /// This install, for records each device keeps of its own (Continuity.swift: unfinished work,
    /// reading places): made once and kept in this device's preferences, which iCloud doesn't sync.
    /// Two iPads both called "iPad" are still two devices. Reinstalling makes a new one, so what the
    /// old install left reads as another device's (and is offered, never lost).
    static let id: String = {
        let key = "deviceID"
        if let id = UserDefaults.standard.string(forKey: key), !id.isEmpty { return id }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()

    /// A device's name as words go round it: "the iPad" for a model's name, a Mac's own name
    /// ("The author's MacBook Pro") as it is. "on \(Device.phrase(…))".
    static func phrase(_ name: String) -> String {
        if name.isEmpty { return "another device" }
        return ["iPad", "iPhone", "iPod touch", "Mac"].contains(name) ? "the \(name)" : name
    }
}
