import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// The app's look (docs/redesign.md; docs/native-plan.md decision 80). The author chose "The Annotated
// Study" on the redesign board (2026-10-09): The Study's three zones (a sage rail, an ivory page, a
// warmer desk for his writing and the sources), short glosses beside each verse, research tabs that
// keep their place, and Lectern's candlelit colours for dark. Before this the app had no colour
// system: system green was written in about 130 places and blue in 22, so a chapter number, a
// link, a tag and a sermon all looked alike and the zones were white on white.
//
// - Colour belongs to the content, not the chrome: each kind of thing has one mark, one colour and
//   one name everywhere (`ContentKind`): his writing green, sources copper, cross references blue,
//   Greek and Hebrew plum, context teal, Today gold, sermons brown, Claude purple.
// - Every colour here follows the window's appearance (Light, Dark or the device's, decision 62),
//   so a view never asks which it is.
// - The page's own colours for the text drawn by AppKit and UIKit stay in `ReadingPalette`.

enum Theme {
    /// A colour for a light window and one for a dark window.
    static func adaptive(_ light: String, _ dark: String) -> Color {
        Color(platform(light, dark))
    }

    /// The same as a platform colour, for text drawn by AppKit or UIKit.
    static func platform(_ light: String, _ dark: String) -> PlatformColor {
        #if os(macOS)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
        #else
        return UIColor { traits in traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }
        #endif
    }

    // MARK: The binding and the background (lane Binding)

    /// The colours that follow the binding chosen in Reader options, made once per binding (SwiftUI
    /// compares colours when it redraws). Read through `LookChoice`, so a view drawing one redraws
    /// when the binding changes.
    private struct BindingColors {
        let accent, onAccent, accentWash, rail: Color
    }
    private static let bindingColors: [ReadingStyle.BookBinding: BindingColors] =
        Dictionary(uniqueKeysWithValues: ReadingStyle.BookBinding.allCases.map { b in
            (b, BindingColors(accent: adaptive(b.accent.light, b.accent.dark),
                              onAccent: adaptive(b.onAccent.light, b.onAccent.dark),
                              accentWash: adaptive(b.wash.light, b.wash.dark),
                              rail: adaptive(b.plate, b.plate)))
        })
    private static let backdropColors: [ReadingStyle.Backdrop: Color] =
        Dictionary(uniqueKeysWithValues: ReadingStyle.Backdrop.allCases.map { ($0, adaptive($0.color.light, $0.color.dark)) })
    private static var binding: BindingColors { bindingColors[LookChoice.shared.currentBinding]! }

    /// The accent for text AppKit and UIKit draw (the selection's glow): it takes the binding when
    /// it draws, so a new binding needs a redraw, not a new layout (ReadingLook.redrawPlatformText).
    static let platformAccent: PlatformColor = dynamicBinding { $0.accent }
    /// The page's rubric for AppKit and UIKit text: the chapter's numeral.
    static let platformRubric: PlatformColor = dynamicBinding { $0.rubric }

