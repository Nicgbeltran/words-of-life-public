import Observation
import os
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// How the page looks (docs/native-plan.md decision 62): a white page or a dark one whatever the
/// device is set to, a typeface after the ESV Study Bible's, its line spacing and line length.
/// The author, 2026-10-07: "I really loved the look of the esv study bible's font and background of
/// white … even if device on dark mode I can choose white or dark for the app".
///
/// The ESV Study Bible sets its Bible text in Lexicon and its notes in Frutiger; neither is on an
/// Apple device, so the nearest that are on all of them (Mac, iPad, iPhone) stand in: Charter for
/// the text (sturdy, open, a large x-height, made like Lexicon for small sizes) and Seravek, a
/// humanist sans like Frutiger, for notes and commentary. The others are there to choose from.
struct ReadingStyle: Equatable, Hashable, Sendable {
    /// White or dark for the whole app, or as the device is.
    enum Appearance: String, CaseIterable, Identifiable, Sendable {
        case white, dark, device
        var id: String { rawValue }
        var name: String {
            switch self {
            // "Light" as the system says it (the author asked for light or dark mode, 2026-10-07); the
            // stored value stays `white`, so a choice made before keeps.
            case .white: "Light"
            case .dark: "Dark"
            case .device: "Match the Device"
            }
        }
        var short: String { self == .device ? "Device" : name }
    }

    /// The typeface for Scripture and books.
    enum Face: String, CaseIterable, Identifiable, Sendable {
        case charter, iowan, athelas, baskerville, palatino
        /// Adobe's Source Serif 4 (lane Olive): the one face that comes with the app, in `Fonts/`
        /// under the SIL Open Font License; the others are the system's.
        case sourceSerif
        var id: String { rawValue }
        var name: String {
            switch self {
            case .charter: "Charter"
            case .iowan: "Iowan Old Style"
            case .athelas: "Athelas"
            case .baskerville: "Baskerville"
            case .palatino: "Palatino"
            case .sourceSerif: "Source Serif 4"
            }
        }
        var about: String {
            switch self {
            case .charter: "Nearest to the ESV Study Bible’s Lexicon"
            case .iowan: "Apple Books’ own, with true small capitals"
            case .athelas: "A fine, light book face"
            case .baskerville: "Classic English, as in older Bibles"
            case .palatino: "The app’s typeface until now"
            case .sourceSerif: "Adobe’s open book face, with true small capitals"
            }
        }
        /// The family, for SwiftUI's `Font.custom` (its italic and bold follow).
        var family: String {
            if self == .sourceSerif { ReadingFonts.ensure() }
            return self == .iowan ? "Iowan Old Style" : name
        }
        /// PostScript names: regular, italic, bold, bold italic.
        var names: (regular: String, italic: String, bold: String, boldItalic: String) {
            // Its files are registered before anything asks for them by name.
            if self == .sourceSerif { ReadingFonts.ensure() }
            return switch self {
            case .charter: ("Charter-Roman", "Charter-Italic", "Charter-Bold", "Charter-BoldItalic")
            case .iowan: ("IowanOldStyle-Roman", "IowanOldStyle-Italic", "IowanOldStyle-Bold", "IowanOldStyle-BoldItalic")
            case .athelas: ("Athelas-Regular", "Athelas-Italic", "Athelas-Bold", "Athelas-BoldItalic")
            case .baskerville: ("Baskerville", "Baskerville-Italic", "Baskerville-SemiBold", "Baskerville-SemiBoldItalic")
            case .palatino: ("Palatino-Roman", "Palatino-Italic", "Palatino-Bold", "Palatino-BoldItalic")
            case .sourceSerif: ("SourceSerif4-Regular", "SourceSerif4-It", "SourceSerif4-Bold", "SourceSerif4-BoldIt")
            }
        }
        /// Has small capitals of its own for capitals (the others' are drawn smaller).
        var smallCaps: Bool { self == .iowan || self == .sourceSerif }
    }

