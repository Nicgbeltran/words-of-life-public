import CoreGraphics
import SwiftUI

// The background's texture (lane Binding, part B2; docs/lanes/binding.md): Parchment and Old paper
// are paper, not a flat colour. The author, 2026-10-19: "I DO NOT LIKE THE TILES AS THE BACKGROUND. TRY
// SOMETHING ELSE OUT LIKE parchment, old, plain". The texture is drawn once per background and
// scheme, in code (no image ships): the background's colour, soft lighter and darker clouds, a few
// faint spots on Old paper, and a fine grain, as a tile that repeats without a seam.

/// The background as a fill: the texture where it has one, else its flat colour.
struct DeskStyle: ShapeStyle {
    let backdrop: ReadingStyle.Backdrop

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        let dark = environment.colorScheme == .dark
        if let texture = DeskTexture.image(backdrop, dark: dark) {
            return AnyShapeStyle(ImagePaint(image: Image(decorative: texture, scale: DeskTexture.scale)))
        }
        return AnyShapeStyle(Color(hex: dark ? backdrop.color.dark : backdrop.color.light))
    }
}

/// What the tab strips sit on (lane Olive, O4): a binding's plate when it has a cover, the same in
/// a light or a dark window, else the Background.
struct BandStyle: ShapeStyle {
    let backdrop: ReadingStyle.Backdrop
    let plate: String?

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        if let plate { return AnyShapeStyle(Color(hex: plate)) }
        return DeskStyle(backdrop: backdrop).resolve(in: environment)
    }
}

enum DeskTexture {
    /// The tile: 1024 pixels drawn at 2×, so it repeats every 512 points.
    static let pixels = 1024
    static let scale: CGFloat = 2

    nonisolated(unsafe) private static var made: [String: CGImage] = [:]
    private static let lock = NSLock()

    /// Makes a background's texture, light and dark, on a worker before a page asks for it (about
    /// 30 ms each), so the first draw doesn't wait (Codex, binding-b2-r1).
    static func prepare(_ backdrop: ReadingStyle.Backdrop) {
        guard backdrop == .parchment || backdrop == .old else { return }
        Task.detached(priority: .utility) {
            _ = image(backdrop, dark: false)
            _ = image(backdrop, dark: true)
        }
    }

    /// Parchment's and Old paper's texture, made the first time it's asked for; nil for the flat ones.
    /// Drawn outside the lock, so asking for one never waits on another being drawn (Codex,
    /// binding-b2-r2); two first asks at once may both draw it, and the first kept wins.
    static func image(_ backdrop: ReadingStyle.Backdrop, dark: Bool) -> CGImage? {
        guard let look = Look(backdrop, dark: dark) else { return nil }
        let key = "\(backdrop.rawValue).\(dark)"
        if let image = lock.withLock({ made[key] }) { return image }
        let drawn = draw(look)
        return lock.withLock {
            if let kept = made[key] { return kept }
            made[key] = drawn
            return drawn
        }
    }

    /// What a texture is made of.
    struct Look {
        var base: (r: Double, g: Double, b: Double)
        /// How strong the clouds are, and the grain (in 255ths).
        var clouds: Double
        var grain: Double
        var spots: Int

        init?(_ backdrop: ReadingStyle.Backdrop, dark: Bool) {
            let hex: String
            switch backdrop {
            // Gentle enough that text keeps its contrast on the darkest patch and the lightest
            // (BindingTests measures the drawn pixels; Codex, binding-b2-r1, measured 2.85:1 on
            // the first, stronger Old paper).
            case .parchment: hex = dark ? backdrop.color.dark : backdrop.color.light; clouds = dark ? 0.014 : 0.05; grain = dark ? 1.5 : 3; spots = 0
            case .old: hex = dark ? backdrop.color.dark : backdrop.color.light; clouds = dark ? 0.016 : 0.024; grain = dark ? 1.5 : 2; spots = 7
            case .plain, .stone: return nil
            }
            let v = Int(hex.dropFirst(), radix: 16) ?? 0
            base = (Double((v >> 16) & 0xff), Double((v >> 8) & 0xff), Double(v & 0xff))
        }
    }

    /// A seeded generator, so the paper looks the same every launch.
    private struct Seeded {
        var state: UInt64
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
    }

    static func draw(_ look: Look) -> CGImage {
        let n = pixels
        var random = Seeded(state: 0x5EED_0FB1_B1E)
        // The base and its grain, straight into the pixels.
        var bytes = [UInt8](repeating: 255, count: n * n * 4)
        for i in 0..<(n * n) {
            let g = (random.next() - 0.5) * 2 * look.grain
            bytes[i * 4] = UInt8(max(0, min(255, look.base.r + g)))
            bytes[i * 4 + 1] = UInt8(max(0, min(255, look.base.g + g)))
            bytes[i * 4 + 2] = UInt8(max(0, min(255, look.base.b + g * 0.9)))
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        // The context draws into the pixels only while they're held here.
        return bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            // Clouds: soft lighter and browner patches, each drawn where it wraps too, so tiles meet.
            func blot(x: Double, y: Double, radius: Double, light: Bool, strength: Double) {
                let color = light ? CGColor(srgbRed: 1, green: 0.98, blue: 0.92, alpha: strength)
                                  : CGColor(srgbRed: 0.45, green: 0.31, blue: 0.14, alpha: strength)
                let clear = light ? CGColor(srgbRed: 1, green: 0.98, blue: 0.92, alpha: 0) : CGColor(srgbRed: 0.45, green: 0.31, blue: 0.14, alpha: 0)
                guard let gradient = CGGradient(colorsSpace: space, colors: [color, clear] as CFArray, locations: [0, 1]) else { return }
                for dx in [-1.0, 0, 1] {
                    for dy in [-1.0, 0, 1] {
                        let center = CGPoint(x: x + dx * Double(n), y: y + dy * Double(n))
                        guard center.x + radius > 0, center.x - radius < Double(n), center.y + radius > 0, center.y - radius < Double(n) else { continue }
                        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
                    }
                }
            }
            for i in 0..<34 {
                blot(x: random.next() * Double(n), y: random.next() * Double(n), radius: 120 + random.next() * 260,
                     light: i % 2 == 0, strength: look.clouds * (0.5 + random.next() * 0.5))
            }
            for _ in 0..<look.spots {
                blot(x: random.next() * Double(n), y: random.next() * Double(n), radius: 8 + random.next() * 22,
                     light: false, strength: look.clouds)
            }
            return context.makeImage()!
        }
    }
}