    private static func dynamicBinding(_ pair: @escaping (ReadingStyle.BookBinding) -> (light: String, dark: String)) -> PlatformColor {
        #if os(macOS)
        return NSColor(name: nil) { appearance in
            let p = pair(LookChoice.shared.currentBinding)
            return NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? p.dark : p.light)
        }
        #else
        return UIColor { traits in
            let p = pair(LookChoice.shared.currentBinding)
            return UIColor(hex: traits.userInterfaceStyle == .dark ? p.dark : p.light)
        }
        #endif
    }

    // MARK: Surfaces: the three zones, and what sits on them

    /// Behind everything: the gaps between the tiles and the pages that sit on it (Today, the
    /// Library): the background chosen in Reader options, Parchment at first.
    static var window: Color { backdropColors[LookChoice.shared.currentBackdrop]! }
    /// The background as a fill, with Parchment's and Old paper's texture (B2): what the tiles and the
    /// pages on `window` sit on. Read in a view's body, so it redraws when the background changes.
    static var deskStyle: DeskStyle { DeskStyle(backdrop: LookChoice.shared.currentBackdrop) }
    /// The binding's ribbon (the Bible tab's, B2), light and dark.
    static var ribbon: Color { ribbonColors[LookChoice.shared.currentBinding]! }
    private static let ribbonColors: [ReadingStyle.BookBinding: Color] =
        Dictionary(uniqueKeysWithValues: ReadingStyle.BookBinding.allCases.map { ($0, adaptive($0.ribbon.light, $0.ribbon.dark)) })
    /// The sidebar (Mac and iPad): the binding's plate, its rows drawn in the dark scheme on it.
    static var rail: Color { binding.rail }
    /// The sidebar's chosen row: a soft light wash on the plate.
    static let railSelection = Color.white.opacity(0.14)
    /// Scripture's page: ivory, always the brightest thing on screen (candlelit paper in dark).
    static let page = adaptive("#fffdf6", "#1c1914")
    /// The page's edge where it meets the window.
    static let pageEdge = adaptive("#ddd8cc", "#2e2821")
    /// The study column: a warmer working surface for his writing and the sources.
    static let desk = adaptive("#e9e5db", "#2b241f")
    /// A source read in full on the desk (Barnes on 8:28), and cards on it.
    static let sheet = adaptive("#f7f6f1", "#372e27")
    /// A card standing on the page or the desk (a note, a gloss).
    static let card = adaptive("#fbfaf5", "#3a3129")
    /// Hairlines between parts of a zone.
    static let rule = adaptive("#d3d0c6", "#3a322b")

    // MARK: Ink

    static let ink = adaptive(Hex.ink.light, Hex.ink.dark)
    static let muted = adaptive(Hex.muted.light, Hex.muted.dark)
    static let faint = adaptive(Hex.faint.light, Hex.faint.dark)

    /// The ink's values, for the contrast tests (BindingTests). Muted is a little darker than
    /// decision 80's (#5b635c, #a89e90) to read on every patch of Parchment and Old paper; dark faint lighter (#7d7468) to read
    /// on the sidebar's plates.
    enum Hex {
        static let ink = (light: "#1e2420", dark: "#ece5d8")
        static let muted = (light: "#4b524c", dark: "#b2a89a")
        static let faint = (light: "#8a8f86", dark: "#948a7c")
        static let page = (light: "#fffdf6", dark: "#1c1914")
    }

    // MARK: Index tabs (lane Olive, O2)

    /// Where a tab's colour comes from: the binding (a Bible), its kind, the accent, or none
    /// (BookTabs.swift's `TabFace.source`).
    enum TabColour: Equatable { case binding, kind(ContentKind), accent, unknown }
    /// The colour an index tab is tinted in: its ribbon's, as hexes.
    static func indexColour(of source: TabColour, binding: ReadingStyle.BookBinding) -> (light: String, dark: String) {
        switch source {
        case .binding: binding.ribbon
        case .kind(let kind): kind.hex
        case .accent: binding.accent
        case .unknown: Hex.faint
        }
    }
    /// How much of a kind's colour an index tab's tint holds, the rest being the page's paper.
    static let indexShare = 0.26
    /// An index tab's tint for a colour: opaque (the strip may sit on any ground), light and dark.
    static func indexTintHex(_ colour: (light: String, dark: String)) -> (light: String, dark: String) {
        (mix(colour.light, on: Hex.page.light, share: indexShare), mix(colour.dark, on: Hex.page.dark, share: indexShare))
    }
    /// `share` of one colour over another, as a hex.
    static func mix(_ top: String, on ground: String, share: Double) -> String {
        func parts(_ hex: String) -> [Double] {
            let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
            return [Double((v >> 16) & 0xff), Double((v >> 8) & 0xff), Double(v & 0xff)]
        }
        let mixed = zip(parts(top), parts(ground)).map { Int(($0 * share + $1 * (1 - share)).rounded()) }
        return String(format: "#%02x%02x%02x", mixed[0], mixed[1], mixed[2])
    }
    /// The tints, made once (SwiftUI compares colours when it redraws), by the colour's light hex.
    private static let indexTints: [String: Color] = {
        var pairs = ContentKind.allCases.map(\.hex) + [Hex.faint]
        for b in ReadingStyle.BookBinding.allCases { pairs += [b.ribbon, b.accent] }
        return Dictionary(pairs.map { pair in
            let tint = indexTintHex(pair)
            return (pair.light, adaptive(tint.light, tint.dark))
        }, uniquingKeysWith: { first, _ in first })
    }()
    static func indexTint(_ colour: (light: String, dark: String)) -> Color {
        indexTints[colour.light] ?? { let t = indexTintHex(colour); return adaptive(t.light, t.dark) }()
    }

    // MARK: The accent: actions and the place you are

    /// Buttons, the chosen tab's line, "you are here", the app's tint: the binding's.
    static var accent: Color { binding.accent }
    /// Text on the accent.
    static var onAccent: Color { binding.onAccent }
    /// A soft fill of the accent (a chosen chip, a chosen row).
    static var accentWash: Color { binding.accentWash }

    // MARK: The band: what the tab strips sit on (lane Olive, O4)

    /// Behind the tab strips, and round the Bible's page: the binding's plate when it has a cover
    /// (Olive), else the Background as before.
    static var band: BandStyle {
        let look = LookChoice.shared
        return BandStyle(backdrop: look.currentBackdrop, plate: onCover ? look.currentBinding.plate : nil)
    }
    /// What is drawn straight on the band (the sidebar button, +, Hide Other Tiles, the Sermon pill,
    /// the tip on dragging tabs). On a cover these take the sidebar's colours, the same in a light
    /// or a dark window, as the plate is; without one they are the accent, muted and faint they
    /// always were.
    static var bandAccent: Color { coverColors?.accent ?? accent }
    static var bandMuted: Color { coverColors?.muted ?? muted }
    static var bandFaint: Color { coverColors?.faint ?? faint }
    /// A pill's fill on the band: the accent's wash, or on a cover the sidebar's chosen-row wash.
    static var bandWash: Color { onCover ? railSelection : accentWash }
    /// The line under the strips: none on a cover, where the pages' paper ends the band.
    static var bandRule: Color { onCover ? .clear : rule }
    /// A tile line crosses the plate (the strips, the green round a Bible's page) and the Background
    /// in one stroke. On a cover a line being dragged is the band's pale accent cased in the
    /// binding's dark one, so one of the two reads on either ground; without a cover it is the
    /// accent, uncased, as it always was (lane Olive, the branch review).
    static var lineLit: Color { bandAccent }
    static var lineCasing: Color? { coverColors?.casing }
    /// A line at rest, and its handle: on a cover the band's faint (a dark window's rule is lost on the plate).
    static var lineRest: Color { onCover ? bandFaint.opacity(0.55) : rule }
    static var lineHandle: Color { onCover ? bandFaint : faint.opacity(0.75) }
    /// A refused place to let a tab go, on a strip: muted on the band (the system's grey is lost on a cover).
    static var bandRefused: Color { onCover ? bandMuted : .secondary }
    /// The scheme a ribbon or a mark on the band is drawn in: dark on a cover (its pale side shows
    /// on the plate), else the window's own.
    static func bandScheme(_ window: ColorScheme) -> ColorScheme { onCover ? .dark : window }
    /// Whether the strips sit on a cover: the binding has one, and this isn't the iPhone (its one
    /// page and its tab bar keep the Background; the pitch's no-go).
    static var onCover: Bool { LookChoice.shared.currentBinding.cover && !Device.isPhone }
    private static var coverColors: BandColors? { onCover ? bandColors[LookChoice.shared.currentBinding] : nil }

    private struct BandColors { let accent, muted, faint, casing: Color }
    private static let bandColors: [ReadingStyle.BookBinding: BandColors] =
        Dictionary(uniqueKeysWithValues: ReadingStyle.BookBinding.allCases.filter(\.cover).map { b in
            let hex = bandHex(b)
            return (b, BandColors(accent: Color(hex: hex.accent), muted: Color(hex: hex.muted), faint: Color(hex: hex.faint),
                                  casing: Color(hex: lineHex(b).casing)))
        })
    /// A tile line's colours on a cover, as hexes (BindingTests): dragged, its pale core and its dark
    /// casing; at rest, its handle.
    static func lineHex(_ binding: ReadingStyle.BookBinding) -> (lit: String, casing: String, handle: String) {
        (binding.accent.dark, binding.accent.light, Hex.faint.dark)
    }
    /// The band's colours as hex, for the tests' contrast checks: the dark side of each, as the
    /// sidebar's rows use on the same plate.
    static func bandHex(_ binding: ReadingStyle.BookBinding) -> (accent: String, muted: String, faint: String) {
        (binding.accent.dark, Hex.muted.dark, Hex.faint.dark)
    }

    // MARK: Type

    /// A zone's title ("Your writing", "Read today", "Every use"): the system's face, semibold.
    static let zoneTitle = Font.headline
    /// A card's title (a note's title, a sermon's name).
    static let cardTitle = Font.subheadline.weight(.semibold)
    /// Controls and short labels.
    static let label = Font.subheadline.weight(.medium)
    /// Counts, dates and small print.
    static let small = Font.caption
    /// Big titles (a chapter, a date, a sermon, a book's opening): New York, the system's serif
    /// (lane Binding: the Gallery look's titles; the reading face keeps Scripture and books).
    static func display(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
    /// Greek and Hebrew: Palatino and Times have their letters (decision 62).
    static func original(_ size: CGFloat, hebrew: Bool = false) -> Font {
        .custom(hebrew ? "Times New Roman" : "Palatino", size: size)
    }

    @MainActor static func announce(_ words: String) {
        #if os(iOS)
        UIAccessibility.post(notification: .announcement, argument: words)
        #else
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        #endif
    }

    // MARK: Shape

    static let cardRadius: CGFloat = 10
    static let controlRadius: CGFloat = 8
    /// The left edge that marks a card's kind (a gloss, a note, a source).
    static let edgeWidth: CGFloat = 3
}