    /// The typeface for notes and commentary: a sans as the ESV Study Bible's notes are, or the
    /// Bible's own.
    enum NotesFace: String, CaseIterable, Identifiable, Sendable {
        case sans, serif
        var id: String { rawValue }
        var name: String { self == .sans ? "Seravek" : "Same as the Bible" }
    }

    enum Spacing: String, CaseIterable, Identifiable, Sendable {
        case compact, book, open
        var id: String { rawValue }
        var name: String { rawValue.capitalized }
        /// Each line's height, in the text's size.
        var lineHeight: CGFloat {
            switch self {
            case .compact: 1.36
            case .book: 1.52
            case .open: 1.74
            }
        }
    }

    /// The longest a line of the text may be, centred in a wider window.
    enum Measure: String, CaseIterable, Identifiable, Sendable {
        case narrow, book, wide, full
        var id: String { rawValue }
        var name: String { self == .full ? "Full" : rawValue.capitalized }
        /// In the text's size (an em): about 60, 70 and 85 letters a line; nil for the window's width.
        var ems: CGFloat? {
            switch self {
            case .narrow: 29
            case .book: 34
            case .wide: 41
            case .full: nil
            }
        }
    }

    /// The app's colours, as a book's binding (lane Binding, docs/lanes/binding.md): the author chose
    /// Oxblood, with Oxford blue and Ink and Saffron to choose from (2026-10-19), replacing the
    /// study's green. Each sets the accent (buttons, the chosen tab's line, the app's tint, the
    /// chapter's numeral, the selection's glow), its wash and the sidebar's plate. Each accent is
    /// kept clearly apart from every kind's colour (`ContentKind`) and dark enough on the page, the
    /// background and its wash (BindingTests).
    enum BookBinding: String, CaseIterable, Identifiable, Sendable {
        case oxblood, oxford, saffron, olive
        var id: String { rawValue }
        var name: String {
            switch self {
            case .oxblood: "Oxblood"
            case .oxford: "Oxford blue"
            case .saffron: "Ink and Saffron"
            case .olive: "Olive"
            }
        }
        /// Buttons, links drawn in the accent, "you are here": light, dark.
        var accent: (light: String, dark: String) {
            switch self {
            case .oxblood: ("#86202e", "#ee9aa5")
            case .oxford: ("#1c2e4e", "#c9cff2")
            // A warm ink, far from Oxford's navy; saffron itself in a dark window, where ink
            // would read as the text (the integrator's round 2: three choices, not two).
            case .saffron: ("#2e2a26", "#f29e4c")
            // Lane Olive: his printed Bible's cover (Holman's olive LeatherTouch NASB), darkened until it is
            // apart from the notes' green (CIE76 17.5); a pale olive in a dark window.
            case .olive: ("#35492f", "#b9d1a0")
            }
        }
        /// Text on the accent.
        var onAccent: (light: String, dark: String) {
            switch self {
            case .oxblood: ("#ffffff", "#2a0e12")
            case .oxford: ("#ffffff", "#121a30")
            case .saffron: ("#ffffff", "#2a1606")
            case .olive: ("#ffffff", "#15200f")
            }
        }
        /// A soft fill of the accent (a chosen chip, a chosen row).
        var wash: (light: String, dark: String) {
            switch self {
            case .oxblood: ("#f3e1e2", "#3e2328")
            case .oxford: ("#e3e6ef", "#262c40")
            case .saffron: ("#ebe7e0", "#3a2a1a")
            case .olive: ("#e0e9db", "#283524")
            }
        }
        /// The sidebar's colour, the same in a light or a dark window (its rows are drawn dark on it).
        var plate: String {
            switch self {
            case .oxblood: "#4a1620"
            case .oxford: "#1a2a47"
            case .saffron: "#24211d"
            // Deeper than the cover's own #455c41, on which the rows' muted text read at 3.1:1.
            case .olive: "#2f4030"
            }
        }
        /// The ribbon: the swatch's second colour, the Bible tab's ribbon.
        var ribbon: (light: String, dark: String) {
            switch self {
            case .oxblood: ("#86202e", "#c25563")
            case .oxford: ("#1c2e4e", "#5d74a8")
            case .saffron: ("#a06a0e", "#f29e4c")
            // The page's ink: the printed page keeps colour to its binding, so the chapter's numeral and
            // the Bible tab's mark are black, and the tab is never one more green beside Notes.
            case .olive: ("#1e2420", "#ece5d8")
            }
        }
        /// The page's rubric (the chapter's numeral): the ribbon on a light page, the accent on a
        /// dark one, so Ink and Saffron's numeral is saffron either way. Olive's is the page's ink in
        /// both, as on his printed page, where colour is the binding's alone (lane Olive).
        var rubric: (light: String, dark: String) { self == .olive ? ribbon : (ribbon.light, accent.dark) }
        /// Index tabs (lane Olive, O2): in a tile's strip a tab that isn't in front is tinted in its
        /// kind's colour and carries that colour along its top, as the tabs of a printed index do.
        /// Olive's alone; the older bindings keep the tabs they had.
        var indexTabs: Bool { self == .olive }
        /// The cover (lane Olive, O4): the binding's plate behind the tab strips and round the Bible's
        /// page, so the window is the cover with the pages lying on it. Olive's alone, and only
        /// with index tabs: the older bindings' tabs are drawn for the Background.
        var cover: Bool { self == .olive }
    }

