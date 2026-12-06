import Foundation

/// The Library's cover images (lane library-covers, docs/lanes/library-covers.md): each work's printed
/// cover on its cover in Show as Covers, from coverimages.sqlite3, which server/cover_images.py builds on the
/// Mac from pictures it found online (Open Library, archive.org, Wikimedia Commons) and ReferenceSync sends to
/// the iPad and iPhone. A work with no image keeps its drawn label; so do Mine (his own writing) and single
/// sermons (their titles tell them apart), while a sermon source's card shows its source's image.
///
/// The file: `images` (one JPEG at most 400 pixels tall per picture) and `covers` (every key that shows one:
/// work ids, edition ids, `from:<source>` cards → its image; a set such as the MacArthur Study Bible's
/// notes, articles and charts shares one image). Read only; never fetched from the app.
final class CoverImages: @unchecked Sendable {
    static let fileName = "coverimages.sqlite3"

    private let db: SQLiteReader?
    var isAvailable: Bool { db != nil }

    init(folder: URL = ReferenceData.folder) {
        db = SQLiteReader(folder.appending(path: Self.fileName))
    }

    /// Every key with a cover image, read now (on the catalog's worker, once per catalog build).
    func keys() -> Set<String> {
        guard let db else { return [] }
        var found = Set<String>()
        db.query("SELECT work FROM covers") { found.insert($0.text(0)) }
        return found
    }

    /// The id of the image a key shows (a hash of its bytes, so the same picture keeps its id across rebuilds
    /// and keys of one set share it); nil when the key has none.
    func imageID(_ key: String) -> Int? {
        guard let db else { return nil }
        var found: Int?
        db.query("SELECT image FROM covers WHERE work = ?", [key]) { found = $0.int(0) }
        return found
    }

    /// The image a key shows: its id and its JPEG bytes.
    func image(_ key: String) -> (id: Int, jpeg: Data)? {
        guard let db else { return nil }
        var found: (id: Int, jpeg: Data)?
        db.query("SELECT images.id, images.jpeg FROM covers JOIN images ON images.id = covers.image WHERE covers.work = ?", [key]) {
            found = ($0.int(0), $0.blob(1))
        }
        return found
    }

    /// The key a work's cover image is under: its own id, else one of its editions' (the vault's copy of a
    /// classic). Mine never has one. A single sermon's is its source card's (`from:<source>`), shown only on
    /// that card (`Catalog.foldingSermons`; `Catalog.Work.shownCoverImage`).
    static func key(for work: Catalog.Work, in keys: Set<String>) -> String? {
        guard work.kind != .mine, !keys.isEmpty else { return nil }
        if work.sermonPage != nil { return work.from.map { "from:" + $0 }.flatMap { keys.contains($0) ? $0 : nil } }
        return ([work.id] + work.aliases + work.editions.map(\.id)).first(where: keys.contains)
    }
}

/// Cover images decoded once, as `PlacePhotoCache` keeps place photos (PictureViews.swift): read and decoded
/// on a worker (ImageDecoding), by image, so a set's shared image is decoded once. The covers on screen read it
/// from here as they draw and keep nothing of their own, so `limit` bounds the memory (a 400-pixel cover is
/// about 0.4 MB decoded); past it the image used longest ago goes, never one on screen (each draw uses it).
/// A key's image is asked of the file again at each load, so a rebuilt file (add_book.py, a hint) shows its
/// new picture, never another work's.
@MainActor
enum CoverImageCache {
    private static var byKey: [String: Int] = [:]
    private static var images: [Int: PlatformImage] = [:]
    /// Image ids, the one used longest ago first.
    private static var order: [Int] = []
    static var limit = 150

    /// The image when it's been decoded already (no read): a cover scrolled back to shows it at once.
    static func cached(_ key: String) -> PlatformImage? {
        guard let id = byKey[key], let image = images[id] else { return nil }
        touch(id)
        return image
    }

    /// The key's image, read and decoded on a worker unless the image it shows now is decoded already.
    static func load(_ key: String, from covers: CoverImages) async -> PlatformImage? {
        let id = await LatestSearch.onWorker { covers.imageID(key) }
        guard let id else { byKey[key] = nil; return nil }
        if let image = images[id] { byKey[key] = id; touch(id); return image }
        let decoded = await LatestSearch.onWorker { () -> (Int, ImageDecoding.Decoded)? in
            guard let found = covers.image(key), let decoded = ImageDecoding.decode(found.jpeg) else { return nil }
            return (found.id, decoded)
        }
        guard let (found, decoded) = decoded else { return nil }
        if let image = images[found] { byKey[key] = found; touch(found); return image }
        while images.count >= limit, let oldest = order.first {
            order.removeFirst()
            images[oldest] = nil
        }
        let image = ImageDecoding.platformImage(decoded)
        images[found] = image
        order.append(found)
        byKey[key] = found
        return image
    }

    private static func touch(_ id: Int) {
        guard order.last != id, let at = order.firstIndex(of: id) else { return }
        order.remove(at: at)
        order.append(id)
    }

    #if DEBUG
    static var count: Int { images.count }
    static func reset() { images.removeAll(); byKey.removeAll(); order.removeAll() }
    #endif
}
