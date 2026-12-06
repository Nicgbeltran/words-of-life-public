import CoreGraphics
import CoreText
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

// Photos on the handwritten page (lane page-photos, docs/lanes/page-photos.md). The author, 2026-10-29:
// "take photos and add them onto the note/access my library and add to it. Also be able to access my
// files and add."
//
// - **A photo on the page is a text box** with `photo` set (DrawingData.Text): the same box moves,
//   resizes (keeping its shape), turns, goes Front or Back, locks, copies and undoes as a text box
//   does, through the same code. Its words are empty; it draws the photo in its box instead.
// - **The bytes live once**, in `PagePhoto` (external storage, a CloudKit asset), never in the
//   drawing's JSON: each Save is a new Drawing, and a photo inside it would be copied into every
//   version. The same photo added again (same SHA-256) is the same record.
// - **Never deleted.** A photo taken off the page is a new drawing without it; the record stays,
//   since earlier versions of the page still show it.
// - Photos come in downscaled (at most 2400 px on the long side), as JPEG (PNG when they have
//   see-through parts), at most 10 MB. Files gives pictures only: a PDF handout is kept with a
//   sermon as its outline (SermonOutlines.swift).
// - The archive carries them in `page_photos` (bytes as base64), which this app's import reads back
//   before the notes; the web app's restore leaves the section alone.

/// A photo put on a handwritten page: its bytes, once, however many pages and versions show it.
@Model
final class PagePhoto {
    var uid: String = ""
    /// public.jpeg or public.png.
    var contentType: String = ""
    @Attribute(.externalStorage) var data: Data = Data()
    /// Where it came from: the file's name, or "Photo".
    @Attribute(.allowsCloudEncryption) var name: String = ""
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0
    var byteCount: Int = 0
    var sha256: String = ""
    var createdAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), contentType: String, data: Data, name: String, pixelWidth: Int, pixelHeight: Int) {
        self.uid = uid
        self.contentType = contentType
        self.data = data
        self.name = name
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteCount = data.count
        self.sha256 = SermonOutlines.sha256(data)
    }
}

enum PagePhotos {
    static let jpeg = UTType.jpeg.identifier, png = UTType.png.identifier
    /// The long side a photo is kept at, in pixels.
    static let longestSide = 2400
    static let mostBytes = SermonOutlines.mostBytes
    /// The most bytes read from a file before it is looked at (a 48 MP HEIC is about 15 MB).
    static let mostFileBytes = 80_000_000
    /// How wide a photo is put down, in the page's units (1000 fit the box), when the page has room.
    static let placedWidth = 600.0
    /// The most photos put down at once (Choose from Photos takes several).
    static let mostAtOnce = 10

    /// A photo kept, to put on the page: its record and its size in pixels (for its box's shape).
    struct Placed: Equatable {
        var uid: String
        var pixelWidth: Int
        var pixelHeight: Int
    }

    /// A photo ready to keep: its bytes and size in pixels.
    struct Prepared: Equatable {
        var data: Data
        var contentType: String
        var pixelWidth: Int
        var pixelHeight: Int
        var name: String
    }