    /// What the pages sit on, behind the tiles (lane Binding): the author, 2026-10-19, "TRY SOMETHING
    /// ELSE OUT LIKE parchment, old, plain"; Parchment by default. Its name in the app is
    /// Background ("desk" is the study column's word, glossary.md).
    enum Backdrop: String, CaseIterable, Identifiable, Sendable {
        case parchment, old, plain, stone
        var id: String { rawValue }
        var name: String {
            switch self {
            case .parchment: "Parchment"
            case .old: "Old paper"
            case .plain: "Plain"
            case .stone: "Stone"
            }
        }
        var color: (light: String, dark: String) {
            switch self {
            case .parchment: ("#eadcbf", "#2a231b")
            case .old: ("#e4d7bb", "#2e261c")
            case .plain: ("#e8e4dc", "#1e1c19")
            case .stone: ("#dfdcd5", "#232527")
            }
        }
    }

    var face = Face.charter
    var notes = NotesFace.sans
    var spacing = Spacing.book
    var measure = Measure.book

    static let standard = ReadingStyle()

    /// What a laid-out page depends on (the line length doesn't change the layout, only its width).
    var key: String { "\(face.rawValue).\(notes.rawValue).\(spacing.rawValue)" }

    /// The text's widest line in points at this size; nil for as wide as the view.
    func measure(for size: CGFloat) -> CGFloat? { measure.ems.map { ($0 * size).rounded() } }

    // MARK: Fonts

    func font(_ size: CGFloat, italic: Bool = false, bold: Bool = false) -> PlatformFont {
        let n = face.names
        let name = bold ? (italic ? n.boldItalic : n.bold) : (italic ? n.italic : n.regular)
        if let font = PlatformFont(name: name, size: size) { return font }
        // The face that comes with the app, if its files couldn't be registered: Charter, the default.
        if face == .sourceSerif {
            let c = Face.charter.names
            if let font = PlatformFont(name: bold ? (italic ? c.boldItalic : c.bold) : (italic ? c.italic : c.regular), size: size) { return font }
        }
        return PlatformFont(name: "Palatino", size: size) ?? .systemFont(ofSize: size)
    }

