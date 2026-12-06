import Foundation

#if DEBUG
extension DebugScene {
    static func parkedStudyStep(_ step: String, _ model: AppModel) -> Bool {
        guard step == "guide-query-fixture" else { return false }
        guard Store.isScratch, ProcessInfo.processInfo.environment["WOL_GUIDE_QUERY_FIXTURE"] == "1" else { return true }
        do {
            for suffix in ["first", "common", "second"] {
                let uid = "qa-guide-" + suffix
                if model.actions.note(uid) == nil {
                    _ = try model.actions.newNote(.noPassage(uid), body: "Synthetic guide item " + suffix, title: suffix)
                }
            }
            model.changed()
        } catch { model.report(error) }
        return true
    }
}
#endif
