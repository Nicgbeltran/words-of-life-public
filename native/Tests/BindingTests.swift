import SwiftUI
import XCTest

/// The binding and the background (lane Binding, docs/lanes/binding.md): chosen in Reader options,
/// kept on this device, and their colours kept readable and apart from the content's colours.
@MainActor
final class BindingTests: XCTestCase {
    override func tearDown() {
        LookChoice.shared.set(binding: .oxblood)
        LookChoice.shared.set(backdrop: .parchment)
        super.tearDown()
    }

    // MARK: Kept on this device

    func testOxbloodOnParchmentAtFirst() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "BindingTests.first"))
        defaults.removePersistentDomain(forName: "BindingTests.first")
        let look = ReadingLook(defaults: defaults)
        XCTAssertEqual(look.bookBinding, .oxblood)
        XCTAssertEqual(look.backdrop, .parchment)
        XCTAssertEqual(LookChoice.shared.bookBinding, .oxblood)
    }

    func testTheChoiceIsKeptAndReachesTheTheme() throws {
        let name = "BindingTests.kept"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let before = Theme.accent
        let look = ReadingLook(defaults: defaults)
        look.bookBinding = .oxford
        look.backdrop = .stone
        XCTAssertEqual(defaults.string(forKey: "readingBinding"), "oxford")
        XCTAssertEqual(defaults.string(forKey: "readingBackground"), "stone")
        XCTAssertEqual(LookChoice.shared.bookBinding, .oxford)
        XCTAssertNotEqual(Theme.accent, before, "the accent follows the binding")
        let again = ReadingLook(defaults: defaults)
        XCTAssertEqual(again.bookBinding, .oxford)
        XCTAssertEqual(again.backdrop, .stone)
        defaults.removePersistentDomain(forName: name)
    }

    func testThePagesAccentFollowsTheBindingWhenItDraws() {
        // The chapter's numeral and glows take the binding when they're drawn, not when the page is
        // laid out: a new binding needs a redraw only.
        for binding in ReadingStyle.BookBinding.allCases {
            LookChoice.shared.set(binding: binding)
            XCTAssertEqual(Self.resolvedHex(Theme.platformAccent, dark: false), binding.accent.light, "\(binding)")
            XCTAssertEqual(Self.resolvedHex(Theme.platformAccent, dark: true), binding.accent.dark, "\(binding)")
            XCTAssertEqual(Self.resolvedHex(Theme.platformRubric, dark: false), binding.ribbon.light, "\(binding)")
            XCTAssertEqual(Self.resolvedHex(Theme.platformRubric, dark: true), binding.rubric.dark, "\(binding)")
            XCTAssertEqual(ReadingPalette.white.accent, binding.accent.light, "\(binding)")
        }
    }

    func testAnotherThreadReadsTheChoiceItWasGiven() async {
        // A colour provider drawing off the main thread, or a layout on a worker, reads the locked
        // copy (Codex, binding-b1-r1), which `set` keeps with the observed value.
        LookChoice.shared.set(binding: .saffron, backdrop: .old)
        let off = await Task.detached { (LookChoice.shared.currentBinding, LookChoice.shared.currentBackdrop) }.value
        XCTAssertEqual(off.0, .saffron)
        XCTAssertEqual(off.1, .old)
    }

    // MARK: The background's texture (B2)

    func testParchmentAndOldPaperArePaperAndMadeOnce() throws {
        XCTAssertNil(DeskTexture.image(.plain, dark: false))
        XCTAssertNil(DeskTexture.image(.stone, dark: true))
        let first = try XCTUnwrap(DeskTexture.image(.parchment, dark: false))
        XCTAssertTrue(first === DeskTexture.image(.parchment, dark: false), "made once, then kept")
        XCTAssertEqual(first.width, DeskTexture.pixels)
        XCTAssertNotNil(DeskTexture.image(.old, dark: true))
    }

    func testTheTextureMeetsItselfWithoutASeam() throws {
        // A tile repeats every 512 points: its left and right columns (and top and bottom rows) must
        // be as alike as two neighbouring columns inside it, or a line shows where tiles meet.
        let image = try XCTUnwrap(DeskTexture.image(.old, dark: false))
        let n = image.width
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        func column(_ x: Int) -> Double { (0..<n).reduce(0) { $0 + Double(bytes[($1 * n + x) * 4]) } / Double(n) }
        func row(_ y: Int) -> Double { (0..<n).reduce(0) { $0 + Double(bytes[(y * n + $1) * 4]) } / Double(n) }
        let inside = abs(column(n / 2) - column(n / 2 + 1))
        XCTAssertLessThan(abs(column(0) - column(n - 1)), inside + 1.5, "left and right edges meet")
        XCTAssertLessThan(abs(row(0) - row(n - 1)), abs(row(n / 2) - row(n / 2 + 1)) + 1.5, "top and bottom edges meet")
    }

    func testTextKeepsItsContrastOnEveryPatchOfThePaper() throws {
        // On the drawn texture, not only its base colour (Codex, binding-b2-r1): muted text and every
        // binding's accent stay at 4.5:1 on the darkest pixel of a light paper and the lightest of a
        // dark one (the extremes themselves: Codex, binding-b2-r2, found a percentile hid patches).
        for backdrop in [ReadingStyle.Backdrop.parchment, .old] {
            for dark in [false, true] {
                let image = try XCTUnwrap(DeskTexture.image(backdrop, dark: dark))
                let n = image.width
                var bytes = [UInt8](repeating: 0, count: n * n * 4)
                bytes.withUnsafeMutableBytes { raw in
                    let context = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
                }
                let linear = (0...255).map { Self.linear(Double($0) / 255) }
                var extreme = 0, extremeLuminance = dark ? -1.0 : 2.0
                for i in 0..<(n * n) {
                    let y = 0.2126 * linear[Int(bytes[i * 4])] + 0.7152 * linear[Int(bytes[i * 4 + 1])] + 0.0722 * linear[Int(bytes[i * 4 + 2])]
                    if dark ? y > extremeLuminance : y < extremeLuminance { extremeLuminance = y; extreme = i }
                }
                let worst = String(format: "#%02x%02x%02x", bytes[extreme * 4], bytes[extreme * 4 + 1], bytes[extreme * 4 + 2])
                let muted = dark ? Theme.Hex.muted.dark : Theme.Hex.muted.light
                XCTAssertGreaterThanOrEqual(Self.contrast(muted, worst), 4.5, "muted on \(backdrop), dark \(dark) (\(worst))")
                for b in ReadingStyle.BookBinding.allCases {
                    XCTAssertGreaterThanOrEqual(Self.contrast(dark ? b.accent.dark : b.accent.light, worst), 4.5, "\(b) on \(backdrop), dark \(dark)")
                }
            }
        }
    }

    // MARK: Olive (lane Olive, docs/lanes/olive.md)

    func testOliveIsTheFourthBinding() throws {
        XCTAssertEqual(ReadingStyle.BookBinding.allCases.map(\.rawValue), ["oxblood", "oxford", "saffron", "olive"])
        XCTAssertEqual(ReadingStyle.BookBinding.olive.name, "Olive")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "BindingTests.olive"))
        defaults.removePersistentDomain(forName: "BindingTests.olive")
        ReadingLook(defaults: defaults).bookBinding = .olive
        XCTAssertEqual(ReadingLook(defaults: defaults).bookBinding, .olive)
        XCTAssertEqual(LookChoice.shared.bookBinding, .olive)
    }

    /// The author, 2026-12-05: "Can I within the app go to my current designs if this is built". Picking an
    /// older binding gives the app as it was: their colours are pinned here.
    func testTheOlderBindingsAreAsTheyWere() {
        typealias B = ReadingStyle.BookBinding
        let was: [(B, [String])] = [
            (.oxblood, ["#86202e", "#ee9aa5", "#ffffff", "#2a0e12", "#f3e1e2", "#3e2328", "#4a1620", "#86202e", "#c25563"]),
            (.oxford, ["#1c2e4e", "#c9cff2", "#ffffff", "#121a30", "#e3e6ef", "#262c40", "#1a2a47", "#1c2e4e", "#5d74a8"]),
            (.saffron, ["#2e2a26", "#f29e4c", "#ffffff", "#2a1606", "#ebe7e0", "#3a2a1a", "#24211d", "#a06a0e", "#f29e4c"]),
        ]
        for (b, hexes) in was {
            XCTAssertEqual([b.accent.light, b.accent.dark, b.onAccent.light, b.onAccent.dark, b.wash.light, b.wash.dark,
                            b.plate, b.ribbon.light, b.ribbon.dark], hexes, "\(b)")
        }
        let fresh = UserDefaults(suiteName: "BindingTests.default")!
        fresh.removePersistentDomain(forName: "BindingTests.default")
        XCTAssertEqual(ReadingLook(defaults: fresh).bookBinding, .oxblood)
    }

    /// The printed page keeps colour to its binding: Olive's numeral and Bible tab are the page's ink.
    func testOlivesNumeralIsThePagesInk() {
        let olive = ReadingStyle.BookBinding.olive
        XCTAssertEqual(olive.rubric.light, Theme.Hex.ink.light)
        XCTAssertEqual(olive.rubric.dark, Theme.Hex.ink.dark, "and in a dark window")
        XCTAssertEqual(olive.ribbon.dark, Theme.Hex.ink.dark)
    }

    // MARK: Index tabs (lane Olive, O2)

    func testIndexTabsAreOlivesAlone() {
        // The three older bindings keep the tabs they had.
        XCTAssertEqual(ReadingStyle.BookBinding.allCases.filter(\.indexTabs), [.olive])
    }

    func testATintIsAnOpaqueShareOfTheColourOnThePage() {
        XCTAssertEqual(Theme.mix("#000000", on: "#ffffff", share: 0.5), "#808080")
        XCTAssertEqual(Theme.mix("#a23d24", on: "#fffdf6", share: 0), "#fffdf6")
        XCTAssertEqual(Theme.mix("#a23d24", on: "#fffdf6", share: 1), "#a23d24")
        let tint = Theme.indexTintHex(ContentKind.sermon.hex)
        XCTAssertEqual(tint.light, Theme.mix(ContentKind.sermon.hex.light, on: Theme.Hex.page.light, share: Theme.indexShare))
        XCTAssertEqual(tint.dark, Theme.mix(ContentKind.sermon.hex.dark, on: Theme.Hex.page.dark, share: Theme.indexShare))
    }

    func testAnIndexTabTakesItsRibbonsColour() {
        let olive = ReadingStyle.BookBinding.olive
        XCTAssertEqual(Theme.indexColour(of: .binding, binding: olive).light, olive.ribbon.light, "a Bible: the binding's ink")
        XCTAssertEqual(Theme.indexColour(of: .kind(.sermon), binding: olive).light, ContentKind.sermon.hex.light)
        XCTAssertEqual(Theme.indexColour(of: .accent, binding: olive).dark, olive.accent.dark)
        XCTAssertEqual(Theme.indexColour(of: .unknown, binding: olive).light, Theme.Hex.faint.light)
    }

    func testEveryIndexTabReadsAndStandsApartFromTheFrontTabsPaper() {
        // On a tint: the title in ink (4.5:1), the kind's own mark and the × in muted (3:1). The front
        // tab is the page's paper, so every tint must be visibly not the page: that is its tell.
        var colours = ContentKind.allCases.map { (name: "\($0)", hex: $0.hex) }
        for b in ReadingStyle.BookBinding.allCases where b.indexTabs {
            colours += [(name: "\(b)'s Bible", hex: b.ribbon), (name: "\(b)'s accent", hex: b.accent)]
        }
        for (name, hex) in colours {
            let tint = Theme.indexTintHex(hex)
            for dark in [false, true] {
                let (t, own) = dark ? (tint.dark, hex.dark) : (tint.light, hex.light)
                let ink = dark ? Theme.Hex.ink.dark : Theme.Hex.ink.light
                let muted = dark ? Theme.Hex.muted.dark : Theme.Hex.muted.light
                let page = dark ? Theme.Hex.page.dark : Theme.Hex.page.light
                XCTAssertGreaterThanOrEqual(Self.contrast(ink, t), 4.5, "\(name)'s title, dark \(dark)")
                XCTAssertGreaterThanOrEqual(Self.contrast(own, t), 3, "\(name)'s mark, dark \(dark)")
                XCTAssertGreaterThanOrEqual(Self.contrast(muted, t), 3, "\(name)'s ×, dark \(dark)")
                XCTAssertGreaterThanOrEqual(Self.cie76(t, page), 8, "\(name)'s tint against the front tab's paper, dark \(dark)")
            }
        }
    }

    // MARK: The cover (lane Olive, O4)

    func testTheCoverIsOlivesAloneAndComesWithIndexTabs() {
        // The older bindings' tabs are drawn for the Background; a cover under them isn't pictured.
        XCTAssertEqual(ReadingStyle.BookBinding.allCases.filter(\.cover), [.olive])
        for b in ReadingStyle.BookBinding.allCases where b.cover { XCTAssertTrue(b.indexTabs, "\(b)") }
    }

    func testWhatIsDrawnOnTheCoverReadsOnIt() {
        // The sidebar button, +, Hide Other Tiles, the Sermon pill and the tip are drawn straight on
        // the plate, in a light window and a dark one alike.
        for b in ReadingStyle.BookBinding.allCases where b.cover {
            let hex = Theme.bandHex(b)
            XCTAssertGreaterThanOrEqual(Self.contrast(hex.accent, b.plate), 4.5, "\(b) the buttons")
            XCTAssertGreaterThanOrEqual(Self.contrast(hex.muted, b.plate), 4.5, "\(b) the tip's words")
            XCTAssertGreaterThanOrEqual(Self.contrast(hex.faint, b.plate), 3, "\(b) the tip's ×")
            // The active tile's sign is its front tab's ribbon, drawn pale (the dark side) on the plate.
            XCTAssertGreaterThanOrEqual(Self.contrast(b.ribbon.dark, b.plate), 3, "\(b) the Bible's sign")
            for kind in ContentKind.allCases {
                XCTAssertGreaterThanOrEqual(Self.contrast(kind.hex.dark, b.plate), 3, "\(b) \(kind)'s sign")
            }
        }
    }

    func testATileLineReadsOnTheCoverAndOnTheBackground() {
        // A line between tiles crosses the plate (the strips, the green round a Bible's page) and
        // the Background. Dragged, its pale core reads on the plate and on a dark Background, and
        // its dark casing on a light one; at rest its handle reads on the plate (the branch review:
        // the accent was 1.13:1 on the plate in a light window, the dark rule 1.14:1).
        for b in ReadingStyle.BookBinding.allCases where b.cover {
            let line = Theme.lineHex(b)
            XCTAssertGreaterThanOrEqual(Self.contrast(line.lit, b.plate), 4.5, "\(b) dragged, on the plate")
            XCTAssertGreaterThanOrEqual(Self.contrast(line.handle, b.plate), 3, "\(b) the handle at rest")
            for back in ReadingStyle.Backdrop.allCases {
                XCTAssertGreaterThanOrEqual(Self.contrast(line.casing, back.color.light), 4.5, "\(b) dragged, on \(back) light")
                XCTAssertGreaterThanOrEqual(Self.contrast(line.lit, back.color.dark), 4.5, "\(b) dragged, on \(back) dark")
            }
            // A place on a strip is outlined at 0.9 of its colour over the plate: the band's accent,
            // or its muted when refused. (The count on a dragged tab is the binding's text on its
            // accent, which testEachAccentReadsOnThePageTheBackgroundsAndItsWash holds for every binding.)
            for (name, hex) in [("a place", Theme.bandHex(b).accent), ("a refused place", Theme.bandHex(b).muted)] {
                XCTAssertGreaterThanOrEqual(Self.contrast(Theme.mix(hex, on: b.plate, share: 0.9), b.plate), 3, "\(b) \(name) on a strip")
            }
        }
    }

    func testTheTabsStandOffTheCover() {
        // In a light window the tabs are paper on the cover. In a dark one the tints sit close to
        // the plate, so each tab's top edge (its colour's dark side) is what marks it off, and the
        // front tab's paper is darker than the plate.
        for b in ReadingStyle.BookBinding.allCases where b.cover {
            var colours = ContentKind.allCases.map { (name: "\($0)", hex: $0.hex) }
            colours += [(name: "the Bible", hex: b.ribbon), (name: "the accent", hex: b.accent)]
            XCTAssertGreaterThanOrEqual(Self.contrast(Theme.Hex.page.light, b.plate), 4.5, "\(b) the front tab, light")
            XCTAssertGreaterThanOrEqual(Self.cie76(Theme.Hex.page.dark, b.plate), 8, "\(b) the front tab, dark")
            for (name, hex) in colours {
                XCTAssertGreaterThanOrEqual(Self.contrast(Theme.indexTintHex(hex).light, b.plate), 4.5, "\(b) \(name)'s tab, light")
                XCTAssertGreaterThanOrEqual(Self.contrast(hex.dark, b.plate), 3, "\(b) \(name)'s top edge, dark")
            }
        }
    }

    // MARK: Readable

    func testEachAccentReadsOnThePageTheBackgroundsAndItsWash() {
        for b in ReadingStyle.BookBinding.allCases {
            for dark in [false, true] {
                let accent = dark ? b.accent.dark : b.accent.light
                let page = dark ? Theme.Hex.page.dark : Theme.Hex.page.light
                XCTAssertGreaterThanOrEqual(Self.contrast(accent, page), 4.5, "\(b) on the page, dark \(dark)")
                XCTAssertGreaterThanOrEqual(Self.contrast(accent, dark ? b.wash.dark : b.wash.light), 4.5, "\(b) on its wash, dark \(dark)")
                XCTAssertGreaterThanOrEqual(Self.contrast(dark ? b.onAccent.dark : b.onAccent.light, accent), 4.5, "\(b) text on the accent, dark \(dark)")
                for back in ReadingStyle.Backdrop.allCases {
                    XCTAssertGreaterThanOrEqual(Self.contrast(accent, dark ? back.color.dark : back.color.light), 4.5, "\(b) on \(back), dark \(dark)")
                }
            }
        }
    }

    func testMutedTextReadsOnEveryBackground() {
        for back in ReadingStyle.Backdrop.allCases {
            XCTAssertGreaterThanOrEqual(Self.contrast(Theme.Hex.muted.light, back.color.light), 4.5, "\(back) light")
            XCTAssertGreaterThanOrEqual(Self.contrast(Theme.Hex.muted.dark, back.color.dark), 4.5, "\(back) dark")
            XCTAssertGreaterThanOrEqual(Self.contrast(Theme.Hex.ink.light, back.color.light), 7, "\(back) light")
        }
    }

    func testTheSidebarsRowsReadOnEveryPlate() {
        // The rows are drawn in the dark scheme on the plate: their dark colours must read on it.
        for b in ReadingStyle.BookBinding.allCases {
            XCTAssertGreaterThanOrEqual(Self.contrast(Theme.Hex.ink.dark, b.plate), 4.5, "\(b) ink")
            XCTAssertGreaterThanOrEqual(Self.contrast(Theme.Hex.muted.dark, b.plate), 4.5, "\(b) muted")
            XCTAssertGreaterThanOrEqual(Self.contrast(Theme.Hex.faint.dark, b.plate), 3, "\(b) faint")
            XCTAssertGreaterThanOrEqual(Self.contrast(b.accent.dark, b.plate), 4.5, "\(b) its accent")
            for kind in ContentKind.allCases {
                XCTAssertGreaterThanOrEqual(Self.contrast(kind.hex.dark, b.plate), 3, "\(b) \(kind)'s mark")
            }
        }
    }

    // MARK: Apart (decision 80: colour belongs to the content)

    /// CIE76: the straight distance between two colours in CIE L*a*b* (D65). The bar is 15 in this
    /// formula; CIEDE2000 would give smaller numbers, so the formula is fixed here.
    func testEachAccentIsApartFromEveryKindsColour() {
        for b in ReadingStyle.BookBinding.allCases {
            for kind in ContentKind.allCases {
                XCTAssertGreaterThanOrEqual(Self.cie76(b.accent.light, kind.hex.light), 15, "\(b) and \(kind), light")
                XCTAssertGreaterThanOrEqual(Self.cie76(b.accent.dark, kind.hex.dark), 15, "\(b) and \(kind), dark")
            }
        }
    }

    func testTheThreeBindingsLookDifferent() {
        let all = ReadingStyle.BookBinding.allCases
        for (i, a) in all.enumerated() {
            for b in all.dropFirst(i + 1) {
                XCTAssertGreaterThanOrEqual(Self.cie76(a.accent.light, b.accent.light), 15, "\(a) and \(b), light")
                XCTAssertGreaterThanOrEqual(Self.cie76(a.accent.dark, b.accent.dark), 15, "\(a) and \(b), dark")
                XCTAssertGreaterThanOrEqual(Self.cie76(a.plate, b.plate), 8, "\(a) and \(b)'s plates")
            }
        }
    }

    // MARK: Measuring

    private static func rgb(_ hex: String) -> (Double, Double, Double) {
        let v = Int(hex.dropFirst(), radix: 16)!
        return (Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
    }

    private static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    private static func luminance(_ hex: String) -> Double {
        let (r, g, b) = rgb(hex)
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// WCAG 2's contrast ratio.
    static func contrast(_ a: String, _ b: String) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private static func lab(_ hex: String) -> (Double, Double, Double) {
        let (r, g, b) = rgb(hex)
        let (lr, lg, lb) = (linear(r), linear(g), linear(b))
        let x = (0.4124 * lr + 0.3576 * lg + 0.1805 * lb) / 0.95047
        let y = 0.2126 * lr + 0.7152 * lg + 0.0722 * lb
        let z = (0.0193 * lr + 0.1192 * lg + 0.9505 * lb) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? pow(t, 1.0 / 3) : 7.787 * t + 16.0 / 116 }
        return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))
    }

    static func cie76(_ a: String, _ b: String) -> Double {
        let (p, q) = (lab(a), lab(b))
        return ((p.0 - q.0) * (p.0 - q.0) + (p.1 - q.1) * (p.1 - q.1) + (p.2 - q.2) * (p.2 - q.2)).squareRoot()
    }

    private static func resolvedHex(_ color: PlatformColor, dark: Bool) -> String {
        #if os(macOS)
        var out = NSColor.black
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            out = color.usingColorSpace(.sRGB) ?? .black
        }
        let (r, g, b) = (out.redComponent, out.greenComponent, out.blueComponent)
        #else
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        return String(format: "#%02x%02x%02x", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}