    /// Notes and commentary.
    func notesFont(_ size: CGFloat, italic: Bool = false, bold: Bool = false) -> PlatformFont {
        guard notes == .sans else { return font(size, italic: italic, bold: bold) }
        let name = bold ? (italic ? "Seravek-BoldItalic" : "Seravek-Bold") : (italic ? "Seravek-Italic" : "Seravek")
        return PlatformFont(name: name, size: size) ?? font(size, italic: italic, bold: bold)
    }

    /// `font` in small capitals: the face's own where it has them (capitals drawn as small
    /// capitals), else the same letters a little smaller.
    func smallCapitals(of font: PlatformFont) -> PlatformFont {
        if face.smallCaps {
            #if os(macOS)
            let descriptor = font.fontDescriptor.addingAttributes([.featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kUpperCaseType, NSFontDescriptor.FeatureKey.selectorIdentifier: kUpperCaseSmallCapsSelector]]])
            return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
            #else
            let descriptor = font.fontDescriptor.addingAttributes([.featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kUpperCaseType, UIFontDescriptor.FeatureKey.selector: kUpperCaseSmallCapsSelector]]])
            return UIFont(descriptor: descriptor, size: font.pointSize)
            #endif
        }
        return PlatformFont(name: font.fontName, size: (font.pointSize * 0.8).rounded(.toNearestOrEven)) ?? font
    }

    // MARK: Small capitals

    /// The divine name, LORD (and GOD after "Lord"), and the New Testament's quotations of the Old
    /// are in capitals in NASB95's text, where the printed Bible has small capitals: these are
    /// drawn so, without changing a letter (offsets, selections and quotes stay exact). Each
    /// range is the letters to draw small; a word's first letter stays a capital for the divine
    /// name and a few other names, and at a quotation's or sentence's start.
    static func smallCapitalRanges(in words: String) -> [NSRange] {
        let string = words as NSString
        var ranges: [NSRange] = []
        var previousEnd: Int?
        for match in capitalWord.matches(in: words, range: NSRange(location: 0, length: string.length)) {
            let r = match.range
            let word = string.substring(with: r)
            // In the same run as the word before when only spaces, punctuation and single
            // capitals ("I AM WHO I AM") come between.
            let between = previousEnd.map { string.substring(with: NSRange(location: $0, length: r.location - $0)) }
            let continues = between.map { !$0.contains(where: \.isLowercase) } ?? false
            if word.count == 1 {
                // A single capital neither starts a run nor ends one; inside one it's small
                // ("AGAINST A STONE"), but for "I" and the vocative "O", capitals anyway.
                if continues {
                    if word != "I", word != "O" { ranges.append(r) }
                    previousEnd = NSMaxRange(r)
                }
                continue
            }
            previousEnd = NSMaxRange(r)
            var keepFirst = names.contains(word.replacingOccurrences(of: "’S", with: "").replacingOccurrences(of: "'S", with: ""))
            if !keepFirst, !continues {
                // A quotation's or a sentence's first word: what's before it (spaces aside) is an
                // opening quotation mark, the verse's start or a sentence's end.
                let before = string.substring(to: r.location).trimmingCharacters(in: .whitespaces)
                keepFirst = before.isEmpty || "‘“\"'(.?!:;".contains(before.last!)
            }
            let skip = keepFirst ? (word as NSString).rangeOfComposedCharacterSequence(at: 0).length : 0
            if r.length > skip { ranges.append(NSRange(location: r.location + skip, length: r.length - skip)) }
        }
        return ranges
    }

    /// A word of capitals (an apostrophe may be inside: LORD’S), with no letter touching it.
    private static let capitalWord = try! NSRegularExpression(pattern: "(?<![\\p{L}])\\p{Lu}(?:[\\p{Lu}’']*\\p{Lu})?(?![\\p{L}])")
    /// Names whose first letter stays a capital inside small capitals.
    private static let names: Set<String> = [
        "LORD", "GOD", "JESUS", "CHRIST", "ISRAEL", "JACOB", "ISAAC", "ABRAHAM", "DAVID", "MOSES", "ZION", "JERUSALEM",
        "JUDAH", "EGYPT", "BABYLON", "SODOM", "GOMORRAH", "ADAM", "ELIJAH", "PHARAOH", "MELCHIZEDEK", "SARAH", "HAGAR",
    ]
}

