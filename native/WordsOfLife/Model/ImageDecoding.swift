import CoreGraphics
import Foundation
import ImageIO
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A picture's bytes decoded where they're asked for, off the main thread (lane speed-audit, fixes
/// 7 and 12): `PlatformImage(data:)` keeps the bytes and decodes them on the main thread the first
/// time the picture is drawn, so a 300 KB woodcut or a scanned page in the vault froze the page
/// while it decoded. ImageIO decodes on a worker into a CGImage, which the main thread wraps.
enum ImageDecoding {
    /// A decoded picture, handed from a worker to the main actor (CGImage is immutable).
    struct Decoded: @unchecked Sendable {
        let image: CGImage
        /// The picture's size in points, from its DPI where it has one (as `NSImage(data:)` sizes it).
        let points: CGSize
    }

    /// The first frame, decoded now (not when first drawn).
    static func decode(_ data: Data) -> Decoded? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        var points = CGSize(width: image.width, height: image.height)
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let dpiWidth = properties[kCGImagePropertyDPIWidth] as? Double, let dpiHeight = properties[kCGImagePropertyDPIHeight] as? Double,
           dpiWidth > 0, dpiHeight > 0 {
            points = CGSize(width: Double(image.width) * 72 / dpiWidth, height: Double(image.height) * 72 / dpiHeight)
        }
        return Decoded(image: image, points: points)
    }

    /// The platform's image around the decoded frame, for `Image(platform:)`.
    @MainActor static func platformImage(_ decoded: Decoded) -> PlatformImage {
        #if os(macOS)
        NSImage(cgImage: decoded.image, size: decoded.points)
        #else
        UIImage(cgImage: decoded.image)
        #endif
    }
}