/// Every kind of thing in the study, with its one colour, mark and name (the redesign's "content
/// grammar"): the same in the sidebar, the glosses beside the verse, the study column's tabs, the
/// selection bar and Today. Seven hues, no more: his writing (notes, handwriting, questions,
/// prayers, actions, memory) is green; sources (commentaries, books) copper; cross references blue; the
/// Greek and Hebrew plum; context (people, places, hymns, pictures) teal; Today and reading gold;
/// sermons brown; Claude purple.
enum ContentKind: String, CaseIterable, Identifiable, Sendable {
    case note, handwriting, question, prayer, action, memory
    case commentary, book
    case crossReference, original
    case context, hymn, picture
    case today, reading
    case sermon
    case claude

    var id: String { rawValue }

    var name: String {
        switch self {
        case .note: "Your notes"
        case .handwriting: "Handwriting"
        case .question: "Questions"
        case .prayer: "Prayers"
        case .action: "Actions"
        case .memory: "Memory"
        case .commentary: "Commentary"
        case .book: "Books"
        case .crossReference: "Cross references"
        case .original: "Greek and Hebrew"
        case .context: "Context"
        case .hymn: "Hymns"
        case .picture: "Pictures"
        case .today: "Today"
        case .reading: "Reading"
        case .sermon: "Sermons"
        case .claude: "From Claude"
        }
    }