extension ReadingStyle {
    /// The face chosen in Reader options for printed and exported pages (a CSS font-family),
    /// read from this device's settings; Palatino where the face is missing.
    static var printFontFamily: String {
        let face = UserDefaults.standard.string(forKey: "readingFace").flatMap(Face.init(rawValue:)) ?? .charter
        return "'\(face.family)',Palatino,serif"
    }
}

/// The page's colours, light or dark (decision 80, the redesign the author chose on 2026-10-09):
/// near-black ink on an ivory page, always the brightest thing on screen, or warm off-white on
/// candlelit paper (Lectern's dark). The study's green stays the accent; links are the cross
/// references' blue (Views/Theme.swift has the colours around the page).
struct ReadingPalette {
    var page, ink, softInk, muted, number, accent, link, noteLine, rule: String

    /// The accent is the binding's (lane Binding): read here, a view drawing it redraws when the
    /// binding changes.
    static var white: ReadingPalette {
        ReadingPalette(page: "#fffdf6", ink: "#1d1c1a", softInk: "#3b3935", muted: "#75716a", number: "#8a8379",
                       accent: LookChoice.shared.currentBinding.accent.light, link: "#315f94", noteLine: "#557e6f", rule: "#e6e1d3")
    }
    static var dark: ReadingPalette {
        ReadingPalette(page: "#1c1914", ink: "#e9e2d5", softInk: "#cdc5b7", muted: "#9d9385", number: "#82786a",
                       accent: LookChoice.shared.currentBinding.accent.dark, link: "#8eb4de", noteLine: "#8aa898", rule: "#2e2821")
    }

    static func of(dark: Bool) -> ReadingPalette { dark ? .dark : .white }
    static func of(_ scheme: ColorScheme) -> ReadingPalette { of(dark: scheme == .dark) }

    func platform(_ hex: String) -> PlatformColor { PlatformColor(hex: hex) }
    func color(_ hex: String) -> Color { Color(hex: hex) }
}

/// The binding and the background chosen in Reader options, readable from any thread: `Theme`'s
/// colours read them (so a view drawing one redraws when they change), and so does the chapter's
/// accent when AppKit or UIKit draws it. `ReadingLook` keeps the choice and sets these.
@Observable
final class LookChoice: @unchecked Sendable {
    nonisolated(unsafe) static let shared = LookChoice()
    /// Set on the main actor (ReadingLook, tests) with `set`; views read them, and redraw on a change.
    private(set) var bookBinding = ReadingStyle.BookBinding.oxblood
    private(set) var backdrop = ReadingStyle.Backdrop.parchment

    /// A copy for other threads (a colour provider AppKit or UIKit calls while drawing, a layout
    /// made on a worker), kept under a lock so it's never read half-written (Codex, binding-b1-r1).
    @ObservationIgnored private let lock = OSAllocatedUnfairLock(initialState: (ReadingStyle.BookBinding.oxblood, ReadingStyle.Backdrop.parchment))

    @MainActor func set(binding: ReadingStyle.BookBinding? = nil, backdrop: ReadingStyle.Backdrop? = nil) {
        if let binding { bookBinding = binding }
        if let backdrop { self.backdrop = backdrop }
        let now = (bookBinding, self.backdrop)
        lock.withLock { $0 = now }
    }

    /// The binding from any thread: the observed value on the main thread (so a view redraws when it
    /// changes), the locked copy elsewhere.
    var currentBinding: ReadingStyle.BookBinding {
        Thread.isMainThread ? bookBinding : lock.withLock { $0.0 }
    }
    var currentBackdrop: ReadingStyle.Backdrop {
        Thread.isMainThread ? backdrop : lock.withLock { $0.1 }
    }
}