    enum Failure: LocalizedError, Equatable {
        case unreadable(String), tooLarge(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let name): "Words of Life can’t read “\(name)” as a photo."
            case .tooLarge(let name): "“\(name)” is too large to put on the page."
            }
        }
    }

    // MARK: Preparing

    /// A photo or picture file as a photo to keep: turned upright, downscaled, as JPEG or PNG.
    static func prepare(_ data: Data, name: String) throws -> Prepared {
        guard data.count <= mostFileBytes else { throw Failure.tooLarge(name) }
        // A PDF is a handout, kept with a sermon as its outline, not a photo.
        guard let type = SermonOutlines.fileType(data), type != SermonOutlines.pdf,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw Failure.unreadable(name)
        }
        // The thumbnail call turns the photo upright (its EXIF orientation) and downscales as it decodes.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide, kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Failure.unreadable(name) }
        return try encoded(image, name: name)
    }

    /// JPEG at 0.85, or PNG when the photo has see-through parts; smaller if it's still over 10 MB.
    static func encoded(_ image: CGImage, name: String) throws -> Prepared {
        let clear = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        var current = image
        for _ in 0..<4 {
            let type = clear ? png : jpeg
            let out = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(out, type as CFString, 1, nil) else { throw Failure.unreadable(name) }
            CGImageDestinationAddImage(dest, current, clear ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw Failure.unreadable(name) }
            if out.length <= mostBytes {
                return Prepared(data: out as Data, contentType: type, pixelWidth: current.width, pixelHeight: current.height, name: name)
            }
            guard let smaller = scaled(current, by: 0.7) else { break }
            current = smaller
        }
        throw Failure.tooLarge(name)
    }

    private static func scaled(_ image: CGImage, by f: Double) -> CGImage? {
        let w = max(1, Int(Double(image.width) * f)), h = max(1, Int(Double(image.height) * f))
        guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.interpolationQuality = .high
        cg.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return cg.makeImage()
    }

    // MARK: The box on the page

    /// A photo's box for a photo `pixelWidth` × `pixelHeight`, put down in `visible` (page units) on
    /// a page `pageWidth` wide: 600 units wide or what fits, its shape kept, `offset` boxes down and
    /// right from the first so several land fanned out rather than on top of one another.
    static func box(for uid: String, pixelWidth: Int, pixelHeight: Int, visible: CGRect, pageWidth: Double, offset: Int = 0) -> DrawingData.Text {
        let ratio = Double(max(pixelHeight, 1)) / Double(max(pixelWidth, 1))
        let room = max(DrawingFormat.leastTextWidth, min(placedWidth, pageWidth - 48, visible.width - 48))
        var width = room, height = width * ratio
        let tallest = max(120, visible.height - 80)
        if height > tallest {
            height = tallest
            width = max(DrawingFormat.leastTextWidth, height / ratio)
        }
        let shift = Double(offset) * 32
        let left = min(max(0, visible.midX - width / 2 + shift), max(0, pageWidth - width))
        // Never below the tallest page there can be (`DrawingFormat.maxHeight`), or the page couldn't be saved.
        let top = max(0, min(visible.minY + 40 + shift, Double(DrawingFormat.maxHeight) - height - 1))
        var t = DrawingData.Text(x: DrawingFormat.round1(left), y: DrawingFormat.round1(top), width: DrawingFormat.round1(width),
                                 size: DrawingTexts.defaultSize, color: "ink", text: "")
        t.padding = 0
        t.height = DrawingFormat.round1(height)
        t.photo = uid
        return t
    }

    // MARK: Showing

    /// The study the photos are read from, set at launch. Each read makes its own context, so any
    /// thread can draw a page (exports and previews draw off the main thread).
    nonisolated(unsafe) static var container: ModelContainer?
    private static let cache: NSCache<NSString, Decoded> = {
        let c = NSCache<NSString, Decoded>()
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    private final class Decoded { let image: CGImage; init(_ i: CGImage) { image = i } }

    static func clearCache() { cache.removeAllObjects() }

    /// Decodes a page's photos on a worker so the first draw doesn't block the main thread.
    static func prewarm(_ uids: [String]) {
        let missing = uids.filter { pinned[$0] == nil && cache.object(forKey: $0 as NSString) == nil }
        guard !missing.isEmpty, container != nil else { return }
        Task.detached(priority: .utility) {
            for uid in missing { _ = PagePhotos.image(uid) }
        }
    }

    /// Tests' photos, kept for good ahead of the cache: a test has no store to read one back from,
    /// and NSCache drops entries whenever memory runs short, so with a release gate's simulators
    /// beside the Mac suite PhotoCropTests drew "still coming" instead (2026-11-01).
    nonisolated(unsafe) static var pinned: [String: CGImage] = [:]

    /// The photo for a uid, decoded once and kept while memory allows; nil while it hasn't come
    /// from iCloud (or isn't in this study).
    static func image(_ uid: String) -> CGImage? {
        if let held = pinned[uid] { return held }
        if let hit = cache.object(forKey: uid as NSString) { return hit.image }
        guard let container else { return nil }
        let context = ModelContext(container)
        // A photo whose file is missing beside the store draws as not here (DrawingFiles): its data would trap.
        guard !DrawingFiles.missingPhotos(in: context).contains(uid) else { return nil }
        var fd = FetchDescriptor<PagePhoto>(predicate: #Predicate { $0.uid == uid })
        fd.fetchLimit = 1
        guard let p = try? context.fetch(fd).first, !p.data.isEmpty, let image = decode(p.data) else { return nil }
        cache.setObject(Decoded(image), forKey: uid as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// A photo just kept, shown at once without reading it back (and tests' photos, with no store).
    static func remember(_ image: CGImage, for uid: String) {
        cache.setObject(Decoded(image), forKey: uid as NSString, cost: image.bytesPerRow * image.height)
    }

    /// Draws a photo into its box `b` (page units, y downwards), fitted and centred, only what its
    /// crop keeps (PhotoCrop.swift); or, while the photo hasn't come yet, a grey frame saying so.
    static func draw(_ uid: String, in b: CGRect, radius: Double, crop: [Double]? = nil, cg: CGContext, dark: Bool) {
        guard let image = image(uid) else { return drawWaiting(in: b, radius: radius, cg: cg, dark: dark) }
        let (shown, r) = PhotoCrop.layout(in: b, crop: crop, pixelWidth: image.width, pixelHeight: image.height)
        cg.saveGState()
        if let crop {
            cg.addPath(PhotoCrop.clip(in: b, crop: crop, pixelWidth: image.width, pixelHeight: image.height, radius: radius))
        } else {
            let corner = max(0, min(radius, shown.width / 2, shown.height / 2))
            cg.addPath(CGPath(roundedRect: shown, cornerWidth: corner, cornerHeight: corner, transform: nil))
        }
        // Non-zero, as Crop Photo dims it: what a loop drawn round twice goes round is kept.
        cg.clip(using: .winding)
        cg.interpolationQuality = .high
        // CGContext.draw puts the image's top at the rect's maxY; the page's y runs down, so flip.
        cg.translateBy(x: 0, y: r.maxY + r.minY)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(image, in: r)
        cg.restoreGState()
    }

    static let waitingText = "Photo coming from iCloud"

    private static func drawWaiting(in b: CGRect, radius: Double, cg: CGContext, dark: Bool) {
        let corner = max(0, min(radius, b.width / 2, b.height / 2))
        cg.saveGState()
        cg.addPath(CGPath(roundedRect: b, cornerWidth: corner, cornerHeight: corner, transform: nil))
        cg.setFillColor(dark ? CGColor(gray: 0.25, alpha: 1) : CGColor(gray: 0.92, alpha: 1))
        cg.fillPath()
        let size = min(22, max(8, b.width / 14))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: waitingText, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica Neue" as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): dark ? CGColor(gray: 0.7, alpha: 1) : CGColor(gray: 0.45, alpha: 1),
        ]))
        let w = CTLineGetTypographicBounds(line, nil, nil, nil)
        cg.textMatrix = .identity
        cg.translateBy(x: b.midX - w / 2, y: b.midY + size / 3)
        cg.scaleBy(x: 1, y: -1)
        cg.textPosition = .zero
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    /// The photos a drawing's pages show, in order, each once.
    static func uids(in d: DrawingData) -> [String] {
        var seen = Set<String>()
        return d.texts.compactMap(\.photo).filter { seen.insert($0).inserted }
    }

    // MARK: The archive (`page_photos`)

    /// The rows without their bytes, which StudyExport's worker adds as base64 (`data`), read
    /// through StudyActions.photoBytes so a missing file never traps.
    @MainActor
    static func exportRows(_ photos: [PagePhoto]) -> [[String: Any]] {
        photos.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
            ["id": $0.uid, "content_type": $0.contentType, "name": $0.name,
             "pixel_width": $0.pixelWidth, "pixel_height": $0.pixelHeight, "byte_count": $0.byteCount, "sha256": $0.sha256,
             "created_at": StudyExport.iso($0.createdAt)] as [String: Any]
        }
    }

    /// Photos by ID that aren't here; bytes that don't match their checksum, or aren't a JPEG or
    /// PNG, are left out rather than kept damaged.
    @MainActor
    static func importRows(_ rows: [[String: Any]], context: ModelContext) throws -> Int {
        var have = Set(try context.fetch(FetchDescriptor<PagePhoto>()).map(\.uid))
        var added = 0
        for r in rows {
            guard let uid = r["id"] as? String, DrawingFormat.isPhotoID(uid), !have.contains(uid), let base64 = r["data"] as? String,
                  let data = Data(base64Encoded: base64), !data.isEmpty, data.count <= mostBytes,
                  (r["sha256"] as? String).map({ $0 == SermonOutlines.sha256(data) }) ?? true,
                  let type = SermonOutlines.fileType(data), type == jpeg || type == png else { continue }
            let p = PagePhoto(uid: uid, contentType: type, data: data, name: SermonOutlines.cleanName(r["name"] as? String ?? "", fallback: "Photo"),
                              pixelWidth: (r["pixel_width"] as? NSNumber)?.intValue ?? 0, pixelHeight: (r["pixel_height"] as? NSNumber)?.intValue ?? 0)
            p.createdAt = WebImport.date(r["created_at"]) ?? .now
            context.insert(p)
            have.insert(uid)
            added += 1
        }
        return added
    }
}

extension StudyActions {
    func pagePhoto(_ uid: String) -> PagePhoto? { fetch(PagePhoto.self, #Predicate { $0.uid == uid }).first }

    /// Keeps a prepared photo (or finds the same one kept already) and returns its record.
    @discardableResult
    func keepPagePhoto(_ p: PagePhotos.Prepared) throws -> PagePhoto {
        try requireHistoryNow()

        let digest = SermonOutlines.sha256(p.data)
        if let same = fetch(PagePhoto.self, #Predicate { $0.sha256 == digest }).first { return same }
        let photo = PagePhoto(contentType: p.contentType, data: p.data, name: SermonOutlines.cleanName(p.name, fallback: "Photo"),
                              pixelWidth: p.pixelWidth, pixelHeight: p.pixelHeight)
        context.insert(photo)
        log("page-photo-added", photo.uid, photo.name)
        try context.save()
        return photo
    }
}