    /// Its SF Symbol (the Greek and Hebrew have a letter instead: `glyph`).
    var symbol: String {
        switch self {
        case .note: "square.and.pencil"
        case .handwriting: "scribble.variable"
        case .question: "questionmark.circle"
        case .prayer: "heart"
        case .action: "figure.walk"
        case .memory: "arrow.triangle.2.circlepath"
        case .commentary: "text.book.closed"
        case .book: "book.closed"
        case .crossReference: "arrow.left.arrow.right"
        case .original: "character.book.closed"
        case .context: "mappin.and.ellipse"
        case .hymn: "music.note"
        case .picture: "photo"
        case .today: "sun.horizon"
        case .reading: "book"
        case .sermon: "mic"
        case .claude: "sparkles"
        }
    }

    /// A letter drawn in place of the symbol: α for the Greek and Hebrew, as the board has it.
    var glyph: String? { self == .original ? "α" : nil }

    /// Its colour, light and dark (made once: SwiftUI compares colours when it redraws).
    var color: Color { Self.palette[self]?.color ?? Theme.accent }

    /// A soft fill of its colour: a tile behind its mark, a chosen chip, a gloss's ground.
    var wash: Color { Self.palette[self]?.wash ?? Theme.accentWash }

    private static let palette: [ContentKind: (color: Color, wash: Color)] =
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, ($0.makeColor, $0.makeWash)) })

    private var makeColor: Color { Theme.adaptive(hex.light, hex.dark) }

    /// Its colour's values, light and dark (BindingTests keeps each binding's accent apart from them).
    var hex: (light: String, dark: String) {
        switch self {
        case .note, .handwriting, .prayer, .memory: ("#2f6956", "#9dc6b1")
        // Question and Action apart from Prayer (W1-48, lane ni-ink): three kinds, three colours.
        case .question: ("#1f4fa8", "#7ea6f0")
        case .action: ("#9a2f7a", "#e89ad0")
        // w1-wave (lane w1-library's merger step): Books and Sermons in the Library covers' lines, one colour per kind
        // app-wide (CatalogCovers.swift: `.books`, `.sermons`).
        case .commentary: ("#9a542d", "#d5ae8f")
        case .book: ("#556614", "#c3d27a")
        case .crossReference: ("#315f94", "#8eb4de")
        case .original: ("#754b91", "#c8abd4")
        case .context, .hymn, .picture: ("#3f6b75", "#9cc0c9")
        case .today, .reading: ("#946f12", "#e2b455")
        case .sermon: ("#a23d24", "#f39a80")
        case .claude: ("#6a4fa0", "#bfa9ea")
        }
    }

    private var makeWash: Color {
        switch self {
        case .note, .handwriting, .prayer, .memory: Theme.adaptive("#e3ece6", "#26332c")
        case .question: Theme.adaptive("#e2e8f5", "#232c40")
        case .action: Theme.adaptive("#f4e2ee", "#3a2434")
        case .commentary: Theme.adaptive("#f3e5da", "#3e3028")
        case .book: Theme.adaptive("#ebefd2", "#2e3318")  // w1-wave: the Books cover's ground
        case .crossReference: Theme.adaptive("#e1e9f3", "#232d3a")
        case .original: Theme.adaptive("#ece3f1", "#33293a")
        case .context, .hymn, .picture: Theme.adaptive("#e0ebed", "#22302f")
        case .today, .reading: Theme.adaptive("#f4ebd2", "#3a3220")
        case .sermon: Theme.adaptive("#fbe3dc", "#40231b")  // w1-wave: the Sermons cover's ground
        case .claude: Theme.adaptive("#ebe5f5", "#2f2840")
        }
    }
}