/// This device's choice (kept with its view settings: the iPad can be dark in a dim church while
/// the Mac stays white), applied to every window as it changes.
@MainActor
@Observable
final class ReadingLook {
    var appearance: ReadingStyle.Appearance {
        didSet {
            if saves { defaults.set(appearance.rawValue, forKey: "readingAppearance") }
            apply()
        }
    }
    /// Oxblood at first (lane Binding); per device, as the appearance is (decision 62).
    var bookBinding: ReadingStyle.BookBinding {
        didSet {
            if saves { defaults.set(bookBinding.rawValue, forKey: "readingBinding") }
            LookChoice.shared.set(binding: bookBinding)
            redrawPlatformText()
        }
    }
    /// Parchment at first (lane Binding).
    var backdrop: ReadingStyle.Backdrop {
        didSet {
            if saves { defaults.set(backdrop.rawValue, forKey: "readingBackground") }
            LookChoice.shared.set(backdrop: backdrop)
            DeskTexture.prepare(backdrop)
        }
    }
    var style: ReadingStyle {
        didSet {
            guard saves else { return }
            defaults.set(style.face.rawValue, forKey: "readingFace")
            defaults.set(style.notes.rawValue, forKey: "readingNotesFace")
            defaults.set(style.spacing.rawValue, forKey: "readingSpacing")
            defaults.set(style.measure.rawValue, forKey: "readingMeasure")
        }
    }
    private let defaults: UserDefaults
    /// Off while a debug run's own choices are put in (they last for that run only).
    @ObservationIgnored private var saves = true

    /// A change for this run only, never saved (tests; nothing of it reaches the preferences).
    func forThisRun(_ change: (ReadingLook) -> Void) {
        saves = false
        defer { saves = true }
        change(self)
    }

    /// White at first: the page the author asked for, whatever the device is set to.
    init(defaults: UserDefaults) {
        self.defaults = defaults
        appearance = defaults.string(forKey: "readingAppearance").flatMap(ReadingStyle.Appearance.init(rawValue:)) ?? .white
        bookBinding = defaults.string(forKey: "readingBinding").flatMap(ReadingStyle.BookBinding.init(rawValue:)) ?? .oxblood
        backdrop = defaults.string(forKey: "readingBackground").flatMap(ReadingStyle.Backdrop.init(rawValue:)) ?? .parchment
        var style = ReadingStyle()
        if let face = defaults.string(forKey: "readingFace").flatMap(ReadingStyle.Face.init(rawValue:)) { style.face = face }
        if let notes = defaults.string(forKey: "readingNotesFace").flatMap(ReadingStyle.NotesFace.init(rawValue:)) { style.notes = notes }
        if let spacing = defaults.string(forKey: "readingSpacing").flatMap(ReadingStyle.Spacing.init(rawValue:)) { style.spacing = spacing }
        if let measure = defaults.string(forKey: "readingMeasure").flatMap(ReadingStyle.Measure.init(rawValue:)) { style.measure = measure }
        self.style = style
        LookChoice.shared.set(binding: bookBinding)
        LookChoice.shared.set(backdrop: backdrop)
        DeskTexture.prepare(backdrop)
    }

