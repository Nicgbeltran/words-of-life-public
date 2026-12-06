import CoreGraphics
import Foundation

#if DEBUG
/// Debug builds only: the `WOL_DRAWING_OPEN` step `photo` (lane page-photos, PagePhotos.swift) puts
/// a made-up photo on the page through Add Photo's own path (prepared, kept once in the study,
/// placed and chosen), so the box can be checked in a simulator with no camera or Photos.
extension DebugScene {
    @MainActor
    static func addPhotoStep(model: AppModel, controller: DrawingController) {
        let w = 1600, h = 1200
        guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        // A slide: a dark band over a light one, and a gold bar, so its place and shape show.
        cg.setFillColor(CGColor(red: 0.16, green: 0.24, blue: 0.36, alpha: 1))
        cg.fill(CGRect(x: 0, y: h / 2, width: w, height: h / 2))
        cg.setFillColor(CGColor(red: 0.93, green: 0.9, blue: 0.84, alpha: 1))
        cg.fill(CGRect(x: 0, y: 0, width: w, height: h / 2))
        cg.setFillColor(CGColor(red: 0.85, green: 0.66, blue: 0, alpha: 1))
        cg.fill(CGRect(x: w / 8, y: h / 2 - 60, width: w * 3 / 4, height: 120))
        guard let image = cg.makeImage(), let prepared = try? PagePhotos.encoded(image, name: "Debug slide") else {
            return Store.log.error("photo step: the slide couldn't be made")
        }
        var kept: PagePhoto?
        guard model.save({ kept = try model.actions.keepPagePhoto(prepared) }), let kept else {
            return Store.log.error("photo step: not kept: \(model.problem ?? "", privacy: .public)")
        }
        Store.log.notice("photo step: kept \(kept.uid, privacy: .public), surface \(controller.surface == nil ? "none" : "here", privacy: .public)")
        controller.surface?.addPhotos([.init(uid: kept.uid, pixelWidth: prepared.pixelWidth, pixelHeight: prepared.pixelHeight)])
    }
}
#endif