// MARK: Pieces every screen uses

/// A kind's mark in its colour: its symbol, or its letter.
struct KindIcon: View {
    var kind: ContentKind
    var size: CGFloat = 13

    var body: some View {
        Group {
            if let glyph = kind.glyph {
                Text(glyph).font(.system(size: size * 1.1, weight: .semibold, design: .serif)).italic()
            } else {
                Image(systemName: kind.symbol).font(.system(size: size, weight: .medium))
            }
        }
        .foregroundStyle(kind.color)
        .accessibilityHidden(true)
    }
}

/// A kind's mark on a rounded tile of its wash (Today's cards, the sidebar's tools).
struct KindTile: View {
    var kind: ContentKind
    var size: CGFloat = 26

    var body: some View {
        KindIcon(kind: kind, size: size * 0.5)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(kind.wash))
    }
}

/// A zone's heading: "Your writing  2 on 8:28" with what it offers at the trailing end.
struct ZoneHeading<Trailing: View>: View {
    var title: String
    var detail: String?
    var kind: ContentKind?
    var trailing: Trailing

    init(_ title: String, detail: String? = nil, kind: ContentKind? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.kind = kind
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let kind { KindIcon(kind: kind) }
            Text(title).font(Theme.zoneTitle).foregroundStyle(Theme.ink)
            if let detail, !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension ZoneHeading where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, kind: ContentKind? = nil) {
        self.init(title, detail: detail, kind: kind) { EmptyView() }
    }
}

/// A card on the page or the desk, its kind (if any) as a coloured left edge.
struct StudyCard: ViewModifier {
    var kind: ContentKind?
    var padding: CGFloat = 12
    var fill: Color = Theme.card

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        return content
            .padding(padding)
            .padding(.leading, kind == nil ? 0 : Theme.edgeWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: shape)
            .overlay(alignment: .leading) {
                if let kind {
                    UnevenRoundedRectangle(topLeadingRadius: Theme.cardRadius, bottomLeadingRadius: Theme.cardRadius, style: .continuous)
                        .fill(kind.color)
                        .frame(width: Theme.edgeWidth)
                }
            }
            .overlay(shape.strokeBorder(Theme.rule.opacity(0.8), lineWidth: 0.5))
    }
}

/// A gloss's mark beside its verse: a thin bar of its kind's colour down its left side, no card.
struct KindEdge: ViewModifier {
    var kind: ContentKind
    var width: CGFloat = 2

    func body(content: Content) -> some View {
        content
            .padding(.leading, width + 8)
            .overlay(alignment: .leading) {
                Rectangle().fill(kind.color).frame(width: width)
            }
    }
}