    /// This device's: the app's view settings (a debug copy on a scratch store keeps its own,
    /// AppModel.viewDefaults), where a debug run may set them: `WOL_APPEARANCE=white|dark|device`,
    /// `WOL_TYPEFACE=charter|iowan|athelas|baskerville|palatino`, `WOL_NOTES_FACE=sans|serif`,
    /// `WOL_SPACING=compact|book|open`, `WOL_MEASURE=narrow|book|wide|full`,
    /// `WOL_BINDING=oxblood|oxford|saffron|olive`, `WOL_BACKGROUND=parchment|old|plain|stone`.
    static let shared: ReadingLook = {
        let look = ReadingLook(defaults: AppModel.viewDefaults)
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["WOL_STORE_DIR"] != nil {
            look.saves = false
            defer { look.saves = true }
            if let a = env["WOL_APPEARANCE"].flatMap(ReadingStyle.Appearance.init(rawValue:)) { look.appearance = a }
            if let f = env["WOL_TYPEFACE"].flatMap(ReadingStyle.Face.init(rawValue:)) { look.style.face = f }
            if let n = env["WOL_NOTES_FACE"].flatMap(ReadingStyle.NotesFace.init(rawValue:)) { look.style.notes = n }
            if let s = env["WOL_SPACING"].flatMap(ReadingStyle.Spacing.init(rawValue:)) { look.style.spacing = s }
            if let m = env["WOL_MEASURE"].flatMap(ReadingStyle.Measure.init(rawValue:)) { look.style.measure = m }
            if let b = env["WOL_BINDING"].flatMap(ReadingStyle.BookBinding.init(rawValue:)) { look.bookBinding = b }
            if let b = env["WOL_BACKGROUND"].flatMap(ReadingStyle.Backdrop.init(rawValue:)) { look.backdrop = b }
        }
        #endif
        return look
    }()

    var colorScheme: ColorScheme? {
        switch appearance {
        case .white: .light
        case .dark: .dark
        case .device: nil
        }
    }

    /// Every window takes the choice: on the Mac the app's appearance (windows, sheets, menus and
    /// the text views in them), on iPhone and iPad each window's style.
    func apply() {
        #if os(macOS)
        let named: NSAppearance? = switch appearance {
        case .white: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .device: nil
        }
        NSApplication.shared.appearance = named
        #else
        let style: UIUserInterfaceStyle = switch appearance {
        case .white: .light
        case .dark: .dark
        case .device: .unspecified
        }
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
        #endif
    }

    /// The chapter and other text AppKit or UIKit draws take the binding's accent when they draw
    /// (`Theme.platformAccent`), so a new binding needs only a redraw of them, never a new layout.
    func redrawPlatformText() {
        #if os(macOS)
        for window in NSApplication.shared.windows { window.contentView.map(Self.redrawText) }
        #else
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] { Self.redrawText(in: window) }
        }
        #endif
    }

    #if os(macOS)
    private static func redrawText(_ view: NSView) {
        if view is NSTextView { view.needsDisplay = true }
        for sub in view.subviews { redrawText(sub) }
    }
    #else
    private static func redrawText(in view: UIView, insideText: Bool = false) {
        let inside = insideText || view is UITextView
        if inside { view.setNeedsDisplay() }
        for sub in view.subviews { redrawText(in: sub, insideText: inside) }
    }
    #endif
}

extension Font {
    /// The reading typeface (Scripture, books, their titles), as chosen in Reader options.
    @MainActor static func reading(_ size: CGFloat) -> Font { .custom(ReadingLook.shared.style.face.family, size: size) }

    /// Notes and commentary: Seravek (the ESV Study Bible's notes are in a sans) or the reading face.
    @MainActor static func study(_ size: CGFloat) -> Font {
        ReadingLook.shared.style.notes == .sans ? .custom("Seravek", size: size) : .reading(size)
    }
}

extension View {
    /// The window takes the appearance chosen in Reader options (White, Dark, or as the device is).
    func readingAppearance() -> some View { modifier(ReadingAppearance()) }
}

struct ReadingAppearance: ViewModifier {
    func body(content: Content) -> some View {
        let look = ReadingLook.shared
        content
            #if os(iOS)
            // A new window (iPad) takes it at once; `apply` puts each window back to the device's
            // when that's chosen (a nil preference alone doesn't always).
            .preferredColorScheme(look.colorScheme)
            #endif
            .onAppear { look.apply() }
            .onChange(of: look.appearance) { look.apply() }
    }
}
