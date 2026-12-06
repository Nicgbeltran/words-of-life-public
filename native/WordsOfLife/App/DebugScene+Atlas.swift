import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// Debug steps for the atlas and pictures (docs/native-plan.md decision 71), kept apart from
/// DebugScene.swift, each named `atlas-…`:
///   atlas-place=NAME    open the place of that name most named (its page: Where it was)
///   atlas-library=pictures | collection:ID | photo:ID | picture:SOURCE   open a pictures page
///                       (picture:blake-job opens the first of that collection on the chapter shown)
/// With WOL_SNAPSHOT: atlas-chapter-map.png (the chapter's places over the relief, a ring where
/// the site is in question), atlas-pictures.png (the chapter's pictures, collection by collection,
/// laid out without their scrolling rows), and on the Mac atlas-place.png (the place's page) and
/// atlas-library.png (the pictures page opened); summary lines for each.
extension DebugScene {
    static func atlasStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case let p where p.hasPrefix("atlas-place="):
            let name = String(p.dropFirst(12))
            var found: ReferenceData.Item?
            model.reference.queryPeople("SELECT id,display FROM places WHERE display=? COLLATE NOCASE OR name=? COLLATE NOCASE ORDER BY verse_count DESC LIMIT 1",
                                        [name, name]) { found = .init(kind: .place, id: $0.text(0), name: $0.text(1)) }
            model.studying = found
            return true
        case let l where l.hasPrefix("atlas-library="):
            let parts = l.dropFirst(14).split(separator: ":", maxSplits: 1).map(String.init)
            switch parts.first {
            case "pictures": model.libraryOpening = .pictures
            case "collection" where parts.count > 1: model.libraryOpening = .collection(parts[1])
            case "photo" where parts.count > 1: model.libraryOpening = .placePhoto(parts[1])
            case "picture" where parts.count > 1:
                let rows = model.openLibrary.pictures(book: model.location.book, chapter: model.location.chapter, start: 1, end: 999)
                model.libraryOpening = rows.first { $0.source == parts[1] }.map { .picture($0.id) }
            default: model.libraryOpening = .pictures
            }
            return true
        default:
            return false
        }
    }

    /// Off-screen renders and summary lines (DebugScene.run calls this with WOL_SNAPSHOT).
    static func atlasHosted(_ model: AppModel, into dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let book = model.location.book, chapter = model.location.chapter
        var lines: [String] = []
        let places = model.reference.chapterPlaces(book: book, chapter: chapter)
        lines.append("atlas: relief \(model.reference.relief().map { "\($0.width)×\($0.height)" } ?? "none"); \(places.count) places in \(book) \(chapter), "
                     + "in question: " + places.filter(\.uncertain).map(\.name).joined(separator: ", "))
        let pictures = model.openLibrary.pictures(book: book, chapter: chapter, start: 1, end: 999)
        let groups = OpenLibrary.grouped(pictures, sources: model.openLibrary.sources(kind: "pictures"))
        let photos = model.reference.chapterPhotos(book: book, chapter: chapter)
        lines.append("pictures: " + groups.map { "\($0.source.short) \($0.rows.count)" }.joined(separator: ", ") + "; place photos \(photos.count)")
        if let first = pictures.first, let p = model.openLibrary.picture(first.id) {
            lines.append("first picture: \(p.row.title) — \(p.creator), \(p.licence); \(p.refs.prefix(6).map(\.label).joined(separator: ", "))")
        }
        if let item = model.studying, item.kind == .place {
            for place in model.reference.geoPlaces(forPeoplePlace: item.id) {
                lines.append("place \(item.name) → \(place.name): " + place.candidates.map { "\($0.name) \($0.confidence) \($0.percent.map(String.init) ?? "-")%" }.joined(separator: "; "))
            }
        }
        let stamp = dir.appending(path: "atlas-summary.txt")
        try? lines.joined(separator: "\n").write(to: stamp, atomically: true, encoding: .utf8)
        func save<V: View>(_ name: String, _ view: V, width: CGFloat, height: CGFloat) {
            for dark in [false, true] {
                let framed = view.environment(model).frame(width: width, height: height, alignment: .top).clipped()
                    .background(dark ? Color.black : Color.white)
                    .environment(\.colorScheme, dark ? .dark : .light)
                let renderer = ImageRenderer(content: framed)
                renderer.scale = 2
                #if os(macOS)
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
                #else
                guard let png = renderer.uiImage?.pngData() else { continue }
                #endif
                try? png.write(to: dir.appending(path: "\(name)\(dark ? "-dark" : "").png"))
            }
        }
        if !places.isEmpty {
            save("atlas-chapter-map", VStack { AtlasMap(places: places, height: 300, label: "Places"); Spacer(minLength: 0) }.padding(), width: 560, height: 470)
        }
        if !groups.isEmpty || !photos.isEmpty {
            save("atlas-pictures", VStack(alignment: .leading, spacing: 10) {
                ForEach(groups, id: \.source.id) { g in
                    Text("\(g.source.name) \(g.rows.count)").font(.caption.weight(.semibold))
                    FlowLayout { ForEach(g.rows.prefix(8)) { Thumbnail(row: $0, height: 90) } }
                }
                if !photos.isEmpty {
                    Text("Places in \(book) \(chapter) \(photos.count)").font(.caption.weight(.semibold))
                    FlowLayout { ForEach(photos.prefix(8)) { PlacePhotoThumbnail(photo: $0, height: 90) } }
                }
                Text(OpenLibrary.picturesCredit(groups.map(\.source), photos: !photos.isEmpty, maps: nil)).font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }.padding(), width: 620, height: 1100)
        }
        #if os(macOS)
        if let item = model.studying, item.kind == .place {
            await renderHosted("atlas-place", NavigationStack { ReferencePage(item: item, close: {}) }, model: model,
                               size: CGSize(width: 620, height: 2200), into: dir)
        }
        // A library page in a real (off-screen) window, where the zoomable picture draws.
        if let page = model.libraryOpening {
            await renderHosted("atlas-library", NavigationStack { LibraryPageView(page: page, close: {}) }, model: model,
                               size: CGSize(width: 680, height: 1500), into: dir)
        }
        #endif
    }
}
#endif