/// The window's own light or dark, kept where a part of it is drawn in another scheme: the Mac and
/// iPad sidebar's rows are drawn dark on the binding's plate (lane Binding).
private struct WindowColorSchemeKey: EnvironmentKey {
    static let defaultValue: ColorScheme? = nil
}

extension EnvironmentValues {
    var windowColorScheme: ColorScheme? {
        get { self[WindowColorSchemeKey.self] }
        set { self[WindowColorSchemeKey.self] = newValue }
    }
}

/// A sheet or popover opened from inside the sidebar takes the window's scheme back, not the
/// rows' dark one (Codex, binding-b1-r1: a Rename sheet opened dark in a light window).
private struct WindowScheme: ViewModifier {
    @Environment(\.windowColorScheme) private var window

    func body(content: Content) -> some View {
        if let window { content.environment(\.colorScheme, window) } else { content }
    }
}

extension View {
    /// The window's light or dark again, for what the sidebar presents (no change anywhere else).
    func windowScheme() -> some View { modifier(WindowScheme()) }

    /// Shared by plain links/menus too; a compact visual control still needs a touch target.
    @ViewBuilder func minimumTouchTarget() -> some View {
        #if os(iOS)
        self.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #else
        self
        #endif
    }

    /// A card on the page or the desk, marked by its kind's colour down its left edge.
    func studyCard(_ kind: ContentKind? = nil, padding: CGFloat = 12, fill: Color = Theme.card) -> some View {
        modifier(StudyCard(kind: kind, padding: padding, fill: fill))
    }

    /// A thin bar of a kind's colour down the left side (a gloss beside its verse).
    func kindEdge(_ kind: ContentKind, width: CGFloat = 2) -> some View {
        modifier(KindEdge(kind: kind, width: width))
    }
}

/// Buttons as the board draws them: the one action that matters filled in the accent ("+ Note"),
/// the rest quiet outlined pills, or tinted with a kind's colour ("Sermon").
struct PillButtonStyle: ButtonStyle {
    enum Look { case prominent, quiet, tinted(ContentKind) }
    var look: Look = .quiet
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        return configuration.label
            .font(compact ? Theme.small.weight(.medium) : Theme.label)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, compact ? 8 : 12)
            .padding(.vertical, compact ? 3 : 6)
            .foregroundStyle(foreground)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(stroke, lineWidth: 0.75))
            .opacity(configuration.isPressed ? 0.7 : 1)
            // Touched as a rectangle, not its rounded shape: on the iPad (iOS 26.5) a rounded
            // rectangle's content shape sent a touch on the pill's middle line to the pill about
            // 24 points to its right, or to none, so a tap on the middle of the selection bar's #
            // opened the verse's note instead of citing it (SermonPageUITests, 2026-10-12). A
            // Rectangle or a Capsule hit-tested right there.
            .contentShape(Rectangle())
            #if os(iOS)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            #endif
    }

    private var foreground: Color {
        switch look {
        case .prominent: Theme.onAccent
        case .quiet: Theme.ink
        case .tinted(let kind): kind.color
        }
    }

    private var fill: Color {
        switch look {
        case .prominent: Theme.accent
        case .quiet: Theme.card
        case .tinted(let kind): kind.wash
        }
    }

    private var stroke: Color {
        switch look {
        case .prominent: Color.clear
        case .quiet: Theme.rule
        case .tinted(let kind): kind.color.opacity(0.35)
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    /// The place's one main action, filled in the accent.
    static var prominentPill: PillButtonStyle { PillButtonStyle(look: .prominent) }
    /// A quiet outlined pill.
    static var pill: PillButtonStyle { PillButtonStyle(look: .quiet) }
    /// A pill in a kind's colour.
    static func pill(_ kind: ContentKind, compact: Bool = false) -> PillButtonStyle { PillButtonStyle(look: .tinted(kind), compact: compact) }
}

/// A count beside a name in a list or a tab ("214", "3"): small, muted, in a soft capsule when
/// it's waiting for him (`waiting`).
struct CountBadge: View {
    var count: Int
    var kind: ContentKind?
    var waiting = false

    var body: some View {
        Text("\(count)")
            .font(Theme.small.weight(waiting ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(waiting ? (kind?.color ?? Theme.accent) : Theme.muted)
            .padding(.horizontal, waiting ? 6 : 0)
            .padding(.vertical, waiting ? 1 : 0)
            .background {
                if waiting { Capsule().fill(kind?.wash ?? Theme.accentWash) }
            }
    }
}
