import SwiftUI

/// Crop Photo (lane photo-crop, PhotoCrop.swift): GoodNotes' crop for a photo on the page, from the
/// Object Menu's Crop. The whole photo, with Rectangle (a frame with corner handles: drag a corner to
/// size it, inside to move it) or Freehand (draw round what to keep; lifting closes the loop). Each
/// kind keeps its own shape while the sheet is open; Crop applies the kind showing, Reset goes back
/// to the whole photo, Cancel (or swiping the sheet down) changes nothing. A finger always draws
/// here, whatever Draw with Finger says: this is the sheet, not the page.
struct PhotoCropSheet: View {
    let job: PhotoCrop.Job
    /// Crop pressed: the crop (nil: the whole photo again).
    let crop: ([Double]?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var kind: PhotoCrop.Kind
    /// Rectangle's frame and Freehand's loop, 0–1 across and down the photo.
    @State private var frame: CGRect
    @State private var loop: [CGPoint]
    @State private var drag: Drag?
    private let image: CGImage?

    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let least = PhotoCrop.leastFrame

    private enum Drag {
        case corner(fixed: CGPoint), move(from: CGRect, at: CGPoint), new(at: CGPoint, before: CGRect), loop(before: [CGPoint])
    }

    init(job: PhotoCrop.Job, crop: @escaping ([Double]?) -> Void) {
        self.job = job
        self.crop = crop
        image = job.box.photo.flatMap(PagePhotos.image)
        let now = job.box.crop
        _kind = State(initialValue: now.map(PhotoCrop.kind) ?? .rectangle)
        _frame = State(initialValue: now.map(PhotoCrop.bounds) ?? Self.whole)
        _loop = State(initialValue: now.flatMap { PhotoCrop.isRectangle($0) ? nil : PhotoCrop.points($0) } ?? [])
    }

    /// What Crop would apply: `.some(nil)` takes the crop off (the frame round the whole photo); nil
    /// while there's nothing it can apply (Freehand with no loop that keeps anything, a frame too
    /// small, or a box that couldn't fit the page: PhotoCrop.cropped).
    private var result: [Double]?? {
        let crop: [Double]?
        switch kind {
        case .rectangle:
            if frame == Self.whole { crop = nil } else if let r = PhotoCrop.rectangle(frame) { crop = r } else { return nil }
        case .freehand:
            guard let f = PhotoCrop.freehand(loop) else { return nil }
            crop = f
        }
        guard let image, PhotoCrop.cropped(job.box, to: crop, pixelWidth: image.width, pixelHeight: image.height, pageWidth: job.pageWidth) != nil else { return nil }
        return .some(crop)
    }

    private var changed: Bool { frame != Self.whole || !loop.isEmpty }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                photo
                HStack(spacing: 12) {
                    Picker("Crop shape", selection: $kind) {
                        ForEach(PhotoCrop.Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 280)
                    .accessibilityIdentifier("cropKind")
                    if changed {
                        Button("Reset") {
                            frame = Self.whole
                            loop = []
                            kind = .rectangle
                        }
                        .accessibilityIdentifier("cropReset")
                    }
                }
                Text(kind == .freehand && result == nil ? "Draw round what to keep." : " ")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16)
            .navigationTitle("Crop Photo")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("cropCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Crop") {
                        guard let result else { return }
                        crop(result)
                        dismiss()
                    }
                    .tint(Theme.accent)
                    .disabled(result == nil)
                    .accessibilityIdentifier("cropDone")
                }
            }
        }
        .sheetSize(minWidth: 560, minHeight: 600)
        #if os(iOS)
        // A page-sized sheet on the iPad (the box may stand beside the app); the iPhone's fills it.
        .presentationSizing(.page)
        #endif
    }

    // MARK: The photo and its shape

    private var photo: some View {
        GeometryReader { geo in
            let fit = fitted(in: geo.size)
            ZStack(alignment: .topLeading) {
                if let image {
                    Image(decorative: image, scale: 1).resizable().frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                } else {
                    Text(PagePhotos.waitingText).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                shape(in: fit)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { dragged($0, in: fit) }.onEnded { _ in ended() })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind == .rectangle ? "Photo, with the crop's frame" : "Photo: draw round what to keep")
            .accessibilityIdentifier("cropPhotoArea")
        }
    }

    /// The photo fitted and centred in the room it has.
    private func fitted(in room: CGSize) -> CGRect {
        let w = Double(image?.width ?? 4), h = Double(image?.height ?? 3)
        let scale = min(room.width / w, room.height / h)
        return CGRect(x: (room.width - w * scale) / 2, y: (room.height - h * scale) / 2, width: w * scale, height: h * scale)
    }

    private func onScreen(_ p: CGPoint, _ fit: CGRect) -> CGPoint { CGPoint(x: fit.minX + p.x * fit.width, y: fit.minY + p.y * fit.height) }

    @ViewBuilder private func shape(in fit: CGRect) -> some View {
        switch kind {
        case .rectangle:
            let r = CGRect(origin: onScreen(frame.origin, fit), size: CGSize(width: frame.width * fit.width, height: frame.height * fit.height))
            Path { $0.addRect(fit); $0.addRect(r) }.fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
            Path { $0.addRect(r) }.stroke(Color.white, lineWidth: 2)
            ForEach(0..<4, id: \.self) { i in
                let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)][i]
                Circle().fill(Color.white).overlay(Circle().stroke(Color.black.opacity(0.35)))
                    .frame(width: 16, height: 16).position(c)
            }
        case .freehand:
            let points = loop.map { onScreen($0, fit) }
            let open = { if case .loop = drag { return true } else { return false } }()
            if points.count > 2, !open {
                // The outside dimmed: the loop punched out by the non-zero rule, as the page clips it.
                ZStack {
                    Path { $0.addRect(fit) }.fill(Color.black.opacity(0.5))
                    Path { p in p.addLines(points); p.closeSubpath() }.fill(Color.black, style: FillStyle(eoFill: false)).blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            if points.count > 1 {
                Path { p in p.addLines(points); if !open { p.closeSubpath() } }
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: open ? [6, 4] : []))
            }
        }
    }

    // MARK: Dragging

    private func dragged(_ g: DragGesture.Value, in fit: CGRect) {
        guard fit.width > 0, fit.height > 0 else { return }
        let n = CGPoint(x: min(1, max(0, (g.location.x - fit.minX) / fit.width)), y: min(1, max(0, (g.location.y - fit.minY) / fit.height)))
        if drag == nil {
            let s = CGPoint(x: min(1, max(0, (g.startLocation.x - fit.minX) / fit.width)), y: min(1, max(0, (g.startLocation.y - fit.minY) / fit.height)))
            drag = started(at: s, screen: g.startLocation, fit: fit)
            if case .loop = drag { loop = [s] }
        }
        switch drag {
        case .corner(let fixed)?:
            frame = PhotoCrop.frame(fixed, n)
        case .move(let from, let at)?:
            var r = from.offsetBy(dx: n.x - at.x, dy: n.y - at.y)
            r.origin.x = min(max(0, r.minX), 1 - r.width)
            r.origin.y = min(max(0, r.minY), 1 - r.height)
            frame = r
        case .new(let at, _)?:
            frame = PhotoCrop.frame(at, n)
        case .loop?:
            if let last = loop.last, hypot(n.x - last.x, n.y - last.y) > 0.002 { loop.append(n) }
        case nil:
            break
        }
    }

    /// What a drag starting here does: Rectangle's corner (the one under the finger, within 28
    /// points), its inside (move), or a new frame from here; Freehand always a new loop.
    private func started(at s: CGPoint, screen: CGPoint, fit: CGRect) -> Drag {
        if kind == .freehand { return .loop(before: loop) }
        let corners = [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                       CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)]
        if let i = corners.indices.min(by: { hypot(onScreen(corners[$0], fit).x - screen.x, onScreen(corners[$0], fit).y - screen.y)
                                              < hypot(onScreen(corners[$1], fit).x - screen.x, onScreen(corners[$1], fit).y - screen.y) }),
           hypot(onScreen(corners[i], fit).x - screen.x, onScreen(corners[i], fit).y - screen.y) <= 28 {
            return .corner(fixed: corners[(i + 2) % 4])
        }
        if frame.contains(s) { return .move(from: frame, at: s) }
        return .new(at: s, before: frame)
    }

    private func ended() {
        switch drag {
        case .new(_, let before)?:
            // A tap, or a frame too small to keep: the frame as it was.
            if frame.width < Self.least * 1.5 || frame.height < Self.least * 1.5 { frame = before }
        case .loop(let before)?:
            // A loop that keeps nothing (a line, a dot): the loop as it was.
            if PhotoCrop.freehand(loop) == nil { loop = before }
        default:
            break
        }
        drag = nil
    }

}
