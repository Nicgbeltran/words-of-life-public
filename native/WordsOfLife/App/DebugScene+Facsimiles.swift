import Foundation
import SwiftUI

#if DEBUG
/// Debug steps for the scanned books and the WEB recording (decision 69), kept apart from DebugScene.swift:
///   facsimile=ID[@WHERE]  open a scan (moulton-milligan, trench-synonyms, gesenius-kautzsch-cowley,
///                         charles-pseudepigrapha, strong-theology-1) at a Greek word (G3056), a § (§52),
///                         a work and chapter (1 Enoch 6) or a printed page (213); facsimile=list the shelf
///   listen=BOOK CHAPTER   the player under the chapter, loaded on that chapter (not playing)
/// With WOL_SNAPSHOT on the Mac: facsimile.png (the scan's sheet, its PDF page drawn) and summary lines.
extension DebugScene {
    static func facsimileStep(_ step: String, _ model: AppModel) async -> Bool {
        if step.hasPrefix("facsimile=") {
            let value = String(step.dropFirst("facsimile=".count))
            let parts = value.split(separator: "@", maxSplits: 1).map(String.init)
            if parts[0] == "list" {
                model.facsimileOpening = FacsimileTarget()
                return true
            }
            let facsimiles = Facsimiles.shared
            var page: Int?
            if parts.count > 1 {
                let where_ = parts[1]
                if where_.hasPrefix("G") || where_.hasPrefix("g") {
                    page = facsimiles.places(strong: where_.uppercased()).first { $0.facsimile == parts[0] }?.page
                } else {
                    page = facsimiles.find(parts[0], where_)?.page
                }
            }
            model.facsimileOpening = FacsimileTarget(facsimile: parts[0], page: page)
            found.append("facsimile \(value): page \(page.map { String($0) } ?? "–") (\(page.map { facsimiles.label(parts[0], page: $0) } ?? ""))")
            return true
        }
        if step.hasPrefix("listen=") {
            let words = step.dropFirst("listen=".count).split(separator: " ")
            guard let chapter = words.last.flatMap({ Int($0) }) else { return true }
            let book = words.dropLast().joined(separator: " ")
            model.location = .init(book: book, chapter: chapter)
            model.listening = true
            await AudioPlayer.shared.open(book: book, chapter: chapter, play: false)
            let player = AudioPlayer.shared
            found.append("listen \(book) \(chapter): \(player.current?.label ?? "nothing") from \(player.folder.path), "
                         + "\(player.problem ?? "loaded"), \(ChapterAudio.time(player.duration))")
            return true
        }
        return false
    }

    /// Renders that need a window (macOS): the scan's sheet, which the window's render doesn't draw.
    static func facsimileHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        if let target = model.facsimileOpening {
            await renderHosted("facsimile", FacsimileSheet(target: target), model: model, size: CGSize(width: 1240, height: 900), into: dir)
        }
        #endif
    }
}
#endif
