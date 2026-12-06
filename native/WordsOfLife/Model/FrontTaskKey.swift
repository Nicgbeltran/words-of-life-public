import Foundation

/// The key a `frontTask` runs on (Views/FrontTask.swift, lane speed-audit-8): its id while its page is in
/// front; while hidden, the id it last ran with, so a change doesn't run it; the id again when the page
/// comes forward, which runs it once if the id moved meanwhile. A page first built hidden runs once.
enum FrontTaskKey {
    static func key(front: Bool, id: String, ran: String?) -> String { front ? id : (ran ?? id) }
}
