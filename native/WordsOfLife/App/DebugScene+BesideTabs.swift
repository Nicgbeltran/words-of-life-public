import Foundation

#if DEBUG
/// Debug steps for the tabs beside the text (Model/BesideTabs.swift, docs/lanes/beside-tabs.md).
/// A debug copy on a scratch store saves none of them (`AppModel.keepsViewSettings`):
///   tabs=a+b+c        those tabs open beside the text, the first showing (commentary IDs,
///                     every-work, books as book:<resource>)
///   tabs-split=b      b showing beside the one showing
///   tabs-show=b       b showing where the focus is
///   tabs-unlink=b     b unlinked (stays where it is)
///   tile=bible|beside|two|below   a stock arrangement
///   tabs-share=0.45   the column's share of the reader's width, this run only
extension DebugScene {
    static func besideTabsStep(_ step: String, _ model: AppModel) async -> Bool {
        let parts = step.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }
        let value = parts[1]
        switch parts[0] {
        case "tabs":
            let ids = value.split(separator: "+").map { BesideTabs.column(for: String($0)) }
            model.besideTabs = BesideTabs(tabs: ids.map { .init(id: $0, linked: model.defaultLink($0)) }, shown: Array(ids.prefix(1)))
            model.besideOpen = true
        case "tabs-split":
            model.besideTabs.showBeside(BesideTabs.column(for: value))
            model.besideOpen = true
        case "tabs-show":
            model.selectBesideTab(BesideTabs.column(for: value))
        case "tabs-unlink":
            model.setBesideLink(BesideTabs.column(for: value), false)
        case "tile":
            if let tiling = BesideTiling(rawValue: value) { model.tile(tiling) }
        case "tabs-share":
            // The scratch run's own preferences only (AppModel.viewDefaults is the debug suite).
            if !AppModel.keepsViewSettings, let share = Double(value) { AppModel.viewDefaults.set(share, forKey: AppModel.BesideKeys.share) }
        default:
            return false
        }
        try? await Task.sleep(for: .milliseconds(300))
        return true
    }
}
#endif
