import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Scripture alone: a system body-size ratio on the reader's own A A size.
enum ScriptureType {
    struct Metrics: Equatable {
        var body: Double
        var defaultBody: Double
        var maximumBody: Double
        static let standard = Metrics(body: 17, defaultBody: 17, maximumBody: 40)
    }

    /// Default category is exactly the chosen base; cap at accessibility3's body size.
    static func size(_ base: Double, metrics: Metrics) -> Double {
        base * min(metrics.body, metrics.maximumBody) / metrics.defaultBody
    }

    static func systemMetrics(for category: DynamicTypeSize) -> Metrics {
        #if os(iOS)
        let contentSize: UIContentSizeCategory
        switch category {
        case .xSmall: contentSize = .extraSmall
        case .small: contentSize = .small
        case .medium: contentSize = .medium
        case .large: contentSize = .large
        case .xLarge: contentSize = .extraLarge
        case .xxLarge: contentSize = .extraExtraLarge
        case .xxxLarge: contentSize = .extraExtraExtraLarge
        case .accessibility1: contentSize = .accessibilityMedium
        case .accessibility2: contentSize = .accessibilityLarge
        case .accessibility3: contentSize = .accessibilityExtraLarge
        case .accessibility4: contentSize = .accessibilityExtraExtraLarge
        case .accessibility5: contentSize = .accessibilityExtraExtraExtraLarge
        @unknown default: contentSize = .large
        }
        func body(_ category: UIContentSizeCategory) -> Double {
            Double(UIFont.preferredFont(forTextStyle: .body,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize)
        }
        return Metrics(body: body(contentSize), defaultBody: body(.large), maximumBody: body(.accessibilityExtraLarge))
        #else
        // AppKit's preferred body font has no content-size-category API. Following the Mac's
        // Text Size setting isn't established here, so use the pitch's explicit ratio-1 fallback.
        return .standard
        #endif
    }
}

/// The text sizes the Bible's A A and a book's Aa step through (lane Smaller type): 8 to 20 by
/// one point, then 22 to 34 by two. The floors were 14 (Bible) and 13 (books), "wayy to large"
/// (the author, 2026-11-05); every size change goes through `larger` and `smaller`.
enum ReaderType {
    static let sizes: [Double] = Array(stride(from: 8.0, through: 20, by: 1)) + Array(stride(from: 22.0, through: 34, by: 2))
    static var smallest: Double { sizes[0] }
    static var largest: Double { sizes[sizes.count - 1] }
    static let bibleUsual: Double = 20
    static let bookUsual: Double = 18

    /// A label's least size (a heading, a verse number, a Greek row), never above the text's own:
    /// the floors were set when text stopped at 13 and 14, and at 8 they'd stand over the text.
    static func least<T: BinaryFloatingPoint>(_ floor: T, _ size: T) -> T { min(floor, size) }

    /// The next size up the ladder (a size saved off it steps to its neighbour); the largest stays.
    static func larger(_ size: Double) -> Double { sizes.first { $0 > size } ?? largest }
    /// The next size down; the smallest stays.
    static func smaller(_ size: Double) -> Double { sizes.last { $0 < size } ?? smallest }
}

extension AppModel {
    /// View › Larger/Smaller Text (⌘= and ⌘−): the text being read, a book's when a book is the
    /// reading tile's front (`currentBook`), else the Bible's.
    func canStepReadingSize(larger: Bool) -> Bool {
        let size = currentBook != nil ? bookFontSize : fontSize
        return larger ? size < ReaderType.largest : size > ReaderType.smallest
    }

    func stepReadingSize(larger: Bool) {
        if currentBook != nil {
            bookFontSize = larger ? ReaderType.larger(bookFontSize) : ReaderType.smaller(bookFontSize)
        } else {
            fontSize = larger ? ReaderType.larger(fontSize) : ReaderType.smaller(fontSize)
        }
    }
}

/// The root hands the system size to the observable model; nothing is saved. Tests on the Mac
/// can supply the iOS body's metrics while hosting the same environment-to-model bridge.
struct ScriptureTypeEnvironment: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var category
    var metrics: (DynamicTypeSize) -> ScriptureType.Metrics = ScriptureType.systemMetrics

    func body(content: Content) -> some View {
        content.onChange(of: metrics(category), initial: true) { _, value in
            model.scriptureTypeMetrics = value
        }
    }
}
